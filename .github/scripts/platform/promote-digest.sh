#!/usr/bin/env bash
# Promotes an already-built Pocket Platform release by immutable SHA-256 digest
# into an isolated deployment environment (staging or approval-gated production)
# without checking out private source or rebuilding any artifact.

set -euo pipefail

SUMMARY_FILE="${GITHUB_STEP_SUMMARY:?GITHUB_STEP_SUMMARY is required}"
OUTPUT_FILE="${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
TARGET_ENV="${TARGET_ENVIRONMENT:?TARGET_ENVIRONMENT is required}"
SOURCE_SHA="${SOURCE_SHA:?SOURCE_SHA is required}"
IMAGE_REF="${IMAGE_REF:?IMAGE_REF is required}"
IMAGE_DIGEST="${IMAGE_DIGEST:?IMAGE_DIGEST is required}"
BINARY_SHA256="${BINARY_SHA256:?BINARY_SHA256 is required}"
WEB_BUNDLE_SHA256="${WEB_BUNDLE_SHA256:?WEB_BUNDLE_SHA256 is required}"
PUBLISHED_TO_REGISTRY="${PUBLISHED_TO_REGISTRY:-false}"
UPSTREAM_IMAGE_DIGEST="${UPSTREAM_IMAGE_DIGEST:-}"
UPSTREAM_WEB_DIGEST="${UPSTREAM_WEB_DIGEST:-}"
DEPLOY_WEBHOOK_URL="${PLATFORM_DEPLOY_WEBHOOK_URL:-}"
DEPLOY_BEARER_TOKEN="${PLATFORM_DEPLOY_BEARER_TOKEN:-}"

FAILURE_CATEGORY="${TARGET_ENV}_promotion_failed"

exec 3>&1
trap 'printf "::error::Platform %s promotion failed (category=%s)\n" "$TARGET_ENV" "$FAILURE_CATEGORY" >&3' ERR
exec >/dev/null 2>&1
unset GITHUB_ACTIONS

# 1. Enforce immutable SHA-256 digest format on all promoted artifacts
for digest in "$IMAGE_DIGEST" "$BINARY_SHA256" "$WEB_BUNDLE_SHA256"; do
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]
done
[[ "$SOURCE_SHA" =~ ^[0-9a-f]{40}$ ]]
[[ "$IMAGE_REF" == *"@${IMAGE_DIGEST}" ]]

# 2. For production promotion, enforce byte-for-byte digest identity with staging
if [[ -n "$UPSTREAM_IMAGE_DIGEST" || -n "$UPSTREAM_WEB_DIGEST" ]]; then
  [[ "$UPSTREAM_IMAGE_DIGEST" == "$IMAGE_DIGEST" ]]
  [[ "$UPSTREAM_WEB_DIGEST" == "$WEB_BUNDLE_SHA256" ]]
fi

# 3. Require registry-published image + configured environment deployment endpoint
if [[ "$PUBLISHED_TO_REGISTRY" != "true" || -z "$DEPLOY_WEBHOOK_URL" || -z "$DEPLOY_BEARER_TOKEN" ]]; then
  {
    printf '### Platform `%s` Promotion (FAILED — `%s`)\n\n' "$TARGET_ENV" "$FAILURE_CATEGORY"
    printf -- '- **Reason**: Live `%s` promotion requires registry image push and environment-scoped deploy credentials.\n\n' "$TARGET_ENV"
  } >> "$SUMMARY_FILE"
  false
fi

# 4. Dispatch digest-pinned rollout payload to the target environment controller
PAYLOAD="$(
  TARGET_ENV="$TARGET_ENV" \
  SOURCE_SHA="$SOURCE_SHA" \
  IMAGE_REF="$IMAGE_REF" \
  IMAGE_DIGEST="$IMAGE_DIGEST" \
  BINARY_SHA256="$BINARY_SHA256" \
  WEB_BUNDLE_SHA256="$WEB_BUNDLE_SHA256" \
  node -e '
    process.stdout.write(JSON.stringify({
      environment: process.env.TARGET_ENV,
      sourceSha: process.env.SOURCE_SHA,
      imageRef: process.env.IMAGE_REF,
      imageDigest: process.env.IMAGE_DIGEST,
      binarySha256: process.env.BINARY_SHA256,
      webBundleSha256: process.env.WEB_BUNDLE_SHA256,
    }));
  '
)"

PAYLOAD="$PAYLOAD" DEPLOY_WEBHOOK_URL="$DEPLOY_WEBHOOK_URL" DEPLOY_BEARER_TOKEN="$DEPLOY_BEARER_TOKEN" node - <<'NODE'
(async () => {
  const res = await fetch(process.env.DEPLOY_WEBHOOK_URL, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "authorization": `Bearer ${process.env.DEPLOY_BEARER_TOKEN}`,
    },
    body: process.env.PAYLOAD,
    signal: AbortSignal.timeout(30000),
  });
  if (!res.ok) {
    process.exit(1);
  }
})();
NODE

{
  printf 'promoted_image_digest=%s\n' "$IMAGE_DIGEST"
  printf 'promoted_web_digest=%s\n' "$WEB_BUNDLE_SHA256"
} >> "$OUTPUT_FILE"

{
  printf '### Platform `%s` Digest Promotion (PASSED)\n\n' "$TARGET_ENV"
  printf -- '- **Environment**: `platform-%s`\n' "$TARGET_ENV"
  printf -- '- **Source SHA**: `%s`\n' "$SOURCE_SHA"
  printf -- '- **Promoted OCI Image Digest**: `%s`\n' "$IMAGE_DIGEST"
  printf -- '- **Promoted Web Bundle Digest**: `%s`\n\n' "$WEB_BUNDLE_SHA256"
} >> "$SUMMARY_FILE"

printf 'PASS: promote-%s (image=%s)\n' "$TARGET_ENV" "$IMAGE_DIGEST" >&3
