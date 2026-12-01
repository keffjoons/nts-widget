# Widget Tuner layout

The medium and large macOS widgets show NTS 1, NTS 2, and the 16-station mixtape dial on a hardware-style faceplate. The `hardware` layout uses separate channel modules, a mixtape jog wheel, and an AirPlay picker; it has no volume slider. The `two-lane` layout simplifies that faceplate; its recessed readout always shows NTS 1 (red cue) above NTS 2 (bone cue), never a mixtape name, and loops a title right to left only when it is wider than its lane.

## Sub-features

- `layout-medium-live` fits the controls and channel readout inside `systemMedium` (`344x164` pt, `688x328` px at 2x for `two-lane`).
- `layout-large-live` fits the full dial and channel readouts inside `systemLarge` (`344x344` pt, `688x688` px at 2x for `two-lane`).
- `layout-mixtape-dial` highlights the active mixtape in both layouts.
- `layout-hardware-sheet-music-and-pause` covers the large `hardware` widget with Sheet Music active and the medium widget with a mixtape paused.
- `layout-two-lane-states` covers both lanes while NTS 1, NTS 2, or a mixtape plays, paused, connecting, idle, failed, short titles, long titles, missing metadata, and Reduce Motion in the `two-lane` layout.
- `layout-two-lane-marquee` covers the right-to-left marquee scrub frames and looping GIFs.

## How to get to it (user POV)

- Right-click the macOS desktop, choose **Edit Widgets**, search for **NTS Radio**, and add either the Medium or Large widget.
- Observe the widget on the desktop or in Notification Center while playing NTS 1, playing a mixtape, or paused.
- Run `verify-nts-widget.sh render` to capture the static fixtures for the checkout's layout.

## Driving it with verify-nts-widget.sh

Preconditions:

- `verify-nts-widget.sh doctor` printed `doctor: PASS` and confirmed 16 PNG icons in `NTSWidgetExtension/MixtapeIcons/`.
- `OUT_DIR` and `SCRATCH_DIR` point to unique paths outside the repository checkout.

- **Render the current layout.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh render --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR"`. Expect exit code `0`. Check the first line of `$OUT_DIR/previews/manifest.txt` for the layout, then six PNGs for `hardware` or 16 PNGs plus 12 `motion/` files for `two-lane`. For `two-lane`, medium measures `688x328` and large `688x688`. The historical `hardware` sizes are `676x296` and `676x708`.
- **Verify the station catalog.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR" --only NTSWidgetHostTests/StationTests`. Expect all `StationTests` cases to pass.
- **Inspect the `hardware` previews.** Open every PNG listed in the manifest. Check the active channel indicator, mixtape dial, AirPlay button, rounded rim, and large readout deck. Confirm that `05-large-volume-low.png` highlights the Sheet Music glyph and shows Sheet Music in the readout, and that the paused mixtape indicator is off.
- **Inspect the `two-lane` previews.** Open every PNG listed in the manifest. Check the clearance around the red button, mixtape LED, and AirPlay well and the concentric readout corners. Confirm that every capture shows a red-cued NTS 1 row above a bone-cued NTS 2 row, that no mixtape name appears in the readout, that a missing title reads a muted `Live radio`, that `06-medium-short-titles.png` and `08-medium-reduce-motion.png` show still titles (the latter tail-truncated), and that paused, connecting, idle, and failed captures differ only in LEDs, glow, and the failed row's caption.
- **Inspect the marquee motion.** Open `motion/*-marquee-rtl-*.png` in order and confirm the overflowing title moves right to left while a title that fits stays put. `render` already fails if the `000` and `100` frames differ. Open both GIFs to watch one seamless loop.
- **Verify the lanes and marquee logic.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR" --only NTSWidgetHostTests/LiveReadoutTests --only NTSWidgetHostTests/FaceplateLayoutTests`. Expect every case to pass.
- **Clean scratch files.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh cleanup --scratch-dir "$SCRATCH_DIR" --out-dir "$OUT_DIR"`. Scratch artifacts are removed while all PNGs and `$OUT_DIR/previews/manifest.txt` remain on disk.

## Gotchas

- The expected PNG set is keyed to `Shared/TunerChrome.swift`, so a branch that renames or adds fixtures in `scripts/render-v2.swift` fails `render` until `verify-nts-widget.sh` lists them.
- `render` refuses an `OUT_DIR` whose `previews/` already holds PNGs, so stale captures can never pass as new ones.
- `render` exits with an error if `NTSWidgetExtension/MixtapeIcons/poolside.png` is missing or empty.
- `05-large-volume-low.png` keeps its historical name, but the `hardware` faceplate draws no volume control, so the PNG cannot show the fixture's 20% volume. Verify volume through `RadioPlayerServiceTests` instead.
- Static `ImageRenderer` PNGs verify SwiftUI geometry and palette fidelity only. Real macOS desktop vibrancy and WidgetKit container margins require manual inspection of an installed bundle (`MANUAL_TEST_PLAN.md`).
