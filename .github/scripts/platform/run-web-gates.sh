#!/usr/bin/env bash
# Redacted Web Workbench CI Gates (Frozen Dependencies, Unit Tests, Production
# Bundle Build, and Headless Chromium Smoke Verification for /console & /ops).

set -euo pipefail

SUMMARY_FILE="${GITHUB_STEP_SUMMARY:?GITHUB_STEP_SUMMARY is required}"
SCRIPTS_DIR="${PLATFORM_CI_SCRIPTS_DIR:?PLATFORM_CI_SCRIPTS_DIR is required}"

umask 077
WORK_TMP="$(mktemp -d "$RUNNER_TEMP/platform-web-gates.XXXXXXXX")"
trap 'rm -rf -- "$WORK_TMP"' EXIT

exec 3>&1
exec >/dev/null 2>&1
unset GITHUB_ACTIONS

declare -a GATE_ROWS=()

record_gate() {
  local gate="$1"
  local outcome="$2"
  local category="$3"
  local note="$4"
  GATE_ROWS+=("| \`${gate}\` | **${outcome}** | \`${category}\` | ${note} |")
}

flush_summary() {
  local overall="$1"
  {
    printf '### Web Workbench & Headless Browser Smoke Gates (%s)\n\n' "$overall"
    printf '| Gate | Outcome | Failure Category | Redacted Evidence |\n'
    printf '| --- | --- | --- | --- |\n'
    for row in "${GATE_ROWS[@]}"; do
      printf '%s\n' "$row"
    done
    printf '\n'
  } >> "$SUMMARY_FILE"
}

fail_gate() {
  local gate="$1"
  local category="$2"
  local note="$3"
  record_gate "$gate" "FAIL" "$category" "$note"
  flush_summary "FAILED"
  printf '::error::Platform Web CI gate failed (gate=%s, category=%s, detail=%s)\n' "$gate" "$category" "$note" >&3
  exit 1
}

run_private() {
  local log_name="$1"
  local limit="$2"
  shift 2
  env -u GITHUB_ACTIONS -u GITHUB_ENV -u GITHUB_OUTPUT -u GITHUB_PATH -u GITHUB_STEP_SUMMARY -u GITHUB_STATE \
    timeout --kill-after=10s "$limit" "$@" > "$WORK_TMP/$log_name.log" 2>&1
}

# 1. Inspect package.json & enforce frozen dependency installation
if [[ ! -f package.json ]]; then
  fail_gate "web-frozen-deps" "web_dependency_install_failed" "Missing committed package.json"
fi

if ! run_private pkg-manifest 30s bun -e '
  const pkg = await Bun.file("package.json").json();
  const hasScript = (k) => typeof pkg.scripts?.[k] === "string" && pkg.scripts[k].trim() !== "";
  const depFields = ["dependencies", "devDependencies", "optionalDependencies", "peerDependencies"];
  const depCount = depFields.reduce((acc, k) => acc + Object.keys(pkg[k] ?? {}).length, 0);
  const needsInstall = depCount > 0 || Boolean(pkg.workspaces);
  if (!hasScript("test") || !hasScript("build")) process.exit(2);
  console.log(`${needsInstall} ${depCount}`);
'; then
  fail_gate "web-frozen-deps" "web_dependency_install_failed" "package.json missing required test/build scripts or unreadable"
fi
read -r NEEDS_INSTALL DEP_COUNT < "$WORK_TMP/pkg-manifest.log"

if [[ -f bun.lock || -f bun.lockb ]]; then
  if ! run_private web-install 5m bun install --frozen-lockfile; then
    fail_gate "web-frozen-deps" "web_dependency_install_failed" "bun install --frozen-lockfile failed"
  fi
  record_gate "web-frozen-deps" "PASS" "none" "Frozen Bun lockfile verified (${DEP_COUNT} direct dependencies)"
elif [[ -f package-lock.json ]]; then
  if ! run_private web-install 5m npm ci --ignore-scripts --no-audit --no-fund; then
    fail_gate "web-frozen-deps" "web_dependency_install_failed" "npm ci --ignore-scripts failed"
  fi
  record_gate "web-frozen-deps" "PASS" "none" "Frozen npm lockfile verified (${DEP_COUNT} direct dependencies)"
elif [[ "$NEEDS_INSTALL" == "true" ]]; then
  fail_gate "web-frozen-deps" "web_lockfile_missing" "Declared dependencies require a committed lockfile"
else
  record_gate "web-frozen-deps" "PASS" "none" "Frozen zero-dependency manifest verified (0 external npm packages)"
fi
printf 'PASS: web-frozen-deps\n' >&3

# 2. Unit tests (bun run test)
if ! run_private web-test 5m bun run test; then
  fail_gate "web-unit-tests" "web_unit_test_failed" "bun run test failed (raw output withheld)"
fi
record_gate "web-unit-tests" "PASS" "none" "Workspace & baseline TypeScript unit tests passed"
printf 'PASS: web-unit-tests\n' >&3

# 2b. Compile Pocket UI WASM console when web/console-app exists
if [[ -f web/console-app/pocket.json ]]; then
  if ! run_private pocket-console-build 5m bash "$SCRIPTS_DIR/build-pocket-console.sh"; then
    CONSOLE_ERR="$(
      node - "$WORK_TMP/pocket-console-build.log" <<'NODE'
const { readFileSync } = require("node:fs");
const raw = readFileSync(process.argv[2], "utf8");
const clean = raw
  .split(/\r?\n/)
  .map((l) => l.replace(/\/home\/runner\/work\/[^\s"':)]+/g, "<workspace>").trim())
  .filter((l) => l && !l.startsWith("at ") && !l.startsWith("[pocket-agent-hint]"));
const errLines = clean.filter((l) => /(SyntaxError|TypeError|ReferenceError|Error:|build_web:|build_guest:|Unexpected)/i.test(l));
const pick = (errLines.length ? errLines.slice(-6) : clean.slice(-8)).join(" | ").slice(0, 600);
process.stdout.write(pick || "no stderr captured");
NODE
    )"
    fail_gate "pocket-console-build" "pocket_console_build_failed" "Failed compiling Pocket UI web/console-app (${CONSOLE_ERR})"
  fi
  record_gate "pocket-console-build" "PASS" "none" "Compiled \`web/console-app\` to WASM + QuickJS bytecode (\`internal/workspaces/webassets/dist\`)"
  printf 'PASS: pocket-console-build\n' >&3
fi

# 3. Production bundle build (bun run build -> dist/web/{console,ops}/index.html)
rm -rf -- dist/web
if ! run_private web-build 3m bun run build; then
  fail_gate "web-bundle-build" "web_bundle_build_failed" "bun run build failed (raw output withheld)"
fi
for required_asset in dist/web/console/index.html dist/web/ops/index.html dist/web/manifest.json; do
  if [[ ! -s "$required_asset" ]]; then
    fail_gate "web-bundle-build" "web_bundle_build_failed" "Missing or empty build output \`${required_asset}\`"
  fi
done
if [[ -f web/console-app/pocket.json ]]; then
  for console_asset in \
    dist/web/console/assets/boot.js \
    dist/web/console/assets/dist/pocket.config.json \
    dist/web/console/assets/dist/app.qjbc \
    dist/web/console/assets/dist/app.pak \
    dist/web/console/assets/dist/pocket-web.js \
    dist/web/console/assets/dist/engine/pocketjs.wasm; do
    if [[ ! -s "$console_asset" ]]; then
      fail_gate "web-bundle-build" "web_bundle_build_failed" "Missing or empty Pocket console asset \`${console_asset}\`"
    fi
  done
  WEB_SHA256="$(
    cd dist/web &&
    find . -type f | LC_ALL=C sort | xargs sha256sum | sha256sum | awk '{print $1}'
  )"
else
  WEB_SHA256="$(
    cd dist/web &&
    LC_ALL=C sha256sum console/index.html ops/index.html manifest.json | sha256sum | awk '{print $1}'
  )"
fi
record_gate "web-bundle-build" "PASS" "none" "\`dist/web/{console,ops}/index.html\` built (\`sha256:${WEB_SHA256:0:12}…\`)"
printf 'PASS: web-bundle-build (sha256:%s...)\n' "${WEB_SHA256:0:12}" >&3

# 4. Headless Chromium smoke verification (/console and /ops load cleanly with 0 uncaught exceptions)
PW_RUNNER_DIR="$WORK_TMP/pw-runner"
mkdir -p "$PW_RUNNER_DIR"
cat > "$PW_RUNNER_DIR/package.json" <<'JSON'
{"name":"platform-smoke-runner","private":true,"type":"module"}
JSON

if ! run_private pw-driver-install 3m npm --prefix "$PW_RUNNER_DIR" install --no-save --no-audit --no-fund --ignore-scripts playwright-core@1.51.1; then
  fail_gate "web-browser-smoke" "web_browser_smoke_failed" "Failed installing isolated playwright-core driver"
fi

CHROME_BIN=""
for candidate in google-chrome google-chrome-stable chromium chromium-browser; do
  if command -v "$candidate" >/dev/null 2>&1; then
    CHROME_BIN="$(command -v "$candidate")"
    break
  fi
done
if [[ -z "$CHROME_BIN" ]]; then
  export PLAYWRIGHT_BROWSERS_PATH="$WORK_TMP/pw-browsers"
  if ! run_private install-chromium 5m "$PW_RUNNER_DIR/node_modules/.bin/playwright" install --with-deps chromium; then
    fail_gate "web-browser-smoke" "web_browser_smoke_failed" "Failed provisioning headless Chromium on runner"
  fi
fi

cp "$SCRIPTS_DIR/smoke-web-workspaces.mjs" "$PW_RUNNER_DIR/smoke-web-workspaces.mjs"
SMOKE_ARGS=(--web-dir "$PWD/dist/web")
if [[ -n "$CHROME_BIN" ]]; then
  SMOKE_ARGS+=(--chrome-bin "$CHROME_BIN")
fi

if ! run_private web-smoke 3m env PLAYWRIGHT_BROWSERS_PATH="${PLAYWRIGHT_BROWSERS_PATH:-}" \
  node "$PW_RUNNER_DIR/smoke-web-workspaces.mjs" "${SMOKE_ARGS[@]}"; then
  SMOKE_ERR="$(tail -n 3 "$WORK_TMP/web-smoke.log" 2>/dev/null | tr '\n' ' ' | node -e 'process.stdout.write(require("node:fs").readFileSync(0,"utf8").trim().slice(0,500));' || true)"
  fail_gate "web-browser-smoke" "web_browser_smoke_failed" "Headless browser smoke failed on /console or /ops (${SMOKE_ERR:-unknown})"
fi
record_gate "web-browser-smoke" "PASS" "none" "Headless Chromium verified \`/console\` & \`/ops\` (HTTP 200, strict CSP, 0 uncaught exceptions)"
flush_summary "PASSED"
printf 'PASS: web-browser-smoke (/console & /ops)\n' >&3
