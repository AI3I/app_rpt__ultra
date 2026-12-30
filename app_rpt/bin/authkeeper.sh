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

#    PURPOSE:  Keep the control operator commands behind a one-time password
#    (app_rpt's TOTP authentication: an authenticator app's 6-digit code).
#    Off until "enable".  While it's on, the [functions] commands that start
#    with one of the AUTHLOCK prefixes (config.ini) only work after *CA + user
#    ID + code, until *CD, AUTHTIMEOUT seconds without a command, or a reload
#    of app_rpt (every mode change makes one).
#
#    The locked lines are commented out where they are (";auth; ") and copied
#    to a generated [functions-control], so "disable" puts rpt.conf back
#    exactly.
#
#    The scheduler, startup_macro, litzcmd and the inactivity macros dial the
#    same commands but can't log in.  The locked ones they use get a macro-only
#    twin with an M in front (MC901=... for C901), run from schedule entries and
#    macros ending in M (9001M).  There is no M on a keypad, and *50 only takes
#    digits, so nobody can call them on the air.  *50 macros keep the normal
#    commands, so they need a login for the locked ones.
#
#    USAGE (as root, except say):
#      authkeeper.sh adduser <4-digit ID> [callsign]
#                                           Add a user; shows the secret and QR code once.
#                                           The callsign is for the command log (auditkeeper.sh)
#      authkeeper.sh setuser <4-digit ID> <callsign>
#                                           The same with the secret from standard input,
#                                           replacing the user's old one (accountkeeper.sh)
#      authkeeper.sh deluser <4-digit ID>
#      authkeeper.sh reload                 Reload app_rpt after the users file was replaced
#      authkeeper.sh enable | disable       Lock or unlock the commands
#      authkeeper.sh apply                  Rewrite rpt.conf for the current setting,
#                                           without a reload (configkeeper.sh, after
#                                           replacing rpt.conf)
#      authkeeper.sh status                 Show the setting, users, locked commands and session
#      authkeeper.sh say                    Say whether someone is logged in (*CC)

set -euo pipefail
source "%%BASEDIR%%/bin/common.sh"

AUTHLOCK="${AUTHLOCK:-C0 C1 C2 C3 C4 C5 C6 C7 C8 C9}"
AUTHTIMEOUT="${AUTHTIMEOUT:-300}"
USERS=/etc/asterisk/rpt_auth.conf
# Not in config.ini, which a hub may replace
FLAG="${BASEDIR}/lib/auth_enabled_${MYNODE}"

usage() { die "Usage: authkeeper.sh adduser <ID> [callsign] | deluser <ID> | enable | disable | apply | status | say"; }
need_root() { [[ $EUID -eq 0 ]] || die "authkeeper.sh $1 must be run as root"; }

user_ids() {
    awk '/^\[/ { on = /^\[users\]/; next }
        on && /^[0-9][0-9][0-9][0-9][ \t]*=/ { print substr($0, 1, 4) }' "$USERS" 2>/dev/null || true
}

# Replace file $1 with stdin, keeping its owner and mode; never with nothing
rewrite() {
    local tmp
    tmp=$(mktemp) # mode 600
    cat >"$tmp"
    if [[ ! -s "$tmp" ]]; then
        rm -f "$tmp"
        die "Could not rewrite $1; it was left as it was"
    fi
    cat "$tmp" >"$1"
    rm -f "$tmp"
}

# rpt.conf as it is without the lock
unlocked() {
    awk '
        /^\[/ { off = /^\[functions-control\]/ }
        (off && NF) || /; set by authkeeper\.sh$/ { next }
        { sub(/^;auth; /, ""); print }' "$RPTCONF"
}

# Write rpt.conf for the current setting
apply() {
    local plain
    plain=$(unlocked && echo .) # keeps trailing blank lines
    plain="${plain%.}"
    if [[ ! -e "$FLAG" ]]; then
        printf '%s' "$plain" | rewrite "$RPTCONF"
        return 0
    fi
    printf '%s' "$plain" | awk -v lock="$AUTHLOCK" -v node="$MYNODE" -v users="$USERS" -v timeout="$AUTHTIMEOUT" '
        function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
        function key(s) { return trim(substr(s, 1, index(s, "=") - 1)) }
        function val(s) { s = substr(s, index(s, "=") + 1); sub(/[ \t]*;.*/, "", s); return trim(s) }
        # Macro text $1 with every locked command changed to its macro-only
        # twin, and macros that use one written out in place of *50<macro>#
        function private(text, depth,    out, i, cmd, m) {
            out = ""
            while ((i = index(text, "*")) > 0) {
                out = out substr(text, 1, i - 1)
                text = substr(text, i + 1)
                match(text, /^[0-9A-D]*/)
                cmd = substr(text, 1, RLENGTH)
                text = substr(text, RLENGTH + 1)
                sub(/^#/, "", text) # may be missing after the last one
                if (cmd in locked) { need[cmd] = 1; out = out "*M" cmd "#" }
                else if (cmd ~ /^50[0-9]+$/ && (substr(cmd, 3) in macro) && depth < 5) {
                    m = private(macro[substr(cmd, 3)], depth + 1)
                    out = out (m ~ /\*M/ ? m : "*" cmd "#")
                } else out = out "*" cmd "#"
            }
            return out text
        }
        # Lines to add at the end of the section just finished
        function finish(    i, k) {
            if (in_fn) {
                for (i = 1; i <= nlocked; i++)
                    if (order[i] in need) print "M" order[i] "=" locked[order[i]] " " mark
                print "[functions-control]"
                print "; Written by authkeeper.sh from the ;auth; lines in [functions]; edit those instead"
                for (i = 1; i <= nlocked; i++) print lockedline[order[i]]
            }
            if (in_macro) for (k in schedmacro) print k "M=" schedmacro[k] " " mark
            in_fn = in_macro = in_sched = 0
        }
        { line[NR] = $0 }
        END {
            mark = "; set by authkeeper.sh"
            n = split(lock, prefix, " ")
            fn = "functions"; mac = "macro"; sched = "scheduler"
            for (i = 1; i <= NR; i++) {
                s = line[i]
                if (s ~ /^\[/) { sect = substr(s, 2, index(s, "]") - 2); continue }
                if (sect == node && s ~ /^functions[ \t]*=/) fn = val(s)
                if (sect == node && s ~ /^macro[ \t]*=/) mac = val(s)
                if (sect == node && s ~ /^scheduler[ \t]*=/) sched = val(s)
            }
            for (i = 1; i <= NR; i++) {
                s = line[i]
                if (s ~ /^\[/) { sect = substr(s, 2, index(s, "]") - 2); continue }
                if (s !~ /^[0-9A-D]+[ \t]*=/) continue
                k = key(s)
                if (sect == mac && !(k in macro)) macro[k] = val(s)
                if (sect == fn) for (j = 1; j <= n; j++)
                    if (index(k, prefix[j]) == 1 && !(k in locked)) {
                        locked[k] = val(s); lockedline[k] = s; order[++nlocked] = k
                        islocked[i] = 1
                    }
            }
            # What app_rpt runs by itself
            sect = ""
            for (i = 1; i <= NR; i++) {
                s = line[i]
                if (s ~ /^\[/) { sect = substr(s, 2, index(s, "]") - 2); continue }
                if (sect == node && s ~ /^(startup_macro|litzcmd|lnkactmacro|rptinactmacro)[ \t]*=/) {
                    p = private(val(s), 0)
                    if (p ~ /\*M/) repl[i] = key(s) "=" p " " mark
                }
                if (sect == sched && s ~ /^[0-9]+[ \t]*=/ && (key(s) in macro)) {
                    p = private(macro[key(s)], 0)
                    if (p ~ /\*M/) { schedmacro[key(s)] = p; repl[i] = key(s) "M=" val(s) " " mark }
                }
            }
            for (i = 1; i <= NR; i++) {
                s = line[i]
                if (s ~ /^\[/) {
                    finish()
                    sect = substr(s, 2, index(s, "]") - 2)
                    in_fn = (sect == fn); in_macro = (sect == mac)
                    print s
                    if (sect == node) {
                        print "auth_users=" users " " mark
                        print "auth_timeout=" timeout " " mark
                    }
                } else if (islocked[i]) print ";auth; " s
                else if (i in repl) { print ";auth; " s; print repl[i] }
                else print s
            }
            finish()
        }' | rewrite "$RPTCONF"
}

# Not while statekeeper.sh is writing rpt.conf
apply_locked() {
    local lock="${BASEDIR}/lib/statekeeper.lock"
    [[ -e "$lock" ]] || { touch "$lock" && chmod 666 "$lock"; } 2>/dev/null || true
    (
        flock -w 120 9 || die "a mode change is still running; rpt.conf not changed"
        apply
    ) 9<"$lock"
}

case "${1:-}" in
reload)
    need_root reload
    if [[ -e "$FLAG" ]]; then reload_app_rpt; fi
    ;;
setuser)
    need_root setuser
    id="${2:-}" name="${3:-}"
    [[ "$id" =~ ^[0-9]{4}$ && "$name" =~ ^[A-Za-z0-9/-]+$ ]] || die "Usage: authkeeper.sh setuser <ID> <callsign> (secret on standard input)"
    read -r secret
    [[ "$secret" =~ ^[A-Z2-7]{16,64}$ ]] || die "That isn't a usable secret"
    [[ -f "$USERS" ]] || printf '[users]\n' | install -m 640 /dev/stdin "$USERS"
    chown root:asterisk "$USERS"
    chmod 640 "$USERS"
    grep -q '^\[users\]' "$USERS" || printf '\n[users]\n' >>"$USERS"
    # Not with -v: other users can see a command's arguments
    SECRET="$secret" awk -v id="$id" -v name="${name^^}" '
        /^\[/ { on = /^\[users\]/ }
        on && $0 ~ "^" id "[ \t]*=" { next }
        { print }
        /^\[users\]/ && !done { print id " = " ENVIRON["SECRET"] ", functions-control ; " name; done = 1 }' "$USERS" | rewrite "$USERS"
    if [[ -e "$FLAG" ]]; then reload_app_rpt; fi
    log "Control operator $id set up"
    ;;
adduser)
    need_root adduser
    id="${2:-}"
    [[ "$id" =~ ^[0-9]{4}$ ]] || die "The user ID must be 4 digits"
    name="${3:-}"
    [[ "$name" =~ ^[A-Za-z0-9/-]*$ ]] || die "The callsign may only have letters, digits, / and -"
    grep -qx "$id" <<<"$(user_ids)" && die "User $id already exists (deluser first, to give it a new secret)"
    secret=$(head -c 20 /dev/urandom | base32)
    [[ -f "$USERS" ]] || printf '[users]\n' | install -m 640 /dev/stdin "$USERS"
    # Before the secret goes in: only root and Asterisk may read it
    chown root:asterisk "$USERS"
    chmod 640 "$USERS"
    grep -q '^\[users\]' "$USERS" || printf '\n[users]\n' >>"$USERS"
    awk -v line="$id = $secret, functions-control${name:+ ; ${name^^}}" '
        { print }
        /^\[users\]/ && !done { print line; done = 1 }' "$USERS" | rewrite "$USERS"
    [[ -e "$FLAG" ]] && reload_app_rpt
    log "Control operator $id added"
    echo "User $id added.  Add this to an authenticator app now; it isn't shown again:"
    echo
    if command -v qrencode &>/dev/null; then
        printf 'otpauth://totp/%s:%s?secret=%s&issuer=%s&algorithm=SHA1&digits=6&period=30' \
            "Node%20$MYNODE" "$id" "$secret" "Node%20$MYNODE" | qrencode -t ANSIUTF8
    else
        echo "  (install qrencode to get a QR code here)"
    fi
    echo "  Key: $secret   (time-based, 6 digits, 30 seconds, SHA-1)"
    echo
    echo "To log in: *CA$id + the 6-digit code"
    [[ -e "$FLAG" ]] || echo "Nothing is locked yet: run 'authkeeper.sh enable' when the app is set up"
    ;;
deluser)
    need_root deluser
    id="${2:-}"
    ids=$(user_ids)
    [[ "$id" =~ ^[0-9]{4}$ ]] && grep -qx "$id" <<<"$ids" || die "No user '$id'"
    [[ ! -e "$FLAG" || $(wc -l <<<"$ids") -gt 1 ]] ||
        die "$id is the only user, so the locked commands couldn't be used; run 'authkeeper.sh disable' first"
    awk -v id="$id" '
        /^\[/ { on = /^\[users\]/ }
        on && $0 ~ "^" id "[ \t]*=" { next }
        { print }' "$USERS" | rewrite "$USERS"
    [[ -e "$FLAG" ]] && reload_app_rpt
    log "Control operator $id removed"
    echo "User $id removed"
    ;;
enable)
    need_root enable
    asterisk -rx "rpt auth show $MYNODE" 2>/dev/null | grep -q ' auth: ' || die "This app_rpt has no TOTP authentication"
    [[ -n "$(user_ids)" ]] || die "No users yet; run 'authkeeper.sh adduser <4-digit ID>' first"
    touch "$FLAG"
    apply_locked
    reload_app_rpt
    log "Control operator commands locked ($AUTHLOCK)"
    "$0" status
    ;;
disable)
    need_root disable
    rm -f "$FLAG"
    apply_locked
    reload_app_rpt
    log "Control operator commands unlocked"
    "$0" status
    ;;
apply)
    if [[ -e "$FLAG" ]]; then
        [[ -n "$(user_ids)" ]] || log_error "Control operator commands are locked but $USERS has no users"
        apply_locked
    fi
    ;;
status)
    if [[ -e "$FLAG" ]]; then
        echo "Locked commands: $(awk '/^\[/ { on = /^\[functions-control\]/ } on && /^[0-9A-D]+[ \t]*=/ { sub(/[ \t]*=.*/, ""); printf "*%s ", $0 }' "$RPTCONF")"
    else
        echo "Locked commands: none (authentication is off)"
    fi
    echo "Users: $(user_ids | tr '\n' ' ')"
    asterisk -rx "rpt auth show $MYNODE"
    ;;
say)
    if asterisk -rx "rpt auth show $MYNODE" 2>/dev/null | grep -q 'user='; then
        "$BINDIR/saymsg.sh" control operator on
    else
        "$BINDIR/saymsg.sh" control operator off
    fi
    ;;
*) usage ;;
esac
