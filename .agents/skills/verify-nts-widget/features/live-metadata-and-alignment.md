# Live metadata and alignment

The host app fetches live NTS 1 and NTS 2 show titles without serving stale cached responses, decodes HTML entities before persisting titles, and keeps the status line symbol aligned to the first line cap-height midpoint even when a long show title wraps.

## Sub-features

- `metadata-html-decoding` decodes decimal, hex, and named HTML entities in a single pass while leaving plain text, malformed entities, and invalid scalars intact.
- `metadata-cache-bypass` configures `NTSLiveMetadataService` requests with `.reloadIgnoringLocalCacheData`, `Cache-Control: no-cache`, the `nts.live/api/v2/live` endpoint, and a 5-second timeout.
- `status-symbol-alignment` keeps the status indicator centered on the first text line cap midpoint for both single-line and wrapped two-line titles.

## How to get to it (user POV)

- Start NTS 1 or NTS 2 and read the live show name displayed in the widget dial and channel card (for example titles containing apostrophes like `GOD'S WAITING ROOM`).
- Read a long wrapping status title and confirm the indicator stays centered on the first line rather than drifting downward.
- Run targeted `HTMLEntityDecodingTests`, `NTSLiveMetadataRequestTests`, and `FirstLineCenterAlignmentTests` through `verify-nts-widget.sh test`.

## Driving it with verify-nts-widget.sh

Preconditions:

- `verify-nts-widget.sh doctor` printed `doctor: PASS`.
- `OUT_DIR` and `SCRATCH_DIR` point to unique paths outside the repository checkout.

- **Run metadata and alignment tests.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh test --out-dir "$OUT_DIR" --scratch-dir "$SCRATCH_DIR" --only NTSWidgetHostTests/HTMLEntityDecodingTests --only NTSWidgetHostTests/NTSLiveMetadataRequestTests --only NTSWidgetHostTests/FirstLineCenterAlignmentTests`. Exit code is `0`, with 8 `HTMLEntityDecodingTests`, 2 `NTSLiveMetadataRequestTests`, and 4 `FirstLineCenterAlignmentTests` passing.
- **Inspect copied alignment probe PNGs.** List `$OUT_DIR/alignment/` and open the copied `align-*.png` renders produced by `FirstLineCenterAlignmentTests`. Confirm the red marker sits at the vertical midpoint of the first text line on both single-line and two-line probes.
- **Clean scratch files.** Run `.agents/skills/verify-nts-widget/scripts/verify-nts-widget.sh cleanup --scratch-dir "$SCRATCH_DIR" --out-dir "$OUT_DIR"`. Confirm `$OUT_DIR/xcodebuild-test.log`, `$OUT_DIR/test-results.xcresult`, and `$OUT_DIR/alignment/` remain on disk.

## Gotchas

- `NTSLiveMetadataRequestTests` inspects `URLRequest` configuration offline without hitting `nts.live/api/v2/live`. Live upstream API response drift or CloudFront lag requires a separate live check.
- `FirstLineCenterAlignmentTests` prints `ALIGNMENT_RENDER: <path>` to stdout while running inside `NSTemporaryDirectory()`. `verify-nts-widget.sh test` copies those PNGs into `$OUT_DIR/alignment/` so the proof persists after temporary directories clear.
- Single-pass HTML decoding must never rescan a decoded ampersand (`&amp;#039;` stays `&#039;`). Changing decoding to loop breaks `testDecodedAmpersandIsNotRescanned`.
