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

#    PURPOSE:  Allow changing courtesy tones from table of courtesy tones
#    defined in rpt.conf (template: 00-99) and announce change locally.
#    app_rpt is reloaded before the announcement, since a reload cuts off
#    whatever it is playing.

case "$1" in
linkunkeyct)
    sed -i "s/^linkunkeyct=ct.*$/linkunkeyct=ct${2}/g" "$RPTCONF"
    reload_app_rpt
    "${BINDIR}/saymsg.sh" LUCT "_male/$((10#${2}))"
    ;;
remotect)
    sed -i "s/^remotect=ct.*$/remotect=ct${2}/g" "$RPTCONF"
    reload_app_rpt
    "${BINDIR}/saymsg.sh" RMCT "_male/$((10#${2}))"
    ;;
unlinkedct)
    sed -i "s/^unlinkedct=ct.*$/unlinkedct=ct${2}/g" "$RPTCONF"
    reload_app_rpt
    "${BINDIR}/saymsg.sh" ULCT "_male/$((10#${2}))"
    ;;
*) # Error
    asterisk -rx "rpt localplay $MYNODE rpt/program_error"
    exit 1
    ;;
esac
