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
#    While it's on, those commands are in [functions-control] instead, the
#    stanza a login adds to [functions]:
#    https://allstarlink.github.io/adv-topics/totp-auth/
#    Edit them there; "disable" moves them back to [functions].
#
#    The scheduler, startup_macro, litzcmd and the inactivity macros dial the
#    same commands but can't log in.  The locked ones they use get a macro-only
#    twin with an M in front (MC901=... for C901), run from schedule entries and
#    macros ending in M (9001M).  There is no M on a keypad, and *50 only takes
#    digits, so nobody can call them on the air.  *50 macros keep the normal
#    commands, so they need a login for the locked ones, except those written
#    with an M (8001=*MC901#): those are open to everyone, locked or not.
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

# Write rpt.conf for the current setting
apply() {
    local want=unlock
    if [[ -e "$FLAG" ]]; then want=lock; fi
    python3 -I - "$RPTCONF" "$want" "$MYNODE" "$USERS" "$AUTHTIMEOUT" "$AUTHLOCK" <<'PY' | rewrite "$RPTCONF"
import re, sys

path, want, node, users, timeout, prefixes = sys.argv[1:]
NODEHEAD = "; Control Operator Login"
CONTROLHEAD = "; Login Required"
MACROHEAD = "; Scheduled Mode Changes"
FNHEAD = "; For the Scheduler, Startup & LiTZ (they can't log in)"
OPENHEAD = "; For Macros Open to Everyone"
CONTROL = "functions-control"
AUTOMATIC = ("startup_macro", "litzcmd", "lnkactmacro", "rptinactmacro")

def key(line):
    m = re.match(r"([^;=\[\s][^;=]*?)\s*=", line)
    return m[1] if m else None

def value(line):
    return line.partition("=")[2].partition(";")[0].strip()

def off(line):
    """The number of a schedule that is commented out with a ; right before it"""
    m = re.match(r";(\d+M?)=", line)
    return m[1] if m else None

def note(line):
    return line.partition(";")[2].strip()

def entry(name, text, comment=""):
    return f"{name}={text} ; {comment}" if comment else f"{name}={text}"

def rename(line, name, text):
    """The line with another name and value"""
    return entry(name, text, note(line))

def paragraphs(lines):
    return [p.split("\n") for p in re.split(r"\n\n+", "\n".join(lines).strip("\n")) if p]

# [name, lines] in order; what comes before the first stanza has no name
with open(path, encoding="utf-8", errors="surrogateescape") as f:
    text = f.read()
if ";auth; " in text:
    # Until 2.0.20 the locked commands were also kept, commented out, in place
    text = re.sub(r"^\[functions-control\].*?(?=^\[|\Z)", "", text, flags=re.S | re.M)
    text = re.sub(r"^.*; set by authkeeper\.sh\n", "", text, flags=re.M)
    text = re.sub(r"^;auth; ", "", text, flags=re.M)
stanzas = [["", []]]
for line in text.splitlines():
    if line.startswith("["):
        stanzas.append([line, []])
    else:
        stanzas[-1][1].append(line)

def stanza(name):
    return next((s for s in stanzas if s[0].startswith(f"[{name}]")), ["", []])

def setting(name):
    return next((value(l) for l in stanza(node)[1] if key(l) == name), name)

main = stanza(node)
functions, macros, schedule = stanza(setting("functions")), stanza(setting("macro")), stanza(setting("scheduler"))
control = stanza(CONTROL)

def add(st, lines):
    """Lines at the end of a stanza, after a blank one; its own blank lines stay last"""
    n = len(st[1])
    while n and not st[1][n - 1].strip():
        n -= 1
    st[1][n:n] = ([""] if n else []) + lines

def drop(st, gone):
    """The stanza without some lines, and without a heading or gap left over by that"""
    end = len(st[1]) - len("\n".join(st[1]).rstrip("\n").split("\n")) if any(st[1]) else 0
    keep = []
    for p in paragraphs(st[1]):
        left = [l for l in p if not gone(l)]
        if any(left):
            keep += ([""] if keep else []) + left
    st[1][:] = keep + [""] * end

# ---- unlock: every command back in [functions]
locked = {key(l) for l in control[1] if key(l)}
twins = {"M" + k for k in locked}
calls_twin = lambda t: any(c in twins for c in re.findall(r"\*(M[0-9A-D]+)", t))
if control[0]:
    drop(main, lambda l: l == NODEHEAD or key(l) in ("auth_users", "auth_timeout"))
    generated = {key(l) for l in macros[1] if re.fullmatch(r"\d+M", key(l) or "") and calls_twin(value(l))}
    drop(macros, lambda l: l == MACROHEAD or key(l) in generated)
    schedule[1][:] = [rename(l, key(l)[:-1], value(l)) if key(l) in generated else
                      ";" + rename(l[1:], off(l)[:-1], value(l[1:])) if off(l) in generated else l for l in schedule[1]]
    main[1][:] = [rename(l, key(l), re.sub(r"\*M(?=[0-9A-D])", "*", value(l)))
                  if key(l) in AUTOMATIC and calls_twin(value(l)) else l for l in main[1]]
    drop(functions, lambda l: l == FNHEAD or key(l) in twins)
    back = [l for l in control[1] if l != CONTROLHEAD]
    if any(back):
        add(functions, "\n".join(back).strip("\n").split("\n"))
    stanzas.remove(control)

# ---- macros open to everyone use M twins too, whether the lock is on or not
names = {key(l) for l in functions[1] if key(l)}
drop(functions, lambda l: l == OPENHEAD or (key(l) or "")[:1] == "M" and key(l)[1:] in names)
wanted = [c for l in macros[1] if re.fullmatch(r"\d+", key(l) or "") for c in re.findall(r"\*M([0-9A-D]+)", value(l))]
opened = {}
for l in functions[1]:
    if key(l) in wanted:
        opened.setdefault(key(l), rename(l, "M" + key(l), value(l)))

# ---- lock: the control operator commands to [functions-control]
if want == "lock":
    if not main[0] or not functions[0]:
        sys.exit(f"authkeeper.sh: no [{node}] or [{setting('functions')}] in {path}")
    is_locked = lambda l: re.fullmatch(r"[0-9A-D]+", key(l) or "") and key(l).startswith(tuple(prefixes.split()))
    commands, moved = {}, []
    for p in paragraphs(functions[1]):
        group = [l for l in p if key(l)]
        mine = [l for l in group if is_locked(l)]
        if not mine:
            continue
        if len(mine) == len(group):     # with its heading
            mine = p
        # A name twice: app_rpt uses the first
        mine = [l for l in mine if not is_locked(l) or commands.setdefault(key(l), l) is l]
        if any(key(l) for l in mine):
            moved += [""] + mine
    gone = set(moved) - {""}
    drop(functions, lambda l: l in gone or is_locked(l))
    macro = {}
    for l in macros[1]:
        if key(l):
            macro.setdefault(key(l), l)
    need = []

    def private(text, depth=0):
        """Macro text with every locked command changed to its M twin, and macros
        that use one written out in place of *50<macro>"""
        def one(m):
            cmd = m[1]
            if cmd in commands:
                need.append(cmd)
                return f"*M{cmd}#"
            if re.fullmatch(r"50\d+", cmd) and cmd[2:] in macro and depth < 5:
                before = len(need)
                inner = private(value(macro[cmd[2:]]), depth + 1)
                if len(need) > before:
                    return inner
            return f"*{cmd}#"
        return re.sub(r"\*([0-9A-D]+)#?", one, text)

    def twin(text):
        """The same, or None if it has no locked command"""
        before = len(need)
        text = private(text)
        return text if len(need) > before else None

    for i, l in enumerate(main[1]):
        if key(l) in AUTOMATIC and (p := twin(value(l))):
            main[1][i] = rename(l, key(l), p)
    scheduled = {}
    for i, l in enumerate(schedule[1]):
        # Those commented out too, so they work as soon as the ; is removed
        k, out = key(l) or off(l), ";" if off(l) else ""
        if k in macro and (p := twin(value(macro[k]))):
            scheduled[k] = entry(k + "M", p, note(macro[k]))
            schedule[1][i] = out + rename(l[len(out):], k + "M", value(l[len(out):]))
    if scheduled:
        add(macros, [MACROHEAD, *scheduled.values()])
    add(main, [NODEHEAD, entry("auth_users", users), entry("auth_timeout", timeout)])
    if need:
        add(functions, [FNHEAD, *(rename(l, "M" + k, value(l)) for k, l in commands.items() if k in need)])
        for k in need:
            opened.pop(k, None)
    stanzas.insert(stanzas.index(functions) + 1, [f"[{CONTROL}]", [CONTROLHEAD, *moved, ""]])
    if functions[1] and functions[1][-1].strip():
        functions[1].append("")
if opened:
    add(functions, [OPENHEAD, *opened.values()])

out = "\n".join(l for name, lines in stanzas for l in ([name] if name else []) + lines) + "\n"
sys.stdout.write(re.sub(r"\n+\Z", "\n", out))
PY
    align_comments "$RPTCONF"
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
    elif grep -qE '^[0-9]+[ \t]*=[^;]*\*M[0-9A-D]|^; For Macros Open to Everyone' "$RPTCONF"; then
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
