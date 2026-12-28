#!/bin/sh
# Sourced by search, auto-advance and the keeper. Only the keeper runs recovery.
grep -Eq '"deviceType"[[:space:]]*:[[:space:]]*"yandexmini"' /system/vendor/quasar/quasar.cfg 2>/dev/null || return 0
mini1=1
mini_state=/data/opt/spotify-connect/receiver-state/web-api
mini_last=-300
mini_retry=0
mini_reset() { mini_key=""; mini_ticks=0; }
mini_reset

# A fresh check through Soloist's actual route. A half-open SOCKS connection
# can outlive curl's timeout on this firmware, so also bound the child externally.
mini_online() (
    PROXY=""
    [ ! -r "$mini_state/net.conf" ] || . "$mini_state/net.conf"
    /opt/bin/curl -fsS -o /dev/null -m 6 --connect-timeout 4 -x "$PROXY" \
        --cacert /data/opt/solo/ca-certificates.crt https://apresolve.spotify.com/ 2>/dev/null &
    child=$!
    (sleep 8; kill -KILL "$child" 2>/dev/null) >/dev/null 2>&1 &
    timer=$!
    wait "$child"; result=$?
    kill "$timer" 2>/dev/null
    wait "$timer" 2>/dev/null
    exit "$result"
)

mini_idle() {
    [ ! -d "$mini_state/search.lock" ] && [ ! -e "$REQ" ] &&
    ! [ "$(cat /tmp/soloist-draining 2>/dev/null || echo 0)" -gt "$(date +%s)" ] 2>/dev/null
}

# ctl now emits compact JSON. Missing fields must never count as zero progress.
mini_read() {
    mini_idle || return 1
    m_uri=$(printf '%s' "$1" | sed -n 's/.*"item":{"uri":"\(spotify:track:[A-Za-z0-9]*\)".*/\1/p')
    m_pos=$(printf '%s' "$1" | sed -n 's/.*"position_ms":\([0-9][0-9]*\).*/\1/p')
    m_status=$(printf '%s' "$1" | sed -n 's/.*"status":"\([a-z]*\)".*/\1/p')
    [ -n "$m_uri" ] && [ -n "$m_pos" ] && printf '%s' "$1" | grep -qF '"is_active":true'
}

mini_same() {
    [ "$(cat "$PID" 2>/dev/null)" = "$m_pid" ] || return 1
    m_now=$(ctl now --json) || return 1
    mini_read "$m_now" && [ "$m_uri" = "$m_track" ]
}

mini_frozen() {
    mini_same && [ "$m_pos" = "$m_start" ] || return 1
    case "$m_status" in playing|buffering) return 0 ;; *) return 1 ;; esac
}

mini_wait() {
    sleep 4
    mini_frozen && return 0
    log "mini1: progress or playback changed after $1, cancel recovery"
    return 1
}

# Called on the keeper's normal 10-second poll. Return success ONLY to request
# a restart now. No queued request can outlive a seek, pause or device switch.
mini_stuck() {
    if [ "$a" != true ] || ! mini_read "$now"; then mini_reset; return 1; fi
    case "$m_status" in
        playing) [ "$m_pos" -lt 2000 ] || { mini_reset; return 1; } ;;
        buffering) ;;
        *) mini_reset; return 1 ;;
    esac
    m_pid=$(cat "$PID" 2>/dev/null) || return 1
    key="$m_pid/$m_uri/$m_pos"
    if [ "$key" != "$mini_key" ]; then
        mini_key=$key; mini_ticks=0
        return 1
    fi
    mini_ticks=$((mini_ticks + 1))
    [ "$mini_ticks" -ge 2 ] && [ "$(up)" -ge "$mini_retry" ] &&
        [ $(( $(up) - mini_last )) -ge 300 ] || return 1
    m_track=$m_uri; m_start=$m_pos
    if ! mini_online; then
        log "mini1: Spotify route unavailable, waiting"
        mini_retry=$(( $(up) + 15 ))
        return 1
    fi
    mini_reset
    mini_frozen || return 1
    log "mini1: frozen at ${m_start}ms, pause/play"
    if ctl pause >/dev/null; then
        mini_same || return 1
        case "$m_status" in
            paused) ctl play >/dev/null || return 1 ;;
            playing|buffering) [ "$m_pos" = "$m_start" ] || return 1
                ctl play >/dev/null || return 1 ;;
            *) return 1 ;;
        esac
    fi
    mini_wait pause/play || return 1

    # Playing a URI replaces an album/playlist context. Keep those queues
    # intact by seeking within the item instead of starting a new context.
    if printf '%s' "$m_now" | grep -qF "\"context\":{\"uri\":\"$m_track\""; then
        log "mini1: reload track"
        if ctl play "$m_track" >/dev/null && [ "$m_start" -gt 0 ]; then
            mini_same || return 1
            case "$m_status" in playing|buffering) ;; *) return 1 ;; esac
            [ "$m_pos" -ge "$m_start" ] || ctl seek "$m_start" >/dev/null
        fi
    else
        log "mini1: retry in context"
        ctl seek "$m_start" >/dev/null
    fi
    mini_wait reload || return 1
    mini_online && mini_frozen || return 1
    log "mini1: reconnect Spotify Connect"
    if ctl deactivate >/dev/null; then
        mini_idle && [ "$(cat "$PID" 2>/dev/null)" = "$m_pid" ] || return 1
        ctl activate >/dev/null || return 1
        sleep 2
        mini_same || return 1
        if [ "$m_status" = paused ]; then ctl play >/dev/null || return 1; fi
    fi
    mini_wait reconnect || return 1
    mini_online && mini_frozen || return 1
    mini_last=$(up)
    was_active=true; was_status=$m_status
    return 0
}
