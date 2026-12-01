#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${APP_STORE_CONNECT_API_KEY_JSON:?Set the path to a fastlane App Store Connect API key JSON file}"
git diff --exit-code
git diff --cached --exit-code
node scripts/generate-native-theme.mjs --check
xcodegen generate --spec native-ios/project.yml
output="$(mktemp -d "${TMPDIR:-/tmp}/imadeo-release.XXXXXX")"
xcodebuild -project native-ios/Imadeo.xcodeproj -scheme Imadeo \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$output/Imadeo.xcarchive" -allowProvisioningUpdates archive
xcodebuild -exportArchive -archivePath "$output/Imadeo.xcarchive" \
  -exportOptionsPlist "${IMADEO_EXPORT_OPTIONS_PLIST:-native-ios/ExportOptions.plist}" \
  -exportPath "$output/export" -allowProvisioningUpdates
fastlane pilot upload --ipa "$output/export/Imadeo.ipa" \
  --api_key_path "$APP_STORE_CONNECT_API_KEY_JSON" \
  --app_identifier app.imadeo.mobile --apple_id 6799252901 \
  --skip_waiting_for_build_processing false
