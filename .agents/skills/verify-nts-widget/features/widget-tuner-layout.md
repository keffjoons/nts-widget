# Widget Tuner layout

The medium and large macOS widgets show NTS 1, NTS 2, and the 16-station mixtape dial on a hardware-style faceplate. The `hardware` layout uses separate channel modules, a mixtape jog wheel, and an AirPlay picker; it has no volume slider. The `ticker` layout simplifies that faceplate and slides the live show titles through a ticker.

## Sub-features

- `layout-medium-live` fits the controls and channel readout inside `systemMedium` (`338x148` pt, `676x296` px at 2x).
- `layout-large-live` fits the full dial and channel readouts inside `systemLarge` (`338x354` pt, `676x708` px at 2x).
- `layout-mixtape-dial` highlights the active mixtape in both layouts.
- `layout-hardware-sheet-music-and-pause` covers the large `hardware` widget with Sheet Music active and the medium widget with a mixtape paused.
- `layout-ticker-states` covers both ticker channels, paused, connecting, idle, long titles, missing metadata, and the longest mixtape name in the `ticker` layout.

## How to get to it (user POV)

- Right-click the macOS desktop, choose **Edit Widgets**, search for **NTS Radio**, and add either the Medium or Large widget.
- Observe the widget on the desktop or in Notification Center while playing NTS 1, playing a mixtape, or paused.
- Run `verify-nts-widget.sh render` to capture the static fixtures for the checkout's layout.

## Driving it with verify-nts-widget.sh

Preconditions:

- `verify-nts-widget.sh doctor` printed `doctor: PASS` and confirmed 16 PNG icons in `NTSWidgetExtension/MixtapeIcons/`.
- `OUT_DIR` and `SCRATCH_DIR` point to unique paths outside the repository checkout.

- **Render the current layout.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh render --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR"`. Expect exit code `0`. Check the first line of `$OUT_DIR/previews/manifest.txt` for the layout, then six PNGs for `hardware` or 18 for `ticker`. Medium measures `676x296` and large measures `676x708`.
- **Verify the station catalog.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR" --only NTSWidgetHostTests/StationTests`. Expect all `StationTests` cases to pass.
- **Inspect the `hardware` previews.** Open every PNG listed in the manifest. Check the active channel indicator, mixtape dial, AirPlay button, rounded rim, and large readout deck. Confirm that `05-large-volume-low.png` highlights the Sheet Music glyph and shows Sheet Music in the readout, and that the paused mixtape indicator is off.
- **Inspect the `ticker` previews.** Open every PNG listed in the manifest. Confirm that each `*-ticker1.png` and `*-ticker2.png` pair shows a different live channel in the ticker, that long titles and the longest mixtape name stay inside the faceplate, that missing metadata leaves no stray placeholder, and that paused, connecting, and idle captures show distinct transport states.
- **Clean scratch files.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh cleanup --scratch-dir "$SCRATCH_DIR" --out-dir "$OUT_DIR"`. Scratch artifacts are removed while all PNGs and `$OUT_DIR/previews/manifest.txt` remain on disk.

## Gotchas

- The expected PNG set is keyed to `Shared/TunerChrome.swift`, so a branch that renames or adds fixtures in `scripts/render-v2.swift` fails `render` until `verify-nts-widget.sh` lists them.
- `render` refuses an `OUT_DIR` whose `previews/` already holds PNGs, so stale captures can never pass as new ones.
- `render` exits with an error if `NTSWidgetExtension/MixtapeIcons/poolside.png` is missing or empty.
- `05-large-volume-low.png` keeps its historical name, but the `hardware` faceplate draws no volume control, so the PNG cannot show the fixture's 20% volume. Verify volume through `RadioPlayerServiceTests` instead.
- Static `ImageRenderer` PNGs verify SwiftUI geometry and palette fidelity only. Real macOS desktop vibrancy and WidgetKit container margins require manual inspection of an installed bundle (`MANUAL_TEST_PLAN.md`).
