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

#    PURPOSE:  Autodial slots.  ${AUTODIAL} (autodialers.txt) has one slot per
#    line:
#        <3-digit slot> <number> <tag ...>
#    e.g. "100 4125551212 MYC4LL mobile".  The tag is read with saymsg.sh's
#    rules: capitals and digits are spelled ("M Y C 4 L L"), lowercase words
#    come from the _male vocabulary ("mobile").
#
#    "dial" reads the slot back (tag, then the number in groups) and waits for
#    the readback to finish.  It leaves the number in the Asterisk database
#    (autodial/<slot>) for the [autodial] dialplan context, which then dials it
#    through the node's [pbx] context, as *A would.
#
#    "number" reads back a number about to be dialed by *A (the [autopatch]
#    context), in the same groups, and waits for the readback to finish.
#
#    USAGE:
#      autodialer.sh dial <slot>       Read back slot, then hand its number to the dialplan
#      autodialer.sh say <slot>        Read back slot only
#      autodialer.sh number <number>   Read back a number before *A dials it

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

AUTODIAL="${AUTODIAL:-$BASEDIR/lib/autodialers.txt}"

action="${1:-}"
slot="${2:-}"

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

# Play a built readback and wait until it has been heard (8000 bytes a
# second, plus a moment for app_rpt to start it).
play_and_wait() {
    ast_play "$1"
    sleep $(($(stat -c %s "$1.ulaw") / 8000 + 2))
}

# The operating mode has the autopatch off (statekeeper.sh).  Emergency
# autodials (*9) don't come through here, so they always work.
if [[ "$action" != "say" ]] && grep -q '^; Autopatch off:' "$RPTCONF" 2>/dev/null; then
    log "Autopatch is off in this operating mode; not dialed"
    if grep -q '^telemdefault=1' "$RPTCONF"; then "$BINDIR/saymsg.sh" phone patch off; fi
    exit 1
fi

if [[ "$action" == "number" ]]; then
    [[ "$slot" =~ ^[0-9A-D]+$ ]] || die "Usage: autodialer.sh number <digits>"
    if asterisk -rx "dialplan show $slot@pbx" 2>/dev/null | grep -q "There is no existence"; then
        die_with_error "Autopatch: $slot matches nothing in [pbx]; not dialed"
    fi
    reply="$BASEDIR/lib/say/autopatch_$$"
    mkdir -p "$(dirname "$reply")"
    "$BINDIR/saymsg.sh" -f "$reply" $(group_number "$slot")
    log "Autopatch: dialing $slot"
    play_and_wait "$reply"
    rm -f "$reply.ulaw"
    exit 0
fi

[[ "$action" == "dial" || "$action" == "say" ]] && [[ "$slot" =~ ^[0-9]{3}$ ]] ||
    die "Usage: autodialer.sh {dial|say} <3-digit slot> | number <digits>"

line=$(awk -v s="$slot" '$1 == s && $2 ~ /^[0-9]+$/ { print; exit }' "$AUTODIAL" 2>/dev/null || true)
if [[ -z "$line" ]]; then
    asterisk -rx "database del autodial $slot" &>/dev/null || true
    die_with_error "Autodial slot $slot is not in $AUTODIAL; nothing dialed"
fi
read -r _ number tag <<<"$line"

reply="$BASEDIR/lib/say/autodial_$slot"
mkdir -p "$(dirname "$reply")"
"$BINDIR/saymsg.sh" -f "$reply" ${tag:+$tag ,} $(group_number "$number")

if [[ "$action" == "dial" ]]; then
    asterisk -rx "database put autodial $slot $number" &>/dev/null ||
        die_with_error "Could not store autodial slot $slot for the dialplan; nothing dialed"
    log "Autodial slot $slot: dialing ${tag:-$number}"
    # Dial only once the readback has played.
    play_and_wait "$reply"
else
    ast_play "$reply"
fi
exit 0
