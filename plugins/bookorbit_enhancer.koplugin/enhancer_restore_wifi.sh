#!/bin/sh
# Turn Wi-Fi on without showing anything, like KOReader's restore-wifi-async.sh, but wait longer
# for the access point: it can take 30 s or more, and the stock script gives up after 15 s and
# switches Wi-Fi off again (which also wrecks any connection someone is making by hand).
#
# usage: enhancer_restore_wifi.sh <KOReader folder> [seconds to wait, default 60]
# Started by enhancer_wifisync.lua; its output goes to KOReader's crash.log.
cd "$1" || exit 1
WAIT="${2:-60}"

echo "[enhancer] restore-wifi: turning Wi-Fi on, waiting up to ${WAIT}s"
./enable-wifi.sh

waited=0
while ! wpa_cli status 2>/dev/null | grep -q "wpa_state=COMPLETED"; do
    if [ "$waited" -ge "$WAIT" ]; then
        echo "[enhancer] restore-wifi: no connection after ${waited}s, turning Wi-Fi off"
        ./disable-wifi.sh
        exit 1
    fi
    sleep 1
    waited=$((waited + 1))
done

echo "[enhancer] restore-wifi: associated after ${waited}s, getting an address"
./obtain-ip.sh
echo "[enhancer] restore-wifi: done"
