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

#    PURPOSE:  Accounts for the hub's web pages: one sign-in for Allmon3, the
#    signed-in side of the recordings page, and the control operator login
#    (*CA).  People ask for an account at /account/, and an administrator
#    approves or denies them and picks a level:
#      user           guest user: signs in; may not send commands
#      power          club member: sends commands from Allmon3, except the locked ones
#      operator       sets up an authenticator app for *CA; sees the command log;
#                     edits the autodialers and mailboxes
#      administrator  manages accounts and emergency numbers; marks recordings to keep
#
#    "serve" is the service (app_rpt__ultra-account.service, root), which is the
#    only thing that touches the accounts.  "web" is a CGI script, run by Apache
#    as www-data, that only hands requests to it over a socket, and sends the
#    manual pages in /var/lib/app_rpt__ultra/manual (optional) to people who
#    are signed in: user.html to everyone, control.html to control operators.  The rest are for
#    root, over the same socket.
#
#    Commands from Allmon3 come here too (allmon3-app_rpt__ultra.conf): "web"
#    asks the service whether this person can send this command, and passes it
#    on to Allmon3.  See Accounts.allmon3 for who can send what.  Until someone
#    is an administrator, everybody with an Allmon3 login can, as without this.
#
#    Allmon3's users file and rpt_auth.conf are written from the accounts, and
#    copied to $BACKUPDIR/accounts, where the child nodes' configkeeper.sh gets
#    them, with the autodialer and mailbox lists once those are saved from the
#    page.  Passwords are kept only as Argon2 hashes, the format Allmon3 uses.
#
#    USAGE (as root, on a hub):
#      accountkeeper.sh list
#      accountkeeper.sh add <callsign> <level>     Add someone; prints a code to set a password
#      accountkeeper.sh level <callsign> <level>
#      accountkeeper.sh remove <callsign>
#      accountkeeper.sh resetcode <callsign>       One-time code to set a new password
#      accountkeeper.sh setupcode <callsign>       One-time code to set up an authenticator
#      accountkeeper.sh names <users.json>         Fill in missing names and email addresses
#      accountkeeper.sh mail                       Set up outgoing email (optional)

ACCOUNTS=/var/lib/app_rpt__ultra-accounts
SOCKET=/run/app_rpt__ultra/account.sock

# Run by Apache, whatever the request says: only ever the relay
if [[ -n "${GATEWAY_INTERFACE:-}" ]]; then
    set -- web
else
    set -euo pipefail
    source "%%BASEDIR%%/bin/common.sh"
    [[ $EUID -eq 0 ]] || die "accountkeeper.sh must be run as root"
fi

# -c rather than a here-document: stdin is the request
exec python3 -I -c "$(
    cat <<'PY'
import base64, getpass, grp, hashlib, hmac, http.client, json, os, pwd, queue, re, secrets, shutil, smtplib, socket
import socketserver, ssl, struct, subprocess, sys, tempfile, threading, time, urllib.parse
from email.message import EmailMessage

DIR, SOCK, BIN, LIB, NODE, BACKUPS, FLAG = sys.argv[1:8]
CMD, ARGS = (sys.argv[8:9] or [""])[0], sys.argv[9:]
LEVELS = ["user", "power", "operator", "administrator"]
MAXREQ = 8192
WEBLOG = LIB + "/web_commands.txt"


def ask(req):
    """Send one request to the service and return its answer"""
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(30)
        s.connect(SOCK)
        s.sendall(json.dumps(req).encode() + b"\n")
        return json.loads(s.makefile().readline())


# Reads or replaces a login's authorized_keys.  Always run as that login, never
# as root, so nothing in its home folder can point root at another file.
KEYFILE = r"""
import os, sys
os.umask(0o077)
d = os.path.join(sys.argv[2], ".ssh"); p = os.path.realpath(os.path.join(d, "authorized_keys"))
if sys.argv[1] == "read":
    if os.path.exists(p):
        with open(p, errors="replace") as f: sys.stdout.write(f.read(200000))
else:
    os.makedirs(d, 0o700, exist_ok=True)
    with open(p + ".new", "w") as f:
        f.write(sys.stdin.read()); f.flush(); os.fsync(f.fileno())
    os.replace(p + ".new", p)
"""


# ---------------------------------------------------------------- web relay

def manual(name, token):
    """A manual page, for people who are signed in"""
    def page(status, text):
        sys.stdout.write(f"Status: {status}\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n\r\n{text}")
    def note(status, text):
        page(status, '<!doctype html><meta name="viewport" content="width=device-width"><title>Manual</title>'
             f'<body style="font:17px/1.5 system-ui;max-width:40em;margin:3em auto;padding:0 1em"><p>{text}</p>')
    try:
        rank = ask({"whoami": token})["body"].get("rank", -1)
    except (OSError, ValueError):
        return note("503 Service Unavailable", "The account service isn't running. Try again in a minute.")
    if rank < 0:
        sys.stdout.write(f"Status: 302 Found\r\nLocation: /account/?next={name}\r\nCache-Control: no-store\r\n\r\n")
    elif name == "control" and rank < 2:
        note("403 Forbidden", 'This manual is for control operators. See the <a href="/manual/user.html">repeater manual</a>.')
    else:
        try:
            with open(f"/var/lib/app_rpt__ultra/manual/{name}.html") as f:
                text = f.read()
        except OSError:
            return note("404 Not Found", "There is no manual here yet.")
        page("200 OK", text)


def allmon3(raw, env):
    """A command from Allmon3's page: pass it on if the service says so"""
    def reply(kind, text):
        sys.stdout.write("Status: 200 OK\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n\r\n" + json.dumps({kind: text}))
    here = "https://" + env.get("HTTP_HOST", "")
    if env.get("REQUEST_METHOD") != "POST" or env.get("HTTP_ORIGIN", here) != here or env.get("HTTPS") != "on":
        return reply("SECURITY", "Open this page with https:// to send commands.")
    q = urllib.parse.parse_qs(raw[:4096].decode("utf-8", "replace"))
    node, cmd = q.get("node", [""])[0], q.get("cmd", [""])[0]
    jar = dict(c.strip().partition("=")[::2] for c in env.get("HTTP_COOKIE", "").split(";"))
    try:
        a = ask({"allmon3": [node, cmd], "session": jar.get("ultra_account"), "ip": env.get("REMOTE_ADDR", "")})
    except (OSError, ValueError):
        return reply("ERROR", "Commands are sent from the hub's page. If this is the hub, its account service isn't running.")
    if a["status"] != "200 OK":
        return reply("SECURITY", a["body"]["error"])
    try:
        c = http.client.HTTPConnection("127.0.0.1", 16080, timeout=30)
        c.request("POST", "/cmd", urllib.parse.urlencode({"node": node, "cmd": a["body"]["cmd"]}),
                  {"Content-Type": "application/x-www-form-urlencoded", "Cookie": "AIOHTTP_SESSION=" + jar.get("AIOHTTP_SESSION", "")})
        a = c.getresponse()
        # Without a session of its own it fails instead of saying so
        r = json.loads(a.read()) if a.status == 200 else {"ERROR": "user not authorized"}
    except (OSError, ValueError, http.client.HTTPException):
        return reply("ERROR", "Allmon3 didn't answer. Try again, or sign in again.")
    if r.get("ERROR") == "user not authorized":
        return reply("SECURITY", 'Allmon3 has signed you out. <a href="/account/?next=allmon3">Sign in again</a>.')
    for kind in ("SUCCESS", "ERROR"):
        if kind in r:
            return reply(kind, str(r[kind]))
    reply("ERROR", "Allmon3 didn't answer. Try again.")


def web():
    def reply(status, body, cookie=None):
        sys.stdout.write(f"Status: {status}\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n"
                         + (f"Set-Cookie: {cookie}\r\n" if cookie else "") + "\r\n" + json.dumps(body))
        sys.exit(0)
    env = os.environ
    # All of it, or Apache cuts the answer short (LimitRequestBody keeps it small)
    raw = sys.stdin.buffer.read()
    if env.get("SCRIPT_NAME") == "/allmon3/master/cmd":
        return allmon3(raw, env)
    m = re.search(r"(?:^|;\s*)ultra_account=([\w-]{20,80})", env.get("HTTP_COOKIE", ""))
    p = re.fullmatch(r"/manual/(user|control)\.html", env.get("SCRIPT_NAME", ""))
    if p and env.get("HTTPS") == "on":
        return manual(p[1], m and m[1])
    # Other sites' pages can't set this header
    if env.get("REQUEST_METHOD") != "POST" or env.get("HTTP_X_ACCOUNT") != "1" or env.get("HTTPS") != "on":
        reply("403 Forbidden", {"error": "Not from the account page."})
    try:
        body = json.loads(raw) if len(raw) <= MAXREQ else None
        assert isinstance(body, dict)
    except (ValueError, AssertionError):
        reply("400 Bad Request", {"error": "Bad request."})
    try:
        a = ask({"web": body, "ip": env.get("REMOTE_ADDR", ""), "session": m and m[1]})
    except (OSError, ValueError):
        reply("503 Service Unavailable", {"error": "The account service isn't running. Try again in a minute."})
    reply(a["status"], a["body"], a.get("cookie"))


# ---------------------------------------------------------------- service

class Refused(Exception):
    def __init__(self, text, status="400 Bad Request", **more):
        self.status, self.body = status, {"error": text, **more}


def now():
    return int(time.time())


def digest(s):
    return hashlib.sha256(s.encode()).hexdigest()


def write(path, text, mode=0o600, uid=0, gid=0):
    """Replace a file in one step, never leaving it readable to others"""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w") as f:
            os.fchown(fd, uid, gid)
            os.fchmod(fd, mode)
            f.write(text)
            f.flush()
            os.fsync(fd)
        os.replace(tmp, path)
    except BaseException:
        os.unlink(tmp)
        raise


def code(groups=2):
    """A one-time code without look-alike characters"""
    a = "23456789ABCDEFGHJKMNPQRSTVWXYZ"
    return "-".join("".join(secrets.choice(a) for _ in range(5)) for _ in range(groups))


def plain(s):
    return re.sub(r"[^A-Z0-9]", "", str(s).upper())


def totp(secret, step):
    key = base64.b32decode(secret.upper() + "=" * (-len(secret) % 8))
    h = hmac.new(key, struct.pack(">Q", step), hashlib.sha1).digest()
    o = h[-1] & 15
    return "%06d" % ((struct.unpack(">I", h[o:o + 4])[0] & 0x7FFFFFFF) % 1000000)


class Accounts:
    ALLMON, RADIO = "/etc/allmon3/users", "/etc/asterisk/rpt_auth.conf"
    SESSION = 12 * 3600

    def __init__(self):
        import argon2
        self.argon = argon2.PasswordHasher(type=argon2.Type.ID)
        self.nobody = self.argon.hash(secrets.token_hex(8))
        self.hashing = threading.BoundedSemaphore(3)
        self.lock = threading.RLock()
        self.sessions, self.tries, self.used, self.jobs = {}, {}, {}, queue.Queue()
        os.makedirs(DIR, mode=0o700, exist_ok=True)
        os.chmod(DIR, 0o700)
        self.file, self.logfile = f"{DIR}/accounts.json", f"{DIR}/log.jsonl"
        if os.path.exists(self.file):
            with open(self.file) as f:
                self.db = json.load(f)      # unreadable: stop, rather than start empty
        else:
            # Everybody who could use Allmon3 keeps their password and what they could do
            self.db = {c: self.account(h, "power") for c, h in self.allmon().items() if self.callsign(c, True) == c}
            self.save()
            self.log("setup", "", f"{len(self.db)} imported from Allmon3")
        threading.Thread(target=self.worker, daemon=True).start()
        self.publish()

    @staticmethod
    def account(hash=None, level="user", status="active", **more):
        return {"hash": hash, "level": level, "status": status, "name": "", "email": "", "phone": "", "created": now(), **more}

    def save(self):
        write(self.file, json.dumps(self.db, indent=1))

    def log(self, what, who, detail="", by=""):
        with open(os.open(self.logfile, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600), "a") as f:
            f.write(json.dumps([now(), what, who, detail, by]) + "\n")

    def history(self):
        try:
            with open(self.logfile) as f:
                return [json.loads(x) for x in f.readlines()[-200:]][::-1]
        except OSError:
            return []

    # ---- checks

    @staticmethod
    def callsign(s, quiet=False):
        s = str(s or "").strip().upper()
        if re.fullmatch(r"[A-Z0-9]{3,8}", s) and re.search(r"\d", s) and re.search(r"[A-Z]", s):
            return s
        if quiet:
            return None
        raise Refused("Enter your callsign, without a / or suffix.")

    @staticmethod
    def text(s, limit, what):
        s = " ".join(str(s or "").split())
        if len(s) > limit or not s.isprintable():
            raise Refused(f"{what} is too long or has characters that can't be used.")
        return s

    @classmethod
    def email(cls, s):
        s = cls.text(s, 120, "The email address")
        if s and not re.fullmatch(r"[^\s@<>\",;:]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+", s, re.A):
            raise Refused("That email address doesn't look right.")
        return s

    @classmethod
    def phone(cls, s):
        s = cls.text(s, 30, "The phone number")
        n = len(re.sub(r"\D", "", s))
        if s and (not re.fullmatch(r"[0-9 ().+x-]+", s, re.A) or not 10 <= n <= 20):
            raise Refused("Enter the phone number with its area code.")
        return s

    def details(self, q, blank):
        """Name, email address and phone number; only some people may leave them empty"""
        d = {"name": self.text(q.get("name"), 60, "The name"), "email": self.email(q.get("email")), "phone": self.phone(q.get("phone"))}
        if not blank and not all(d.values()):
            raise Refused("Enter your name, email address and phone number.")
        return d

    @staticmethod
    def newpassword(p, call):
        if not isinstance(p, str) or not 10 <= len(p) <= 200:
            raise Refused("Use a password of at least 10 characters. A few words together work well.")
        if call.lower() in p.lower() and len(p) < 16 or len(set(p)) < 5:
            raise Refused("That password is too easy to guess.")
        return p

    def throttle(self, key, limit, seconds, count=True):
        """Refuse after `limit` tries in `seconds`"""
        with self.lock:
            t = now()
            if len(self.tries) > 5000:
                self.tries = {k: v for k, v in self.tries.items() if v and v[-1] > t - 3600}
            seen = self.tries[key] = [x for x in self.tries.get(key, []) if x > t - seconds]
            if len(seen) >= limit:
                raise Refused(f"Too many tries. Wait {max(1, (seen[0] + seconds - t + 59) // 60)} minutes.", "429 Too Many Requests")
            if count:
                seen.append(t)

    def password(self, hash, p):
        import argon2
        with self.hashing:
            try:
                return self.argon.verify(hash or self.nobody, str(p)[:200]) and bool(hash)
            except (argon2.exceptions.VerificationError, argon2.exceptions.InvalidHash):
                return False

    def hash(self, p):
        with self.hashing:
            return self.argon.hash(p)

    def once(self, a, kind, given):
        """Check a one-time code and use it up"""
        c = a.get(kind)
        if c and c["until"] > now() and hmac.compare_digest(c["code"], digest(plain(given))):
            del a[kind]
            return True
        return False

    def give(self, a, kind, hours):
        c = code()
        a[kind] = {"code": digest(plain(c)), "until": now() + hours * 3600}
        return c

    # ---- the radio login (rpt_auth.conf, through authkeeper.sh)

    def radio(self):
        """{callsign: (ID, secret)}, and the IDs in use"""
        who, ids, on = {}, set(), False
        try:
            with open(self.RADIO) as f:
                for line in f:
                    if line.startswith("["):
                        on = line.startswith("[users]")
                    m = on and re.match(r"(\d{4})\s*=\s*([A-Za-z2-7]+)[^;]*(?:;\s*(\S+))?", line)
                    if m:
                        ids.add(m[1])
                        if m[3]:
                            who[m[3].upper()] = (m[1], m[2])
        except OSError:
            pass
        return who, ids

    def checkcode(self, call, given):
        """The current 6-digit code, each good once"""
        self.throttle(("code", call), 6, 900)
        secret = self.radio()[0].get(call, (None, None))[1]
        given = re.sub(r"\D", "", str(given))
        t = now() // 30
        for step in (t, t - 1, t + 1):
            if secret and hmac.compare_digest(totp(secret, step), given) and step > self.used.get(call, 0):
                self.used[call] = step
                self.tries.pop(("code", call), None)
                return True
        return False

    def worker(self):
        """authkeeper.sh waits for a quiet moment to reload app_rpt; nobody else should have to"""
        while True:
            call, args, stdin = self.jobs.get()
            try:
                r = subprocess.run([f"{BIN}/authkeeper.sh", *args], input=stdin, text=True, capture_output=True, timeout=900)
                error = "" if r.returncode == 0 else (r.stderr.strip().splitlines() or ["failed"])[-1][:200]
            except (OSError, subprocess.SubprocessError) as x:
                error = type(x).__name__
            with self.lock:
                self.log("radio", call, f"{args[0]} {args[1]}: " + (error or "done"))
                if call in self.db:
                    self.db[call].pop("radio_error", None)
                    if error:
                        self.db[call]["radio_error"] = error
                    self.save()
            self.publish()

    def unradio(self, call, by):
        who = self.radio()[0]
        if call in who:
            if len(self.radio()[1]) == 1 and os.path.exists(FLAG):
                raise Refused(f"{call} has the only authenticator, so nobody could use the locked commands. Set up another one first.")
            self.jobs.put((call, ["deluser", who[call][0]], None))
            self.log("authenticator removed", call, "", by)

    # ---- Allmon3 and the child nodes

    def allmon(self):
        try:
            with open(self.ALLMON) as f:
                return dict(x.rstrip("\n").split("|", 1) for x in f.readlines()[1:] if "|" in x)
        except OSError:
            return {}

    def sync(self, gone=()):
        """Write Allmon3's users from the accounts; others in its file are left alone"""
        if not os.path.exists(self.ALLMON):
            return
        old = self.allmon()
        new = {u: h for u, h in old.items() if u not in gone and u not in self.db}
        for c, a in self.db.items():
            if a["status"] == "active" and a["hash"] and LEVELS.index(a["level"]) >= 1:
                new[c] = a["hash"]
        if new != old:
            st = os.stat(self.ALLMON)
            write(self.ALLMON, "user|pass\n" + "".join(f"{u}|{h}\n" for u, h in new.items()), st.st_mode & 0o777, st.st_uid, st.st_gid)
            # Signs everybody out of Allmon3
            subprocess.run(["systemctl", "reload", "allmon3"], capture_output=True)
        self.publish()

    def publish(self):
        """What the child nodes copy"""
        try:
            gid = pwd.getpwnam("asterisk").pw_gid
            d = f"{BACKUPS}/accounts"
            os.makedirs(d, mode=0o750, exist_ok=True)
            os.chown(d, 0, gid)
            os.chmod(d, 0o750)
            for src, name in ((self.ALLMON, "allmon3-users"), (self.RADIO, "rpt_auth.conf")):
                if os.path.exists(src):
                    with open(src) as f:
                        write(f"{d}/{name}", f.read(), 0o640, 0, gid)
            for name in ("autodialers", "mailboxes"):   # the emergency list is copied anyway
                if os.path.exists(f"{DIR}/{name}.shared"):
                    write(f"{d}/{name}.txt", self.readlist(name), 0o640, 0, gid)
            write(f"{d}/locked", "1\n" if os.path.exists(FLAG) else "0\n", 0o640, 0, gid)
        except (OSError, KeyError) as x:
            print(f"accounts not published for the child nodes: {x}", file=sys.stderr, flush=True)

    # ---- email, if set up

    def mailconf(self):
        try:
            with open(f"{DIR}/mail.json") as f:
                return json.load(f)
        except (OSError, ValueError):
            return None

    # Warnings from warnkeeper.sh: what the e-mail says
    WARNINGS = {
        "litz": ("LiTZ emergency alert on node {n}", "Someone sent Long Tone Zero on node {n} at {t}.\nListen for a callsign in the recordings: {u}/recordings/#{n}"),
        "login": ("Intruder alert on node {n}", "Too many wrong control operator codes on node {n} at {t}{who}.\nThe recordings: {u}/recordings/#{n}"),
        "web": ("Intruder alert on the account page", "Too many wrong passwords or codes on the account page at {t}{who}."),
        "power": ("Low power on node {n}", "Node {n} has had too little voltage for 10 minutes, as of {t}. Check its power supply and cable: it can lock up or damage its memory card."),
        "heat": ("Node {n} is too hot", "The processor of node {n} was at {d} degrees C at {t}. Check its fan and where it is."),
        "disk": ("The disk of node {n} is almost full", "A disk of node {n} was {d}% full at {t}. Recordings and logs stop when it is full."),
        "silent": ("Node {n} has gone silent", "Node {n} hasn't been in touch with its hub for 20 minutes, as of {t}. It may have no power or no Internet."),
    }

    def warned(self, kind, node, epoch, detail):
        """E-mail the administrators; Long Tone Zero once in 10 minutes for each node"""
        c = self.mailconf()
        if not c or kind not in self.WARNINGS or not re.fullmatch(r"\d{4,7}", node):
            return {"text": "Not e-mailed."}
        if kind == "litz":
            try:
                self.throttle(("litz", node), 1, 600)
            except Refused:
                return {"text": "Not e-mailed again yet."}
        t = time.localtime(int(epoch))
        when = time.strftime("%-I:%M ", t) + ("a.m." if t.tm_hour < 12 else "p.m.") + time.strftime(" on %A, %B %-d", t)
        call, _, ip = detail.partition(",")
        who = f" (for {call}, from {ip})" if ip else f" (user {self.radioname(call)})" if call.isdigit() else ""
        subject, body = (x.format(n=node, t=when, u=c["url"], d=detail, who=who) for x in self.WARNINGS[kind])
        n = sum(self.mail(a["email"], subject, f"{body}\n\nThis is also in mailbox 99.", 5) for a in self.db.values()
                if a["level"] == "administrator" and a["status"] == "active")
        self.log("warning", node, f"{kind}, {n} e-mailed")
        return {"text": f"{n} e-mailed."}

    def radioname(self, id):
        return next((f"{id}, {c}" for c, r in self.radio()[0].items() if r and str(r[0]) == id), id)

    def intruder(self, call, ip):
        threading.Thread(target=lambda: subprocess.run([f"{BIN}/warnkeeper.sh", "web", call, ip], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120), daemon=True).start()

    def mail(self, to, subject, body, tries=1):
        c = self.mailconf()
        if not c or not to:
            return False
        def send(left=tries):
            try:
                m = EmailMessage()
                m["From"], m["To"], m["Subject"] = c["from"], to, subject
                m.set_content(body + f"\n\n{c['url']}/account/\n")
                tls = ssl.create_default_context()
                if int(c["port"]) == 465:
                    s = smtplib.SMTP_SSL(c["host"], 465, timeout=30, context=tls)
                else:
                    s = smtplib.SMTP(c["host"], int(c["port"]), timeout=30)
                    s.starttls(context=tls)
                with s:
                    s.login(c["user"], c["password"])
                    s.send_message(m)
            except (OSError, smtplib.SMTPException) as x:
                self.log("email failed", "", type(x).__name__)
                if left > 1:
                    time.sleep(60)
                    send(left - 1)
        threading.Thread(target=send, daemon=True).start()
        return True

    # ---- sessions

    def me(self, s):
        a = self.db[s["call"]]
        who = self.radio()[0].get(s["call"])
        rank = LEVELS.index(a["level"])
        return {"call": s["call"], "name": a["name"], "email": a["email"], "phone": a.get("phone", ""), "level": a["level"], "rank": rank,
                "radio": who and who[0], "node": NODE, "verified": s["verified"],
                "radio_error": a.get("radio_error"), "locked": os.path.exists(FLAG),
                "box": self.boxof(s["call"], self.boxes()[1]),
                "waiting": sum(x["status"] == "pending" for x in self.db.values()) if rank == 3 else 0}

    def session(self, token):
        s = self.sessions.get(digest(token)) if token else None
        if s and s["seen"] > now() - self.SESSION and self.db.get(s["call"], {}).get("status") == "active":
            s["seen"] = now()
            return s
        raise Refused("Sign in first.", "401 Unauthorized")

    # ---- commands from Allmon3

    # What it can send, matched whole; N is the node.  Anything else is refused.
    # app_rpt's "rpt cmd" can also run programs ("cmd"), so only these actions.
    VIEWS = (r"rpt (stats|lstats|nodes|xnode) N", r"rpt status N \d{4} !", r"rpt localnodes", r"rpt show (variables|channels) N",
             r"iax2 show (registry|netstats|channels)", r"core show (uptime|version|channels|calls)( verbose| concise| seconds)?",
             r"database show (allowlist|denylist)(/N)?")
    DIRECT = (r"rpt cmd N (cop|ilink|status|remote) \d{1,3}( [\w.,!/*#-]+)?",
              r"database put (allowlist|denylist)/N \d+ (\w+|\"[\w .,:'()/-]*\")", r"database del (allowlist|denylist)/N \d+")

    def locked(self, digits):
        """Whether these digits run a *C0 to *C9 command, also by way of a macro (*50...)"""
        try:
            with open("/etc/asterisk/rpt.conf", errors="replace") as f:
                found = re.findall(r"^(\d+)[ \t]*=[ \t]*([^;\n]*)", f.read(), re.M)
        except OSError:
            found = []
        macros = {}
        for n, what in found:
            macros[n] = macros.get(n, "") + " " + what
        for depth in range(5):
            # In a macro, *MC... is there on purpose: open to everyone (authkeeper.sh)
            if re.search(r"\*C(?![A-D])" if depth else r"\*(MC|C(?![A-D]))", digits):
                return True
            more = " ".join(macros.get(n, "") for n in re.findall(r"\*50(\d+)", digits))
            if not more:
                return False
            digits = more.upper()
        return True

    def allmon3(self, node, cmd, token, ip):
        """Check a command from Allmon3 and return it as it should be sent"""
        node, cmd = str(node), " ".join(str(cmd).split())
        if not any(a["level"] == LEVELS[3] and a["status"] == "active" for a in self.db.values()):
            return {"cmd": cmd}
        try:
            s = self.session(token)
        except Refused:
            raise Refused('To send commands, <a href="/account/?next=allmon3">sign in on the account page</a>.', "401 Unauthorized")
        rank = LEVELS.index(self.db[s["call"]]["level"])
        def fits(patterns):
            return any(re.fullmatch(p.replace("N", node), cmd, re.A) for p in patterns)
        # Each one starts a new command, so two requests can't be put together
        m = re.fullmatch(r"rpt fun (\d+) ((\*[0-9A-D]+#?)+)", cmd, re.A | re.I)
        fun = m and m[1] == node and m[2].upper()
        view = re.fullmatch(r"\d{4,7}", node, re.A) and fits(self.VIEWS)
        try:
            if rank < 1:
                raise Refused("Your account can't send commands.")
            if not re.fullmatch(r"\d{4,7}", node, re.A) or not (view or fun or fits(self.DIRECT)):
                raise Refused("That command can't be sent from here.")
            if not view and (not fun or self.locked(fun)):
                if rank < 2:
                    raise Refused("That command is for control operators.")
                if not s["verified"]:
                    raise Refused('That command needs your authenticator. <a href="/account/">Set it up, or sign in again with its code</a>.')
        except Refused as x:
            self.weblog(node, s["call"], "refused", fun or cmd)
            raise Refused(x.body["error"], "403 Forbidden")
        if not view:
            self.weblog(node, s["call"], "", fun or cmd)
        return {"cmd": f"rpt fun {node} {fun}" if fun else cmd}

    def weblog(self, node, call, result, what):
        """For recordkeeper.sh, which puts it in the command log.  No login codes or phone numbers."""
        what = re.sub(r"(\*CA|\*A|\*60|\*9)[0-9]+", r"\1...", what)
        row = "\t".join([str(now()), re.sub(r"\D", "", node)[:7] or "0", call, result, re.sub(r"[^ -~]", "?", what)[:80]]) + "\n"
        with self.lock:
            try:
                with open(WEBLOG) as f:
                    old = f.readlines()
            except OSError:
                old = []
            write(WEBLOG, "".join(old[-1999:] + [row]), 0o640, 0, grp.getgrnam("asterisk").gr_gid)

    def signout(self, call, but=None):
        self.sessions = {k: s for k, s in self.sessions.items() if s["call"] != call or s is but}

    # ---- requests from the page

    def web(self, q, ip, token):
        do = str(q.get("do"))
        f = getattr(self, "do_" + do, None) if re.fullmatch(r"[a-z_]+", do) else None
        if f:
            return f(q, ip, token)
        s = self.session(token)
        f = getattr(self, "my_" + do, None)
        if f:
            return f(q, s)
        f, need = getattr(self, "admin_" + do, None), 3
        if not f:
            f, need = getattr(self, "ops_" + do, None), 2
        if not f:
            raise Refused("Unknown request.")
        if LEVELS.index(self.db[s["call"]]["level"]) < need:
            raise Refused("Your account can't do that.", "403 Forbidden")
        if not s["verified"]:
            raise Refused("Set up your authenticator first, or sign in again with its code.", "403 Forbidden", verify=True)
        with self.lock:
            return f(q, s["call"])

    def do_login(self, q, ip, token):
        call = self.callsign(q.get("call"))
        try:
            self.throttle(("ip", ip), 30, 900)
            self.throttle(("login", call, ip), 6, 900)
            self.throttle(("login", call), 60, 900)
        except Refused:
            self.intruder(call, ip)
            raise
        a = self.db.get(call, {})
        if not self.password(a.get("hash"), q.get("password")):
            raise Refused("Wrong callsign or password.", "403 Forbidden")
        if a["status"] != "active":
            raise Refused("Your request is still waiting for an administrator.", "403 Forbidden")
        verified = False
        if call in self.radio()[0]:
            given, setup = str(q.get("code") or ""), a.get("setup")
            if not given:
                raise Refused("Enter the code from your authenticator.", "403 Forbidden", code=True)
            # A setup code gets someone with a lost phone in, but only to set up a new one
            if not (setup and setup["until"] > now() and hmac.compare_digest(setup["code"], digest(plain(given)))):
                if not self.checkcode(call, given):
                    raise Refused("That code is wrong. Wait for the next one and try again.", "403 Forbidden", code=True)
                verified = True
        t = secrets.token_urlsafe(32)
        with self.lock:
            self.tries.pop(("login", call, ip), None)
            self.sessions = {k: s for k, s in self.sessions.items() if s["seen"] > now() - self.SESSION}
            s = self.sessions[digest(t)] = {"call": call, "seen": now(), "verified": verified}
            a["last"] = now()
            self.save()
        return self.me(s), f"ultra_account={t}; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age={self.SESSION}"

    def do_logout(self, q, ip, token):
        if token:
            self.sessions.pop(digest(token), None)
        return {}, "ultra_account=; Path=/; Secure; HttpOnly; SameSite=Strict; Max-Age=0"

    def do_register(self, q, ip, token):
        call, d, why = self.callsign(q.get("call")), self.details(q, False), self.text(q.get("why"), 300, "Your note")
        member = q.get("member")
        if member not in ("yes", "no"):
            raise Refused("Say whether you're a club member.")
        p = self.newpassword(q.get("password"), call)
        self.throttle(("register", ip), 5, 3600)
        h = self.hash(p)
        with self.lock:
            if call in self.db:
                raise Refused(f"{call} already has an account or a request. If you forgot the password, use \"Forgot password\".")
            if sum(a["status"] == "pending" for a in self.db.values()) >= 50:
                raise Refused("Too many requests are waiting. Try again another day.")
            self.db[call] = self.account(h, "user", "pending", why=why, member=member) | d
            self.save()
            self.log("requested", call, ip)
            for a in self.db.values():
                if a["level"] == "administrator" and a["status"] == "active":
                    self.mail(a["email"], f"{call} asks for an account", f"{d['name']} ({call}) asks for an account.\n{d['email']}\n{d['phone']}\nClub member: {member}\n\n{why}")
        return {"mail": bool(self.mailconf())}

    def do_forgot(self, q, ip, token):
        call = self.callsign(q.get("call"))
        self.throttle(("forgot", ip), 5, 3600)
        self.throttle(("forgot", call), 3, 3600)
        with self.lock:
            a = self.db.get(call)
            if self.mailconf() and a and a["status"] == "active" and a["email"]:
                c = self.give(a, "reset", 1)
                self.save()
                self.mail(a["email"], "Your password reset code", f"The code to set a new password for {call} is:\n\n    {c}\n\nIt works for one hour. If you didn't ask for it, ignore this message.")
        # The same answer for everybody
        return {"mail": bool(self.mailconf())}

    def do_reset(self, q, ip, token):
        call = self.callsign(q.get("call"))
        self.throttle(("reset", ip), 10, 900)
        self.throttle(("reset", call), 10, 900)
        p = self.newpassword(q.get("password"), call)
        with self.lock:
            a = self.db.get(call)
            if not a or not self.once(a, "reset", q.get("code")):
                raise Refused("That code is wrong or too old.")
            self.save()
        self.setpassword(call, p)
        self.log("password reset", call, ip)
        return {}

    def setpassword(self, call, p, keep=None):
        h = self.hash(p)
        with self.lock:
            self.db[call]["hash"] = h
            self.signout(call, keep)
            self.save()
            self.sync()

    def my_me(self, q, s):
        return self.me(s)

    def my_boxes(self, q, s):
        """Everybody's mailbox, for everybody who is signed in: no email addresses or phone numbers"""
        return {"boxes": [[k, v, self.db.get(self.owner(v), {}).get("name", "")] for k, v in sorted(self.boxes()[1].items())]}

    def my_password(self, q, s):
        self.throttle(("login", s["call"]), 60, 900)
        self.throttle(("change", s["call"]), 6, 900)
        if not self.password(self.db[s["call"]]["hash"], q.get("old")):
            raise Refused("Your current password is wrong.")
        self.setpassword(s["call"], self.newpassword(q.get("password"), s["call"]), s)
        self.log("password changed", s["call"])
        return {}

    def my_details(self, q, s):
        d = self.details(q, LEVELS.index(self.db[s["call"]]["level"]) >= 2)
        if not self.password(self.db[s["call"]]["hash"], q.get("old")):
            self.throttle(("change", s["call"]), 6, 900)
            raise Refused("Your current password is wrong.")
        with self.lock:
            self.db[s["call"]].update(d)
            self.save()
        return self.me(s)

    def my_enroll(self, q, s):
        """Show a new key.  Needs a setup code or, to replace one, the current 6-digit code"""
        call = s["call"]
        a = self.db[call]
        if LEVELS.index(a["level"]) < 2:
            raise Refused("Control operators only.", "403 Forbidden")
        self.throttle(("enroll", call), 8, 900)
        who, ids = self.radio()
        with self.lock:
            if not (self.once(a, "setup", q.get("code")) or call in who and self.checkcode(call, q.get("code"))):
                raise Refused("That code is wrong or too old." + ("" if call in who else " Ask an administrator for a setup code."))
            self.save()
        secret = base64.b32encode(secrets.token_bytes(20)).decode()
        new = who[call][0] if call in who else next(i for i in iter(lambda: "%04d" % (1000 + secrets.randbelow(9000)), None) if i not in ids)
        s["enroll"] = {"secret": secret, "until": now() + 900}
        issuer = f"Node%20{NODE}"
        uri = f"otpauth://totp/{issuer}:{call}?secret={secret}&issuer={issuer}&algorithm=SHA1&digits=6&period=30"
        try:
            svg = subprocess.run(["qrencode", "-t", "SVG", "-m", "3", "-o", "-"], input=uri.encode(), capture_output=True, timeout=10).stdout
        except (OSError, subprocess.SubprocessError):
            svg = b""
        return {"id": new, "fixed": call in who, "secret": secret, "uri": uri, "qr": base64.b64encode(svg).decode()}

    def my_enrolled(self, q, s):
        """Keep the new key, once the app proves it has it"""
        call, e, id = s["call"], s.get("enroll"), str(q.get("id", ""))
        if not e or e["until"] < now():
            raise Refused("That took too long. Start again with a new setup code.")
        if LEVELS.index(self.db[call]["level"]) < 2:
            raise Refused("Control operators only.", "403 Forbidden")
        self.throttle(("enrolled", call), 10, 900)
        t, given = now() // 30, re.sub(r"\D", "", str(q.get("code")))
        step = next((x for x in (t, t - 1, t + 1) if hmac.compare_digest(totp(e["secret"], x), given)), None)
        if not step:
            raise Refused("That code is wrong. Check that your phone's clock is set automatically, and try the next code.")
        with self.lock:
            who, ids = self.radio()
            if not re.fullmatch(r"\d{4}", id, re.A):
                raise Refused("The ID must be 4 digits.")
            if call in who and who[call][0] != id or call not in who and id in ids:
                raise Refused("Choose another ID.")
            del s["enroll"]
            self.used[call], s["verified"] = step, True
            self.jobs.put((call, ["setuser", id, call], e["secret"] + "\n"))
            self.log("authenticator set up", call, f"ID {id}", call)
        return {"id": id}

    # ---- control operators: the autodialer and mailbox lists

    LISTS = {"autodialers": (3, "autodialer"), "mailboxes": (2, "mailbox"), "emergency_autodialers": (2, "emergency")}

    @staticmethod
    def readlist(name):
        try:
            with open(f"{LIB}/{name}.txt") as f:
                return f.read()
        except FileNotFoundError:
            return ""

    def ops_lists(self, q, by):
        out = {}
        for name in self.LISTS:
            raw = self.readlist(name)
            rows = [x.split(None, 1 if name == "mailboxes" else 2) for x in raw.splitlines() if re.match(r"\s*\d", x)]
            out[name] = {"rows": [[*(y.strip() for y in r), "", ""][:2 if name == "mailboxes" else 3] for r in rows], "seen": digest(raw)}
        return out

    def ops_savelist(self, q, by):
        name, rows = q.get("name"), q.get("rows")
        if name not in self.LISTS or not isinstance(rows, list) or len(rows) > 200:
            raise Refused("Bad request.")
        if name.startswith("emergency") and self.db[by]["level"] != "administrator":
            raise Refused("Only administrators can change the emergency numbers.", "403 Forbidden")
        raw = self.readlist(name)
        if digest(raw) != q.get("seen"):
            raise Refused("Someone else changed this list since you opened it. Open it again.")
        old = {x.split()[0]: " ".join(x.split()[1:]) for x in raw.splitlines() if re.match(r"\s*\d", x)}
        width, new = self.LISTS[name][0], {}
        for r in rows:
            r = [" ".join(str(x).split()) for x in r] if isinstance(r, list) else []
            if len(r) != (2 if name == "mailboxes" else 3):
                raise Refused("Bad request.")
            slot = r[0]
            if not re.fullmatch(r"\d{%d}" % width, slot, re.A):
                raise Refused(f"Slot \"{slot}\" must be {width} digits.")
            if slot in new:
                raise Refused(f"Slot {slot} is there twice.")
            if name == "mailboxes":
                r[1] = self.boxname(r[1])
                if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9/ ]{0,39}", r[1]):
                    raise Refused(f"Mailbox {slot} needs a callsign or a name, with only letters, digits and spaces.")
                if r[1].upper() in [x.upper() for x in new.values()]:
                    raise Refused(f"{r[1]} has two mailboxes.")
            else:
                r[1] = re.sub(r"[ ().+-]", "", r[1])
                if not re.fullmatch(r"\d{7,15}", r[1], re.A):
                    raise Refused(f"Slot {slot} needs a phone number of 7 to 15 digits.")
                if r[1].endswith("5551212") and " ".join(r[1:]) != old.get(slot):
                    raise Refused(f"Slot {slot} has an example number.")
                if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9 ]{0,39}", r[2]):
                    raise Refused(f"Slot {slot} needs a name, with only letters, digits and spaces.")
            new[slot] = " ".join(r[1:])
        if name == "mailboxes":
            if self.db[by]["level"] != "administrator" and any(self.boxname(old.get(k, "")) != new.get(k, "") for k in ("00", "99")):
                raise Refused("Only administrators can change mailboxes 00 and 99. Use 01 to 98.", "403 Forbidden")
            for slot in self.waiting() & {k for k, v in old.items() if new.get(k) != self.boxname(v)}:
                raise Refused(f"Mailbox {slot} still has mail for {old[slot]}. Clear it on the radio with *53{slot} first.")
        # The name is said on the air before the call, so it must be sayable
        if name != "mailboxes":
            for slot, v in new.items():
                if v != old.get(slot):
                    say = v.split()[1:]
                    with tempfile.TemporaryDirectory() as d:
                        r = subprocess.run([f"{BIN}/saymsg.sh", "-f", f"{d}/x", *say], capture_output=True, text=True, timeout=20)
                    if r.returncode:
                        raise Refused(f"The repeater can't say the name for slot {slot}. Use callsigns, letters, digits or common words.")
        self.savelist(name, raw, old, new, by)
        return self.ops_lists(q, by)

    def savelist(self, name, raw, old, new, by):
        user = pwd.getpwnam("asterisk")
        head = [x for x in raw.splitlines() if not re.match(r"\s*\d", x) and x.strip()]
        write(f"{LIB}/{name}.txt", "".join(x + "\n" for x in head + [f"{k} {v}" for k, v in sorted(new.items())]), 0o644, user.pw_uid, user.pw_gid)
        changed = sorted(k for k in {*old, *new} if old.get(k) != new.get(k))
        self.log(f"{self.LISTS[name][1]} list saved", "", "slots " + ", ".join(changed) if changed else "no changes", by)
        if name == "mailboxes":
            freed = {**self.freed(), **{k: now() for k in old if k not in new}}
            write(f"{DIR}/freed.json", json.dumps({k: t for k, t in freed.items() if k not in new}))
        with open(f"{DIR}/{name}.shared", "w"):
            pass
        self.publish()

    @staticmethod
    def waiting():
        """Mailboxes with mail on this node"""
        try:
            with open(f"{LIB}/mailindex.txt") as f:
                return {x.split()[0] for x in f if re.match(r"\d\d \d\d [\dA-D] \d+", x)}
        except OSError:
            return set()

    @staticmethod
    def freed():
        try:
            with open(f"{DIR}/freed.json") as f:
                return json.load(f)
        except (OSError, ValueError):
            return {}

    def boxes(self):
        raw = self.readlist("mailboxes")
        return raw, {x.split()[0]: self.boxname(x.split(None, 1)[1]) for x in raw.splitlines() if re.match(r"\s*\d\d\s+[^\s#]", x)}

    @staticmethod
    def boxname(s):
        """As typed, but callsigns (anything with a digit) in capitals: small letters are said as words"""
        return " ".join(w.upper() if re.search(r"\d", w) else w for w in s.split("#")[0].split())

    @staticmethod
    def owner(name):
        """"W1AW", "W1AW mobile" and "W1AW/M" are all W1AW's"""
        return re.split(r"[ /]", name)[0].upper()

    @classmethod
    def boxof(cls, call, boxes):
        return next((k for k, v in sorted(boxes.items()) if v.upper() == call), None) or next((k for k, v in sorted(boxes.items()) if cls.owner(v) == call), None)

    def givebox(self, calls, by):
        """The lowest free mailbox for everyone in `calls` without one"""
        raw, old = self.boxes()
        # Mail for the last owner may still be on a node; it goes after 7 days
        busy = {k for k, t in self.freed().items() if t > now() - 8 * 86400} | self.waiting()
        new = dict(old)
        for call in calls:
            if not self.boxof(call, new):
                box = next((b for b in ("%02d" % i for i in range(1, 99)) if b not in new and b not in busy), None)
                if not box:
                    break
                new[box] = call
        if new != old:
            self.savelist("mailboxes", raw, old, new, by)

    def dropbox(self, call, by):
        raw, old = self.boxes()
        new = {k: v for k, v in old.items() if self.owner(v) != call}
        if new != old:
            self.savelist("mailboxes", raw, old, new, by)

    def ops_giveboxes(self, q, by):
        self.givebox([c for c, a in sorted(self.db.items()) if a["status"] == "active" and a["level"] != "user"], by)
        return self.ops_lists(q, by)

    # ---- administrators

    def target(self, q):
        call = self.callsign(q.get("call"))
        if call not in self.db:
            raise Refused(f"There is no account for {call}.")
        return call, self.db[call]

    def admin_list(self, q, by):
        who = self.radio()[0]
        boxes = self.boxes()[1]
        return {"people": [{"call": c, "box": self.boxof(c, boxes), "radio": who.get(c, (None,))[0], "error": a.get("radio_error"),
                            **{k: a.get(k) for k in ("name", "email", "phone", "level", "status", "created", "last", "why", "member")}}
                           for c, a in sorted(self.db.items())], "log": self.history(), "mail": bool(self.mailconf())}

    def level(self, call, level, by):
        a = self.db[call]
        if level not in LEVELS:
            raise Refused("Unknown level.")
        admins = [c for c, x in self.db.items() if x["level"] == "administrator" and x["status"] == "active"]
        if admins == [call] and level != "administrator":
            raise Refused(f"{call} is the only administrator. Make someone else one first.")
        rank = LEVELS.index(level)
        gone = self.dropkeys(call, by) if rank < 3 else {}
        if rank < 2:
            self.unradio(call, by)
            a.pop("setup", None)
        old, a["level"], a["status"] = a["level"], level, "active"
        out = {"setup": self.give(a, "setup", 7 * 24)} if rank >= 2 and call not in self.radio()[0] else {}
        out.update(gone)
        self.save()
        self.log("level", call, f"{old} to {level}", by)
        self.sync()
        return out

    def admin_level(self, q, by):
        return self.level(self.target(q)[0], q.get("level"), by)

    def admin_approve(self, q, by):
        call, a = self.target(q)
        if a["status"] != "pending":
            raise Refused(f"{call} isn't waiting.")
        out = self.level(call, q.get("level"), by)
        self.log("approved", call, q["level"], by)
        if q["level"] != "user":
            self.givebox([call], by)
        out["mailed"] = self.mail(a["email"], "Your account is ready", f"Your account for {call} was approved. Sign in with your callsign and the password you chose.")
        return out

    def admin_deny(self, q, by):
        call, a = self.target(q)
        if a["status"] != "pending":
            raise Refused(f"{call} isn't waiting.")
        del self.db[call]
        self.save()
        self.log("denied", call, "", by)
        return {"mailed": bool(q.get("tell")) and self.mail(a["email"], "Your account request", f"Your request for an account for {call} was not approved.")}

    def admin_remove(self, q, by):
        call, a = self.target(q)
        if call == by:
            raise Refused("You can't remove yourself.")
        if a["level"] == "administrator" and sum(x["level"] == "administrator" for x in self.db.values()) == 1:
            raise Refused(f"{call} is the only administrator.")
        gone = self.dropkeys(call, by)
        self.unradio(call, by)
        del self.db[call]
        self.signout(call)
        self.save()
        self.log("removed", call, "", by)
        self.dropbox(call, by)
        self.sync([call])
        return gone

    def admin_details_of(self, q, by):
        call, a = self.target(q)
        a.update(self.details(q, True))
        self.save()
        self.log("details changed", call, "", by)
        return {}

    def admin_add(self, q, by):
        call, d = self.callsign(q.get("call")), self.details(q, True)
        if call in self.db:
            raise Refused(f"{call} already has an account or a request.")
        if q.get("level") not in LEVELS:
            raise Refused("Unknown level.")
        self.db[call] = self.account() | d
        out = self.level(call, q["level"], by)
        if q["level"] != "user":
            self.givebox([call], by)
        return {**out, **self.admin_resetcode({"call": call}, by)}

    def admin_resetcode(self, q, by):
        call, a = self.target(q)
        c = self.give(a, "reset", 24)
        self.save()
        self.log("reset code made", call, "", by)
        return {"code": c}

    def admin_setupcode(self, q, by):
        call, a = self.target(q)
        if LEVELS.index(a["level"]) < 2:
            raise Refused(f"{call} isn't a control operator.")
        c = self.give(a, "setup", 7 * 24)
        self.save()
        self.log("setup code made", call, "", by)
        return {"code": c}

    # ---- SSH keys: administrators only, for the login on this hub named after them

    MARK = re.compile(r"\sultra-account-[0-9a-f]{8}\s*$")

    @staticmethod
    def unixlogin(call):
        try:
            u = pwd.getpwnam(call.lower())
        except KeyError:
            return None
        return u if u.pw_uid >= 1000 and not u.pw_shell.endswith(("nologin", "false")) and os.path.isdir(u.pw_dir) else None

    def keyfile(self, u, text=None):
        r = subprocess.run(["python3", "-I", "-c", KEYFILE, "read" if text is None else "write", u.pw_dir], input=text or "", capture_output=True,
                           text=True, timeout=20, user=u.pw_uid, group=u.pw_gid, extra_groups=[], cwd="/", env={"PATH": "/usr/bin:/bin"})
        if r.returncode:
            raise Refused(f"The key file of the login {u.pw_name} can't be used: {(r.stderr.strip().splitlines() or ['unknown error'])[-1][:120]}")
        return r.stdout

    def putkeys(self, call, keys):
        """Make the keys from this page in the login's file exactly `keys`; other lines stay"""
        u = self.unixlogin(call)
        if not u:
            if keys:
                raise Refused(f"There is no login named {call.lower()} on this hub.")
            return
        old = self.keyfile(u)
        lines = [x for x in old.splitlines() if not self.MARK.search(x)] + [f"{k['key']} {call} ultra-account-{k['id']}" for k in keys]
        new = "".join(x + "\n" for x in lines)
        if new != old:
            self.keyfile(u, new)

    def dropkeys(self, call, by):
        """All keys added here, when someone stops being an administrator"""
        a = self.db[call]
        if not a.get("keys"):
            return {}
        try:
            self.putkeys(call, [])
        except (Refused, OSError, subprocess.SubprocessError) as x:
            self.log("SSH keys NOT removed", call, str(x)[:120], by)
            return {"warn": f"The SSH keys of {call} could NOT be removed. Remove them on the hub: ~{call.lower()}/.ssh/authorized_keys"}
        a["keys"] = []
        self.log("SSH keys removed", call, "", by)
        return {}

    @staticmethod
    def fingerprint(key):
        r = subprocess.run(["ssh-keygen", "-l", "-E", "sha256", "-f", "-"], input=key + "\n", capture_output=True, text=True, timeout=10)
        m = re.match(r"(\d+) (SHA256:\S+) .*\((\S+)\)\s*$", r.stdout)
        return (int(m[1]), m[2], m[3]) if m and not r.returncode else None

    def admin_keys(self, q, by):
        out = []
        for call, a in sorted(self.db.items()):
            if a["level"] != "administrator" or a["status"] != "active":
                continue
            u, other, error = self.unixlogin(call), [], None
            try:
                for x in self.keyfile(u).splitlines() if u else []:
                    f = None if self.MARK.search(x) or not x.strip() or x.startswith("#") else self.fingerprint(x)
                    if f:
                        other.append({"fp": f[1], "type": f[2]})
            except Refused as x:
                error = str(x)
            out.append({"call": call, "login": u and u.pw_name, "other": other, "error": error,
                        "keys": [{k: v for k, v in x.items() if k != "key"} for x in a.get("keys", [])]})
        return {"people": out, "logins": self.logins()}

    def admin_addkey(self, q, by):
        a, raw = self.db[by], str(q.get("key", "")).strip()
        if "PRIVATE KEY" in raw or raw.startswith("PuTTY-User-Key-File"):
            raise Refused("That is a PRIVATE key. Never paste it anywhere: make a new key pair, and paste the public one here.")
        m = re.fullmatch(r"(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(?:256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com) +([A-Za-z0-9+/]+={0,2})(?: +[^\r\n]*)?", raw)
        f = m and self.fingerprint(f"{m[1]} {m[2]}")
        if not f:
            raise Refused("That isn't a public key. Paste the whole line, starting with ssh-ed25519 or ssh-rsa.")
        if m[1] == "ssh-rsa" and f[0] < 2048:
            raise Refused("That key is too short. Make an ed25519 key instead.")
        note = self.text(q.get("note"), 40, "The name")
        if not note:
            raise Refused("Give the key a name, such as \"laptop\".")
        u = self.unixlogin(by)
        if not u:
            raise Refused(f"There is no login named {by.lower()} on this hub. Add it first.")
        keys = a.setdefault("keys", [])
        if any(k["fp"] == f[1] for k in keys) or m[2] in self.keyfile(u).split():
            raise Refused("That key is already there.")
        if len(keys) >= 5:
            raise Refused("You have 5 keys. Remove one first.")
        new = {"id": secrets.token_hex(4), "key": f"{m[1]} {m[2]}", "fp": f[1], "type": f[2], "note": note, "added": now()}
        self.putkeys(by, keys + [new])
        keys.append(new)
        self.save()
        self.log("SSH key added", by, f"{note} {f[1]}", by)
        for x in self.db.values():
            if x["level"] == "administrator" and x["status"] == "active":
                self.mail(x["email"], f"{by} added an SSH key", f"{by} can now log in to {NODE} with this SSH key:\n\n    {note}\n    {f[1]}\n\nIf that wasn't {by}, remove it on the account page.")
        return self.admin_keys(q, by)

    def onekey(self, q):
        call = self.callsign(q.get("call"))
        for k in self.db.get(call, {}).get("keys", []):
            if k["id"] == q.get("id"):
                return call, self.db[call], k
        raise Refused("That key isn't there any more.")

    def admin_removekey(self, q, by):
        call, a, k = self.onekey(q)
        rest = [x for x in a["keys"] if x is not k]
        self.putkeys(call, rest)
        a["keys"] = rest
        self.save()
        self.log("SSH key removed", call, f"{k['note']} {k['fp']}", by)
        return self.admin_keys(q, by)

    # ---- the logins on this hub (not root or system accounts)

    @staticmethod
    def logins():
        try:
            sudo = grp.getgrnam("sudo").gr_mem
        except KeyError:
            sudo = []
        with open("/etc/shadow") as f:
            ends = {x.split(":")[0]: x.split(":")[7] for x in f if x.count(":") >= 8}
        return [{"login": u.pw_name, "name": u.pw_gecos.split(",")[0], "sudo": u.pw_name in sudo,
                 "off": bool(ends.get(u.pw_name)) and int(ends[u.pw_name]) * 86400 <= now()}
                for u in sorted(pwd.getpwall(), key=lambda u: u.pw_name)
                if 1000 <= u.pw_uid < 60000 and not u.pw_shell.endswith(("nologin", "false"))]

    @staticmethod
    def run(*cmd):
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL)
        if r.returncode:
            raise Refused(f"That didn't work: {(r.stderr.strip().splitlines() or [cmd[0]])[-1][:160]}")

    def onelogin(self, q, by=None):
        x = next((x for x in self.logins() if x["login"] == q.get("login")), None)
        if not x:
            raise Refused("There is no such login on this hub.")
        if by and x["login"] == by.lower():
            raise Refused("You can't do that to your own login.")
        return x

    def fullname(self, q):
        name = self.text(q.get("name"), 60, "The name")
        if not re.fullmatch(r"[\w .'()-]*", name):
            raise Refused("The name can only have letters, digits, spaces and . ' ( ) -")
        return name

    def sudocode(self, q, by):
        """Giving sudo takes a new code from the authenticator, also when signed in"""
        if not q.get("code"):
            raise Refused("Enter the code from your authenticator to give sudo.", "403 Forbidden", code=True)
        if not self.checkcode(by, q.get("code")):
            raise Refused("That code is wrong or was used already. Wait for the next one and try again.", "403 Forbidden", code=True)

    def admin_addlogin(self, q, by):
        login, name = str(q.get("login", "")).strip().lower(), self.fullname(q)
        if not re.fullmatch(r"[a-z][a-z0-9_-]{1,30}", login):
            raise Refused("A login is 2 to 31 small letters and digits, starting with a letter, such as w1aw.")
        if login in [u.pw_name for u in pwd.getpwall()] + [g.gr_name for g in grp.getgrall()] or os.path.lexists(f"/home/{login}"):
            raise Refused(f"{login} is already in use on this hub.")
        if q.get("sudo"):
            self.sudocode(q, by)
        # No password: it can only be used with an SSH key
        self.run("useradd", "-m", "-U", "-s", "/bin/bash", "-c", name, *(["-G", "sudo"] if q.get("sudo") else []), "--", login)
        self.log("login added", login.upper(), "sudo" if q.get("sudo") else "", by)
        return self.admin_keys(q, by)

    def admin_setlogin(self, q, by):
        sudo, off = bool(q.get("sudo")), bool(q.get("off"))
        x, name = self.onelogin(q), self.fullname(q)
        if (sudo, off) != (x["sudo"], x["off"]):
            self.onelogin(q, by)
        if sudo and not x["sudo"]:
            self.sudocode(q, by)
        if name != x["name"]:
            self.run("usermod", "-c", name, "--", x["login"])
        if sudo != x["sudo"]:
            self.run("gpasswd", "-a" if sudo else "-d", x["login"], "sudo")
        if off != x["off"]:
            self.run("usermod", "-e", "1" if off else "", "--", x["login"])
        if off or x["sudo"] and not sudo:
            subprocess.run(["pkill", "-KILL", "-u", x["login"]], timeout=10)
        self.log("login changed", x["login"].upper(), ", ".join(t for t, y in (("sudo", sudo), ("turned off", off)) if y), by)
        return self.admin_keys(q, by)

    def admin_removelogin(self, q, by):
        x = self.onelogin(q, by)["login"]
        home = pwd.getpwnam(x).pw_dir
        self.run("usermod", "-e", "1", "--", x)
        subprocess.run(["pkill", "-KILL", "-u", x], timeout=10)
        time.sleep(0.5)
        self.run("userdel", "--", x)
        # Keep their files, out of reach of a later login that gets the same number
        if os.path.isdir(home) and not os.path.islink(home) and os.path.dirname(home) == "/home":
            os.makedirs(f"{DIR}/old-logins", 0o700, exist_ok=True)
            shutil.move(home, f"{DIR}/old-logins/{x}-{now()}")
        if self.db.get(x.upper(), {}).get("keys"):
            self.db[x.upper()]["keys"] = []
            self.save()
        self.log("login removed", x.upper(), "", by)
        return self.admin_keys(q, by)

    # ---- requests from root

    def cli(self, do, args):
        with self.lock:
            if do == "names":
                n = 0
                for c, x in args[0].items():
                    a = self.db.get(str(c).upper())
                    if a and isinstance(x, dict):
                        n += 1
                        a["name"] = a["name"] or self.text(x.get("name"), 60, "A name")
                        a["email"] = a["email"] or self.email(x.get("email"))
                        try:
                            a["created"] = min(a["created"], int(time.mktime(time.strptime(x["created"], "%Y-%m-%d %H:%M:%S"))))
                        except (KeyError, TypeError, ValueError):
                            pass
                self.save()
                return {"text": f"{n} accounts checked"}
            if do == "warning":
                return self.warned(*args)
            q = dict(zip(("call", "level"), args))
            return getattr(self, "admin_" + do)(q, "root")


def serve():
    accounts = Accounts()

    class Handler(socketserver.StreamRequestHandler):
        timeout = 20

        def handle(self):
            uid = struct.unpack("3i", self.connection.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))[1]
            out = {"status": "200 OK"}
            try:
                q = json.loads(self.rfile.readline(200000 if uid == 0 else MAXREQ * 2))
                if "cli" in q:
                    if uid != 0:
                        raise Refused("root only", "403 Forbidden")
                    out["body"] = accounts.cli(q["cli"], q["args"])
                elif "allmon3" in q:
                    out["body"] = accounts.allmon3(*q["allmon3"], q["session"], str(q["ip"]))
                elif "whoami" in q:     # markkeeper.sh
                    out["body"] = accounts.me(accounts.session(q["whoami"]))
                else:
                    r = accounts.web(q["web"], str(q["ip"]), q["session"])
                    out["body"], out["cookie"] = r if isinstance(r, tuple) else (r, None)
            except Refused as x:
                out.update(status=x.status, body=x.body)
            except Exception as x:
                # Never the request itself: it may have a password in it
                tb = x.__traceback__
                while tb.tb_next:
                    tb = tb.tb_next
                print(f"{type(x).__name__} at line {tb.tb_lineno}", file=sys.stderr, flush=True)
                out.update(status="500 Internal Server Error", body={"error": "Something went wrong."})
            self.wfile.write(json.dumps(out).encode() + b"\n")

    class Server(socketserver.ThreadingUnixStreamServer):
        daemon_threads, request_queue_size = True, 32

    if os.path.exists(SOCK):
        os.unlink(SOCK)
    os.umask(0o177)
    with Server(SOCK, Handler) as s:
        os.umask(0o077)
        os.chown(SOCK, 0, pwd.getpwnam("www-data").pw_gid)
        os.chmod(SOCK, 0o660)
        s.serve_forever()


# ---------------------------------------------------------------- command line

def cli():
    need = {"list": 0, "add": 2, "level": 2, "remove": 1, "resetcode": 1, "setupcode": 1, "names": 1, "mail": 0, "warning": 4}
    if need.get(CMD) != len(ARGS):
        sys.exit("Usage: accountkeeper.sh list | add <callsign> <level> | level <callsign> <level> | remove <callsign> |\n"
                 "       resetcode <callsign> | setupcode <callsign> | names <users.json> | mail\n"
                 "Levels: " + ", ".join(LEVELS))
    if CMD == "mail":
        c = {k: input(f"{t}: ").strip() for k, t in (("host", "Mail server"), ("port", "Port (587 or 465)"), ("user", "User name"),
                                                    ("from", "From address"), ("url", "Address of this site (https://...)"))}
        if c["port"] not in ("587", "465") or not c["url"].startswith("https://"):
            sys.exit("The port must be 587 or 465, and the address must start with https://")
        c["url"] = c["url"].rstrip("/")
        c["password"] = getpass.getpass("Password: ")
        write(f"{DIR}/mail.json", json.dumps(c))
        print("Saved.")
        return
    args = ARGS
    if CMD == "names":
        with open(ARGS[0]) as f:
            args = [json.load(f)]
    try:
        a = ask({"cli": CMD, "args": args})["body"]
    except OSError:
        sys.exit("The account service isn't running: systemctl status app_rpt__ultra-account")
    if "error" in a:
        sys.exit(a["error"])
    for p in a.get("people", []):
        print(f"{p['call']:9}{p['level'] if p['status'] == 'active' else 'WAITING':15}{'*CA ' + p['radio'] if p['radio'] else '':10}{p['name']}")
    if "code" in a:
        print(f"{'Password' if CMD != 'setupcode' else 'Setup'} code: {a['code']}")
    if "warn" in a:
        print(a["warn"])
    if "setup" in a:
        print(f"Authenticator setup code: {a['setup']}")
    if CMD != "list":
        print(a.get("text", "Done."))


{"web": web, "serve": serve}.get(CMD, cli)()
PY
)" "$ACCOUNTS" "$SOCKET" "%%BASEDIR%%/bin" "%%BASEDIR%%/lib" "${MYNODE:-}" "${BACKUPDIR:-}" "%%BASEDIR%%/lib/auth_enabled_${MYNODE:-}" "$@"
