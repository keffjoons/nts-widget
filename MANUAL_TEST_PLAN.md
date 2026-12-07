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
   anodized shell with clean rounded outer bevel, an unnumbered crimson NTS 1
   button and an unnumbered bone NTS 2 button on the left (no `1` / `2` badges
   anywhere), the dial unit with the 16-glyph mixtape ring, the brushed centre
   cap, and the flat AirPlay icon in the bottom-right corner.
   The channel buttons sit differently per size: in medium, NTS 1 is to the
   left of NTS 2, side by side; in large, NTS 1 is stacked above NTS 2.
3. In both sizes, confirm the recessed readout shows two rows at all times, in
   every state (idle, playing, paused, connecting, failed, mixtape): NTS 1 with
   a red cue dot above NTS 2 with a bone cue dot, each with its live show
   title or a `Live radio` fallback. Neither row carries a
   number badge, and no mixtape name appears in the readout, even while a
   mixtape plays. The two rows have equal height and share one recessed
   background without a divider.
4. Confirm each title sits above its optional detail and the text is vertically
   centered beside the cue dot. Check that a long title ends in an ellipsis
   and uses up to two lines when there is no detail. During station switches,
   check the provider log for `getTimeline`. A playing or connecting live
   channel adds an entry per upcoming rebroadcast track change; other states
   stay a single entry that refreshes after 15 minutes.

## Faceplate controls

Run each in both medium and large.

1. Tap the red NTS 1 button: NTS 1 starts, its LED lights. Tap the bone NTS 2
   button: switches to NTS 2.
2. Tap the dial cap while a live channel is playing or paused, or while idle.
   The dialed mixtape starts with the pointer in place and no dial detents.
   Tap again to pause the mixtape, then tap again to resume it. The LED and
   mixtape glyph glow should switch together as soon as the widget updates.
3. Tap each of the 16 mixtape glyphs: that mixtape plays, the pointer moves to
   it, the glyph is bright with a glow, and the mixtape LED lights. Pause and
   confirm the glow and LED go off while the pointer stays.
4. Tap the bottom-right flat AirPlay icon: macOS presents the per-app AirPlay route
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

1. Keep the host running a few minutes before either channel's current show
   ends (the large readout shows `until HH:MM`). Playback is not required.
2. Without touching the widget, confirm that row's title rolls over to the
   next show shortly after the scheduled end. The first re-fetch is 15 s after the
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
3. Stay idle, pause, play a mixtape, or let the stream stall: both rows keep
   rolling over on the same schedule, because the host refreshes live
   metadata for its whole lifetime
   (`log stream --predicate 'category == "RadioPlayerService"'` keeps showing
   `live metadata refresh` lines).

## Failure path

1. Disable network temporarily.
2. Tap a channel: the failed source's LED turns red, and both rows stay
   visible; in large that channel's readout row says `No signal — tap to retry`.
3. Re-enable network and tap again: playback recovers.
