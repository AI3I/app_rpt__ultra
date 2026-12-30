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

set -euo pipefail
source "%%BASEDIR%%/bin/common.sh"

case "$1" in
restart) # Restart Asterisk
    sleep 2
    asterisk -rx "rpt localplay $MYNODE rpt/stop_and_start_controller"
    wait_quiet
    systemctl restart asterisk
    ;;
reload) # Reload Asterisk
    sleep 2
    asterisk -rx "rpt localplay $MYNODE rpt/controller_calibrate"
    wait_quiet
    asterisk -rx "module reload"
    sleep 2
    "$BINDIR/statekeeper.sh" reassert || true
    ;;
start) # Start Asterisk
    systemctl start asterisk
    ;;
stop) # Stop Asterisk
    sleep 2
    asterisk -rx "rpt localplay $MYNODE rpt/stop_controller"
    wait_quiet
    systemctl stop asterisk
    ;;
*) # Error
    asterisk -rx "rpt localplay $MYNODE rpt/program_error"
    exit 1
    ;;
esac
