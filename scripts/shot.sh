#!/usr/bin/env bash
# Screenshot the emulator to shots/latest.png (pixel coords match tap.sh).
#   scripts/shot.sh            screenshot what's on screen now
#   scripts/shot.sh --restart  restart the emulator first (picks up Lua changes)
#   scripts/shot.sh --out F    also copy the shot to F
# Saves KOReader's own framebuffer via enhancer_devinput.lua; window grabs can be stale on XWayland.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CMD="$ROOT/.emu-home/devinput.cmd"
LATEST="$ROOT/shots/latest.png"
OUT=""; RESTART=0
while [ $# -gt 0 ]; do
    case "$1" in
        --restart) RESTART=1 ;;
        --out) OUT="$2"; shift ;;
        *) echo "unknown arg: $1" >&2; exit 2 ;;
    esac
    shift
done

if [ "$RESTART" = 1 ]; then
    "$ROOT/scripts/emu-stop.sh"
    : > "$ROOT/logs/emu.log" 2>/dev/null || true
    setsid nohup "$ROOT/scripts/emu.sh" -b >/dev/null 2>&1 &
    for _ in $(seq 1 120); do grep -q '\[enhancer\] devinput: watching' "$ROOT/logs/emu.log" 2>/dev/null && break; sleep 0.25; done
    sleep 2  # let KOReader finish drawing
fi

pgrep -x luajit >/dev/null || { echo "emulator not running (run scripts/emu.sh)" >&2; exit 1; }
mkdir -p "$ROOT/shots"
TMP="$ROOT/shots/.shot-$$.png"
echo "shot $TMP" > "$CMD.tmp" && mv "$CMD.tmp" "$CMD"
for _ in $(seq 1 50); do [ -s "$TMP" ] && [ ! -e "$CMD" ] && break; sleep 0.1; done
[ -s "$TMP" ] || { echo "no screenshot from emulator (is bookorbit_enhancer.koplugin loaded?)" >&2; exit 1; }
sleep 0.2; mv "$TMP" "$LATEST"
[ -n "$OUT" ] && cp "$LATEST" "$OUT"
echo "$LATEST ($(magick identify -format '%wx%h' "$LATEST"))"
