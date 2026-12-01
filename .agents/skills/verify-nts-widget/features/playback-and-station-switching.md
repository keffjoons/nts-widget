# Playback and station switching

Listeners start NTS 1, NTS 2, or any of the 16 Infinite Mixtapes from the widget, switch directly between stations, pause and resume playback, recover from stream outages, and relaunch the host app without unexpected autoplay.

## Sub-features

- `playback-start-live` transitions from idle to `Connecting NTS 1` immediately and then to `Playing NTS 1` once the engine starts streaming.
- `playback-switch-station` loads the new stream URL and updates shared state from NTS 1 to NTS 2.
- `playback-pause-resume` toggles between `Playing` and `Paused` while keeping the selected station.
- `playback-cold-launch-guard` normalizes a persisted `isPlaying: true` state to `Paused` at host startup so relaunches never autoplay audio.
- `playback-offline-failure` reports `Unavailable` with the failure message while keeping the selected station visible for retry.

## How to get to it (user POV)

- Click the NTS 1 row, the NTS 2 row, or a mixtape icon on the desktop widget dial.
- Click the circular play or stop button in the widget transport row or the center of the dial.
- Press macOS media keys (Play, Pause, Next Track, Previous Track) handled by `HostMediaControls`.
- Relaunch `NTS Radio.app` after playback was active.

## Driving it with verify-nts-widget.sh

Preconditions:

- `verify-nts-widget.sh doctor` printed `doctor: PASS`.
- `OUT_DIR` and `SCRATCH_DIR` point to unique paths outside the repository checkout.

- **Run playback state machine tests.** Execute the full `RadioPlayerServiceTests` suite against the mock playback engine, in-memory store, and reloader double. Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR" --only NTSWidgetHostTests/RadioPlayerServiceTests --only NTSWidgetHostTests/StationTests`. Exit code is `0` and `xcodebuild-test.log` reports 0 failures for both suites.
- **Verify transition logs and result bundle.** Inspect `$OUT_DIR/xcodebuild-test.log` and confirm `testIdleToPlayNTS1`, `testSwitchFromNTS1ToNTS2`, `testPlayingToPaused`, `testPausedToResumed`, `testLaunchDoesNotAutoplayPersistedPlayingState`, and `testFailureTransitionsToErrorIdleState` all passed, and `$OUT_DIR/test-results.xcresult` exists.
- **Capture matching visual states.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh render --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR"`. Open the playing and paused medium captures listed in `$OUT_DIR/previews/manifest.txt` (`01-medium-nts1.png` and `06-medium-mixtape-paused.png` for `hardware`; `01-medium-nts1-playing.png` and `04-medium-mixtape-paused.png` for `two-lane`) to confirm the playing and paused visual states.
- **Clean scratch files.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh cleanup --scratch-dir "$SCRATCH_DIR" --out-dir "$OUT_DIR"`. Verify `$OUT_DIR/xcodebuild-test.log` and `$OUT_DIR/test-results.xcresult` survive cleanup.

## Gotchas

- `RadioPlayerServiceTests` exercises the real `RadioPlayerService` state machine with `MockRadioPlaybackEngine`, so it does not open a live network stream or emit speaker audio.
- `xcodebuild test` launches the debug `NTSWidgetHost.app` test host inside `SCRATCH_DIR/DerivedData`, not `/Applications/NTS Radio.app`. Its XCTest guard skips `RadioPlayerService.shared`, so the test host never writes the installed widget's shared state. Do not kill `/Applications/NTS Radio.app` before or after tests.
- Live audio playback over `AVPlayerEngine` and macOS media key control require a manual check against an installed bundle (`MANUAL_TEST_PLAN.md`) and must be reported as unverified if not run manually.
