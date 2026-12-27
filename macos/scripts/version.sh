#!/bin/sh
# The one version number: package.json's. The app ships the server built
# from the same commit, so they share it.
#
#   macos/scripts/version.sh          # 0.1.0   (CFBundleShortVersionString)
#   macos/scripts/version.sh build    # 412     (CFBundleVersion: commits on HEAD)
set -eu
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
case "${1:-version}" in
  version)
    plutil -extract version raw -o - "$REPO/package.json"
    ;;
  build)
    git -C "$REPO" rev-list --count HEAD 2>/dev/null || echo 1
    ;;
  *)
    echo "usage: version.sh [version|build]" >&2
    exit 64
    ;;
esac
