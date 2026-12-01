# Widget Tuner layout

The medium and large macOS widgets show NTS 1, NTS 2, and the 16-station mixtape dial on a hardware-style faceplate. The `hardware` layout has separate channel modules, a mixtape jog wheel, and an AirPlay picker. The `two-lane` layout adds a recessed readout that always shows NTS 1 (red cue) above NTS 2 (bone cue), with a static title and optional detail per lane.

## Sub-features

- `layout-medium-live` fits the controls and channel readout inside `systemMedium` (`344x164` pt, `688x328` px at 2x for `two-lane`).
- `layout-large-live` fits the full dial and channel readouts inside `systemLarge` (`344x344` pt, `688x688` px at 2x for `two-lane`).
- `layout-mixtape-dial` highlights the active mixtape in both layouts. The dial cap plays or pauses the selected mixtape.
- `layout-hardware-sheet-music-and-pause` covers the large `hardware` widget with Sheet Music active and the medium widget with a mixtape paused.
- `layout-two-lane-states` covers playback, pause, connecting, idle, failure, and both short and long titles with and without metadata.

## How to get to it (user POV)

- Right-click the macOS desktop, choose **Edit Widgets**, search for **NTS Radio**, and add either the Medium or Large widget.
- Observe the widget on the desktop or in Notification Center while playing NTS 1, playing a mixtape, or paused.
- Run `verify-nts-widget.sh render` to capture the static fixtures for the checkout's layout.

## Driving it with verify-nts-widget.sh

Preconditions:

- `verify-nts-widget.sh doctor` printed `doctor: PASS` and confirmed 16 PNG icons in `NTSWidgetExtension/MixtapeIcons/`.
- `OUT_DIR` and `SCRATCH_DIR` point to unique paths outside the repository checkout.

- **Render the current layout.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh render --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR"`. Expect exit code `0`. Check the first line of `$OUT_DIR/previews/manifest.txt` for the layout, then six PNGs for `hardware` or 16 PNGs for `two-lane`. For `two-lane`, medium measures `688x328` and large `688x688`. The historical `hardware` sizes are `676x296` and `676x708`.
- **Verify the station catalog.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR" --only NTSWidgetHostTests/StationTests`. Expect all `StationTests` cases to pass.
- **Inspect the `hardware` previews.** Open every PNG listed in the manifest. Check the active channel indicator, mixtape dial, AirPlay button, rounded rim, and large readout deck. Confirm that `05-large-volume-low.png` highlights the Sheet Music glyph and shows Sheet Music in the readout, and that the paused mixtape indicator is off.
- **Inspect the `two-lane` previews.** Open every PNG listed in the manifest. Check the clearance around the controls and the concentric readout corners. Expect the red NTS 1 cue above the bone NTS 2 cue, in equal-height rows with a continuous background. Check that titles and details are centered vertically in their lanes, that missing titles read `Live radio`, and that the long title in `08-medium-long-title-no-detail.png` wraps and truncates on its second line.
- **Verify the lanes and timeline.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR" --only NTSWidgetHostTests/LiveReadoutTests --only NTSWidgetHostTests/FaceplateLayoutTests`. Expect every case to pass.
- **Clean scratch files.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh cleanup --scratch-dir "$SCRATCH_DIR" --out-dir "$OUT_DIR"`. Scratch artifacts are removed while all PNGs and `$OUT_DIR/previews/manifest.txt` remain on disk.

## Gotchas

- The expected PNG set is keyed to `Shared/TunerChrome.swift`, so a branch that renames or adds fixtures in `scripts/render-v2.swift` fails `render` until `verify-nts-widget.sh` lists them.
- `render` refuses an `OUT_DIR` whose `previews/` already holds PNGs, so stale captures can never pass as new ones.
- `render` exits with an error if `NTSWidgetExtension/MixtapeIcons/poolside.png` is missing or empty.
- `05-large-volume-low.png` keeps its historical name, but the `hardware` faceplate draws no volume control, so the PNG cannot show the fixture's 20% volume. Verify volume through `RadioPlayerServiceTests` instead.
- Static `ImageRenderer` PNGs verify SwiftUI geometry and palette fidelity only. Real macOS desktop vibrancy and WidgetKit container margins require manual inspection of an installed bundle (`MANUAL_TEST_PLAN.md`).
