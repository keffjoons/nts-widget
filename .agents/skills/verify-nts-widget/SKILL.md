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
2. `NTSWidgetHost.xcodeproj`, the selected preview renderer, the seven shared preview sources, and 16 PNG files under `NTSWidgetExtension/MixtapeIcons/` exist. Check the `preview_renderer` line for the selected script.
3. `NTSWidgetHost/NTSWidgetHost.entitlements` and `NTSWidgetExtension/NTSWidgetExtension.entitlements` contain no profile-dependent keys (`application-identifier`, `team-identifier`, `keychain-access-groups`, `application-groups`), and the extension keeps `com.apple.security.app-sandbox`.
4. `NTSWidgetHost/Info.plist` declares the `ntsradio` URL scheme.
5. Git branch, `HEAD` SHA, dirty file count, and read-only status of `/Applications/NTS Radio.app` print cleanly.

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

Build and run the renderer for the current checkout:

```bash
.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh render \
	--out-dir "$OUT_DIR" \
	--scratch-dir "$SCRATCH_DIR"
```

See `features/README.md` for per-feature recipes covering layout, playback transitions, URL routing and state sync, and live metadata decoding.

Both renderers compile against the checkout's shared widget sources. If `TunerWidgetView` declares `usesContainerShape` in `Shared/TunerChrome.swift`, the verifier selects `scripts/render-v2.swift`. That renderer passes `usesContainerShape: false` to draw the hardware rim offscreen. The original Tuner layout uses `scripts/render-preview.swift`. Each `render` call compiles a fresh binary.

## Evidence

Default evidence lives under `$HOME/Documents/Codex/verify-nts-widget/<run-id>` (outside the repository checkout) so logs, result bundles, and PNGs remain readable after cleanup.

A complete `run` produces these artifacts inside `$OUT_DIR`:

- `doctor.log` records the read-only environment, entitlement, and git check.
- `xcodebuild-test.log` records full `xcodebuild test` output and pass counts.
- `test-results.xcresult` holds the Xcode result bundle for the test run.
- `build-preview.log` records the selected renderer and compiler output.
- `render-preview.log` records the PNG paths and pixel sizes printed by the renderer.
- `previews/manifest.txt` lists every rendered PNG with verified byte size and `sips` pixel dimensions.
- `alignment/align-*.png` holds copies of alignment probe PNGs emitted by `FirstLineCenterAlignmentTests`.

The original Tuner layout produces seven PNGs:

- `previews/nts-widget-medium.png` (`676x296`) shows `systemMedium` playing NTS 1 live.
- `previews/nts-widget-large.png` (`676x708`) shows `systemLarge` playing NTS 1 live with ring icons visible.
- `previews/nts-widget-medium-mixtape.png` (`676x296`) shows `systemMedium` playing the Poolside mixtape.
- `previews/nts-widget-large-mixtape.png` (`676x708`) shows `systemLarge` playing the Poolside mixtape.
- `previews/nts-widget-medium-paused.png` (`676x296`) shows `systemMedium` paused with the play glyph active.
- `previews/nts-widget-medium-unavailable.png` (`676x296`) shows `systemMedium` in the offline unavailable state (`Couldn't connect` and `Tap to try again.`).
- `previews/nts-widget-large-dots.png` (`676x708`) shows `systemLarge` with `showsIcons: false` (dots-only dial).

The hardware layout produces six PNGs:

- `previews/01-medium-nts1.png` (`676x296`) shows medium playing NTS 1.
- `previews/02-medium-mixtape.png` (`676x296`) shows medium playing Island Time.
- `previews/03-large-nts1.png` (`676x708`) shows large playing NTS 1.
- `previews/04-large-mixtape.png` (`676x708`) shows large playing Island Time.
- `previews/05-large-volume-low.png` (`676x708`) shows large playing Sheet Music at 20% volume.
- `previews/06-medium-mixtape-paused.png` (`676x296`) shows medium with Island Time paused.

Proof standards:

- Inspect every changed or newly generated preview PNG directly before calling visual work verified.
- Check both the command exit code and the executed test count in `xcodebuild-test.log`.
- Confirm `git status --porcelain` stays clean after running verification.
- Keep both renderers bound to the shared `TunerWidgetView` so previews use the same view as the extension.
- Static PNG renders and unit tests do not verify live macOS WidgetKit registration, `chronod` reloads, desktop vibrancy, or real audio streaming over `AVPlayer`. Report those manual checks from `MANUAL_TEST_PLAN.md` as unverified unless a human runs them on an installed bundle.

## Cleanup

Remove only the disposable scratch directory (`DerivedData` and the compiled `render-preview` binary) after running `build-preview`, `test`, or `render` separately:

```bash
.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh cleanup \
	--scratch-dir "$SCRATCH_DIR" \
	--out-dir "$OUT_DIR"
```

The `run` subcommand executes this cleanup automatically on both success and failure through an `EXIT` trap. `cleanup` refuses to delete `/`, `$HOME`, anything inside the repository, or anything overlapping `--out-dir`. It never kills processes by name and never touches `/Applications/NTS Radio.app`.

After cleanup, verify that `$OUT_DIR/xcodebuild-test.log`, `$OUT_DIR/test-results.xcresult`, and `$OUT_DIR/previews/manifest.txt` still exist on disk.

## Helpers

Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh --help` for the command and flag reference. Use `build-preview` to compile the selected SwiftUI renderer without capturing PNGs.
