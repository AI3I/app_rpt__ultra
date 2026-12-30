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

case "$1" in
lan)
    if [[ -z "${landevice:-}" ]]; then
        log_error "landevice not configured"
        asterisk -rx "rpt localplay $MYNODE rpt/program_error"
        exit 1
    fi
    asterisk -rx "rpt localplay $MYNODE rpt/lan_ip_address"
    ip=$(ip addr show "$landevice" 2>/dev/null | awk '/inet / {print $2}' | awk 'BEGIN { FS = "/"}  {print $1}')
    sleep 3
    if [[ -z "$ip" ]]; then
        asterisk -rx "rpt localplay $MYNODE rpt/empty"
        exit 0
    else
        "$BINDIR/speaktext.sh" "$ip"
        exit 0
    fi
    ;;
wlan)
    if [[ -z "${wlandevice:-}" ]]; then
        log_error "wlandevice not configured"
        asterisk -rx "rpt localplay $MYNODE rpt/program_error"
        exit 1
    fi
    # No "WLAN IP address" recording exists: "W" + "LAN IP address"
    asterisk -rx "rpt localplay $MYNODE _male/w"
    asterisk -rx "rpt localplay $MYNODE rpt/lan_ip_address"
    ip=$(ip addr show "$wlandevice" 2>/dev/null | awk '/inet / {print $2}' | awk 'BEGIN { FS = "/"}  {print $1}')
    sleep 3
    if [[ -z "$ip" ]]; then
        asterisk -rx "rpt localplay $MYNODE rpt/empty"
        exit 0
    else
        "$BINDIR/speaktext.sh" "$ip"
        exit 0
    fi
    ;;
vpn)
    if [[ -z "${vpndevice:-}" ]]; then
        log_error "vpndevice not configured"
        asterisk -rx "rpt localplay $MYNODE rpt/program_error"
        exit 1
    fi
    asterisk -rx "rpt localplay $MYNODE rpt/vpn_ip_address"
    ip=$(ip addr show "$vpndevice" 2>/dev/null | awk '/inet / {print $2}' | awk 'BEGIN { FS = "/"}  {print $1}')
    sleep 3
    if [[ -z "$ip" ]]; then
        asterisk -rx "rpt localplay $MYNODE rpt/empty"
        exit 0
    else
        "$BINDIR/speaktext.sh" "$ip"
        exit 0
    fi
    ;;
wan)
    ip=$(asl-node-lookup "$MYNODE" | tr -s ' ' | grep '^\ IP=' | cut -d'=' -f2)
    asterisk -rx "rpt localplay $MYNODE rpt/wan_ip_address"
    sleep 3
    if [[ -z "$ip" ]]; then
        asterisk -rx "rpt localplay $MYNODE rpt/empty"
        exit 0
    else
        "$BINDIR/speaktext.sh" "$ip"
        exit 0
    fi
    ;;
*)
    die_with_error "Invalid argument: $1"
    ;;
esac
