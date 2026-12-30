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

# Keeps a record of the commands this node was given: when, from where ("radio"
# for its own receiver, "link <node>", "phone <node>", "schedule", "startup", or
# "macro" for any other), who was logged in as control operator
# (authkeeper.sh), and whether it was refused.  Run every minute by
# recordkeeper.sh, on hubs and children.
#
# Worked out from app_rpt's activity log (DTMF) and Asterisk's messages.log
# (logins), and added to ${RECORDDIR}/<node>/YYYYMMDD-commands.txt, which goes to
# the hub with the recordings.  One line per command, tab separated:
#   <Unix time> <source> <operator> <result> <code> <name>
# Login codes, phone numbers and the digits of messages and mail are never
# written: only commands that link nodes, run macros or start with *C keep
# their digits.  Operators appear by the name in rpt_auth.conf, or as "operator".
#
# A login belongs to the node, so "operator" means that person was logged in,
# not that they keyed the command.  Commands run from the Asterisk CLI or
# Allmon3 are logged by app_rpt just like a macro's.

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

dir="${RECORDDIR:-/opt/asterisk}/$MYNODE"
[[ -d "$dir" ]] || exit 0

if ! err=$(python3 -I - "$dir" "$RPTCONF" "$MYNODE" "$BASEDIR/lib/audit_last" "${2:-/var/log/asterisk}" "${1:-/etc/asterisk/rpt_auth.conf}" <<'PY' 2>&1
import calendar, os, re, sys, time

ndir, rptconf, node, lastfile, astlogs, authconf = sys.argv[1:7]
SETTLED = 10    # seconds until a command is surely complete
GAP = 4         # app_rpt gives up on an unfinished command after 3

def clock(s):
    return calendar.timegm(tuple(int(s[a:b]) for a, b in ((0, 4), (4, 6), (6, 8), (8, 10), (10, 12), (12, 14))))

def read(path):
    try:
        with open(path, errors="replace") as f:
            return f.read()
    except OSError:
        return ""

# rpt.conf: [section] -> {key: (value, comment)}, first one wins as in app_rpt
conf, sect = {}, None
for line in read(rptconf).splitlines():
    if line.startswith("["):
        sect = conf.setdefault(line[1:].partition("]")[0], {})
    elif sect is not None and not line.startswith(";") and "=" in line:
        key, _, value = line.partition("=")
        value, _, comment = value.partition(";")
        sect.setdefault(key.strip().upper(), (value.strip(), comment.strip()))
settings = conf.get(node, {})
def table(key, default):
    return conf.get(settings.get(key, (default,))[0], {})
functions = table("FUNCTIONS", "functions")
tables = {"radio": functions, "macro": functions,
          "link": table("LINK_FUNCTIONS", "functions"), "phone": table("PHONE_FUNCTIONS", "functions")}
control = conf.get("functions-control", {})

schedule, macros = table("SCHEDULER", "schedule"), table("MACRO", "macro")
def scheduled(at, digits):
    """Whether a [schedule] entry due that minute runs this command"""
    t = time.gmtime(at)     # at is the log's own time
    if t.tm_sec > 5:
        return False
    now = (t.tm_min, t.tm_hour, t.tm_mday, t.tm_mon, (t.tm_wday + 1) % 7)
    for key, (value, _) in schedule.items():
        due = value.split()[:5]
        if len(due) == 5 and all(d == "*" or d.isdigit() and (int(d) % 7 if i == 4 else int(d)) == now[i]
                                 for i, d in enumerate(due)):
            text = macros.get(key, ("",))[0]
            for _ in range(3):      # macros can call macros (*50<macro>)
                if "*" + digits in text:
                    return True
                m = re.search(r"\*50(\d+)", text)
                text = macros.get(m[1], ("",))[0] if m else ""
            if "*" + digits == text.rstrip("#"):
                return True
    return False
names = dict(re.findall(r"^(\d{4})\s*=[^;\n]*;\s*(\S.*?)\s*$", read(authconf), re.M))

def lookup(digits, where):
    """(key, value, comment) of the first command that digits start with"""
    for key, (value, comment) in where.items():
        if digits.startswith(key):
            return key, value, comment
    return None

# Logins, from messages.log; its times and the activity log's share a zone
sessions = []       # [start, end or None, name]
refused = []
for name in ("messages.log.1", "messages.log"):
    for y, mo, d, h, mi, s, text in re.findall(
            r"^\[(\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d)[^\]]*\][^\n]*?rpt_auth: ([^\n]*)$",
            read(os.path.join(astlogs, name)), re.M):
        if not text.endswith("node " + node) and "node " + node + "," not in text and "node " + node + " (" not in text:
            continue
        at = clock(y + mo + d + h + mi + s)
        m = re.match(r"user (\d{4}) authenticated", text)
        if sessions and sessions[-1][1] is None and (m or re.match(r"user|session|loaded", text) and
                                                      re.search(r"logged out|expired|^loaded", text)):
            sessions[-1][1] = at
        if m:
            sessions.append([at, None, names.get(m[1], "operator")])
        elif "login failed" in text or "locked out for" in text or "unknown user" in text:
            refused.append(at)

def operator(at):
    for start, end, name in reversed(sessions):
        if start <= at and (end is None or at <= end):
            return name
    return ""

logs = sorted(n for n in os.listdir(ndir) if re.fullmatch(r"\d{8}\.txt", n))[-2:]
if not logs:
    sys.exit(0)

# The log is in whatever zone Asterisk started under: compare its last line
# with when it was written
text = "".join(read(os.path.join(ndir, n)) for n in logs)
stamps = re.findall(r"^(\d{14}),", text, re.M)
if not stamps:
    sys.exit(0)
offset = round((os.stat(os.path.join(ndir, logs[-1])).st_mtime - clock(stamps[-1])) / 900) * 900

starts = [clock(s) for s in re.findall(r"^(\d{14}),STARTUP", text, re.M)]

# Commands: * to #, or until app_rpt had enough digits or gave up waiting
commands = []       # [start, source, digits]
pending = {}        # source -> [start, last, digits]
def finish(source):
    start, last, digits = pending.pop(source)
    if digits:
        commands.append((start, last, source, digits))
macro = None
for stamp, kind, source, digit in re.findall(r"^(\d{14}),(DTMF|DTMF\(M\)|DTMF\(P\)),([^,]*),(.)", text, re.M):
    at = clock(stamp)
    digit = digit.upper()       # Allmon3 sends letters in lower case
    if kind == "DTMF(M)":       # then logged again as DTMF,MAIN
        macro = digit
        continue
    if kind == "DTMF(P)":
        where = "phone " + source
    elif source != "MAIN":
        where = "link " + source
    elif macro == digit:
        where = "macro"
    else:
        where = "radio"
    macro = None
    if where in pending and at - pending[where][1] > GAP:
        finish(where)
    if digit == "*":
        if where in pending:
            finish(where)
        pending[where] = [at, at, ""]
    elif where in pending:
        if digit == "#":
            pending[where][1] = at
            finish(where)
        else:
            pending[where][1] = at
            pending[where][2] += digit
for where in list(pending):
    finish(where)
commands.sort()

try:
    last = float(read(lastfile))
except ValueError:
    last = time.time() - 86400      # the first run: one day back
until = time.time() - SETTLED
lines, newest = {}, last
for start, end, source, digits in commands:
    when = start + offset
    if when <= last or end + offset > until:
        continue
    kind = source.split()[0]
    if source == "macro":
        if scheduled(start, digits):
            source = "schedule"
        elif any(0 <= start - s <= 15 for s in starts):
            source = "startup"
    who = operator(end)
    # A macro-only twin made by authkeeper.sh: show the command it stands for
    if digits.startswith("M") and source not in ("radio",) and kind != "link":
        digits = digits[1:]
        twin = lookup(digits, control) or lookup(digits, functions)
    else:
        twin = None
    found = twin or (lookup(digits, control) if who else None) or lookup(digits, tables[kind])
    result, code, name = "", digits, ""
    if found:
        key, value, name = found
        action = value.partition(",")[0]
        name = re.sub(r"\s*\([^()]*(\([^()]*\)[^()]*)*\)\s*$", "", name) or action
        if action == "auth":
            code = key
            if value.endswith(",a"):
                good = [n for s, _, n in sessions if 0 <= s - end <= 2]
                bad = any(0 <= s - end <= 2 for s in refused)
                # Neither is there when messages.log was lost to a reboot
                who, result = (good[0], "") if good else ("", "refused" if bad else "")
        elif len(digits) > len(key) and action not in ("ilink", "macro") and not key.startswith("C"):
            code = key + "..."
    elif lookup(digits, control):
        key, _, name = lookup(digits, control)
        name = re.sub(r"\s*\([^()]*(\([^()]*\)[^()]*)*\)\s*$", "", name)
        result = "refused"
    else:
        # Might be a mistyped phone number or login
        result, name = "unknown", "not a command"
        code = digits[:3] + ("..." if len(digits) > 3 else "")
    clean = [re.sub(r"[\t\r\n]+", " ", v) for v in (source, who, result, "*" + code, name)]
    day = time.strftime("%Y%m%d", time.localtime(when))
    lines.setdefault(day, []).append("\t".join([str(int(when))] + clean) + "\n")
    newest = max(newest, when)

for day, new in lines.items():
    with open(os.path.join(ndir, day + "-commands.txt"), "a") as f:
        f.writelines(new)
if newest != last or not os.path.exists(lastfile):
    with open(lastfile + ".tmp", "w") as f:
        f.write(str(newest))
    os.replace(lastfile + ".tmp", lastfile)
PY
); then
    log_error "Command log not updated: ${err//$'\n'/ }"
    exit 1
fi
