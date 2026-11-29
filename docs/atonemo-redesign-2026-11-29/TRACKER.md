# Atonemo hardware redesign — tracker (2026-11-29)

Track: `track-24a-nts-widget-atonemo-hardware-redesign`. Branch: `feat/atonemo-hardware-redesign`.

Reference: [`docs/reference/atonemo-nts-radio-player.png`](../reference/atonemo-nts-radio-player.png).

## Status

- [x] Inspect the reference photo and existing widget, host and test code
- [x] Faceplate redesign in `Shared/Theme.swift`, `Shared/TunerChrome.swift`, `NTSWidgetExtension/NTSWidget.swift`
- [x] `Station.atonemoDialOrder` (`Station.allCases` and `Station.mixtapes` untouched)
- [x] End-to-end volume: `ntsradio://volume?delta=up|down` → host `adjustVolume(delta:)` → `AVPlayer.volume` → shared state → widget
- [x] Unit tests added to the existing test files
- [x] `scripts/render-v2.swift` renders the six previews below
- [x] `xcodebuild test` passes (67 tests, 0 failures)
- [x] Audit fixes: previews untracked and ignored; off-grid volume at the limits (see below)
- [x] Audit fix: mixtape glyph glow now requires active playback (`TunerSnapshot.mixtapeGlows`), so pausing drops the glow together with the mixtape LED
- [x] Audit fix: no absolute home-directory paths left in tracked files (relative or generic paths used, and `NTS_WIDGET_WORKFLOW.md` uses `$HOME`; `git grep` for a user home prefix returns 0 matches)
- [x] Audit fix (B1): volume hit targets no longer overlap the mixtape ring in `systemLarge`; geometry moved into `FaceplateLayout` and asserted by `FaceplateLayoutTests` (see below)
- [x] Polish: medium thumbwheel raised so it and its `−` target clear the 22 pt bottom-right widget corner
- [x] Audit fix (B2): volume targets clamped to clear the mixtape ring at any width (a 330×354 large widget overlapped 4 To The Floor by 0.67 × 11.1 pt; see below)
- [ ] Manual tap check on the installed widget (`MANUAL_TEST_PLAN.md`)

## Design

The widget is the device. Everything is static drawing — no timers or animations, and no network I/O or background IPC in render paths. The only file access is loading the mixtape glyphs, which come from PNGs bundled in the extension (or the preview renderer's local icon directory).

- **Chassis**: matte obsidian plates (`#1B1C1E` / `#1E1F22`) lit from the top-left, a hairline bevel on each plate, and recessed seams: one vertical between the channel stack and the dial unit, one horizontal between channel 1 and channel 2.
- **Channel modules**: white square `1` / `2` badges with the digit cut out, a recessed status LED (warm white `#FFFDF8` with bloom while that channel is playing or connecting, dark `#101113` socket otherwise), and a concave dished button: crimson (`#B5332A` rim, `#7E1B15` → `#C9453A` bowl) and bone (`#EFEFEB` rim, `#C7C7C1` → `#F8F8F5` bowl). Each button is a `Link` to `play(.nts1)` / `play(.nts2)`.
- **Dial unit**: `NTS | Atonemo™` split hairline badge top-left, mixtape LED top-right, knurled jog-wheel in a recessed well with a ▲ pointer at `dialPosition × 22.5°`, and a brushed-silver centre cap that is a `Link` to `toggle`.
- **Mixtape ring**: 16 template-tinted glyphs, clockwise from 12:00 at 22.5° steps. The dialed mixtape is bright white, with a glow only while it is playing or connecting (`TunerSnapshot.mixtapeGlows`, the same condition as the mixtape LED; paused or failed means no glow); the rest are satin white at 0.62. Every glyph is a `Link` to `play(station)`.
- **Volume thumbwheel**: a notched wheel mounted behind the dial plate, its edge poking ~9–10 pt out of the right side. The upper half of its hit area is `volumeUp`, the lower half `volumeDown`, with silkscreened `+` / `−` beside it. The hit area covers the protruding thumbwheel and reaches inward over the plate toward the `+` / `−` markings — up to 10 pt (`FaceplateLayout.volumeHitOverlap`) at the standard widget sizes, or only as far as the ring clearance allows: its left edge is clamped to at least 2 pt (`volumeKeyClearance`) right of the ring's rightmost glyph (`volumeHitMinX`). That keeps zero overlap with the mixtape keys at every size while the thumbwheel itself stays fully tappable.
- **Large readout deck** (bottom ~38%): station name + LED + state (`LIVE`, `PLAYING`, `CONNECTING`, `PAUSED`, `NO SIGNAL`, `STANDBY`), the mixtape blurb or the current live show, a 10-step volume bar with `−` / `+` keys and a percentage, and NTS 1 / NTS 2 show rows that each play their channel.
- **Failure**: the failed source's LED turns red, and in the large widget the readout says so and retries on tap.

All controls remain `Link(destination:)` to `ntsradio://` URLs built by `WidgetAction`.

## Deviation from the brief: dial order

The brief asked for `atonemoDialOrder` to start with `.islandTime` and place `.rapHouse` at 45°, describing Island Time as the palm and Rap House as the mic. The bundled NTS artwork (identical in `NTSWidgetExtension/MixtapeIcons/`, `Assets.xcassets/` and `scripts/tuner-icons/`) says otherwise:

| File | Glyph |
| --- | --- |
| `poolside.png` | palm tree |
| `island-time.png` | sun |
| `low-key.png` | microphone |
| `rap-house.png` | flame |

Following the brief literally would have put the sun at 12:00 and the flame at 45°, so the ring would not match the photo. Renaming or swapping the files would mislabel two pairs of stations. The order therefore swaps those two pairs so that every glyph lands where the hardware silkscreen has it:

| Angle | Station | Glyph |
| --- | --- | --- |
| 0° | Poolside | palm tree |
| 22.5° | Slow Focus | lotus |
| 45° | Low Key | microphone |
| 67.5° | Memory Lane | peace |
| 90° | 4 To The Floor | smiley |
| 112.5° | Island Time | sun |
| 135° | The Tube | safety pin |
| 157.5° | Sheet Music | violin |
| 180° | Feelings | heart |
| 202.5° | Expansions | trumpet |
| 225° | Labyrinth | labyrinth |
| 247.5° | Sweat | sweat drops |
| 270° | Otaku | game controller |
| 292.5° | The Pit | rock-on hand |
| 315° | Rap House | flame |
| 337.5° | Field Recordings | waveform |

The default `dialedMixtape` (`.poolside`) therefore sits at 12:00, as the pointer does in the photo. `StationTests` asserts this order. If the brief's labels are what you want, swap the two pairs back in `Station.atonemoDialOrder` and its test.

## Volume wiring

| Layer | Change |
| --- | --- |
| `Shared/WidgetAction.swift` | `VolumeDirection` (`up` / `down`, ±0.1), `.adjustVolume(_:)`, `ntsradio://volume?delta=…`; unknown deltas and hosts are rejected |
| `Shared/SharedPlayerState.swift` | `volume` (default 0.8), `clampedVolume(_:)` (clamps to 0...1 and snaps to hundredths), and a backwards-compatible decoder (`volume` and `dialedMixtape` are optional on disk) |
| `Shared/PlaybackControlling.swift` | `adjustVolume(delta:) async -> SharedPlayerState`; `HostRequiredPlaybackController` stays inert |
| `NTSWidgetHost/AVPlayerEngine.swift` | `setVolume(_:)`, clamped and re-applied on every item swap |
| `NTSWidgetHost/RadioPlayerService.swift` | applies the persisted volume on init; `adjustVolume` steps through `clampedVolume`, persists and reloads; `isEquivalent` compares volume exactly |
| `NTSWidgetHost/NTSWidgetHostApp.swift` | `WidgetActionURLHandler` routes `.adjustVolume` |

### Audit fix: off-grid volume at the limits

The first audit of the volume work found that the decoder accepted an off-grid value such as `0.99995`. A volume-up step then set the engine to `1.0`, but `isEquivalent` compared volume with a `0.0001` tolerance and treated the two values as equal. The state was never saved, so the widget kept showing `0.99995`. The fix:

- `clampedVolume` snaps to hundredths, so every volume that is decoded, stepped or applied lands on the detent grid.
- `isEquivalent` compares volume exactly, because after snapping any difference is a real change.
- `testAdjustVolumeUpFromJustBelowCeilingSavesOne` starts at `0.99995` and checks that one step up saves and reloads `1.0`. It fails against the old tolerance and passes with the fix. `testClampedVolumeSnapsToHundredths` and `testDecoderSnapsOffGridVolume` cover the snapping.

The decoder also fixes a latent bug: a state file written before `dialedMixtape` existed used to fail to decode and reset the widget to idle.

### Audit fix (B1): volume targets overlapped a mixtape glyph

In `systemLarge` (338×354, faceplate 218 pt tall) the volume-up `Link` spanned x 310–338, y 109.9–155, and the 4 To The Floor glyph at 90° spanned x 290.67–314.67, y 97–121: a 4.67 × 11.1 pt overlap, so part of that glyph's tap went to volume. Medium was clear by luck rather than by construction.

- All faceplate geometry (plates, dial ring, glyph targets, thumbwheel and its targets) now lives in one internal `FaceplateLayout` in `Shared/TunerChrome.swift`. The views draw from it and the tests assert against it, so the tested frames are the rendered frames.
- The volume targets start 10 pt left of the plate edge instead of 28 pt left of the widget edge: x 319–338 in medium and 318–338 in large. The nearest glyph ends at x 284.37 (medium) and 314.67 (large).
- `wheelCenter` keeps the 0.71 height but is raised when the faceplate's bottom is the widget's (medium), so the `−` target ends at y 125.8, inside the 148 − 22 pt corner limit. Large is unchanged because the readout deck continues below it.
- `FaceplateLayoutTests.testVolumeTargetsNeverOverlapAMixtapeKey` checks both targets against all 16 glyph targets in both sizes. With the old 28 pt width it fails with exactly the overlap above.

### Audit fix (B2): the fixed 10 pt overlap was only safe at 338 pt

A fixed `plateEdge − 10` left edge depends on the widget width: narrower widgets shrink the dial frame horizontally, which pulls the ring's 90° glyph toward the plate edge. At a 330×354 large size the volume-up target started at x 310 and 4 To The Floor ended at x 310.67, a 0.67 × 11.1 pt overlap.

- `FaceplateLayout.volumeHitMinX` is now `max(plateEdge − volumeHitOverlap, rightmost glyph maxX + volumeKeyClearance)` with a 2 pt clearance. At 338 pt nothing changes (the 10 pt overlap already cleared the ring); at 330 pt the targets start at x 312.67.
- `testVolumeTargetsNeverOverlapAMixtapeKey` now sweeps widths 300–380 pt in 2 pt steps for both families (this includes 330), and also asserts the targets still reach over the plate edge.

## Tests added

- `IntentTests.swift` (`WidgetActionTests`): volume URL round-trip, exact URL strings, rejection of a missing, empty or unknown delta and of a wrong host or scheme, and that `TunerActions.widget` wires the volume URLs
- `SharedPlayerStateFileStoreTests.swift`: a legacy file without `volume` / `dialedMixtape` loads with defaults, out-of-range volume is clamped on decode, volume round-trips, `clampedVolume`
- `RadioPlayerServiceTests.swift`: the persisted volume is applied at launch, steps persist and reload once each, clamping and no-op dedupe at 0 and 1, volume survives play and pause, and a step up from `0.99995` saves `1.0`. It also checks that `clampedVolume` and the decoder snap off-grid values
- `StationTests.swift`: 16 unique entries equal to `Set(Station.mixtapes)`, glyph positions, the default pointer at 12:00, API order unchanged, the mixtape glow only while playing or connecting (not paused, not failed, not on other glyphs), `mixtapeIsOn` while playing or connecting a mixtape (not a live channel), and the fault flag from `Unavailable` or a non-empty `lastError`
- `StationTests.swift` (`FaceplateLayoutTests`): `testVolumeTargetsNeverOverlapAMixtapeKey` sweeps widths from 300 to 380 pt in 2 pt steps and asserts no volume target overlaps any of the 16 glyph targets in medium (×148) or large (×354); the targets sit inside the faceplate and meet at the wheel centre; the medium wheel clears the widget corner
- `RadioPlayerServiceTests.swift` (`AVPlayerEngineVolumeTests`): the engine re-applies its volume after each `load(url:)` item swap, and `setVolume` clamps to 0...1
- `IntentTests.swift` (`WidgetActionURLHandlerTests`): `perform(.adjustVolume(.up / .down))` steps the injected controller by ±0.1 and touches nothing else. `WidgetActionURLHandler` takes its controller by injection for this; the app's delegate adaptor still uses `RadioPlayerService.shared`

## Previews

The PNGs are **not tracked**, and were re-rendered after the B1 fix: `docs/atonemo-redesign-2026-11-29/previews/` is in `.gitignore`, so they live on disk only. Re-render them with `scripts/render-v2.swift` at 2×:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcrun swiftc -parse-as-library -o /tmp/nts-render-v2 scripts/render-v2.swift \
  Shared/TunerChrome.swift Shared/Theme.swift Shared/Station.swift \
  Shared/SharedPlayerState.swift Shared/WidgetAction.swift \
  Shared/AppConstants.swift Shared/NTSLiveMetadataService.swift
/tmp/nts-render-v2 docs/atonemo-redesign-2026-11-29/previews NTSWidgetExtension/MixtapeIcons
```

- `previews/01-medium-nts1.png`: medium, NTS 1 playing, pointer at Poolside
- `previews/02-medium-mixtape.png`: medium, Island Time playing
- `previews/03-large-nts1.png`: large, NTS 1 playing
- `previews/04-large-mixtape.png`: large, Island Time playing
- `previews/05-large-volume-low.png`: large, Sheet Music at 20% volume
- `previews/06-medium-mixtape-paused.png`: medium, Island Time paused (pointer and bright glyph stay, glow and LED off)

## Verification

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild test -project NTSWidgetHost.xcodeproj -scheme NTSWidgetHost \
  -destination 'platform=macOS' -derivedDataPath /tmp/nts-widget-derived-test
```

Result: `** TEST SUCCEEDED **`, 67 tests, 0 failures.

`./scripts/package-release.sh 1.0.2` builds and stages the Release app (`dist/` is ignored).

Install status (2026-11-29): `./scripts/build-install.sh` has been run from the `feat/atonemo-hardware-redesign` branch, so `/Applications/NTS Radio.app` (1.0.2) now includes the B1 fix. Checked after install:

- the extension binary is the current release build and contains `FaceplateLayout`
- `codesign --verify --deep --strict "/Applications/NTS Radio.app"` passes
- `pgrep -fl "NTS Radio.app"` shows both the `NTSWidgetHost` host and the `NTSWidgetExtension` process running

Still to do by hand: run [`MANUAL_TEST_PLAN.md`](../../MANUAL_TEST_PLAN.md) against the installed widget. Its "Faceplate controls" section covers each hardware control (channel buttons, dial cap, all 16 glyphs, the volume thumbwheel and the large readout deck); the edge cases that matter most are the 4 To The Floor glyph next to volume up, and volume down near the medium widget's bottom-right corner.
