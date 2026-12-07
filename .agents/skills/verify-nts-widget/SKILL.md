---
name: verify-nts-widget
description: "Verify the NTS Radio macOS host app and WidgetKit extension with isolated Xcode tests and headless medium and large widget PNGs. Use when checking playback transitions, URL action routing, metadata decoding, shared state persistence, or widget layout changes without touching /Applications/NTS Radio.app."
---

# Verify NTS Radio widget

Run this skill to prove changes in `keffjoons/nts-widget` against the real `NTSWidgetHost` test suite and the real `TunerWidgetView` preview renderer. Read `features/README.md` before targeted runs to pick the matching feature recipe.

This project ships a headless macOS host app (`NTSWidgetHost`, distributed as `NTS Radio.app`) and a WidgetKit extension (`NTSWidgetExtension`) supporting `systemMedium` and `systemLarge`. Automated verification runs shell commands and static PNG captures only. Never drive macOS desktop UI or Notification Center automatically, and never touch `/Applications/NTS Radio.app` or `scripts/build-install.sh`.

## Launch

This repo has no long-lived dev server. Each verification run builds into a unique disposable scratch directory outside the checkout and writes proof artifacts into a unique persistent directory outside the checkout.

Run the full isolated verification cycle in one command from the repository root:

```bash
.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh run
```

To choose explicit output paths outside the repository checkout, pass `--out-dir` and `--scratch-dir`:

```bash
RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)-$(git rev-parse --short HEAD)-$$"
.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh run \
	--out-dir "$HOME/Documents/Codex/verify-nts-widget/$RUN_ID" \
	--scratch-dir "${TMPDIR:-/tmp}/verify-nts-widget-scratch-$RUN_ID"
```

Every `xcodebuild` and `xcrun swiftc` step sets `DEVELOPER_DIR` (default `/Applications/Xcode.app/Contents/Developer`). A build is ready for driving when `doctor` prints `doctor: PASS` and exits `0`.

Isolation rules apply to every command in this skill:

- Never run `scripts/build-install.sh`, `lsregister`, `killall`, or `open -a "/Applications/NTS Radio.app"`.
- Never write build outputs, result bundles, or preview PNGs inside the git checkout. The script rejects any `--out-dir` or `--scratch-dir` inside the repository.
- Never stop or replace `/Applications/NTS Radio.app`.

When you run individual subcommands instead of `run`, finish with the cleanup command in `Cleanup` after both passing and failing attempts.

## Doctor

Run this read-only check first before testing or whenever a build behaves unexpectedly:

```bash
.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh doctor
```

`doctor` verifies each prerequisite without modifying files or processes:

1. Full Xcode `xcodebuild` and `xcrun swiftc` exist under `DEVELOPER_DIR`.
2. `NTSWidgetHost.xcodeproj`, `scripts/render-v2.swift`, the seven shared preview sources, and 16 PNG files under `NTSWidgetExtension/MixtapeIcons/` exist, and `preview_layout` names a known widget layout (`hardware` or `two-lane`).
3. `NTSWidgetHost/NTSWidgetHostApp.swift` skips host services when `XCTestConfigurationFilePath` is set (`xctest_host_guard: ok`).
4. `NTSWidgetHost/NTSWidgetHost.entitlements` and `NTSWidgetExtension/NTSWidgetExtension.entitlements` contain no profile-dependent keys (`application-identifier`, `team-identifier`, `keychain-access-groups`, `application-groups`), and the extension keeps `com.apple.security.app-sandbox`.
5. `NTSWidgetHost/Info.plist` declares the `ntsradio` URL scheme.
6. Git branch, `HEAD` SHA, dirty file count, and read-only status of `/Applications/NTS Radio.app` print cleanly.

`doctor` exits `0` and prints `doctor: PASS` when the checkout is ready to verify.

## Drive

Drive the app through `verify-nts-widget.sh` subcommands. Use a fresh `RUN_ID` per run so concurrent worktrees never collide.

Run the complete `NTSWidgetHostTests` suite for the checkout:

```bash
RUN_ID="$(date -u +%Y%m%dT%H%M%SZ)-$(git rev-parse --short HEAD)-$$"
OUT_DIR="$HOME/Documents/Codex/verify-nts-widget/$RUN_ID"
SCRATCH_DIR="${TMPDIR:-/tmp}/verify-nts-widget-scratch-$RUN_ID"

.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test \
	--out-dir "$OUT_DIR" \
	--scratch-dir "$SCRATCH_DIR"
```

Run a single test class or method with `--only` (repeatable):

```bash
.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test \
	--out-dir "$OUT_DIR" \
	--scratch-dir "$SCRATCH_DIR" \
	--only NTSWidgetHostTests/RadioPlayerServiceTests
```

`test` refuses to start unless `NTSWidgetHostApp.init()` begins with a live `if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { ... return }` guard ahead of any host service. `scripts/check_xctest_guard.py` strips Swift comments and string literals first, so a commented-out, nested, `#if`-wrapped, or late guard fails. The `return` itself must be unconditional: one inside a nested `if`, `guard`, loop, `switch`, `do`, closure, or `#if` region of the guard body fails. Hosted tests launch the debug host app from `$SCRATCH_DIR/DerivedData`; the guard keeps that process from creating `RadioPlayerService.shared`, which would otherwise write the installed widget's shared state file. `test` fails unless `xcodebuild-test.log` contains the guard's `host services skipped for XCTest` line, fails if any test was skipped, and prints the final `Executed N tests` summary.

Build and run the renderer for the current checkout:

```bash
.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh render \
	--out-dir "$OUT_DIR" \
	--scratch-dir "$SCRATCH_DIR"
```

See `features/README.md` for per-feature recipes covering layout, playback transitions, URL routing and state sync, and live metadata decoding.

`render` compiles `scripts/render-v2.swift` with the checkout's `Shared/` sources so the PNGs come from the extension's `TunerWidgetView`. It selects the expected PNG set from `Shared/TunerChrome.swift`. The `enum LiveLane` declaration selects `two-lane`, and `var usesContainerShape` selects `hardware` on older checkouts. The command fails for an unknown layout, a failed compile or render, an existing preview set, or any missing, empty, unexpected, or incorrectly sized preview file.

## Evidence

Default evidence lives under `$HOME/Documents/Codex/verify-nts-widget/<run-id>` (outside the repository checkout) so logs, result bundles, and PNGs remain readable after cleanup.

A complete `run` produces these artifacts inside `$OUT_DIR`:

- `doctor.log` records the read-only environment, entitlement, and git check.
- `xcodebuild-test.log` records full `xcodebuild test` output and pass counts.
- `test-results.xcresult` holds the Xcode result bundle for the test run.
- `build-preview.log` records the renderer and compiler output.
- `render-preview.log` records the PNG paths and pixel sizes printed by the renderer.
- `previews/manifest.txt` names the layout, then lists every rendered PNG with verified byte size and `sips` pixel dimensions.
- `alignment/align-*.png` holds copies of alignment probe PNGs emitted by `FirstLineCenterAlignmentTests`.

The `hardware` layout (the Atonemo faceplate with the AirPlay picker) produces six PNGs:

- `previews/01-medium-nts1.png` (`676x296`) shows medium playing NTS 1.
- `previews/02-medium-mixtape.png` (`676x296`) shows medium playing Island Time.
- `previews/03-large-nts1.png` (`676x708`) shows large playing NTS 1.
- `previews/04-large-mixtape.png` (`676x708`) shows large playing Island Time.
- `previews/05-large-volume-low.png` (`676x708`) shows large playing Sheet Music. The fixture sets 20% volume, but this faceplate has no volume slider, so the PNG does not show volume.
- `previews/06-medium-mixtape-paused.png` (`676x296`) shows medium with Island Time paused.

The `two-lane` layout (the simplified faceplate whose readout always shows NTS 1 over NTS 2) produces 16 PNGs. Medium files measure `688x328` and large files `688x688`, matching the macOS 26 desktop sizes at 2x with a 28 pt continuous outer radius:

- `01-medium-nts1-playing.png` and `10-large-nts1-playing.png` show NTS 1 playing.
- `02-medium-nts2-playing.png` and `11-large-nts2-playing.png` show NTS 2 playing a rebroadcast, with the active track on the dial strip.
- `03-medium-mixtape-playing.png` and `12-large-mixtape-playing.png` show Island Time playing.
- `04-medium-mixtape-paused.png` and `13-large-mixtape-paused.png` show Island Time paused.
- `05-medium-idle.png` shows idle with the dial on Poolside. `15-large-idle.png` shows idle with the dial on Feelings.
- `06-medium-short-titles.png` shows a centered title by itself on NTS 1 and a title with a location underneath on NTS 2.
- `07-medium-long-and-missing.png` and `14-large-long-and-missing.png` show a truncated NTS 1 title above its detail and a `Live radio` fallback on NTS 2.
- `08-medium-long-title-no-detail.png` shows a long title wrapping and truncating on its second line.
- `09-medium-mixtape-connecting.png` shows a mixtape connecting.
- `16-large-nts1-failed.png` shows the NTS 1 row reading `No signal — tap to retry`.

Both lanes show their live titles in every capture, and no mixtape name appears in the readout. Both sizes use a static title and optional detail. Medium uses 8 pt titles and 7 pt details in Departure Mono. Large keeps 11 pt titles and 9 pt details. Mixtape, idle, and paused timelines are a single entry dated now, refreshing after 15 minutes. A playing or connecting live channel also inserts the dates from `RebroadcastTrack.transitionDates`, and the refresh follows the last of those dates when that is sooner than 15 minutes. Host state changes can still request a reload.

Proof standards:

- Inspect every changed or newly generated preview PNG directly before calling visual work verified.
- Check both the command exit code and the executed test count in `xcodebuild-test.log`.
- Confirm `git status --porcelain` stays clean after running verification.
- Keep `scripts/render-v2.swift` bound to the shared `TunerWidgetView` so previews use the same view as the extension. When a branch changes the fixture list, update the matching `EXPECTED_*_PREVIEWS` array in `verify-nts-widget.sh` and the file list in this skill. `scripts/check_preview_catalog.py` checks that the three lists match.
- Static PNG renders and unit tests do not verify live macOS WidgetKit registration, `chronod` reloads, desktop vibrancy, or real audio streaming over `AVPlayer`. Report those manual checks from `MANUAL_TEST_PLAN.md` as unverified unless a human runs them on an installed bundle.

## Cleanup

Remove only the disposable scratch directory (`DerivedData` and the compiled `render-preview` binary) after running `build-preview`, `test`, or `render` separately:

```bash
.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh cleanup \
	--scratch-dir "$SCRATCH_DIR" \
	--out-dir "$OUT_DIR"
```

The `run` subcommand executes this cleanup automatically on both success and failure through an `EXIT` trap. Every subcommand canonicalizes `--scratch-dir` (resolving symlinks such as `/tmp` and missing leaves) and uses only the canonical path afterwards. It refuses any `..` component, any symlink component other than a system alias leading to a temp root (such as `/tmp` or `/var`), `/`, `$HOME`, `/tmp`, `/private/tmp`, `$TMPDIR`, the repository, anything inside or containing the repository, anything inside or containing `--out-dir`, and anything not strictly inside `/private/tmp` or `$TMPDIR`. Cleanup uses Python's `shutil.rmtree` after these checks. It never kills processes by name and never touches `/Applications/NTS Radio.app`.

After cleanup, verify that `$OUT_DIR/xcodebuild-test.log`, `$OUT_DIR/test-results.xcresult`, and `$OUT_DIR/previews/manifest.txt` still exist on disk.

## Helpers

Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh --help` for the command and flag reference. Use `build-preview` to compile `scripts/render-v2.swift` without capturing PNGs.
