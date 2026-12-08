# Pocket Platform Source CI & Digest Promotion (`platform-source-ci.yml`)

[`platform-source-ci.yml`](../.github/workflows/platform-source-ci.yml) executes centralized Go, disposable PostgreSQL, contract schema compatibility, Web workbench, headless browser smoke, and build-once digest promotion pipelines in [`PocketFlutter/pocket-releases`](https://github.com/PocketFlutter/pocket-releases/actions) for the private `PocketFlutter/pocket-platform` repository (Open Platform **R0.2**, tracking issue [`PocketFlutter/Pocket#59`](https://github.com/PocketFlutter/Pocket/issues/59)).

## 1. Credential & Permission Isolation

| Boundary | Enforcement |
| --- | --- |
| **Workflow default permissions** | Top-level `permissions: {}` grants zero implicit scopes to any job. |
| **Platform-only source credential** | Platform check and build jobs (`verify-source`, `go-postgres-contracts`, `web-bundle-and-smoke`, `package-release`) read `PocketFlutter/pocket-platform` exclusively via `secrets.POCKET_PLATFORM_SOURCE_SSH_KEY` (`persist-credentials: false`) and never access `POCKET_SOURCE_SSH_KEY`. |
| **Isolated Web SDK toolchain job** | `pocket-web-toolchain` runs only when `web/console-app/pocket.json` exists; it holds only `secrets.POCKET_SOURCE_SSH_KEY`, never accesses `PocketFlutter/pocket-platform` or deployment credentials, and stages only the public-safe distributable Web SDK toolchain (`tools/` + `sdk/{scripts,packages}`). |
| **Check vs. Publish separation** | Check jobs (`workflow-selftest`, `verify-source`, `pocket-web-toolchain`, `go-postgres-contracts`, `web-bundle-and-smoke`, `report-source-status`) run with `permissions: { contents: read }` only. Only `package-release` (gated to `refs/heads/main` + `inputs.publish_release` + canonical `pocket-platform` `main` SHA) receives `packages: write`, `id-token: write`, and `attestations: write`. |
| **Deployment credential isolation** | Build and test jobs hold **zero** staging or production deployment credentials. `promote-staging` runs in `environment: platform-staging` and `promote-production` runs in human-approval-gated `environment: platform-production`; neither job has `POCKET_PLATFORM_SOURCE_SSH_KEY`, checks out private source, or rebuilds artifacts. |

## 2. Verification Gates

### Canonical Source Gate (`verify-source`)
- Validates a 40-character hexadecimal `source_sha` (and optional `pocket_sdk_sha`) and checks out `PocketFlutter/pocket-platform` detached at `HEAD == source_sha`.
- Detects `web/console-app/pocket.json` to select `pocket-ui-wasm` vs `legacy-html` console mode (`has_pocket_console_app`).
- **Main mode (`source_branch` empty)**: requires `git merge-base --is-ancestor <source_sha> refs/remotes/origin/main`.
- **Pre-merge PR/branch mode (`source_branch` set, optional `source_pr`)**: rejects `main`, `HEAD`, `refs/*`, `origin/*`, `pull/*`, `pr/*`, `-*`, and `@*`, and requires `refs/remotes/origin/<source_branch>^{commit} == <source_sha>`.
- Optionally posts `pending` -> `success` / `failure` commit status (`pocket-releases/platform-source-ci`) back to `PocketFlutter/pocket-platform` when `POCKET_PLATFORM_STATUS_TOKEN` is configured.

### Isolated Pocket Web SDK Toolchain (`pocket-web-toolchain`)
- Triggered only when `has_pocket_console_app == 'true'` (skipped cleanly for legacy `pocket-platform` commits).
- Checks out `PocketFlutter/Pocket` at `inputs.pocket_sdk_sha` (or canonical `main` HEAD), verifies main ancestry, builds `pocketjs_bytecode`, `pocket_probe`, and `pocketjs.wasm` / `pocket-web.js`, and stages only the public-safe distributable subset (`tools/` + `sdk/{package.json,LICENSE,scripts,packages}` excluding `test`/`tests`/`node_modules`, zero private Rust/Flutter source) into the short-lived `pocket-web-toolchain` artifact (`retention-days: 1`).

### Go, Disposable PostgreSQL & Contract Gates (`go-postgres-contracts`)
Executed by [`.github/scripts/platform/run-go-gates.sh`](../.github/scripts/platform/run-go-gates.sh) against a disposable `postgres:16-alpine` service container (`--tmpfs /var/lib/postgresql/data:rw`):
1. **Frozen Go dependencies**: `go mod download`, `go mod verify`, and `git diff --exit-code -- go.mod go.sum`.
2. **Idempotent PostgreSQL migrations (x2)**: runs `go run -mod=readonly ./cmd/pocket-platform migrate --database-url "$POCKET_PLATFORM_TEST_DATABASE_URL"` twice and asserts identical applied versions, SHA-256 checksums, and timestamps across both runs.
3. **Contract self-check & SDK compatibility**: runs `go run -mod=readonly ./cmd/pocket-platform contracts-check` against both `./contracts/platform` and the mirrored [`Pocket/sdk/contracts/platform/`](../.github/contracts/platform/README.md) schemas, plus [`.github/scripts/platform/check-contracts-compat.mjs`](../.github/scripts/platform/check-contracts-compat.mjs) for canonical AST and 35-code error enum parity.
4. **Race + live PostgreSQL integration tests**: runs `POCKET_PLATFORM_TEST_DATABASE_URL="$POCKET_PLATFORM_TEST_DATABASE_URL" POCKET_PLATFORM_REQUIRE_POSTGRES_TESTS=1 go test -mod=readonly -race -v ./...` (`GOFLAGS="-p=1 -count=1"`) and verifies live PostgreSQL suites execute without skipping.
5. **Production binary build**: runs `go build -mod=readonly -trimpath -o dist/pocket-platform ./cmd/pocket-platform` and verifies the compiled CLI against `./contracts/platform`.

### Web Workbench & Headless Browser Smoke Gates (`web-bundle-and-smoke`)
Executed by [`.github/scripts/platform/run-web-gates.sh`](../.github/scripts/platform/run-web-gates.sh), [`.github/scripts/platform/build-pocket-console.sh`](../.github/scripts/platform/build-pocket-console.sh), and [`.github/scripts/platform/smoke-web-workspaces.mjs`](../.github/scripts/platform/smoke-web-workspaces.mjs):
1. **Frozen dependency gate**: enforces `bun install --frozen-lockfile` (or `npm ci --ignore-scripts`) when a lockfile is present, rejects declared dependencies missing a committed lockfile (`web_lockfile_missing`), and verifies zero-dependency manifests cleanly.
2. **Unit tests**: runs `bun run test`.
3. **Pocket UI WASM console build (when `web/console-app/pocket.json` exists)**: compiles `web/console-app` via `sdk/scripts/build_web.ts` into `internal/workspaces/webassets/dist` (`pocket.config.json`, `app.qjbc`, `app.pak`, `pocket-web.js`, `engine/pocketjs.wasm`).
4. **Production bundle build**: runs `bun run build` and verifies non-empty `dist/web/console/index.html`, `dist/web/ops/index.html`, `dist/web/manifest.json` (plus `dist/web/console/assets/**` when `web/console-app` is present).
5. **Headless Chromium smoke verification**: serves `dist/web` on loopback with production CSP headers (`'wasm-unsafe-eval'` in Pocket UI mode) and loads `/console` (`data-workspace="developer-console"`) and `/ops` (`data-workspace="operations-admin"`) in headless Chromium via `playwright-core`, asserting HTTP `200`, non-blank `<canvas>` + navigation links (Pocket UI mode) or rendered controls (legacy mode), and `0` uncaught exceptions, console errors, or failed requests.

## 3. Build-Once Digest Promotion Pipeline

When dispatched on `refs/heads/main` with `publish_release=true` (strictly forbidden for `source_branch` / `source_pr` pre-merge runs):
1. **`package-release` (`package-release-once`)**: compiles `web/console-app` into `internal/workspaces/webassets/dist` before `go build` (so `//go:embed` embeds real WASM/QJBC/PAK), builds static Linux `pocket-platform`, `dist/web`, and the zero-shell `FROM scratch` OCI image ([`.github/scripts/platform/Dockerfile.release`](../.github/scripts/platform/Dockerfile.release)) **once**, emitting immutable `image_digest` (`sha256:...`), `binary_sha256`, `web_bundle_sha256`, and `contracts_sha256` without uploading raw private artifacts to public Actions storage.
2. **`promote-staging` (`environment: platform-staging`)**: consumes `needs.package-release.outputs.image_digest` and `web_bundle_sha256` and rolls out that exact digest using staging-scoped credentials (`PLATFORM_STAGING_DEPLOY_URL`, `PLATFORM_STAGING_DEPLOY_TOKEN`).
3. **`promote-production` (`environment: platform-production`, manual reviewer approval required)**: asserts `needs.promote-staging.outputs.promoted_image_digest == needs.package-release.outputs.image_digest` before promoting the identical digest to production (`PLATFORM_PRODUCTION_DEPLOY_URL`, `PLATFORM_PRODUCTION_DEPLOY_TOKEN`).

## 4. Redaction & Stable Failure Categories

Because `PocketFlutter/pocket-releases` is a public repository, all private-source steps execute under `exec 3>&1; exec >/dev/null 2>&1` with `GITHUB_ACTIONS` and `GITHUB_*` command files stripped from child processes, caches disabled (`cache: false`), zero private artifact uploads, and `if: always()` workspace/temp cleanup. Public logs and `$GITHUB_STEP_SUMMARY` emit only redacted status tables and stable failure categories:

- `input_validation_failed`
- `source_checkout_or_ancestry_invalid`
- `go_dependency_freeze_failed`
- `postgres_migration_initial_failed`
- `postgres_migration_idempotency_failed`
- `contracts_selfcheck_failed`
- `contracts_sdk_compat_failed`
- `go_race_or_postgres_test_failed`
- `go_binary_build_failed`
- `web_lockfile_missing`
- `web_dependency_install_failed`
- `web_unit_test_failed`
- `pocket_console_build_failed`
- `web_bundle_build_failed`
- `web_browser_smoke_failed`
- `release_package_failed`
- `staging_promotion_failed`
- `production_promotion_failed`

## 5. Dispatch Examples

```bash
# Canonical main commit CI check
gh workflow run platform-source-ci.yml \
  --repo PocketFlutter/pocket-releases \
  --ref main \
  -f source_sha=<40-char-sha-on-pocket-platform-main>

# Pre-merge canonical PR branch check
gh workflow run platform-source-ci.yml \
  --repo PocketFlutter/pocket-releases \
  --ref main \
  -f source_sha=<40-char-branch-tip-sha> \
  -f source_branch=<canonical-branch-name> \
  -f source_pr=<pr-number> \
  -f isolate_source_queue=true

# Build once (digest dry-run verification without live deploy)
gh workflow run platform-source-ci.yml \
  --repo PocketFlutter/pocket-releases \
  --ref main \
  -f source_sha=<40-char-sha-on-pocket-platform-main> \
  -f publish_release=true
```
