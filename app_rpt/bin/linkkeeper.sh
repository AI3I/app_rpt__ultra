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

# ==============================================================================
#    linkkeeper.sh - Drop outside links, keep our own
# ==============================================================================
#
#    Disconnects every system linked directly to this node that isn't ours,
#    EchoLink stations and permanent links included (*64).  app_rpt has no
#    function for this.
#
#    Ours are:
#      On a hub    The child nodes it keeps settings for ($BACKUPDIR/<node>)
#      On a child  Its hub, and the nodes in [nodes] in rpt.conf
#
#    USAGE:
#      linkkeeper.sh outside     Disconnect the outside links
#      linkkeeper.sh list        Show the links, and which are ours

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

ours() {
    local d
    if [[ "${FETCHLOCAL:-0}" == "1" ]]; then
        tr -dc '0-9\n' <<<"${FETCHPOINT%%.*}"
        awk '/^\[/ { n = /^\[nodes\]/ } n && /^[0-9]+[[:space:]]*=/ { sub(/[^0-9].*/, ""); print }' "$RPTCONF"
    else
        for d in "$BACKUPDIR"/*/; do
            d=$(basename "$d")
            if [[ "$d" =~ ^[0-9]+$ ]]; then echo "$d"; fi
        done
    fi
}

# RPT_ALINKS=2,508261TU,3009999TK: a count, then each node with its mode and
# whether it's keyed.  Listeners without a node number aren't links.
links() {
    asterisk -rx "rpt show variables $MYNODE" |
        sed -nE 's/^[[:space:]]*RPT_ALINKS=//p' | tr -d '\r' | tr ',' '\n' | sed -nE 's/^([0-9]+)[A-Z]+$/\1/p'
}

action="${1:-}"
[[ "$action" == "outside" || "$action" == "list" ]] || die "Usage: linkkeeper.sh {outside|list}"

mine=$(ours)
# Without the list, our own nodes would be dropped too
[[ -n "$mine" ]] || die_with_error "No list of our own nodes; nothing disconnected"
linked=$(links) || die_with_error "Can't read the links of $MYNODE; nothing disconnected"

for node in $linked; do
    if grep -qx "$node" <<<"$mine"; then
        [[ "$action" == "outside" ]] || echo "$node ours"
    elif [[ "$action" == "list" ]]; then
        echo "$node outside"
    else
        # 11 also ends permanent links; 1 leaves them
        asterisk -rx "rpt cmd $MYNODE ilink 11 $node" &>/dev/null || log_error "Could not disconnect $node"
        log "Outside link disconnected: $node"
    fi
done
exit 0
