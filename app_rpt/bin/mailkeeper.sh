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
#    box number (00-99) in ${MAILBOX} (mailboxes.txt, "<box> <name>").  Mail
#    is left for one box from another, and is one of:
#        0     a recording of the sender's own voice
#        1-9   a predefined message, slots 41-49 (custom/mailbox_1 .. _9)
#        A-C   a predefined message for the repeater and the control
#              operators, slots 57-59 (custom/mailbox_a .. _c)
#        D     "L I T Z emergency alert": someone sent Long Tone Zero (always these
#              words).  statekeeper.sh leaves it with every LiTZ alert
#    The predefined ones are programmed like any other message, and can be
#    followed by up to 11 digits ("call me at ... 5551212"), keyed straight
#    after the message: no separator, because "*" would start a new command.
#
#    Box 00 is for the repeater and 99 for the control operators.  A-D can only
#    be sent from those two, and sending from them needs the control operator
#    login (authkeeper.sh) while it is on; anything else is answered "error".
#
#    A recording: "transmit message for <callsign> from <callsign>" and a beep,
#    then the next transmission is the message.  app_rpt's "parrot once"
#    (cop,55) records it and plays it back.  Parrot can't be called off, so it
#    is only started once the sender has keyed up.
#
#    ${MAILINDEX} holds the mail, one message per line:
#        <to box> <from box> <message 0-9, A-D> <epoch> [<digits>]
#    and sounds/mail/<to><from>_<epoch>.ulaw the recordings.
#    Leaving the same mail twice keeps one copy with the newer time.  Anyone may
#    leave mail for anyone and read or clear any mailbox.
#
#    Whenever mail changes, tails/mail_waiting.ulaw ("messages for <callsign>
#    ...") is rebuilt or removed; tailkeeper.sh plays it as a tail message.
#
#    USAGE:
#      mailkeeper.sh leave <to><from><n>[<digits>]   Leave message n
#      mailkeeper.sh read <box>       Callsign, count, then each message: who
#                                     from, when, the message and any digits
#      mailkeeper.sh clear <box>      Delete a mailbox's messages
#      mailkeeper.sh list             Say who has mail
#      mailkeeper.sh preview <n>      Play predefined message n (1-9, A-D)
#      mailkeeper.sh warn <n> [<digits>] [<epoch>]  Leave message n for the
#                                     control operators from the repeater,
#                                     silently (warnkeeper.sh)
#      mailkeeper.sh purge            Delete mail older than MAILRETAIN days (cron)
#      mailkeeper.sh refresh          Rebuild the mail-waiting announcement
#      mailkeeper.sh renumber         Move messages 0-8 of 2.0.22 and earlier
#                                     to 1-9 (upgrade.sh)

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

MAILINDEX="${MAILINDEX:-$BASEDIR/lib/mailindex.txt}"
MAILRETAIN="${MAILRETAIN:-7}"
WAITING="$SNDTAIL/mail_waiting"
SAY="$BINDIR/saymsg.sh"

touch "$MAILINDEX"

RECORDINGS="$SOUNDS/mail"
MAXSECONDS=60    # longest recording kept
MAXRECORDINGS=10 # recordings waiting in one box
KEYUPWAIT=20     # seconds to start talking, once the node stops transmitting

msg_sound() { [[ "$1" == [Dd] ]] && echo LITZ emergency alert || echo "custom/mailbox_${1,,}"; }
recorded() { [[ "$1" == [Dd] || -s "$SOUNDS/$(msg_sound "$1").ulaw" ]]; }
msg_slot() { case "$1" in A) echo 57 ;; B) echo 58 ;; C) echo 59 ;; D) echo "D (LiTZ)" ;; *) echo $((40 + $1)) ;; esac; }

# Mail lines in the current format only (older formats are ignored here and
# dropped by the next purge).
VALID='$1 ~ /^[0-9][0-9]$/ && $2 ~ /^[0-9][0-9]$/ && $3 ~ /^[0-9A-D]$/ && $4 ~ /^[0-9]+$/'
valid_mail() { awk "$VALID" "$MAILINDEX"; }

# Rewrite the index without the lines an awk condition selects.
drop_lines() {
    awk "!($1)" "$MAILINDEX" >"$MAILINDEX.tmp" && cat "$MAILINDEX.tmp" >"$MAILINDEX"
    rm -f "$MAILINDEX.tmp"
    drop_recordings
}

# Delete recordings whose mail is gone.
drop_recordings() {
    local f name
    for f in "$RECORDINGS"/*.ulaw; do
        [[ -e "$f" ]] || continue
        name=$(basename "$f" .ulaw)
        [[ "$name" =~ ^([0-9]{2})([0-9]{2})_([0-9]+)$ ]] &&
            grep -q "^${BASH_REMATCH[1]} ${BASH_REMATCH[2]} 0 ${BASH_REMATCH[3]}$" "$MAILINDEX" || rm -f "$f"
    done
}

fail() {
    log_error "Mailbox: $1"
    [[ -n "${silent:-}" ]] || ast_play rpt/program_error
    exit 1
}

require_box() {
    [[ "${1:-}" =~ ^[0-9]{2}$ ]] || fail "mailbox '${1:-}' is not two digits; nothing done"
    [[ -n "$(box_name "$1")" ]] || fail "mailbox $1 is not in $MAILBOX; nothing done"
}

# Whether app_rpt says the node is: RXKEYED, AUTOPATCHUP, ETXKEYED (someone is
# talking on the receiver or a link)
state() { grep -q "^ *RPT_$1=1" <<<"$(asterisk -rx "rpt show variables $MYNODE" 2>/dev/null)"; }

# Wait until the sender has unkeyed and the command's own call is over.
wait_unkey() {
    local end=$((SECONDS + ${1:-60}))
    while state RXKEYED || state AUTOPATCHUP || state ETXKEYED; do
        ((SECONDS < end)) || return 1
        sleep 0.25
    done
}

# Box 00 and 99 belong to the repeater and the control operators.
may_send() {
    local from="$1" msg="$2"
    if [[ "$from" != 00 && "$from" != 99 ]]; then
        [[ "$msg" =~ ^[0-9]$ ]]
        return
    fi
    [[ ! -e "$BASEDIR/lib/auth_enabled_$MYNODE" ]] ||
        grep -q 'user=' <<<"$(asterisk -rx "rpt auth show $MYNODE" 2>/dev/null)"
}

# A WAV recording (8 kHz, 16-bit, mono) to ulaw.  Prints "ok", "empty" (under a
# second, or nothing but silence) or "long".
to_ulaw() {
    python3 -I - "$1" "$2" "$MAXSECONDS" <<'PY'
import array, sys, wave
src, dest, longest = sys.argv[1], sys.argv[2], int(sys.argv[3])
with wave.open(src) as w:
    if (w.getnchannels(), w.getsampwidth(), w.getframerate()) != (1, 2, 8000):
        sys.exit("not an 8 kHz 16-bit mono recording")
    pcm = array.array("h", w.readframes(w.getnframes()))
if sys.byteorder == "big":
    pcm.byteswap()
if len(pcm) > longest * 8000:
    print("long")
elif len(pcm) < 8000 or max(map(abs, pcm)) < 300:
    print("empty")
else:
    def ulaw(x):
        sign, x = (0x80, -x) if x < 0 else (0, x)
        x = min(x, 32635) + 132
        e = x.bit_length() - 8
        return ~(sign | e << 4 | x >> e + 3 & 15) & 255
    table = bytes(ulaw(x if x < 32768 else x - 65536) for x in range(65536))
    with open(dest, "wb") as f:
        f.write(bytes(table[x & 65535] for x in pcm))
    print("ok")
PY
}

# Leave a recording: runs in the background, because app_rpt waits for the
# command to end before it lets go of the call.
record() {
    local to="$1" from="$2" prompt parrot="" own result epoch end last f local_rx=1
    exec 8>"$BASEDIR/lib/mailrecord.lock"
    flock -n 8 || fail "another message is being recorded; nothing left for mailbox $to"
    if (($(valid_mail | awk -v box="$to" '$1 == box && $3 == "0"' | wc -l) >= MAXRECORDINGS)); then
        wait_unkey || true
        log "Mailbox $to: already has $MAXRECORDINGS recordings; nothing recorded"
        "$SAY" messages for $(box_name "$to") full
        return
    fi
    wait_unkey || fail "the node stayed busy; nothing recorded for mailbox $to"
    # A hub without a radio only hears people over its links
    grep -qiE '^[[:space:]]*rxchannel[[:space:]]*=[[:space:]]*(Local|dahdi)/pseudo' "$RPTCONF" && local_rx=0

    prompt="$BASEDIR/lib/say/mail_prompt"
    mkdir -p "$BASEDIR/lib/say" "$RECORDINGS"
    "$SAY" -f "$prompt" transmit message for $(box_name "$to") from $(box_name "$from") , _sndfx/beep
    ast_play "$prompt"

    end=$((SECONDS + $(stat -c %s "$prompt.ulaw") / 8000 + KEYUPWAIT))
    last=$((end + 60)) # an ID or a tail message can follow the prompt
    while ! state "$( ((local_rx)) && echo RXKEYED || echo ETXKEYED)"; do
        if state TXKEYED && ((SECONDS + KEYUPWAIT > end && SECONDS + KEYUPWAIT <= last)); then
            end=$((SECONDS + KEYUPWAIT))
        fi
        if ((SECONDS >= end)); then
            log "Mailbox $to: nobody talked; nothing recorded from $(box_name "$from")"
            "$SAY" message cancel suffix_ed
            return
        fi
        sleep 0.1
    done
    # Parrot starts a new file for each recording: the one written after this
    own="/tmp/mail_${MYNODE}_$$.wav"
    : >"$own.start"
    ast_cmd "rpt cmd $MYNODE cop 55 0" >/dev/null

    # app_rpt deletes the file after playing it back; a second link keeps it
    end=$((SECONDS + KEYUPWAIT))
    until [[ -n "$parrot" ]]; do
        for f in "/tmp/parrot_${MYNODE}_"*.wav; do
            [[ -z "$parrot" && "$f" -nt "$own.start" ]] && ln "$f" "$own" 2>/dev/null && parrot="$f"
        done
        ((SECONDS < end)) || {
            rm -f "$own.start"
            fail "app_rpt didn't start recording; nothing left for mailbox $to"
        }
        sleep 0.1
    done
    end=$((SECONDS + 600))
    while [[ -e "$parrot" ]] && ((SECONDS < end)); do sleep 0.25; done

    epoch=$(date +%s)
    f="$RECORDINGS/${to}${from}_$epoch.ulaw"
    result=$(to_ulaw "$own" "$RECORDINGS/.new") || result=failed
    rm -f "$own" "$own.start"
    case "$result" in
    ok)
        mv -f "$RECORDINGS/.new" "$f"
        echo "$to $from 0 $epoch" >>"$MAILINDEX"
        refresh
        log "Mailbox $to: a recording of $(($(stat -c %s "$f") / 8000)) seconds left for $(box_name "$to") from $(box_name "$from")"
        "$SAY" message for $(box_name "$to") from $(box_name "$from") , thank_you
        ;;
    empty)
        log "Mailbox $to: the recording from $(box_name "$from") was empty; not kept"
        "$SAY" message cancel suffix_ed
        ;;
    long)
        log "Mailbox $to: the recording from $(box_name "$from") was over $MAXSECONDS seconds; not kept"
        "$SAY" message time_out , cancel suffix_ed
        ;;
    *) fail "the recording could not be converted; nothing left for mailbox $to" ;;
    esac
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
        call=$(box_name "$box")
        [[ -n "$call" ]] && tokens+=" , $call"
    done < <(valid_mail | sort -k4,4n | awk '!seen[$1]++ { print $1 }')
    if [[ -n "$tokens" ]]; then
        "$SAY" -f "$WAITING" messages for ${tokens# , }
    else
        rm -f "$WAITING.ulaw"
    fi
}

silent=""
left=""
if [[ "${1:-}" == warn ]]; then
    [[ "${2:-}" =~ ^[A-D]$ && "${3:-}" =~ ^[0-9]{0,11}$ && "${4:-}" =~ ^([0-9]{10})?$ ]] || die "Usage: mailkeeper.sh warn <A-D> [<up to 11 digits>] [<epoch>]"
    silent=1
    left="${4:-}"
    set -- leave "9900$2${3:-}"
fi

case "${1:-}" in
leave)
    [[ "${2:-}" =~ ^([0-9]{2})([0-9]{2})([0-9A-Da-d])([0-9]{0,11})$ ]] ||
        fail "leave needs <to box><from box><message>[<up to 11 digits>], got '${2:-}'; nothing left"
    to="${BASH_REMATCH[1]}"
    from="${BASH_REMATCH[2]}"
    msg="${BASH_REMATCH[3]^^}"
    digits="${BASH_REMATCH[4]}"
    if [[ -n "$silent" ]] && [[ -z "$(box_name "$to")" || -z "$(box_name "$from")" ]]; then
        log "Mailbox: warning $msg not left; it needs boxes 00 (the repeater) and 99 (control operators) in $MAILBOX"
        exit 0
    fi
    require_box "$to"
    require_box "$from"
    if [[ -z "$silent" ]] && ! may_send "$from" "$msg"; then
        log "Mailbox $to: message $msg from box $from refused; it needs the control operator login, and A-D box 00 or 99"
        (
            wait_unkey || true
            "$SAY" error
        ) </dev/null >/dev/null 2>&1 &
        exit 0
    fi
    if [[ "$msg" == 0 ]]; then
        [[ -z "$digits" ]] || fail "a recording takes no digits; nothing left for mailbox $to"
        record "$to" "$from" </dev/null >/dev/null 2>&1 &
        exit 0
    fi
    recorded "$msg" || fail "message slot $(msg_slot "$msg") ($(msg_sound "$msg")) has not been recorded; nothing left for mailbox $to"
    drop_lines "\$1 == \"$to\" && \$2 == \"$from\" && \$3 == \"$msg\" && \$5 == \"$digits\""
    echo "$to $from $msg ${left:-$(date +%s)}${digits:+ $digits}" >>"$MAILINDEX"
    refresh
    log "Mailbox $to: message $(msg_slot "$msg")${digits:+ with $digits} left for $(box_name "$to") from $(box_name "$from")"
    [[ -n "$silent" ]] || "$SAY" message for $(box_name "$to") from $(box_name "$from") , thank_you
    ;;
read)
    require_box "${2:-}"
    box="$2"
    tokens=""
    count=0
    while read -r _ from msg epoch digits; do
        sound=$(msg_sound "$msg")
        if [[ "$msg" == 0 ]]; then
            sound="mail/${box}${from}_$epoch"
            [[ -s "$SOUNDS/$sound.ulaw" ]] || {
                log_error "Mailbox $box: the recording $sound is missing; that message was skipped"
                continue
            }
        elif ! recorded "$msg"; then
            log_error "Mailbox $box: message slot $(msg_slot "$msg") is no longer recorded; that message was skipped"
            continue
        fi
        [[ "$msg" != D || -z "$digits" ]] || digits=", node $digits"
        # A phone number with its area code is said in groups
        [[ ! "$digits" =~ ^[0-9]{10,}$ ]] || digits=", $(group_number "$digits")"
        tokens+=" , , from $(box_name "$from") , $(when "$epoch") , $sound $digits"
        count=$((count + 1))
    done < <(valid_mail | awk -v box="$box" '$1 == box' | sort -k4,4n)
    if [[ $count -eq 0 ]]; then
        "$SAY" $(box_name "$box") no messages
    else
        [[ $count -eq 1 ]] && word=message || word=messages
        "$SAY" $(box_name "$box") "$count" $word $tokens
    fi
    ;;
clear)
    require_box "${2:-}"
    box="$2"
    drop_lines "\$1 == \"$box\""
    refresh
    log "Mailbox $box: cleared"
    "$SAY" $(box_name "$box") messages clear
    ;;
list)
    tokens=""
    while read -r box; do
        call=$(box_name "$box")
        [[ -n "$call" ]] && tokens+=" , $call"
    done < <(valid_mail | sort -k4,4n | awk '!seen[$1]++ { print $1 }')
    if [[ -n "$tokens" ]]; then
        "$SAY" messages for ${tokens# , }
    else
        "$SAY" no messages
    fi
    ;;
preview)
    [[ "${2:-}" =~ ^[1-9A-Da-d]$ ]] || fail "preview needs a message 1-9 or A-D, got '${2:-}'"
    recorded "$2" || fail "message slot $(msg_slot "${2^^}") ($(msg_sound "$2")) has not been recorded; nothing to preview"
    "$SAY" "$(msg_sound "$2")"
    ;;
purge)
    old=$(($(wc -l <"$MAILINDEX") - $(valid_mail | wc -l)))
    drop_lines "!($VALID)"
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
renumber)
    # Only the old numbering has a message 0: recordings took its place
    [[ -e "$SOUNDS/custom/mailbox_0.ulaw" ]] || exit 0
    stage=$(mktemp -d "$SOUNDS/custom/.renumber.XXXXXX")
    # What the operator made themselves is kept: the old 9 ("thank you" as
    # shipped) and anything in the slots A-C use go to a free slot, 51-56
    "$SAY" -f "$stage/shipped" thank_you
    for old in mailbox_9 available_57 available_58 available_59; do
        [[ -s "$SOUNDS/custom/$old.ulaw" ]] || continue
        if [[ "$old" == mailbox_9 ]] && cmp -s "$SOUNDS/custom/$old.ulaw" "$stage/shipped.ulaw"; then
            continue
        fi
        for free in 51 52 53 54 55 56 ""; do
            [[ -n "$free" && ! -s "$SOUNDS/custom/available_$free.ulaw" ]] && break
        done
        if [[ -n "$free" ]]; then
            mv -f "$SOUNDS/custom/$old.ulaw" "$SOUNDS/custom/available_$free.ulaw"
            echo "Your message custom/$old is in slot $free now"
        else
            cp "$SOUNDS/custom/$old.ulaw" "$SOUNDS/custom/$old.saved.ulaw"
            echo "Your message custom/$old was saved as custom/$old.saved.ulaw: slots 51-56 are full"
        fi
    done
    for n in 0 1 2 3 4 5 6 7 8; do
        [[ ! -e "$SOUNDS/custom/mailbox_$n.ulaw" ]] || cp -p "$SOUNDS/custom/mailbox_$n.ulaw" "$stage/mailbox_$((n + 1)).ulaw"
    done
    rm -f "$stage/shipped.ulaw" "$SOUNDS"/custom/mailbox_[1-9].ulaw
    mv -f "$stage"/mailbox_*.ulaw "$SOUNDS/custom/"
    rm -f "$SOUNDS/custom/mailbox_0.ulaw"
    rmdir "$stage"
    # Mail that is waiting: 0-8 to 1-9; the old 9 has nothing to point to
    awk '$3 ~ /^[0-8]$/ { $3 = $3 + 1; print; next } $3 != "9"' "$MAILINDEX" >"$MAILINDEX.tmp" && cat "$MAILINDEX.tmp" >"$MAILINDEX"
    rm -f "$MAILINDEX.tmp"
    refresh
    log "Mailbox messages renumbered: 0-8 are 1-9 now, and 0 records"
    echo "Mailbox messages 0-8 are 1-9 now, and 0 records your own"
    ;;
*)
    echo "Usage: $0 leave <to><from><n>[<digits>] | {read|clear} <box> | preview <n> | warn <A-D> [<digits>] [<epoch>] | {list|purge|refresh|renumber}" >&2
    exit 1
    ;;
esac
exit 0
