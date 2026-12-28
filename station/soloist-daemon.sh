#!/bin/sh
# Keep the official Soloist daemon independent from the legacy receiver.
set -eu
BASE=/data/opt/spotify-connect
DATA=$BASE/receiver-state/soloist/data
# Audio is disposable. Keep it in RAM so it never consumes the small flash
# partition and it is naturally cleared after a reboot.
CACHE=/tmp/soloist-cache
KEY=$BASE/receiver-state/soloist/api-key
PID=/run/soloist-manual.pid

mkdir -p "$CACHE"

# Soloist rejects --cache-size below 100 MB. On Mini 1 cap the filesystem
# instead. Reuse the same mount across keeper restarts. Never cover files
# left by a running/older version, or stack mounts on an unexpected path.
mini1_cache() {
    [ ! -L "$CACHE" ] && [ -d "$CACHE" ] || return 1
    grep -q ' /tmp tmpfs ' /proc/mounts || return 1
    mounts=$(awk -v c="$CACHE" '$2==c || index($2,c"/")==1 {print $1,$2,$3}' /proc/mounts) || return 1
    case "$mounts" in
        "mini1cache $CACHE tmpfs") ;;
        "")
            entries=$(ls -A "$CACHE") || return 1
            [ -z "$entries" ] || return 1
            mount -t tmpfs -o size=16m,mode=0700,nosuid,nodev,noexec mini1cache "$CACHE" || return 1
            ;;
        *) return 1 ;;
    esac
    [ "$(df -k "$CACHE" | awk 'END {print $(NF-4)}')" = 16384 ]
}

running() {
    [ -r "$PID" ] || return 1
    p=$(cat "$PID" 2>/dev/null) || return 1
    case "$p" in ''|*[!0-9]*) return 1;; esac
    kill -0 "$p" 2>/dev/null
}

if ! running && [ -r "$KEY" ]; then
    mini1=0
    [ ! -r "$BASE/alice-mini1-recovery.sh" ] || . "$BASE/alice-mini1-recovery.sh"
    if [ "$mini1" = 1 ] && [ ! -e /run/mini1-cache-unlimited ]; then
        if ! mini1_cache; then
            echo "$(date +%H:%M:%S) mini1: 16 MiB cache unavailable, keeping existing cache" >>/tmp/alice-soloist-keeper.log
        fi
    fi
    rm -f "$PID"
    nohup setsid /data/opt/solo/run.sh \
        --device-name "$(cat "$BASE/receiver-state/device-name" 2>/dev/null || echo "SpotyFly")" \
        --api-key "$(cat "$KEY")" \
        --cache-size 100 --ws 127.0.0.1:19090 \
        --data-dir "$DATA" --cache-dir "$CACHE" \
        </dev/null >/tmp/soloist-manual.log 2>&1 &
    echo "$!" >"$PID"
fi
