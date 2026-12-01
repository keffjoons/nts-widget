# Live refresh and relaunch — tracker (2026-11-29)

Track: `track-26b-nts-widget-live-refresh-and-relaunch`. Branch: `feat/nts-widget-live-refresh-relaunch`.

## Status

- [x] `scripts/build-install.sh` stops the running host and extension before reinstalling, removes `build/` after `ditto`, and verifies the relaunched host
- [x] Host-side live show rollover refresh in `RadioPlayerService`
- [x] `FaceplateLayout`: `+` / `−` labels clamped inside their targets; medium mixtape targets pairwise disjoint
- [x] Render-path I/O wording aligned in `Shared/TunerChrome.swift` and `CLAUDE.md`
- [x] Unit tests: `RadioPlayerServiceTests` (rollover, dedupe, cancellation on pause / failure / mixtape / live-to-live switch / stall, wait clamping) and `FaceplateLayoutTests` (disjoint keys, label containment)
- [x] Evaluator repair pass: fail-closed process stop, entitlement verification, mtime + install-time launch check, `playbackGeneration`, 300 s failure fallback, metadata trimming
- [x] Unit tests for the repair pass: stale `.playing` after pause / switch, in-flight fetch cancelled, `deinit` cancellation, whitespace-padded unchanged metadata, failed fetch with expired / absent stored end
- [x] `xcodebuild test` passes (88 tests, 0 failures, 0 skips)
- [x] Installed with `scripts/build-install.sh`; relaunch, codesign and pluginkit receipts below
- [x] Previews rendered (6 PNGs at 2x, listed below)
- [ ] Manual check on the installed widget (`MANUAL_TEST_PLAN.md`: preconditions and "Live show rollover")

## Relaunch: `scripts/build-install.sh`

The desktop widget kept showing stale behaviour after a reinstall because the old host process survived the bundle swap. The script now:

1. Builds Release, ad-hoc signed (`CODE_SIGN_IDENTITY=-`) with `CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO`, so Xcode adds no `get-task-allow`. If `codesign -d --entitlements :-` still shows it on either bundle, the extension is re-signed with `NTSWidgetExtension/NTSWidgetExtension.entitlements` and then the host with the empty `NTSWidgetHost/NTSWidgetHost.entitlements` (`codesign --force --sign -`).
2. Lists running hosts and extensions with a fail-closed `list_pids` helper: `pgrep` exit 0 gives PIDs, exit 1 gives none, exit 2 or higher aborts the script with exit 1. It logs the exact `OLD_PIDS` it stops, sends `SIGTERM` and polls `list_pids` (never `kill -0`, which also fails with `EPERM` for a live process) for up to 3 s. Survivors get `SIGKILL` and another 3 s, and the script exits 1 if any remain.
3. Takes an install timestamp, sleeps 1 s (so anything launched afterwards has a strictly later 1 s `lstart`), checks again that **zero** `NTSWidgetHost` / `NTSWidgetExtension` processes exist (exit 1 if any survived or respawned), then runs `rm -rf "/Applications/NTS Radio.app"` and `ditto`, and removes the temporary `build/` directory.
4. Fails unless `codesign --verify --deep --strict` passes, the installed host's entitlements are empty and the extension's are exactly `com.apple.security.app-sandbox = true`.
5. Waits until the wall clock is past the installed binary's mtime second, then runs `lsregister -f -R` and `open -g`.
6. Waits for an `NTSWidgetHost` PID that is **not** one of the old PIDs and whose executable (`ps -ww -o comm=`) is exactly `/Applications/NTS Radio.app/Contents/MacOS/NTSWidgetHost`. It converts that host's `lstart` with `TZ=UTC LC_ALL=C` on both `ps` and `date -j`, so DST cannot skew it, and exits 1 unless the start epoch is strictly after **both** the install timestamp and the binary mtime.

## Live show rollover refresh

Before this change, live metadata was fetched once, when playback reached `.playing`. If a show ended mid-listen, the widget kept showing it until the next tap.

- After that first fetch, while a live channel (`.nts1` / `.nts2`) is still playing, the host's metadata `Task` sleeps and fetches again.
- Wait = active channel's end (`nts1End` / `nts2End`) − now + 15 s, clamped to 30–300 s. A missing (absent or `null`) end time means 300 s. An `end_timestamp` that is present but not valid ISO-8601 does **not** decode to `nil`: `decodeIfPresent(Date.self)` with `.iso8601` throws, so the whole fetch fails. The loop logs it, keeps the existing metadata unchanged (no write, no reload), and schedules the next attempt from the previously stored end time if it is still in the future, otherwise after the 300 s fallback (absent or already-expired stored end). The 30 s floor is reserved for a *successful* fetch whose active show has already ended or ends within 15 s: the feed just hasn't rolled over yet.
- Fetched strings are trimmed (whitespace-only becomes `nil`) in `RadioPlayerService` before `merged(with:)`, matching the already-trimmed stored state, so a padded but identical response is not a change.
- Results go through the existing `merged(with:)` + `isEquivalent` path. A real rollover costs exactly one write and one widget reload. Unchanged metadata costs none.
- Pause, engine failure, `transitionToError`, any new `play(station:)` (live-to-live switches and mixtapes alike), an engine `.connecting` transition (a stalled or rebuffering stream) and `deinit` cancel the task. Only `.playing` starts a new one, so at most one loop exists and a stalled stream never keeps polling. Mixtapes keep their single fetch and never schedule another.
- A monotonic `playbackGeneration` is bumped on every `play(station:)` (including switches), pause, `transitionToError` and engine `.failed`. Engine callbacks are stamped with the generation current when they were emitted (lock-protected, since the engine can emit off the main actor), and the metadata loop with the one current when it started. A stale `.playing` that reaches the main actor after a pause or switch is dropped, and a fetch that returns after cancellation or a generation change writes nothing and reloads nothing. The loop holds `self` weakly across the fetch and the sleep, so `deinit` can run and cancel it.
- `now` and `sleep` are injected (`{ Date() }`, `Task.sleep(for:)` by default), so tests drive the loop with no real waiting.
- **Process split unchanged.** The loop runs only in the host. The widget extension, `NTSWidgetProvider` and the render paths still do no network fetches, no state writes and no timers.

## Verification receipts (2026-11-29)

| Check | Result |
| --- | --- |
| `xcodebuild test` | 88 tests, 0 failures, 0 skips |
| Old processes stopped | `stopped old processes: 53697 53714` |
| Installed entitlements | host `{}`, extension `{"com.apple.security.app-sandbox":true}` (0 `get-task-allow`) |
| `codesign --verify --deep --strict` | Pass (`CODESIGN_VERIFY_OK`) |
| Install timestamp | Sun Nov 29 18:42:36 UTC 2026 (1795977756) |
| Installed binary mtime (`/Applications/NTS Radio.app/Contents/MacOS/NTSWidgetHost`) | Sun Nov 29 18:42:35 UTC 2026 (1795977755) |
| Relaunched host | PID 54540, `lstart` Sun Nov 29 18:42:38 2026 UTC (1795977758), not in stopped old processes; executable path `/Applications/NTS Radio.app/Contents/MacOS/NTSWidgetHost` matches the installed binary; start epoch strictly after both the install timestamp and the binary mtime |
| `pluginkit -m -i com.calebsmiler.NTSWidget.NTSWidgetExtension` | `com.calebsmiler.NTSWidget.NTSWidgetExtension(1.0.2)` registered (1 plug-in) |
| DiagnosticReports | 0 new crashes |
| Previews | 6 PNGs rendered at 2x into `docs/live-refresh-relaunch-2026-11-29/previews/` (mtimes postdating `Shared/TunerChrome.swift`) |

A new PID, running the installed binary, started strictly after both the install timestamp and the binary mtime, is the check `build-install.sh` enforces. Before the first run of the script, PID 20198 from 11:48 was still serving the widget from a build that predated the bundle swap. That stale host is the reason the script now stops the old processes first.

## Previews

Six 2x PNG renders in [`previews/`](previews/), all with mtimes postdating `Shared/TunerChrome.swift`:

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
