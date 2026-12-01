# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

A native macOS app (`NTSWidgetHost`) plus WidgetKit extension (`NTSWidgetExtension`) that plays the NTS 1 / NTS 2 live streams and the 16 NTS mixtapes from a desktop widget styled as the Atonemo x NTS hardware player. macOS 14+. Unofficial fan project.

**Scope is deliberately locked:** two widget families (`systemMedium`, `systemLarge`), the two live channels plus the 16 mixtapes on the dial ring, play/pause on the dial cap, and a per-app AirPlay output picker in the bottom-right corner. No search, no menu bar UI, no other widget sizes. Don't expand this without being asked. See `docs/atonemo-redesign-2026-11-29/TRACKER.md` for the redesign.

## Commands

`xcode-select` on this machine points at CommandLineTools, so **every `xcodebuild` invocation needs `DEVELOPER_DIR`**:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# Build host + embedded extension
xcodebuild -project NTSWidgetHost.xcodeproj -scheme NTSWidgetHost -configuration Debug build

# Run unit tests
xcodebuild -project NTSWidgetHost.xcodeproj -scheme NTSWidgetHost \
  -destination 'platform=macOS' test

# Package a distributable Release zip (handles DEVELOPER_DIR itself)
./scripts/package-release.sh 1.0.2
./scripts/package-release.sh 1.0.2 --publish   # + gh release create/upload
```

Run a single test with `-only-testing:NTSWidgetHostTests/<Class>/<method>`. The test target builds against the host app via `TEST_HOST`/`BUNDLE_LOADER`, and `@testable import` needs `ENABLE_TESTABILITY`, which the project-level Debug config sets.

### Verifying the installed widget

Xcode rebuilds are *not* enough — the desktop widget can keep running stale code and a stale copy from `/Applications`. `./scripts/build-install.sh` does the whole cycle: it stops the old host and extension, reinstalls, re-registers, relaunches, and exits 1 unless the relaunched host is a new PID (not one it stopped), runs the installed binary (`ps -ww -o comm=`), and started strictly after **both** the install timestamp and the installed binary's mtime (UTC `lstart` vs epoch seconds; it waits out the mtime's second before launching so the two never collide). Around that it is fail-closed: `pgrep` errors abort instead of reading as "nothing running", survivors of a 3 s `SIGTERM` get `SIGKILL`, and it re-checks that zero `NTSWidgetHost` / `NTSWidgetExtension` processes exist immediately before `rm -rf` / `ditto`. It builds with `CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO` (re-signing with the checked-in entitlements if `get-task-allow` still appears) and fails unless `codesign --verify --deep --strict` passes, the installed host has empty entitlements and the extension has only `com.apple.security.app-sandbox = true`. By hand:

```bash
rm -rf "/Applications/NTS Radio.app"
ditto dist/stage/"NTS Radio.app" "/Applications/NTS Radio.app"
# Replacing the bundle DEREGISTERS the extension — pluginkit will report no
# match and the widget stays blank until LaunchServices re-registers it.
/System/Library/Frameworks/CoreServices.framework/Versions/Current/Frameworks/LaunchServices.framework/Versions/Current/Support/lsregister -f -R "/Applications/NTS Radio.app"
pluginkit -m -i com.calebsmiler.NTSWidget.NTSWidgetExtension -vvv   # must print the extension
killall NTSWidgetExtension NTSWidgetHost NotificationCenter chronod
open -a "/Applications/NTS Radio.app"   # must succeed; a spawn failure means an entitlement problem
```

Two diagnostics worth knowing, both learned the hard way:

- `open -a` failing with `Launchd job spawn failed` / POSIX 163 means AMFI rejected the code signature — almost always a profile-dependent entitlement (see signing invariants), not a UI bug. A blank black widget is the user-visible symptom.
- **`log show` does not reliably persist this app's `Logger` output on macOS 26** — it can return zero lines for a process that is demonstrably running, so absence of logs proves nothing. Use `log stream` while reproducing, or check `pgrep -fl "NTS Radio.app"` to confirm the host and extension are actually alive.

`MANUAL_TEST_PLAN.md` is the manual acceptance checklist (widget add, station switch, pause/resume, offline failure path).

## Architecture

Three targets share one source tree: `Shared/` compiles into both the host app and the extension; `NTSWidgetHost/` is host-only (playback); `NTSWidgetExtension/` is the widget UI.

### Process split — the central constraint

**All audio playback lives in the host app process. The widget extension must never own AVPlayer, network, or state writes.**

- **Widget controls are `Link(destination:)` to `ntsradio://` URLs, not App Intents.** A tap goes through LaunchServices, launches the hidden host if needed, and is handled by `WidgetActionURLHandler` (an `NSApplicationDelegate` on the host), which calls `RadioPlayerService`. `WidgetAction` in `Shared/` encodes and parses those URLs, and the scheme is declared in `NTSWidgetHost/Info.plist` — the two must stay in sync or taps silently do nothing.

  This is not a style choice. App Intents cannot work in this build: performing one needs an XPC connection to `com.apple.linkd.mediator`, and `linkd` refuses it for an app with no code-signing identity — the tap dies with `Unable to get synchronousRemoteObjectProxy` and `perform()` is never called. Acquiring an identity means shipping restricted entitlements, which AMFI SIGKILLs (exit 137) without a valid profile, and this team's profiles last 7 days. Both verified on macOS 26.6.2. `PlayStationIntent` / `TogglePlaybackIntent` still exist and are still host-routed, but **nothing invokes them**; they would only become usable on a paid team.

  A consequence worth knowing: an `NSApplicationDelegate` is required rather than SwiftUI's `onOpenURL`, because the app's only scene is `Settings`, which is never instantiated while it runs headless.
- The host is headless: `LSUIElement = YES` plus `NSApplication.setActivationPolicy(.accessory)`, so no Dock icon or window. `ContentView` exists but is not presented (scene is `Settings { EmptyView() }`).
- `PlaybackControllerLocator.controller` defaults to `HostRequiredPlaybackController`, which deliberately does nothing but re-read shared state and log an error. `NTSWidgetHostApp.init` swaps in `RadioPlayerService.shared`. If an intent ever executes in the extension, it fails inertly instead of trying to stream audio in a transient WidgetKit process.
- The extension entitlements intentionally omit `com.apple.security.network.client`.

`NTSWidgetProvider` must stay side-effect-free: `getSnapshot` returns a static idle entry immediately (gallery/drag-add stability), `getTimeline` only reads shared state. Adding network fetches, state writes, AVPlayer, or infinite animations to provider/render paths has previously frozen the widget sidebar / Notification Center hard enough to require a system restart.

### Signing invariants — read before touching entitlements

This project is signed by a **free** Apple team, whose provisioning profiles last **7 days**. Any *profile-dependent* entitlement therefore becomes a time bomb: once the profile expires, AMFI refuses to spawn the process, `open` fails with `Launchd job spawn failed` (POSIX 163), and the widget renders as an **empty black rectangle**. This is exactly how 1.0.1 broke — built 2026-07-28, profile expired 2026-08-04, dead for every downloader a week later.

The rules that follow, all verified on macOS 26.6.2:

- **Never ship `com.apple.application-identifier`, `com.apple.developer.team-identifier`, `keychain-access-groups`, or `com.apple.security.application-groups`**, and never embed a `embedded.provisionprofile`. `package-release.sh` fails the build if any of them survive.
- **The widget extension must keep `com.apple.security.app-sandbox`.** macOS refuses to register an unsandboxed app extension — `pluginkit -m -i com.calebsmiler.NTSWidget.NTSWidgetExtension` reports no match and the widget never loads. Plain `app-sandbox` needs no profile, so it is expiry-safe.
- **The host app is deliberately unsandboxed** (empty entitlements). That is what lets it reach into the extension's container, and it needs no entitlement for network or AVPlayer.
- Signing is `CODE_SIGN_STYLE = Manual` with `CODE_SIGN_IDENTITY = "-"` (ad-hoc) and an empty `DEVELOPMENT_TEAM`, so Xcode never fetches a profile.

Only revisit this if the project moves to a *paid* team with a registered capability — and then verify the build still launches more than 7 days after signing.

### Shared state transport is a file in the extension's container

`SharedPlayerStateFileStore` keeps the JSON-encoded `SharedPlayerState` at:

```
~/Library/Containers/com.calebsmiler.NTSWidget.NTSWidgetExtension/Data/
    Library/Application Support/NTSWidgetHost/sharedPlayerState.json
```

The two processes are asymmetric, and that asymmetry picks the path: the extension is sandboxed so it can only reach its own container, while the unsandboxed host can reach anywhere. The extension's container is therefore the only directory both can agree on. **The host writes; the extension only reads** — which is also required by the side-effect-free provider rule below.

The home directory is resolved from the **passwd database**, not `NSHomeDirectory()` or `FileManager.urls(for:in:)`. Those are redirected into the container inside a sandboxed process, so using them would make the extension compute a doubled container path and silently read a different file than the host wrote.

Every sandbox-scoped alternative (app groups, team-prefixed keychain access groups, `UserDefaults(suiteName:)`) needs a profile-dependent entitlement, so none of them are available here.

### Playback state machine

`RadioPlayerService` (host, `@MainActor`) owns `AVPlayerEngine` and is the only writer of shared state.

- `AVPlayerEngine` publishes `RadioEngineState` (`idle/connecting/playing/paused/failed`) via KVO on `timeControlStatus`, `rate`, and item `status`. It pauses before `replaceCurrentItem` and forces `.connecting` on load, because `timeControlStatus` can briefly report `.playing` for a freshly replaced item; `play()` deliberately does not evaluate state in the same runloop tick.
- `apply(_:)` dedupes equivalent states (ignoring `updatedAt`) before persisting and reloading. **Fire at most one widget reload per meaningful transition** — chronod budgets reloads, and bursts cause *later* provider runs, not sooner. `WidgetReloader` calls only `reloadTimelines(ofKind:)`, never also `reloadAllTimelines()`.
- On host launch, a persisted `isPlaying == true` is normalized to paused so a cold launch or rebuild never auto-starts audio, and the engine volume resets to `1.0` (macOS and AirPlay own output volume; `ntsradio://volume` URLs remain supported in `RadioPlayerService.adjustVolume(delta:)`).
- `ntsradio://airplay` opens `AirPlayRoutePickerPresenter` (host-only, `NTSWidgetHostApp.swift`), a transient borderless floating `NSPanel` hosting an `AVRoutePickerView` bound directly to `RadioPlayerService.routingPlayer` (`AVPlayer.allowsExternalPlayback = true`). That routes only NTS Radio audio to the chosen AirPlay output without switching system-wide macOS audio.
- `NTSLiveMetadataService` (host-only, from `nts.live/api/v2/live`) fetches both live channels at host startup, and merged titles avoid bumping `metadataUpdatedAt` when unchanged. Two non-obvious requirements: the API returns **HTML-escaped** titles (`GOD&#039;S WAITING ROOM`), decoded at the boundary by `decodingHTMLEntities()` so escaped text never reaches shared state; and the request sets `.reloadIgnoringLocalCacheData`, because the response carries `Cache-Control: max-age=900` and `URLSession.shared` was observed replaying a 40-minute-old title into the widget. The endpoint also sits behind CloudFront, so the origin value itself can still lag.
- `RadioPlayerService` starts one host-side metadata task. It schedules the next fetch 15 s after the earlier of the two channels' show ends, with a 30 s floor and 5 min cap. A failed request or decode preserves both titles and ignores expired stored ends when scheduling the retry. With no usable end time it retries in 5 min. Unchanged results cost no write or reload. The task continues during idle, pause, mixtape playback, and stream failures. Deinit cancels the task and prevents a late result from writing state. Responses merge into the latest playback state. The separate playback generation still drops stale engine callbacks. Tests inject the clock and sleeper. Hosted XCTest skips production service startup to protect the desktop widget's shared state.
- `HostMediaControls` wires `MPRemoteCommandCenter` (play/pause/toggle, and next/previous track cycles between the two stations) and mirrors state into `MPNowPlayingInfoCenter`.

The widget's visual layer derives a `TunerSnapshot` (`Shared/TunerChrome.swift`) from `SharedPlayerState`: `failed` when `statusText == "Unavailable"` or `lastError` is non-empty; `isConnecting` when `isPlaying` and `statusText` starts with `Connecting`, otherwise `isPlaying` follows the state. A live `dialedMixtape` falls back to Poolside, and volume goes through `clampedVolume`.

### Widget layout invariants

All faceplate geometry (full-width plates, dial ring, the 16 glyph targets, the top-right mixtape LED, and the bottom-right AirPlay button target) lives in one `FaceplateLayout` in `Shared/TunerChrome.swift`. The views draw from it and `FaceplateLayoutTests` asserts against it, so the tested frames are the rendered frames. Keep it that way. The tests check that plates span the full widget width with no side gutter, that the 16 glyph targets are pairwise disjoint (`mixtapeKeySide` trims itself where the medium ring is tight), and that the bottom-right AirPlay button stays inside `dialFrame` and never overlaps any of the 16 mixtape targets in either size. Outer rim beveling lives on `TunerWidgetView` using `ContainerRelativeShape` in WidgetKit (continuous 22 pt rounded rectangle in previews) so it follows the widget corners cleanly.

The readout box is `ReadoutLayout` (same file): two permanent lanes, NTS 1 (red cue) over NTS 2 (bone cue), in every state, never a mixtape name. `ReadoutLayout.overflows` measures a title with CoreText against `laneWidth`; only an overflowing title slides, right to left, via `LiveMarquee`. The provider's `LiveMarqueeSchedule` emits one timeline entry per 2 s step across the 15-minute window when any lane overflows, otherwise one entry. Steps count from the reference date so reloads continue the loop. Each step animates linearly for 2 s (WidgetKit's cap) and a loop's wrap swaps view identity with matching offset transitions so it reads as seamless. Reduce Motion keeps titles still and tail-truncated. `scripts/render-v2.swift` pins `MarqueePosition.progress` to render exact frames.

Render paths are static drawing only. The only I/O is `TunerArtwork`: local bundled artwork only (bundled PNG glyphs and named-image fallbacks; zero network I/O, timers, infinite animations, or host IPC).

`.containerBackgroundRemovable(false)` and `.contentMarginsDisabled()` are on the widget configuration to stop the desktop/vibrant rendering path from replacing the custom background and drifting the margins.

`Shared/FirstLineCenterAlignment.swift` (and `FirstLineCenterAlignmentTests`) is left over from the pre-redesign status line; the faceplate does not use it.

## Identifiers

- App bundle id `com.calebsmiler.NTSWidget`; extension `com.calebsmiler.NTSWidget.NTSWidgetExtension`
- Widget kind `NTSWidget` (`AppConstants.widgetKind`); the extension scheme sets `_XCWidgetKind=NTSWidget`
- URL scheme `ntsradio` (`AppConstants.urlScheme`), declared in `NTSWidgetHost/Info.plist` under `CFBundleURLTypes`; the host target uses that explicit plist (not `GENERATE_INFOPLIST_FILE`) because `CFBundleURLTypes` cannot be expressed as an `INFOPLIST_KEY_*` setting
- The extension bundle id also names the sandbox container the shared state file lives in, so `AppConstants.widgetExtensionBundleIdentifier` must match the extension target's `PRODUCT_BUNDLE_IDENTIFIER`
- No team id is set anywhere; builds are ad-hoc signed on purpose (see signing invariants)
- Distribution app is renamed **NTS Radio** at package time; bundle id is unchanged

## Docs

`NTS_WIDGET_WORKFLOW.md` is a chronological decision log **including superseded decisions** — entries are marked `Status: Superseded`, so read dates and status before treating one as current. `LLM_PROJECT_HANDOFF.md` is the architecture snapshot and should be updated after architecture changes.
