#!/usr/bin/env bash
# Builds the deployable Pocket Platform static binary, Web bundle, and OCI
# container image ONCE for an accepted canonical main SHA, emitting immutable
# SHA-256 digests without exposing raw private artifacts or touching deploy creds.

set -euo pipefail

SUMMARY_FILE="${GITHUB_STEP_SUMMARY:?GITHUB_STEP_SUMMARY is required}"
OUTPUT_FILE="${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
SCRIPTS_DIR="${PLATFORM_CI_SCRIPTS_DIR:?PLATFORM_CI_SCRIPTS_DIR is required}"
SOURCE_SHA="${SOURCE_SHA:?SOURCE_SHA is required}"
SOURCE_EPOCH="${SOURCE_EPOCH:-0}"
IMAGE_REPO="${PLATFORM_IMAGE_REPOSITORY:-}"
PUSH_IMAGE="${PUSH_RELEASE_IMAGE:-false}"

umask 077
WORK_TMP="$(mktemp -d "${RUNNER_TEMP:-/tmp}/platform-package-release.XXXXXXXX")"
export GOMODCACHE="$WORK_TMP/gomodcache"
export GOCACHE="$WORK_TMP/gocache"
export GOTMPDIR="$WORK_TMP/gotmp"
mkdir -p "$GOMODCACHE" "$GOCACHE" "$GOTMPDIR"

cleanup() {
  chmod -R u+w "$WORK_TMP" 2>/dev/null || true
  rm -rf -- "$WORK_TMP"
}
trap cleanup EXIT

exec 3>&1
trap 'echo "::error::Platform release packaging failed (category=release_package_failed)" >&3' ERR
exec >/dev/null 2>&1
unset GITHUB_ACTIONS

run_private() {
  local log_name="$1"
  local limit="$2"
  shift 2
  env -u GITHUB_ACTIONS -u GITHUB_ENV -u GITHUB_OUTPUT -u GITHUB_PATH -u GITHUB_STEP_SUMMARY -u GITHUB_STATE \
    timeout --kill-after=10s "$limit" "$@" > "$WORK_TMP/$log_name.log" 2>&1
}

# 1. Build Pocket UI WASM console (if present) before Go embeds internal/workspaces/webassets/dist,
#    then build reproducible static Go binary and Web bundle once
if [[ -f web/console-app/pocket.json ]]; then
  run_private pocket-console-build 5m bash "$SCRIPTS_DIR/build-pocket-console.sh"
  test -s internal/workspaces/webassets/dist/app.qjbc
  test -s internal/workspaces/webassets/dist/engine/pocketjs.wasm
fi

run_private go-mod-download 3m go mod download
run_private go-mod-verify 2m go mod verify
mkdir -p "$WORK_TMP/context/contracts"
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
  run_private go-build 4m go build -mod=readonly -trimpath -ldflags="-s -w -buildid=" \
  -o "$WORK_TMP/context/pocket-platform" ./cmd/pocket-platform

if [[ -f bun.lock || -f bun.lockb ]]; then
  run_private web-install 4m bun install --frozen-lockfile
fi
rm -rf -- dist/web
run_private web-build 3m bun run build

if [[ -f web/console-app/pocket.json ]]; then
  test -s dist/web/console/assets/boot.js
  test -s dist/web/console/assets/dist/app.qjbc
  test -s dist/web/console/assets/dist/engine/pocketjs.wasm
fi

cp /etc/ssl/certs/ca-certificates.crt "$WORK_TMP/context/ca-certificates.crt"
cp -R ./contracts/platform "$WORK_TMP/context/contracts/platform"
cp -R ./dist/web "$WORK_TMP/context/web"
if [[ -n "${POCKET_WEB_TOOLCHAIN_DIR:-}" && -d "$POCKET_WEB_TOOLCHAIN_DIR" ]]; then
  cp -R "$POCKET_WEB_TOOLCHAIN_DIR" "$WORK_TMP/context/pocket-web-toolchain"
else
  mkdir -p "$WORK_TMP/context/pocket-web-toolchain"
fi
cp "$(command -v bun)" "$WORK_TMP/context/bun"
chmod 0644 "$WORK_TMP/context/ca-certificates.crt"
chmod 0755 "$WORK_TMP/context/pocket-platform" "$WORK_TMP/context/bun"
chmod -R a+rX "$WORK_TMP/context/contracts" "$WORK_TMP/context/web" "$WORK_TMP/context/pocket-web-toolchain"
cp "$SCRIPTS_DIR/Dockerfile.release" "$WORK_TMP/context/Dockerfile"

BINARY_SHA256="$(sha256sum "$WORK_TMP/context/pocket-platform" | awk '{print $1}')"
if [[ -f "$WORK_TMP/context/web/console/assets/dist/pocket.config.json" ]]; then
  WEB_BUNDLE_SHA256="$(
    cd "$WORK_TMP/context/web" &&
    find . -type f | LC_ALL=C sort | xargs sha256sum | sha256sum | awk '{print $1}'
  )"
else
  WEB_BUNDLE_SHA256="$(
    cd "$WORK_TMP/context/web" &&
    LC_ALL=C sha256sum console/index.html ops/index.html manifest.json | sha256sum | awk '{print $1}'
  )"
fi
CONTRACTS_SHA256="$(
  cd "$WORK_TMP/context/contracts/platform" &&
  LC_ALL=C sha256sum ./*.schema.json | sha256sum | awk '{print $1}'
)"

# 2. Build OCI image once (push to private registry if configured & requested, otherwise local OCI layout digest)
METADATA_JSON="$WORK_TMP/buildx-metadata.json"
PUBLISHED_TO_REGISTRY="false"
export SOURCE_DATE_EPOCH="$SOURCE_EPOCH"

if [[ "$PUSH_IMAGE" == "true" && -n "$IMAGE_REPO" ]]; then
  IMAGE_REPO_LOWER="${IMAGE_REPO,,}"
  TAG_URI="${IMAGE_REPO_LOWER}:sha-${SOURCE_SHA}"
  printf "stage: docker buildx --load (%s)\n" "$TAG_URI" >&3
  timeout --kill-after=15s 8m docker buildx build \
    --provenance=false \
    --sbom=false \
    --tag "$TAG_URI" \
    --load \
    --metadata-file "$METADATA_JSON" \
    "$WORK_TMP/context"
  printf "stage: docker push (%s)\n" "$TAG_URI" >&3
  push_ok=false
  for attempt in 1 2 3; do
    if timeout --kill-after=15s 6m docker push "$TAG_URI" > "$WORK_TMP/docker-push-$attempt.log" 2>&1; then
      push_ok=true
      break
    fi
    printf "warn: docker push attempt %d failed, retrying...\n" "$attempt" >&3
    sleep 5
  done
  if [[ "$push_ok" != "true" ]]; then
    tail -n 20 "$WORK_TMP"/docker-push-*.log >&3 || true
    exit 1
  fi
  REPO_DIGEST="$(docker inspect --format="{{index .RepoDigests 0}}" "$TAG_URI" 2>/dev/null || true)"
  PUSHED_DIGEST="${REPO_DIGEST##*@}"
  if [[ "$PUSHED_DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    node -e '
      const fs = require("node:fs");
      const meta = fs.existsSync(process.argv[1]) ? JSON.parse(fs.readFileSync(process.argv[1], "utf8")) : {};
      meta["containerimage.digest"] = process.argv[2];
      fs.writeFileSync(process.argv[1], JSON.stringify(meta));
    ' "$METADATA_JSON" "$PUSHED_DIGEST"
  fi
  PUBLISHED_TO_REGISTRY="true"
else
  IMAGE_REPO_LOWER="${IMAGE_REPO:-ghcr.io/pocketflutter/pocket-platform}"
  IMAGE_REPO_LOWER="${IMAGE_REPO_LOWER,,}"
  OCI_TAR="$WORK_TMP/platform-oci.tar"
  docker buildx build \
    --provenance=false \
    --sbom=false \
    --output "type=oci,dest=${OCI_TAR},rewrite-timestamp=true" \
    --metadata-file "$METADATA_JSON" \
    "$WORK_TMP/context"
  rm -f -- "$OCI_TAR"
fi

IMAGE_DIGEST="$(
  node -e '
    const meta = JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8"));
    const d = meta["containerimage.digest"] || "";
    if (!/^sha256:[0-9a-f]{64}$/.test(d)) process.exit(1);
    process.stdout.write(d);
  ' "$METADATA_JSON"
)"
IMAGE_REF="${IMAGE_REPO_LOWER}@${IMAGE_DIGEST}"

{
  printf 'image_ref=%s\n' "$IMAGE_REF"
  printf 'image_digest=%s\n' "$IMAGE_DIGEST"
  printf 'binary_sha256=sha256:%s\n' "$BINARY_SHA256"
  printf 'web_bundle_sha256=sha256:%s\n' "$WEB_BUNDLE_SHA256"
  printf 'contracts_sha256=sha256:%s\n' "$CONTRACTS_SHA256"
  printf 'published_to_registry=%s\n' "$PUBLISHED_TO_REGISTRY"
} >> "$OUTPUT_FILE"

{
  printf '### Immutable Platform Release Bundle (Built Once)\n\n'
  printf -- '- **Source SHA**: `%s`\n' "$SOURCE_SHA"
  printf -- '- **OCI Image Digest**: `%s`\n' "$IMAGE_DIGEST"
  printf -- '- **Go Binary Digest**: `sha256:%s`\n' "$BINARY_SHA256"
  printf -- '- **Web Bundle Digest**: `sha256:%s`\n' "$WEB_BUNDLE_SHA256"
  printf -- '- **Contracts Digest**: `sha256:%s`\n' "$CONTRACTS_SHA256"
  printf -- '- **Registry Push**: `%s`\n\n' "$PUBLISHED_TO_REGISTRY"
} >> "$SUMMARY_FILE"

printf 'PASS: package-release (image=%s, pushed=%s)\n' "$IMAGE_DIGEST" "$PUBLISHED_TO_REGISTRY" >&3
