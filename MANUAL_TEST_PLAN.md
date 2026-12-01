# Manual Test Plan (macOS)

Acceptance checks for the Atonemo x NTS hardware widget. Automated geometry and
state tests live in `NTSWidgetHostTests`; this plan covers what only the
installed widget can show.

## Preconditions

- macOS 14+, full Xcode installed (`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`).
- `./scripts/build-install.sh` has installed `/Applications/NTS Radio.app`.
- `pluginkit -m -i com.calebsmiler.NTSWidget.NTSWidgetExtension` prints the extension.
- `pgrep -fl "NTS Radio.app"` shows the host after `open -a "/Applications/NTS Radio.app"`.
- The running host is the freshly installed build: `build-install.sh` stops the
  old host and extension first (aborting if `pgrep` errors, or if any
  `NTSWidgetHost` / `NTSWidgetExtension` process survives `SIGKILL` or
  respawns before the bundle is replaced), checks that the installed host has
  empty entitlements and the extension only `com.apple.security.app-sandbox`
  (no `get-task-allow`), and ends with `ok: host pid … is new and started after
  the install and the binary mtime`. It enforces both: the new host's `lstart`
  must be strictly after the install timestamp **and** strictly after the
  installed binary's mtime (`ditto` keeps the build's mtime, so the install
  timestamp is usually the later of the two). To check by hand,
  `TZ=UTC ps -ww -o comm=,lstart= -p "$(pgrep -x NTSWidgetHost)"` must show
  `/Applications/NTS Radio.app/Contents/MacOS/NTSWidgetHost` and a UTC start
  time after both `TZ=UTC stat -f %Sm "/Applications/NTS Radio.app/Contents/MacOS/NTSWidgetHost"`
  and when you reinstalled.

## Widget add

1. Add the `NTS Radio` widget to the desktop in medium and in large.
2. Confirm the faceplate renders (not a blank black rectangle): full-width
   anodized shell with clean rounded outer bevel, channel stack with the
   crimson `1` and bone `2` buttons on the left, the dial unit with the
   16-glyph mixtape ring, the brushed centre cap, and the AirPlay icon in the
   bottom-right corner.
3. In both sizes, confirm the recessed readout shows two rows at all times:
   NTS 1 (red cue) above NTS 2 (bone cue), each with its live show title or
   a muted `Live radio`. No mixtape name appears, even while a mixtape plays.
4. With a title too long for its row, confirm it slides right to left in a
   loop; a title that fits stays still. With Reduce Motion on, both stay still.

## Faceplate controls

Run each in both medium and large.

1. Tap the `1` button: NTS 1 starts, its LED lights. Tap `2`: switches to NTS 2.
2. Tap the dial cap: pauses (LED off). Tap again: resumes the same source.
3. Tap each of the 16 mixtape glyphs: that mixtape plays, the pointer moves to
   it, the glyph is bright with a glow, and the mixtape LED lights. Pause and
   confirm the glow and LED go off while the pointer stays.
4. Tap the bottom-right AirPlay icon: macOS presents the per-app AirPlay route
   picker popover near the pointer. Choosing an AirPlay output routes only NTS
   Radio audio without switching system-wide macOS output. Dismissing closes the
   transient picker panel cleanly.
5. Tapping the NTS 1 / NTS 2 readout rows behaves like the faceplate
   channel buttons.

## Playback flow

1. Quit the host (`killall NTSWidgetHost`), then tap a channel: the host
   relaunches headless (no Dock icon) and plays.
2. Switch NTS 1 to NTS 2 while audio is playing.
3. Quit and relaunch the host while playing: the widget shows paused and audio
   does not auto-start.
4. Media keys / Control Center play-pause and next/previous work.

## Live show rollover

1. Play NTS 1 a few minutes before the current show's end time.
2. Without touching the widget, confirm the show title rolls over to the next
   show shortly after the scheduled end. The first re-fetch is 15 s after the
   end (never sooner than 30 s from the previous fetch). If the fetch
   succeeds but the API still reports the ended show, the host retries every
   30 s, so expect the rollover within roughly 15–45 s of the end, and
   occasionally later while CloudFront lags. If the fetch fails (network
   error, or an `end_timestamp` that isn't valid ISO-8601, which fails the
   whole decode rather than reading as "no end time"), the widget keeps the
   old title and retries off the stored end if it is still ahead, otherwise
   after 5 min — not every 30 s. With no end time at all the host re-fetches
   every 5 min. A refresh that returns the same show (even with extra
   whitespace) causes no state write and no widget reload.
3. Pause, switch to a mixtape, or let the stream stall (status shows
   `Connecting`): no further live metadata fetches happen until audio is
   playing again
   (`log stream --predicate 'category == "RadioPlayerService"'` shows no
   new `live metadata refresh` lines).

## Failure path

1. Disable network temporarily.
2. Tap a channel: the failed source's LED turns red; in large that
   channel's readout row says `No signal — tap to retry`.
3. Re-enable network and tap again: playback recovers.
