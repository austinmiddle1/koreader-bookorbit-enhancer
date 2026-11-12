#!/usr/bin/env bash
# Checks that everything the Enhancer wraps or calls (scripts/wrap_targets.txt) is still defined in a KOReader and a
# BookOrbit plugin checkout. Usage: check-wrap-targets.sh <koreader dir> <bookorbit.koplugin dir>
# Exit 1 and a list when something is missing. This is a text search for a definition (function X:name(, X.name =
# function, name = {), so it says "probably gone", not "will break"; the Health page is what says what actually broke.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
koreader="${1:?KOReader checkout}"
bookorbit="${2:?BookOrbit plugin folder (bookorbit.koplugin)}"
missing=0
checked=0
while read -r where name flag; do
    case "$where" in ''|\#*) continue ;; esac
    case "$where" in
        koreader) dirs=("$koreader/frontend" "$koreader/plugins") ;;
        bookorbit) dirs=("$bookorbit") ;;
        *) echo "unknown place: $where"; exit 2 ;;
    esac
    checked=$((checked + 1))
    if [ "${flag:-}" = text ]; then
        pattern="\\b$name\\b"
    else
        pattern="(function[^(]*[.:]$name[ ]*\\(|function[ ]+$name[ ]*\\(|(^|[^A-Za-z0-9_])$name[ ]*=[ ]*(function|\\{|require)|\\[\"$name\"\\])"
    fi
    if ! grep -rEq --include='*.lua' "$pattern" "${dirs[@]}" 2>/dev/null; then
        echo "MISSING  $where  $name"
        missing=$((missing + 1))
    fi
done < "$here/wrap_targets.txt"
echo "checked $checked targets, $missing missing"
[ "$missing" -eq 0 ]
