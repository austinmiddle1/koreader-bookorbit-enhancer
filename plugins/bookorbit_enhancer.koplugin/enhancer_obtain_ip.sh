#!/bin/sh
# Get an IP address the way KOReader's obtain-ip.sh does, but without dhcpcd's ARP probing of the
# address it was offered (-A), which costs a few seconds on every connection. If that doesn't give
# the interface an address, run the stock script.
#
# usage: enhancer_obtain_ip.sh <KOReader folder>
# Started by enhancer_restore_wifi.sh and by the NetworkMgr:obtainIP wrap in main.lua; output goes to
# KOReader's crash.log. Times are seconds of uptime, so the gaps between lines are the real durations.
cd "$1" || exit 1
IFACE="${INTERFACE:-wlan0}"
up() { cut -d' ' -f1 /proc/uptime; }
has_address() { ifconfig "$IFACE" 2>/dev/null | grep -q "inet addr:"; }

# The stock script, with only the dhcpcd line changed, so its own clean-up of file descriptors
# (which must not leak into the dhcpcd that keeps running) stays exactly as KOReader ships it.
FAST=/tmp/enhancer-obtain-ip.sh
if [ -f ./obtain-ip.sh ] && sed 's/dhcpcd -d -t 30 -w/dhcpcd -d -A -t 30 -w/' ./obtain-ip.sh >"$FAST" 2>/dev/null \
    && grep -q "dhcpcd -d -A" "$FAST"; then
    echo "[enhancer] obtain-ip: start at $(up), skipping ARP probing"
    sh "$FAST"
    if has_address; then
        echo "[enhancer] obtain-ip: address at $(up)"
        exit 0
    fi
    echo "[enhancer] obtain-ip: no address at $(up), running the stock script"
fi
exec ./obtain-ip.sh
