#!/usr/bin/env bash
# Lint our Lua with KOReader's own luacheck settings. Pass files to lint only those.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KOREADER="${KOREADER_DIR:-$ROOT/../koreader}"
cd "$ROOT"
if [ $# -eq 0 ]; then set -- plugins patches tests; fi
LUACHECK="${LUACHECK:-$HOME/.luarocks/bin/luacheck}"
[ -x "$LUACHECK" ] || LUACHECK="$(command -v luacheck || true)"  # Lua 5.1 build; /usr/bin one is 5.5 and broken
# KOReader's own settings when it is checked out next to this repo, else the copy in this repo (as in CI).
CONFIG="$KOREADER/.luacheckrc"
[ -f "$CONFIG" ] || CONFIG="$ROOT/.luacheckrc"
"$LUACHECK" --config "$CONFIG" "$@"
