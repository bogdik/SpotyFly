#!/bin/sh
# Run on the PC, e.g. busybox ash tests/test-mini1-recovery.sh
set -eu
cd "$(dirname "$0")/.."
grep() {
    if [ "${3:-}" = /system/vendor/quasar/quasar.cfg ]; then
        printf '{"deviceType":"%s"}\n' "$model" | command grep "$1" "$2"
    else
        command grep "$@"
    fi
}
mini1=0
model=yandexmini_2
. ./station/alice-mini1-recovery.sh
[ "$mini1" = 0 ]
model=yandexmini
. ./station/alice-mini1-recovery.sh
[ "$mini1" = 1 ]

# All state is in this shell. No real Spotify, network or device operations.
PID=/proc/sys/kernel/pid_max
up() { echo "$clock"; }
log() { :; }
sleep() { clock=$((clock + $1)); }
mini_online() {
    probes=$((probes+1))
    [ "$scenario" != offline ] && { [ "$scenario" != lost ] || [ "$probes" -lt 3 ]; }
}
mini_idle() { [ "$scenario" != search ]; }
snapshot() {
    printf '{"status":"%s","item":{"uri":"spotify:track:%s"},"context":{"uri":"spotify:%s:A"},"position_ms":%s,"is_active":%s}\n' \
        "$status" "$track" "$context" "$position" "$active"
}
ctl() {
    if [ "$1" = now ]; then snapshot; return 0; fi
    calls="${calls:+$calls }$*"
    case "$1" in
        pause) status=paused ;;
        play)
            status=buffering
            if [ "$#" = 2 ]; then
                position=0
                if [ "$scenario" = reload ]; then position=4000; fi
            fi
            case "$scenario" in
                progress) position=1 ;;
                changed) track=B ;;
                phone) active=false ;;
                paused) status=paused ;;
            esac ;;
        seek) position=$2 ;;
        deactivate) active=false ;;
        activate) active=true; status=paused
            if [ "$scenario" = reconnect ]; then position=1234; fi ;;
    esac
    return 0
}
run_case() (
    scenario=$1; expected=$2; calls=""; clock=1000; probes=0
    active=true; a=true; status=buffering; position=0; context=track; track=A
    case "$scenario" in
        seek) position=53400; context=playlist ;;
        restore) position=32000 ;;
        playing) status=playing; position=7654 ;;
        inactive) active=false; a=false ;;
    esac
    for tick in 1 2 3; do
        now=$(snapshot)
        if [ "$scenario" = missing ]; then now='{"status":"buffering","item":{"uri":"spotify:track:A"},"is_active":true}'; fi
        if mini_stuck; then calls="$calls restart"; fi
        sleep 10
    done
    if [ "$calls" != "$expected" ]; then echo "FAIL $scenario: $calls (expected $expected)" >&2; exit 1; fi
    if [ "$scenario" = stuck ]; then
        for tick in 1 2 3; do
            if mini_stuck; then exit 1; fi
        done
        [ "$calls" = "$expected" ]
    fi
    echo "ok $scenario"
)
for scenario in offline search inactive playing missing; do run_case "$scenario" ""; done
for scenario in progress changed phone paused; do run_case "$scenario" "pause play"; done
reload="pause play play spotify:track:A"
connect="deactivate activate play"
run_case reload "$reload"
run_case reconnect "$reload $connect"
run_case lost "$reload $connect"
run_case stuck "$reload $connect restart"
run_case seek "pause play seek 53400 $connect restart"
run_case restore "$reload seek 32000 $connect restart"

# Extract only the post-skip handler, never the daemon loop.
eval "$(sed -n '/^resume_landing() (/,/^)/p' station/alice-auto-advance.sh)"
landing_test() (
    scenario=$1; expected=$2
    KICK=/unused; STATE=/mock; SRC=station/alice-auto-advance.sh
    R=fake_control; SOLO_DATA=/unused; JOURNAL=/dev/null
    skip_gen=15; skip_time=$(cut -d. -f1 /proc/uptime)
    uri=spotify:track:Old; status=playing; now='{"is_active":true}'
    cat() { if [ "$scenario" = newsearch ]; then echo 16; else echo 15; fi; }
    fake_control() {
        case "$2" in
            now) printf '%s' "$again" ;;
            play) echo play >&3 ;;
        esac
    }
    landing='{"status":"paused","item":{"uri":"spotify:track:A"},"context":{"uri":"spotify:track:A"},"position_ms":0,"is_active":true}'
    again=$landing
    case "$scenario" in
        expired) skip_time=$((skip_time-10)) ;;
        waspaused) status=paused ;;
        phone) again=$(echo "$landing" | sed 's/true/false/') ;;
        moved) again=$(echo "$landing" | sed 's/:0,/:2000,/') ;;
        other) again=$(echo "$landing" | sed 's/track:A/track:B/g') ;;
        album) landing=$(echo "$landing" | sed 's/track:A/album:A/2') ;;
    esac
    result=$(resume_landing 3>&1)
    [ "$result" = "$expected" ] || { echo "FAIL landing $scenario"; exit 1; }
    echo "ok landing $scenario"
)
landing_test stale play
for scenario in expired waspaused phone moved other album search newsearch; do landing_test "$scenario" ""; done

# Use the launcher's function with simulated /proc/mounts and tmpfs tools.
eval "$(sed -n '/^mini1_cache() {/,/^}/p' station/soloist-daemon.sh)"
cache_test() (
    scenario=$1; expected=$2; CACHE=.; attempts=0; blocks=16384
    mounts_text="tmpfs /tmp tmpfs rw 0 0"
    case "$scenario" in
        reuse|wrong_size) mounts_text="$mounts_text
mini1cache . tmpfs rw 0 0" ;;
        foreign) mounts_text="$mounts_text
other . tmpfs rw 0 0" ;;
        nested) mounts_text="$mounts_text
other ./cache tmpfs rw 0 0" ;;
        disk) mounts_text="disk /tmp ext4 rw 0 0" ;;
    esac
    if [ "$scenario" = wrong_size ]; then blocks=32768; fi
    grep() { printf '%s\n' "$mounts_text" | command grep "$1" "$2"; }
    awk() {
        if [ "$1" = -v ]; then
            printf '%s\n' "$mounts_text" | command awk "$1" "$2" "$3"
        else command awk "$@"; fi
    }
    ls() { if [ "$scenario" = occupied ]; then echo cache; fi; }
    mount() {
        attempts=$((attempts+1))
        [ "$*" = "-t tmpfs -o size=16m,mode=0700,nosuid,nodev,noexec mini1cache ." ] &&
            [ "$scenario" != denied ]
    }
    df() { echo "mini1cache $blocks 0 $blocks 0% ."; }
    if mini1_cache; then result=ok; else result=skip; fi
    [ "$result/$attempts" = "$expected" ] || { echo "FAIL cache $scenario"; exit 1; }
    echo "ok cache $scenario"
)
cache_test empty ok/1
cache_test reuse ok/0
cache_test denied skip/1
for scenario in occupied foreign nested disk wrong_size; do cache_test "$scenario" skip/0; done
