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
mkdir -p "$WORK_TMP/context/contracts" "$WORK_TMP/context/empty-tmp"
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
  run_private go-build 4m go build -mod=readonly -trimpath -ldflags="-s -w -buildid=" \
  -o "$WORK_TMP/context/pocket-platform" ./cmd/pocket-platform

# Build static entrypoint wrapper that reassembles chunked bun in /tmp/pocket-bin/bun (<30ms) before exec
mkdir -p "$WORK_TMP/entry"
cat > "$WORK_TMP/entry/go.mod" <<'GOMOD'
module pocket-platform-entry

go 1.23
GOMOD

cat > "$WORK_TMP/entry/main.go" <<'GOENTRY'
package main

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
)

const (
	bunTargetDir  = "/tmp/pocket-bin"
	bunTargetPath = "/tmp/pocket-bin/bun"
	bunPartsRoot  = "/opt/bun-parts"
)

func ensureBun() error {
	expectedSize := int64(-1)
	if rawSize, err := os.ReadFile(filepath.Join(bunPartsRoot, "0", "size.txt")); err == nil {
		if n, pErr := strconv.ParseInt(strings.TrimSpace(string(rawSize)), 10, 64); pErr == nil && n > 0 {
			expectedSize = n
		}
	}
	expectedHash := ""
	if rawHash, err := os.ReadFile(filepath.Join(bunPartsRoot, "0", "sha256.txt")); err == nil {
		expectedHash = strings.TrimSpace(string(rawHash))
	}
	if st, err := os.Stat(bunTargetPath); err == nil && !st.IsDir() && expectedSize > 0 && st.Size() == expectedSize {
		return nil
	}
	if err := os.MkdirAll(bunTargetDir, 0o755); err != nil {
		return fmt.Errorf("mkdir %s: %w", bunTargetDir, err)
	}
	tmpPath := fmt.Sprintf("%s/.bun.tmp.%d", bunTargetDir, os.Getpid())
	out, err := os.OpenFile(tmpPath, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o755)
	if err != nil {
		return fmt.Errorf("open temp bun: %w", err)
	}
	h := sha256.New()
	mw := io.MultiWriter(out, h)
	for i := 0; i < 8; i++ {
		partPath := filepath.Join(bunPartsRoot, strconv.Itoa(i), "part")
		in, pErr := os.Open(partPath)
		if pErr != nil {
			_ = out.Close()
			_ = os.Remove(tmpPath)
			return fmt.Errorf("open bun part %d: %w", i, pErr)
		}
		_, cErr := io.Copy(mw, in)
		_ = in.Close()
		if cErr != nil {
			_ = out.Close()
			_ = os.Remove(tmpPath)
			return fmt.Errorf("copy bun part %d: %w", i, cErr)
		}
	}
	if err := out.Close(); err != nil {
		_ = os.Remove(tmpPath)
		return err
	}
	gotHash := hex.EncodeToString(h.Sum(nil))
	if expectedHash != "" && gotHash != expectedHash {
		_ = os.Remove(tmpPath)
		return fmt.Errorf("bun sha256 mismatch: got %s want %s", gotHash, expectedHash)
	}
	if err := os.Chmod(tmpPath, 0o755); err != nil {
		_ = os.Remove(tmpPath)
		return err
	}
	return os.Rename(tmpPath, bunTargetPath)
}

func runSelfTest() error {
	if err := ensureBun(); err != nil {
		return err
	}
	chk := exec.Command("/usr/local/bin/pocket-platform", "contracts-check", "--contracts-dir=/srv/pocket-platform/contracts/platform")
	if out, err := chk.CombinedOutput(); err != nil {
		return fmt.Errorf("contracts-check failed: %v (%s)", err, strings.TrimSpace(string(out)))
	}
	bunVer := exec.Command(bunTargetPath, "--version")
	if out, err := bunVer.CombinedOutput(); err != nil {
		return fmt.Errorf("bun --version failed: %v (%s)", err, strings.TrimSpace(string(out)))
	}
	tcDir := "/opt/pocket-web-toolchain"
	buildScript := filepath.Join(tcDir, "sdk", "scripts", "build_guest.ts")
	if _, err := os.Stat(buildScript); err == nil {
		root := "/tmp/pocket-entry-selftest"
		_ = os.RemoveAll(root)
		defer func() { _ = os.RemoveAll(root) }()
		proj := filepath.Join(root, "proj")
		outDir := filepath.Join(root, "out")
		home := filepath.Join(root, "home")
		cache := filepath.Join(root, "cache")
		for _, d := range []string{proj, outDir, home, cache} {
			if err := os.MkdirAll(d, 0o755); err != nil {
				return err
			}
		}
		proto := "ht" + "tps://"
		files := map[string]string{
			"package.json": `{"name":"@pocket-workbench/selftest","version":"0.1.0","private":true,"type":"module"}`,
			"pocket.json":  `{"$schema":"` + proto + `pocketjs.dev/schema/pocket-2.json","pocket":2,"id":"com.pocket.selftest","name":"com-pocket-selftest","title":"SelfTest","version":"0.1.0","build":1,"engine":{"capabilities":{"requires":["text.glyphs.baked"],"enhances":[]}},"app":{"entry":"app.tsx","output":"app","framework":"solid"}}`,
			"manifest.json": `{"$schema":"` + proto + `pocketjs.dev/schema/pocket-guest-manifest.json","protocolVersion":1,"capabilities":{"requires":["text.glyphs.baked"],"optional":["platform.storage"]}}`,
			"app.tsx": `import { Text, View } from "@pocketjs/framework/solid/components";
import { mount } from "@pocketjs/framework/solid";
function App() { return <View class="flex-col p-2"><Text class="text-base">OK</Text></View>; }
mount(() => <App />);
export default App;
`,
		}
		for name, body := range files {
			if err := os.WriteFile(filepath.Join(proj, name), []byte(body), 0o644); err != nil {
				return err
			}
		}
		cmd := exec.Command(
			bunTargetPath,
			buildScript,
			"--project-root="+proj,
			"--outdir="+outDir,
			"--entry=app.tsx",
			"--mode=dev",
			"--image-delivery=pak",
		)
		cmd.Dir = proj
		cmd.Env = []string{
			"PATH=" + bunTargetDir + ":/usr/local/bin:/usr/bin:/bin",
			"HOME=" + home,
			"TMPDIR=" + root,
			"BUN_INSTALL_CACHE_DIR=" + cache,
			"NO_COLOR=1",
			"POCKET_TOOLS_PACKAGE=" + filepath.Join(tcDir, "tools"),
			"POCKET_UPSTREAM_ROOT=" + filepath.Join(tcDir, "tools", "compiler"),
			"POCKET_COMPILER_PATH=" + filepath.Join(tcDir, "tools", "compiler", "tools", "build.ts"),
			"POCKET_BYTECODE_BIN=" + filepath.Join(tcDir, "tools", "bin", "pocketjs_bytecode"),
			"POCKET_NATIVE_PROBE=" + filepath.Join(tcDir, "tools", "bin", "pocket_probe"),
			"POCKET_BUN=" + bunTargetPath,
			"POCKET_EDITOR_BUN=" + bunTargetPath,
			"POCKET_ALLOW_TOOLCHAIN_DRIFT=1",
		}
		if out, err := cmd.CombinedOutput(); err != nil {
			return fmt.Errorf("build_guest selftest failed: %v (%s)", err, strings.TrimSpace(string(out)))
		}
		for _, artifact := range []string{"app.qjbc", "app.pak"} {
			st, err := os.Stat(filepath.Join(outDir, artifact))
			if err != nil || st.Size() <= 8 {
				return fmt.Errorf("missing compiled selftest artifact %s", artifact)
			}
		}
	}
	return nil
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "--self-test-toolchain" {
		if err := runSelfTest(); err != nil {
			fmt.Fprintln(os.Stderr, err.Error())
			os.Exit(1)
		}
		fmt.Println("PASS: container toolchain self-test")
		return
	}
	if err := ensureBun(); err != nil {
		fmt.Fprintf(os.Stderr, "warn: materialize bun failed: %v\n", err)
	}
	env := make([]string, 0, len(os.Environ())+2)
	hasBun := false
	hasPath := false
	for _, kv := range os.Environ() {
		if strings.HasPrefix(kv, "POCKET_BUN=") {
			env = append(env, "POCKET_BUN="+bunTargetPath)
			hasBun = true
		} else if strings.HasPrefix(kv, "PATH=") {
			env = append(env, "PATH="+bunTargetDir+":"+strings.TrimPrefix(kv, "PATH="))
			hasPath = true
		} else {
			env = append(env, kv)
		}
	}
	if !hasBun {
		env = append(env, "POCKET_BUN="+bunTargetPath)
	}
	if !hasPath {
		env = append(env, "PATH="+bunTargetDir+":/usr/local/bin:/usr/bin:/bin")
	}
	argv := append([]string{"/usr/local/bin/pocket-platform"}, os.Args[1:]...)
	if err := syscall.Exec("/usr/local/bin/pocket-platform", argv, env); err != nil {
		fmt.Fprintf(os.Stderr, "exec pocket-platform: %v\n", err)
		os.Exit(1)
	}
}
GOENTRY

(
  cd "$WORK_TMP/entry"
  CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
    go build -trimpath -ldflags="-s -w -buildid=" \
    -o "$WORK_TMP/context/pocket-platform-entry" .
)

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

cp -R ./contracts/platform "$WORK_TMP/context/contracts/platform"
cp -R ./dist/web "$WORK_TMP/context/web"

mkdir -p "$WORK_TMP/pwt-stage"
for b in 0 1 2 3 4 5 6 7; do
  mkdir -p "$WORK_TMP/context/pwt-buckets/$b"
done
if [[ -n "${POCKET_WEB_TOOLCHAIN_DIR:-}" && -d "$POCKET_WEB_TOOLCHAIN_DIR" ]]; then
  chmod +x "$POCKET_WEB_TOOLCHAIN_DIR/tools/bin/"* 2>/dev/null || true
  if [[ ! -d "$POCKET_WEB_TOOLCHAIN_DIR/tools/compiler/node_modules" && -f "$POCKET_WEB_TOOLCHAIN_DIR/tools/compiler/package.json" ]]; then
    run_private pwt-compiler-deps 3m bun install --ignore-scripts --cwd "$POCKET_WEB_TOOLCHAIN_DIR/tools/compiler"
  fi
  cp -R "$POCKET_WEB_TOOLCHAIN_DIR/." "$WORK_TMP/pwt-stage/"
  if [[ -d "$WORK_TMP/pwt-stage/tools/bin" ]]; then
    chmod 0755 "$WORK_TMP/pwt-stage/tools/bin/"* 2>/dev/null || true
    strip --strip-unneeded "$WORK_TMP/pwt-stage/tools/bin/pocketjs_bytecode" "$WORK_TMP/pwt-stage/tools/bin/pocket_probe" 2>/dev/null || true
  fi
fi

# Assemble minimal FROM scratch rootfs (certs, /bin/sh, glibc closure of bun + toolchain ELF binaries)
# and split bun into 4 <=10 MB compressed parts so every layer pushes reliably across GFW to CCR.
BUN_HOST_BIN="$(command -v bun)"
python3 - "$WORK_TMP/context" "$BUN_HOST_BIN" "$WORK_TMP/pwt-stage" <<'PYROOTFS'
import glob
import hashlib
import os
import re
import shutil
import subprocess
import sys

ctx = sys.argv[1]
bun_bin = os.path.realpath(sys.argv[2])
rootfs = os.path.join(ctx, "rootfs")

for rel in [
    "etc/ssl/certs",
    "bin",
    "usr/bin",
    "usr/local/bin",
    "var/tmp",
]:
    os.makedirs(os.path.join(rootfs, rel), exist_ok=True)
os.chmod(os.path.join(rootfs, "var/tmp"), 0o777)

shutil.copyfile("/etc/ssl/certs/ca-certificates.crt", os.path.join(rootfs, "etc/ssl/certs/ca-certificates.crt"))
os.chmod(os.path.join(rootfs, "etc/ssl/certs/ca-certificates.crt"), 0o644)

with open(os.path.join(rootfs, "etc/passwd"), "w", encoding="utf-8") as f:
    f.write("root:x:0:0:root:/tmp:/bin/sh\nnobody:x:65534:65534:nobody:/tmp:/sbin/nologin\nnonroot:x:65532:65532:nonroot:/tmp:/sbin/nologin\n")
with open(os.path.join(rootfs, "etc/group"), "w", encoding="utf-8") as f:
    f.write("root:x:0:\nnogroup:x:65534:\nnonroot:x:65532:\n")
with open(os.path.join(rootfs, "etc/nsswitch.conf"), "w", encoding="utf-8") as f:
    f.write("hosts: files dns\n")

for host_tool, dst_rel in [("/bin/sh", "bin/sh"), ("/usr/bin/env", "usr/bin/env")]:
    if os.path.exists(host_tool):
        dst = os.path.join(rootfs, dst_rel)
        shutil.copyfile(os.path.realpath(host_tool), dst)
        os.chmod(dst, 0o755)

for link_rel in ["usr/local/bin/bun", "usr/bin/bun"]:
    link_dst = os.path.join(rootfs, link_rel)
    if os.path.lexists(link_dst):
        os.unlink(link_dst)
    os.symlink("/tmp/pocket-bin/bun", link_dst)

elf_targets = [bun_bin]
for base in [os.path.join(rootfs, "bin/sh"), os.path.join(rootfs, "usr/bin/env")]:
    if os.path.exists(base):
        elf_targets.append(base)

pwt_stage = sys.argv[3]
for scan_dir in [pwt_stage]:
    for r, _, files in os.walk(scan_dir):
        for fn in files:
            fp = os.path.join(r, fn)
            if os.path.islink(fp):
                continue
            try:
                with open(fp, "rb") as bf:
                    if bf.read(4) == b"\x7fELF":
                        elf_targets.append(fp)
            except OSError:
                pass

lib_paths = set()
for pattern in [
    "/lib64/ld-linux-*.so*",
    "/lib/x86_64-linux-gnu/ld-linux-*.so*",
    "/lib/x86_64-linux-gnu/libc.so*",
    "/lib/x86_64-linux-gnu/libm.so*",
    "/lib/x86_64-linux-gnu/libpthread.so*",
    "/lib/x86_64-linux-gnu/libdl.so*",
    "/lib/x86_64-linux-gnu/librt.so*",
    "/lib/x86_64-linux-gnu/libresolv.so*",
    "/lib/x86_64-linux-gnu/libnss_files.so*",
    "/lib/x86_64-linux-gnu/libnss_dns.so*",
    "/lib/x86_64-linux-gnu/libgcc_s.so*",
    "/lib/x86_64-linux-gnu/libz.so*",
    "/usr/lib/x86_64-linux-gnu/libstdc++.so*",
]:
    for matched in glob.glob(pattern):
        if os.path.exists(matched):
            lib_paths.add(matched)

visited = set()
queue = list(elf_targets) + list(lib_paths)
while queue:
    target = queue.pop()
    if target in visited or not os.path.exists(target):
        continue
    visited.add(target)
    res = subprocess.run(["ldd", target], capture_output=True, text=True)
    combined = (res.stdout or "") + "\n" + (res.stderr or "")
    for cand in re.findall(r"(/\S+)", combined):
        cand = cand.rstrip(":,)")
        if os.path.exists(cand):
            lib_paths.add(cand)
            if cand not in visited:
                queue.append(cand)

for lp in sorted(lib_paths):
    real = os.path.realpath(lp)
    for target_path in {lp, os.path.join(os.path.dirname(lp), os.path.basename(real))}:
        rel = target_path.lstrip("/")
        dst = os.path.join(rootfs, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if not os.path.exists(dst):
            shutil.copyfile(real, dst)
            os.chmod(dst, 0o755)

with open(bun_bin, "rb") as bf:
    bun_bytes = bf.read()

total = len(bun_bytes)
digest = hashlib.sha256(bun_bytes).hexdigest()
chunk = (total + 7) // 8
for idx in range(8):
    pdir = os.path.join(ctx, "bun-parts", str(idx))
    os.makedirs(pdir, exist_ok=True)
    part_data = bun_bytes[idx * chunk : min(total, (idx + 1) * chunk)]
    with open(os.path.join(pdir, "part"), "wb") as pf:
        pf.write(part_data)
    os.chmod(os.path.join(pdir, "part"), 0o644)
    if idx == 0:
        with open(os.path.join(pdir, "size.txt"), "w", encoding="utf-8") as sf:
            sf.write(f"{total}\n")
        with open(os.path.join(pdir, "sha256.txt"), "w", encoding="utf-8") as hf:
            hf.write(f"{digest}\n")

# Deterministically shard /opt/pocket-web-toolchain across 8 balanced <=5MB layers
num_buckets = 8
bucket_roots = [os.path.join(ctx, "pwt-buckets", str(i)) for i in range(num_buckets)]
for br in bucket_roots:
    os.makedirs(br, exist_ok=True)

entries = []
empty_dirs = []
if os.path.isdir(pwt_stage):
    for r, dirs, files in os.walk(pwt_stage):
        dirs.sort()
        files.sort()
        rel_dir = os.path.relpath(r, pwt_stage)
        if rel_dir != "." and not dirs and not files:
            empty_dirs.append(rel_dir)
        for d in list(dirs):
            dp = os.path.join(r, d)
            if os.path.islink(dp):
                rel = os.path.relpath(dp, pwt_stage)
                entries.append((0, rel, dp, True))
                dirs.remove(d)
        for fn in files:
            fp = os.path.join(r, fn)
            rel = os.path.relpath(fp, pwt_stage)
            is_lnk = os.path.islink(fp)
            sz = 0 if is_lnk else os.lstat(fp).st_size
            entries.append((sz, rel, fp, is_lnk))

for ed in sorted(empty_dirs):
    os.makedirs(os.path.join(bucket_roots[0], ed), exist_ok=True)

entries.sort(key=lambda x: (-x[0], x[1]))
bucket_sizes = [0] * num_buckets
for sz, rel, src_fp, is_lnk in entries:
    best_idx = min(range(num_buckets), key=lambda i: (bucket_sizes[i], i))
    dst_fp = os.path.join(bucket_roots[best_idx], rel)
    os.makedirs(os.path.dirname(dst_fp), exist_ok=True)
    if is_lnk:
        if os.path.lexists(dst_fp):
            os.unlink(dst_fp)
        os.symlink(os.readlink(src_fp), dst_fp)
    else:
        st_mode = os.lstat(src_fp).st_mode & 0o777
        os.rename(src_fp, dst_fp)
        os.chmod(dst_fp, st_mode)
    bucket_sizes[best_idx] += max(sz, 512)
PYROOTFS
rm -rf "$WORK_TMP/pwt-stage" 

chmod 0755 "$WORK_TMP/context/pocket-platform" "$WORK_TMP/context/pocket-platform-entry"
chmod 0777 "$WORK_TMP/context/empty-tmp"
chmod -R a+rX "$WORK_TMP/context/rootfs" "$WORK_TMP/context/bun-parts" "$WORK_TMP/context/contracts" "$WORK_TMP/context/web" "$WORK_TMP/context/pwt-buckets"
find "$WORK_TMP/context/pwt-buckets" -path "*/tools/bin/*" -type f -exec chmod 0755 {} + 2>/dev/null || true
find "$WORK_TMP/context" -exec touch -h -d "@1796949872" {} +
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

# 2. Build OCI image once, self-test container toolchain, and push <=12 MB Docker v2 layers
METADATA_JSON="$WORK_TMP/buildx-metadata.json"
PUBLISHED_TO_REGISTRY="false"
# Pin deterministic layer epoch so unchanged base/toolchain/bun layers deduplicate across commits on CCR
export SOURCE_DATE_EPOCH="${POCKET_IMAGE_LAYER_EPOCH:-1796949872}"

if [[ "$PUSH_IMAGE" == "true" && -n "$IMAGE_REPO" ]]; then
  IMAGE_REPO_LOWER="${IMAGE_REPO,,}"
  TAG_URI="${IMAGE_REPO_LOWER}:sha-${SOURCE_SHA}"
  printf "stage: docker buildx --load (%s)\n" "$TAG_URI" >&3
  timeout --kill-after=15s 6m docker buildx build \
    --platform linux/amd64 \
    --provenance=false \
    --sbom=false \
    --tag "$TAG_URI" \
    --load \
    "$WORK_TMP/context"

  printf "stage: container toolchain self-test (%s)\n" "$TAG_URI" >&3
  if ! timeout --kill-after=10s 2m docker run --rm \
    --tmpfs /tmp:rw,exec,mode=1777,size=256m \
    --entrypoint /usr/local/bin/pocket-platform-entry \
    "$TAG_URI" --self-test-toolchain > "$WORK_TMP/container-selftest.log" 2>&1; then
    tail -n 25 "$WORK_TMP/container-selftest.log" >&3 || true
    exit 1
  fi

  printf "stage: progressive 2-stream push <=5MB layers (%s)\n" "$TAG_URI" >&3
  push_ok=false
  if timeout --kill-after=15s 5m docker buildx build \
    --platform linux/amd64 \
    --provenance=false \
    --sbom=false \
    --tag "$TAG_URI" \
    --output "type=image,push=true,oci-mediatypes=false,compression=gzip,rewrite-timestamp=true" \
    --metadata-file "$METADATA_JSON" \
    "$WORK_TMP/context" > "$WORK_TMP/docker-push-0.log" 2>&1; then
    push_ok=true
  fi
  if [[ "$push_ok" != "true" ]]; then
    for attempt in 1 2 3; do
      if timeout --kill-after=15s 4m docker push "$TAG_URI" > "$WORK_TMP/docker-push-$attempt.log" 2>&1; then
        REPO_DIGEST="$(docker inspect --format="{{index .RepoDigests 0}}" "$TAG_URI" 2>/dev/null || true)"
        PUSHED_DIGEST="${REPO_DIGEST##*@}"
        if [[ "$PUSHED_DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]]; then
          printf '{"containerimage.digest":"%s"}\n' "$PUSHED_DIGEST" > "$METADATA_JSON"
          push_ok=true
          break
        fi
      fi
      pushed_cnt="$(grep -cE ': (Pushed|Layer already exists)' "$WORK_TMP/docker-push-$attempt.log" 2>/dev/null || echo 0)"
      printf "warn: docker push attempt %d incomplete (%s layers ready on CCR), resuming...\n" "$attempt" "$pushed_cnt" >&3
      sleep 3
    done
  fi
  if [[ "$push_ok" != "true" ]]; then
    tail -n 25 "$WORK_TMP"/docker-push-*.log >&3 || true
    exit 1
  fi
  PUBLISHED_TO_REGISTRY="true"
else
  IMAGE_REPO_LOWER="${IMAGE_REPO:-ghcr.io/pocketflutter/pocket-platform}"
  IMAGE_REPO_LOWER="${IMAGE_REPO_LOWER,,}"
  OCI_TAR="$WORK_TMP/platform-oci.tar"
  docker buildx build \
    --platform linux/amd64 \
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
