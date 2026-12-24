#!/usr/bin/env bash
# Regenerate Tests/CalendromeKitTests/Fixtures/panels/ts-parity.json: what
# the React SPA computes and renders for the recorded GET fixtures, for the
# Swift panel view models to be compared against (PanelParityTests).
#
# Bundles panel_parity.tsx with the repo's own esbuild and runs it under a
# pinned clock and time zone. Reads fixtures only: no server, no database.
#
# usage: macos/scripts/record-panel-parity.sh
#
# env:
#   ESBUILD      esbuild binary (default: the nearest node_modules/.bin/esbuild)
#   PARITY_NOW   pinned clock (default: the demo's "today", as record-fixtures.sh)
#   PARITY_TZ    viewer time zone (default America/New_York)
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
fixtures="$repo/macos/CalendromeKit/Tests/CalendromeKitTests/Fixtures"
now="${PARITY_NOW:-2026-10-16T12:45:00Z}"
tz="${PARITY_TZ:-America/New_York}"

esbuild="${ESBUILD:-}"
dir="$repo"
while [ -z "$esbuild" ] && [ "$dir" != "/" ]; do
  if [ -x "$dir/node_modules/.bin/esbuild" ]; then esbuild="$dir/node_modules/.bin/esbuild"; fi
  dir="$(dirname "$dir")"
done
if [ -z "$esbuild" ]; then
  echo "no esbuild found (run npm install, or set ESBUILD)" >&2
  exit 2
fi

work="$(mktemp -d "${TMPDIR:-/tmp}/calendrome-parity.XXXXXX")"
trap 'rm -rf "$work"' EXIT
"$esbuild" "$here/panel_parity.tsx" --bundle --platform=node --format=cjs --jsx=automatic \
  --log-level=warning --outfile="$work/panel_parity.cjs"
TZ="$tz" node "$work/panel_parity.cjs" "$fixtures" "$fixtures/panels/ts-parity.json" "$now"
