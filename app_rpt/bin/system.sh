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

# systemd stops Asterisk itself on the way down.  Stopping it here first would
# end this script too, before it got to the reboot: app_rpt runs it as part of
# the Asterisk service.
case "${1:-}" in
reboot) # Reboot System
    sleep 2
    asterisk -rx "rpt localplay $MYNODE rpt/stop_and_start_system"
    wait_quiet
    systemctl reboot
    exit 0
    ;;
halt) # Halt System
    sleep 2
    asterisk -rx "rpt localplay $MYNODE rpt/stop_system"
    wait_quiet
    systemctl poweroff
    exit 0
    ;;
*) # Error
    asterisk -rx "rpt localplay $MYNODE rpt/program_error"
    exit 1
    ;;
esac
