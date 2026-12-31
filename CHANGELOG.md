# Changelog

All notable changes to `app_rpt__ultra` are documented here.

---

## [Unreleased]

### Added
- **Macros that need no login** — A macro written with an M, such as `8001=*MC901#`, runs a locked command for everyone, whether the login lock is on or not; `authkeeper.sh apply` sets up what it needs. Remove the macro to close it again. The example _rpt.conf_ has `8000` (`*CB`, back to normal), and day, night and net (`8001`-`8003`) commented out.
- **Club members** — The page for asking for an account asks whether you're a club member. Administrators see the answer with the request, in the email about it and in the list of people.
- **Record your own mail (`*51` + to + from + `0`)** — "transmit message for ... from ...", a beep, and the next transmission is the message: played back at once, and again when the box is read. Up to 60 seconds.
- **Mail messages A to D** — "intruder alert node", "please check node", "please call a control operator" (slots 57-59) and "L I T Z emergency alert" (Long Tone Zero), only from box 00 (the repeater) or 99 (the control operators).
- **Long Tone Zero leaves mail** — Every LiTZ alert is also left for box 99, with the node and time, so it isn't missed when nobody answers.
- **Warnings for the control operators (`warnkeeper.sh`)** — The repeater leaves mail for box 99, on the node and its hub, and the hub emails the administrators: Long Tone Zero, too many wrong codes on the radio or account page, low power on a Raspberry Pi, a hot processor (`WARNTEMP`), a full disk (`WARNDISK`) and nodes that go silent (`WATCHNODES`).

### Changed
- **Mail messages 0-8 are 1-9 now** — 0 records instead, and "thank you" is gone. The upgrade moves your own messages and waiting mail along. Upgrade a hub's nodes together, or the numbers differ between them.
- **Sending mail from box 00 or 99 needs the control operator login** — While it's on.
- **Command mode's default courtesy tone is 66** — Two chords, the second one lower, instead of tone 49. Existing nodes keep what their `config.ini` has.
- **How names are read on the air** — The page for autodialers and mailboxes now says this at the top: capital letters and numbers are read one by one, and lowercase words come from the male voice vocabulary.

---

## [2.0.22] - 2026-12-30

### Security
- **Commands from Allmon3 are checked** — Anyone with an Allmon3 login could send any `rpt` command, past the control operator login, and `rpt cmd` can even run programs on the node. On hubs with an administrator, Power Users can now send open commands only, control operators also `*C` commands and `rpt cmd`, and nobody can run programs. Sending needs a sign-in on the account page. Allmon3's internal command ports can't be reached through the web server any more.

### Changed
- **Child nodes' Allmon3 pages only show things** — If the hub has accounts, commands are sent from the hub's page.
- **The command log names who sent commands from Allmon3** — They used to say "macro or Allmon3".

### Fixed
- **`*64` works** — It ran `ilink,10`, which app_rpt doesn't have, so it disconnected nothing. The new `linkkeeper.sh` disconnects every outside system, EchoLink and permanent links included, and leaves our own nodes linked: a hub keeps its child nodes, and a child keeps its hub and the nodes in `[nodes]`.
- **Net instructions** — They said to key by hand what the schedule does by itself.

---

## [2.0.21] - 2026-12-30

### Added
- **`rptop`** — Runs a control operator command from a root shell (`rptop 6144` for `*C6144`), or from the Asterisk console with `!` in front, without a login. `rpt fun` obeys the login lock.

### Changed
- **`rpt.conf` is easier to read** — Settings and commands are grouped under short headings, every stanza has a blank line in front of it, comments share one column just past the longest command, and out-of-date ones are corrected or gone.
- **`config.ini` is easier to read** — The five settings that operating modes overwrite are together at the end, with a warning in place of the old banner, and short comments are next to the settings, in one column. `SSDEF`, `SSSWX` and `SSWXA`, which nothing used, are gone, and mode changes and upgrades leave the comments alone.
- **New default courtesy tones** — Command mode uses tone 49, limited 65 and service 64, instead of 66 and the Morse letters L and T. Existing nodes keep what their `config.ini` has.
- **`*67` is gone** — It never did anything: app_rpt needs the node and the message in `rpt.conf`. `rpt sendtext` sends one from the command line.
- **Schedules that are commented out work when the `;` is removed** — The login lock now prepares the mode changes they use.
- **The login lock uses app_rpt's documented layout** — Commands that need a login are in `[functions-control]` only, once, and are edited there. The `;auth;` copies in `[functions]` are gone.
- **Generated lines keep the layout** — They say what they do instead of "set by authkeeper.sh", and `[control-states-mode]` sits right after `[control-states]` instead of at the end of the file.

---

## [2.0.20] - 2026-12-30

### Added
- **Hub logins on the account page** — Administrators add, change, turn off and remove the Linux logins on the hub, except root, system accounts and their own. Giving a login sudo takes a new authenticator code. A new login has no password. A removed login's files are kept in `/var/lib/app_rpt__ultra-accounts/old-logins`.
- **SSH keys on the account page** — Administrators paste a public key for their own login on the hub, never for root. Keys added there are removed when someone stops being an administrator; keys set up on the hub itself are shown and left alone.

### Changed
- **Accounts and lists reach child nodes in 5 minutes** — New cron job `configkeeper.sh accounts`; the hourly sync does the rest. It covers Allmon3 users, control operator logins, autodialers, mailboxes and emergency numbers.
- **The account page reloads itself after signing someone out** — A page left open during an upgrade no longer meets a newer service.
- **The authenticator's code is part of signing in** — Asked once, after the password, from anyone who has an authenticator, instead of before changes every 15 minutes.
- **Mailboxes can have names** — `W1AW mobile` or `club` as well as a callsign, said like autodialer names: lowercase words from the vocabulary, the rest spelled.
- **Administrators can assign mailboxes 00 and 99** — Control operators still can't change them, and new members still get a box from 01 to 98.
- **Tidier buttons on the account page** — Links in an even grid, Save on the right, and Remove away from the rest.

---

## [2.0.19] - 2026-12-30

### Added
- **Account page (`/account/`, hubs)** — One sign-in for Allmon3, the signed-in side of the recordings page and the manuals. People ask for an account with their name, email address and phone number; an administrator approves or denies them and picks a level: User, Power User, Control Operator or Administrator. Existing Allmon3 users keep their passwords and become Power Users. `accountkeeper.sh` does the same as root; make the first administrator with `accountkeeper.sh level <callsign> administrator`.
- **Authenticator setup on the web** — Control operators scan a QR code or copy the key from the account page, after entering a one-time setup code.
- **Autodialer and mailbox editor** — For control operators, with checks for slots used twice. Each member gets a mailbox (01-98; 00 and 99 are reserved) when approved, and everyone signed in sees the mailbox directory. Only administrators can change the emergency numbers.
- **Accounts reach the child nodes** — `configkeeper.sh` copies Allmon3 users, control operator logins and the lock, and the autodialer and mailbox lists once they were saved from the page. What a node had is kept as `*.before-hub`.
- **Signed-in manual pages** — Files in `/var/lib/app_rpt__ultra/manual` are served as `/manual/user.html` and `/manual/control.html` to people with the right level.

### Changed
- **The recordings page uses the account sign-in** — `/etc/apache2/app_rpt_recordings.htpasswd` is no longer read. Control operators see the command log; only administrators see and set marks.

---

## [2.0.18] - 2026-12-30

### Changed
- **Mail takes up to 11 digits (`*51`)** — Eight left no room for a phone number with its area code. Numbers of 10 or 11 digits are said in groups.

### Fixed
- **Emergency autodial slots (`*9` + slot) never worked** — Nothing read `emergency_autodialers.txt`: `*910` dialed "10". The slot's number is now looked up, its tag said, and the call made; the made-up numbers in the shipped file are refused. A call that can't be made says "phone patch off" instead of nothing. `upgrade.sh` adds this to an existing `[e911]` context, keeping its trunk.
- **Child nodes had their own emergency list** — Usually still the shipped example. `configkeeper.sh` now copies the hub's.

---

## [2.0.17] - 2026-12-30

### Added
- **Allmon3 menus for child nodes** — `configkeeper.sh` also pulls `backups/<node>/web.ini` from the hub, if there is one. Changes to Allmon3's files no longer reload Asterisk.
- **Forgotten modes end by themselves** — After 30 minutes without a key-up, net, command and limited operations return to the scheduled mode (`rptinacttime`, `*C913`, `INACTIVEMODES`).
- **Kerchunk filter settings** — `first_keyup_min_time` and `first_keyup_inactivity_time` are in the `rpt.conf` template, off.
- **Control operator login** — `*CA` + a 4-digit user ID + the 6-digit code from an authenticator app unlocks the `*C0`-`*C9` commands, using app_rpt's TOTP authentication. `*CC` says whether someone is logged in and `*CD` logs out. It is off until `authkeeper.sh adduser <ID>` and `authkeeper.sh enable` are run on a node, and `disable` undoes it. The scheduler, startup macro and LiTZ command keep working through macro-only commands that can't be keyed on the air. `AUTHLOCK` and `AUTHTIMEOUT` in `config.ini` set what is locked and for how long a login lasts.
- **Back to normal (`*CB`)** — Returns to the mode the schedule last selected and says which it is. A weather alert stays in place.
- **Keep a recording** — Sign in on the hub's recordings page and click the star next to a recording: the nightly cleanup leaves it alone. Only signed-in visitors see stars, the "Marked only" filter, or recordings kept past `RETENTION`.
- **Command log** — `auditkeeper.sh` records the commands each node was given: when, from where, who was logged in, and whether it was refused. Shown to signed-in visitors under Commands on the recordings page. Login codes and dialed numbers are never written.
- **Allmon3 command menu** — `allmon3/web.ini.example` has the current commands for the Allmon3 web interface, including the control operator login. Menus from before 2.0.13 run the wrong operating modes and need replacing by hand.

### Changed
- **`qrencode` is installed** — By `install.sh` and `upgrade.sh`, for the QR code `authkeeper.sh adduser` shows.
- **Automatic mode changes are silent** — Changes made by the scheduler, at startup or for a weather alert no longer play "change over"; the alert itself is still announced. A mode chosen by hand still gets an answer, now including `*C908`. `state_history.log` records which it was (`scheduled`, `startup`, `manual`).

### Fixed
- **Long Tone Zero (LiTZ) changed the mode instead of paging** — `litzcmd` still ran `*C909`, which v2.0.13 made severe weather operations. It runs `*C910` again; `upgrade.sh` corrects `rpt.conf` and the hub's copies.
- **Control operator commands failed in some modes** — Night, limited and secure operations switched off app_rpt's autopatch or linking, which also silently stopped `*C60`-`*C63`, `*C70`, `*C93`-`*C98`, emergency autodials (`*9`), mail and messages. Every `*C` command and `*9` now works in every mode; `*A`, `*60` and the linking commands are still off where the mode says so. Limited operations also couldn't disconnect the links as it should.
- **Codes with letters from Allmon3** — Allmon3 sends them in lower case: `*AA` (redial) did nothing.
- **The time-out timer setting did nothing** — `tx_timeout` and `rx_timeout` aren't app_rpt settings; nodes ran on its 3-minute default. `rpt.conf` now sets `totime=180000`, and other settings app_rpt never read are gone.
- **Severe weather alerts loosened the mode underneath** — They brought their own control state, which reopened linking in limited operations and the autopatch at night. The mode's own now stays; `SSSWX` is no longer used.
- **Secure operations turned the transmitter off** — Its control state always said so, but until v2.0.13 the reload that followed undid it. The repeater now stays on and sends only its CW ID. `upgrade.sh` corrects control state 9 in `rpt.conf`. Modes without a voice ID used to send no ID at all.
- **Mode changes spelled out "S S 0", "S K E N A" and played the function complete tones** — app_rpt acknowledges every `cop` command out loud, and linked nodes repeat it. `statekeeper.sh` now writes the control state, scheduler and telemetry settings to `rpt.conf` (`telemdefault` and a generated `[control-states-mode]` stanza), where a reload picks them up silently. `rpt stats` always shows system state 0 as a result; `kerchunk_stats.log` records the mode's name instead.
- **`*C9900` stopped Asterisk but never rebooted** — `system.sh` runs as part of the Asterisk service, so stopping Asterisk ended the script before it got to the reboot, leaving the node off the air. `reboot` and `halt` now leave the whole shutdown to systemd.
- **`repair.sh` checked nothing** — Without `--report` it stopped at its first message. Its installed copy also reported every script as not properly installed, and restored files from a directory without the release in it.
- **`install.sh` on a plain system** — It didn't install `rsync`, `curl`, `python3` or `wireless-tools`, which scripts and later upgrades need. Running it again overwrote autodial, mailbox, emergency autodial, exemption and mode profile files, and skipped cron jobs added since; it now keeps the files and adds missing jobs.
- **`uninstall.sh` left parts behind** — It stopped after removing `extensions.conf`, and left the `kerchunkd` service, log rotation, sudo access, recordings page configuration and the `rp` language setting, without which Asterisk has no sounds.

---

## [2.0.16] - 2026-12-29

### Changed
- **Child recordings reach the hub every 10 minutes** — `datadumper.sh upload` (new cron job) sends what is new since the last upload, so the recordings page is no longer a day behind for child nodes. The midnight run still checks the whole archive against the hub's copy.
- **Uploads give way to traffic** — An upload starts after 5 seconds without traffic, stops within a second or two when the node receives or transmits or a linked node keys up, and carries on from the same place once it is quiet. `UPLOADRATE` in `config.ini` limits its bandwidth (64 KB/s by default); the nightly upload had no limit.

---

## [2.0.15] - 2026-12-25

### Added
- **Kerchunking on the recordings page** — Four or more quick keyups in a row on a node's own receiver are marked on the recording where the fourth came, with how many there were, and "Kerchunking only" lists just those. It comes from the activity logs, so it covers past recordings and nodes where `kerchunkd` is off. A reminder played by `kerchunkd` is listed as "kerchunk reminder".

### Fixed
- **Kerchunk detection counted normal transmissions** — `kerchunkd.sh` relied on app_rpt's "Kerchunks" statistic, which goes up for every unkey that gets a courtesy tone, so in active mode it would have asked people in conversation to identify. It now times each signal on the local receiver from the activity log (`archivedir` required).
- **Operating modes didn't switch kerchunk detection** — `KERCHUNK_ENABLE` was only read when the daemon started; it and the other settings are now read for every transmission.
- **The kerchunk reminder could play over someone** — It now waits for a clear channel, and is dropped if someone starts talking.

### Changed
- **`kerchunkd` is turned on by this upgrade** — Where the service was disabled, `upgrade.sh` enables it once. It only logs unless `KERCHUNK_MODE=active`; `KERCHUNK_ENABLE=0` or `systemctl disable --now kerchunkd` turns it off, and later upgrades leave that alone.
- **Kerchunk settings** — `KERCHUNK_THRESHOLD` defaults to 4 (`upgrade.sh` changes a stock 3), `KERCHUNK_RESET` (30 seconds of quiet starts the count over) and `KERCHUNK_WARNDELAY` are in `config.ini`, and `KERCHUNK_MIN_DURATION` is gone. In `kerchunk_stats.log`, durations are whole seconds and reminders have their own line.

---

## [2.0.14] - 2026-12-25

### Added
- **40 more courtesy tones and five more sound effects** — Every slot from 01 to 95 is now filled, each with a different one. None of the tones goes below 300 Hz, clear of CTCSS filtering; one that did is an octave higher.
- **Fading courtesy tones fade cleanly** — Five that faded by beating two close tones (08-12 before) no longer swell first; same notes, in 53-57. The sixth (13) gives way to a two-note chime in 67.

### Changed
- **Courtesy tones are sorted, so most slot numbers changed** — 01-77 are tones, single tones before two-tone ones, each from the fewest notes to the most; 78-85 are sound effects and 86-95 Morse letters. `upgrade.sh` moves every setting that names a tone (`CT*` in `config.ini`; `unlinkedct`, `linkunkeyct` and `remotect` in `rpt.conf`) to its new number, on the node and in the hub's per-node copies, so each mode sounds as before. Slots with your own contents are kept. Numbers keyed by hand (`*C61`-`*C63`) are the new ones.

### Fixed
- **A failed upgrade left the new `rpt.conf` in place** — The rollback now restores it along with `config.ini`.

---

## [2.0.13] - 2026-12-25

RC-850-style mailboxes, autodial and readbacks, pad and signal report tests, complete operating-mode profiles, a remote base, and packets on the recordings page.

### Added
- **Packets on the recordings page** — `recordkeeper.sh` checks each finished PCM recording once for 1200 baud AFSK packets, using `atest` from Debian's `direwolf` package (installed on hubs, service left disabled). Recordings with a packet that passes its checksum show the raw packet with `decode_aprs`'s reading of it, and the page has a "Packets only" filter. Older GSM `.WAV` recordings aren't checked.
- **Events on the recordings page** — Each recording lists what the node's activity log says happened in it: signals received (local receiver or which link, and for how long), courtesy tones, IDs, tail messages, mode changes (with the mode when a `*C9xx` command made it), announcements, links and commands (never the DTMF digits). A click on an event plays from there, and "Received only" hides recordings with nothing but IDs and announcements.
- **Mailboxes, RC-850 style** — Everyone has a 2-digit mailbox (00-99) in `mailboxes.txt`, and mail is one of the ten predefined messages in slots 40-49, left for one box from another, optionally followed straight on by up to 8 digits (a phone number, a frequency): `*51<to><from><n>[<digits>]`. `*52<box>` reads a mailbox back (callsign, count, then each message: who from, when, e.g. "today at 3 15 p m", the message and the digits), `*53<box>` clears it, `*55` says who has mail and `*56<n>` previews a message. Every action is read back. The new `mailkeeper.sh` keeps the mail in `lib/mailindex.txt` and removes mail older than `MAILRETAIN` days (default 7) from an hourly cron job.
- **Mail-waiting tail message** — While anyone has mail, "messages for <callsign> ..." plays as a tail message, ahead of the other tails or in rotation with them (`MAILTAIL=2` or `1`; `0` turns it off). Severe weather tails still come first.
- **Demo tag** — `*54<n><box>` speaks the callsign of a mailbox, then demonstration message _n_ (slots 25-29), as the RC-850 did: "K4ABC ... is one sexy ham radio operator". New `demoreader.sh`. The rest of the RC-850 demo set (IDs, time, firmware level) maps to existing readbacks; see docs/OPERATIONS.md.
- **Autodial (`*60`)** — `*60<slot>` reads an autodial slot back, tag first, then the number in groups, and dials it through the node's `[pbx]` context as `*A` would. Slots are `<3-digit slot> <number> <tag ...>` lines in `autodialers.txt`, e.g. `100 4125551212 MYC4LL mobile`. New `autodialer.sh`.
- **Default mailbox and demonstration messages** — Slots 40-49 ship as "please call me", "call me at", "call me on", "call me on node", "call me tonight", "call me tomorrow", "please call home", "meet me on the net tonight", "club meeting tonight" and "thank you"; slots 25-29 as "is one sexy ham radio operator", "is a bozo", "is grouchy today", "congratulations" and "is net control". They're built from the vocabulary (`lib/defaultmessages.txt`, `msgwriter.sh defaults`) only into empty slots, so recorded messages are never replaced.
- **Operating mode profiles** — `statekeeper.sh` modes are now complete profiles in `lib/states/<mode>.conf`, after the RC-850's macro sets: every mode sets everything it owns, so the result no longer depends on the mode before it, and a new mode is a new file. Weather alerts are overlays that return to the previous mode when they clear (they used to always switch to standard). `*C912` announces the mode ("mode net operation"), and changes are logged with their trigger. Modes are named for what they say: automatic, day, night, net, command, secure (formerly standard, daytime, nighttime, net, tactical, stealth; the old names still work). Default is folded into automatic, which also clears a weather alert and resets link settings. Two new modes: **limited** (drops all links and refuses new ones) and **service** (scheduler, kerchunk and alerts off while working on the system). The commands are renumbered in order: `*C900` automatic, `*C901` day, `*C902` night, `*C903` net, `*C904` command, `*C905` limited, `*C906` service, `*C907` secure, `*C908`/`*C909` weather and severe weather alerts, `*C910` LiTZ, `*C911` clock, `*C912` mode readback; the upgrade renumbers stock `rpt.conf` lines with the macros and schedule entries that use them.
- **Touch-Tone pad test (`*58`)** — Reads back the keys decoded (0-9, A-D), as on the RC-850 and CAT controllers.
- **Signal report test (`*59`)** — Records the rest of the `*59` transmission and plays it back (app_rpt's parrot once). With an RSSI source (an ADS1115 ADC or any command, `SIGREPORT_*` in `config.ini`), it then reads the signal as an S-meter would, e.g. "S 9 plus 20 D B", from a two-point volts-to-dBm calibration (`sigreport.sh`).
- **Autopatch readback and redial** — `*A` reads the number back in groups before dialing, and `*AA` redials the last `*A` or `*60` number within 10 minutes. The upgrade points the stock `*A` line at the new `[autopatch]` context, which then dials through `[pbx]` as before.
- **Version readback (`*57`)** — "version 2 point 0 point 13", the app_rpt__ultra version (`*79` remains app_rpt's).
- **`saymsg.sh`** — Says a phrase built from sound files, `_male` vocabulary words (all-lowercase tokens) and spelled text (anything with capitals or digits). All the readbacks above use it, each reply in its own file so overlapping replies don't cut each other off.
- **Remote base (`*B`)** — RC-850-style control of a Kenwood TM-V71A or TM-D710G/GA on its own USB interface, through `710.sh` from AI3I/Kenwood. Frequency entry with the standard offset (same band), memory recall, memory readback without changing to it (`*B0<mmm>`) and storing to a memory (`*B29<mmm>`), simplex/minus/plus, Tone, CTCSS or DCS, power, side A/B, FM/NFM/AM, reverse, and linking the radio's own node transceive or monitor-only (`*B71`/`*B72`/`*B70`). Every change is read back, including the offset amount ("minus 6 0 0 kilo hertz"). New `remotebase.sh` and `RB*` settings in `config.ini`.
- `upgrade.sh` adds the mail cron job, the dialplan contexts, `*51`–`*57`, `*60` and `*B` (live `rpt.conf` and the hub's per-node copies) when they're missing. A node that already uses those keys in `[functions]` is left alone, with a warning. The example mailboxes (000, 999) become 00 and 99; real 3-digit mailboxes are left alone, with a warning to renumber them.

### Fixed
- **The courtesy tone writer (`*C60`) never worked from DTMF** — Its dialplan context passed the literal text `{$EXTEN}` instead of the digits, so every entry failed; `upgrade.sh` corrects live nodes. Tone values were also separated by `*`, which app_rpt takes as a new command: they're now separated by `A` (`*C6012C660A880A150A4096`), with `D` still between tones, and `*` still works from the shell. Tone values are checked before anything is written, and only app_rpt is reloaded afterwards, not every Asterisk module.
- **Modes never kept their control state** — `statekeeper.sh` set the control state (`cop,14`) and then reloaded app_rpt, which puts it back to 0, so net's time-out timer, nighttime's autopatch lockout, severe weather's scheduler stop and stealth's transmitter off never took effect; any later reload (a courtesy tone change, a config sync) did the same. The control state, telemetry and scheduler are now applied after the reload and reasserted after every app_rpt reload and at boot.
- **Settings leaked between modes** — Each mode changed only some settings, so after stealth every other mode but default kept the voice ID, tail messages, courtesy tones and telemetry off (and with `idrecording` commented out, app_rpt sends no ID at all), and tactical/net left the special ID and kerchunk settings behind.
- **A config sync undid the operating mode** — When a child pulled a new `rpt.conf` from the hub, the mode's courtesy tones, ID and tail settings were replaced by the hub's copy; `configkeeper.sh` now reapplies the mode afterwards.
- **Announcements cut off by reloads and restarts** — Scripts waited a fixed few seconds after an announcement before reloading app_rpt, restarting Asterisk or the network, or rebooting, cutting off anything longer. They now wait until the node has stopped transmitting (`wait_quiet` in `common.sh`, at most 30 seconds).
- **"Write C T" was cut off** — `ctwriter.sh` and `ctkeeper.sh` (`*C60`-`*C63`) announced the change and then reloaded after a fixed wait; app_rpt holds the announcement until the user unkeys, so the reload often cut it short. They now reload app_rpt first (not every Asterisk module), then announce. The writers now read the slot back as a number: "write C T fifty four" (`*C60`), "L U C T twelve" (`*C61`-`*C63`) and "write message forty" (`*C70`), each one readback built from the vocabulary instead of a stock recording followed by the digits.
- **A new CW ID didn't take effect** — `msgwriter.sh` wrote slot 00 into `rpt.conf` (`idtalkover`) without reloading app_rpt, so the old CW ID stayed on the air until something else reloaded. It now reloads app_rpt, then says "write C W I D".
- **The message writer (`*C70`) couldn't be used over the air** — Its codes were separated by `*`, which app_rpt takes as the start of a new command, so the codes after it ran as commands (`…*751…` began `*75`, connect a persistent link). The codes are fixed width, so none is needed: `*C7040D967751920`. From the shell, `*` between codes still works.
- **`*B` was blocked by app_rpt's stock remote base commands** — Every node's `[functions]` carried `B01=remote,140` … `B91234=remote,99,…`, which only work on a node that is itself an app_rpt remote base and kept `*B` from being added. `upgrade.sh` removes them (only when every `B` command is one of them) and adds `*B`.
- **`*81` (time) and `*82` (date) said nothing** — They called `saymsg.sh`, which had never been shipped. It is now.
- **The date announcement went silent after every upgrade** — The upgrade copied the repo's empty `rpt/current_date` (and `rpt/current_time`) placeholders over the generated files, and the date was only rebuilt at midnight. Both are rebuilt right after the sound files are synced.
- **`install.sh` never installed `rpt.conf` or the dialplan** — Since v2.0.5 the templates ship as `rpt.conf.example` and `extensions_custom.conf.example`, but the installer still looked for the bare names and silently skipped both. It now uses the `.example` files.

---

## [2.0.12] - 2026-11-24

Recordings that play in a browser, a page to play them from, and child recordings that actually reach the hub.

### Added
- **Recordings page** — `/recordings/` on a hub now opens a page with a tab per node (the hub plus every child whose hub copy of `rpt.conf` has `archivedir`, even before its first upload) listing that node's recordings by day, with a play button, local time and length in seconds for each, a "hide shorter than" filter for kerchunks, and optional play-next. It plays from `recordings.json`, which the new `recordkeeper.sh` rebuilds every minute from the WAV headers (hubs only; children exit). Start times come from each file's modification time minus its length, not its name: app_rpt names files in the zone Asterisk started under, so one archive can mix UTC- and local-named files. `install.sh`/`upgrade.sh` install the page to `/opt/asterisk/index.html` and add the cron job.
- **`.txt` activity logs not served** — The daily `YYYYMMDD.txt` logs beside the recordings hold DTMF commands and telemetry. A new Apache snippet (`app_rpt__ultra-recordings.conf`, enabled with `a2enconf`) returns 403 for them and hides them from directory listings.

### Changed
- **Recordings archived as PCM WAV** — `archiveformat=wav` added after `archivedir` in `rpt.conf.example`, and by `upgrade.sh` in the live `rpt.conf` and the hub's per-node copies wherever no format is set. app_rpt's default, `wav49` (GSM in a WAV), plays in no browser. PCM files are about 10× larger (about 16 KB per second of audio).

### Fixed
- **`datadumper.sh`: child recordings never reached the hub** — The nightly upload ran `rsync` as the `asterisk` user, which has no SSH key or known_hosts entry for the hub, so every upload failed host-key verification. It now uses `sudo rsync` (root's key, as `configkeeper.sh` does) and logs rsync's own error when an upload fails.
- **`datadumper.sh`: retention purge reached the top of `/opt/asterisk`** — It now purges only inside the per-node directories, so the recordings page isn't deleted after `RETENTION` days.

---

## [2.0.11] - 2026-11-11

Fixes found while bringing the hubs up to date: two announcements that never played (caught by checking every sound file the scripts reference against the release) and a node-list change that allmon3 never picked up.

### Fixed
- **`datekeeper.sh`: date announcement never built** — It asked for `_sndfx/pause.ulaw`, which doesn't exist, so `current_date.ulaw` failed to build every night ("Failed to build current_date.ulaw - missing sound files"). It now uses `_sndfx/shortpause.ulaw`.
- **`sayip.sh wlan`: silent announcement** — It played `rpt/wlan_ip_address`, which doesn't exist; the Wi-Fi address readback now says "W" + "LAN IP address".
- **`configkeeper.sh`: allmon3 node changes ignored** — After applying a new `allmon3.ini` it reloaded allmon3, which doesn't re-read its node list; it now restarts allmon3.

---

## [2.0.10] - 2026-11-11

Follow-up to 2.0.9 from running auto-upgrade across a live network: a release no longer makes every child re-apply its configuration, upgrades can't rewrite a running script, the version lives in one place, and `rpt.conf.example` now uses the numbering deployed nodes use.

### Changed
- **`rpt.conf.example` renumbered to the deployed scheme** — State macros `9000`-`9010` → functions `C900`-`C910`; system functions `C9900`-`C9919`; courtesy-tone writers `C60`-`C63`; message writer `C70`; command menus `C93`-`C96`; GPIO `C980`-`C984`; hourly hub sync macro/function `9920`/`C9920`. Net-announcement macros `7101`-`7104` (slots 96-99) added. This also fixes the startup macro (`1000=*509000#`), which called macro 9000 while the example only defined 2000-2010.
- **Version kept only in `VERSION`** — `###VERSION` markers removed from all scripts and the config template (nothing read them); `upgrade.sh` no longer writes one into `config.ini`; the `upgrade.sh`/`repair.sh` banners show the real version instead of a stale constant.
- **`msgwriter.sh`: slot 50 is read-only** — Slot 50 is the LiTZ alert system sound; writable slots are 01-49 and 51-59.

### Fixed
- **`configkeeper.sh`: every release re-applied each child's `config.ini`** — Hub copies are compared on their settings only (comments, blank lines and old version markers are ignored), so a release or a comment edit no longer resets state values and reloads Asterisk. Existing records are converted without a re-apply. A config file with no settings (only comments, or empty) no longer stops the sync, and files are compared by content, so a same-size edit is never missed (previously the apply step could log "Applied" without changing the file).
- **`upgrade.sh`: auto-upgrade rewrote the running `configkeeper.sh`** — Scripts are written next to their destination and renamed into place, so the script running the upgrade keeps reading its old copy.
- **`install.sh`: no `/opt/app_rpt/VERSION`** — Fresh installs now record their version; without it a new child never auto-upgraded and a new hub had no version to publish.
- **`weatherkeeper.sh`: hub fetch could hang** — A child's fetch of the hub's weather data uses `BatchMode` and a connect timeout.
- **`weatheralert.sh`: generic alert recordings deleted** — Cancelling an alert restores the release's generic `tails/weather_alert`/`tails/severe_weather_alert` recordings instead of deleting them, so slots 60-61 aren't left empty after the first alert.
- **`upgrade.sh`: wrong `sounds` symlink ignored** — A `/opt/app_rpt/sounds` link pointing anywhere but `sounds/rp` is now reported (fix with `repair.sh`).

---

## [2.0.9] - 2026-11-11

Hub-and-child operation now works end to end (hourly sync that keeps state changes, auto-upgrade from a hub-staged release, migrated hub backup configs), sounds move to their own `rp` language, and a long list of fixes found while upgrading live nodes. Upgrade with `upgrade.sh`; existing settings are carried over.

### Added
- **`rp` sound language** — app_rpt__ultra sounds live in `/usr/share/asterisk/sounds/rp/` (with `/opt/app_rpt/sounds` and `/var/lib/asterisk/sounds/rp` symlinked to it) and `defaultlanguage = rp` is set in `asterisk.conf`, so `asl3-asterisk` package updates can no longer mix stock English sounds into the app_rpt__ultra set. `migrate-lang.sh` moves existing installs; `upgrade.sh` runs it automatically.
- **Hourly hub sync** — `rpt.conf.example` schedules `configkeeper.sh` at :05 (function `C5010`, macro `5010`); hubs stage each release in `/opt/app_rpt/src` so children can auto-upgrade.
- **Log rotation** — `/etc/logrotate.d/app_rpt__ultra` rotates `/opt/app_rpt/log/*.log` weekly (8 kept, compressed).
- **`kerchunkd.sh`: post-COS warning delay** — The warning waits `KERCHUNK_WARNDELAY` seconds (default 2) after the carrier drops so the repeater tail can clear (#4, Devin Frederick).

### Removed
- **`web/msgbuilder.php`** — Messages are written with `msgwriter.sh` (DTMF or CLI).
- **`fzf`/`dialog` requirement** — `install.sh`/`upgrade.sh` no longer install or check for them (ASL's own `asl3-menu` still installs them).

### Fixed
- **`kerchunkd.sh`: daemon exited on every restart** — `[[ ! -f ... ]] && ...` returned 1 once the state files existed, and `set -e` ended the daemon (#4, Devin Frederick). Kerchunks are now detected with app_rpt's RF-only kerchunk counter, so node connects and other non-RF keyups no longer count, and the counter is seeded on first run so a restart doesn't treat the whole history as new (#4).
- **`msgwriter.sh`: slots 08/09 and system slots** — 08 and 09 failed as invalid octal after the message was written; slots 60-99 were overwritten before being rejected. Slots are now validated first (01-59 writable, 60-99 system).
- **Silent courtesy tones and telemetry under the `rp` language** — `defaultlanguage = rp` is set in `asterisk.conf`, not only `chan_dahdi.conf`, so app_rpt's internal channels find the sounds.
- **`upgrade.sh`: placeholder sounds never replaced** — Release sound files (`rpt/`, `_male/`, `_female/`, `_sndfx/`, `letters/`, `digits/`, `wx/`, `weather/`) are synced on every upgrade; `ids/`, `tails/` and `custom/` are left alone.
- **`install.sh`/`upgrade.sh`: root-owned `sounds/rp`** — `/usr/share/asterisk` is included in the ownership pass so scripts can write their generated sounds.
- **`upgrade.sh`, `install.sh`, `repair.sh`: `rm -rf` of a pre-rp `sounds/` directory** — Replacing a real `/opt/app_rpt/sounds` with a symlink deleted recorded IDs, tails and custom messages. On nodes where `/usr/share/asterisk/sounds` is itself a symlink to `/opt/app_rpt/sounds`, `sounds/rp` lived inside the old directory and was deleted as well. All three now hand the layout change to `migrate-lang.sh`, which never deletes anything.
- **`migrate-lang.sh`: unsafe on symlinked layouts** — Replaces parent symlinks into the old directory with real directories, removes `en` symlinks by resolved path (trailing-slash or relative targets were previously skipped), refuses if `sounds/rp` would resolve inside the old directory, copies `ids/ tails/ custom/ rpt/ recordings/` plus `voice_id`/`tail_message`, and moves the old directory to `backups/sounds_premigration_<timestamp>/` instead of deleting it. Safe to re-run; installed into `util/`.
- **`configkeeper.sh`: child auto-upgrade always failed and stopped all syncing** — It ran `util/upgrade.sh`, which can't find the release tree from `util/`; under `set -e` the failure ended the script before any config, script or sound sync. Hubs now stage the release in `${BASEDIR}/src` (`upgrade.sh`, `install.sh`) and children run `src/upgrade.sh`; a failure is logged and the sync continues.
- **`configkeeper.sh`: one failed `rsync` skipped every later step and the Asterisk reload** — Each sync is guarded and counted; files that did sync are still reloaded, and the script exits 1 if anything failed.
- **`configkeeper.sh`: hub version check used the asterisk user's SSH keys** — All hub connections now run as root (matching the syncs) with `BatchMode`/`ConnectTimeout`, so cron can't hang on a prompt. Recorded IDs are copied from the hub rather than mirrored with `--delete`.
- **`msgwriter.sh`: a typo could replace an ID with silence** — Unknown vocabulary codes were skipped and `xargs cat` with no input truncated the slot to 0 bytes. Every code is resolved before writing, the slot is built under a temporary name and moved into place, input without the `D` delimiter is rejected, and an empty CW ID is never written.
- **`ctwriter.sh`: CT slots 08 and 09 could not be programmed** — Bash parsed them as invalid octal. Type A (vocabulary) tones also never copied their sound (path doubled) while `rpt.conf` was still repointed, silencing the tone.
- **`weatherkeeper.sh`: decimals read as clock words** — Fractions were played with the two-digit `00`–`09` files ("o'clock", "oh four"); each fractional digit is now spoken individually. Whole numbers without a decimal point no longer repeat as the fraction ("thirty point three zero").
- **`configkeeper.sh` was never run** — `rpt.conf.example` now schedules it hourly (function `C5010`, macro `5010`). It exits immediately on hubs (`FETCHLOCAL` other than `1`), where it would have copied the hub's backup `config.ini` over its live one.
- **`datadumper.sh`: recordings pushed to the hub with `--delete`** — An empty or reimaged child could wipe the hub's copy of its recordings; the hub's own retention purge now handles cleanup.
- **`timekeeper.sh`: time clip written in place** — A failed build left a truncated `current_time.ulaw`; it is now built under a temporary name and moved into place.
- **`msgreader.sh`: loose slot match** — `"1"` matched slot `01`; slots must be two digits and match exactly. `restart.sh`/`msgreader.sh` no longer trip `set -u` when run without an argument.
- **`repair.sh`: `language=rp` never added to `chan_dahdi.conf`** — The `sed || sed` fallback never ran because `sed` succeeds on no match.
- **`restart.sh`: `eth0`/`wlan0` rejected** — Deployed `rpt.conf` files call `restart.sh eth0` and `restart.sh wlan0`; only `lan`/`wlan` were accepted, so those restarts played `program_error`. Both names now work.
- **`kerchunkd.service`: endless restart loop** — A daemon failing at startup was restarted every 10 seconds forever (188,000 restarts and ~17,000 log lines a day on one node). It now stops after 5 failures in 10 minutes, and `upgrade.sh` restarts it whenever the service is enabled so the fixed script is picked up.
- **No log rotation** — `/opt/app_rpt/log/*.log` grew without limit; `install.sh`/`upgrade.sh` now install `/etc/logrotate.d/app_rpt__ultra` (weekly, 8 kept, compressed).
- **`configkeeper.sh`: sound sync failed on migrated nodes** — rsync 3.5 refuses, as root, to write through the asterisk-owned `/opt/app_rpt/sounds` symlink; destinations are now resolved to real paths first. `migrate-lang.sh` no longer reports a clean `sounds/en/` when the package reinstall failed.
- **`tailkeeper.sh`: unrecorded tail slots played as silence** — The tail link pointed at `tail_message_N` whether or not it had been recorded. Only existing recordings are used now (time/temperature keep their equal share), a missing severe-weather recording falls back to the normal tail, and with nothing available the link is removed and logged once.
- **`configkeeper.sh`: hourly error on hubs without `rpt/nodenames`** — The separate `nodenames` sync is skipped when it lives inside `rpt/`, which is already mirrored.
- **`upgrade.sh`: hubs handed children old-format configs** — Children pull `config.ini` from the hub's `backups/<node>/` copy every hour, but `upgrade.sh` only migrated the node's own config, so a freshly upgraded child got an old-format config back (missing settings crashed `kerchunkd`). Upgrading a hub now migrates every `backups/<node>/config.ini` with the same carry-over rules, saving originals in the upgrade backup; copies that don't load cleanly are left untouched with a warning. Deliberately empty values now also survive over template placeholders.
- **`configkeeper.sh`: hourly sync undid state changes on child nodes** — Hub copies of config files are now applied only when they change, so `statekeeper.sh` changes (daytime, nighttime, net, ...) persist; Asterisk/allmon3 reload only when something was applied. **`statekeeper.sh`**: `default` and `tactical` logged each other's names, and `standard`, `severeweather` and `net` didn't record a state change at all.
- **`upgrade.sh`: settings reset on every upgrade** — `migrate_config` now carries over every non-empty, non-path setting from the existing `config.ini` (previously `AUTOUPGRADE`, ID/tail rotation, `KERCHUNK_*`, CT names and timers were reset to defaults).

---

## [2.0.8] - 2026-04-02

### Fixed
- **`weatheralert.sh`: Alert audio temp file vulnerable to `fs.protected_regular`** — `/tmp/weather_alert_message.ulaw` failed silently after first run (same root cause as 2.0.7 `weatherkeeper.sh` fix). Moved to stable per-node path `${BASEDIR}/lib/weatheralert_${MYNODE}.ulaw`.
- **`kerchunkd.sh`: PID/lock/state files in `/tmp` vulnerable to `fs.protected_regular`** — `/tmp/kerchunkd.pid`, `/tmp/kerchunkd.lock`, and `/tmp/app_rpt_kerchunk/` moved to `${BASEDIR}/lib/` per-node paths.
- **`statekeeper.sh`: State file in `/tmp` vulnerable to `fs.protected_regular`** — `/tmp/app_rpt_last_state` moved to `${BASEDIR}/lib/last_state_${MYNODE}`.
- **`statekeeper.sh`: sed injection via courtesy tone config values** — CT config values (e.g. `ct/unlinked`) containing `/` corrupted `rpt.conf` sed expressions. All CT variable substitutions now wrapped with `escape_sed_replacement()`.
- **`statekeeper.sh`: `set -euo pipefail` after `source common.sh`** — Moved before `source` so errors during `common.sh` loading are caught (same fix applied to `configkeeper.sh` in 2.0.7).
- **`weatheralert.sh`, `asterisk.sh`, `cmdparser.sh`, `ctkeeper.sh`, `ctwriter.sh`: `set -euo pipefail` after `source common.sh`** — Moved before `source` in all five scripts.
- **`msgwriter.sh`: `xargs cat` splits on whitespace** — Changed to `xargs -d '\n' cat` so sound file paths containing spaces are handled correctly.

### Infrastructure
- `escape_sed_replacement()` moved to `common.sh` so all scripts can use it (previously only available in `upgrade.sh`).

---

## [2.0.7] - 2026-04-01

### Fixed
- **`speaktext.sh`: Audio playback race condition** — `rpt localplay` is asynchronous and returns in ~55ms; the previous EXIT trap (`trap 'rm -f "${speakfile}.ulaw"' EXIT`) deleted the temp file before Asterisk could play it, resulting in silence. The temp file path is now a stable, per-node location (`/opt/app_rpt/lib/speakfile_${MYNODE}.ulaw`) and the EXIT trap has been removed.
- **`weatherkeeper.sh`: NOAA SWPC space weather fetch failure** — `SWPC_OUTPUT` was set to `/tmp/noaa-space-weather.json`. The Linux kernel's `fs.protected_regular` security feature prevents even root from overwriting files in world-writable sticky directories (e.g. `/tmp`) owned by another user. Once the `asterisk` cron created the file, all subsequent writes failed silently with `curl: (23) Permission denied`. Path moved to `/opt/app_rpt/lib/noaa-space-weather.json`.
- **`weatherkeeper.sh`: `jq` dependency not enforced at install time** — `jq` was listed as a dependency but not always present, causing `weatherkeeper.sh` to fail on every run with no weather data updates. The installer now ensures `jq` is available.
- **Allison Smith voice used for app_rpt telemetry instead of TMS5220** — ASL3 resolves `app_rpt` built-in sounds (link connect/disconnect, call proceeding, etc.) from `astdatadir/sounds/en/` which is `/usr/share/asterisk/sounds/en/` — the Allison Smith package location. Both `/usr/share/asterisk/sounds/en` and `/var/lib/asterisk/sounds/en` are now replaced with symlinks to `/opt/app_rpt/sounds` so all telemetry uses TMS5220 voices. A TMS5220 `alllinksrestored.ulaw` has been added to complete the `rpt/` sound set.
- **`msgwriter.sh`: Temp files vulnerable to `fs.protected_regular`** — Fixed paths `/tmp/cwmsg` and `/tmp/voicemsg` moved to `/opt/app_rpt/lib/cwmsg_${MYNODE}` and `/opt/app_rpt/lib/voicemsg_${MYNODE}` (per-node, outside sticky `/tmp`).
- **`kerchunkd.sh`: TOCTOU race in PID file check** — Replaced check-then-write PID file pattern with `flock -n` on a lock file for atomic single-instance enforcement.
- **`configkeeper.sh`: `--delete` on single-file rsync calls** — `rsync --delete` is only meaningful for directory syncs; removed from all five single-file `rsync -az` calls (config.ini, rpt.conf, manager.conf, extensions.conf, allmon3.ini).
- **`repair.sh`: `eval` used for fix command execution** — Replaced `eval "$fix_command"` with `bash -c "$fix_command"` at both call sites in `ask_repair()`.
- **`weatheralert.sh`: Flood messages announced as "heavy rain"** — Flash flood, flood, coastal flood, and lakeshore flood warnings/watches were built from `heavy.ulaw + rain.ulaw`. Changed to `high.ulaw + watt.ulaw + suffix_er.ulaw + warning/watch.ulaw` ("high water warning/watch") to match the correct TMS5220 sound set and more accurately describe the hazard.
- **`upgrade.sh`: sed substitution vulnerable to special characters in user values** — API keys, hostnames, and other user-supplied values containing `/`, `&`, or `\` would corrupt sed expressions. Added `escape_sed_replacement()` helper; all ten config sed substitutions now escape their values before substitution.
- **`kerchunkd.sh`: Daemon exits on transient loop iteration errors** — Extracted loop body to `_loop_iteration()` function; `main_loop()` calls it with `|| log_error …` so individual iteration failures are logged and recovered from without killing the daemon.
- **`install.sh`: Temp file leaked on crontab install failure** — `mktemp` temp file is now explicitly cleaned up if `crontab -u` fails.
- **`configkeeper.sh`: `set -euo pipefail` after `source common.sh`** — Moved `set -euo pipefail` to before the `source` line so errors during common.sh loading are caught.

### Changed
- **Log directory moved from `/var/log/` to `/opt/app_rpt/log/`** — All app_rpt logs (`app_rpt.log`, `state_history.log`, `kerchunk_stats.log`) are now written under `/opt/app_rpt/log/`, keeping all application data self-contained. The `upgrade.sh` migration step automatically moves existing logs from the old location on upgrade. Affected files: `common.sh`, `statekeeper.sh`, `kerchunkd.sh`, `kerchunkd.service`, `configkeeper.sh`, `weatheralert.sh`, `install.sh`, `upgrade.sh`, `repair.sh`.
- **`AUTOUPGRADE` now defaults to `1`** — Child node configs stored on the hub (`/opt/app_rpt/backups/<node>/config.ini`) now ship with `AUTOUPGRADE=1` so distributed deployments propagate upgrades automatically without manual intervention per-node.

### Infrastructure
- `upgrade.sh` now creates `/opt/app_rpt/log/` and migrates logs from `/var/log/` during the upgrade process.
- `install.sh` now creates `/opt/app_rpt/log/` with correct ownership (`asterisk:asterisk`, mode `775`) during fresh installs.
- `install.sh` and `upgrade.sh` now correctly replace `/usr/share/asterisk/sounds/en` and `/var/lib/asterisk/sounds/en` with symlinks to `/opt/app_rpt/sounds`, preserving the Allison Smith backup at `en.allison_backup`.

---

## [2.0.6] - 2026-01-25

### Added
- `common.sh` shared library for configuration loading, validation, and logging across all scripts
- `weatheralert.sh`: Space weather monitoring via NOAA SWPC (geomagnetic storms G1–G5, solar radiation storms S1–S5, radio blackouts R1–R5)
- `weatherkeeper.sh`: UV index warning audio generation (high UV ≥8, extreme UV ≥11)
- `kerchunkd.sh`: Kerchunk detection daemon with passive (statistics) and active (audio deterrence) modes
- `kerchunkd.service`: systemd unit for continuous kerchunk monitoring
- Hub/child architecture with `configkeeper.sh` auto-upgrade support

### Changed
- Security hardening: temp files use unique PID-based names to prevent symlink attacks
- All scripts updated to use `set -euo pipefail` and shared `common.sh` validation

### Fixed
- Weather data parsing rewritten using `jq` for robust JSON handling
- Wind direction audio correctly maps all 8 cardinal/intercardinal directions

---

## [2.0.5] - 2026-01-06

### Added
- Message slot reorganization: weather and space weather grouped into slots 60–69
- AllMon3 integration documentation

### Changed
- `idkeeper.sh`: Supports up to 3 rotating initial IDs and 5 pending IDs
- `tailkeeper.sh`: Supports temperature and time-of-day in tail message rotation
- Sound file structure reorganized under `_male/`, `_female/`, `_sndfx/` subdirectories

---

## [2.0.4] and earlier

Initial releases establishing the core framework: state management, rotating IDs, tail messages, weather alerting via NOAA NWS, weather conditions via Weather Underground, and full `app_rpt` integration without code modification.
