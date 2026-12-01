# Widget Tuner layout

The medium and large macOS widgets show NTS 1, NTS 2, and the 16-station mixtape dial. The original Tuner layout uses a dark dial and channel card. The hardware layout uses separate channel modules, a mixtape jog wheel, and a volume slider.

## Sub-features

- `layout-medium-live` fits the controls and channel readout inside `systemMedium` (`338x148` pt, `676x296` px at 2x).
- `layout-large-live` fits the full dial and channel readouts inside `systemLarge` (`338x354` pt, `676x708` px at 2x).
- `layout-mixtape-dial` highlights the active mixtape in both layouts.
- `layout-paused-and-offline` covers the pause and unavailable fixtures for the original Tuner layout.
- `layout-dots-ring` covers the original Tuner's dots-only ring mode (`showsIcons: false`) on `systemLarge`.
- `layout-hardware-volume-and-pause` covers the large widget at low volume and the medium widget with a mixtape paused.

## How to get to it (user POV)

- Right-click the macOS desktop, choose **Edit Widgets**, search for **NTS Radio**, and add either the Medium or Large widget.
- Observe the widget on the desktop or in Notification Center while playing NTS 1, playing a mixtape, paused, or offline.
- Run `verify-nts-widget.sh render` to capture the static fixtures for the checkout's layout.

## Driving it with verify-nts-widget.sh

Preconditions:

- `verify-nts-widget.sh doctor` printed `doctor: PASS` and confirmed 16 PNG icons in `NTSWidgetExtension/MixtapeIcons/`.
- `OUT_DIR` and `SCRATCH_DIR` point to unique paths outside the repository checkout.

- **Render the current layout.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh render --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR"`. Expect exit code `0`. Check `$OUT_DIR/previews/manifest.txt` for seven original Tuner PNGs or six hardware PNGs. Medium measures `676x296` and large measures `676x708`.
- **Verify the station catalog.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR" --only NTSWidgetHostTests/StationTests`. Expect all `StationTests` cases to pass.
- **Inspect the original Tuner previews.** Open every `nts-widget-*.png` listed in the manifest. Check the dial, transport controls, and channel rows. Confirm that Poolside is highlighted in the mixtape captures, the pause capture shows the play glyph, and the unavailable capture shows the retry message. Check the dots-only ring in the large dots capture.
- **Inspect the hardware previews.** Open every numbered PNG listed in the manifest. Check the active channel indicator, mixtape dial, volume slider, rounded rim, and large readout deck. Confirm that the low-volume capture shows a shorter slider fill and that the paused mixtape indicator is off.
- **Clean scratch files.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh cleanup --scratch-dir "$SCRATCH_DIR" --out-dir "$OUT_DIR"`. Scratch artifacts are removed while all PNGs and `$OUT_DIR/previews/manifest.txt` remain on disk.

## Gotchas

- Read `preview_renderer` in `build-preview.log` to confirm which Swift file compiled against the shared view.
- `render` exits with an error if `NTSWidgetExtension/MixtapeIcons/poolside.png` is missing or empty.
- Static `ImageRenderer` PNGs verify SwiftUI geometry and palette fidelity only. Real macOS desktop vibrancy and WidgetKit container margins require manual inspection of an installed bundle (`MANUAL_TEST_PLAN.md`).
