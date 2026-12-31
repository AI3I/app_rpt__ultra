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

# ==============================================================================
#    warnkeeper.sh - Warnings for the control operators
# ==============================================================================
#
#    Leaves mail for box 99 (the control operators) from box 00 (the repeater)
#    on this node and on its hub, and has the hub e-mail the administrators
#    (accountkeeper.sh mail).  Nothing is transmitted, apart from the usual
#    "messages for ..." tail.
#
#    A warning is left once per problem, and not again for a day (power: a week):
#        login    A  a user ID locked out after wrong codes, or 5 unknown IDs
#                    in 15 minutes (*CA)
#        web      A  too many wrong passwords or codes on the account page
#        power    B  a Raspberry Pi with too little voltage for 10 minutes on end
#        heat     B  the processor at WARNTEMP degrees C or more
#        disk     B  a disk WARNDISK percent full or more
#        silent   B  a node in WATCHNODES that hasn't been in touch with the
#                    hub for 20 minutes
#    and with every alert:
#        litz     D  someone sent Long Tone Zero
#
#    Usage:
#      warnkeeper.sh check                     Look for problems (cron, every minute)
#      warnkeeper.sh litz                      Long Tone Zero was sent (statekeeper.sh)
#      warnkeeper.sh web <callsign> <address>  Account page (accountkeeper.sh)
#    and from a child node, on its hub:
#      warnkeeper.sh receive <kind> <node> <epoch> <detail>
#      warnkeeper.sh seen <node>

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

# Mail and the files here belong to asterisk
if [[ $EUID -eq 0 ]]; then
    exec sudo -u asterisk "$BINDIR/warnkeeper.sh" "$@"
fi

WARNTEMP="${WARNTEMP:-80}"
WARNDISK="${WARNDISK:-90}"
WATCHNODES="${WATCHNODES:-}"
SILENT=20 # minutes
KEEP=1440 # minutes a warning waits for a hub that can't be reached
DIR="$BASEDIR/lib/warnings"
QUEUE="$DIR/queue"
ASTLOG="${ASTLOG:-/var/log/asterisk/messages.log}"
ssh_cmd="ssh -n -o BatchMode=yes -o ConnectTimeout=15"

mkdir -p "$QUEUE" "$DIR/seen"

letter() {
    case "$1" in
    login | web) echo A ;;
    power | heat | disk | silent) echo B ;;
    litz) echo D ;;
    *) return 1 ;;
    esac
}

is_child() { [[ "${FETCHLOCAL:-0}" == 1 && -n "${FETCHPOINT:-}" ]]; }

# Leave the mail here and queue the warning for the hub
warn() {
    local kind="$1" node="$2" detail="${3:--}" epoch
    epoch=$(date +%s)
    log "Warning for the control operators: $kind on node $node ($detail)"
    "$BINDIR/mailkeeper.sh" warn "$(letter "$kind")" "$node" || log_error "The $kind warning could not be left as mail"
    echo "$kind $node $epoch $detail" >"$QUEUE/.new.$$" && mv "$QUEUE/.new.$$" "$QUEUE/${epoch}_${kind}_$node"
}

# Pass on what is queued: to the hub, or on the hub itself to the e-mail
send() {
    local f line sent
    exec 8>"$DIR/.send.lock"
    flock -n 8 || return 0
    for f in "$QUEUE"/[0-9]*; do
        [[ -e "$f" ]] || continue
        line=$(<"$f")
        sent=0
        if is_child; then
            # shellcheck disable=SC2086
            sudo $ssh_cmd "$FETCHPOINT" "$BINDIR/warnkeeper.sh receive $line" >/dev/null 2>&1 && sent=1
        else
            email $line && sent=1
        fi
        if ((sent)); then
            rm -f "$f"
        elif [[ -n "$(find "$f" -mmin +$KEEP)" ]]; then
            log_error "Warning given up after a day: $line"
            rm -f "$f"
        else
            break # the hub can't be reached; try again in a minute
        fi
    done
}

# Always "sent": without accounts or an e-mail server there's only the mailbox
email() {
    if systemctl is-active -q app_rpt__ultra-account 2>/dev/null; then
        sudo "$BINDIR/accountkeeper.sh" warning "$@" >/dev/null 2>&1 || log_error "The administrators were not e-mailed about: $*"
    fi
    return 0
}

# problem <kind> <node> <1: there is one, 0: it's over, -: neither> [detail]
problem() {
    local state="$DIR/$1_$2" again=1440
    [[ "$1" != power ]] || again=10080
    case "$3" in
    1)
        if [[ -e "$state" ]]; then
            [[ -e "$state.over" ]] || return 0
            rm -f "$state.over"
            [[ -n "$(find "$state" -mmin +$again)" ]] || return 0
        fi
        : >"$state"
        warn "$1" "$2" "${4:-}"
        ;;
    0) [[ ! -e "$state" ]] || : >"$state.over" ;;
    esac
}

# Wrong codes in Asterisk's log since the last look
check_logins() {
    local size inode was=0 at=0 new locked unknown t
    [[ -r "$ASTLOG" ]] || return 0
    size=$(stat -c %s "$ASTLOG")
    inode=$(stat -c %i "$ASTLOG")
    if [[ ! -s "$DIR/log.position" ]]; then
        echo "$inode $size" >"$DIR/log.position"
        return 0
    fi
    read -r was at <"$DIR/log.position"
    [[ "$inode" == "$was" ]] && ((size >= at)) || at=0
    echo "$inode $size" >"$DIR/log.position"
    ((size > at)) || return 0
    new=$(tail -c +$((at + 1)) "$ASTLOG" | head -c $((size - at)) | grep -a 'rpt_auth: ' | grep -aE "on node $MYNODE( |\$)" || true)
    [[ -n "$new" ]] || return 0
    locked=$(sed -nE 's/.*user ([0-9]{4}) locked out for [0-9]+ s on node.*/\1/p' <<<"$new" | tail -1)
    if [[ -n "$locked" ]]; then
        intruder login "$locked"
    fi
    unknown=$(grep -c 'unknown user' <<<"$new" || true)
    if ((unknown)); then
        t=$(date +%s)
        for ((; unknown > 0; unknown--)); do echo "$t"; done >>"$DIR/unknown"
        awk -v t="$t" '$1 > t - 900' "$DIR/unknown" >"$DIR/unknown.new" && mv "$DIR/unknown.new" "$DIR/unknown"
        if (($(wc -l <"$DIR/unknown") >= 5)); then
            rm -f "$DIR/unknown"
            intruder login unknown
        fi
    fi
}

# At most one an hour of each
intruder() {
    local state="$DIR/$1_last"
    [[ -z "$(find "$state" -mmin -60 2>/dev/null)" ]] || return 0
    : >"$state"
    warn "$1" "$MYNODE" "$2"
}

check_machine() {
    local bits low=0 t used full
    # Bit 0 is too little voltage now.  Short dips are common and harmless, so
    # not bit 16, which stays on after one until the next restart
    if command -v vcgencmd >/dev/null; then
        bits=$(sudo vcgencmd get_throttled 2>/dev/null | sed -n 's/^throttled=\(0x[0-9a-fA-F]*\)$/\1/p')
        if [[ -n "$bits" ]]; then
            if ((bits & 1)); then
                low=$(($(cat "$DIR/low_minutes" 2>/dev/null || echo 0) + 1))
            fi
            echo "$low" >"$DIR/low_minutes"
            problem power "$MYNODE" "$( ((low >= 10)) && echo 1 || { ((low == 0)) && echo 0 || echo -; })"
        fi
    fi
    if ((WARNTEMP > 0)) && [[ -r /sys/class/thermal/thermal_zone0/temp ]]; then
        t=$(($(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo 0) / 1000))
        problem heat "$MYNODE" "$( ((t >= WARNTEMP)) && echo 1 || { ((t < WARNTEMP - 10)) && echo 0 || echo -; })" "$t"
    fi
    if ((WARNDISK > 0)); then
        full=0
        while read -r used; do
            ((used > full)) && full=$used
        done < <(df -P / "$BASEDIR" "${RECORDDIR:-/}" 2>/dev/null | awk 'NR > 1 { sub(/%/, "", $5); if ($5 ~ /^[0-9]+$/) print $5 }')
        problem disk "$MYNODE" "$( ((full >= WARNDISK)) && echo 1 || { ((full < WARNDISK - 5)) && echo 0 || echo -; })" "$full"
    fi
}

# On the hub: nodes that should be on the air all the time
check_nodes() {
    local n up
    up=$(($(cut -d. -f1 /proc/uptime) / 60))
    ((up > SILENT)) || return 0
    for n in $WATCHNODES; do
        [[ "$n" =~ ^[0-9]{4,7}$ && "$n" != "$MYNODE" ]] || continue
        [[ -e "$DIR/seen/$n" ]] || : >"$DIR/seen/$n" # counting starts now
        problem silent "$n" "$([[ -n "$(find "$DIR/seen/$n" -mmin +$SILENT)" ]] && echo 1 || echo 0)"
    done
}

case "${1:-}" in
check)
    exec 9>"$DIR/.check.lock"
    flock -n 9 || exit 0
    check_logins
    check_machine
    if is_child; then
        if (($(date +%-M) % 5 == 0)); then
            # shellcheck disable=SC2086
            sudo $ssh_cmd "$FETCHPOINT" "$BINDIR/warnkeeper.sh seen $MYNODE" >/dev/null 2>&1 || true
        fi
    else
        check_nodes
    fi
    send
    ;;
litz)
    warn litz "$MYNODE"
    send </dev/null >/dev/null 2>&1 & # paging doesn't wait for the hub
    ;;
web)
    [[ "${2:-}" =~ ^[A-Z0-9]{3,10}$ && "${3:-}" =~ ^[0-9a-fA-F.:]{2,45}$ ]] || die "Usage: warnkeeper.sh web <callsign> <address>"
    intruder web "$2,$3"
    send
    ;;
receive)
    letter=$(letter "${2:-}") && [[ "${3:-}" =~ ^[0-9]{4,7}$ && "${4:-}" =~ ^[0-9]{10}$ && "${5:-}" =~ ^[A-Za-z0-9.,:-]{1,60}$ ]] ||
        die "Usage: warnkeeper.sh receive <kind> <node> <epoch> <detail>"
    log "Warning from node $3: $2 ($5)"
    "$BINDIR/mailkeeper.sh" warn "$letter" "$3" "$4" || log_error "The $2 warning from node $3 could not be left as mail"
    email "$2" "$3" "$4" "$5"
    ;;
seen)
    [[ "${2:-}" =~ ^[0-9]{4,7}$ ]] || die "Usage: warnkeeper.sh seen <node>"
    : >"$DIR/seen/$2"
    ;;
*)
    die "Usage: warnkeeper.sh check | litz | web <callsign> <address> | receive <kind> <node> <epoch> <detail> | seen <node>"
    ;;
esac
