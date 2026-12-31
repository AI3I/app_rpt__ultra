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

#    PURPOSE:  Operating modes, after the RC-850's macro sets.  Each mode is a
#    profile in lib/states/<mode>.conf that sets everything the mode owns
#    (control state, telemetry, IDs, tails, courtesy tones, ...), so the
#    repeater ends up the same whichever mode it came from.  Weather alerts
#    are overlays: applied on top of the base mode and removed with
#    "restore", which returns to the base mode.  See lib/states/README.
#
#    app_rpt speaks an acknowledgement ("S S 8", "S K E N A", the function
#    complete tones) for every cop command, on this node and on each one linked
#    to it.  So a mode's control state, scheduler and telemetry settings are
#    written to rpt.conf instead, where any reload picks them up silently:
#    a reload always selects control state 0, so line 0 of a generated copy of
#    [control-states] holds the mode's.  cop commands are only used where
#    rpt.conf has no [control-states].
#
#    Automatic changes (scheduler, startup macro, weather alerts) are made
#    without an announcement; a change keyed or run by hand gets one.
#
#    USAGE:
#      statekeeper.sh <mode> [trigger]   Change mode: automatic, day, night,
#                                        net, command, limited, service, secure,
#                                        weatheralert, severeweather
#                                        (older names default, full, standard, daytime,
#                                        nighttime, tactical, stealth still work). (trigger is logged: manual,
#                                        scheduled, startup, nws_alert:..., ...;
#                                        worked out if not given.  Anything but
#                                        manual is silent)
#      statekeeper.sh normal             Back to the mode the schedule last selected (*CB);
#                                        a weather overlay stays
#      statekeeper.sh idle               The same, silently, if a mode in INACTIVEMODES was
#                                        left on (*C913, run by rptinactmacro)
#      statekeeper.sh restore [trigger]  Remove a weather overlay, back to the base mode
#      statekeeper.sh reassert           Put the current mode back if rpt.conf
#                                        doesn't have it (silent)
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
OPTIONAL_KEYS=(EANNMODE LINKTIMER)      # empty: as rpt.conf has it

# Settings config.ini no longer has, for profiles written when it did
: "${SSDEF:=0}" "${SSWXA:=0}" "${SSSWX:=7}"

STARTED=$(date '+%-M %-H %-d %-m %w')   # as in [schedule]; before any waiting
SAYMODE=""                              # say the new mode instead of "change over"
MODE_STANZA=control-states-mode         # generated copy of [control-states]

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
    unset "${KEYS[@]}" "${OPTIONAL_KEYS[@]}" OVERLAY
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
    local new="$1=$2" note
    # The comment after it stays
    note=$(sed -nE "s/^$1=[^#]*[[:space:]](#.*)$/\1/p" "$CONFIG_FILE" | head -1)
    if [[ -n "$note" ]]; then printf -v new '%-45s %s' "$new" "$note"; fi
    sed -i "s/^$1=.*$/$(escape_sed_replacement "$new")/" "$CONFIG_FILE"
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

# Set an rpt.conf line for this mode only, keeping its normal value in a
# comment on the line; an empty value puts the normal one back.
override_rpt() {
    sed -i -E "s/^$1=[^;]*; normally (.*)$/$1=\1/" "$RPTCONF"
    if [[ -n "$2" ]]; then
        sed -i -E "s/^$1=(.*)$/$1=$(escape_sed_replacement "$2") ; normally \1/" "$RPTCONF"
    fi
}

# The settings in stanza [$1] of rpt.conf, without comments
stanza() {
    awk -v want="[$1]" '
        /^\[/ { on = (index($0, want) == 1); next }
        on { sub(/[ \t]*;.*/, ""); if (/=/) print }' "$RPTCONF"
}

# The name the node's stanza gives for a stanza of kind $1 (scheduler, macro, ...)
stanza_name() {
    local name
    name=$(sed -nE "s/^$1[[:space:]]*=[[:space:]]*([^;[:space:]]+).*/\1/p" "$RPTCONF" | head -1)
    echo "${name:-$1}"
}

# [control-states-mode] for this mode: the lines of [control-states], with
# line 0 being the mode's own control state and scheduler setting.  Fails if
# there is no such control state to copy.
#
# Control operator commands (*C) have to work in every mode, but app_rpt's own
# switches stop them too: with the autopatch off, everything that runs through
# autopatchup (*C60, *C70, *C93-*C98, and *9, mail, messages); with linking
# off, every ilink command (*C94); with user functions off, *C93.  So line 0
# leaves those on.  Instead autodialer.sh refuses calls while PATCH_OFF is in
# the stanza, and block_functions takes the linking commands, and any that dial
# through [pbx] without autodialer.sh, out of [functions].
PATCH_OFF="; Autopatch off"
LINKS_OFF="; Linking off"
mode_stanza() {
    local states line
    # Each state with its label
    states=$(awk '
        /^\[/ { on = /^\[control-states\]/; next }
        on && /^[^;]*=/ {
            note = ""
            if (i = index($0, ";")) { note = substr($0, i); $0 = substr($0, 1, i - 1) }
            sub(/[ \t]+$/, "")
            print $0 (note == "" ? "" : " " note)
        }' "$RPTCONF")
    line=$(sed -nE "s/^$CONTROLSTATE[[:space:]]*=[[:space:]]*([^;[:space:]]*).*$/\1/p" <<<"$states" | head -1)
    [[ -n "$line" ]] || return 1
    echo "[$MODE_STANZA]"
    echo "; Current Operating Mode (DO NOT EDIT!)"
    if [[ ",$line," == *,apdis,* ]]; then echo "$PATCH_OFF"; fi
    if [[ ",$line," == *,lnkdis,* ]]; then echo "$LINKS_OFF"; fi
    line=$(sed -E 's/(^|,)sk(ena|dis)//g; s/^,//; s/apdis/apena/; s/lnkdis/lnkena/; s/ufdis/ufena/' <<<"$line")
    if [[ "$SCHEDULER" == "1" ]]; then line+=",skena"; else line+=",skdis"; fi
    echo "0=$line ; Current Operating Mode"
    grep -vE '^0[[:space:]]*=' <<<"$states" || true
}

# Whether rpt.conf holds this mode's control state, scheduler and telemetry
in_rpt() {
    local want have
    want=$(mode_stanza) || return 1
    have=$(awk -v want="[$MODE_STANZA]" '/^\[/ { on = ($0 == want) } on && NF { sub(/[ \t]+;/, " ;"); print }' "$RPTCONF")
    [[ "$have" == "$want" ]] &&
        grep -qE "^controlstates=$MODE_STANZA[[:space:]]*$" "$RPTCONF" &&
        grep -qE "^telemdefault=$TELEMETRY[[:space:]]*$" "$RPTCONF"
}

write_control_state() {
    local new tmp
    new=$(mode_stanza) || return 0
    grep -q '^controlstates=' "$RPTCONF" && grep -q '^telemdefault=' "$RPTCONF" || return 0
    tmp=$(mktemp)
    # Right after [control-states], with a blank line on both sides
    NEW="$new" awk -v want="[$MODE_STANZA]" '
        function add() { print "\n" ENVIRON["NEW"]; blank = "\n"; states = 0 }
        /^[ \t]*$/ { blank = blank "\n"; next }
        /^\[/ {
            if (states) add()
            if (off && blank == "") blank = "\n"
            off = ($0 == want)
            states = /^\[control-states\]/
        }
        off { blank = ""; next }
        { printf "%s%s\n", blank, $0; blank = "" }
        END { if (states) add() }' "$RPTCONF" >"$tmp"
    # Written in place, so the file keeps its owner and mode
    if [[ -s "$tmp" ]]; then cat "$tmp" >"$RPTCONF"; fi
    rm -f "$tmp"
    set_rpt controlstates "$MODE_STANZA"
    set_rpt telemdefault "$TELEMETRY"
    block_functions
    align_comments "$RPTCONF"
}

# With linking off, comment out the numbered functions that connect links or
# command other nodes; disconnecting and status still work.  With the autopatch
# off, the ones that dial directly.  Otherwise put them back.
block_functions() {
    sed -i -E 's/^;(linksoff|patchoff); //' "$RPTCONF"
    if grep -qxF "$PATCH_OFF" "$RPTCONF"; then
        sed -i -E 's/^[0-9A-D]+[[:space:]]*=[[:space:]]*autopatchup,([^;]*,)?context=pbx([^a-zA-Z0-9_-]|$)/;patchoff; &/' "$RPTCONF"
    fi
    if grep -qxF "$LINKS_OFF" "$RPTCONF"; then
        sed -i -E 's/^[0-9]+[[:space:]]*=[[:space:]]*ilink,(2|3|4|8|12|13|16|18)([^0-9]|$)/;linksoff; &/' "$RPTCONF"
    fi
}

write_files() {
    local k cw
    for k in SCHEDULER SEVEREWEATHER SPECIALID KERCHUNK_ENABLE ENABLETIME ENABLETEMP; do
        set_config "$k" "${!k}"
    done
    # Without idrecording app_rpt sends no ID at all, so a mode with no voice ID
    # gets the CW one; if there is none to use, the voice ID stays
    cw=""
    if [[ "$VOICEID" != "1" ]]; then
        cw=$(sed -nE 's/^idtalkover[[:space:]]*=[[:space:]]*(\|i[^;[:space:]]+).*/\1/p' "$RPTCONF" | head -1)
        [[ -n "$cw" ]] || log_error "No CW ID (idtalkover=|i...) in $RPTCONF; this mode keeps the voice ID"
    fi
    switch_rpt idrecording 1
    override_rpt idrecording "$cw"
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
    override_rpt eannmode "${EANNMODE:-}"
    override_rpt lnkactenable "${LINKTIMER:-}"
    write_control_state
}

# Only where rpt.conf can't hold them: control state, telemetry and scheduler
# as cop commands, which app_rpt acknowledges out loud.
apply_runtime() {
    in_rpt && return 0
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

# The [schedule] entries that select a mode, as "min hour day month weekday mode"
schedule_modes() {
    local codes entry when macros text i m h dom mon dow name code
    codes=$(stanza "$(stanza_name functions)" | while IFS='=' read -r entry text; do
        [[ "$text" =~ statekeeper\.sh[[:space:]]+([a-z]+) ]] || continue
        echo "${entry// /} $(mode_name "${BASH_REMATCH[1]}")"
    done)
    [[ -n "$codes" ]] || return 0
    macros=$(stanza "$(stanza_name macro)")
    while IFS='=' read -r entry when; do
        read -r m h dom mon dow _ <<<"$when" || true
        [[ "${dow:-}" == 7 ]] && dow=0
        when=""
        for i in "${m:-x}" "${h:-x}" "${dom:-x}" "${mon:-x}" "${dow:-x}"; do
            if [[ "$i" == "*" ]]; then when+="* "; elif [[ "$i" =~ ^[0-9]+$ ]]; then when+="$((10#$i)) "; else when+="x "; fi
        done
        entry="${entry// /}"
        # The macro, and macros it calls (*50<macro>)
        text=""
        for i in 1 2 3; do
            m=$(sed -nE "s/^$entry[[:space:]]*=[[:space:]]*(.*)$/\1/p" <<<"$macros" | head -1)
            text+=" $m"
            [[ "$m" =~ \*50([0-9]+) ]] || break
            entry="${BASH_REMATCH[1]}"
        done
        while read -r code name; do
            [[ "$text" == *"*$code#"* ]] && echo "$when$name"
        done <<<"$codes"
    done < <(stanza "$(stanza_name scheduler)")
    return 0
}

# Whether a [schedule] entry due this minute selects mode $1
scheduled_now() {
    local when
    while read -r when; do
        [[ "${when##* }" == "$1" ]] && due "$when" && return 0
    done < <(schedule_modes)
    return 1
}

# The base mode the schedule last selected before now, however long ago up to
# a year; automatic if it selects none
scheduled_mode() {
    local entries back day m h dom mon dow name min hour best=-1 mode="" t
    entries=$(schedule_modes | while read -r m h dom mon dow name; do
        [[ "$m $h $dom $mon $dow" == *x* ]] || is_overlay "$name" || [[ ! -f "$STATES/$name.conf" ]] ||
            echo "$m $h $dom $mon $dow $name"
    done)
    read -r min hour _ <<<"$STARTED"
    for ((back = 0; back <= 366 && best < 0; back++)); do
        [[ -n "$entries" ]] || break
        day=$(date -d "12:00 today - $back days" '+%-d %-m %w')
        while read -r m h dom mon dow name; do
            [[ "$dom" == "*" || "$dom" == "${day%% *}" ]] || continue
            t="${day#* }"
            [[ "$mon" == "*" || "$mon" == "${t% *}" ]] || continue
            [[ "$dow" == "*" || "$dow" == "${t#* }" ]] || continue
            # Its last time on that day, up to now if that's today
            if ((back)); then t=1439; else t=$((hour * 60 + min)); fi
            while ((t >= 0)); do
                [[ "$h" == "*" || "$h" == $((t / 60)) ]] && [[ "$m" == "*" || "$m" == $((t % 60)) ]] && break
                t=$((t - 1))
            done
            if ((t >= 0 && t >= best)); then best=$t mode="$name"; fi
        done <<<"$entries"
    done
    echo "${mode:-automatic}"
}

# Whether the time fields "min hour day month weekday" match when we started
due() {
    local -a want now
    local i
    read -ra want <<<"$1"
    read -ra now <<<"$STARTED"
    for i in 0 1 2 3 4; do
        [[ "${want[i]}" == "*" || "${want[i]}" == "${now[i]}" ]] || return 1
    done
}

# What asked for mode $1, when the caller doesn't say.  app_rpt runs the same
# command for the scheduler, the startup macro and someone's Touch-Tones.
find_trigger() {
    local up
    up=$(asterisk -rx "core show uptime seconds" 2>/dev/null | sed -nE 's/^System uptime: *([0-9]+).*/\1/p') || true
    if scheduled_now "$1"; then
        echo scheduled
    elif [[ "$1" == automatic && -n "$up" ]] && ((up < 120)); then
        echo startup
    else
        echo manual
    fi
}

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
    if [[ "$trigger" == manual ]]; then
        # Every change by hand gets an answer, unless the mode has telemetry off
        if [[ -n "$SAYMODE" && "$TELEMETRY" == "1" ]]; then
            ANNOUNCE=""
            "$BINDIR/saymsg.sh" mode $SAY
        fi
        [[ -n "$ANNOUNCE$SAYMODE" || "$TELEMETRY" != "1" ]] || ANNOUNCE=rpt/change_over
        if [[ -n "$ANNOUNCE" ]]; then ast_play "$ANNOUNCE"; fi
    fi
    if declare -F on_enter >/dev/null; then
        on_enter
    fi
    return 0
}

mode="${1:-}"
trigger="${2:-}"
mode=$(mode_name "$mode")
[[ -n "$mode" ]] || fail "no mode given (modes: $(cd "$STATES" && ls -- *.conf | sed 's/\.conf$//' | tr '\n' ' '))"

case "$mode" in
litzalert) # Long Tone Zero (LiTZ) Alert
    # Mail and e-mail for the control operators, in case nobody answers
    "$BINDIR/warnkeeper.sh" litz || log_error "The LiTZ alert could not be left for the control operators"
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

# Nobody has used the repeater for rptinacttime seconds
if [[ "$mode" == idle ]]; then
    [[ " ${INACTIVEMODES-net command limited} " == *" $(current_base) "* ]] || exit 0
    [[ "$(scheduled_mode)" != "$(current_base)" ]] || exit 0
    mode=normal
    trigger=inactivity
fi

if [[ "$mode" == normal ]]; then
    mode=$(scheduled_mode)
    trigger="${trigger:-manual}"
    SAYMODE=1
fi
[[ -n "$trigger" || "$mode" =~ ^(reassert|reapply|status)$ ]] || trigger=$(find_trigger "$mode")

# One change at a time (weatheralert.sh runs every minute)
lock="${BASEDIR}/lib/statekeeper.lock"
[[ -e "$lock" ]] || { touch "$lock" && chmod 666 "$lock"; } 2>/dev/null || true
exec 9<"$lock"
flock -w 120 9 || fail "another mode change is still running; $mode not applied"

case "$mode" in
reassert | reapply)
    [[ -d "$STATES" ]] && [[ -f "$BASE_FILE" || -f "$LAST_STATE_FILE" ]] || exit 0
    load_mode "$(current_base)" "$(current_overlay)"
    if [[ "$mode" == "reapply" ]] || ! in_rpt; then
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
    [[ -z "$SAYMODE" ]] || { change_mode automatic "$(current_overlay)" "$trigger"; exit 0; }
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
