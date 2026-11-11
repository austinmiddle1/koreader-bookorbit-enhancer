# shellcheck shell=bash disable=SC2034,SC1091
# Shared settings for deploy.sh and pull-log.sh. Source it, don't run it.
#
# Where the Kobo is comes from the environment or from local.env in the repo root
# (git-ignored), e.g.:
#   KOBO_HOST=192.168.1.50        # the Kobo's IP (KOReader > Network > SSH server shows it)
#   KOBO_PORT=2222                # KOReader's SSH server default
#   KOBO_USER=root
#   KOBO_KEY=~/.ssh/kobo_ed25519  # optional; default key if unset
# KOReader's SSH server only takes public keys by default: put the public key in
# <koreader>/settings/SSH/authorized_keys on the Kobo (over USB), or see KOReader's SSH menu.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ -f "$ROOT/local.env" ] && . "$ROOT/local.env"

KOBO_PORT="${KOBO_PORT:-2222}"
KOBO_USER="${KOBO_USER:-root}"
KOBO_DIR="${KOBO_DIR:-/mnt/onboard/.adds/koreader}"   # KOReader's folder on the Kobo
PLUGIN_NAME="bookorbit_enhancer.koplugin"

kobo_need_host() {
    if [ -z "${KOBO_HOST:-}" ]; then
        echo "Set KOBO_HOST (the Kobo's IP) in the environment or in $ROOT/local.env," >&2
        echo "after turning on KOReader > Network > SSH server on the Kobo." >&2
        exit 2
    fi
}

# Runs a command on the Kobo. stdin passes through (used for tar).
kobo_ssh() {
    local opts=(-p "$KOBO_PORT" -o ConnectTimeout=8 -o BatchMode=yes -o StrictHostKeyChecking=accept-new)
    [ -n "${KOBO_KEY:-}" ] && opts+=(-i "${KOBO_KEY/#\~/$HOME}")
    # shellcheck disable=SC2029  # the command is meant to expand here
    ssh "${opts[@]}" "$KOBO_USER@$KOBO_HOST" "$@"
}

kobo_check() {
    if ! kobo_ssh true 2>/dev/null; then
        echo "Can't reach $KOBO_USER@$KOBO_HOST:$KOBO_PORT over SSH." >&2
        echo "  - Is the SSH server on (KOReader > Network > SSH server), and Wi-Fi up?" >&2
        echo "  - Is your public key in $KOBO_DIR/settings/SSH/authorized_keys on the Kobo?" >&2
        echo "  - Or deploy over USB: scripts/deploy.sh --usb" >&2
        return 1
    fi
}
