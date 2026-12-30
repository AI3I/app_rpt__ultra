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

#    PURPOSE:  Signal report test (*59).  Arms app_rpt's "parrot once"
#    (cop,55), so the rest of the transmission that carries *59 is recorded
#    and played back after the user unkeys.  With SIGREPORT_RSSI set, it also
#    samples the receiver's RSSI voltage while the user is still talking,
#    converts it to dBm with the two-point calibration in SIGREPORT_CAL, and
#    after the playback reads it out in S-units ("S 9 plus 20 D B").
#
#    SIGREPORT_RSSI selects how the RSSI is read:
#      (empty)   no reading, recording and playback only
#      ads1115   an ADS1115 ADC on I2C (i2c-tools; asterisk in group i2c),
#                SIGREPORT_ADC="<bus> <address> <channel 0-3>"; the volts it
#                measures are multiplied by SIGREPORT_DIVIDER to undo an
#                input divider, giving the receiver's own RSSI volts
#      <command> any command that prints the RSSI volts
#    SIGREPORT_CAL="<volts>:<dBm> <volts>:<dBm>" maps volts to dBm, measured
#    on the station with a signal generator (nominally 0.5:-120 3.5:-40 for
#    an MTR2000).  SIGREPORT_S9 is the dBm read as S9 (-93 above 30 MHz,
#    -73 below; 6 dB per S-unit).
#
#    USAGE:
#      sigreport.sh            Arm the test (the *59 command)
#      sigreport.sh read       Print one reading: volts, dBm and S-units

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

SIGREPORT_RSSI="${SIGREPORT_RSSI:-}"
SIGREPORT_ADC="${SIGREPORT_ADC:-1 0x48 0}"
SIGREPORT_DIVIDER="${SIGREPORT_DIVIDER:-1}"
SIGREPORT_CAL="${SIGREPORT_CAL:-0.5:-120 3.5:-40}"
SIGREPORT_S9="${SIGREPORT_S9:--93}"
SIGREPORT_PARROTDELAY="${SIGREPORT_PARROTDELAY:-1}"

# One RSSI reading in volts at the receiver.
read_volts() {
    case "$SIGREPORT_RSSI" in
    ads1115)
        local bus addr ch hi out raw
        read -r bus addr ch <<<"$SIGREPORT_ADC"
        # Single-shot, AINn against ground, +/-4.096 V full scale, 128 SPS
        hi=$(printf '0x%02X' $((0x83 | ((4 + ch) << 4))))
        i2ctransfer -y "$bus" "w3@$addr" 0x01 "$hi" 0x83 || return 1
        sleep 0.02
        out=$(i2ctransfer -y "$bus" "w1@$addr" 0x00 "r2@$addr") || return 1
        read -r msb lsb <<<"$out"
        raw=$(((msb << 8) | lsb))
        ((raw > 32767)) && raw=$((raw - 65536))
        awk -v r="$raw" -v d="$SIGREPORT_DIVIDER" 'BEGIN { printf "%.4f\n", r * 4.096 / 32768 * d }'
        ;;
    *) eval "$SIGREPORT_RSSI" ;;
    esac
}

# Volts to dBm, along the line through the two calibration points.
to_dbm() {
    awk -v v="$1" -v cal="$SIGREPORT_CAL" 'BEGIN {
        split(cal, p, " "); split(p[1], a, ":"); split(p[2], b, ":")
        printf "%.0f\n", a[2] + (v - a[1]) * (b[2] - a[2]) / (b[1] - a[1]) }'
}

# dBm to what an S-meter shows: S0-S9, then S9 plus 10, 20, ... dB.
s_units() {
    local dbm="$1" over s
    over=$((dbm - SIGREPORT_S9))
    if ((over >= 5)); then
        echo "S 9 plus _male/$(((over + 5) / 10 * 10)) D B"
    else
        s=$((9 + (over - 3) / 6))
        ((over > -3)) && s=9
        ((s < 0)) && s=0
        echo "S $s"
    fi
}

keyed() {
    asterisk -rx "rpt show variables $MYNODE" 2>/dev/null | grep -q "^ *RPT_RXKEYED=1"
}

if [[ "${1:-}" == "read" ]]; then
    [[ -n "$SIGREPORT_RSSI" ]] || die "SIGREPORT_RSSI is not set in config.ini; no RSSI to read"
    v=$(read_volts) || die "RSSI could not be read ($SIGREPORT_RSSI)"
    d=$(to_dbm "$v")
    echo "$v V, $d dBm, $(s_units "$d" | sed 's|_male/||')"
    exit 0
fi

ast_cmd "rpt cmd $MYNODE cop 55 0" >/dev/null || die_with_error "Signal report: app_rpt refused parrot once"
[[ -n "$SIGREPORT_RSSI" ]] || exit 0

# Sample in the background so app_rpt gets its command back at once.
(
    sleep 1 # past the end of the DTMF
    sum=0 n=0 start=$SECONDS
    while keyed && ((SECONDS - start < 60)); do
        if v=$(read_volts 2>/dev/null) && [[ "$v" =~ ^-?[0-9.]+$ ]]; then
            sum=$(awk -v s="$sum" -v v="$v" 'BEGIN { print s + v }')
            n=$((n + 1))
        fi
        sleep 0.5
    done
    talked=$((SECONDS - start + 1))
    if ((n == 0)); then
        log_error "Signal report: no RSSI reading while keyed ($SIGREPORT_RSSI); playback only"
        exit 0
    fi
    v=$(awk -v s="$sum" -v n="$n" 'BEGIN { printf "%.4f\n", s / n }')
    d=$(to_dbm "$v")
    log "Signal report: $d dBm ($v V, $n samples)"
    # After the playback: app_rpt waits, then plays as long as was recorded.
    sleep $((SIGREPORT_PARROTDELAY + talked + 1))
    "$BINDIR/saymsg.sh" $(s_units "$d")
) </dev/null >/dev/null 2>&1 &
exit 0
