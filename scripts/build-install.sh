#!/bin/bash
# Build ad-hoc signed, install to /Applications/NTS Radio.app, register and launch once.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -project NTSWidgetHost.xcodeproj -scheme NTSWidgetHost -configuration Release -derivedDataPath build build CODE_SIGN_IDENTITY=- | tail -5
APP=build/Build/Products/Release/NTSWidgetHost.app
rm -rf "/Applications/NTS Radio.app"
ditto "$APP" "/Applications/NTS Radio.app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/NTS Radio.app"
open -g "/Applications/NTS Radio.app"
