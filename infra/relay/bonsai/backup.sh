#!/bin/sh
set -eu
umask 077

db=/data/relay.sqlite
NIGHTS_KEPT=7
DEPLOYS_KEPT=2

keep_newest() {
    find /backups -name "relay-*-$1.sqlite.gz" | sort -r | tail -n +$(($2 + 1)) | xargs -r rm -f
}

copy() {
    [ -f "$db" ] || return 0
    find /backups -name 'relay-*.sqlite' -mmin +120 -delete
    out=/backups/relay-$(date -u +%Y%m%dT%H%M%SZ)-$1.sqlite
    while [ -e "$out" ] || [ -e "$out.gz" ]; do
        sleep 1
        out=/backups/relay-$(date -u +%Y%m%dT%H%M%SZ)-$1.sqlite
    done
    if ! sqlite3 "$db" ".timeout 10000" ".backup $out" >&2 ||
        [ "$(sqlite3 "$out" 'PRAGMA integrity_check')" != ok ] ||
        ! gzip "$out"; then
        echo "backup: failed for $out" >&2
        rm -f "$out" "$out.gz"
        return 1
    fi
    keep_newest nightly "$NIGHTS_KEPT"
    keep_newest deploy "$DEPLOYS_KEPT"
    basename "$out.gz"
}

if [ "${1:-}" = deploy ]; then
    copy deploy
    exit
fi

if ! find /backups -name 'relay-*-nightly.sqlite.gz' -mmin -1440 | grep -q .; then
    copy nightly || true
fi
while :; do
    now=$(date -u +%s)
    next=$(date -u -d "$(date -u +%F) 04:17:00" +%s)
    [ "$next" -gt "$now" ] || next=$((next + 86400))
    sleep $((next - now))
    copy nightly || true
done
