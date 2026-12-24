#!/usr/bin/env bash
# Regenerate Tests/CalendromeKitTests/Fixtures/panels/ts-parity.json: what
# the React SPA computes and renders for the recorded GET fixtures, for the
# Swift panel view models to be compared against (PanelParityTests).
#
# Bundles panel_parity.tsx with the repo's own esbuild (npm install first)
# and runs it under a pinned clock and time zone. Reads fixtures only: no
# server, no database, nothing written under src/.
#
# usage: macos/scripts/record-panel-parity.sh
#
# env:
#   PARITY_NOW   pinned clock (default: the demo's "today", as record-fixtures.sh)
#   PARITY_TZ    viewer time zone (default America/New_York)
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
fixtures="$repo/macos/CalendromeKit/Tests/CalendromeKitTests/Fixtures"
now="${PARITY_NOW:-2026-10-16T12:45:00Z}"
tz="${PARITY_TZ:-America/New_York}"

work="$(mktemp -d "${TMPDIR:-/tmp}/calendrome-parity.XXXXXX")"
trap 'rm -rf "$work"' EXIT
node "$here/panel_parity_build.mjs" "$here/panel_parity.tsx" "$work/panel_parity.cjs"
TZ="$tz" node "$work/panel_parity.cjs" "$fixtures" "$fixtures/panels/ts-parity.json" "$now"
