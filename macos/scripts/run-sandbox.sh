#!/bin/sh
# Starts a throwaway GUI server on a copy of the demo database and
# launches the built app against it, with its own defaults suite and
# under its own bundle identifier (build/CalendromeSandbox.app). Never
# touches port 3737, calendrome.db or the app's real preferences, however
# the run ends.
#
#   macos/scripts/run-sandbox.sh [port] [-- app flags...]
#   macos/scripts/run-sandbox.sh 3851 -- --snapshot /tmp/x.png --after 3
#   macos/scripts/run-sandbox.sh 3851 -- --reset-onboarding       # rehearse first run
#
# Environment:
#   CALENDROME_SANDBOX_DIR   where the DB copy and logs go (default: a temp dir)
#   CALENDROME_SERVER_JS     the built server (default: the one inside the app when it
#                            carries one, run by its own node; else <repo>/dist/src/gui/server.js)
#   CALENDROME_SANDBOX_NOW   the pinned clock (default 2026-10-16T12:45:00Z, the demo week)
#   CALENDROME_SANDBOX_KEEP  1 keeps the DB copy from the last run instead of a fresh one
#   CALENDROME_SANDBOX_EMPTY 1 starts from an empty database on the real clock: what a
#                            newcomer sees. Default is the populated demo week.
#   CALENDROME_SANDBOX_CLAUDE 1 lets the terminal pane start Claude. It is never the
#                            user's own Claude: it gets a throwaway config directory (no
#                            memory, no installed plugins, no connectors; it will ask to
#                            log in), the plugin from this checkout, a calendrome MCP on
#                            the sandbox database, and an empty working directory.
set -eu
MACOS="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$MACOS/.." && pwd)"

PORT=3851
if [ $# -gt 0 ] && [ "$1" != "--" ]; then PORT="$1"; shift; fi
if [ $# -gt 0 ] && [ "$1" = "--" ]; then shift; fi
if [ "$PORT" = "3737" ]; then
  echo "run-sandbox: 3737 is the real server; pick another port" >&2
  exit 64
fi

DIR="${CALENDROME_SANDBOX_DIR:-$(mktemp -d -t calendrome-sandbox)}"
EMPTY="${CALENDROME_SANDBOX_EMPTY:-0}"
if [ "$EMPTY" = "1" ]; then NOW="${CALENDROME_SANDBOX_NOW:-}"; else NOW="${CALENDROME_SANDBOX_NOW:-2026-10-16T12:45:00Z}"; fi
SUITE="dev.calendrome.mac.sandbox.$PORT"
SANDBOX_ID="dev.calendrome.mac.sandbox"

[ -d "$MACOS/build/Calendrome.app" ] || { echo "run-sandbox: build the app first: macos/scripts/build-app.sh" >&2; exit 1; }
# The same binary under another bundle identifier: AppKit's own keys go
# to $SANDBOX_ID, so even a killed run leaves dev.calendrome.mac alone.
APP="$("$MACOS/scripts/make-sandbox-app.sh")"
# A bundled server runs under the node it was built for; a checkout's
# dist/ under the node on PATH.
BUNDLED="$APP/Contents/Resources/server"
NODE_BIN=node
if [ -n "${CALENDROME_SERVER_JS:-}" ]; then
  SERVER_JS="$CALENDROME_SERVER_JS"
elif [ -x "$BUNDLED/node" ] && [ -f "$BUNDLED/dist/src/gui/server.js" ]; then
  SERVER_JS="$BUNDLED/dist/src/gui/server.js"
  NODE_BIN="$BUNDLED/node"
else
  SERVER_JS="$REPO/dist/src/gui/server.js"
fi
[ -f "$SERVER_JS" ] || { echo "run-sandbox: no server at $SERVER_JS (npm run build, or set CALENDROME_SERVER_JS)" >&2; exit 1; }
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  echo "run-sandbox: port $PORT is already in use" >&2
  exit 1
fi

mkdir -p "$DIR"
if [ "${CALENDROME_SANDBOX_KEEP:-0}" != "1" ] || [ ! -f "$DIR/demo.db" ]; then
  rm -f "$DIR/demo.db" "$DIR/demo.db-shm" "$DIR/demo.db-wal"
  # Empty: no file at all; the server creates and migrates one.
  if [ "$EMPTY" != "1" ]; then cp "$REPO/demo/calendrome-demo.db" "$DIR/demo.db"; fi
fi

# The pane's Claude, isolated. The directories are set for every run, so
# even a Claude started by hand in a sandbox shell tab is the throwaway
# one; CALENDROME_SANDBOX_CLAUDE only decides whether Claude tabs start.
CLAUDE_HOME="$DIR/claude-home"
WORKSPACE="$DIR/workspace"
mkdir -p "$CLAUDE_HOME" "$WORKSPACE"
# A config directory alone does not keep connectors out: logging in brings
# the account's claude.ai ones (mail, calendar, chat) along.
export ENABLE_CLAUDEAI_MCP_SERVERS=false
MCP_JS="$(cd "$(dirname "$SERVER_JS")/../mcp" 2>/dev/null && pwd)/server.js"
if [ "${CALENDROME_SANDBOX_CLAUDE:-0}" = "1" ]; then
  command -v claude >/dev/null 2>&1 || { echo "run-sandbox: claude is not on PATH" >&2; exit 1; }
  [ -f "$MCP_JS" ] || { echo "run-sandbox: no MCP server at $MCP_JS" >&2; exit 1; }
  CLAUDE_CONFIG_DIR="$CLAUDE_HOME" claude mcp remove -s user calendrome >/dev/null 2>&1 || true
  if [ -n "$NOW" ]; then
    CLAUDE_CONFIG_DIR="$CLAUDE_HOME" claude mcp add -s user calendrome \
      -e CALENDROME_DB="$DIR/demo.db" -e CALENDROME_NOW="$NOW" -- "$NODE_BIN" "$MCP_JS" >/dev/null
  else
    CLAUDE_CONFIG_DIR="$CLAUDE_HOME" claude mcp add -s user calendrome \
      -e CALENDROME_DB="$DIR/demo.db" -- "$NODE_BIN" "$MCP_JS" >/dev/null
  fi
  defaults write "$SUITE" calendrome-terminal-extra-args "--plugin-dir $REPO/plugin"
  # The plugin's GUI hook keeps a pid file under ~/.calendrome by default.
  export CALENDROME_GUI_PID_FILE="$DIR/gui.pid"
  if [ -f "$HOME/.claude/calendrome.local.md" ]; then
    echo "run-sandbox: note: the planner skills read ~/.claude/calendrome.local.md by its real path," >&2
    echo "             so this Claude can still see (and edit) that one file. See issue #237." >&2
  fi
  export CALENDROME_TERMINAL_LIVE=1
fi

if [ -n "$NOW" ]; then export CALENDROME_NOW="$NOW"; else unset CALENDROME_NOW; fi
CALENDROME_DB="$DIR/demo.db" PORT="$PORT" \
  "$NODE_BIN" "$SERVER_JS" >"$DIR/server.log" 2>&1 &
SERVER_PID=$!
cleanup() {
  kill "$SERVER_PID" 2>/dev/null || true
  # The throwaway suite goes with the run, and so do the empty stubs
  # cfprefsd leaves behind. A plist with anything in it is never removed.
  defaults delete "$SUITE" >/dev/null 2>&1 || true
  sleep 3
  # The sandbox bundle's own domain holds only window state. It is
  # shared by concurrent sandbox runs, so it goes when the last one does.
  if ! pgrep -f "CalendromeSandbox.app/Contents/MacOS/Calendrome" >/dev/null 2>&1; then
    defaults delete "$SANDBOX_ID" >/dev/null 2>&1 || true
  fi
  for domain in "$SUITE" "$SANDBOX_ID"; do
    file="$HOME/Library/Preferences/$domain.plist"
    if [ -f "$file" ] && [ "$(plutil -p "$file" 2>/dev/null | tr -d ' \n')" = "{}" ]; then
      rm -f "$file"
    fi
  done
}
trap cleanup EXIT INT TERM

i=0
until curl -fsS "http://127.0.0.1:$PORT/api/version" >/dev/null 2>&1; do
  i=$((i + 1))
  if [ "$i" -gt 50 ] || ! kill -0 "$SERVER_PID" 2>/dev/null; then
    echo "run-sandbox: the server did not come up; see $DIR/server.log" >&2
    exit 1
  fi
  sleep 0.2
done
echo "run-sandbox: server pid $SERVER_PID on :$PORT, db $DIR/demo.db, suite $SUITE"

# The binary directly, not `open`: the environment reaches it and the
# script waits for it. A fresh suite means onboarding shows, which is
# the point of a rehearsal; pass --skip-onboarding to go straight in.
if [ -n "$NOW" ]; then export CALENDROME_APP_NOW="$NOW"; else unset CALENDROME_APP_NOW; fi
unset CALENDROME_NOW
CLAUDE_CONFIG_DIR="$CLAUDE_HOME" CALENDROME_CLAUDE_DIR="$WORKSPACE" \
CALENDROME_GUI_PORT="$PORT" CALENDROME_REPO_DIR="$REPO" \
  "$APP/Contents/MacOS/Calendrome" \
  --defaults-suite "$SUITE" --no-supervisor "$@"
