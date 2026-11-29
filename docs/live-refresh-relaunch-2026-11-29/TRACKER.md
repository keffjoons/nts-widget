# Live refresh and relaunch — tracker (2026-11-29)

Track: `track-26b-nts-widget-live-refresh-and-relaunch`. Branch: `feat/nts-widget-live-refresh-relaunch`.

## Status

- [x] `scripts/build-install.sh` stops the running host and extension before reinstalling, removes `build/` after `ditto`, and verifies the relaunched host
- [x] Host-side live show rollover refresh in `RadioPlayerService`
- [x] `FaceplateLayout`: `+` / `−` labels clamped inside their targets; medium mixtape targets pairwise disjoint
- [x] Render-path I/O wording aligned in `Shared/TunerChrome.swift` and `CLAUDE.md`
- [x] Unit tests: `RadioPlayerServiceTests` (rollover, dedupe, cancellation on pause / failure / mixtape / live-to-live switch / stall, wait clamping) and `FaceplateLayoutTests` (disjoint keys, label containment)
- [x] `xcodebuild test` passes (79 tests, 0 failures, 0 skips)
- [x] Installed with `scripts/build-install.sh`; relaunch, codesign and pluginkit receipts below
- [x] Previews rendered (6 PNGs at 2x, listed below)
- [ ] Manual check on the installed widget (`MANUAL_TEST_PLAN.md`: preconditions and "Live show rollover")

## Relaunch: `scripts/build-install.sh`

The desktop widget kept showing stale behaviour after a reinstall because the old host process survived the bundle swap. The script now:

1. Builds Release, ad-hoc signed (`CODE_SIGN_IDENTITY=-`).
2. Records the running host and extension PIDs, sends `pkill -x` to both (each `|| true`) and waits up to 3 s for those PIDs to exit. Survivors get `SIGKILL` and another 3 s; if any is still alive the script exits 1 **before** touching the bundle.
3. Takes an install timestamp, sleeps 1 s (so anything launched afterwards has a strictly later 1 s `lstart`), runs `rm -rf "/Applications/NTS Radio.app"` and `ditto`, then removes the temporary `build/` directory.
4. Runs `lsregister -f -R`, then `open -g`.
5. Waits for an `NTSWidgetHost` PID that is **not** one of the old PIDs and whose executable (`ps -o comm=`) is exactly `/Applications/NTS Radio.app/Contents/MacOS/NTSWidgetHost`. It exits 1 if none appears, or if that host's `lstart` is not strictly after the install timestamp. The install timestamp is the reference rather than the binary mtime, because `ditto` preserves the build's mtime.

## Live show rollover refresh

Before this change, live metadata was fetched once, when playback reached `.playing`. If a show ended mid-listen, the widget kept showing it until the next tap.

- After that first fetch, while a live channel (`.nts1` / `.nts2`) is still playing, the host's metadata `Task` sleeps and fetches again.
- Wait = active channel's end (`nts1End` / `nts2End`) − now + 15 s, clamped to 30–300 s. A missing (absent or `null`) end time means 300 s. An `end_timestamp` that is present but not valid ISO-8601 does **not** decode to `nil`: `decodeIfPresent(Date.self)` with `.iso8601` throws, so the whole fetch fails. The loop logs it, keeps the existing metadata unchanged (no write, no reload), and schedules the next attempt from the previously stored end time: 30 s if that show has already ended, 300 s if there was none. The 30 s floor stops a tight loop while the API is still reporting a show that has already ended.
- Results go through the existing `merged(with:)` + `isEquivalent` path. A real rollover costs exactly one write and one widget reload. Unchanged metadata costs none.
- Pause, engine failure, `transitionToError`, any new `play(station:)` (live-to-live switches and mixtapes alike), an engine `.connecting` transition (a stalled or rebuffering stream) and `deinit` cancel the task. Only `.playing` starts a new one, so at most one loop exists and a stalled stream never keeps polling. Mixtapes keep their single fetch and never schedule another.
- `now` and `sleep` are injected (`{ Date() }`, `Task.sleep(for:)` by default), so tests drive the loop with no real waiting.
- **Process split unchanged.** The loop runs only in the host. The widget extension, `NTSWidgetProvider` and the render paths still do no network fetches, no state writes and no timers.

## Verification receipts (2026-11-29)

| Check | Result |
| --- | --- |
| `xcodebuild test` | 79 tests, 0 failures, 0 skips |
| Install timestamp | Sun Nov 29 18:02:42 GMT 2026 |
| Installed binary mtime (`NTS Radio.app/Contents/MacOS/NTSWidgetHost`) | Sun Nov 29 18:02:40 GMT 2026 (preserved by `ditto`) |
| Relaunched host | PID 19567, `lstart` Sun Nov 29 18:02:43 2026, executable path matches the installed binary |
| Replaced host | PID 15311 from the previous install run, stopped by the script |
| `codesign --verify --deep --strict` | Pass, exit code 0 |
| `pluginkit -m -i <extension bundle id>` (`AppConstants.widgetExtensionBundleIdentifier`) | Extension version 1.0.2 registered (1 plug-in) |

A new PID, running the installed binary, started strictly after the install timestamp, is the check `build-install.sh` enforces. Before the first run of the script, PID 20198 from 11:48 was still serving the widget from a build that predated the bundle swap. That stale host is the reason the script now stops the old processes first.

## Previews

Six 2x PNG renders in [`previews/`](previews/):

| File | Family | Pixels (points) | State |
| --- | --- | --- | --- |
| `01-medium-nts1.png` | `systemMedium` | 676×296 (338×148) | NTS 1 live |
| `02-medium-mixtape.png` | `systemMedium` | 676×296 (338×148) | Mixtape |
| `03-large-nts1.png` | `systemLarge` | 676×708 (338×354) | NTS 1 live |
| `04-large-mixtape.png` | `systemLarge` | 676×708 (338×354) | Mixtape |
| `05-large-volume-low.png` | `systemLarge` | 676×708 (338×354) | Low volume |
| `06-medium-mixtape-paused.png` | `systemMedium` | 676×296 (338×148) | Mixtape, paused |

## Faceplate geometry

- **Volume labels.** On narrow `systemLarge` widths (300–328 pt), `volumeHitMinX` moves right to clear the ring, so the printed `+` / `−` at `plateEdge − 7` could end up outside their own `Link` targets. `volumeLabelX` now clamps them into `[volumeHitMinX + 3, plateEdge]` (3 pt ≈ half a glyph). At 338×354 the label stays at `plateEdge − 7`, unchanged.
- **Medium mixtape keys.** In `systemMedium` (338×148), keys 22.5° apart had centres 19.2 pt apart horizontally, but each key was 19.84 pt wide, so neighbouring `Link`s overlapped by about 0.6 pt. `mixtapeKeySide` is now capped at the tightest axis-aligned gap between neighbouring keys minus 0.5 pt (`mixtapeKeyGap`): about 18.7 pt in medium, a trim of roughly 1 pt. Large keys keep their full `iconSize + 8`.

## Invariants kept

- Controls are `Link(destination:)` to `ntsradio://` URLs only; no `Button(intent:)`.
- Ad-hoc signing, empty host entitlements, sandbox-only extension entitlements.
- No changes outside the track's file fence.
