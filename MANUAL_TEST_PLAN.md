# Manual Test Plan (macOS)

Acceptance checks for the Atonemo x NTS hardware widget. Automated geometry and
state tests live in `NTSWidgetHostTests`; this plan covers what only the
installed widget can show.

## Preconditions

- macOS 14+, full Xcode installed (`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`).
- `./scripts/build-install.sh` has installed `/Applications/NTS Radio.app`.
- `pluginkit -m -i com.calebsmiler.NTSWidget.NTSWidgetExtension` prints the extension.
- `pgrep -fl "NTS Radio.app"` shows the host after `open -a "/Applications/NTS Radio.app"`.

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

## Failure path

1. Disable network temporarily.
2. Tap a channel: the failed source's LED turns red; in large the readout
   says so.
3. Re-enable network and tap again: playback recovers.
