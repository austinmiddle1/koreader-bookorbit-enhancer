#!/usr/bin/env bash
# Send a gesture to the emulator, in shots/latest.png pixel coordinates.
#   scripts/tap.sh 300 400             tap
#   scripts/tap.sh 300 400 hold        long-press
#   scripts/tap.sh 300 400 swipe west  swipe (north/south/east/west)
# Works via the dev input file read by enhancer_devinput.lua (xdotool clicks don't reach XWayland apps).
set -euo pipefail
[ $# -ge 2 ] || { echo "usage: tap.sh x y [tap|hold|double_tap|swipe DIR]" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CMD="$ROOT/.emu-home/devinput.cmd"
pgrep -x luajit >/dev/null || { echo "emulator not running" >&2; exit 1; }
printf '%s %s %s %s\n' "${3:-tap}" "$1" "$2" "${4:-}" > "$CMD.tmp"
mv "$CMD.tmp" "$CMD"
for _ in $(seq 1 20); do [ -e "$CMD" ] || break; sleep 0.1; done
[ -e "$CMD" ] && { echo "emulator didn't pick up the command (is bookorbit_enhancer.koplugin loaded?)" >&2; exit 1; }
sleep "${TAP_SETTLE:-0.8}"  # let the screen redraw
