#!/usr/bin/env bash
# Redacted Go + Disposable PostgreSQL + Contract Schema Compatibility CI Gates
# Executes inside platform-source with stdout/stderr suppressed from public logs.

set -euo pipefail

SUMMARY_FILE="${GITHUB_STEP_SUMMARY:?GITHUB_STEP_SUMMARY is required}"
SCRIPTS_DIR="${PLATFORM_CI_SCRIPTS_DIR:?PLATFORM_CI_SCRIPTS_DIR is required}"
SDK_CONTRACTS_DIR="${PLATFORM_SDK_CONTRACTS_DIR:?PLATFORM_SDK_CONTRACTS_DIR is required}"
DB_URL="${POCKET_PLATFORM_TEST_DATABASE_URL:?POCKET_PLATFORM_TEST_DATABASE_URL is required}"

umask 077
WORK_TMP="$(mktemp -d "$RUNNER_TEMP/platform-go-gates.XXXXXXXX")"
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
    printf '### Go, Disposable PostgreSQL & Contract Gates (%s)\n\n' "$overall"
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
  printf '::error::Platform Go CI gate failed (gate=%s, category=%s)\n' "$gate" "$category" >&3
  exit 1
}

run_private() {
  local log_name="$1"
  local limit="$2"
  shift 2
  env -u GITHUB_ACTIONS -u GITHUB_ENV -u GITHUB_OUTPUT -u GITHUB_PATH -u GITHUB_STEP_SUMMARY -u GITHUB_STATE \
    timeout --kill-after=10s "$limit" "$@" > "$WORK_TMP/$log_name.log" 2>&1
}

# 1. Frozen Go dependency graph verification (go mod verify)
if [[ ! -f go.mod || ! -f go.sum ]]; then
  fail_gate "go-mod-verify" "go_dependency_freeze_failed" "Missing committed go.mod or go.sum"
fi
if ! run_private go-mod-download 3m go mod download ||
   ! run_private go-mod-verify 2m go mod verify ||
   ! run_private go-mod-diff 30s git diff --exit-code -- go.mod go.sum; then
  fail_gate "go-mod-verify" "go_dependency_freeze_failed" "Module download, cryptographic checksum verify, or lock drift check failed"
fi
record_gate "go-mod-verify" "PASS" "none" "Frozen \`go.mod\` / \`go.sum\` cryptographic verification passed"
printf 'PASS: go-mod-verify\n' >&3

# 2. Disposable PostgreSQL versioned migrations x2 (idempotency verification)
if ! run_private migrate-pass1 2m go run -mod=readonly ./cmd/pocket-platform migrate --database-url "$DB_URL"; then
  fail_gate "postgres-migrate-pass1" "postgres_migration_initial_failed" "Initial PostgreSQL schema migration failed"
fi
if ! run_private migrate-pass2 2m go run -mod=readonly ./cmd/pocket-platform migrate --database-url "$DB_URL"; then
  fail_gate "postgres-migrate-pass2" "postgres_migration_idempotency_failed" "Second PostgreSQL schema migration failed"
fi
if ! MIGRATION_COUNT="$(
  node - "$WORK_TMP/migrate-pass1.log" "$WORK_TMP/migrate-pass2.log" <<'NODE'
const { readFileSync } = require("node:fs");
function extractJson(path) {
  const lines = readFileSync(path, "utf8").trim().split(/\r?\n/).reverse();
  for (const line of lines) {
    if (line.trim().startsWith("{")) return JSON.parse(line);
  }
  throw new Error("missing_json");
}
const p1 = extractJson(process.argv[2]);
const p2 = extractJson(process.argv[3]);
if (p1.ok !== true || p2.ok !== true || !Array.isArray(p1.applied) || p1.applied.length < 2) {
  process.exit(1);
}
if (JSON.stringify(p1.applied) !== JSON.stringify(p2.applied)) {
  process.exit(1);
}
process.stdout.write(String(p1.applied.length));
NODE
)"; then
  fail_gate "postgres-migrate-idempotency" "postgres_migration_idempotency_failed" "Applied migration state or checksums differed across two runs"
fi
record_gate "postgres-migrate-x2" "PASS" "none" "Idempotent PostgreSQL migrations verified twice (${MIGRATION_COUNT} versions)"
printf 'PASS: postgres-migrate-x2 (%s versions)\n' "$MIGRATION_COUNT" >&3

# 3. Contract self-check & Pocket SDK schema compatibility verification
if ! run_private contracts-self 2m go run -mod=readonly ./cmd/pocket-platform contracts-check --contracts-dir ./contracts/platform; then
  fail_gate "contracts-check" "contracts_selfcheck_failed" "Go contracts-check failed on ./contracts/platform"
fi
if ! run_private contracts-sdk-go 2m go run -mod=readonly ./cmd/pocket-platform contracts-check --contracts-dir "$SDK_CONTRACTS_DIR"; then
  fail_gate "contracts-sdk-compat" "contracts_sdk_compat_failed" "Go contracts-check rejected canonical Pocket SDK contracts"
fi
if ! run_private contracts-sdk-diff 1m node "$SCRIPTS_DIR/check-contracts-compat.mjs" \
  --platform-dir ./contracts/platform \
  --sdk-dir "$SDK_CONTRACTS_DIR"; then
  fail_gate "contracts-sdk-compat" "contracts_sdk_compat_failed" "Schema AST or error-code enum diverged from Pocket/sdk/contracts/platform"
fi
SCHEMA_META="$(node -e 'const d=JSON.parse(require("node:fs").readFileSync(process.argv[1],"utf8")); process.stdout.write(`${d.verifiedSchemas} schemas, ${d.errorCodesCount} error codes`);' "$WORK_TMP/contracts-sdk-diff.log")"
record_gate "contracts-check" "PASS" "none" "Verified against \`Pocket/sdk/contracts/platform\` (${SCHEMA_META})"
printf 'PASS: contracts-check (%s)\n' "$SCHEMA_META" >&3

OVERALL_STATUS=0

# 4. Go race + live PostgreSQL control-plane & RBAC fail-closed test suite
# GOFLAGS="-p=1 -count=1" disables test caching and serializes cross-package
# execution against the shared disposable PostgreSQL schema while keeping -race active.
if ! run_private go-test-race 10m env \
  GOFLAGS="-p=1 -count=1" \
  POCKET_PLATFORM_TEST_DATABASE_URL="$DB_URL" \
  POCKET_PLATFORM_REQUIRE_POSTGRES_TESTS=1 \
  go test -mod=readonly -race -v ./...; then
  TEST_SUMMARY="$(
    node - "$WORK_TMP/go-test-race.log" <<'NODE'
const { readFileSync } = require("node:fs");
const log = readFileSync(process.argv[2], "utf8");
const passCount = (log.match(/^--- PASS: /gm) || []).length;
const failCount = (log.match(/^--- FAIL: /gm) || []).length;
const failedNames = [...log.matchAll(/^--- FAIL: ([^\s(]+)/gm)].map((m) => m[1]).slice(0, 10);
const failedPkgs = [...log.matchAll(/^FAIL\s+([^\s\t]+)/gm)].map((m) => m[1]).slice(0, 6);
const detail = failedNames.length ? `failed=[${failedNames.join(", ")}]` : (failedPkgs.length ? `pkgs=[${failedPkgs.join(", ")}]` : "build_or_panic");
process.stdout.write(`Go -race/PostgreSQL suite failed (${passCount} passed, ${failCount} failed; ${detail}; raw output withheld)`);
NODE
  )"
  record_gate "go-test-race-postgres" "FAIL" "go_race_or_postgres_test_failed" "$TEST_SUMMARY"
  printf '::error::Platform Go CI gate failed (gate=go-test-race-postgres, category=go_race_or_postgres_test_failed, summary=%s)\n' "$TEST_SUMMARY" >&3
  OVERALL_STATUS=1
elif ! TEST_COUNTS="$(
  node - "$WORK_TMP/go-test-race.log" <<'NODE'
const { readFileSync } = require("node:fs");
const log = readFileSync(process.argv[2], "utf8");
const passMatches = log.match(/^--- PASS: /gm) || [];
const failMatches = log.match(/^--- FAIL: /gm) || [];
const hasPgHttp = /^--- PASS: TestControlPlaneIntegration_Postgres\b/m.test(log);
const hasPgMig = /^--- PASS: TestPostgresMigrationsIdempotencyAndDriftGuard\b/m.test(log);
if (failMatches.length > 0 || !hasPgHttp || !hasPgMig) {
  process.exit(1);
}
process.stdout.write(`${passMatches.length} tests passed (live PostgreSQL suites verified)`);
NODE
)"; then
  record_gate "go-test-race-postgres" "FAIL" "go_race_or_postgres_test_failed" "Required live PostgreSQL integration tests did not execute cleanly"
  printf '::error::Platform Go CI gate failed (gate=go-test-race-postgres, category=go_race_or_postgres_test_failed)\n' >&3
  OVERALL_STATUS=1
else
  record_gate "go-test-race-postgres" "PASS" "none" "${TEST_COUNTS}"
  printf 'PASS: go-test-race-postgres (%s)\n' "$TEST_COUNTS" >&3
fi

# 5. Production binary build & compiled CLI self-verification
mkdir -p dist
if ! run_private go-build 3m go build -mod=readonly -trimpath -o dist/pocket-platform ./cmd/pocket-platform ||
   [[ ! -x dist/pocket-platform ]]; then
  record_gate "go-build" "FAIL" "go_binary_build_failed" "Failed building dist/pocket-platform binary"
  printf '::error::Platform Go CI gate failed (gate=go-build, category=go_binary_build_failed)\n' >&3
  OVERALL_STATUS=1
elif ! run_private go-bin-contracts 1m ./dist/pocket-platform contracts-check --contracts-dir ./contracts/platform; then
  record_gate "go-build" "FAIL" "go_binary_build_failed" "Compiled dist/pocket-platform failed post-build contracts-check"
  printf '::error::Platform Go CI gate failed (gate=go-build, category=go_binary_build_failed)\n' >&3
  OVERALL_STATUS=1
else
  BIN_SHA256="$(sha256sum dist/pocket-platform | awk '{print $1}')"
  record_gate "go-build" "PASS" "none" "\`dist/pocket-platform\` built and verified (\`sha256:${BIN_SHA256:0:12}…\`)"
  printf 'PASS: go-build (sha256:%s...)\n' "${BIN_SHA256:0:12}" >&3
fi

if [[ "$OVERALL_STATUS" -ne 0 ]]; then
  flush_summary "FAILED"
  exit "$OVERALL_STATUS"
fi

flush_summary "PASSED"
