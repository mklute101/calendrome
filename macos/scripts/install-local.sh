#!/bin/sh
# Build this checkout and put it in /Applications: the developer's own
# update path. Quits the running app, stops the server that app started
# (never a server from somewhere else), swaps the bundle and reopens it.
# Preferences and the database are not touched.
#
#   macos/scripts/install-local.sh            # Release build with the bundled server
#   CALENDROME_INSTALL_DIR=~/Applications macos/scripts/install-local.sh
set -eu
MACOS="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${CALENDROME_INSTALL_DIR:-/Applications}"
APP="$DEST/Calendrome.app"
PORT="${CALENDROME_GUI_PORT:-3737}"

"$MACOS/scripts/package-release.sh" >/dev/null
ZIP="$(ls -t "$MACOS"/build/release/Calendrome-*-arm64.zip | head -1)"
STAGE="$(mktemp -d -t calendrome-install)"
trap 'rm -rf "$STAGE"' EXIT
ditto -x -k "$ZIP" "$STAGE"
codesign --verify --deep --strict "$STAGE/Calendrome.app"

osascript -e 'tell application id "dev.calendrome.mac" to quit' >/dev/null 2>&1 || true
sleep 2
PID="$(lsof -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null | awk 'NR==2{print $2}')"
if [ -n "$PID" ] && ps -p "$PID" -o command= | grep -q "^$APP/Contents/Resources/server/"; then
  kill "$PID"
  sleep 1
fi

rm -rf "$APP"
ditto "$STAGE/Calendrome.app" "$APP"

# A Release build registers its widget extension from the build folder;
# only the installed copy should stay registered.
pluginkit -m -v -p com.apple.widgetkit-extension 2>/dev/null \
  | grep -i calendrome | grep -o "/.*\.appex" | grep -v "^$DEST/" \
  | while read -r ext; do pluginkit -r "$ext" >/dev/null 2>&1 || true; done

open "$APP"
echo "install-local: $(tr '\n' ' ' < "$APP/Contents/Resources/server/VERSION")-> $APP"
