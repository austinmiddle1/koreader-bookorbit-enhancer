#!/usr/bin/env bash
# Stop the running emulator, if any.
pkill -x luajit 2>/dev/null || true
for _ in $(seq 1 20); do pgrep -x luajit >/dev/null || exit 0; sleep 0.25; done
pkill -9 -x luajit 2>/dev/null || true
