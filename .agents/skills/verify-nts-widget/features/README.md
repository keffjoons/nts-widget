# NTS Radio widget verification map

This directory is the maintained source for verifying user-facing behavior in `nts-widget`. Read this index before running checks, then follow the matching feature file.

## Baseline preconditions

- Run commands from the `nts-widget` repository root on macOS 14 or newer with full Xcode installed at `/Applications/Xcode.app/Contents/Developer` (or set `DEVELOPER_DIR`).
- Set a unique `RUN_ID`, a persistent `OUT_DIR` under `$HOME/Documents/Codex/verify-nts-widget/$RUN_ID`, and a disposable `SCRATCH_DIR` under `${TMPDIR:-/tmp}/verify-nts-widget-scratch-$RUN_ID`.
- Keep both `OUT_DIR` and `SCRATCH_DIR` outside the repository checkout.
- Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh doctor` and require `doctor: PASS`.
- Never run `scripts/build-install.sh`, never modify or stop `/Applications/NTS Radio.app`, and never edit the live container file at `~/Library/Containers/com.calebsmiler.NTSWidget.NTSWidgetExtension/Data/Library/Application Support/NTSWidgetHost/sharedPlayerState.json`.

## Driving conventions

- Start every feature recipe after `doctor` reports `doctor: PASS`.
- Treat every command and `--only` identifier as literal.
- Run every test and preview capture through `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh`.
- Use a fresh `OUT_DIR` per `test` invocation because `xcodebuild` refuses to overwrite an existing `test-results.xcresult` bundle.
- Run `cleanup --scratch-dir "$SCRATCH_DIR" --out-dir "$OUT_DIR"` after standalone subcommands, even when a step fails. Do not delete proof artifacts in `OUT_DIR`.

## Proof and skip reporting

- Record the exact command, exit code, and absolute paths to `xcodebuild-test.log`, `test-results.xcresult`, `render-preview.log`, and rendered PNGs.
- Open and visually inspect every generated PNG rather than relying only on file existence or dimensions.
- Confirm `git status --porcelain` is unchanged after verification finishes.
- Report live desktop WidgetKit rendering, Notification Center vibrancy, and live audio streaming over `AVPlayer` as manual-only checks from `MANUAL_TEST_PLAN.md` unless a human ran them against an installed app bundle.
- Never report a skipped manual check as verified through unit tests or static PNG renders.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior. It then uses four H2 sections in this order:

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with verify-nts-widget.sh` starts with `Preconditions:` and pairs each check with an exact command and observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

## Features

- [Widget Tuner layout](./widget-tuner-layout.md) covers medium and large renders for the `hardware` and `two-lane` faceplate layouts, plus the `two-lane` marquee motion frames.
- [Playback and station switching](./playback-and-station-switching.md) covers NTS 1 and NTS 2 live playback, 16 mixtapes, pause and resume, cold-launch autoplay prevention, and offline error recovery.
- [Widget URL actions and state sync](./widget-url-actions-and-state-sync.md) covers `ntsradio://` link encoding, host-only playback enforcement, entitlements, and cross-process state file round-trips.
- [Live metadata and alignment](./live-metadata-and-alignment.md) covers HTML entity decoding for NTS show titles, cache bypass for live metadata requests, and first-line cap-midpoint symbol alignment.
