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
#    common.sh - Shared initialization for app_rpt__ultra scripts
# ==============================================================================
#
#    This file is sourced by all app_rpt scripts to provide:
#    - Bash safety settings
#    - Configuration loading and validation
#    - Common utility functions
#
#    The %%BASEDIR%% placeholder is replaced by install.sh during installation.
#

set -euo pipefail

# Installation directory (replaced by install.sh)
readonly SCRIPT_DIR="%%BASEDIR%%/bin"
readonly CONFIG_FILE="%%BASEDIR%%/config.ini"

# Validate config exists before sourcing
if [[ ! -f "$CONFIG_FILE" ]]; then
    echo "ERROR: Config file not found: $CONFIG_FILE" >&2
    echo "       Please run install.sh or verify your installation." >&2
    exit 1
fi

# Source the configuration
source "$CONFIG_FILE"

# ==============================================================================
#    Configuration Validation
# ==============================================================================

# Validate that essential config variables are set
validate_config() {
    local missing=()

    # Core required variables
    [[ -z "${MYNODE:-}" ]] && missing+=("MYNODE")
    [[ -z "${BASEDIR:-}" ]] && missing+=("BASEDIR")
    [[ -z "${SOUNDS:-}" ]] && missing+=("SOUNDS")
    [[ -z "${BINDIR:-}" ]] && missing+=("BINDIR")
    [[ -z "${RPTCONF:-}" ]] && missing+=("RPTCONF")

    # Sound directories
    [[ -z "${SNDMALE:-}" ]] && missing+=("SNDMALE")
    [[ -z "${SNDFEMALE:-}" ]] && missing+=("SNDFEMALE")
    [[ -z "${SNDRPT:-}" ]] && missing+=("SNDRPT")

    if [[ ${#missing[@]} -gt 0 ]]; then
        echo "ERROR: Missing required config variables: ${missing[*]}" >&2
        echo "       Please check $CONFIG_FILE" >&2
        exit 1
    fi
}

# Run validation on load
validate_config

# ==============================================================================
#    Logging Functions
# ==============================================================================

# Log file location
readonly LOG_FILE="/opt/app_rpt/log/app_rpt.log"

# Log a message with timestamp
# Usage: log "message"
log() {
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] [$$] $*" >> "$LOG_FILE" 2>/dev/null || true
}

# Log and echo to stderr
# Usage: log_error "error message"
log_error() {
    local timestamp
    timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "ERROR: $*" >&2
    echo "[$timestamp] [$$] ERROR: $*" >> "$LOG_FILE" 2>/dev/null || true
}

# ==============================================================================
#    Error Handling Functions
# ==============================================================================

# Play error sound and exit
# Usage: die_with_error "error message"
die_with_error() {
    log_error "$*"
    asterisk -rx "rpt localplay $MYNODE rpt/program_error" 2>/dev/null || true
    exit 1
}

# The number in groups, as it's usually said: 3-4, 3-3-4 or 1-3-3-4.
group_number() {
    local n="$1"
    case ${#n} in
    7) echo "${n:0:3} , ${n:3}" ;;
    10) echo "${n:0:3} , ${n:3:3} , ${n:6}" ;;
    11) echo "${n:0:1} , ${n:1:3} , ${n:4:3} , ${n:7}" ;;
    *) echo "$n" ;;
    esac
}

# Exit with error message (no sound)
# Usage: die "error message"
die() {
    log_error "$*"
    exit 1
}

# Escape a string for safe use as a sed replacement value.
# Escapes \, /, and & which have special meaning in sed replacement strings.
# Usage: escaped=$(escape_sed_replacement "value")
# Line up the comments after settings in rpt.conf ($1), two spaces past the
# longest one that has a comment
align_comments() {
    local out
    out=$(awk '
        {
            line[NR] = text = $0
            prefix = ""
            if (match(text, /^;(linksoff|patchoff); /)) { prefix = substr(text, 1, RLENGTH); text = substr(text, RLENGTH + 1) }
            if (text !~ /^;?[^; \t[][^;=]*=/ || !(i = index(substr(text, 2), ";"))) next
            setting = prefix substr(text, 1, i)
            if (setting ~ /\\$/) next # \; is part of the setting
            sub(/[ \t]+$/, "", setting)
            left[NR] = setting
            note[NR] = substr(text, i + 1)
            if (length(setting) > longest) longest = length(setting)
        }
        END {
            for (n = 1; n <= NR; n++)
                if (n in left) printf "%-*s  %s\n", longest, left[n], note[n]; else print line[n]
        }' "$1") || return 1
    [[ -n "$out" ]] || return 1
    # Written in place, so the file keeps its owner and mode
    if [[ "$out" != "$(cat "$1")" ]]; then printf '%s\n' "$out" >"$1"; fi
}

escape_sed_replacement() {
    printf '%s' "$1" | sed 's/[\\&/]/\\&/g'
}

# ==============================================================================
#    Validation Functions
# ==============================================================================

# Check if a required variable is set
# Usage: require_var "VARNAME"
require_var() {
    local varname="$1"
    if [[ -z "${!varname:-}" ]]; then
        die "Required variable $varname is not set in config"
    fi
}

# Check if a required command exists
# Usage: require_cmd "command"
require_cmd() {
    local cmd="$1"
    if ! command -v "$cmd" &>/dev/null; then
        die "Required command not found: $cmd"
    fi
}

# Check if a file exists
# Usage: require_file "/path/to/file"
require_file() {
    local filepath="$1"
    if [[ ! -f "$filepath" ]]; then
        die "Required file not found: $filepath"
    fi
}

# ==============================================================================
#    Asterisk Helper Functions
# ==============================================================================

# Execute asterisk command safely
# Usage: ast_cmd "rpt localplay $MYNODE rpt/message"
ast_cmd() {
    asterisk -rx "$*" 2>/dev/null || log_error "Asterisk command failed: $*"
}

# Wait until the node has stopped transmitting and receiving (both idle for
# a second), at most $1 seconds (default 30).  A reload, restart or new
# telemetry cuts off whatever app_rpt is playing, so wait for it to finish
# instead of guessing how long it takes.
# Usage: wait_quiet [max_seconds]
wait_quiet() {
    local max="${1:-30}" polls=0 idle=0 vars
    sleep 1 # let telemetry just queued start
    while ((polls < max * 2)); do
        vars=$(asterisk -rx "rpt show variables $MYNODE" 2>/dev/null) || return 0
        if grep -qE '^ *RPT_(TX|RX)KEYED=1' <<<"$vars"; then
            idle=0
        else
            idle=$((idle + 1))
            ((idle >= 2)) && return 0
        fi
        sleep 0.5
        polls=$((polls + 1))
    done
    return 0
}

# Reload app_rpt, then put back what a reload undoes (the operating mode's
# control state, telemetry and scheduler; statekeeper.sh reassert)
# Usage: reload_app_rpt
reload_app_rpt() {
    wait_quiet
    ast_cmd "module reload app_rpt.so" >/dev/null
    sleep 2
    "$BINDIR/statekeeper.sh" reassert >/dev/null 2>&1 || log_error "statekeeper.sh reassert failed after an app_rpt reload"
}

# Play a local audio file
# Usage: ast_play "rpt/message"
ast_play() {
    ast_cmd "rpt localplay $MYNODE $1"
}

# What to say for a mailbox, as saymsg.sh tokens, or nothing if the box isn't in
# ${MAILBOX}.  Small letters make words ("W1AW mobile"); anything with a digit
# is a callsign ("w1aw/m" -> "W1AW M").
box_name() {
    awk -v box="$1" '$1 == box {
        $1 = ""; sub(/#.*/, ""); out = ""
        n = split($0, w, " ")
        for (i = 1; i <= n; i++) {
            if (w[i] ~ /[0-9]/) w[i] = toupper(w[i])
            gsub(/[^A-Za-z0-9]+/, " ", w[i]); out = out " " w[i]
        }
        gsub(/ +/, " ", out); gsub(/^ | $/, "", out); print out; exit
    }' "$MAILBOX" 2>/dev/null || true
}
