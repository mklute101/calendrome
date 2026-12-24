#!/bin/sh
# Stages the self-contained server the app bundle carries at
# Contents/Resources/server/:
#
#   node                       the pinned official Node runtime (darwin-arm64)
#   dist/src/gui/server.js     the GUI server, with the SPA and schema.sql
#   dist/src/mcp/server.js     the MCP stdio server
#   node_modules/              production dependencies, better-sqlite3 built
#                              for the bundled node
#   package.json, VERSION, LICENSE-node
#
#   macos/scripts/stage-server.sh            # -> macos/build/server, prints the path
#
# The build runs in a copy of the sources under macos/build/stage, so the
# checkout's own dist/ (which a running GUI server may be serving) is
# never rewritten. The Node tarball is cached under macos/build/cache;
# once it and the npm cache are warm a rebuild needs no network.
#
# Environment:
#   CALENDROME_STAGE_REUSE=1   keep an existing macos/build/server whose
#                              VERSION names this commit and this node
set -eu
MACOS="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$MACOS/.." && pwd)"

# Node 24 "Krypton", the active LTS line with better-sqlite3 11 prebuilds
# (ABI 137). To move: change both lines; the checksum is the
# darwin-arm64.tar.gz line of https://nodejs.org/dist/v<version>/SHASUMS256.txt
NODE_VERSION="24.24.0"
NODE_SHA256="a729e07b7a04780eaf657544ab0a6d6c25a64a06f835cbc4caf50d9fe4126e14"

NODE_DIST="node-v$NODE_VERSION-darwin-arm64"
CACHE="$MACOS/build/cache"
WORK="$MACOS/build/stage"
OUT="$MACOS/build/server"
TARBALL="$CACHE/$NODE_DIST.tar.gz"
NODE_HOME="$CACHE/$NODE_DIST"

say() { echo "stage-server: $*" >&2; }
die() { say "$*"; exit 1; }

[ "$(uname -m)" = "arm64" ] || die "arm64 only (this is $(uname -m))"

APP_VERSION="$("$MACOS/scripts/version.sh")"
COMMIT="$(git -C "$REPO" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
if [ "$COMMIT" != "unknown" ] && [ -n "$(git -C "$REPO" status --porcelain 2>/dev/null)" ]; then
  COMMIT="$COMMIT-dirty"
fi

if [ "${CALENDROME_STAGE_REUSE:-0}" = "1" ] && [ -f "$OUT/VERSION" ] \
   && grep -qx "commit=$COMMIT" "$OUT/VERSION" && grep -qx "node=$NODE_VERSION" "$OUT/VERSION" \
   && case "$COMMIT" in *-dirty|unknown) false ;; *) true ;; esac; then
  say "reusing $OUT ($COMMIT)"
  echo "$OUT"
  exit 0
fi

sha256() { shasum -a 256 "$1" | cut -d' ' -f1; }

# 1. The runtime: download once, verify always.
mkdir -p "$CACHE"
if [ -f "$TARBALL" ] && [ "$(sha256 "$TARBALL")" != "$NODE_SHA256" ]; then
  say "cached $NODE_DIST.tar.gz fails its checksum; fetching again"
  rm -f "$TARBALL"
fi
if [ ! -f "$TARBALL" ]; then
  say "downloading $NODE_DIST.tar.gz"
  curl -fL --retry 3 -sS -o "$TARBALL.part" "https://nodejs.org/dist/v$NODE_VERSION/$NODE_DIST.tar.gz"
  GOT="$(sha256 "$TARBALL.part")"
  if [ "$GOT" != "$NODE_SHA256" ]; then
    rm -f "$TARBALL.part"
    die "checksum mismatch for $NODE_DIST.tar.gz: got $GOT, want $NODE_SHA256"
  fi
  mv "$TARBALL.part" "$TARBALL"
fi
# Unpacked afresh every time: only the tarball is checksummed, so an
# unpacked tree left in the cache is never trusted.
rm -rf "$NODE_HOME"
tar -xzf "$TARBALL" -C "$CACHE"
[ "$("$NODE_HOME/bin/node" --version)" = "v$NODE_VERSION" ] || die "$NODE_HOME/bin/node is not v$NODE_VERSION"

# Every npm below is the pinned node's, with nothing of the caller's
# node or npm configuration in reach.
pinned() {
  env -i HOME="$HOME" PATH="$NODE_HOME/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
    npm_config_update_notifier=false npm_config_fund=false npm_config_audit=false "$@"
}

# 2. The build, in a copy of the sources.
say "building $APP_VERSION ($COMMIT) with node v$NODE_VERSION"
rm -rf "$WORK"
mkdir -p "$WORK/repo"
for item in src tests scripts package.json package-lock.json tsconfig.json vite.config.ts; do
  [ -e "$REPO/$item" ] || die "missing $item in the checkout"
  cp -R "$REPO/$item" "$WORK/repo/$item"
done
if [ -d "$REPO/node_modules" ]; then
  # Build tools only (tsc, vite); nothing from here is shipped.
  ln -s "$(cd "$REPO/node_modules" && pwd -P)" "$WORK/repo/node_modules"
else
  (cd "$WORK/repo" && pinned npm ci --prefer-offline >"$WORK/npm-ci-build.log" 2>&1) \
    || die "npm ci failed; see $WORK/npm-ci-build.log"
fi
(cd "$WORK/repo" && pinned npm run build >"$WORK/build.log" 2>&1) \
  || die "npm run build failed; see $WORK/build.log"
for built in dist/src/gui/server.js dist/src/mcp/server.js dist/src/db/schema.sql dist/src/gui/public/index.html; do
  [ -f "$WORK/repo/$built" ] || die "the build produced no $built"
done

# 3. Production dependencies, installed by the node that will run them.
STAGE="$WORK/server"
mkdir -p "$STAGE"
cp "$REPO/package.json" "$REPO/package-lock.json" "$STAGE/"
(cd "$STAGE" && pinned npm ci --omit=dev --prefer-offline >"$WORK/npm-ci-prod.log" 2>&1) \
  || die "npm ci --omit=dev failed; see $WORK/npm-ci-prod.log"
rm -f "$STAGE/package-lock.json"

# 4. The server itself: compiled sources only (no tests, no source maps).
mkdir -p "$STAGE/dist"
rsync -a --exclude '*.map' --exclude '*.d.ts' "$WORK/repo/dist/src" "$STAGE/dist/"
cp "$NODE_HOME/bin/node" "$STAGE/node"
cp "$NODE_HOME/LICENSE" "$STAGE/LICENSE-node"

# 5. Prune what a running server never reads.
NM="$STAGE/node_modules"
rm -rf "$NM/.bin" "$NM/.package-lock.json"
find "$NM" -type d -name .bin -prune -exec rm -rf {} +
# better-sqlite3 needs lib/ and the one addon; the rest is its build tree.
BS="$NM/better-sqlite3"
ADDON="$BS/build/Release/better_sqlite3.node"
[ -f "$ADDON" ] || die "better-sqlite3 has no addon at $ADDON; see $WORK/npm-ci-prod.log"
mv "$ADDON" "$WORK/better_sqlite3.node"
rm -rf "$BS/build" "$BS/deps" "$BS/src" "$BS/binding.gyp"
mkdir -p "$BS/build/Release"
mv "$WORK/better_sqlite3.node" "$ADDON"
find "$NM" -type f \( -name '*.map' -o -name '*.d.ts' -o -name '*.d.mts' -o -name '*.d.cts' \
  -o -name '*.tsbuildinfo' -o -name 'README*' -o -name 'CHANGELOG*' -o -name 'HISTORY*' \
  -o -name '.npmignore' -o -name '.eslintrc*' -o -name '.editorconfig' \) -delete
# Other packages' tests, and zod's TypeScript sources beside its build.
find "$NM" -type d \( -name test -o -name tests -o -name __tests__ \) -prune -exec rm -rf {} +
find "$NM" -type f \( -name '*.test.js' -o -name '*.test.ts' -o -name '*.test.mjs' -o -name '*.test.cjs' -o -name '*.spec.js' \) -delete
rm -rf "$NM/zod/src"
# OpenTelemetry ships three builds of everything; node loads build/src.
find "$NM/@opentelemetry" -type d \( -path '*/build/esm' -o -path '*/build/esnext' \) -prune -exec rm -rf {} +
# Nothing a dev server or a test runner needs may ride along.
for dev in vite vitest @playwright playwright playwright-core typescript react react-dom @vitejs esbuild rollup; do
  [ ! -e "$NM/$dev" ] || die "dev dependency $dev reached the staged server"
done

# 6. VERSION.
{
  echo "app=$APP_VERSION"
  echo "node=$NODE_VERSION"
  echo "commit=$COMMIT"
} >"$STAGE/VERSION"

# 7. Sign every Mach-O ad hoc. No hardened runtime: it buys nothing
# without a Developer ID and notarization, and without it node's JIT
# needs no entitlements. (See macos/README.md, "Download and install".)
find "$STAGE" -type f -exec file {} + | grep 'Mach-O' | cut -d: -f1 >"$WORK/machos.txt"
while IFS= read -r macho; do
  codesign --force --sign - "$macho" >/dev/null 2>&1 || die "codesign failed for $macho"
done <"$WORK/machos.txt"

# 8. Prove it runs: bundled node, bundled addon, nothing from the caller.
(cd "$STAGE" && env -i HOME="$HOME" PATH=/usr/bin:/bin ./node -e '
  const Database = require("better-sqlite3");
  const db = new Database(":memory:");
  if (db.prepare("select 1 as one").get().one !== 1) process.exit(1);
' >"$WORK/smoke.log" 2>&1) || die "the staged node cannot load better-sqlite3; see $WORK/smoke.log"

rm -rf "$OUT"
mv "$STAGE" "$OUT"

say "staged $(du -sh "$OUT" | cut -f1) at $OUT"
say "  node          $(du -sh "$OUT/node" | cut -f1)"
say "  node_modules  $(du -sh "$OUT/node_modules" | cut -f1)"
say "  dist          $(du -sh "$OUT/dist" | cut -f1)"
echo "$OUT"
