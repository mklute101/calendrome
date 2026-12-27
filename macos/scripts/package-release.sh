#!/bin/sh
# Packages the downloadable app: a Release build with the server inside,
# zipped with its signatures and symlinks intact.
#
#   macos/scripts/package-release.sh
#   -> macos/build/release/Calendrome-<version>-arm64.zip
#      macos/build/release/Calendrome-<version>-arm64.zip.sha256
#
# The version is package.json's (scripts/version.sh). Ad-hoc signed, not
# notarized: see "Download and install" in macos/README.md, printed below.
# Publishes nothing.
set -eu
MACOS="$(cd "$(dirname "$0")/.." && pwd)"
cd "$MACOS"

VERSION="$(scripts/version.sh)"
NAME="Calendrome-$VERSION-arm64"
OUT="$MACOS/build/release"
ZIP="$OUT/$NAME.zip"

CALENDROME_BUNDLE_SERVER=true scripts/build-app.sh Release >/dev/null
APP="$MACOS/build/Calendrome.app"
SERVER="$APP/Contents/Resources/server"

GOT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[ "$GOT" = "$VERSION" ] || { echo "package-release: the app says $GOT, package.json says $VERSION" >&2; exit 1; }
for needed in node VERSION package.json dist/src/gui/server.js dist/src/mcp/server.js node_modules; do
  [ -e "$SERVER/$needed" ] || { echo "package-release: the app has no server/$needed" >&2; exit 1; }
done

mkdir -p "$OUT"
rm -f "$ZIP" "$ZIP.sha256"
# --norsrc: no AppleDouble ._ entry per file (the signatures are in
# _CodeSignature and in the Mach-Os, not in extended attributes).
ditto -c -k --norsrc --keepParent "$APP" "$ZIP"

# The archive is the product: check what comes out of it, not the build.
CHECK="$(mktemp -d -t calendrome-release)"
trap 'rm -rf "$CHECK"' EXIT
ditto -x -k "$ZIP" "$CHECK"
codesign --verify --deep --strict "$CHECK/Calendrome.app" || {
  echo "package-release: the unzipped app fails codesign --verify --deep --strict" >&2
  exit 1
}

# Nothing of the build machine may ride along: no user paths, no databases.
LEAK="$(grep -rlaE "/Users/$(id -un)|$HOME" "$CHECK/Calendrome.app" | head -5 || true)"
[ -z "$LEAK" ] || { echo "package-release: build paths inside the app:" >&2; echo "$LEAK" >&2; exit 1; }
STRAY="$(find "$CHECK/Calendrome.app" \( -name '*.db' -o -name '*.db-wal' -o -name '*.sqlite' -o -name '.env' -o -name '.env.*' \) | head -5)"
[ -z "$STRAY" ] || { echo "package-release: databases or .env files inside the app:" >&2; echo "$STRAY" >&2; exit 1; }

(cd "$OUT" && shasum -a 256 "$NAME.zip" >"$NAME.zip.sha256")

echo "$ZIP"
echo "$ZIP.sha256"
echo "  version  $VERSION ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist"))"
echo "  server   $(tr '\n' ' ' <"$SERVER/VERSION")"
echo "  size     $(du -sh "$ZIP" | cut -f1) zipped, $(du -sh "$APP" | cut -f1) installed"
echo "  sha256   $(cut -d' ' -f1 "$ZIP.sha256")"
cat <<'STORY'

Opening it (ad-hoc signed, not notarized; macOS 15 and later, 26 included):
  A browser download carries com.apple.quarantine, and so does the app
  unzipped from it. Gatekeeper refuses the first open: "Apple could not
  verify 'Calendrome' is free of malware that may harm your Mac or
  compromise your privacy", with Done and Move to Trash. Control-click >
  Open no longer gets past it.
  1. Unzip, move Calendrome.app to /Applications, open it, choose Done.
  2. System Settings > Privacy & Security, scroll to Security:
     "'Calendrome' was blocked to protect your Mac." Click Open Anyway
     (offered for about an hour after the refused open), confirm with
     Open Anyway again and Touch ID or a password. Once per download.
  Or, in Terminal, before the first open:
     xattr -dr com.apple.quarantine /Applications/Calendrome.app
  A copy made without a browser (curl, scp, a build on this Mac) has no
  quarantine flag and opens directly.
STORY
