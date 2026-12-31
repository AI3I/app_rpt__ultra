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

# Builds ${RECORDDIR}/recordings.json, the list the recordings page
# (${RECORDDIR}/index.html, served at /recordings/) plays from: each node's
# WAV recordings with their length in seconds, read from the WAV header, and
# start time (file mtime minus length; uploads and conversions keep mtime).
# Filenames aren't used for time: app_rpt names them in whatever zone Asterisk
# started under, so one archive can hold both UTC- and local-named files.
# Nodes this hub keeps a config for (${BACKUPDIR}/<node>/rpt.conf) that have
# archiving on are listed even before any of their recordings arrive.
# What only signed-in visitors get goes in ${BASEDIR}/lib/recordings_private.json
# (served by markkeeper.sh): each node's command log (auditkeeper.sh), and
# recordings past RETENTION, which are only still there because they're marked
# to keep.  recordings.json says nothing about either.
# Runs every minute from cron.  Only hubs hold an archive worth browsing
# (children upload theirs every 10 minutes via datadumper.sh), so children exit here.
# The daily .txt activity logs are never listed, but what they say happened during
# a recording (who was received and for how long, courtesy tones, IDs, tail
# messages, announcements, links) is listed with it.  Commands are listed
# without their DTMF digits.  Kerchunking (quick keyups in a row on a node's
# own receiver) is found in the logs too, whether or not kerchunkd runs there.
#
# Where Dire Wolf's atest is installed, each finished PCM recording (.wav, not
# the older GSM .WAV) is also checked once for 1200 baud AFSK packets, and those
# with a valid checksum are listed with it.  Results are kept in
# ${BASEDIR}/lib/packets.json; a backlog is worked off a little every minute.

source "%%BASEDIR%%/bin/common.sh"
set -euo pipefail

"$BINDIR/auditkeeper.sh" || true # it has logged why

# The ports of Allmon3's live view, as empty files for Apache to check
# (allmon3-app_rpt__ultra.conf).  They only change when Allmon3 is restarted.
allmon3_ports() {
    local dir="$BASEDIR/lib/allmon3-ports" url=http://127.0.0.1:16080/node pid nodes node port new
    [[ -e /etc/apache2/conf-enabled/allmon3-app_rpt__ultra.conf ]] || return 0
    pid=$(systemctl show -p MainPID --value allmon3 2>/dev/null) || return 0
    [[ "${pid:-0}" != 0 && ! -e "$dir/pid-$pid" ]] || return 0
    nodes=$(curl -sf -m 5 "$url/listall" | jq -r '.SUCCESS[]') && [[ -n "$nodes" ]] || return 0
    new=$(mktemp -d "$dir.XXXXXX")
    nodes+=" $(sudo -n sed -nE 's/^[[:space:]]*voters[[:space:]]*=//p' /etc/allmon3/allmon3.ini 2>/dev/null | tr -c '0-9' ' ')"
    for node in $(tr -s '[:space:]' '\n' <<<"$nodes" | sort -u); do
        port=$(curl -sf -m 5 "$url/$node/config" | jq -r '.SUCCESS.statport // empty') || true
        [[ ! "$port" =~ ^[0-9]+$ ]] || : >"$new/$port"
        grep -qE '^[[:space:]]*voters[[:space:]]*=' /etc/allmon3/allmon3.ini 2>/dev/null || continue
        port=$(curl -sf -m 5 "$url/$node/voter" | jq -r '.SUCCESS.voterport // empty') || true
        [[ ! "$port" =~ ^[0-9]+$ ]] || : >"$new/$port"
    done
    : >"$new/pid-$pid"
    chmod 755 "$new"
    rm -rf "$dir"
    mv "$new" "$dir"
}
allmon3_ports || true

[[ "${FETCHLOCAL:-0}" == "1" ]] && exit 0

if [[ -z "${RECORDDIR:-}" ]] || [[ ! -d "$RECORDDIR" ]]; then
    log_error "RECORDDIR (${RECORDDIR:-unset}) is not a directory; the recordings page has no list to play from"
    exit 1
fi

if ! err=$(python3 -I - "$RECORDDIR" "${BACKUPDIR:-}" "${MYNODE:-}" "$BASEDIR/lib/packets.json" "$BASEDIR/lib/renumbered.json" \
    "$BASEDIR/lib/recordings_private.json" "${RETENTION:-}" <<'PY' 2>&1
import bisect, calendar, json, os, re, shutil, struct, subprocess, sys, time

root, backups, home, cachefile, renumfile, privatefile, retention = sys.argv[1:8]
out = os.path.join(root, "recordings.json")

def seconds(path, size):
    """Length of a RIFF/WAVE file from its fmt byte rate and data size."""
    with open(path, "rb") as f:
        head = f.read(512)
    if len(head) < 12 or head[:4] != b"RIFF" or head[8:12] != b"WAVE":
        return None
    pos, rate = 12, 0
    while pos + 8 <= len(head):
        cid = head[pos:pos + 4]
        clen = struct.unpack("<I", head[pos + 4:pos + 8])[0]
        if cid == b"fmt " and pos + 20 <= len(head):
            rate = struct.unpack("<I", head[pos + 16:pos + 20])[0]
        elif cid == b"data":
            avail = size - (pos + 8)
            # A recording still in progress has no data size in its header yet
            if clen == 0 or clen > avail:
                clen = avail
            return round(clen / rate, 1) if rate else None
        pos += 8 + clen + (clen & 1)
    return None

ATEST = shutil.which("atest")
BUDGET = 20     # seconds of decoding per run, so runs never overlap
SETTLED = 15    # seconds without a write before a recording counts as finished

def tool(cmd, text=""):
    out = subprocess.run(cmd, input=text, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         timeout=15, encoding="utf-8", errors="replace").stdout
    return re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", out)    # color codes

def packets(path):
    """[[packet, line of its meaning, ...], ...] for the packets with a valid
    checksum in a recording, as Dire Wolf's atest and decode_aprs print them."""
    found = []
    try:
        for raw in re.findall(r"^\[\d+\] (.+)$", tool([ATEST, "-B", "1200", path]), re.M):
            lines = [l.strip() for l in tool(["decode_aprs"], raw + "\n").splitlines()]
            found.append([re.sub(r"(<0x0[ad]>)+$", "", raw)] + [l for l in lines if l and l != raw])
    except (OSError, subprocess.TimeoutExpired):
        pass
    return found

TELEMETRY = {"UNKEY": "courtesy tone", "LINKUNKEY": "courtesy tone", "ID": "voice ID",
             "IDTALKOVER": "CW ID", "TAILMSG": "tail message", "ARB_ALPHA": "status readback",
             "COMPLETE": "command complete", "REMALREADY": "already linked", "PAGE": "page",
             "CONNECTED": "linked", "REMDISC": "unlinked", "CONNFAIL": "link failed",
             "PROC": "autopatch", "TERM": "autopatch ended"}

# What *C9xx selects, before and since 2.0.13 renumbered the modes
MODES_OLD = dict(zip(range(900, 909), ("automatic", "automatic", "day", "night", "command", "secure",
                                       "severe weather", "weather alert", "net")))
MODES = dict(zip(range(900, 910), ("automatic", "day", "night", "net", "command", "limited", "service",
                                   "secure", "weather alert", "severe weather")))
# When each node was renumbered, YYYYMMDDHHMMSS; a node not in the file yet
# (the first run after the upgrade) counts as renumbered now
try:
    with open(renumfile) as f:
        renumbered = json.load(f)
except (OSError, ValueError):
    renumbered = {}
known = set(renumbered)

def name_modes(log, since):
    """Put the mode into each mode change, from the *C9xx command just before it.
    Changes made without one (at boot, by a weather alert) stay unnamed."""
    keys, code, sent = "", None, 0
    for i, (stamp, kind, rest) in enumerate(log):
        if kind == "DTMF" and not rest.startswith("("):     # "(M)" repeats each digit
            keys = keys[-5:] + rest[-1:]
            if re.fullmatch(r"\*C9\d\d#", keys):
                code, sent = int(keys[2:5]), clock(stamp)
        elif kind == "TELEMETRY" and rest.endswith("LOCALPLAY,rpt/change_over"):
            near = code and clock(stamp) - sent <= 20
            log[i] = (stamp, "MODE", (MODES if stamp >= since else MODES_OLD).get(code, "") if near else "")

QUICK, IN_A_ROW, QUIET = 1, 4, 30   # as kerchunkd.sh counts by default

def kerchunking(log):
    """[(when, how many)] for each run of quick keyups on the node's own
    receiver: when it reached IN_A_ROW, and how many there were in all."""
    runs, count, reached, up, ended = [], 0, None, None, 0
    def done():
        if reached:
            runs.append((reached, count))
    for stamp, kind, rest in log:
        if rest != "MAIN" or kind not in ("RXKEY", "RXUNKEY"):
            continue
        at = clock(stamp)
        if kind == "RXKEY":
            up = at
        elif up is not None:
            if at - up > QUICK or up - ended > QUIET:
                done()
                count, reached = 0, None
            if at - up <= QUICK:
                count += 1
                if count == IN_A_ROW:
                    reached = at
            up, ended = None, at
    done()
    return runs

def label(kind, rest):
    """What to call a logged event, or None for one that isn't worth listing."""
    if kind.startswith("DTMF"):
        return "command"     # scheduled macros are logged as DTMF too
    if kind == "STARTUP":
        return "controller started"
    if kind == "MODE":
        return "mode change" + (": " + rest if rest else "")
    if kind != "TELEMETRY":
        return None
    what, _, arg = rest.partition(",")[2].partition(",")
    if what == "UNKEY*":
        return None     # logged with every unkey, whatever follows it
    what = what.partition("(")[0]
    if what in ("LOCALPLAY", "PLAYBACK"):
        # Generated files (absolute paths) have no name worth showing
        if os.path.basename(arg) == "kerchunk_reminder":
            return "kerchunk reminder"
        if arg.startswith(("/", "|")) or not arg:
            return "announcement"
        return "voice ID" if arg == "voice_id" else os.path.basename(arg).replace("_", " ")
    name = TELEMETRY.get(what, what.lower().replace("_", " "))
    return name + " " + arg if what in ("CONNECTED", "REMDISC", "CONNFAIL") and arg else name

def clock(s):
    """YYYYMMDDHHMMSS as seconds.  File names and logs share Asterisk's zone,
    whichever that was, so they're only ever compared with each other."""
    return calendar.timegm((int(s[:4]), int(s[4:6]), int(s[6:8]), int(s[8:10]), int(s[10:12]), int(s[12:14])))

def activity(ndir, since):
    """Everything in a node's activity logs: [times], [(kind, rest)]."""
    log = []
    for name in sorted(os.listdir(ndir)):
        if re.fullmatch(r"\d{8}\.txt", name):
            try:
                with open(os.path.join(ndir, name), errors="replace") as f:
                    log += re.findall(r"^(\d{14}),(RXKEY|RXUNKEY|DTMF|STARTUP|TELEMETRY)\b,?(.*)$", f.read(), re.M)
            except OSError:
                pass
    log.sort(key=lambda e: e[0])
    name_modes(log, since)
    return [e[0] for e in log], log

labels = {}     # label -> its number in the "labels" list

def events(name, secs, times, log):
    """[second, label number, duration, ...] for one recording."""
    start = clock(name)
    out, open_rx, dtmf = [], {}, -99
    i = bisect.bisect_left(times, name[:14])
    # The key-up that started a recording can be logged the second before
    while i and log[i - 1][1] == "RXKEY" and start - clock(times[i - 1]) <= 1:
        i -= 1
    for stamp, kind, rest in log[i:]:
        at = max(0, clock(stamp) - start)
        if at > secs + 1:
            break
        if kind == "RXKEY":
            open_rx[rest] = len(out)
            out.append([at, "Local RX" if rest == "MAIN" else "RX from " + rest, max(0, round(secs) - at)])
        elif kind == "RXUNKEY":
            if rest in open_rx:
                rx = out[open_rx.pop(rest)]
                rx[2] = at - rx[0]
        else:
            text = label(kind, rest)
            if kind == "DTMF":
                new, dtmf = at - dtmf > 5, at
                if not new:
                    continue
            if text:
                out.append([at, text, 0])
    return [v for at, text, dur in out for v in (at, labels.setdefault(text, len(labels)), dur)]

cache, fresh, seen = {}, False, set()
if ATEST:
    os.nice(10)
    try:
        with open(cachefile) as f:
            cache = json.load(f)
    except (OSError, ValueError):
        pass
pending = []    # (mtime, key, size, path, entry), decoded newest first

nodes = {}
# Nodes with archiving on in the hub's copy of their rpt.conf
if backups and os.path.isdir(backups):
    for node in os.listdir(backups):
        conf = os.path.join(backups, node, "rpt.conf")
        if node.isdigit() and os.path.isfile(conf):
            try:
                with open(conf, errors="replace") as f:
                    if any(re.match(r"archivedir\s*=", line) for line in f):
                        nodes[node] = []
            except OSError:
                pass

for node in sorted(os.listdir(root)):
    ndir = os.path.join(root, node)
    if not node.isdigit() or not os.path.isdir(ndir):
        continue
    entries = []
    for name in os.listdir(ndir):
        if not re.fullmatch(r"\d{14}\w*\.wav", name, re.IGNORECASE):
            continue
        path = os.path.join(ndir, name)
        try:
            st = os.stat(path)
            secs = seconds(path, st.st_size) if st.st_size > 0 else None
        except OSError:
            continue  # purged or renamed while we looked
        if secs is not None:
            entry = [name, secs, int(st.st_mtime - secs), []]
            entries.append(entry)
            if ATEST and name.endswith(".wav"):
                key = node + "/" + name
                seen.add(key)
                hit = cache.get(key)
                if hit and hit[0] == st.st_size:
                    entry[3] = hit[1]
                elif time.time() - st.st_mtime > SETTLED:
                    pending.append((st.st_mtime, key, st.st_size, path, entry))
    if entries:
        since = renumbered.setdefault(node, time.strftime("%Y%m%d%H%M%S"))
        times, log = activity(ndir, since)
        for entry in entries:
            entry.append(events(entry[0], entry[1], times, log) if log else [])
        # Each run goes with one recording: the last that began before it was reached
        entries.sort(key=lambda e: e[0])
        starts = [clock(e[0]) for e in entries]
        for at, count in kerchunking(log):
            i = bisect.bisect_right(starts, at) - 1
            if i >= 0 and at - starts[i] <= entries[i][1] + 2:
                text = f"kerchunking: {count} quick keyups"
                entries[i][4] += [at - starts[i], labels.setdefault(text, len(labels)), 0]
        entries.sort(key=lambda e: (e[2], e[0]))
        nodes[node] = entries

if renumbered.keys() - known:
    with open(renumfile + ".tmp", "w") as f:
        json.dump(renumbered, f)
    os.replace(renumfile + ".tmp", renumfile)

stop = time.monotonic() + BUDGET
for _, key, size, path, entry in sorted(pending, key=lambda p: p[0], reverse=True):
    if time.monotonic() > stop:
        break
    found = packets(path)
    cache[key] = [size, found]
    fresh = True
    entry[3] = found

if ATEST and (fresh or cache.keys() - seen):
    with open(cachefile + ".tmp", "w") as f:
        json.dump({k: v for k, v in cache.items() if k in seen}, f, separators=(",", ":"))
    os.replace(cachefile + ".tmp", cachefile)

def write(path, body):
    """Write body as JSON unless it's what the file has already"""
    try:
        with open(path) as f:
            old = json.load(f)
        if all(old.get(k) == v for k, v in body.items()):
            return      # unchanged: keep the file (and its "updated" time)
    except (OSError, ValueError):
        pass
    body["updated"] = int(time.time())
    with open(path + ".tmp", "w") as f:
        json.dump(body, f, separators=(",", ":"))
    os.chmod(path + ".tmp", 0o644)
    os.replace(path + ".tmp", path)

# Commands sent from Allmon3, and by whom (accountkeeper.sh): time, node, callsign,
# "refused" or nothing, command
web = {}
try:
    with open(os.path.join(os.path.dirname(privatefile), "web_commands.txt"), errors="replace") as f:
        for line in f:
            cells = line.rstrip("\n").split("\t")
            if len(cells) == 5 and cells[0].isdigit():
                web.setdefault(cells[1], []).append([int(cells[0])] + cells[2:])
except OSError:
    pass

def name_web(rows, sent):
    """Say who sent the commands app_rpt logged as a macro's, and add those it doesn't log"""
    for t, who, result, what in sent:
        codes, seen = re.findall(r"\*[0-9A-D]+", what) if not result else [], False
        for row in rows:
            code = row[4].rstrip(".")
            if row[1] == "macro" and -5 <= row[0] - t <= 60 and any(c.startswith(code) or code.startswith(c) for c in codes):
                row[1], row[2], seen = "web", who, True
        if not seen and (result or not codes):
            rows.append([t, "web", who, result, what, ""])

kept, commands = {}, {}
expired = time.time() - (int(retention) + 1) * 86400 if retention.isdigit() else 0
for node in nodes:
    ndir = os.path.join(root, node)
    old = [e for e in nodes[node] if e[2] + e[1] < expired]
    if old:
        kept[node] = old
        nodes[node] = [e for e in nodes[node] if e[2] + e[1] >= expired]
    rows = []
    for name in sorted(os.listdir(ndir)) if os.path.isdir(ndir) else []:
        if re.fullmatch(r"\d{8}-commands\.txt", name):
            with open(os.path.join(ndir, name), errors="replace") as f:
                for line in f:
                    cells = line.rstrip("\n").split("\t")
                    if len(cells) == 6 and cells[0].isdigit():
                        rows.append([int(cells[0])] + cells[1:])
    if node in web:
        name_web(rows, web[node])
    if rows:
        commands[node] = sorted(rows)[-2000:]
write(privatefile, {"commands": commands, "kept": kept})

nodes = dict(sorted(nodes.items(), key=lambda kv: int(kv[0])))
write(out, {"nodes": nodes, "home": home, "labels": list(labels),
            "signin": os.path.exists("/etc/apache2/conf-enabled/app_rpt__ultra-recordings-private.conf")})
PY
); then
    log_error "recordings.json not rebuilt; the recordings page shows the list as of its last update: ${err//$'\n'/ }"
    exit 1
fi
