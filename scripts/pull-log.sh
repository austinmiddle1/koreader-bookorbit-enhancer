#!/usr/bin/env bash
# Copy KOReader's crash.log from the Kobo to logs/kobo-crash.log and show our lines.
#   scripts/pull-log.sh          the last 60 lines mentioning [enhancer] or BookOrbit
#   scripts/pull-log.sh -n 200   more lines
#   scripts/pull-log.sh --all    the whole file
# Turn on debug logging in KOReader's developer options first, or only warnings and errors appear.
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=lib-kobo.sh
. "$(dirname "$0")/lib-kobo.sh"

LINES=60; ALL=0
while [ $# -gt 0 ]; do
    case "$1" in
        -n) LINES="${2:?-n needs a number}"; shift ;;
        --all) ALL=1 ;;
        -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
        *) echo "unknown arg: $1" >&2; exit 2 ;;
    esac
    shift
done

kobo_need_host
kobo_check
mkdir -p "$ROOT/logs"
OUT="$ROOT/logs/kobo-crash.log"
kobo_ssh "cat '$KOBO_DIR/crash.log'" > "$OUT"
echo "saved $OUT ($(wc -l < "$OUT") lines)"
if [ "$ALL" = 1 ]; then cat "$OUT"; else grep -a "\[enhancer\]\|BookOrbit" "$OUT" | tail -n "$LINES" || true; fi
