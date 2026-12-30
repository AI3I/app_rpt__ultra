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

#    PURPOSE:  Mailboxes, after the RC-850.  Everyone has a mailbox: a 2-digit
#    box number (00-99) in ${MAILBOX} (mailboxes.txt, "<box> <callsign>").  Mail
#    is one of ten predefined messages, slots 40-49 (custom/mailbox_0 ..
#    mailbox_9, programmed like any other message), left for one box from
#    another, optionally followed by up to 11 digits ("call me at ... 5551212"),
#    keyed straight after the message number: no separator, because "*" would
#    start a new command.
#    ${MAILINDEX} holds the mail, one message per line:
#        <to box> <from box> <message 0-9> <epoch> [<digits>]
#    Leaving the same mail twice keeps one copy with the newer time.  Anyone may
#    leave mail for anyone and read or clear any mailbox.
#
#    Whenever mail changes, tails/mail_waiting.ulaw ("messages for <callsign>
#    ...") is rebuilt or removed; tailkeeper.sh plays it as a tail message.
#
#    USAGE:
#      mailkeeper.sh leave <to><from><n>[<digits>]   Leave message n (slot 40+n)
#      mailkeeper.sh read <box>       Callsign, count, then each message: who
#                                     from, when, the message and any digits
#      mailkeeper.sh clear <box>      Delete a mailbox's messages
#      mailkeeper.sh list             Say who has mail
#      mailkeeper.sh preview <n>      Play predefined message n (slot 40+n)
#      mailkeeper.sh purge            Delete mail older than MAILRETAIN days (cron)
#      mailkeeper.sh refresh          Rebuild the mail-waiting announcement

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

MAILINDEX="${MAILINDEX:-$BASEDIR/lib/mailindex.txt}"
MAILRETAIN="${MAILRETAIN:-7}"
WAITING="$SNDTAIL/mail_waiting"
SAY="$BINDIR/saymsg.sh"

touch "$MAILINDEX"

msg_sound() { echo "custom/mailbox_$1"; }
recorded() { [[ -s "$SOUNDS/$(msg_sound "$1").ulaw" ]]; }

# Callsign for a box as saymsg.sh tokens ("AI3I/M" -> "AI3I M"), or nothing
# if the box isn't listed.
box_call() {
    awk -v box="$1" '$1 == box { print toupper($2); exit }' "$MAILBOX" 2>/dev/null | tr '/' ' ' || true
}

# Mail lines in the current format only (older formats are ignored here and
# dropped by the next purge).
valid_mail() { awk '$1 ~ /^[0-9][0-9]$/ && $2 ~ /^[0-9][0-9]$/ && $3 ~ /^[0-9]$/ && $4 ~ /^[0-9]+$/' "$MAILINDEX"; }

# Rewrite the index without the lines an awk condition selects.
drop_lines() {
    awk "!($1)" "$MAILINDEX" >"$MAILINDEX.tmp" && cat "$MAILINDEX.tmp" >"$MAILINDEX"
    rm -f "$MAILINDEX.tmp"
}

fail() {
    log_error "Mailbox: $1"
    ast_play rpt/program_error
    exit 1
}

require_box() {
    [[ "${1:-}" =~ ^[0-9]{2}$ ]] || fail "mailbox '${1:-}' is not two digits; nothing done"
    [[ -n "$(box_call "$1")" ]] || fail "mailbox $1 is not in $MAILBOX; nothing done"
}

# When mail was left, as tokens: "today|yesterday|<weekday> at <h> <mm> a_m|p_m".
when() {
    local epoch="$1" day hour min ampm
    if [[ "$(date -d "@$epoch" +%F)" == "$(date +%F)" ]]; then
        day=today
    elif [[ "$(date -d "@$epoch" +%F)" == "$(date -d yesterday +%F)" ]]; then
        day=yesterday
    else
        day=$(date -d "@$epoch" +%A | tr '[:upper:]' '[:lower:]')
    fi
    hour=$(date -d "@$epoch" +%-l)
    min=$(date -d "@$epoch" +%M)
    ampm=$(date -d "@$epoch" +%p | tr '[:upper:]' '[:lower:]' | sed 's/./&_/;s/_$//')
    [[ "$min" == "00" ]] && min=o_clock || min="_male/$min"
    echo "$day at _male/$hour $min $ampm"
}

# Rebuild mail_waiting.ulaw ("messages for <callsign> , <callsign> ...",
# longest-waiting first), or remove it when no one has mail.
refresh() {
    local tokens="" box call
    while read -r box; do
        call=$(box_call "$box")
        [[ -n "$call" ]] && tokens+=" , $call"
    done < <(valid_mail | sort -k4,4n | awk '!seen[$1]++ { print $1 }')
    if [[ -n "$tokens" ]]; then
        "$SAY" -f "$WAITING" messages for ${tokens# , }
    else
        rm -f "$WAITING.ulaw"
    fi
}

case "${1:-}" in
leave)
    [[ "${2:-}" =~ ^([0-9]{2})([0-9]{2})([0-9])([0-9]{0,11})$ ]] ||
        fail "leave needs <to box><from box><message>[<up to 11 digits>], got '${2:-}'; nothing left"
    to="${BASH_REMATCH[1]}"
    from="${BASH_REMATCH[2]}"
    msg="${BASH_REMATCH[3]}"
    digits="${BASH_REMATCH[4]}"
    require_box "$to"
    require_box "$from"
    recorded "$msg" || fail "message slot $((40 + msg)) ($(msg_sound "$msg")) has not been recorded; nothing left for mailbox $to"
    drop_lines "\$1 == \"$to\" && \$2 == \"$from\" && \$3 == \"$msg\" && \$5 == \"$digits\""
    echo "$to $from $msg $(date +%s)${digits:+ $digits}" >>"$MAILINDEX"
    refresh
    log "Mailbox $to: message $((40 + msg))${digits:+ with $digits} left for $(box_call "$to") from $(box_call "$from")"
    "$SAY" message for $(box_call "$to") from $(box_call "$from") , thank you
    ;;
read)
    require_box "${2:-}"
    box="$2"
    tokens=""
    count=0
    while read -r _ from msg epoch digits; do
        if ! recorded "$msg"; then
            log_error "Mailbox $box: message slot $((40 + msg)) is no longer recorded; that message was skipped"
            continue
        fi
        # A phone number with its area code is said in groups
        [[ ${#digits} -lt 10 ]] || digits=", $(group_number "$digits")"
        tokens+=" , , from $(box_call "$from") , $(when "$epoch") , $(msg_sound "$msg") $digits"
        count=$((count + 1))
    done < <(valid_mail | awk -v box="$box" '$1 == box' | sort -k4,4n)
    if [[ $count -eq 0 ]]; then
        "$SAY" $(box_call "$box") no messages
    else
        [[ $count -eq 1 ]] && word=message || word=messages
        "$SAY" $(box_call "$box") "$count" $word $tokens
    fi
    ;;
clear)
    require_box "${2:-}"
    box="$2"
    drop_lines "\$1 == \"$box\""
    refresh
    log "Mailbox $box: cleared"
    "$SAY" $(box_call "$box") messages clear
    ;;
list)
    tokens=""
    while read -r box; do
        call=$(box_call "$box")
        [[ -n "$call" ]] && tokens+=" , $call"
    done < <(valid_mail | sort -k4,4n | awk '!seen[$1]++ { print $1 }')
    if [[ -n "$tokens" ]]; then
        "$SAY" messages for ${tokens# , }
    else
        "$SAY" no messages
    fi
    ;;
preview)
    [[ "${2:-}" =~ ^[0-9]$ ]] || fail "preview needs a message 0-9, got '${2:-}'"
    recorded "$2" || fail "message slot $((40 + $2)) ($(msg_sound "$2")) has not been recorded; nothing to preview"
    "$SAY" "$(msg_sound "$2")"
    ;;
purge)
    old=$(($(wc -l <"$MAILINDEX") - $(valid_mail | wc -l)))
    drop_lines "!(\$1 ~ /^[0-9][0-9]\$/ && \$2 ~ /^[0-9][0-9]\$/ && \$3 ~ /^[0-9]\$/ && \$4 ~ /^[0-9]+\$/)"
    [[ $old -gt 0 ]] && log "Mail purge: removed $old line(s) not in the <to> <from> <message> <epoch> format"
    if [[ "$MAILRETAIN" =~ ^[0-9]+$ ]] && [[ "$MAILRETAIN" -gt 0 ]]; then
        cutoff=$(($(date +%s) - MAILRETAIN * 86400))
        before=$(wc -l <"$MAILINDEX")
        drop_lines "\$4 < $cutoff"
        removed=$((before - $(wc -l <"$MAILINDEX")))
        [[ $removed -gt 0 ]] && log "Mail purge: removed $removed message(s) older than $MAILRETAIN day(s)"
    fi
    refresh
    ;;
refresh)
    refresh
    ;;
*)
    echo "Usage: $0 leave <to><from><n>[<digits>] | {read|clear} <box> | preview <n> | {list|purge|refresh}" >&2
    exit 1
    ;;
esac
exit 0
