#!/usr/bin/env bash

#
#    app_rpt__ultra :: the ultimate controller experience for app_rpt
#    Copyright (C) 2020-2027   John D. Lewis (AI3I)
#
#    This program is free software: you can redistribute it and/or modify
#    it under the terms of the GNU General Public License as published by
#    the Free Software Foundation, either version 3 of the License, or
#    (at your option) any later version.
#
#    This program is distributed in the hope that it will be useful,
#    but WITHOUT ANY WARRANTY; without even the implied warranty of
#    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#    GNU General Public License for more details.
#
#    You should have received a copy of the GNU General Public License
#    along with this program.  If not, see <https://www.gnu.org/licenses/>.
#

# Purges old logs and recordings, and copies a child node's recordings to its
# hub.  Runs from cron:
#   datadumper.sh           nightly: purge, then check the whole archive against
#                           the hub's copy
#   datadumper.sh upload    every 10 minutes: only what is new since last time
#
# Uploads give way to traffic.  One starts only once the node has been quiet for
# 5 seconds, sends at most UPLOADRATE KB/s, and stops within a second or two when
# a signal is received, sent, or heard on a link.  It picks up where it left
# off at the next quiet spell, or in the next run.

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail
cd /    # find fails from a directory the asterisk user can't read

STAMP="$BASEDIR/lib/recordings_uploaded"    # its mtime: everything older is on the hub
LOCK="$BASEDIR/lib/.recordings_upload.lock"
QUIET=5         # seconds without traffic before sending
SETTLED=15      # seconds without a write before a recording counts as finished

# Anything received, transmitted, or keyed up on a directly connected link
# (RPT_ALINKS lists each as <node><mode><K or U>)
busy() {
    local vars
    vars=$(asterisk -rx "rpt show variables $MYNODE" 2>/dev/null) || return 1
    grep -qE '^ *(RPT_(RX|TX|ETX)KEYED=1|RPT_ALINKS=.*[0-9][A-Z]K)' <<<"$vars"
}

# Wait for $QUIET seconds without traffic; fails if that takes past $1 (in $SECONDS)
wait_clear() {
    local idle=0
    while ((idle < QUIET)); do
        ((SECONDS < $1)) || return 1
        if busy; then idle=0; else idle=$((idle + 1)); fi
        sleep 1
    done
}

# upload <new|all> <longest it may take, in seconds>
upload() {
    local what="$1" deadline=$((SECONDS + $2)) dir="${RECORDDIR}/${MYNODE}"
    local now count pid rc yielded
    local -a since=()

    [[ -d "$dir" ]] || return 0     # nothing recorded yet
    now=$(date +%s)
    [[ "$what" == "new" && -e "$STAMP" ]] && since=(-newer "$STAMP")
    # The day's activity log goes along as it is; a recording still being
    # written waits for the next run
    find "$dir" -maxdepth 1 -type f "${since[@]}" \
        \( -name '*.txt' -o ! -newermt "@$((now - SETTLED))" \) -printf '%f\n' >"$work/files"
    [[ -s "$work/files" ]] || return 0
    count=$(grep -ci '\.wav$' "$work/files" || true)

    while :; do
        if ! wait_clear "$deadline"; then
            log "Recordings not all uploaded yet: the node was busy or there is a lot to send; the next run carries on"
            return 0
        fi
        # sudo: the hub's SSH key and known_hosts entry belong to root (as in
        # configkeeper.sh).  Root's shell notes its PID so that rsync itself can
        # be stopped, which sudo wouldn't pass on.  No --delete: the hub keeps its
        # copy until its own RETENTION purge, so an empty or reimaged child can't
        # wipe it.
        yielded=0
        : >"$work/pid"
        sudo bash -c 'echo $$ >"$1"; shift; exec rsync "$@"' _ "$work/pid" \
            -az --bwlimit="${UPLOADRATE:-64}" --partial-dir=.partial --timeout=60 \
            --files-from="$work/files" -e "ssh -o BatchMode=yes -o ConnectTimeout=15" \
            "$dir/" "${FETCHPOINT}:$dir/" </dev/null >/dev/null 2>"$work/err" &
        pid=$!
        while [[ -d "/proc/$pid" ]]; do
            if [[ -s "$work/pid" ]] && { busy || ((SECONDS >= deadline)); }; then
                yielded=1
                sudo kill "$(<"$work/pid")" 2>/dev/null || true
                break
            fi
            sleep 1
        done
        rc=0
        wait "$pid" || rc=$?
        # 24: a file was purged between listing and sending it
        if ((rc == 0 || rc == 24)); then
            # Look again next time at what was too new to send
            touch -d "@$((now - SETTLED - 1))" "$STAMP"
            : >"$LOCK"
            if ((${#since[@]} == 0)); then
                log "Recordings on ${FETCHPOINT} checked against this node's: $count"
            elif ((count > 0)); then
                log "Recordings uploaded to ${FETCHPOINT}: $count"
            fi
            return 0
        fi
        if ((!yielded)); then
            # With the hub out of reach, say so once and then nightly, not every run
            [[ "$what" == "new" && -s "$LOCK" ]] ||
                log_error "Recordings not uploaded to ${FETCHPOINT}; the hub's archive is missing this node's recent recordings: $(tr '\n' ' ' <"$work/err")"
            echo failed >"$LOCK"
            return 1
        fi
    done
}

mode="${1:-nightly}"
case "$mode" in
nightly)
    if [[ -z "${RETENTION:-}" ]]; then
        log_error "RETENTION not set in config"
        exit 1
    fi

    # Purge log files after retention period
    if ! sudo find /var/log/asterisk/ -not -empty -type f -mtime +"${RETENTION}" -exec rm {} \; 2>/dev/null; then
        log_error "Failed to purge old log files"
    fi

    # Purge recordings after retention period.  -mindepth 2: only the per-node
    # directories age out; the recordings page (index.html, recordings.json) sits
    # at the top of /opt/asterisk and must survive.
    # Recordings marked to keep on the recordings page (markkeeper.sh) stay.
    keep=$(mktemp)
    if sudo python3 -I - /var/lib/app_rpt__ultra/marked.json >"$keep" <<'PY'
import json, os, sys
if os.path.exists(sys.argv[1]):
    with open(sys.argv[1]) as f:
        for node, names in json.load(f).items():
            for name in names:
                print(f"/opt/asterisk/{node}/{name}")
PY
    then
        if ! sudo find /opt/asterisk/ -mindepth 2 -not -empty -type f -mtime +"${RETENTION}" -print0 2>/dev/null |
            { grep -zvxFf "$keep" || true; } | sudo xargs -0r rm -f --; then
            log_error "Failed to purge old recordings"
        fi
    else
        log_error "Old recordings not purged: could not read which ones are marked to keep"
    fi
    rm -f "$keep"
    ;;
upload) ;;
*)
    echo "Usage: datadumper.sh [upload]" >&2
    exit 1
    ;;
esac

# Only children upload; a hub (FETCHLOCAL=0) keeps its own
[[ "${FETCHLOCAL:-0}" == "1" ]] || exit 0

if [[ -z "${RECORDDIR:-}" ]] || [[ -z "${FETCHPOINT:-}" ]]; then
    log_error "RECORDDIR or FETCHPOINT not set for rsync"
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# One upload at a time: the 10-minute run skips its turn, the nightly one waits
exec 9>>"$LOCK"
if [[ "$mode" == "upload" ]]; then
    flock -n 9 || exit 0
    upload new 540
else
    flock -w 900 9 || exit 0
    upload all 3600
fi
