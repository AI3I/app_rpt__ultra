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

# The signed-in side of the recordings page, run by Apache as a CGI script at
# /recordings-private on hubs (app_rpt__ultra-recordings-private.conf).  People sign in on
# the account page; accountkeeper.sh says who they are.  Control operators get the command
# log and only administrators the marks.  Nothing here shows on the public page:
#   GET            the marks, the command log, and the recordings kept past RETENTION
#                  (the last two from lib/recordings_private.json, recordkeeper.sh)
#   POST           {"node": "...", "file": "...", "keep": true|false}: mark a recording
#                  to keep, or take the mark off
# datadumper.sh leaves marked recordings alone.  Marks are in $MARKS, which only
# the web server writes.  Doesn't use common.sh: it runs as www-data.

MARKS=/var/lib/app_rpt__ultra/marked.json

# -c rather than a here-document: stdin is the request
exec python3 -I -c "$(
    cat <<'PY'
import fcntl, json, os, re, socket, sys

marksfile, private, root = sys.argv[1:4]

def reply(body, status="200 OK", kind="application/json"):
    sys.stdout.write(f"Status: {status}\r\nContent-Type: {kind}; charset=utf-8\r\n"
                     f"Cache-Control: no-store\r\n\r\n{body}")
    sys.exit(0)

def load(path):
    with open(path) as f:
        return json.load(f)

def marks():
    # Missing is fine, unreadable isn't: saving over it would lose the marks
    return load(marksfile) if os.path.exists(marksfile) else {}

# All of it, or Apache cuts a refusal short (LimitRequestBody keeps it small)
request = sys.stdin.read() if os.environ.get("REQUEST_METHOD") == "POST" else ""

def rank():
    """0 user, 1 power, 2 operator, 3 administrator; -1 when not signed in"""
    m = re.search(r"(?:^|;\s*)ultra_account=([\w-]{20,80})", os.environ.get("HTTP_COOKIE", ""))
    if not m:
        return -1
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(10)
        s.connect("/run/app_rpt__ultra/account.sock")
        s.sendall(json.dumps({"whoami": m[1]}).encode() + b"\n")
        return json.loads(s.makefile().readline())["body"].get("rank", -1)

try:
    level = rank()
except (OSError, ValueError):
    reply('{"error":"the account service is not running"}', "503 Service Unavailable")
if level < 0:
    reply('{"error":"not signed in"}', "401 Unauthorized")
if level < 2:
    reply('{"error":"control operators only"}', "403 Forbidden")

if os.environ.get("REQUEST_METHOD") == "POST":
    if level < 3:
        reply('{"error":"administrators only"}', "403 Forbidden")
    # Other sites' pages can't set this header, so they can't make marks
    if os.environ.get("HTTP_X_RECORDINGS") != "1":
        reply('{"error":"not from the recordings page"}', "403 Forbidden")
    try:
        ask = json.loads(request[:1000])
        node, name, keep = ask["node"], ask["file"], ask["keep"]
        ok = re.fullmatch(r"\d{3,7}", node, re.A) and re.fullmatch(r"\d{14}\w*\.wav", name, re.I | re.A)
    except (ValueError, KeyError, TypeError):
        ok = False
    if not ok or (keep and not os.path.isfile(os.path.join(root, node, name))):
        reply('{"error":"no such recording"}', "404 Not Found")
    with open(marksfile + ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        have = marks()
        files = set(have.get(node, []))
        (files.add if keep else files.discard)(name)
        have[node] = sorted(files)
        with open(marksfile + ".tmp", "w") as f:
            json.dump({k: v for k, v in have.items() if v}, f)
            f.flush()
            os.fsync(f.fileno())
        os.replace(marksfile + ".tmp", marksfile)
    reply("{}")

try:
    body = load(private)
except (OSError, ValueError):
    body = {}       # until recordkeeper.sh has run
if level == 3:
    body["marked"] = marks()
    body["mark"] = True
else:
    # Recordings kept past the usual time are there because somebody marked them
    body.pop("kept", None)
reply(json.dumps(body, separators=(",", ":")))
PY
)" "$MARKS" "%%BASEDIR%%/lib/recordings_private.json" /opt/asterisk
