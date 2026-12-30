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

#    PURPOSE:  Demonstration messages, after the RC-850's "demo tag": speak the
#    callsign of a mailbox (mailboxes.txt), then one of the demonstration slots
#    25-29 (custom/demonstration_1 .. 5), e.g. "K 4 A B C" + "is one sexy ham
#    radio operator".  The input is always three digits, so app_rpt never runs
#    the command before the box is keyed.  A demonstration message on its own
#    is *83 + slot (*8325 .. *8329), like the rest of the RC-850 demo set.
#
#    USAGE:  demoreader.sh <n><box>
#      n    demonstration message 1-5 (slot 25-29)
#      box  2-digit mailbox whose callsign is spoken first
#           (*54100 from the radio: message 1 for box 00)

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

[[ "${1:-}" =~ ^([1-5])([0-9]{2})$ ]] ||
    die_with_error "Demonstration message '${1:-}' is not a message 1-5 followed by a 2-digit mailbox; nothing played"
n="${BASH_REMATCH[1]}"
box="${BASH_REMATCH[2]}"

msg="custom/demonstration_${n}"
[[ -s "$SOUNDS/$msg.ulaw" ]] ||
    die_with_error "Demonstration message $((24 + n)) ($msg) has not been recorded; nothing played"

call=$(awk -v b="$box" '$1 == b { print toupper($2); exit }' "$MAILBOX" 2>/dev/null | tr '/' ' ' || true)
[[ -n "$call" ]] || die_with_error "Mailbox $box is not in $MAILBOX; demonstration message $((24 + n)) not played"

exec "$BINDIR/saymsg.sh" $call , "$msg"
