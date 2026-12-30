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

#    PURPOSE:  Ability to generate courtesy tones from CLI or DTMF dynamically without having to directly edit file.
#
#    USAGE:  <CT slot> A <vocabulary word>  use word from vocabulary (vocabulary.txt)
#            <CT slot> B <character>        use character from CW table (characters.txt)
#            <CT slot> C <tone 1> A <tone 2> A <duration> A <amplitude> D <tone 1> A ...
#                        ...'A' separates the four values of a tone (Hz, Hz, ms, amplitude)
#                        ...'D' strings tones together, one after another
#                        Over the air "*" can't be used (app_rpt takes it as the start
#                        of a new command); from the shell, "*" between values still
#                        works: 12C660A880A150A4096 and 12C660*880*150*4096 are the same.
#    SLOTS:  01-95  : standard courtesy tones
#            96     : remotemon
#            97     : remotetx
#            98     : cmdmode
#            99     : functcomplete

fail() {
    die_with_error "Courtesy tone: $1"
}

arg="${1:-}"
[[ ${#arg} -ge 4 ]] || fail "'$arg' is not <slot><type A, B or C><value>; nothing changed"
ct="${arg:0:2}"
type="${arg:2:1}"
value="${arg:3}"

if [[ "$ct" == "99" ]]; then
    tone=functcomplete
elif [[ "$ct" == "98" ]]; then
    tone=cmdmode
elif [[ "$ct" == "97" ]]; then
    tone=remotetx
elif [[ "$ct" == "96" ]]; then
    tone=remotemon
elif [[ "$ct" =~ ^[0-9]{2}$ ]] && ((10#$ct >= 1 && 10#$ct <= 95)); then
    # 10# forces base 10: bash reads 08 and 09 as invalid octal otherwise
    tone="ct${ct}"
else
    fail "slot '$ct' is not 01-99; nothing changed"
fi
grep -q "^${tone}=" "$RPTCONF" || fail "$tone is not in $RPTCONF; nothing changed"

case "$type" in
C)
    # Each tone: <Hz> <Hz> <ms> <amplitude>, the second frequency 0 for a
    # single tone.  Tones in a row are separated by D.
    stanzas=()
    IFS=D read -ra tones <<<"$value"
    [[ ${#tones[@]} -gt 0 ]] || fail "no tone given for slot $ct; nothing changed"
    for t in "${tones[@]}"; do
        IFS='A*' read -ra v <<<"$t"
        [[ ${#v[@]} -eq 4 ]] && [[ "${v[0]}${v[1]}${v[2]}${v[3]}" =~ ^[0-9]+$ ]] ||
            fail "tone '$t' is not <Hz>A<Hz>A<ms>A<amplitude>; slot $ct not changed"
        ((10#${v[0]} <= 4000 && 10#${v[1]} <= 4000)) ||
            fail "tone '$t' has a frequency over 4000 Hz; slot $ct not changed"
        ((10#${v[2]} >= 1 && 10#${v[2]} <= 5000)) ||
            fail "tone '$t' lasts ${v[2]} ms (1-5000); slot $ct not changed"
        ((10#${v[3]} >= 1 && 10#${v[3]} <= 32767)) ||
            fail "tone '$t' has amplitude ${v[3]} (1-32767); slot $ct not changed"
        stanzas+=("$((10#${v[0]})),$((10#${v[1]})),$((10#${v[2]})),$((10#${v[3]}))")
    done
    rewrite=$(printf '(%s)' "${stanzas[@]}")
    sed -i "s/^${tone}=.*$/${tone}=|t${rewrite}/" "$RPTCONF"
    ;;
B)
    mychar=$(grep "^${value} " "$CWCHARS" 2>/dev/null | head -1 | cut -d' ' -f2 || true)
    [[ -n "$mychar" ]] || fail "CW character code '$value' is not in $CWCHARS; slot $ct not changed"
    sed -i "s/^${tone}=.*$/${tone}=|m${mychar}/" "$RPTCONF"
    ;;
A)
    # vocabulary.txt holds absolute paths (e.g. /opt/app_rpt/sounds/_female/1.ulaw)
    myword=$(grep "^${value} " "$VOCAB" 2>/dev/null | head -1 | cut -d' ' -f2 || true)
    [[ -n "$myword" && -f "$myword" ]] ||
        fail "vocabulary code '$value' is not in $VOCAB or has no sound; slot $ct not changed"
    cp "$myword" "${SNDCST}/ct${ct}.ulaw"
    sed -i "s/^${tone}=.*$/${tone}=custom\/ct${ct}/" "$RPTCONF"
    ;;
*)
    fail "type '$type' is not A (word), B (CW character) or C (tones); nothing changed"
    ;;
esac

log "Courtesy tone $tone written ($type$value)"
# Reload first, then announce: a reload cuts off whatever app_rpt is playing,
# and app_rpt holds the announcement until the user unkeys.
reload_app_rpt
# "write C T <slot>" ("write C T fifty four"), built from the vocabulary,
# which also says which slot changed.
"$BINDIR/saymsg.sh" write C T "_male/$((10#$ct))"
exit 0
