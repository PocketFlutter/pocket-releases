# Pocket Source CI in `PocketFlutter/pocket-releases`

The [Pocket Source CI workflow](../.github/workflows/pocket-source-ci.yml) runs Pocket's full source continuous integration, pre-merge branch verification, commit status reporting, and optional performance/visual acceptance suites on GitHub-hosted runners in [`PocketFlutter/pocket-releases`](https://github.com/PocketFlutter/pocket-releases/actions) while keeping the private `PocketFlutter/Pocket` source repository and diagnostics confidential.

## Source-First Provenance and Retained Test Lanes

The retained parent at `../pocketjs_flutter_demo` (excluding `pocket_host/`) contains the early local verification entry points `run_tests.sh`, `tests/verify_architecture.py`, and `test/pocket_38_components_screenshot_test.dart`, and documents local verification in `docs/04_DEVELOPER_GUIDE_AND_VERIFICATION.md`. Those parent verification scripts had no GitHub Actions workflows or cross-repo private source isolation boundaries.

The canonical source repository `PocketFlutter/Pocket` defines the source CI and benchmark coverage in `.github/workflows/ci.yml` and `.github/workflows/vector-benchmark.yml` (documented in [CI gating and batched semantics layout/diffing optimization](CI_AND_SEMANTICS_BATCH_OPTIMIZATION_20261111.md) and [Lantern guest build in CI](LANTERN_CI_GUEST_BUILD.md)). `pocket-source-ci.yml` runs those checks centrally in `PocketFlutter/pocket-releases` (with Actions disabled in `PocketFlutter/Pocket`), preserving every active job, sanitizer, demo check, supported-target check, pinned toolchain version (Node 24, Bun 1.3.9, Rust 1.98.1, Flutter 3.35.7 minimum host-font lane, and `.fvmrc` workspace Flutter), and separately dispatched benchmark suite:

| Job / Lane | Runner | Trigger | Preserved Coverage & Commands |
| --- | --- | --- | --- |
| `verify-source` | `ubuntu-24.04` | Always on dispatch | Validates 40-hex `source_sha`, checks out `PocketFlutter/Pocket` detached, verifies `origin/main` ancestry (or exact canonical `origin/<source_branch>` tip for pre-merge checks), emits mode-scoped `status_context`, and publishes `pending` commit status + run URL when `POCKET_SOURCE_STATUS_TOKEN` is present |
| `architecture-and-rust` | `ubuntu-24.04` | Normal CI dispatch | `python3 sdk/scripts/check_architecture.py`, `python3 sdk/scripts/check_api_docs.py`, `bun sdk/scripts/check_registry_conformance.ts --json`, `prepare_upstream.py`, `cargo clippy --locked --all-targets`, 20-iteration `AddressSanitizer` memory-safety loop (`-Zsanitizer=address`), 20-iteration native teardown stress loop, and redacted `gdb` core crash diagnosis |
| `studio-upgrade-windows` | `windows-2022` | Normal CI dispatch | `timeout-minutes: 10`, job-level `defaults.run.working-directory: pocket-source/sdk` (`shell: bash`), Chocolatey `patch`, `python scripts/prepare_upstream.py`, `npm install --ignore-scripts --legacy-peer-deps`, Playwright Chromium, and `bun@1.4.4` Windows Studio standalone/source upgrade test suite (`POCKET_SOURCE_BUILD=1`) |
| `js-sdk-and-guest` | `ubuntu-24.04` | Normal CI dispatch | Open-platform `launch_permit` + `platform_catalog` JS suites, interactive back-gesture JS suites, `wasm32-unknown-unknown` WebAssembly engine build (`build_web_engine.ts`), release `pocket_probe` and `pocketjs_bytecode` (mirrored to `target/debug/` for uncached fixtures), sparse checkout of `Live2D/CubismNativeSamples` (`b8024738f108e6003e4925193e8d5ec04cd18196`, `Samples/Resources/Hiyori`) with `persist-credentials: false`, standalone Lantern guest build, Linux Studio upgrade suite, `@pocket/open-sdk` client + guest bytecode + deterministic registry checks, isolated `bun scripts/test_js.ts` across all SDK packages/Web/WeChat/scaffold target suites and Editor preview suites, and `bash demo/js/scripts/test_guest.sh` (`POCKET_REQUIRE_REAL=1`) |
| `flutter-host-fonts-minimum-sdk` (`flutter-host-fonts-dart-3.9.2`) | `ubuntu-24.04` | Normal CI dispatch | Flutter `3.35.7` (`stable`), `flutter pub get`, and `flutter test test/pocket_host_fonts_test.dart` in `sdk/packages/pocket_flutter` |
| `flutter-open-platform-host` | `ubuntu-24.04` | Normal CI dispatch | `.fvmrc` Flutter version, `pocket_updates` open-platform trust analyze & tests (`platform_catalog_test.dart`, `launch_permit_test.dart`), `pocket_system` synthetic host catalog/platform data/open-platform host analyze & tests, and P0.4 real-host FFI acceptance (`open_platform_p0_fixture.ts` + `open_platform_real_host_ffi_test.dart` with two downloaded `3p.*` apps, real pointer input, and active/retained revocation) |
| `flutter-sdk-and-demo` | `ubuntu-24.04` | Normal CI dispatch (`needs: [verify-source, js-sdk-and-guest]`) | `.fvmrc` Flutter version, `librsvg2-bin` (`rsvg-convert`) + `svg_fidelity_check.ts`, `flutter pub get --enforce-lockfile` + `flutter analyze` + `flutter test` across `pocket_services`, `pocket_flutter`, `sdk` root, `pocket_system` back-edge regression, Showcase `demo` Flutter host (`POCKET_REQUIRE_REAL=1`), and supported-target host packages (`pocket_bridge`, `pocket_hardware_core`, `pocket_bluetooth`, `pocket_hardware`, `pocket_platform`) |
| `visual-regression` | `ubuntu-24.04` | Normal CI dispatch or `run_visual_regression=true` | Package-level Flutter background FFI visual regression (`pocket_view_background_ffi_test.dart`), native headless `pocket_probe` (`verify-visual`) comparison, and baseline-vs-candidate Flutter Showcase page (`Home`, `Gallery`, `Settings`) pixel comparison |
| `uiui-glass-capture` | `ubuntu-24.04` | Optional (`capture_uiui_glass=true`) | Builds bytecode and the native probe from pinned source, runs the synthetic UiUi fixture suite with locked Playwright Chromium, and uploads individually admitted PNGs for 1 day. Its result counts toward commit status only when explicitly enabled. |
| `rust-and-js-vector-bench` | `ubuntu-24.04` | Optional (`run_vector_benchmarks=true`) | Architecture/API doc checks, `node --check sdk/editor/client/preview.js`, `cargo clippy`, Rust vector unit tests, release `pocket_probe` + `pocketjs_bytecode`, `svg_vector.test.ts`, and `svg_vector_bench.ts` |
| `flutter-vector-bench` | `ubuntu-24.04` | Optional (`run_vector_benchmarks=true`) | `.fvmrc` Flutter version, `rsvg-convert` SVG fidelity fixture generation, `flutter analyze`, and `pocket_vector_benchmark_test.dart` + `pocket_vector_fidelity_test.dart` |
| `retained-draw-list-acceptance` | `ubuntu-24.04` | Optional (`run_draw_list_benchmark=true`) | Architecture/API doc checks, native library unit regressions, and release `retained_draw_list` frame-reuse ablation |
| `report-source-status` | `ubuntu-24.04` | Always on dispatch (`if: always()`, `needs:` all jobs) | Writes aggregated Markdown outcome table to `$GITHUB_STEP_SUMMARY`, posts final commit status + run URL to `PocketFlutter/Pocket`, and enforces overall workflow pass/fail status |

## Visual Regression and Separately Dispatched Performance / Device Acceptance

- **Visual regression (`visual-regression`)**:
  - Runs automatically in normal full CI dispatches and in standalone mode when `run_visual_regression=true` is selected.
  - Compares the candidate revision against `visual_baseline_sha` (verified on `origin/main`) or defaults to `git merge-base <source_sha> refs/remotes/origin/main` for branch tips (`<source_sha>^1` for commits already on `main`).
  - Public logs and `$GITHUB_STEP_SUMMARY` expose only fixed page names (`home`, `gallery`, `settings`, `home-dark`), dimensions, differing/total pixel counts, diff percentages, and bounding boxes. No screenshots, diff heatmaps, or artifacts are uploaded to public Actions storage.
- **Synthetic UiUi glass captures (`capture_uiui_glass`)**:
  - Set this input to `true` on a verified manual dispatch to add the capture job to normal or visual CI. It defaults to `false`.
  - In the run's Artifacts section, download `uiui-materials` and `uiui-controls`. The job admits only `uiui-materials.png` (224×438) and `uiui-controls.png` (1280×404), each within 3 MiB. Both are synthetic fixture images.
  - The controls fixture compiles a synthetic guest with the pinned bytecode compiler, reads actual frames from the native probe and paints those frames with Playwright Chromium. Source revisions must include the synthetic guest fixture to publish captures. The capture job checks the fixtures and uploads each valid PNG produced before any assertion failure. The guest and raw logs stay on the runner.
  - An independent, non-gating step checks legacy WebGL optics, One Verb visuals, UiUi selection and UiUi native suites when present at the pinned source revision. Full SDK CI reruns allowlisted glass suites only after their original run reports a failure. Neither diagnostic changes the original suite result.
- **Cloud performance benchmarks (`run_draw_list_benchmark` & `run_vector_benchmarks`)**:
  - Dispatch `run_draw_list_benchmark=true` for focused native `retained_draw_list` ablation in its own `-draw-list` concurrency group, or pass `run_vector_benchmarks=true` alongside normal CI to run the Rust, JS, and Flutter SVG/PVEC benchmark lanes.
  - To check whether a DrawList regression reproduces on one runner, set `draw_list_baseline_sha` with `run_draw_list_benchmark=true`. Supply a full 40-character hexadecimal commit SHA reachable from canonical `refs/remotes/origin/main` and preceding the candidate in its ancestry. After the normal checks pass, the job requires byte-identical `sdk/native/src/smoke_tests/retained_draw_list.rs` files in both archives before preparing either revision. It builds and warms both independently, then alternates A/B/B/A and B/A/A/B over nine rounds. Each revision contributes 18 samples, each containing 40 reused and 40 regenerated frames. The job reports both medians and flags a timing regression only if the reused median rises by more than both 25% and 25 µs. Missing or invalid samples fail the comparison.
- **Physical device acceptance (`measure_device.py` & `profile_macos.sh`)**:
  - USB/Xcode/ADB physical device refresh-rate, thermal, and frame-pacing captures (`sdk/scripts/measure_device.py`, `demo/js/scripts/profile_macos.sh`, and `demo/js/scripts/profile_official_demos_macos.sh`) stay separately invoked on maintainer hardware rather than public cloud runners, keeping device identifiers and raw OS traces private.

## Security, Confidentiality, and Pre-Merge Commit Status Boundaries

1. **Protected manual dispatch only (`workflow_dispatch` on `main`)**:
   - Triggered exclusively via `workflow_dispatch` with `if: github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main'` inside the `main`-only `pocket-source-ci` environment.
   - Untrusted forks and PR refs cannot trigger private source checkouts or access secrets.
2. **Canonical ref verification (`verify-source` + `*verify_pinned_checkout`)**:
   - `verify-source` requires an exact 40-character hexadecimal `source_sha`. When `source_branch` is omitted, `source_sha` must be an ancestor of `refs/remotes/origin/main`. When `source_branch` is provided, fork/PR/main refs (`main`, `HEAD`, `pull/*`, `pr/*`, `refs/*`, `origin/*`) are rejected and `refs/remotes/origin/<source_branch>^{commit}` must equal `source_sha`.
   - Every downstream runner checks out `needs.verify-source.outputs.source_sha` with `persist-credentials: false` and independently verifies detached `HEAD` and canonical reachability.
3. **Private source and logs stay on runners**:
   - The opt-in UiUi capture job publishes only its two allowlisted synthetic PNGs. It checks regular files, dimensions, size, and image encoding, then rewrites each accepted PNG without metadata. It uploads each file individually with 1-day retention.
   - Source, private diagnostics, raw capture directories and other files stay on the runner. Temporary directories and diff reports are removed at job cleanup.
4. **Suppressed stdout/stderr and safe step summaries**:
   - Private source commands redirect stdout/stderr via `exec 3>&1; trap 'echo "::error::<Step Name> failed" >&3' ERR; exec >/dev/null 2>&1` and clean up `pocket-source` and temporary directories with `if: always()`.
   - Glass diagnostics emit up to three distinct numeric positions per failed suite. Each record includes the suite ID, source ID, line and column. A zero source ID and position mean the failure had no recognized stack location. IDs 1, 2 and 3 locate legacy optics, its Editor suite, and the UiUi WebGL fixture respectively. IDs 4 and 5 locate the synthetic controls scene and upstream reference helper. IDs 6, 7, 8 and 9 locate the UiUi native suite, UiUi selection, their native probe helper, and the One Verb suite. IDs 10 and 11 locate the referenced One Verb Editor suite and native interaction implementation. IDs 12–22 locate auxiliary controls, groups, app bar, flex, alert, sheet, menu, lens, motion, pointer and Showcase glass tests, in that order. Full CI retries only failures from suites present at the verified revision. Diagnostic output omits paths, error text and raw logs.
   - The Showcase guest suites run after the SDK JS suites succeed or fail, provided the job has not been cancelled. Either failure keeps the job red. JS failure details are limited to validated relative suite paths and numeric counts. Showcase failures report the original script exit status, the last observed one-based step ordinal (1–10), and the first recognized error stack location in that step as a module number, line, and column. The same stack can contribute up to three more distinct positions in tracked top-level `*.test.ts` modules, under `caller1` through `caller3`. Module numbers index the pinned checkout’s tracked top-level TypeScript files under `demo/js/tests` in Git path order. Unavailable or out-of-range fields use zero. The raw script output stays in a runner temporary file and is removed at step exit.
   - The native ASan and runtime checks report the failing phase, command exit status, and loop attempt when applicable. A shared classifier emits only fixed categories for sanitizer reports, sanitizer fatal signals, failed tests, compile failures, timeouts, killed commands, and command-launch failures. It can also report Cargo signals 6, 9, or 11. A fatal-signal marker or exit 137 alone does not establish a sanitizer finding or a timeout. Raw logs stay on the runner and are removed when the step exits. The existing core diagnosis keeps its output private.
   - P0.4 real-host failures can report up to two `Host test checkpoints <failure|incomplete> body=N sessions=N cleanup=N teardown=N` records. Visible, non-skipped failures appear first in completion order. Remaining slots can show tests with phase markers and no completion event if the suite already failed. These `incomplete` records describe progress before the reporter lost evidence. Each field keeps the last exact marker in its range for that test: body 1–2, sessions 3–12, cleanup 13–17, and teardown 18–20. Zero means no marker was available, including in older fixtures. A `host close context` category identifies a close-related log match. A `host sessions did not close` category identifies the recognized failure message. Both are diagnostic clues. If the step terminates before the parser runs, it cannot report checkpoints. Test IDs, names, paths, messages and stacks stay private.
   - On a native test failure, the shared diagnostic can also report up to three distinct `Native assertion file=<number> line=<number> column=<number>` records. File numbers are one-based and index the pinned private checkout's tracked Rust paths under `sdk/native/src` and `sdk/native/tests`, sorted by path bytes. A record requires a complete Rust panic header naming a failed test and a valid position in an actual tracked file. When the log does not supply that evidence, no position is printed. These positions are debugging leads. They can identify a helper or an assertion without establishing the root cause. Test names, paths, source and panic messages stay private.
   - The Rust & JS Vector Benchmark preparation step reports `bootstrap`, `bun`, or `npm` with the original failing exit status. Bootstrap also reports a fixed phase (`forward-match`, `forward-apply`, `reverse-verify`, `contract`, or `unknown`). When available, it adds the one-based patch ordinal inferred from completed patch summaries and the first failed GNU patch hunk index and reported line. Zero indicates an unavailable or out-of-range value. The raw bootstrap log stays in a runner temporary file and is deleted when the step exits.
   - Individual lanes append `- **<lane>**: <status>` and `report-source-status` writes the consolidated outcome table to `$GITHUB_STEP_SUMMARY`.
5. **Least-privilege source commit status reporting (`POCKET_SOURCE_STATUS_TOKEN`)**:
   - Set `POCKET_SOURCE_STATUS_TOKEN` in the `pocket-source-ci` environment to a fine-grained PAT or GitHub App token scoped **only** to `PocketFlutter/Pocket` with `Commit statuses: Read and write`.
   - Normal CI reports context `pocket-releases/pocket-source-ci` (`pending` -> `success` / `failure`) with `target_url` linking directly to the `PocketFlutter/pocket-releases` workflow run. Standalone visual (`pocket-releases/visual-regression`), DrawList (`pocket-releases/draw-list-benchmark`), and vector (`pocket-releases/vector-benchmarks`) dispatches report to dedicated contexts so partial runs never satisfy `pocket-releases/pocket-source-ci`.

## Direct Dispatch Commands and Publisher Checkout Re-Verification

### 1. Normal `main` and Pre-Merge Branch Dispatches

```sh
# Canonical PocketFlutter/Pocket main commit check
gh workflow run pocket-source-ci.yml \
  --repo PocketFlutter/pocket-releases \
  --ref main \
  -f source_sha=<40-char-sha-on-Pocket-main> \
  -f isolate_source_queue=true

# Trusted pre-merge check on an exact same-repo Pocket branch tip
gh workflow run pocket-source-ci.yml \
  --repo PocketFlutter/pocket-releases \
  --ref main \
  -f source_sha=<40-char-branch-tip-sha> \
  -f source_branch=<canonical-branch-name> \
  -f isolate_source_queue=true

# Pre-enforcement check requiring live commit status delivery onto PocketFlutter/Pocket
gh workflow run pocket-source-ci.yml \
  --repo PocketFlutter/pocket-releases \
  --ref main \
  -f source_sha=<40-char-branch-tip-sha> \
  -f source_branch=<canonical-branch-name> \
  -f isolate_source_queue=true \
  -f require_status_report=true
```

### 2. Re-Verifying Existing Publication Workflows (`main`-Locked)

All four distribution workflows reuse `POCKET_SOURCE_SSH_KEY`, enforce `PocketFlutter/Pocket` `main` ancestry, redact private source output, and support non-publishing verification runs before enforcing branch protection or cutting releases:

- **Signed package registry** ([`package-registry-release.yml`](../.github/workflows/package-registry-release.yml)): `-f source_sha=<main-sha> -f deploy_pages=false`
- **GitHub Packages (`@pocketflutter/*` & `@pocketflutter/open-sdk`)** ([`sdk-packages-release.yml`](../.github/workflows/sdk-packages-release.yml)): `-f source_sha=<main-sha> -f mode=dry-run -f target=all` (or `-f target=open-sdk`)
- **Standalone Web SDK (`darwin-arm64` & `win32-x64`)** ([`web-sdk-release.yml`](../.github/workflows/web-sdk-release.yml)): `-f source_sha=<main-sha> -f publish_release=false`
- **Native Pocket Studio installers & signed OTA** ([`studio-native-release.yml`](../.github/workflows/studio-native-release.yml)): `-f source_sha=<main-sha> -f build_number=<positive-int> -f publish_release=false`

### 3. Staged Automatic Source Event Integration (Next Step After R0.1)

Once a GitHub App or event forwarder receives `push` and same-repository `pull_request` (`opened`, `synchronize`, `reopened`) events from `PocketFlutter/Pocket`, it can dispatch `pocket-source-ci.yml` on `PocketFlutter/pocket-releases` `main` with `source_sha`, `source_branch` (for PR head branches in `PocketFlutter/Pocket`), `isolate_source_queue=true`, and `require_status_report=true`, using the same `verify-source` gate and `pocket-releases/pocket-source-ci` commit status context.
