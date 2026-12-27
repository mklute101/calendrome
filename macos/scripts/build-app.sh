#!/bin/sh
# Builds macos/build/Calendrome.app: xcodegen, then xcodebuild.
#   macos/scripts/build-app.sh [Debug|Release]
#   CALENDROME_EXTENSIONS=false macos/scripts/build-app.sh   # no widget extension, no App Intents
#   CALENDROME_BUNDLE_SERVER=false macos/scripts/build-app.sh Release   # no server inside
#
# CALENDROME_BUNDLE_SERVER puts the self-contained server
# (scripts/stage-server.sh) at Contents/Resources/server. Release
# defaults to true, Debug to false: a Debug app runs the checkout's
# dist/ and builds in seconds.
set -eu
cd "$(dirname "$0")/.."
CONFIG="${1:-Debug}"

# The widget extension and the App Intents (extensions.yml) are on by default.
export CALENDROME_EXTENSIONS="${CALENDROME_EXTENSIONS:-true}"

if [ "$CONFIG" = "Release" ]; then BUNDLE_DEFAULT=true; else BUNDLE_DEFAULT=false; fi
BUNDLE_SERVER="${CALENDROME_BUNDLE_SERVER:-$BUNDLE_DEFAULT}"
if [ "$BUNDLE_SERVER" = "true" ]; then
  scripts/stage-server.sh >/dev/null
fi
VERSION="$(scripts/version.sh)"
BUILD_NUMBER="$(scripts/version.sh build)"
# What "Report a Problem" names when the app carries no server VERSION.
COMMIT="$(git rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"

xcodegen generate --spec project.yml --quiet

xcodebuild \
  -project Calendrome.xcodeproj \
  -scheme Calendrome \
  -configuration "$CONFIG" \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData \
  -skipPackagePluginValidation \
  CODE_SIGN_IDENTITY=- \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CALENDROME_COMMIT="$COMMIT" \
  CALENDROME_BUNDLE_SERVER="$BUNDLE_SERVER" \
  build 2>&1 | grep -E '^(/.*(error|warning): |error: |\*\* )' || true

APP="build/DerivedData/Build/Products/$CONFIG/Calendrome.app"
if [ ! -d "$APP" ]; then
  echo "build-app: no app at $APP (rerun xcodebuild without the grep to see why)" >&2
  exit 1
fi
rm -rf build/Calendrome.app
cp -R "$APP" build/Calendrome.app
if [ "$BUNDLE_SERVER" = "true" ]; then
  [ -x build/Calendrome.app/Contents/Resources/server/node ] || {
    echo "build-app: the server was not embedded (rerun xcodebuild without the grep to see why)" >&2
    exit 1
  }
  codesign --verify --deep --strict build/Calendrome.app || {
    echo "build-app: build/Calendrome.app fails codesign --verify --deep --strict" >&2
    exit 1
  }
fi
# The copy run-sandbox.sh launches: its own bundle identifier, no widgets.
scripts/make-sandbox-app.sh >/dev/null
echo "$(pwd)/build/Calendrome.app"
