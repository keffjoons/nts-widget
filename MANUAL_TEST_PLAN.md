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
  old host and extension first (exiting 1 if either survives `SIGKILL`) and
  ends with `ok: host pid … started after the install`. To check by hand,
  `ps -o comm=,lstart= -p "$(pgrep -x NTSWidgetHost)"` must show
  `/Applications/NTS Radio.app/Contents/MacOS/NTSWidgetHost` and a start time
  after you reinstalled. Don't compare against the binary's mtime: `ditto`
  keeps the build's mtime, so it can predate the install.

## Widget add

1. Add the `NTS Radio` widget to the desktop in medium and in large.
2. Confirm the faceplate renders (not a blank black rectangle): channel stack
   with the crimson `1` and bone `2` buttons on the left, the dial unit with the
   16-glyph mixtape ring, the brushed centre cap, and the volume thumbwheel
   poking out of the right edge.
3. In large, confirm the readout deck below the faceplate: station, state,
   volume bar with `−` / `+` and a percentage, and the NTS 1 / NTS 2 show rows.

## Faceplate controls

Run each in both medium and large.

1. Tap the `1` button: NTS 1 starts, its LED lights. Tap `2`: switches to NTS 2.
2. Tap the dial cap: pauses (LED off). Tap again: resumes the same source.
3. Tap each of the 16 mixtape glyphs: that mixtape plays, the pointer moves to
   it, the glyph is bright with a glow, and the mixtape LED lights. Pause and
   confirm the glow and LED go off while the pointer stays.
4. Tap the 4 To The Floor glyph (3 o'clock) on its right edge: it must play
   the mixtape, never change volume.
5. Tap the upper half of the thumbwheel / `+`: volume rises one step. Lower
   half / `−`: falls one step. Audio level follows; in large the volume bar and
   percentage update. Holding at 0% or 100% stays put.
6. In medium, tap the lowest part of the `−` target near the bottom-right
   corner: it registers.
7. In large, the readout deck `−` / `+` keys and NTS 1 / NTS 2 rows behave like
   the faceplate controls.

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
   end (never sooner than 30 s from the previous fetch). If the API still
   reports the ended show, or the fetch fails (network error, or an
   `end_timestamp` that isn't valid ISO-8601, which fails the whole decode
   rather than reading as "no end time"), the widget keeps the old title and
   retries every 30 s. So expect the rollover within roughly 15–45 s of the
   end, and occasionally later while CloudFront lags. With no end time at all
   the host re-fetches every 5 min.
3. Pause, switch to a mixtape, or let the stream stall (status shows
   `Connecting`): no further live metadata fetches happen until audio is
   playing again
   (`log stream --predicate 'category == "RadioPlayerService"'` shows no
   new `live metadata refresh` lines).

## Failure path

1. Disable network temporarily.
2. Tap a channel: the failed source's LED turns red; in large the readout
   says so.
3. Re-enable network and tap again: playback recovers.
