#!/bin/sh
# Turn Wi-Fi on without showing anything, like KOReader's restore-wifi-async.sh, but wait longer
# for the access point: it can take 30 s or more, and the stock script gives up after 15 s and
# switches Wi-Fi off again (which also wrecks any connection someone is making by hand).
#
# usage: enhancer_restore_wifi.sh <KOReader folder> [seconds to wait, default 60]
# Started by enhancer_wifisync.lua; its output goes to KOReader's crash.log.
cd "$1" || exit 1
WAIT="${2:-60}"
up() { cut -d' ' -f1 /proc/uptime; }

echo "[enhancer] restore-wifi: turning Wi-Fi on at $(up), waiting up to ${WAIT}s"
./enable-wifi.sh
echo "[enhancer] restore-wifi: radio up at $(up)"

# Poll four times a second (the stock script's pace); each missed beat is a quarter second lost.
tries=0
limit=$((WAIT * 4))
while ! wpa_cli status 2>/dev/null | grep -q "wpa_state=COMPLETED"; do
    if [ "$tries" -ge "$limit" ]; then
        echo "[enhancer] restore-wifi: no connection after ${WAIT}s, turning Wi-Fi off"
        ./disable-wifi.sh
        exit 1
    fi
    usleep 250000
    tries=$((tries + 1))
done

echo "[enhancer] restore-wifi: associated at $(up), getting an address"
sh plugins/bookorbit_enhancer.koplugin/enhancer_obtain_ip.sh "$1"
echo "[enhancer] restore-wifi: done at $(up)"
