#!/usr/bin/env bash
# Copy the plugin (and any userpatches) to the Kobo. Lints and runs the tests first.
#
#   scripts/deploy.sh                  over SSH (see scripts/lib-kobo.sh for setup)
#   scripts/deploy.sh --usb [DIR]      to a Kobo mounted over USB (DIR = its mount point; found
#                                      automatically if it's under /run/media or /media)
#   scripts/deploy.sh --backup         first save the Kobo's KOReader settings, history, plugins and
#                                      patches to backups/ (do this before your first deploy)
#   scripts/deploy.sh --check          only test the SSH connection
#   scripts/deploy.sh -n               dry run: say what would happen, change nothing
#   scripts/deploy.sh --no-checks      skip lint and tests
#
# Restart KOReader afterwards (menu > Exit > Restart KOReader) to load the new code.
# Panic button on the Kobo: an empty file named enhancer.disabled in the KOReader folder.
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=lib-kobo.sh
. "$(dirname "$0")/lib-kobo.sh"

MODE=ssh; USB_DIR=""; BACKUP=0; CHECK_ONLY=0; DRY=0; CHECKS=1
while [ $# -gt 0 ]; do
    case "$1" in
        --usb) MODE=usb; if [ $# -gt 1 ] && [ "${2#-}" = "$2" ]; then USB_DIR="$2"; shift; fi ;;
        --backup) BACKUP=1 ;;
        --check) CHECK_ONLY=1 ;;
        -n|--dry-run) DRY=1 ;;
        --no-checks) CHECKS=0 ;;
        -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
        *) echo "unknown arg: $1 (see --help)" >&2; exit 2 ;;
    esac
    shift
done

say() { echo "deploy: $*"; }
run() { if [ "$DRY" = 1 ]; then echo "  (dry run) $*"; else "$@"; fi; }

PLUGIN_SRC="$ROOT/plugins/$PLUGIN_NAME"
[ -d "$PLUGIN_SRC" ] || { echo "no plugin at $PLUGIN_SRC" >&2; exit 1; }
VERSION="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
git -C "$ROOT" diff --quiet HEAD 2>/dev/null || VERSION="$VERSION+uncommitted"
STAMP="$VERSION $(date '+%Y-%m-%d %H:%M')"

# Patches to send: our own *.lua only. Never delete other patches on the device.
shopt -s nullglob
PATCHES=("$ROOT"/patches/*.lua)
shopt -u nullglob

# ---------------------------------------------------------------- checks
if [ "$CHECKS" = 1 ] && [ "$CHECK_ONLY" = 0 ]; then
    say "lint"; "$ROOT/scripts/lint.sh" >/dev/null || { echo "lint failed; fix it or use --no-checks" >&2; exit 1; }
    if [ -x "${BUSTED:-$HOME/.luarocks/bin/busted}" ]; then
        say "tests"; (cd "$ROOT" && "${BUSTED:-$HOME/.luarocks/bin/busted}" tests >/dev/null) \
            || { echo "tests failed; fix them or use --no-checks" >&2; exit 1; }
    fi
fi

# ---------------------------------------------------------------- what to back up
BACKUP_PATHS='settings settings.reader.lua history.lua plugins patches'
backup_name="$ROOT/backups/koreader-$(date +%Y%m%d-%H%M%S).tar.gz"
# Each backup holds the BookOrbit login, so only the newest few are kept.
KEEP_BACKUPS=3
prune_backups() {
    [ "$DRY" = 1 ] && return 0
    # shellcheck disable=SC2012
    ls -t "$ROOT"/backups/koreader-*.tar.gz 2>/dev/null | tail -n +$((KEEP_BACKUPS + 1)) | while IFS= read -r old; do rm -f -- "$old"; done
}

# ---------------------------------------------------------------- USB
if [ "$MODE" = usb ]; then
    if [ -z "$USB_DIR" ]; then
        for d in /run/media/"$USER"/* /media/"$USER"/* /media/* /mnt/*; do
            [ -d "$d/.kobo" ] && { USB_DIR="$d"; break; }
        done
    fi
    [ -n "$USB_DIR" ] && [ -d "$USB_DIR/.adds/koreader" ] || {
        echo "Couldn't find a mounted Kobo (a folder with .kobo and .adds/koreader)." >&2
        echo "Plug it in and mount it, or pass the mount point: scripts/deploy.sh --usb /path" >&2
        exit 1
    }
    DEST="$USB_DIR/.adds/koreader"
    [ "$CHECK_ONLY" = 1 ] && { say "found a Kobo at $USB_DIR"; exit 0; }
    if [ "$BACKUP" = 1 ]; then
        say "backing up to $backup_name"
        run mkdir -p "$ROOT/backups"
        # shellcheck disable=SC2086,SC2046
        [ "$DRY" = 1 ] || (cd "$DEST" && tar -cf - $(ls -d $BACKUP_PATHS 2>/dev/null)) | gzip > "$backup_name"
        prune_backups
    fi
    say "copying the plugin to $DEST/plugins/$PLUGIN_NAME ($STAMP)"
    run mkdir -p "$DEST/plugins"
    run rsync -a --delete --exclude='.*' "$PLUGIN_SRC/" "$DEST/plugins/$PLUGIN_NAME/"
    [ "$DRY" = 1 ] || echo "$STAMP" > "$DEST/plugins/$PLUGIN_NAME/.deployed"
    if [ ${#PATCHES[@]} -gt 0 ]; then
        say "copying ${#PATCHES[@]} patch file(s)"
        run mkdir -p "$DEST/patches"
        run cp "${PATCHES[@]}" "$DEST/patches/"
    fi
    run sync
    say "done. Eject the Kobo; KOReader loads the new code when it starts."
    exit 0
fi

# ---------------------------------------------------------------- SSH
kobo_need_host
say "checking $KOBO_USER@$KOBO_HOST:$KOBO_PORT"
kobo_check
[ "$CHECK_ONLY" = 1 ] && { say "connection ok"; exit 0; }

if [ "$BACKUP" = 1 ]; then
    say "backing up to $backup_name"
    run mkdir -p "$ROOT/backups"
    [ "$DRY" = 1 ] || kobo_ssh "cd '$KOBO_DIR' && tar -cf - \$(ls -d $BACKUP_PATHS 2>/dev/null)" | gzip > "$backup_name"
    prune_backups
fi

say "copying the plugin to $KOBO_DIR/plugins/$PLUGIN_NAME ($STAMP)"
if [ "$DRY" = 1 ]; then
    echo "  (dry run) tar the plugin | ssh: unpack to $PLUGIN_NAME.new, swap it in, write .deployed"
else
    # Unpack beside the old copy and swap, so a dropped connection leaves the old plugin intact.
    # (The .new folder doesn't end in .koplugin, so KOReader never loads it.)
    (cd "$PLUGIN_SRC" && tar -cf - -- *) | kobo_ssh "set -e; cd '$KOBO_DIR/plugins' && rm -rf '$PLUGIN_NAME.new' && mkdir '$PLUGIN_NAME.new' && tar -xf - -C '$PLUGIN_NAME.new' && echo '$STAMP' > '$PLUGIN_NAME.new/.deployed' && rm -rf '$PLUGIN_NAME' && mv '$PLUGIN_NAME.new' '$PLUGIN_NAME' && sync"
fi
if [ ${#PATCHES[@]} -gt 0 ]; then
    say "copying ${#PATCHES[@]} patch file(s)"
    if [ "$DRY" = 1 ]; then echo "  (dry run) tar the patches | ssh: unpack into $KOBO_DIR/patches"; else
        tar -C "$ROOT/patches" -cf - "${PATCHES[@]##*/}" | kobo_ssh "mkdir -p '$KOBO_DIR/patches' && tar -xf - -C '$KOBO_DIR/patches' && sync"
    fi
fi
say "done ($STAMP). Restart KOReader on the Kobo (menu > Exit > Restart KOReader) to load it."
say "check the result with scripts/pull-log.sh"
