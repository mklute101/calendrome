#!/bin/sh
# Xcode build phase ("Embed server" in project.yml): copies the staged
# server (scripts/stage-server.sh -> build/server) to
# Contents/Resources/server before the app is signed. Runs only when the
# build sets CALENDROME_BUNDLE_SERVER=true (scripts/build-app.sh does for
# Release); otherwise it removes a copy an earlier build left behind.
set -eu
MACOS="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$MACOS/build/server"
DEST="${TARGET_BUILD_DIR:?run from Xcode}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?run from Xcode}/server"

if [ "${CALENDROME_BUNDLE_SERVER:-false}" != "true" ]; then
  rm -rf "$DEST"
  exit 0
fi
for needed in node VERSION package.json dist/src/gui/server.js dist/src/mcp/server.js \
              node_modules/better-sqlite3/build/Release/better_sqlite3.node; do
  [ -e "$SRC/$needed" ] || {
    echo "error: embed-server: no staged server at $SRC ($needed is missing); run macos/scripts/stage-server.sh"
    exit 1
  }
done
mkdir -p "$DEST"
rsync -a --delete "$SRC/" "$DEST/"
# Staged signed; a Mach-O that lost its signature would break the seal.
for macho in "$DEST/node" "$DEST/node_modules/better-sqlite3/build/Release/better_sqlite3.node"; do
  codesign --verify --strict "$macho" 2>/dev/null || codesign --force --sign - "$macho" || {
    echo "error: embed-server: cannot sign $macho"
    exit 1
  }
done
