#!/usr/bin/env bash

#
#    app_rpt__ultra :: the ultimate controller experience for app_rpt
#    Copyright (C) 2025   John D. Lewis (AI3I)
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

#    PURPOSE:  Operating modes, after the RC-850's macro sets.  Each mode is a
#    profile in lib/states/<mode>.conf that sets everything the mode owns
#    (control state, telemetry, IDs, tails, courtesy tones, ...), so the
#    repeater ends up the same whichever mode it came from.  Weather alerts
#    are overlays: applied on top of the base mode and removed with
#    "restore", which returns to the base mode.  See lib/states/README.
#
#    An app_rpt reload puts the control state back to 0 and undoes the
#    cop,33/34 and cop,15/16 settings, so they are applied after the reload,
#    and "reassert" (run by reload_app_rpt in common.sh and at boot) applies
#    them again after any other reload.
#
#    USAGE:
#      statekeeper.sh <mode> [trigger]   Change mode: automatic, day, night,
#                                        net, command, limited, service, secure,
#                                        weatheralert, severeweather
#                                        (older names default, full, standard, daytime,
#                                        nighttime, tactical, stealth still work). (trigger is logged: manual,
#                                        scheduled, nws_alert:..., ...)
#      statekeeper.sh restore [trigger]  Remove a weather overlay, back to the base mode
#      statekeeper.sh reassert           Apply the current mode's control state,
#                                        telemetry and scheduler again (silent)
#      statekeeper.sh reapply            Apply the whole current mode again, silently
#                                        (after configkeeper.sh replaces rpt.conf)
#      statekeeper.sh status             Say the current mode (*C912)
#      statekeeper.sh litzalert|clock    Events, not modes: LiTZ alert, grandfather clock

set -euo pipefail
source "%%BASEDIR%%/bin/common.sh"

STATES="${BASEDIR}/lib/states"
STATE_HISTORY_LOG="${BASEDIR}/log/state_history.log"
LAST_STATE_FILE="${BASEDIR}/lib/last_state_${MYNODE}"  # what the repeater is in now
BASE_FILE="${BASEDIR}/lib/base_state_${MYNODE}"        # base mode
OVERLAY_FILE="${BASEDIR}/lib/overlay_state_${MYNODE}"  # weather overlay, if any

KEYS=(SAY ANNOUNCE CONTROLSTATE TELEMETRY SCHEDULER SEVEREWEATHER SPECIALID
    KERCHUNK_ENABLE ENABLETIME ENABLETEMP VOICEID TAILMESSAGES TAILTIME
    COURTESYTONES UNLINKEDCT LINKUNKEYCT REMOTECT REMOTETX REMOTEMON)

fail() {
    log_error "Operating mode: $*"
    ast_play rpt/program_error
    exit 1
}

# Modes are named for what they say; older rpt.conf lines, schedules and
# saved states use the earlier names.
mode_name() {
    case "$1" in
    default | full | standard) echo automatic ;;
    daytime) echo day ;;
    nighttime) echo night ;;
    tactical) echo command ;;
    stealth | off) echo secure ;;
    *) echo "$1" ;;
    esac
}

is_overlay() {
    grep -q '^OVERLAY=1' "$STATES/$1.conf" 2>/dev/null
}

# Load base mode $1 and, if given, overlay $2 on top of it.  Every key must
# end up set; the base supplies them all.
load_mode() {
    local base="$1" overlay="${2:-}" k base_say
    unset "${KEYS[@]}" OVERLAY
    unset -f on_enter
    [[ -f "$STATES/$base.conf" ]] || fail "no profile $STATES/$base.conf"
    is_overlay "$base" && fail "$base is a weather overlay, not a base mode"
    # shellcheck disable=SC1090
    source "$STATES/$base.conf"
    for k in "${KEYS[@]}"; do
        [[ -n "${!k+x}" ]] || fail "$base.conf does not set $k; nothing changed"
    done
    if [[ -n "$overlay" ]]; then
        [[ -f "$STATES/$overlay.conf" ]] || fail "no profile $STATES/$overlay.conf"
        base_say="$SAY"
        unset -f on_enter
        # shellcheck disable=SC1090
        source "$STATES/$overlay.conf"
        SAY="$base_say , $SAY"
    fi
}

set_config() {
    sed -i "s/^$1=.*$/$1=$(escape_sed_replacement "$2")/" "$CONFIG_FILE"
}

set_rpt() {
    sed -i -E "s/^;?$1=.*$/$1=$(escape_sed_replacement "$2")/" "$RPTCONF"
}

# Turn an rpt.conf line on or off by (un)commenting it, keeping its value.
switch_rpt() {
    if [[ "$2" == "1" ]]; then
        sed -i "s/^;$1=/$1=/" "$RPTCONF"
    else
        sed -i "s/^$1=/;$1=/" "$RPTCONF"
    fi
}

write_files() {
    local k
    for k in SCHEDULER SEVEREWEATHER SPECIALID KERCHUNK_ENABLE ENABLETIME ENABLETEMP; do
        set_config "$k" "${!k}"
    done
    switch_rpt idrecording "$VOICEID"
    switch_rpt tailmessagelist "$TAILMESSAGES"
    if [[ "$TAILMESSAGES" == "1" ]]; then
        set_rpt tailmessagetime "$TAILTIME"
    else
        switch_rpt tailmessagetime 0
    fi
    set_rpt nounkeyct $((1 - COURTESYTONES))
    set_rpt unlinkedct "$UNLINKEDCT"
    set_rpt linkunkeyct "$LINKUNKEYCT"
    set_rpt remotect "$REMOTECT"
    set_rpt remotetx "$REMOTETX"
    set_rpt remotemon "$REMOTEMON"
}

# What a reload undoes: control state, telemetry, scheduler.
apply_runtime() {
    ast_cmd "rpt cmd $MYNODE cop 14 $CONTROLSTATE" >/dev/null
    ast_cmd "rpt cmd $MYNODE cop $((TELEMETRY == 1 ? 33 : 34)) $MYNODE" >/dev/null
    ast_cmd "rpt cmd $MYNODE cop $((SCHEDULER == 1 ? 15 : 16)) $MYNODE" >/dev/null
}

# The base mode; older installs only have last_state, which may name an
# overlay or a mode with no profile, and those mean automatic.
current_base() {
    local b
    b=$(cat "$BASE_FILE" 2>/dev/null || cat "$LAST_STATE_FILE" 2>/dev/null || true)
    b="${b%%+*}"
    b=$(mode_name "$b")
    if [[ -z "$b" || ! -f "$STATES/$b.conf" ]] || is_overlay "$b"; then
        b=automatic
    fi
    echo "$b"
}
current_overlay() { cat "$OVERLAY_FILE" 2>/dev/null || true; }

# Apply base $1 with overlay $2 (may be empty) and record it.
change_mode() {
    local base="$1" overlay="$2" trigger="$3" previous new
    is_overlay "$base" 2>/dev/null && base=automatic
    load_mode "$base" "$overlay"
    previous=$(cat "$LAST_STATE_FILE" 2>/dev/null || echo unknown)
    new="$base${overlay:++$overlay}"
    write_files
    wait_quiet # don't cut off an announcement or a user
    ast_cmd "module reload app_rpt.so" >/dev/null
    sleep 2
    apply_runtime
    echo "$base" >"$BASE_FILE"
    printf '%s' "$overlay" >"$OVERLAY_FILE"
    echo "$new" >"$LAST_STATE_FILE"
    echo "$(date '+%Y-%m-%d %H:%M:%S'), ${previous}, ${new}, ${trigger}, ${MYNODE}" >>"$STATE_HISTORY_LOG"
    # *C9xx runs this as root, weatheralert.sh as asterisk
    if [[ $EUID -eq 0 ]]; then
        chown asterisk:asterisk "$BASE_FILE" "$OVERLAY_FILE" "$LAST_STATE_FILE" "$STATE_HISTORY_LOG" 2>/dev/null || true
    fi
    log "Operating mode: $new ($trigger)"
    [[ -n "$ANNOUNCE" ]] && ast_play "$ANNOUNCE"
    if declare -F on_enter >/dev/null; then
        on_enter
    fi
    return 0
}

mode="${1:-}"
trigger="${2:-manual}"
mode=$(mode_name "$mode")
[[ -n "$mode" ]] || fail "no mode given (modes: $(cd "$STATES" && ls -- *.conf | sed 's/\.conf$//' | tr '\n' ' '))"

case "$mode" in
litzalert) # Long Tone Zero (LiTZ) Alert
    ast_cmd "rpt fun $MYNODE *8404#"
    wait_quiet
    ast_play rpt/litz_alert
    wait_quiet
    sleep 20
    ast_cmd "rpt fun $MYNODE *8404#"
    wait_quiet
    ast_play rpt/litz_alert
    exit 0
    ;;
clock) # Grandfather Clock
    ast_cmd "rpt cmd $MYNODE cop 48 !830+829/450,!0/250,!659+658/450,!0/250,!739+738/450,!0/250,!493+492/450,!0/750,!493+492/450,!0/250,!739+738/450,!0/250,!830+829/450,!0/250,!659+658/450"
    wait_quiet
    ast_play rpt/current_time
    exit 0
    ;;
esac

# One change at a time (weatheralert.sh runs every minute)
lock="${BASEDIR}/lib/statekeeper.lock"
[[ -e "$lock" ]] || { touch "$lock" && chmod 666 "$lock"; } 2>/dev/null || true
exec 9<"$lock"
flock -w 120 9 || fail "another mode change is still running; $mode not applied"

case "$mode" in
reassert | reapply)
    [[ -d "$STATES" ]] && [[ -f "$BASE_FILE" || -f "$LAST_STATE_FILE" ]] || exit 0
    load_mode "$(current_base)" "$(current_overlay)"
    if [[ "$mode" == "reapply" ]]; then
        write_files
        wait_quiet
        ast_cmd "module reload app_rpt.so" >/dev/null
        sleep 2
    fi
    apply_runtime
    ;;
status)
    load_mode "$(current_base)" "$(current_overlay)"
    "$BINDIR/saymsg.sh" mode $SAY
    ;;
restore)
    change_mode "$(current_base)" "" "$trigger"
    ;;
automatic)
    change_mode automatic "" "$trigger" # also clears a weather overlay
    ;;
*)
    [[ -f "$STATES/$mode.conf" ]] || fail "no mode '$mode' ($STATES/$mode.conf)"
    if is_overlay "$mode"; then
        change_mode "$(current_base)" "$mode" "$trigger"
    else
        change_mode "$mode" "$(current_overlay)" "$trigger"
    fi
    ;;
esac
exit 0
