# NTS Widget Project Handoff (for LLM continuation)
Updated: 2026-11-30 (Atonemo hardware redesign, per-app AirPlay, live rollover refresh)
Repo root: see the working checkout; see CLAUDE.md for build/verify commands

## 1) Project objective
Build a native macOS widget for live NTS radio with:
- Two widget families: `systemMedium`, `systemLarge` (Atonemo x NTS hardware faceplate, full-width clean shell edges; see `docs/atonemo-redesign-2026-11-29/TRACKER.md`)
- Stations: `NTS 1`, `NTS 2` and the 16 NTS mixtapes on the dial ring
- Controls: channel buttons, mixtape glyphs, play/pause on the dial cap, per-app AirPlay output picker
- No search, no menu bar app surface

## 2) Current state summary
- Visual design is customized to match the external handoff aesthetic.
- Widget interaction uses `ntsradio://` URL links opened through LaunchServices and handled by the host
  (`WidgetActionURLHandler`). App Intents are NOT used: `linkd` refuses the required XPC connection for an
  app with no code-signing identity, and acquiring one needs restricted entitlements that AMFI SIGKILLs
  without a profile (this free team's profiles last 7 days). The intent types remain but are unused.
- Host app is headless (`LSUIElement = YES`, `.accessory`) and does not present a normal window.
- Shared state is persisted as an atomic JSON file inside the widget extension's sandbox container.
- Signing carries NO profile-dependent entitlements and no embedded provisioning profile: the free team's
  profiles expire in 7 days and an expired profile makes AMFI refuse to spawn the app, which renders the
  widget as a blank black rectangle (this broke 1.0.1). The extension keeps `app-sandbox` because macOS
  will not register an unsandboxed extension; the host is unsandboxed so it can write the state file.
- Widget gallery snapshots are intentionally static; timeline reloads read shared state only. Provider code must not fetch network data, write state, create AVPlayer, or run host sync work.

## 3) Architecture
### 3.1 Targets
- `NTSWidgetHost` (macOS app target)
- `NTSWidgetExtension` (WidgetKit extension target)
- `NTSWidgetHostTests` (unit tests)

### 3.2 Core shared contract (Shared/)
- `Station`: station enum + stream URL mapping.
- `SharedPlayerState`: shared state model (`currentStation`, `isPlaying`, `statusText`, `lastError`, `updatedAt`, `dialedMixtape`, `volume`). Decoding is hand-written so files missing `dialedMixtape` (defaults to `.poolside`) or `volume` (defaults to `1.0`, clamped 0...1) still load.
- `Station.atonemoDialOrder`: clockwise ring order of the 16 mixtapes on the faceplate, matched by glyph to the NTS artwork. Display only; `Station.mixtapes` keeps API order for `steppedMixtape`.
- `PlaybackControlling`: protocol for playback actions.
- `SharedPlayerStateFileStore`: file-backed persistence in the extension container.
- `WidgetAction`: encodes/parses the `ntsradio://` control URLs (the live mechanism).
- `PlayStationIntent` + `TogglePlaybackIntent`: legacy App Intents, retained but unused.
- `WidgetReloader`: timeline refresh helper.
- `PlaybackControllerLocator`: runtime-selected playback controller.

### 3.3 Playback implementations
- `RadioPlayerService` (in `NTSWidgetHost/RadioPlayerService.swift`)
- App-process playback service implementing `PlaybackControlling`.
- Owns the durable `AVPlayerEngine` and persists state. Fetches both live titles at host startup and refreshes them for the host's lifetime, regardless of playback. Requests a widget reload once per meaningful state change.
- Normalizes stale persisted `isPlaying = true` state to paused on host launch so rebuild/cold launch cannot auto-start audio.
- `HostRequiredPlaybackController` (in `Shared/PlaybackControllerLocator.swift`)
- Default inert controller for non-host contexts.
- Does not create `AVPlayer`, write shared state, or reload timelines.
- Exists so accidental extension-side intent execution fails safely instead of trying to stream inside WidgetKit.

### 3.4 Widget UI
- Medium and large widget (`NTSWidget`), drawn as the Atonemo x NTS radio player faceplate in `Shared/TunerChrome.swift` (see `docs/atonemo-redesign-2026-11-29/TRACKER.md`).
- Snapshot provider returns idle immediately for gallery/add stability.
- Timeline provider reads shared state only so the placed widget reflects playback.
- Provider must stay side-effect-free: no network calls, no state writes, no audio work.
- Visual state adapter (`TunerSnapshot`) maps shared state to LEDs, the dial, and the readout. The readout always shows two lanes, NTS 1 (red cue) over NTS 2 (bone cue), with `Live radio` when a title is missing; it never shows a mixtape name.
- A lane title wider than `ReadoutLayout.laneWidth` (CoreText-measured) loops right to left. The provider asks `LiveMarqueeSchedule` for one entry per 2 s step across the 15-minute window when any lane overflows, else one entry; every entry carries the same state.
- All faceplate geometry comes from `FaceplateLayout`; `FaceplateLayoutTests` keeps the 16 mixtape glyph targets pairwise disjoint and keeps the bottom-right AirPlay button inside `dialFrame` and clear of all mixtape targets.
- Widget config includes:
- `.containerBackgroundRemovable(false)`
- `.contentMarginsDisabled()`

## 4) Runtime flow (current)
### 4.1 Station button (1/2)
1. Widget `Link` opens `ntsradio://play?station=<id>`.
2. LaunchServices launches the hidden host if needed.
3. Host app installs `RadioPlayerService.shared` into `PlaybackControllerLocator`.
4. `WidgetActionURLHandler` executes `RadioPlayerService.play(station:)`.
5. Host-owned `AVPlayerEngine` loads the stream URL and starts playback.
6. Shared state is written to the JSON file in the extension container and the timeline is reloaded.

### 4.2 Play/Pause button
1. Widget `Link` opens `ntsradio://toggle`.
2. LaunchServices launches the hidden host if needed.
3. `WidgetActionURLHandler` executes `RadioPlayerService.togglePlayback()`.
4. Host-owned playback pauses or resumes based on current state.
5. Shared state is persisted and widget timelines are reloaded.

### 4.3 Per-app AirPlay and host volume
1. Widget `Link` opens `ntsradio://airplay`.
2. `WidgetActionURLHandler` invokes `AirPlayRoutePickerPresenter.present(for:)` bound to `RadioPlayerService.routingPlayer`, presenting a floating `AVRoutePickerView` popover anchored near the cursor.
3. `ntsradio://volume?delta=up` or `delta=down` remains supported by `WidgetActionURLHandler` and `RadioPlayerService.adjustVolume(delta: ±0.1)`. On launch, the host sets engine volume to `1.0` so macOS and AirPlay own output loudness.

### 4.4 Host app bootstrap path
- In host app init:
- `PlaybackControllerLocator.controller = RadioPlayerService.shared`
- app activation policy set to `.accessory`
- The host does not run external state sync on launch.
- Because the controls are URL links, widget taps start a durable hidden playback process without exposing a Dock/Cmd-Tab app.

## 5) Major implementation timeline
### 2026-04-18
- Initial scaffold created:
- project, targets, shared models, intents, service, tests, basic widget.

### 2026-04-19 (visual/runtime parity phase)
- Fixed desktop-installed widget visual mismatch:
- locked container background, disabled auto margins.
- Added deterministic control sizing.
- Improved dark-mode control contrast.
- Made host app headless to avoid visible UI launch from widget interactions.

### 2026-04-19 to 2026-04-20 (state/playback routing experiments)
- Added explicit app-group entitlements for app + extension.
- Migrated shared state to app-group JSON file with legacy plist migration.
- Added distributed notification signaling for host-sync model.
- Tried host-owned playback path (`openAppWhenRun = true`, state-only intents, host reacts to state).

### 2026-04-20 (stream regression fix)
- Observed regression: widget state changed but no audio because host process was not reliably alive.
- Reverted intents to direct playback execution via controller.
- Set `openAppWhenRun = false` again.
- Removed suite `UserDefaults` use in app-group mode to avoid CFPrefs warnings in extension hot path.

## 6) Key files to inspect first
- `NTSWidgetExtension/NTSWidget.swift`
- `Shared/WidgetAction.swift`
- `NTSWidgetHost/Info.plist` (declares the `ntsradio` scheme)
- `Shared/PlaybackControllerLocator.swift`
- `Shared/SharedPlayerStateStore.swift`
- `NTSWidgetHost/NTSWidgetHostApp.swift`
- `NTSWidgetHost/RadioPlayerService.swift`
- `NTSWidgetHost/AVPlayerEngine.swift`
- `NTS_WIDGET_WORKFLOW.md`
- `MANUAL_TEST_PLAN.md`

## 7) Entitlements and identifiers
- App bundle id: `com.calebsmiler.NTSWidget`
- Extension bundle id: `com.calebsmiler.NTSWidget.NTSWidgetExtension`
- Host entitlements: **empty** (unsandboxed, ad-hoc signed).
- Extension entitlements: `com.apple.security.app-sandbox = true` and nothing else.
- No `application-identifier`, `team-identifier`, `keychain-access-groups`, `application-groups`, or
  embedded provisioning profile anywhere. `scripts/package-release.sh` enforces this.

## 8) Known operational pitfalls
- Desktop widget can run stale code from `/Applications/NTS Radio.app` instead of the latest build output.
- Rebuilding in Xcode is not always enough to update installed widget behavior.
- Notification Center / widget extension process caching can hide new behavior until processes are restarted.
- Do not add network requests, shared-state writes, AVPlayer ownership, or infinite animations to `NTSWidgetProvider` or widget rendering paths. Those can stall the widget gallery/sidebar.
- Replacing `/Applications/NTS Radio.app` deregisters the widget extension. Re-run
  `lsregister -f -R "/Applications/NTS Radio.app"` and confirm with `pluginkit -m -i ...`, or the widget
  stays blank.
- `log show` did not persist this app's `Logger` output on macOS 26.6.2, returning zero lines for a running
  process. Absence of log output proves nothing; use `log stream --level debug` while reproducing.
- Do not "restore" App Intents for the widget controls. It cannot work under this signing setup — see the
  2026-08-31 entry in `NTS_WIDGET_WORKFLOW.md`.

## 9) Build/deploy/debug commands used
Prefix every `xcodebuild` (including the one inside `scripts/build-install.sh`) with
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Full Xcode may already be the active developer
directory, but setting it explicitly guarantees `xcodebuild` uses the full Xcode SDK even where `xcode-select`
points at CommandLineTools or an alternate toolchain (as it does on the dev machine):

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# Build host + embedded extension
xcodebuild -project NTSWidgetHost.xcodeproj -scheme NTSWidgetHost -configuration Debug build

# Build Release ad-hoc, replace /Applications/NTS Radio.app, re-register with LaunchServices, launch
./scripts/build-install.sh

# Package a distributable Release zip into dist/ (sets DEVELOPER_DIR itself)
./scripts/package-release.sh 1.0.2
```

After installing, confirm the runtime picked up the new bundle:

```bash
pluginkit -m -i com.calebsmiler.NTSWidget.NTSWidgetExtension -vvv   # must print the extension
killall NTSWidgetExtension NTSWidgetHost NotificationCenter chronod
open -a "/Applications/NTS Radio.app"   # a spawn failure means an entitlement problem
pgrep -fl "NTS Radio.app"               # host and extension alive
codesign --verify --deep --strict "/Applications/NTS Radio.app"
log stream --level debug --predicate 'process == "NTSWidgetExtension" OR process == "NTSWidgetHost"'
```

Use `log stream` while reproducing, not `log show` (see section 8).

## 10) Testing status
- 87 automated unit tests in `NTSWidgetHostTests` (station mapping and dial order, `WidgetAction` URLs including AirPlay and volume, `WidgetActionURLHandler`, intents, `RadioPlayerService` transitions, live rollover refresh, and volume, shared-state file store, HTML entity decoding, `TunerSnapshot`, and `FaceplateLayout` hit-target geometry). They run from the CLI and pass with
  0 failures:

  ```bash
  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild test \
    -project NTSWidgetHost.xcodeproj -scheme NTSWidgetHost \
    -destination platform=macOS -derivedDataPath /tmp/nts-widget-derived-test
  ```

- Single test: add `-only-testing:NTSWidgetHostTests/<Class>/<method>`. `@testable import` relies on the
  project-level Debug config setting `ENABLE_TESTABILITY`.
- What tests cannot cover (taps through LaunchServices, rendering on the desktop, real audio) is in
  `MANUAL_TEST_PLAN.md`.

## 11) Recommended next steps for next LLM
1. Add one deterministic integration test harness for widget intent -> host playback -> persisted state transitions.
2. Add explicit runtime self-diagnostics (structured logs around intent execution, stream load/play success/failure, and state persistence path).
3. Keep WidgetKit provider/render paths side-effect-free.

## 12) Source-of-truth docs
- `NTS_WIDGET_WORKFLOW.md` contains historical decision log, including superseded decisions.
- `MANUAL_TEST_PLAN.md` contains manual validation checklist.
- This handoff file should be updated after each architecture change.
