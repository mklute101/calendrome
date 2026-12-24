#!/bin/sh
# Builds macos/build/Calendrome.app: xcodegen, then xcodebuild.
#   macos/scripts/build-app.sh [Debug|Release]
set -eu
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"

xcodegen generate --spec project.yml --quiet

xcodebuild \
  -project Calendrome.xcodeproj \
  -scheme Calendrome \
  -configuration "$CONFIG" \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData \
  -skipPackagePluginValidation \
  CODE_SIGN_IDENTITY=- \
  build 2>&1 | grep -E '^(/.*(error|warning): |error: |\*\* )' || true

APP="build/DerivedData/Build/Products/$CONFIG/Calendrome.app"
if [ ! -d "$APP" ]; then
  echo "build-app: no app at $APP (rerun xcodebuild without the grep to see why)" >&2
  exit 1
fi
rm -rf build/Calendrome.app
cp -R "$APP" build/Calendrome.app
echo "$(pwd)/build/Calendrome.app"
