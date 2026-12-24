#!/usr/bin/env bash
# Regenerate the CalendromeKit JSON fixtures from a throwaway sandbox server.
#
# Never touches the real database or port 3737: it copies the demo DB into a
# scratch dir, seeds fictional agent runs, starts its own GUI server there
# with the clock pinned into the demo week, records, and stops that server.
#
# usage: macos/scripts/record-fixtures.sh [--no-writes]
#
# env:
#   CALENDROME_SERVER_BUILD  repo root holding a built dist/ (default: this repo; run `npm run build` first)
#   FIXTURE_PORT             sandbox port (default 3841; 3737 is refused)
#   FIXTURE_SCRATCH          scratch dir for the DB copy (default: mktemp)
#   FIXTURE_NOW              pinned server clock (default: the demo's "today")
#   FIXTURE_WEEK             Monday of the demo week (default 2026-10-12)
#
# --no-writes records the GET fixtures only (POST exchanges are left as is).
# Without it the full set is re-recorded: GETs first on the pristine seeded
# sandbox, then every POST route once, then a few "after writes" GETs.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
build="${CALENDROME_SERVER_BUILD:-$repo}"
port="${FIXTURE_PORT:-3841}"
now="${FIXTURE_NOW:-2026-10-16T12:45:00Z}"
week="${FIXTURE_WEEK:-2026-10-12}"
scratch="${FIXTURE_SCRATCH:-$(mktemp -d "${TMPDIR:-/tmp}/calendrome-fixtures.XXXXXX")}"
out="$repo/macos/CalendromeKit/Tests/CalendromeKitTests/Fixtures"
server="$build/dist/src/gui/server.js"

if [ "$port" = "3737" ]; then
  echo "refusing port 3737: that is the real GUI server" >&2
  exit 2
fi
if [ ! -f "$server" ]; then
  echo "no server build at $server (run npm run build, or set CALENDROME_SERVER_BUILD)" >&2
  exit 2
fi
if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "port $port is already in use; set FIXTURE_PORT" >&2
  exit 2
fi

mkdir -p "$scratch"
db="$scratch/fixtures.db"
rm -f "$db" "$db-wal" "$db-shm"
cp "$repo/demo/calendrome-demo.db" "$db"

# Migrate + seed before the server starts, through the build's own core.
CALENDROME_NOW="$now" node "$here/seed-agent-fixtures.mjs" "$db" "$build"

CALENDROME_DB="$db" PORT="$port" CALENDROME_NOW="$now" node "$server" >"$scratch/server.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT

for _ in $(seq 1 50); do
  if curl -fsS "http://127.0.0.1:$port/api/version" >/dev/null 2>&1; then break; fi
  sleep 0.1
done
curl -fsS "http://127.0.0.1:$port/api/version" >/dev/null

if [ "${1:-}" != "--no-writes" ]; then
  rm -rf "$out/get" "$out/exchanges"
fi
python3 "$here/record_fixtures.py" "http://127.0.0.1:$port" "$out" "$scratch" --week "$week" "$@"
