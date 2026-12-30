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

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

#    PURPOSE:  Ability to generate messages from CLI or DTMF dynamically without having to directly edit files.
#
#    CW ID:  00 D <CW character><CW character>...          ... uses characters.txt (2 digits each)
#    USAGE:  <MSG slot> D <vocabulary word><vocabulary word>...  ... uses vocabulary.txt (3 digits each)
#           ...'D' is a delimiter from the CW ID or message slot
#           ...codes are fixed width, so none is needed between them.  Over
#              the air "*" can't be used (app_rpt takes it as the start of a
#              new command); from the shell, "*" between codes still works:
#              40D967751920 and 40D967*751*920 are the same message.

if [[ -z "${1:-}" ]]; then
    die_with_error "No argument provided"
fi

# msgwriter.sh defaults: build each slot listed in defaultmessages.txt whose
# file is missing or empty, silently (install.sh and upgrade.sh run this).
# A slot that already has a message is never touched.
if [[ "$1" == "defaults" ]]; then
    defaults="${BASEDIR}/lib/defaultmessages.txt"
    [[ -f "$defaults" ]] || die "$defaults is missing; no default messages built"
    built=0
    while read -r dslot words; do
        [[ "$dslot" =~ ^[0-9]{2}$ ]] && [[ -n "$words" ]] || continue
        dmsg=$(grep "^${dslot} " "$MSGTBL" 2>/dev/null | head -1 | cut -d' ' -f2 || true)
        if [[ -z "$dmsg" ]]; then
            log_error "Default message for slot $dslot skipped: the slot is not in $MSGTBL"
            continue
        fi
        [[ -s "${SOUNDS}/${dmsg}.ulaw" ]] && continue
        if "$BINDIR/saymsg.sh" -f "${SOUNDS}/${dmsg}" $words; then
            log "Default message built for slot $dslot ($dmsg): $words"
            built=$((built + 1))
        fi
    done < <(grep -v '^[[:space:]]*#' "$defaults")
    echo "Default messages built: $built"
    exit 0
fi

idstring="${1:0:2}"
if [[ ! "$idstring" =~ ^[0-9]{2}$ ]]; then
    die_with_error "Invalid message slot: $idstring"
fi
# Force base 10 so slots 08 and 09 aren't parsed as invalid octal
slot=$((10#$idstring))
if [[ "${1:2:1}" != "D" ]]; then
    die_with_error "Invalid message format: $1 (expected <slot>D<codes>, nothing changed)"
fi
codes="${1:3}"
if [[ "$codes" == *"*"* ]]; then
    rewrite="${codes//\*/ }"
else
    # Fixed width: 2-digit CW characters for the CW ID, 3-digit words otherwise
    width=3
    [[ "$idstring" == "00" ]] && width=2
    [[ "$codes" =~ ^[0-9]+$ ]] && (( ${#codes} % width == 0 )) ||
        die_with_error "Codes '$codes' are not ${width}-digit codes (slot $idstring not changed)"
    rewrite=$(fold -w "$width" <<<"$codes" | tr '\n' ' ')
fi
cwmsg="${BASEDIR}/lib/cwmsg_${MYNODE}"
voicemsg="${BASEDIR}/lib/voicemsg_${MYNODE}"

if [[ "$idstring" == "00" ]]; then
    : > "$cwmsg"
    for i in $rewrite; do
        char=$(grep "^${i} " "$CWCHARS" 2>/dev/null | head -1 | cut -d' ' -f2 || true)
        if [[ -z "$char" ]]; then
            die_with_error "Unknown CW character code: $i (CW ID not changed)"
        fi
        printf '%s' "$char" >> "$cwmsg"
    done
    cwid=$(cat "$cwmsg")
    if [[ -z "$cwid" ]]; then
        die_with_error "No CW characters given (CW ID not changed)"
    fi
    sed -i "s/^idtalkover=.*$/idtalkover=|i$cwid/g" "$RPTCONF"
    : > "$cwmsg"
    log "CW ID written: $cwid"
    # The CW ID lives in rpt.conf: reload app_rpt so it takes effect, before
    # the announcement (a reload cuts off whatever app_rpt is playing).
    reload_app_rpt
    "$BINDIR/saymsg.sh" write C W I D
    exit 0
else
    # Validate before writing: slot 50 (LiTZ alert) and 60-99 are system or
    # auto-generated sounds and must not be overwritten
    if [[ "$slot" -gt 59 || "$slot" -eq 50 ]]; then
        die_with_error "Invalid message slot: $idstring (writable: 01-49, 51-59)"
    fi
    msgid=$(grep "^${idstring} " "$MSGTBL" 2>/dev/null | head -1 | cut -d' ' -f2 || true)
    if [[ -z "$msgid" ]]; then
        die_with_error "Invalid message slot: $idstring"
    fi
    # Resolve every code before touching the slot: a typo must not replace a
    # transmitted ID or message with silence or a partial phrase.
    : > "$voicemsg"
    for i in $rewrite; do
        word=$(grep "^${i} " "$VOCAB" 2>/dev/null | head -1 | cut -d' ' -f2 || true)
        if [[ -z "$word" ]]; then
            die_with_error "Unknown vocabulary code: $i (slot $idstring not changed)"
        fi
        if [[ ! -f "$word" ]]; then
            die_with_error "Missing sound file for code $i: $word (slot $idstring not changed)"
        fi
        echo "$word" >> "$voicemsg"
    done
    if [[ ! -s "$voicemsg" ]]; then
        die_with_error "No vocabulary codes given (slot $idstring not changed)"
    fi
    # Build under a temporary name, then swap it in
    tmpmsg="${SOUNDS}/${msgid}.ulaw.tmp.$$"
    if ! xargs -d '\n' cat < "$voicemsg" > "$tmpmsg"; then
        rm -f "$tmpmsg"
        die_with_error "Failed to build slot $idstring (not changed)"
    fi
    mv -f "$tmpmsg" "${SOUNDS}/${msgid}.ulaw"
    : > "$voicemsg"
    log "Message slot $idstring ($msgid) written"
    # One readback built from the vocabulary, the slot read as a number:
    # "write I D three", "write T M twelve", "write message forty".
    if [[ "$slot" -le 10 ]]; then
        what="I D"
    elif [[ "$slot" -le 19 ]]; then
        what="T M"
    else
        what="message"
    fi
    "$BINDIR/saymsg.sh" write $what "_male/$slot"
    exit 0
fi
