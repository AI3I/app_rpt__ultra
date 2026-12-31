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

#    PURPOSE:  Say a phrase built from tokens, so every readback (time, date,
#    version, mail, demonstration messages, autodial slots) is put together
#    the same way.  Each token, separated by spaces, is one of:
#
#      rpt/current_time   contains "/": a sound file under ${SOUNDS} (no .ulaw)
#      home  a_m          all lowercase: a word from ${SNDMALE}; a word that
#                         isn't there is spelled out instead (and logged)
#      W1AW  4125551212   anything else: spelled character by character
#                         (letters, digits, and . + - = @ # * as words)
#      ,                  a short pause
#      :version           the app_rpt__ultra version, e.g. "2 point 0 point 13"
#
#    e.g. "W1AW mobile" says "W 1 A W mobile".
#
#    USAGE:
#      saymsg.sh <token> ...             Say it on the node
#      saymsg.sh -f <file> <token> ...   Only build <file>.ulaw (no playback)

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail
set -f # tokens are text, never globs

SAYDIR="$BASEDIR/lib/say"

outfile=""
play=1
if [[ "${1:-}" == "-f" ]]; then
    outfile="${2:-}"
    [[ -n "$outfile" ]] || die "saymsg.sh -f needs a file name"
    play=0
    shift 2
fi
[[ $# -gt 0 ]] || die "Usage: saymsg.sh [-f <file>] <token> ..."

if [[ -z "$outfile" ]]; then
    mkdir -p "$SAYDIR"
    # Replies play asynchronously, so each gets its own file; old ones go.
    find "$SAYDIR" -maxdepth 1 -name 'say_*.ulaw' -mmin +10 -delete 2>/dev/null || true
    outfile="$SAYDIR/say_$$_$(date +%s%N)"
fi
out="$outfile.ulaw.tmp"
: >"$out"

add() { cat "$1" >>"$out" 2>/dev/null || true; }

spell() {
    local text="${1,,}" i c
    for ((i = 0; i < ${#text}; i++)); do
        c="${text:i:1}"
        case "$c" in
        [a-z]) add "$SOUNDS/letters/$c.ulaw" ;;
        [0-9]) add "$SOUNDS/digits/$c.ulaw" ;;
        .) add "$SNDMALE/point.ulaw" ;;
        +) add "$SNDMALE/plus.ulaw" ;;
        -) add "$SNDMALE/minus.ulaw" ;;
        =) add "$SNDMALE/equal.ulaw" ;;
        @) add "$SNDMALE/at.ulaw" ;;
        '#') add "$SNDMALE/pound.ulaw" ;;
        '*') add "$SNDMALE/star.ulaw" ;;
        esac
    done
}

for tok in $*; do
    case "$tok" in
    ,)
        add "$SNDFX/shortpause.ulaw"
        ;;
    :version)
        spell "$(tr -d '[:space:]' <"$BASEDIR/VERSION" 2>/dev/null || echo unknown)"
        ;;
    */*)
        if [[ -s "$SOUNDS/$tok.ulaw" ]]; then
            add "$SOUNDS/$tok.ulaw"
        else
            log_error "Sound $tok is missing or empty; it was left out of the announcement"
        fi
        ;;
    *)
        if [[ "$tok" =~ ^[a-z_]+$ ]] && [[ -s "$SNDMALE/$tok.ulaw" ]]; then
            add "$SNDMALE/$tok.ulaw"
        else
            [[ "$tok" =~ ^[a-z_]+$ ]] &&
                log "Word '$tok' is not in the _male vocabulary; spelled it out instead"
            spell "$tok"
        fi
        ;;
    esac
done

if [[ ! -s "$out" ]]; then
    rm -f "$out"
    die_with_error "Nothing to say for: $*"
fi
mv -f "$out" "$outfile.ulaw"
# *81 and *82 run this through sudo; keep what it makes usable by asterisk.
if [[ $EUID -eq 0 ]]; then
    chown asterisk:asterisk "$outfile.ulaw" 2>/dev/null || true
    [[ -d "$SAYDIR" ]] && chown asterisk:asterisk "$SAYDIR" 2>/dev/null || true
fi

# A build-only call (-f) leaves the file for the caller to play or keep.
[[ $play -eq 1 ]] && ast_play "$outfile"
exit 0
