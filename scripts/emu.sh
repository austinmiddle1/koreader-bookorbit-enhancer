#!/usr/bin/env bash
# Start the KOReader emulator with the Enhancer, BookOrbit and patches linked in.
# Extra args go to `kodev run` (e.g. -b to skip the build step).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KOREADER="${KOREADER_DIR:-$ROOT/../koreader}"
BOOKORBIT_PLUGIN="${BOOKORBIT_PLUGIN:-$ROOT/../bookorbit/koreader-plugin/bookorbit.koplugin}"
EMU_HOME="$ROOT/.emu-home"

mkdir -p "$EMU_HOME/plugins" "$ROOT/logs"
ln -sfn "$ROOT/plugins/bookorbit_enhancer.koplugin" "$EMU_HOME/plugins/bookorbit_enhancer.koplugin"
ln -sfn "$BOOKORBIT_PLUGIN" "$EMU_HOME/plugins/bookorbit.koplugin"
ln -sfn "$ROOT/patches" "$EMU_HOME/patches"

export KO_HOME="$EMU_HOME"                       # KOReader data dir
export BOE_DEV_INPUT="$EMU_HOME/devinput.cmd"  # tap.sh writes gestures here
export SDL_VIDEO_DRIVER=x11 SDL_VIDEODRIVER=x11  # XWayland, so xdotool works

# Libra Colour is 1264x1680 @ 300dpi (79:105). EMU_SIZE picks an exact-ratio scale.
case "${EMU_SIZE:-3q}" in
    full) SIZE=(-W 1264 -H 1680 -D 300) ;;
    3q)   SIZE=(-W 948 -H 1260 -D 225) ;;
    half) SIZE=(-W 632 -H 840 -D 150) ;;
    # Clara Colour: 1072x1448 @ 300dpi (a 6-inch screen); clara3q is 3/4 of it
    clara) SIZE=(-W 1072 -H 1448 -D 300) ;;
    clara3q) SIZE=(-W 804 -H 1086 -D 225) ;;
    *) echo "EMU_SIZE must be full, 3q, half, clara or clara3q" >&2; exit 2 ;;
esac
cd "$KOREADER"
./kodev run "${SIZE[@]}" "$@" 2>&1 | tee "$ROOT/logs/emu.log"
