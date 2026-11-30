# Widget Tuner layout

The macOS desktop widget renders the dark Braun-style Tuner interface in both `systemMedium` and `systemLarge` sizes, displaying the 16-station mixtape dial, transport play or stop button, volume bar, and NTS 1 and NTS 2 channel card across live, mixtape, paused, and offline states.

## Sub-features

- `layout-medium-live` fits the dial, transport row, and compact two-channel card inside `systemMedium` (`338x148` pt, `676x296` px at 2x) while playing NTS 1.
- `layout-large-live` fits the full dial, transport bar, and full two-channel card inside `systemLarge` (`338x354` pt, `676x708` px at 2x) without clipping the bottom row.
- `layout-mixtape-dial` highlights the active mixtape icon on the dial ring and displays the mixtape title and blurb in the dial center.
- `layout-paused-and-offline` switches the transport glyph to play when paused and replaces the dial readout with `Couldn't connect` and `Tap to try again.` when offline.
- `layout-dots-ring` renders the dots-only ring mode (`showsIcons: false`) on `systemLarge`.

## How to get to it (user POV)

- Right-click the macOS desktop, choose **Edit Widgets**, search for **NTS Radio**, and add either the Medium or Large widget.
- Observe the widget on the desktop or in Notification Center while playing NTS 1, playing a mixtape, paused, or offline.
- Render all widget visual states headlessly without touching the installed app by running `verify-nts-widget.sh render`.

## Driving it with verify-nts-widget.sh

Preconditions:

- `verify-nts-widget.sh doctor` printed `doctor: PASS` and confirmed 16 PNG icons in `NTSWidgetExtension/MixtapeIcons/`.
- `OUT_DIR` and `SCRATCH_DIR` point to unique paths outside the repository checkout.

- **Render all widget states.** Compile `scripts/render-preview.swift` against `Shared/TunerChrome.swift` and `Shared/Theme.swift` and render the seven PNGs. Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh render --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR"`. Exit code is `0` and `$OUT_DIR/previews/manifest.txt` lists seven PNGs at `676x296` (medium) and `676x708` (large).
- **Verify station catalog invariants.** Confirm all 18 stations (2 live channels plus 16 unique mixtape streams) and wrap-around dial stepping. Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR" --only NTSWidgetHostTests/StationTests`. All four `StationTests` cases pass with zero failures.
- **Inspect live medium and large renders.** Open `$OUT_DIR/previews/nts-widget-medium.png` and `$OUT_DIR/previews/nts-widget-large.png`. Confirm the dark ground, red NTS 1 badge, active red playing dot, stop square glyph, 16 ring icons, and unclipped channel card rows.
- **Inspect mixtape, paused, unavailable, and dots renders.** Open `$OUT_DIR/previews/nts-widget-medium-mixtape.png`, `$OUT_DIR/previews/nts-widget-large-mixtape.png`, `$OUT_DIR/previews/nts-widget-medium-paused.png`, `$OUT_DIR/previews/nts-widget-medium-unavailable.png`, and `$OUT_DIR/previews/nts-widget-large-dots.png`. Confirm Poolside is highlighted on the solid bead, paused shows the play triangle without the live dot, unavailable reads `Couldn't connect` and `Tap to try again.`, and `nts-widget-large-dots.png` shows dots instead of ring icons.
- **Clean scratch files.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh cleanup --scratch-dir "$SCRATCH_DIR" --out-dir "$OUT_DIR"`. Scratch artifacts are removed while all PNGs and `$OUT_DIR/previews/manifest.txt` remain on disk.

## Gotchas

- `scripts/render-preview.swift` must compile with the seven `Shared/*.swift` files. Never fork or copy view code into the renderer or visual checks will drift from `NTSWidgetExtension/NTSWidget.swift`.
- Missing `NTSWidgetExtension/MixtapeIcons/` causes `scripts/render-preview.swift` to fail loudly with exit code `1` instead of drawing blank icon circles.
- Static `ImageRenderer` PNGs verify SwiftUI geometry and palette fidelity only. Real macOS desktop vibrancy and WidgetKit container margins require manual inspection of an installed bundle (`MANUAL_TEST_PLAN.md`).
