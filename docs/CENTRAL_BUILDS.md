# Central Builds in `PocketFlutter/pocket-releases`

`PocketFlutter/pocket-releases` hosts centralized GitHub Actions verification and distribution workflows for private Pocket repositories (`PocketFlutter/Pocket` and `PocketFlutter/pocket-platform`) while keeping private source checkouts, test output, crash diagnostics, and signing credentials confidential.

## Workflow Inventory and Ownership

| Workflow | Purpose | Accepted Source Revisions | Environment & Credentials |
| --- | --- | --- | --- |
| [`pocket-source-ci.yml`](../.github/workflows/pocket-source-ci.yml) | Normal Rust/ASan/JS/Windows/Flutter/Demo/target CI, pre-merge branch gate, commit status callback, and separately dispatched visual/vector/DrawList acceptance | Exact 40-hex SHA on `PocketFlutter/Pocket` `main` or exact tip of canonical `source_branch` | `pocket-source-ci` (`POCKET_SOURCE_SSH_KEY`, optional `POCKET_SOURCE_STATUS_TOKEN`) |
| [`package-registry-release.yml`](../.github/workflows/package-registry-release.yml) | Build, Ed25519-sign, verify, and optionally deploy the official static package registry to GitHub Pages | Exact 40-hex SHA on `PocketFlutter/Pocket` `main` only | `pocket-source-ci` (`POCKET_SOURCE_SSH_KEY`, `POCKET_REGISTRY_SIGNING_KEY`) + `github-pages` |
| [`sdk-packages-release.yml`](../.github/workflows/sdk-packages-release.yml) | Dry-run or publish `@pocketflutter/*` and `@pocketflutter/open-sdk` packages to GitHub Packages | Exact 40-hex SHA on `PocketFlutter/Pocket` `main` only | `pocket-source-ci` (`POCKET_SOURCE_SSH_KEY`, job `GITHUB_TOKEN`) |
| [`web-sdk-release.yml`](../.github/workflows/web-sdk-release.yml) | Build macOS arm64 + Windows x64 standalone Web SDK archives, run clean-consumer smoke acceptance, and publish `sdk-v*` releases | Exact 40-hex SHA on `PocketFlutter/Pocket` `main` only | `pocket-source-ci` (`POCKET_SOURCE_SSH_KEY`, job `GITHUB_TOKEN`) |
| [`studio-native-release.yml`](../.github/workflows/studio-native-release.yml) | Validate packaging plans or build/sign macOS, Windows, and Linux Native Studio installers + OTA bundles (`studio-v*`) | Exact 40-hex SHA on `PocketFlutter/Pocket` `main` only | `studio-native-build` & `studio-native-signing` (`POCKET_SOURCE_SSH_KEY`, `STUDIO_UPDATE_SIGNING_KEY`) |
| [`platform-source-ci.yml`](../.github/workflows/platform-source-ci.yml) | Validate `PocketFlutter/pocket-platform` commits on `main` or canonical `source_branch` | Exact 40-hex SHA on `PocketFlutter/pocket-platform` `main` or canonical `source_branch` tip | `pocket-source-ci` (`POCKET_PLATFORM_SOURCE_SSH_KEY`) |

## Pocket Source CI (`pocket-source-ci.yml`) — R0.1 Gate & Commit Status

- **Protected workflow and Git credential**:
  - Dispatched via `workflow_dispatch` on `refs/heads/main` inside the `main`-restricted `pocket-source-ci` environment.
  - Uses the read-only `POCKET_SOURCE_SSH_KEY` deploy key to check out `PocketFlutter/Pocket` with `persist-credentials: false`.
  - Disables all source/package caches, uploads zero source-derived artifacts, suppresses private command stdout/stderr (`exec >/dev/null 2>&1` with step-name error traps), records redacted per-lane and aggregated outcomes in `$GITHUB_STEP_SUMMARY`, and cleans up `pocket-source` and temporary files with `if: always()`.
- **Two-stage canonical revision gate (`verify-source` + per-runner `*verify_pinned_checkout`)**:
  - `verify-source` validates a full 40-character hexadecimal `source_sha`, checks out `PocketFlutter/Pocket` detached at `source_sha`, and enforces:
    - **Default (`source_branch` omitted)**: `source_sha` must be an ancestor of canonical `refs/remotes/origin/main` (`git merge-base --is-ancestor`).
    - **Trusted pre-merge check (`source_branch` set)**: `source_branch` must pass `git check-ref-format` as a non-`main` canonical branch name (rejecting `main`, `HEAD`, `-*`, `@*`, `refs/*`, `origin/*`, `pull/*`, `pr/*`), and `refs/remotes/origin/<source_branch>^{commit}` on canonical `PocketFlutter/Pocket` must equal `source_sha` at dispatch start.
  - Downstream execution jobs consume `needs.verify-source.outputs.source_sha` and verify detached `HEAD == source_sha` plus canonical branch/main reachability on every runner.
  - Publication workflows (`package-registry-release.yml`, `sdk-packages-release.yml`, `web-sdk-release.yml`, `studio-native-release.yml`) never accept `source_branch` and remain locked strictly to `PocketFlutter/Pocket` `main`.
- **Source commit status & run link callback (`POCKET_SOURCE_STATUS_TOKEN`)**:
  - Configure `POCKET_SOURCE_STATUS_TOKEN` in the `pocket-source-ci` environment using a fine-grained PAT or GitHub App token scoped **only** to `PocketFlutter/Pocket` with `Commit statuses: Read and write`.
  - `verify-source` posts `state=pending` and `report-source-status` (`if: always()`) posts the final `state=success` or `state=failure` with `target_url` pointing to the exact `PocketFlutter/pocket-releases` workflow run:
    - Full CI (`!run_draw_list_benchmark && !run_visual_regression`): `pocket-releases/pocket-source-ci`
    - Optional vector benchmarks (`run_vector_benchmarks=true`): `pocket-releases/vector-benchmarks`
    - Standalone visual regression (`run_visual_regression=true`): `pocket-releases/visual-regression`
    - Standalone DrawList benchmark (`run_draw_list_benchmark=true`): `pocket-releases/draw-list-benchmark`
  - Mode-isolated status contexts ensure standalone benchmark or visual dispatches never overwrite the required `pocket-releases/pocket-source-ci` pre-merge check. Pass `-f require_status_report=true` to verify status delivery end-to-end before enforcing branch protection on `PocketFlutter/Pocket`.

## Direct `workflow_dispatch` Usage (While Source-Event Integration Is Pending)

Actions remain disabled inside `PocketFlutter/Pocket`. Until a GitHub App or webhook forwarder dispatches from source events automatically, trigger runs directly against `PocketFlutter/pocket-releases` `--ref main`:

```sh
# 1. Validate a canonical PocketFlutter/Pocket main commit
gh workflow run pocket-source-ci.yml \
  --repo PocketFlutter/pocket-releases \
  --ref main \
  -f source_sha=<40-hex-main-sha> \
  -f isolate_source_queue=true

# 2. Trusted pre-merge check for a reviewed same-repo Pocket branch tip
gh workflow run pocket-source-ci.yml \
  --repo PocketFlutter/pocket-releases \
  --ref main \
  -f source_sha=<40-hex-branch-tip-sha> \
  -f source_branch=<canonical-branch-name> \
  -f isolate_source_queue=true

# 3. Separately dispatched cloud performance & visual acceptance modes
gh workflow run pocket-source-ci.yml --repo PocketFlutter/pocket-releases --ref main \
  -f source_sha=<40-hex-sha> -f source_branch=<optional-branch> -f run_visual_regression=true
gh workflow run pocket-source-ci.yml --repo PocketFlutter/pocket-releases --ref main \
  -f source_sha=<40-hex-sha> -f source_branch=<optional-branch> -f run_draw_list_benchmark=true
gh workflow run pocket-source-ci.yml --repo PocketFlutter/pocket-releases --ref main \
  -f source_sha=<40-hex-sha> -f source_branch=<optional-branch> -f run_vector_benchmarks=true
```

Physical iOS, Android, and macOS ProMotion hardware traces (`sdk/scripts/measure_device.py` and `demo/js/scripts/profile_macos.sh`) remain separately invoked operator/device acceptance workflows outside public GitHub-hosted runners so device serials and raw system traces stay private.

## Publisher Checkout Re-Verification Before Enforcing Branch Protection

Before enforcing `pocket-releases/pocket-source-ci` as a required status check on `PocketFlutter/Pocket`:

1. Re-verify publisher checkouts on the latest `PocketFlutter/Pocket` `main` SHA in non-publishing mode:
   ```sh
   # Signed 29-package static registry build & Ed25519 verification (no Pages deploy)
   gh workflow run package-registry-release.yml --repo PocketFlutter/pocket-releases --ref main \
     -f source_sha=<40-hex-main-sha> -f deploy_pages=false

   # GitHub Packages staging, tarball parity, and clean-consumer check (dry-run)
   gh workflow run sdk-packages-release.yml --repo PocketFlutter/pocket-releases --ref main \
     -f source_sha=<40-hex-main-sha> -f mode=dry-run -f target=all

   # Native Studio architecture, packager tests, and target matrix plan validation
   gh workflow run studio-native-release.yml --repo PocketFlutter/pocket-releases --ref main \
     -f source_sha=<40-hex-main-sha> -f build_number=999 -f publish_release=false

   # Standalone macOS arm64 + Windows x64 Web SDK build & smoke acceptance (no GitHub Release)
   gh workflow run web-sdk-release.yml --repo PocketFlutter/pocket-releases --ref main \
     -f source_sha=<40-hex-main-sha> -f publish_release=false
   ```
2. Provision `POCKET_SOURCE_STATUS_TOKEN` in `pocket-source-ci` and run `pocket-source-ci.yml` with `-f source_branch=<branch> -f source_sha=<tip-sha> -f require_status_report=true`, confirming `pocket-releases/pocket-source-ci` appears on `GET /repos/PocketFlutter/Pocket/commits/<sha>/status` with the run URL.

## Future `pocket-platform` Builds (R0.2 — Go & Web)

- Centralized Go and Web verification/release workflows for `PocketFlutter/pocket-platform` use the dedicated `POCKET_PLATFORM_SOURCE_SSH_KEY` credential (separate from `POCKET_SOURCE_SSH_KEY`) and isolated publishing/deployment permissions.
- Once Go and Web entry points land on `pocket-platform` `main`, wire frozen-dependency checks (`go mod verify`, `bun install --frozen-lockfile`), disposable PostgreSQL migration checks, race-enabled Go tests, Web bundle build + browser smoke tests, and single-digest staging-to-production promotion under R0.2.
