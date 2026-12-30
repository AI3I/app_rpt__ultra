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

#    PURPOSE:  Remote base control, after the RC-850, for a Kenwood TM-V71A or
#    TM-D710G/GA on its own USB interface.  Rig control goes through 710.sh
#    (github.com/AI3I/Kenwood) on the radio's PC port; the radio's audio is a
#    separate private node (RBNODE) that the repeater links to.
#
#    USAGE:  remotebase.sh <digits>   (the digits after *B)
#      0            Read back the remote's setting
#      0<mem>       Read memory 000-999 (3 digits) without changing to it
#      1<freq>      Frequency: four MHz digits (padded with 0), then the
#                   rest: 0146520 = 146.520, 04460125 = 446.0125,
#                   1296100 = 1296.100 (23 cm, side B receive).  Same band
#                   only (use a memory to change bands); standard offset
#      2<mem>       Recall memory 0-999
#      29<mem>      Store the current setting in memory 000-999 (3 digits)
#      3<0|1|2>     Offset: simplex / minus / plus
#      40           Tone off
#      41<tone>     Tone (encode only)
#      42<tone>     CTCSS (encode and decode, tone squelch)
#                   <tone> is a 2-digit table ID (docs/TABLES.md, 12 = 100.0)
#                   or tenths of a hertz, 3-4 digits (1000 = 100.0, 885 = 88.5)
#      43<code>     DCS by its code, 3 digits: 43023
#      5<1|2|3>     Power: low / medium / high
#      6<1|2|A|B>   Side A or B (PTT and control follow)
#      7<1|2|0>     Link the remote's node transceive / monitor only; unlink
#      8<1|2|3>     Modulation: FM / NFM / AM
#      9<0|1>       Reverse off / on
#
#    Each change is read back: side, frequency, offset direction and amount,
#    tone, modulation (when not FM), reverse, power.

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail
shopt -s extglob

RBCTL="${RBCTL:-/usr/local/bin/710.sh}"
RBPORT="${RBPORT:-}"
RBAUTOOFFSET="${RBAUTOOFFSET:-1}"
STATE="$BASEDIR/lib/remotebase.state"
REPLY="$SNDCST/remotebase_reply"

# CTCSS tones by the radio's index (TM-V71/TM-D710 FO/ME field order)
TONES=(67 69.3 71.9 74.4 77 79.7 82.5 85.4 88.5 91.5 94.8 97.4 100 103.5 107.2
    110.9 114.8 118.8 123 127.3 131.8 136.5 141.3 146.2 151.4 156.7 162.2 167.9
    173.8 179.9 186.2 192.8 203.5 206.5 210.7 218.1 225.7 229.1 233.6 241.8
    250.3 254.1)
# DCS codes by the radio's index
DCS=(023 025 026 031 032 036 043 047 051 053 054 065 071 072 073 074 114 115
    116 122 125 131 132 134 143 145 152 155 156 162 165 172 174 205 212 223 225
    226 243 244 245 246 251 252 255 261 263 265 266 271 274 306 311 315 325 331
    332 343 346 351 356 364 365 371 411 412 413 423 431 432 445 446 452 454 455
    462 464 465 466 503 506 516 523 526 532 546 565 606 612 624 627 631 632 654
    662 664 703 712 723 731 732 734 743 754)

fail() {
    log_error "Remote base: $1"
    ast_play rpt/program_error
    exit 1
}

# Selected side: 0 (A) or 1 (B); RBSIDE until someone picks one with *B6.
side() {
    local s
    s=$(cat "$STATE" 2>/dev/null || echo "${RBSIDE:-A}")
    [[ "${s^^}" == "B" ]] && echo 1 || echo 0
}

# Send one CAT command through 710.sh and print the radio's answer (without
# the command echo).  710.py must be on the PATH 710.sh runs with.
cat_cmd() {
    local -a opts=()
    local ans dir
    # Runs in $(...): log and return 1, and let the caller sound the error
    if [[ ! -x "$RBCTL" ]]; then
        log_error "Remote base: rig control $RBCTL not found (set RBCTL in config.ini)"
        return 1
    fi
    dir=$(dirname "$(readlink -f "$RBCTL")")
    [[ -n "$RBPORT" ]] && opts+=(-p "$RBPORT")
    if ! ans=$(PATH="$dir:$PATH" "$RBCTL" "${opts[@]}" command "$1" 2>&1); then
        log_error "Remote base: radio did not answer '$1': ${ans//$'\n'/ }"
        return 1
    fi
    ans=$(tail -n 1 <<<"$ans")
    [[ "$ans" == "N" || "$ans" == "?" ]] && return 1
    echo "$ans"
}

# The 13 FO fields of what the side is on now (a memory is read from ME,
# so its settings can be copied to the VFO):
#   side freq step shift reverse tone ctcss dcs tone# ctcss# dcs# offset mode
read_vfo() {
    local s="$1" vm ch me
    vm=$(cat_cmd "VM $s") || fail "could not read side mode"
    if [[ "${vm#*,}" == "1" ]]; then
        ch=$(cat_cmd "MR $s") || fail "could not read memory channel"
        me=$(cat_cmd "ME ${ch#*,}") || fail "could not read memory ${ch#*,}"
        IFS=, read -ra M <<<"$me"
        echo "$s,${M[1]},${M[2]},${M[3]},${M[4]},${M[5]},${M[6]},${M[7]},${M[8]},${M[9]},${M[10]},${M[11]},${M[12]}"
    else
        cat_cmd "FO $s" || fail "could not read VFO"
    fi
}

# Load the side's current settings into F; read_vfo runs in a subshell, where
# fail() has already sounded the error, so only exit here.
load_vfo() {
    local out
    out=$(read_vfo "$1") || exit 1
    IFS=, read -ra F <<<"$out"
    ((${#F[@]} == 13)) || fail "unexpected VFO data '$out'"
}

# Put the side in VFO mode and write FO fields (array name given); fail if
# the radio refuses them (e.g. a frequency in another band).
write_vfo() {
    local -n f="$1"
    local ans
    cat_cmd "VM ${f[0]},0" >/dev/null || fail "could not select VFO"
    f[1]=$(printf '%010d' "$((10#${f[1]}))")
    f[11]=$(printf '%08d' "$((10#${f[11]}))")
    ans=$(cat_cmd "FO $(IFS=,; echo "${f[*]}")") || return 1
    IFS=, read -ra back <<<"$ans"
    [[ "$((10#${back[1]}))" == "$((10#${f[1]}))" ]]
}

# Standard repeater offset for a frequency in Hz: prints "<shift> <offset>"
# (shift 0 simplex, 1 plus, 2 minus), US band plan as the radio uses it.
band_offset() {
    local hz="$1" k=$(($1 / 1000))
    if ((k >= 144000 && k < 148000)); then
        if ((k >= 145100 && k < 145500)) || ((k >= 146600 && k < 147000)) || ((k >= 147600 && k < 148000)); then
            echo "2 600000"
        elif ((k >= 146000 && k < 146400)) || ((k >= 147000 && k < 147400)); then
            echo "1 600000"
        else
            echo "0 600000"
        fi
    elif ((k >= 222000 && k < 225000)); then
        ((k >= 223000)) && echo "2 1600000" || echo "0 1600000"
    elif ((k >= 420000 && k < 450000)); then
        if ((k >= 442000 && k < 445000)); then echo "1 5000000"
        elif ((k >= 447000)); then echo "2 5000000"
        else echo "0 5000000"; fi
    else
        echo "0 0"
    fi
    : "$hz"
}

# Radio index (00-41) of a tone given either as its 2-digit table ID
# (docs/TABLES.md) or as its frequency in tenths of a hertz, 3-4 digits
# (885 = 88.5, 1000 = 100.0).  The lowest tone is 670, so the two never
# overlap.
tone_index() {
    local want i
    if [[ "$1" =~ ^[0-9]{2}$ ]]; then
        ((10#$1 < ${#TONES[@]})) || fail "tone ID $1 is not in the table (00-$((${#TONES[@]} - 1)))"
        echo "$1"
        return
    fi
    [[ "$1" =~ ^[0-9]{3,4}$ ]] || fail "tone '$1' must be a 2-digit table ID or tenths of a hertz, e.g. 1000 for 100.0"
    want="$((10#$1 / 10))"
    ((10#$1 % 10)) && want="$want.$((10#$1 % 10))"
    for i in "${!TONES[@]}"; do
        [[ "${TONES[$i]}" == "$want" ]] && { printf '%02d' "$i"; return; }
    done
    fail "$want Hz is not a standard CTCSS tone"
}

# --- Speech ---------------------------------------------------------------
say_word() { cat "$SNDMALE/$1.ulaw" >>"$REPLY.ulaw" 2>/dev/null || true; }
say_chars() {
    local t="${1,,}" i c
    for ((i = 0; i < ${#t}; i++)); do
        c="${t:i:1}"
        case "$c" in
        [0-9]) cat "$SOUNDS/digits/$c.ulaw" >>"$REPLY.ulaw" 2>/dev/null || true ;;
        [a-z]) cat "$SOUNDS/letters/$c.ulaw" >>"$REPLY.ulaw" 2>/dev/null || true ;;
        .) say_word point ;;
        esac
    done
}

# Speak a frequency in Hz in MHz: 146520000 -> "1 4 6 point 5 2 0"
say_mhz() {
    local frac
    frac=$(printf '%04d' "$(((10#$1 % 1000000) / 100))")
    [[ "${frac:3:1}" == "0" ]] && frac="${frac:0:3}"
    say_chars "$((10#$1 / 1000000)).$frac"
}

# Speak an offset in Hz: under 1 MHz in kilohertz ("6 0 0 kilo hertz"),
# otherwise in megahertz ("5 mega hertz", "1 point 6 mega hertz").
say_offset() {
    local hz=$((10#$1)) mhz
    if ((hz < 1000000)); then
        say_chars "$((hz / 1000))"
        say_word kilo
    else
        mhz="$((hz / 1000000)).$(printf '%06d' "$((hz % 1000000))")"
        mhz="${mhz%%+(0)}"
        mhz="${mhz%.}"
        say_chars "$mhz"
        say_word mega
    fi
    say_word hertz
}

# Speak the settings in an FO/ME field array (name given): frequency,
# offset, tone, modulation, reverse.
say_settings() {
    local -n v="$1"
    say_mhz "${v[1]}"
    case "${v[3]}" in
    1) say_word plus; say_offset "${v[11]}" ;;
    2) say_word minus; say_offset "${v[11]}" ;;
    esac
    if [[ "${v[5]}" == "1" ]]; then
        say_word encode
        say_chars "${TONES[$((10#${v[8]}))]}"
    elif [[ "${v[6]}" == "1" ]]; then
        say_word encode
        say_word decode
        say_chars "${TONES[$((10#${v[9]}))]}"
    elif [[ "${v[7]}" == "1" ]]; then
        say_chars dcs
        say_chars "${DCS[$((10#${v[10]}))]}"
    fi
    case "${v[12]}" in
    1) say_chars nfm ;;
    2) say_chars am ;;
    esac
    [[ "${v[4]}" == "1" ]] && say_chars rev
    return 0
}

# "remote  side A  1 4 6 point 5 2 0  minus 6 0 0 kilo hertz
#  encode 1 0 0  power high"
readback() {
    local s pc
    s=$(side)
    load_vfo "$s"
    pc=$(cat_cmd "PC $s") || fail "could not read power"
    : >"$REPLY.ulaw"
    say_word remote
    say_word side
    [[ "$s" == "1" ]] && say_chars b || say_chars a
    say_settings F
    say_word power
    case "${pc#*,}" in
    0) say_word high ;;
    1) say_word moderate ;;
    2) say_word low ;;
    esac
    ast_play "$REPLY"
}

# "0 0 5  <name>  1 4 7 point 0 9 0  plus 6 0 0 kilo hertz  encode 1 0 0"
read_memory() {
    local ch="$1" me name
    me=$(cat_cmd "ME $ch") || fail "memory $ch is empty"
    IFS=, read -ra M <<<"$me"
    ((${#M[@]} >= 13)) || fail "unexpected memory data '$me'"
    name=$(cat_cmd "MN $ch" || true)
    name="${name#*,}"
    : >"$REPLY.ulaw"
    say_chars "$ch"
    [[ -n "${name// /}" ]] && say_chars "$name"
    say_settings M
    ast_play "$REPLY"
}

# --- Commands -------------------------------------------------------------
[[ "${1:-}" =~ ^[0-9][0-9AB]*$ ]] || fail "bad command '${1:-}'"
cmd="${1:0:1}"
arg="${1:1}"
s=$(side)

case "$cmd" in
0)
    if [[ -n "$arg" ]]; then
        [[ "$arg" =~ ^[0-9]{3}$ ]] || fail "memory to read '$arg' must be 3 digits"
        read_memory "$arg"
        exit 0
    fi
    ;;
1)
    # MHz is always four digits, padded with 0 below 1000 MHz, so the air
    # band, 2 m, 70 cm and 23 cm (side B receive) all read the same way
    [[ "$arg" =~ ^([0-9]{4})([0-9]{1,4})$ ]] || fail "frequency '$arg' needs 4 MHz digits (0146 for 146) and 1-4 more"
    frac="${BASH_REMATCH[2]}"
    while ((${#frac} < 6)); do frac+="0"; done
    hz=$((10#${BASH_REMATCH[1]} * 1000000 + 10#$frac))
    if ((hz % 5000 == 0)); then step=0
    elif ((hz % 6250 == 0)); then step=1
    else fail "frequency $hz Hz is on neither a 5 nor a 6.25 kHz step"; fi
    load_vfo "$s"
    F[1]=$hz
    F[2]=$step
    if [[ "$RBAUTOOFFSET" == "1" ]]; then
        read -r sh off <<<"$(band_offset "$hz")"
        F[3]=$sh
        F[11]=$off
    fi
    F[4]=0
    write_vfo F || fail "radio refused $hz Hz (another band? recall a memory to change bands)"
    log "Remote base: side $s frequency $hz Hz"
    ;;
2)
    if [[ "$arg" =~ ^9([0-9]{3})$ ]]; then
        # Store: what the side is on now, into memory ch.  Split TX frequency,
        # the unknown field and lockout are kept from the memory if it exists.
        ch="${BASH_REMATCH[1]}"
        load_vfo "$s"
        tail13=(0000000000 0 0)
        if old=$(cat_cmd "ME $ch"); then
            IFS=, read -ra O <<<"$old"
            ((${#O[@]} >= 16)) && tail13=("${O[13]}" "${O[14]}" "${O[15]}")
        fi
        rec="$ch,$(printf '%010d' "$((10#${F[1]}))"),$(IFS=,; echo "${F[*]:2:9}"),$(printf '%08d' "$((10#${F[11]}))"),${F[12]},$(IFS=,; echo "${tail13[*]}")"
        cat_cmd "ME $rec" >/dev/null || fail "radio refused to store memory $ch"
        log "Remote base: side $s stored in memory $ch"
        read_memory "$ch"
        exit 0
    fi
    [[ "$arg" =~ ^[0-9]{1,3}$ ]] || fail "memory '$arg' must be 0-999 (or 9 + 3 digits to store)"
    ch=$(printf '%03d' "$((10#$arg))")
    cat_cmd "ME $ch" >/dev/null || fail "memory $ch is empty"
    cat_cmd "VM $s,1" >/dev/null || fail "could not select memory mode"
    cat_cmd "MR $s,$ch" >/dev/null || fail "could not recall memory $ch"
    log "Remote base: side $s memory $ch"
    ;;
3)
    [[ "$arg" =~ ^[012]$ ]] || fail "offset must be 0 (simplex), 1 (minus) or 2 (plus)"
    load_vfo "$s"
    case "$arg" in 0) F[3]=0 ;; 1) F[3]=2 ;; 2) F[3]=1 ;; esac
    if [[ "$arg" != "0" ]] && ((10#${F[11]} == 0)); then
        read -r _ off <<<"$(band_offset "$((10#${F[1]}))")"
        ((off > 0)) || off=600000
        F[11]=$off
    fi
    write_vfo F || fail "radio refused the offset"
    log "Remote base: side $s offset ${arg}"
    ;;
4)
    load_vfo "$s"
    [[ "$arg" =~ ^([0-3])([0-9]*)$ ]] || fail "tone must be 0 (off), 1<tone>, 2<tone> or 3<DCS code>"
    kind="${BASH_REMATCH[1]}"
    val="${BASH_REMATCH[2]}"
    F[5]=0 F[6]=0 F[7]=0
    case "$kind" in
    0)
        [[ -z "$val" ]] || fail "tone off takes no digits"
        ;;
    1)
        idx=$(tone_index "$val") || exit 1
        F[5]=1 F[8]=$idx
        ;;
    2)
        idx=$(tone_index "$val") || exit 1
        F[6]=1 F[9]=$idx
        ;;
    3)
        [[ "$val" =~ ^[0-7]{3}$ ]] || fail "DCS code '$val' must be 3 octal digits, e.g. 023"
        idx=""
        for i in "${!DCS[@]}"; do [[ "${DCS[$i]}" == "$val" ]] && idx=$i; done
        [[ -n "$idx" ]] || fail "$val is not a standard DCS code"
        F[7]=1 F[10]=$(printf '%03d' "$idx")
        ;;
    esac
    write_vfo F || fail "radio refused the tone setting"
    log "Remote base: side $s tone mode $kind ${val:-off}"
    ;;
5)
    case "$arg" in 1) p=2 ;; 2) p=1 ;; 3) p=0 ;; *) fail "power must be 1 (low), 2 (medium) or 3 (high)" ;; esac
    cat_cmd "PC $s,$p" >/dev/null || fail "radio refused the power level"
    log "Remote base: side $s power $arg"
    ;;
6)
    case "$arg" in 1 | A) s=0 ;; 2 | B) s=1 ;; *) fail "side must be 1 or A, 2 or B" ;; esac
    cat_cmd "BC $s,$s" >/dev/null || fail "radio refused PTT/control on side $s"
    [[ "$s" == "1" ]] && echo B >"$STATE" || echo A >"$STATE"
    log "Remote base: side $(cat "$STATE") selected"
    ;;
7)
    [[ "${RBNODE:-}" =~ ^[0-9]+$ ]] || fail "RBNODE (the remote radio's node) is not set in config.ini"
    case "$arg" in 1) op=3 ;; 2) op=2 ;; 0) op=1 ;; *) fail "link must be 1 (transceive), 2 (monitor) or 0 (unlink)" ;; esac
    ast_cmd "rpt cmd $MYNODE ilink $op $RBNODE"
    log "Remote base: ilink $op $RBNODE"
    # app_rpt announces the connect/disconnect itself
    exit 0
    ;;
8)
    case "$arg" in 1) m=0 ;; 2) m=1 ;; 3) m=2 ;; *) fail "modulation must be 1 (FM), 2 (NFM) or 3 (AM)" ;; esac
    load_vfo "$s"
    F[12]=$m
    write_vfo F || fail "radio refused the modulation (AM is for the air band)"
    log "Remote base: side $s modulation $arg"
    ;;
9)
    [[ "$arg" =~ ^[01]$ ]] || fail "reverse must be 0 (off) or 1 (on)"
    load_vfo "$s"
    F[4]=$arg
    write_vfo F || fail "radio refused reverse"
    log "Remote base: side $s reverse $arg"
    ;;
*)
    fail "unknown command $cmd"
    ;;
esac

readback
exit 0
