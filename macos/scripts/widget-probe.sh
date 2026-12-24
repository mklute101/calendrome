#!/bin/sh
# Runs the widget extension's data path inside the extension's own App
# Sandbox: builds calendrome-widget-probe, signs it ad hoc with
# CalendromeWidgets.entitlements, and runs it against a snapshot file.
#
#   CALENDROME_WIDGET_DIR=<dir under ~/Library/Application Support/Calendrome/Widgets> \
#     macos/scripts/widget-probe.sh [--now <ISO>]
#
# The directory must be one the app wrote a snapshot to (launch it with
# the same CALENDROME_WIDGET_DIR) and must sit under the path the
# entitlement names, or the sandbox refuses the read. Exit 0: snapshot
# read and server reached; 2: file unreadable; 3: server unreachable.
set -eu
MACOS="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d -t calendrome-widget-probe)"
trap 'rm -rf "$WORK"' EXIT

(cd "$MACOS/CalendromeKit" && swift build --product calendrome-widget-probe >/dev/null)
BIN="$(cd "$MACOS/CalendromeKit" && swift build --show-bin-path)/calendrome-widget-probe"
# A sandboxed tool needs a bundle identifier for its container: a flat
# bundle, the directory named after its executable, signed as one.
mkdir "$WORK/probe"
cp "$BIN" "$WORK/probe/probe"
cat > "$WORK/probe/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.calendrome.mac.widgets-probe</string>
<key>CFBundleName</key><string>probe</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force --sign - --entitlements "$MACOS/CalendromeWidgets/CalendromeWidgets.entitlements" "$WORK/probe" 2>/dev/null
"$WORK/probe/probe" "$@"
