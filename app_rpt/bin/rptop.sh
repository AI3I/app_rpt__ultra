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

#    PURPOSE:  Run a control operator command (*C...) on this node from a root
#    shell or, as "!rptop", from the Asterisk CLI.  "rpt fun" obeys the login
#    lock; this doesn't need a login.  Only root can run it, so it is out of
#    reach of Allmon3 and linked nodes.
#
#    USAGE:  rptop                 List the commands
#            rptop <digits>        Run one, with or without the *C: rptop 6144
#            rptop -n <digits>     Show what it would run, without running it
#
#    The command is looked up in rpt.conf the way app_rpt does it, so whatever
#    is there is what runs.

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

fail() {
    echo "rptop: $1" >&2
    exit 1
}

[[ $EUID -eq 0 ]] || fail "only root can use this"

# The value of a setting in the node's stanza
node_setting() {
    awk -v want="$1" -v head="[$MYNODE]" '
        /^\[/ { on = index($0, head) == 1; next }
        on && match($0, "^" want "[ \t]*=") { v = substr($0, RLENGTH + 1); sub(/;.*/, "", v); gsub(/^[ \t]+|[ \t]+$/, "", v); print v; exit }
    ' "$RPTCONF"
}

# <digits><tab><action><tab><comment> of the C commands: the locked ones first,
# as app_rpt does for somebody logged in
commands() {
    local stanza
    for stanza in functions-control "$(node_setting functions)"; do
        awk -v head="[${stanza:-functions}]" '
            /^\[/ { on = index($0, head) == 1; next }
            on && match($0, /^C[0-9A-D]+[ \t]*=/) {
                name = substr($0, 1, RLENGTH - 1); value = substr($0, RLENGTH + 1); note = ""
                if (i = index(value, ";")) { note = substr(value, i + 1); value = substr(value, 1, i - 1) }
                gsub(/[ \t]+$/, "", name); gsub(/^[ \t]+|[ \t]+$/, "", value); gsub(/^[ \t]+|[ \t]+$/, "", note)
                if (value !~ /^auth/) print name "\t" value "\t" note
            }' "$RPTCONF"
    done
}

dry=0
if [[ "${1:-}" == "-n" ]]; then
    dry=1
    shift
fi
if [[ $# -eq 0 ]]; then
    echo "Control operator commands on node $MYNODE (rptop <digits>, plus the digits the command needs):"
    commands | awk -F'\t' '!seen[$1]++ { printf "  %-7s %s\n", substr($1, 2), $3 }'
    exit 0
fi
[[ $# -eq 1 ]] || fail "give the digits as one word, such as: rptop 6144"

digits="${1^^}"
digits="${digits%#}"
[[ "$digits" != \** || "$digits" == \*C* ]] || fail "$digits is not a *C command. Use: asterisk -rx \"rpt fun $MYNODE $digits\""
digits="${digits#\*}"
digits="C${digits#C}"
[[ "$digits" =~ ^C[0-9A-D]+$ ]] || fail "'$1' has something other than the keys 0-9 and A-D"

name="" action="" note=""
while IFS=$'\t' read -r name action note; do
    [[ "$digits" != "$name"* ]] || break
    name=""
done < <(commands)
[[ -n "$name" ]] || fail "no command *$digits on node $MYNODE (rptop alone lists them)"
rest="${digits#"$name"}"

# Say what is about to run; with -n, stop there
ran() {
    echo "Node $MYNODE: *$name${rest:+ $rest}${note:+, $note}"
    if [[ $dry -eq 1 ]]; then
        echo "  would run: $1"
        exit 0
    fi
    log "rptop: *$digits run by ${SUDO_USER:-root}"
}

# As app_rpt and Asterisk would: Asterisk's user, no terminal
run_script() {
    local rc=0
    ran "$1"
    cd /
    sudo -u asterisk bash -c "$1" </dev/null || rc=$?
    [[ $rc -eq 0 ]] || fail "it didn't work (exit $rc); see $LOG_FILE"
}

kind="${action%%,*}"
param=""
[[ "$action" != *,* ]] || param="${action#*,}"
case "$kind" in
cmd)
    [[ -z "$rest" ]] || fail "*$name takes no more digits, but got $rest"
    run_script "$param"
    ;;
autopatchup)
    context=$(sed -nE 's/.*(^|,)context=([^,]+).*/\2/p' <<<"$param")
    [[ -n "$context" ]] || fail "*$name has no context in $RPTCONF"
    [[ -n "$rest" ]] || fail "*$name needs more digits"
    # The extension's steps, from the running dialplan.  These menus only run a
    # script, which is run here directly: starting a call from the command line
    # needs an Asterisk module these nodes don't load.
    steps=$(asterisk -rx "dialplan show $rest@$context" | sed -nE 's/^.*[[:space:]][0-9]+\. ([A-Za-z]+\(.*\))[[:space:]]+\[[^]]*\][[:space:]]*$/\1/p')
    [[ -n "$steps" ]] || fail "*$name doesn't take $rest: wrong number of digits?"
    ! grep -qvE '^(NoOp|System|Hangup)\(' <<<"$steps" || fail "[$context] does more than run a script, so it only works from the radio"
    script=$(sed -nE 's/^System\((.*)\)$/\1/p' <<<"$steps")
    [[ -n "$script" && "$script" != *$'\n'* ]] || fail "[$context] doesn't run exactly one script"
    script="${script//'${EXTEN}'/$rest}"
    [[ "$script" != *'${'* ]] || fail "[$context] uses something only a call has: $script"
    run_script "$script"
    ;;
*)
    ran "rpt cmd $MYNODE $kind ${param:-0} ${rest:-0}"
    asterisk -rx "rpt cmd $MYNODE $kind ${param:-0} ${rest:-0}"
    ;;
esac
