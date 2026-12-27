#!/bin/sh
# Makes macos/build/CalendromeSandbox.app from macos/build/Calendrome.app:
# the same binary under its own bundle identifier, so AppKit's own keys
# (window frames, split positions, status-item state) go to
# dev.calendrome.mac.sandbox and never to the real app's preferences,
# however the run ends (quit, Ctrl-C, kill, crash). The copy carries no
# widget extension and no URL scheme, so a sandbox run registers neither.
#
#   macos/scripts/make-sandbox-app.sh        # prints the path
#   macos/scripts/make-sandbox-app.sh <Calendrome.app> <out.app>
#       the same, from another copy: an unzipped release, to try what a
#       downloader gets without touching the real app's preferences
set -eu
MACOS="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$MACOS/build/Calendrome.app}"
SANDBOX="${2:-$MACOS/build/CalendromeSandbox.app}"
SANDBOX_ID="dev.calendrome.mac.sandbox"

[ -d "$APP" ] || { echo "make-sandbox-app: build the app first: macos/scripts/build-app.sh" >&2; exit 1; }

# Up to date already? Same binary, same embedded server (or none in both).
SERVER_VERSION="Contents/Resources/server/VERSION"
if [ -d "$SANDBOX" ] && [ ! "$APP/Contents/MacOS/Calendrome" -nt "$SANDBOX/Contents/MacOS/Calendrome" ] \
   && [ "$(cat "$APP/$SERVER_VERSION" 2>/dev/null)" = "$(cat "$SANDBOX/$SERVER_VERSION" 2>/dev/null)" ] \
   && [ ! "$APP/$SERVER_VERSION" -nt "$SANDBOX/$SERVER_VERSION" ] \
   && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$SANDBOX/Contents/Info.plist" 2>/dev/null)" = "$SANDBOX_ID" ]; then
  echo "$SANDBOX"
  exit 0
fi

rm -rf "$SANDBOX"
cp -R "$APP" "$SANDBOX"
rm -rf "$SANDBOX/Contents/PlugIns"
PLIST="$SANDBOX/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $SANDBOX_ID" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleName CalendromeSandbox" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Delete :CFBundleURLTypes" "$PLIST" 2>/dev/null || true
# The seal covers Info.plist: sign the copy again, ad hoc.
codesign --force --sign - "$SANDBOX" >/dev/null 2>&1 || {
  echo "make-sandbox-app: codesign failed for $SANDBOX" >&2
  exit 1
}
echo "$SANDBOX"
