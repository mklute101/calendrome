#!/usr/bin/env bash
# Run the CalendromeKit tests. Extra arguments go to `swift test`.
#
# With only the Command Line Tools (or an Xcode whose license has not been
# accepted yet), SwiftPM does not find the Swift Testing macro plugin on its
# own; this passes its path explicitly. With a working Xcode it is a plain
# `swift test`.
set -euo pipefail
cd "$(dirname "$0")/../CalendromeKit"

clt=/Library/Developer/CommandLineTools
if ! xcodebuild -version >/dev/null 2>&1 && [ -d "$clt/usr/lib/swift/host/plugins/testing" ]; then
  export DEVELOPER_DIR="$clt"
  exec swift test -Xswiftc -plugin-path -Xswiftc "$clt/usr/lib/swift/host/plugins/testing" "$@"
fi
exec swift test "$@"
