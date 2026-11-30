# Widget URL actions and state sync

Widget taps reach the headless host app through `ntsradio://` URLs rather than App Intents, and the host app writes `SharedPlayerState` JSON into the widget extension sandbox container so the read-only extension always displays the latest player state.

## Sub-features

- `url-action-roundtrip` encodes and parses `ntsradio://play?station=<id>` for all 18 stations and `ntsradio://toggle` while rejecting unknown schemes, hosts, or stations.
- `host-only-playback` keeps `HostRequiredPlaybackController` inert outside the host process so the extension never writes shared state or starts audio.
- `shared-file-roundtrip` persists `SharedPlayerState` atomically to JSON, loads it cleanly from a separate store instance, and recovers from missing or corrupt files by returning `.idle()`.
- `container-path-and-signing` targets `~/Library/Containers/com.calebsmiler.NTSWidget.NTSWidgetExtension/Data/Library/Application Support/NTSWidgetHost/sharedPlayerState.json` using the real home directory while keeping expiry-safe entitlements.

## How to get to it (user POV)

- Click any station button, mixtape icon, or play button on the desktop widget to trigger a `ntsradio://` link through LaunchServices.
- Wait for the widget timeline to refresh from `sharedPlayerState.json` after the host updates playback state.
- Run `verify-nts-widget.sh doctor` and targeted `WidgetActionTests`, `IntentTests`, and `SharedPlayerStateFileStoreTests` to verify the contract headlessly.

## Driving it with verify-nts-widget.sh

Preconditions:

- `verify-nts-widget.sh doctor` printed `doctor: PASS` (confirming `ntsradio` in `NTSWidgetHost/Info.plist`, `com.apple.security.app-sandbox` in `NTSWidgetExtension/NTSWidgetExtension.entitlements`, and zero profile-dependent entitlements).
- `OUT_DIR` and `SCRATCH_DIR` point to unique paths outside the repository checkout.

- **Check URL scheme and entitlement invariants.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh doctor`. Confirm `entitlements_profile_check: ok`, `extension_sandbox: ok`, `url_scheme: ok (ntsradio)`, and `doctor: PASS`.
- **Run URL, intent, and file store tests.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR" --only NTSWidgetHostTests/WidgetActionTests --only NTSWidgetHostTests/IntentTests --only NTSWidgetHostTests/SharedPlayerStateFileStoreTests`. Exit code is `0`, with 5 `WidgetActionTests`, 4 `IntentTests`, and 5 `SharedPlayerStateFileStoreTests` passing.
- **Inspect proof log.** Check `$OUT_DIR/xcodebuild-test.log` to confirm `testDefaultLocationIsInsideTheWidgetExtensionContainer`, `testStateRoundTripsThroughAFreshStoreInstance`, `testCorruptFileLoadsIdleRatherThanCrashing`, and `testPlayActionRoundTripsPerStation` all passed.
- **Clean scratch files.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh cleanup --scratch-dir "$SCRATCH_DIR" --out-dir "$OUT_DIR"`. Confirm `$OUT_DIR/xcodebuild-test.log` and `$OUT_DIR/test-results.xcresult` remain intact.

## Gotchas

- `SharedPlayerStateFileStoreTests` writes only to per-test temporary directories under `NSTemporaryDirectory()` and deletes them in `tearDownWithError()`. Never point tests or scripts at the user's real `sharedPlayerState.json`.
- Opening a live `ntsradio://` URL with `open` on macOS routes through LaunchServices to `/Applications/NTS Radio.app`, which mutates the user's running player. Never invoke `open "ntsradio://..."` during automated verification.
- Adding `com.apple.security.application-groups`, `keychain-access-groups`, or `com.apple.application-identifier` breaks ad-hoc distribution after 7 days; `doctor` fails immediately if any appear in entitlements.
