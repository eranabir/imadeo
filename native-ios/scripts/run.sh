#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
node scripts/generate-native-theme.mjs --check
xcodegen generate --spec native-ios/project.yml
destination="${IMADEO_SIMULATOR_ID:-$(xcrun simctl list devices booted -j | python3 -c 'import json,sys; print(next(d["udid"] for devices in json.load(sys.stdin)["devices"].values() for d in devices if d["state"] == "Booted"))')}"
xcodebuild -project native-ios/Imadeo.xcodeproj -scheme Imadeo \
  -destination "platform=iOS Simulator,id=$destination" \
  -derivedDataPath native-ios/.build/xcode CODE_SIGN_IDENTITY=- build
xcrun simctl install "$destination" native-ios/.build/xcode/Build/Products/Debug-iphonesimulator/Imadeo.app
xcrun simctl launch "$destination" app.imadeo.mobile.nativeqa
