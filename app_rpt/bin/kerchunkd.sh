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
# kerchunkd.sh - Kerchunk detection daemon
# Follows app_rpt's activity log (archivedir in rpt.conf) for signals on the
# local receiver and counts quick keyups in a row.  At KERCHUNK_THRESHOLD, in
# active mode, it asks for identification once the channel is clear.
#
# app_rpt's own "Kerchunks" counter (rpt stats) isn't used: it goes up for
# every unkey that gets a courtesy tone, however long the transmission was.
#
# USAGE: Start via systemd service or run in background

set -euo pipefail

# Source common functions and configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

# ==============================================================================
#    Configuration
# ==============================================================================

RPTCONF="${RPTCONF:-/etc/asterisk/rpt.conf}"
STATS_LOG="${BASEDIR}/log/kerchunk_stats.log"
PID_FILE="${BASEDIR}/lib/kerchunkd_${MYNODE}.pid"
LOCK_FILE="${BASEDIR}/lib/kerchunkd_${MYNODE}.lock"

# Longest a due reminder waits for the channel to clear (seconds)
REMINDER_EXPIRES=15

# Read KERCHUNK_* from config.ini.  Called for every transmission, so operating
# modes (KERCHUNK_ENABLE) and edits take effect without a restart.
load_settings() {
    local line
    KERCHUNK_ENABLE=0 KERCHUNK_MODE=passive KERCHUNK_THRESHOLD=4 KERCHUNK_MAX_DURATION=1.5
    KERCHUNK_RESET=30 KERCHUNK_WAITLIMIT=30 KERCHUNK_WARNDELAY=2
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" =~ ^KERCHUNK_(MODE)=\"?(active|passive) ||
            "$line" =~ ^KERCHUNK_(ENABLE|THRESHOLD|MAX_DURATION|RESET|WAITLIMIT|WARNDELAY)=\"?([0-9]+(\.[0-9]+)?) ]]; then
            printf -v "KERCHUNK_${BASH_REMATCH[1]}" '%s' "${BASH_REMATCH[2]}"
        fi
    done <"$CONFIG_FILE"
    # The activity log has whole seconds
    MAX_SECONDS=$((10#${KERCHUNK_MAX_DURATION%%.*}))
    THRESHOLD=$((10#${KERCHUNK_THRESHOLD%%.*}))
    RESET=$((10#${KERCHUNK_RESET%%.*}))
    WAITLIMIT=$((10#${KERCHUNK_WAITLIMIT%%.*}))
    WARNDELAY=$((10#${KERCHUNK_WARNDELAY%%.*}))
    ((THRESHOLD > 0)) || THRESHOLD=1
}

# ==============================================================================
#    Statistics
# ==============================================================================

# Usage: log_stats <seconds> <consecutive> <reminder: no|no-passive|yes|skipped> <kerchunk|normal|reminder>
# Format: Timestamp, Node, Duration, Consecutive, Reminder, Type, State
log_stats() {
    local state now
    state=$(asterisk -rx "rpt stats ${MYNODE}" 2>/dev/null | awk -F: '/^Selected system state/ { gsub(/ /, "", $2); print $2 }') || true
    printf -v now '%(%Y-%m-%d %H:%M:%S)T' -1
    echo "${now}, ${MYNODE}, ${1}s, ${2}, ${3}, ${4}, state_${state:-unknown}" >>"$STATS_LOG"
}

# ==============================================================================
#    Detection
# ==============================================================================

KEYED_AT=0      # when the signal now on the receiver came up; 0 = none
ENDED_AT=0      # when the last one dropped
COUNT=0         # quick keyups in a row
REMIND_AT=0     # when the reminder is due; 0 = none
REMIND_COUNT=0  # how many keyups it is for
REMINDED_AT=0   # when the last one was given

# One line of the activity log: YYYYMMDDHHMMSS,RXKEY|RXUNKEY,MAIN
handle_line() {
    [[ "$1" =~ ^([0-9]{8})([0-9]{2})([0-9]{2})([0-9]{2}),(RXKEY|RXUNKEY),MAIN ]] || return 0
    local event="${BASH_REMATCH[5]}" at now seconds
    at=$(date -d "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}:${BASH_REMATCH[3]}:${BASH_REMATCH[4]}" +%s) || return 0

    if [[ "$event" == RXKEY ]]; then
        KEYED_AT=$at
        return 0
    fi
    ((KEYED_AT > 0)) || return 0
    seconds=$((at - KEYED_AT))
    ((KEYED_AT - ENDED_AT <= RESET)) || COUNT=0
    KEYED_AT=0
    ENDED_AT=$at

    load_settings
    if [[ "$KERCHUNK_ENABLE" != 1 ]]; then
        COUNT=0 REMIND_AT=0
        return 0
    fi

    if ((seconds > MAX_SECONDS)); then
        COUNT=0 REMIND_AT=0 # someone is talking
        log_stats "$seconds" 0 no normal
        return 0
    fi
    COUNT=$((COUNT + 1))
    log_stats "$seconds" "$COUNT" no kerchunk
    printf -v now '%(%s)T' -1
    ((now - at <= 60)) || return 0 # an old log, just opened
    if ((REMIND_AT > 0)); then
        REMIND_AT=$((at + WARNDELAY)) REMIND_COUNT=$COUNT # still at it: wait for the end
    elif ((COUNT >= THRESHOLD && at - REMINDED_AT >= WAITLIMIT)); then
        REMIND_AT=$((at + WARNDELAY)) REMIND_COUNT=$COUNT
    fi
    return 0
}

channel_busy() {
    ((KEYED_AT > 0)) && return 0
    asterisk -rx "rpt show variables ${MYNODE}" 2>/dev/null | grep -qE '^ *RPT_(TX|RX)KEYED=1'
}

play_reminder() {
    local phrase="${BASEDIR}/lib/kerchunk_reminder"
    if [[ -f "${SOUNDS}/custom/kerchunk_reminder.ulaw" ]]; then
        phrase="${SOUNDS}/custom/kerchunk_reminder"
    else
        # One file: app_rpt pauses before each one it plays
        cat "${SOUNDS}/_male/please.ulaw" "${SOUNDS}/_male/identify.ulaw" >"$phrase.ulaw"
    fi
    ast_play "$phrase" >/dev/null
}

# Give the reminder that is due, unless the channel stays busy too long
check_reminder() {
    local now
    printf -v now '%(%s)T' -1
    ((REMIND_AT > 0 && now >= REMIND_AT)) || return 0
    load_settings
    if [[ "$KERCHUNK_ENABLE" != 1 ]]; then
        COUNT=0 REMIND_AT=0
        return 0
    fi
    if channel_busy; then
        ((now - REMIND_AT >= REMINDER_EXPIRES)) || return 0
        log "Kerchunk reminder skipped after $REMIND_COUNT quick keyups: channel stayed busy"
        log_stats 0 "$REMIND_COUNT" skipped reminder
    elif [[ "$KERCHUNK_MODE" == active ]]; then
        log "Kerchunk reminder played after $REMIND_COUNT quick keyups"
        play_reminder
        log_stats 0 "$REMIND_COUNT" yes reminder
        REMINDED_AT=$now
    else
        log "$REMIND_COUNT quick keyups in a row; no reminder in passive mode"
        log_stats 0 "$REMIND_COUNT" no-passive reminder
        REMINDED_AT=$now
    fi
    COUNT=0 REMIND_AT=0
}

# ==============================================================================
#    Activity log
# ==============================================================================

DAY=""      # day of the log that is open
LOG_OPEN=0
PARTIAL=""  # a line still being written
NO_ARCHIVE=0

# Open today's log on descriptor 8; app_rpt creates it at the day's first event
open_log() {
    local dir today
    dir=$(sed -n 's/^archivedir[[:space:]]*=[[:space:]]*\([^;[:space:]]*\).*/\1/p' "$RPTCONF" 2>/dev/null | head -1) || true
    if [[ -z "$dir" ]]; then
        ((NO_ARCHIVE)) || log_error "Kerchunk detection needs the activity log: archivedir is not set in $RPTCONF"
        NO_ARCHIVE=1
        return 0
    fi
    NO_ARCHIVE=0
    printf -v today '%(%Y%m%d)T' -1
    [[ -r "$dir/$MYNODE/$today.txt" ]] || return 0
    exec 8<"$dir/$MYNODE/$today.txt"
    LOG_OPEN=1 DAY=$today PARTIAL=""
}

read_log() {
    local line
    while :; do
        if IFS= read -r line <&8; then
            line="$PARTIAL$line" PARTIAL=""
            handle_line "$line"
        else
            PARTIAL+="$line"
            return 0
        fi
    done
}

loop_iteration() {
    local today
    if ((LOG_OPEN)); then
        # The day first: what is left of the old log is then read before it closes
        printf -v today '%(%Y%m%d)T' -1
        read_log
        if [[ "$today" != "$DAY" ]]; then
            exec 8<&-
            LOG_OPEN=0
        fi
    fi
    if ! ((LOG_OPEN)); then
        open_log
    fi
    check_reminder
}

# ==============================================================================
#    Daemon Startup
# ==============================================================================

# Use flock for atomic single-instance enforcement
exec 9>"$LOCK_FILE"
if ! flock -n 9; then
    log "Kerchunk daemon already running (PID: $(cat "$PID_FILE" 2>/dev/null || echo unknown))"
    exit 1
fi
echo $$ >"$PID_FILE"
trap 'rm -f "$PID_FILE" "$LOCK_FILE"; log "Kerchunk daemon stopped"' EXIT

# Kept by versions before 2.0.15
rm -rf "${BASEDIR:?}/lib/kerchunk_${MYNODE:?}"

load_settings
log "Kerchunk daemon started (enabled: $KERCHUNK_ENABLE, mode: $KERCHUNK_MODE, threshold: $THRESHOLD, up to ${MAX_SECONDS}s, reset: ${RESET}s, delay: ${WARNDELAY}s)"

# Only what happens from now on
open_log
if ((LOG_OPEN)); then
    cat <&8 >/dev/null
fi

while true; do
    loop_iteration || log_error "Kerchunk daemon: loop iteration failed, continuing"
    sleep 0.5
done
