#!/bin/sh
# Builds macos/build/Calendrome.app: xcodegen, then xcodebuild.
#   macos/scripts/build-app.sh [Debug|Release]
#   CALENDROME_EXTENSIONS=false macos/scripts/build-app.sh   # no widget extension, no App Intents
set -eu
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"

# The widget extension and the App Intents (extensions.yml) are on by default.
export CALENDROME_EXTENSIONS="${CALENDROME_EXTENSIONS:-true}"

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
# The copy run-sandbox.sh launches: its own bundle identifier, no widgets.
scripts/make-sandbox-app.sh >/dev/null
echo "$(pwd)/build/Calendrome.app"
