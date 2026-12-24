#!/usr/bin/env bash
# Regenerate Fixtures/rare: the response shapes the demo week never produces.
#
# Two throwaway sandbox servers, one after the other on the same port:
#   1. a demo DB copy seeded by seed-agent-fixtures.mjs + seed-rare-shapes.mjs,
#      then driven through rare writes by record_rare_shapes.py;
#   2. a brand-new empty database (record_rare_shapes.py --empty).
# Never touches the real database or port 3737.
#
# usage: macos/scripts/record-rare-shapes.sh
#
# env:
#   CALENDROME_SERVER_BUILD  repo root holding a built dist/ (default: this repo; run `npm run build` first)
#   FIXTURE_PORT             sandbox port (default 3842; 3737 is refused)
#   FIXTURE_SCRATCH          scratch dir for the DB copies (default: mktemp)
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
build="${CALENDROME_SERVER_BUILD:-$repo}"
port="${FIXTURE_PORT:-3842}"
now="2026-10-16T12:45:00Z" # the demo's "today"; the recorder's dates assume it
scratch="${FIXTURE_SCRATCH:-$(mktemp -d "${TMPDIR:-/tmp}/calendrome-rare.XXXXXX")}"
out="$repo/macos/CalendromeKit/Tests/CalendromeKitTests/Fixtures/rare"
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
pid=""
trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null || true' EXIT

serve() { # serve <db>: start a sandbox server and wait for it
  CALENDROME_DB="$1" PORT="$port" CALENDROME_NOW="$now" node "$server" >"$scratch/server.log" 2>&1 &
  pid=$!
  for _ in $(seq 1 50); do
    if curl -fsS "http://127.0.0.1:$port/api/version" >/dev/null 2>&1; then return 0; fi
    sleep 0.1
  done
  echo "sandbox server did not start; see $scratch/server.log" >&2
  exit 1
}

stop() {
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  pid=""
}

rm -rf "$out"
mkdir -p "$out"

# 1. The seeded sandbox.
db="$scratch/rare.db"
rm -f "$db" "$db-wal" "$db-shm" "$db.pre-agent-placement.bak"
cp "$repo/demo/calendrome-demo.db" "$db"
CALENDROME_NOW="$now" node "$here/seed-agent-fixtures.mjs" "$db" "$build" >/dev/null
node "$here/seed-rare-shapes.mjs" "$db" "$build"
serve "$db"
python3 "$here/record_rare_shapes.py" "http://127.0.0.1:$port" "$out" "$scratch"
stop

# 2. A database with nothing in it: the server creates and migrates it.
empty="$scratch/empty.db"
rm -f "$empty" "$empty-wal" "$empty-shm"
serve "$empty"
python3 "$here/record_rare_shapes.py" "http://127.0.0.1:$port" "$out" "$scratch" --empty
stop
