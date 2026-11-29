# NTS Radio desktop widget (macOS)

WidgetKit desktop widget for NTS Radio: NTS 1, NTS 2, play/pause, current show name, and all 16 Infinite Mixtapes
(‹ › stepper on the medium widget, a 4×4 key bank on the large one). Styled after joeparkerrees/nts ("Tuner").
Audio plays from a small headless host app (`NTS Radio.app`, no Dock icon) that the widget's links open.

Derived from jigjigjig/nts-macos-widget (MIT) with visual language from joeparkerrees/nts (MIT). See LICENSE.
Controls are `ntsradio://` Links, not App Intents — see `Shared/WidgetAction.swift` for why (ad-hoc signing, no 7-day profile).

Build + install:  `scripts/build-install.sh`
