# Practical Usage Guide

Now that you understand the architecture, let's explore how to actually **use** the system in real-world scenarios.

## Common DTMF Commands

> [!IMPORTANT]
> **DTMF Command Disclaimer**: All DTMF sequences shown in this documentation are **examples only** and vary by installation and user configuration. Your actual function/macro numbers in `/etc/asterisk/rpt.conf` may be different. Always verify your specific configuration before using DTMF commands.

Here are the most frequently used commands you'll want to memorize or program into macros:

### System State Control
```
*C900#  - Automatic operations (normal; also clears a weather alert and resets link settings)
*C901#  - Day operations (scheduled 06:30)
*C902#  - Night operations (scheduled 22:30; autopatch off)
*C903#  - Net operations (no time-out, net courtesy tone)
*C904#  - Command operations (formerly tactical)
*C905#  - Limited operations (all links dropped, no linking or incoming connections)
*C906#  - Service operations (scheduler, kerchunk and alerts off while you work)
*C907#  - Secure operations (silent except the CW ID; no links, autopatch or scheduler; formerly stealth)
*C908#  - Weather alert (normally set by weatheralert.sh)
*C909#  - Severe weather alert (normally set by weatheralert.sh)
*C910#  - LiTZ alert (page control operators)
*C911#  - Grandfather clock
*C912#  - Announce the operating mode ("mode net operation")
*C913#  - Leave a forgotten mode (runs by itself; see below)
```
Each mode is a complete profile in `lib/states/` (see [REFERENCE.md](REFERENCE.md#statekeepersh)), so a mode always comes out the same whichever mode came before it. Weather alerts sit on top of the current mode and return to it when they clear. Modes chosen by hand are announced; scheduled changes are silent.

### Forgotten Modes

A node left in net, command or limited operations goes back to the mode the schedule calls for, silently, once nobody has keyed up for 30 minutes (`rptinacttime` in `rpt.conf`, in seconds; 0 turns it off). `INACTIVEMODES` in `config.ini` lists the modes. Service and secure operations stay until changed.

### Kerchunk Filter

With `first_keyup_min_time` (milliseconds) and `first_keyup_inactivity_time` (seconds) set in `rpt.conf`, the first key-up after a quiet spell has to last that long before the transmitter comes on. Both are 0 (off) as shipped; 200 and 180 are a good start.

### Keeping Recordings

Recordings are deleted after `RETENTION` days. To keep one, sign in on the hub's recordings page and click its star; click again to let it go. Nothing is heard on the air, and other visitors can't see what is marked. A recording kept past `RETENTION` leaves the public list, though anyone who already has its address can still open it.

Use **Sign in** at the bottom of the page. Only administrators see and set stars. The **Commands** view, for control operators and administrators, lists the commands each node was given. See [Accounts](#accounts).

### Accounts

The hub's account page, `https://<hub>/account/`, is one sign-in for Allmon3, recordings and the manual pages. People ask for an account there, and an administrator approves or denies them and picks a level:

|Level|Can|
|-|-|
|User (guest user)|Sign in, read the repeater manual, see the mailbox directory|
|Power User (club member)|Also send commands from Allmon3, except the locked ones, and have a mailbox|
|Control Operator|Also set up an authenticator for `*CA`, see the command log, edit autodialers and mailboxes|
|Administrator|Also manage accounts and the emergency numbers, and mark recordings to keep|

After installing, make yourself an administrator, on the hub:

```bash
sudo /opt/app_rpt/bin/accountkeeper.sh level <callsign> administrator    # if you already use Allmon3
sudo /opt/app_rpt/bin/accountkeeper.sh add <callsign> administrator      # if you don't: prints a code to set a password
```

People with an authenticator enter its code when they sign in. Managing accounts and lists needs one; the command prints a setup code if you have none. After losing a phone, sign in with a new setup code (`accountkeeper.sh setupcode <callsign>`). `accountkeeper.sh mail` sets up outgoing email, for approvals and password resets; without it, administrators pass on codes themselves.

**Hub logins and SSH keys** on the account page lets administrators log in to the hub over SSH. The key goes to the login named after their callsign in lower case, which an administrator can add on the same page; a key never opens `root`. If that login may use `sudo`, the key gives full control of the hub. Lowering someone's level or removing them removes the keys added on the page, but not keys set up on the hub itself, and doesn't end a session already open. Removing an account doesn't remove the login: turn that off or remove it on the same page, which also ends its sessions. A removed login's files go to `/var/lib/app_rpt__ultra-accounts/old-logins`.

Don't use `allmon3-passwd` on the hub or its nodes for people with an account: the hub writes Allmon3's users. People in Allmon3's file without an account are left alone on the hub, and copied to its nodes with the rest. While a control operator is logged in to a node with `*CA`, that node accepts the locked commands from anyone who can send it commands, including Power Users in Allmon3.

### Commands from Allmon3
Once a hub has an administrator, commands sent from its Allmon3 page are checked against the sender's level. People sign in on the `/account/` page to send them; Allmon3's own login is only enough to look.

|Command|Power User|Control Operator, Administrator|
|-|-|-|
|Status views|Yes|Yes|
|`rpt fun` with open commands, such as linking|Yes|Yes|
|`rpt fun` with `*C0` to `*C9`, also by way of a macro|No|Yes, and app_rpt still wants its own login when the lock is on|
|`rpt cmd` with `cop`, `ilink`, `status` or `remote`; changes to the allowlist and denylist|No|Yes, signed in with the authenticator|
|Anything else, such as macro-only commands (`*MC901`) or `rpt cmd ... cmd`, which runs programs|No|No|

* The recordings page's command log shows who sent what from Allmon3, including what was refused.
* On child nodes, Allmon3 only shows things. Send commands from the hub's page, which has all the nodes.
* Until the hub has an administrator, everybody with an Allmon3 login can send everything, as Allmon3 does by itself.
* If the account service stops, commands from the web are refused. The radio, the scheduler and `rptop` aren't affected.

### Control Operator Login
```
*CA + 4-digit ID + 6-digit code   - Log in (function complete tones; a refusal is silent)
*CB#                              - Back to normal: the mode the schedule calls for now
*CC#                              - Check: "control operator on" or "off"
*CD#                              - Log out
```
Off as shipped. To put the `*C0`-`*C9` commands behind it, as root on the node:
```bash
/opt/app_rpt/bin/authkeeper.sh adduser 1234   # add the secret to an authenticator app
/opt/app_rpt/bin/authkeeper.sh enable         # "disable" undoes it
```
Codes depend on the clock: a node that starts without internet and has no real-time clock refuses every login until its time is right. See [REFERENCE.md](REFERENCE.md#authkeepersh).

#### Macros that need no login
A macro can open one locked command to everyone, so users can do what you choose without a login. Write the command with an M in front: `*MC901` for `*C901`.
```
*508000 - Back to normal (*CB)
*508001 - Day operations         (commented out as shipped)
*508002 - Night operations       (commented out as shipped)
*508003 - Net operations         (commented out as shipped)
```
They are under "User Macros" in `rpt.conf`. After changing one that has `*MC...`, run `authkeeper.sh apply` as root and reload app_rpt. If one is abused, remove it the same way; the command itself still works for control operators.

### Message Playback (Slot System)
```
*83XX#  - Play message slot XX (00-99)

Common slots:
*8300#  - Slot 00: CW ID
*8370#  - Slot 70: Current temperature
*8371#  - Slot 71: Wind conditions
*8379#  - Slot 79: UV index warning (if active)
*8396#  - Slot 96: "Net in 1 minute"
*8397#  - Slot 97: "Net in 5 minutes"
*8398#  - Slot 98: "Net in 10 minutes"
*8399#  - Slot 99: "Net in 15 minutes"
```

### Readbacks
```
*57     - app_rpt__ultra version ("version 2 point 0 point 13")
*79     - app_rpt (Asterisk module) version
*81     - Current time
*82     - Current date
*58KKK  - Touch-Tone pad test: reads back the keys decoded ("1 2 3 A"), 1.5 seconds
          after the last one.  0-9 and A-D only: * starts a new command, # ends one.
*59     - Signal report test (below)
```

#### Signal report test (`*59`)
Key up, send `*59`, keep talking, then unkey: the rest of that transmission is played back, so you hear how you sound through the repeater (app_rpt's "parrot once"). With an RSSI source set up (`SIGREPORT_RSSI` in `config.ini`), the controller also measures your signal while you talk and, after the playback, reads it out as an S-meter would: "S 7", "S 9", "S 9 plus 20 D B". The RSSI voltage is converted to dBm with a two-point calibration (`SIGREPORT_CAL`) and to S-units from `SIGREPORT_S9` (-93 dBm above 30 MHz, 6 dB per S-unit). `sigreport.sh read` prints one reading for calibration. See [REFERENCE.md](REFERENCE.md#sigreportsh) for the hardware.

#### RC-850 demonstration messages
The RC-850's demo prefix played the stored IDs, the time and the firmware level. Here those are message slots, played with `*83`:

|RC-850 demo|Here|
|-|-|
|0 Initial ID|`*8301`-`*8303`|
|1 Forced CW ID|`*8300`|
|2 Anxious ID|`*8304`|
|3-5 Pending ID 1-3|`*8305`-`*8307` (pending 4-5: `*8308`, `*8309`)|
|6 Special ID|`*8310`|
|7-8 Timeout / timeout clear|_none_ (app_rpt has no such messages)|
|9 Time of day|`*81`|
|`*` Firmware revision|`*57` (app_rpt__ultra), `*79` (app_rpt)|
|`**`1-5 Bulletin board|`*8320`-`*8324`|
|Call slot + demo tag|`*54` (below)|

### Mailboxes
Mailboxes work like the RC-850's. Everyone has a mailbox: a 2-digit box number (00-99) in `/opt/app_rpt/lib/mailboxes.txt` (`<box> <name>`, such as `07 W1AW` or `08 W1AW mobile`; lowercase words are said as words, anything with a digit is spelled). Mail is a recording of the sender's own voice (message 0) or a predefined message (1-9, and A-D for control operators), with wording such as "please call me". Program the predefined ones with the message writer like any other slot, e.g. `*C7041D967751920` for "please call me" (3-digit vocabulary codes from `vocabulary.txt`, keyed with nothing between them). Mail says who it's for and who it's from, and can carry up to 11 digits: a phone number, a frequency, a node. Anyone may leave mail for anyone, and read or clear any mailbox.
```
*51TTFF0        - Record a message for box TT from box FF
*51TTFFN        - Leave message N (1-9 or A-D) for box TT from box FF
*51TTFFNDDDD    - ...followed straight on by up to 11 digits
                  e.g. *51060555551212 leaves message 5 for box 06 from
                  box 05, with "5 5 5 1 2 1 2"
*52BB           - Read mailbox BB: callsign, count, then each message:
                  from whom, when ("today at 3 15 p m"), the message
                  and any digits
*53BB           - Clear mailbox BB
*55             - Who has mail: "messages for ..." or "no messages"
*56N            - Preview predefined message N (1-9 or A-D)
```
The predefined messages ship with defaults, built into each slot only while it's empty (your own are never replaced; `lib/defaultmessages.txt`):

|N|Slot|Default|
|-|-|-|
|0||_your own recording_|
|1|41|please call me|
|2|42|call me at ... (follow with a phone number)|
|3|43|call me on ... (follow with a frequency)|
|4|44|call me on node ... (follow with a node number)|
|5|45|call me tonight|
|6|46|call me tomorrow|
|7|47|please call home|
|8|48|meet me on the net tonight|
|9|49|club meeting tonight|
|A|57|intruder alert, node ... (follow with a node number)|
|B|58|please check node ... (follow with a node number)|
|C|59|please call a control operator|
|D||L I T Z emergency alert, node ... (someone sent Long Tone Zero; always these words)|

**Long Tone Zero:** every LiTZ alert also leaves message D for box 99 from box 00, with the node number, so the control operators know about it even if nobody answered. A newer alert from the same node replaces the older one; `log/` has them all.

#### Warnings

The repeater leaves these for box 99 by itself, on the node and on its hub, and the hub emails every administrator (if [email is set up](#accounts)). They need boxes 00 and 99 in `mailboxes.txt`.

|Mail|When|
|-|-|
|A|A control operator is locked out after wrong codes (`*CA`), someone tries 5 unknown user IDs in 15 minutes, or someone enters too many wrong passwords or codes on the account page|
|B|A Raspberry Pi has too little voltage for 10 minutes on end; the processor reaches `WARNTEMP`; a disk is `WARNDISK` percent full; a node in `WATCHNODES` hasn't been in touch with the hub for 20 minutes|
|D|Someone sent Long Tone Zero|

A problem gets one warning, and another only if it comes back a day or more later (low power: a week). Intruder alerts come at most once an hour, and Long Tone Zero is emailed at most once in 10 minutes for each node. The email says what the problem is; the mail only names the node. If the hub can't be reached, the warning is passed on when it can, for up to a day. Clear the mail on each node: `*5399` only clears the node it's sent to.

**Recording:** after `*51TTFF0`, release PTT. The node says "transmit message for W 1 A W from K 1 A B C" and beeps. Wait until it stops transmitting, key up, talk, and release PTT. It plays the message back and says who it's for. It uses app_rpt's parrot, so it needs no extra Asterisk module and works on half-duplex nodes. Nothing is kept if nobody talks within 20 seconds ("message cancelled"), or if the message is silent, under a second or over 60 seconds. A box holds up to 10 recordings; they're in `sounds/mail` and are deleted with their mail. A pause of more than a second ends the recording. Recordings stay on the node they were made on, like all mail.

**Boxes 00 and 99** are for the repeater and the control operators. While the control operator login is on (`authkeeper.sh`), mail can only be sent from them by someone who is logged in, and A-D can only be sent from them. Anything else is answered "error". Anyone can still leave mail _for_ them, and read or clear them.

The upgrade from 2.0.22 or earlier moves messages 0-8 to 1-9, with any you changed and the mail that is waiting. "Thank you" is gone. A message of your own in the old 9, or in slots 57-59, moves to a free slot from 51 to 56.

Every action is read back, e.g. "message for W B 6 X Y Z from W A 6 A B C, thank you". Leaving the same mail twice keeps one copy. While anyone has mail, "messages for <callsign> ..." plays as a tail message (`MAILTAIL`). Mail older than `MAILRETAIN` days (default 7) is removed hourly.

Key the digits after a command without pausing: when a shorter entry is already complete (`*51TTFFN` before the digits), app_rpt waits only 1.5 seconds for more. Never key `*` inside a command's digits: app_rpt takes it as the start of a new command, and the rest of the digits run as that command.

### Demonstration Messages
Slots 25-29 (`custom/demonstration_1`-`5`) hold demonstration messages, programmed like any other slot (`*C7025D...`). `*54` is the RC-850's "demo tag": a mailbox's callsign from `mailboxes.txt`, then the message, so "is one sexy ham radio operator" becomes "K4ABC ... is one sexy ham radio operator". A demonstration message on its own is `*8325`-`*8329`. Defaults, built only into empty slots: 1 "is one sexy ham radio operator", 2 "is a bozo", 3 "is grouchy today", 4 "congratulations", 5 "is net control".
```
*54NBB   - Speak mailbox BB's callsign, then demonstration message N (1-5)
           e.g. *54100 -> callsign of box 00 + slot 25
```

### Autodial
Autodial slots are 3-digit numbers in `/opt/app_rpt/lib/autodialers.txt`, one per line: `<slot> <number> <tag ...>`:
```
100 4125551212 MYC4LL mobile
101 7245551212 MYC4LL home
```
`*60` reads the slot back, tag first, then the number in groups ("M Y C 4 L L mobile ... 4 1 2 ... 5 5 5 ... 1 2 1 2"), and dials it through the node's `[pbx]` context, as `*A` would. `*D` hangs up.
```
*60SSS   - Autodial slot SSS
```
In the tag, capitals and digits are spelled out and lowercase words are spoken from the `_male` vocabulary (`sounds/_male`). A lowercase word that isn't there is spelled instead, and logged. Dialing needs a working `[pbx]` context (a phone route) on the node; without one, the slot is read back and the call goes nowhere. The emergency slots below are separate.

### Emergency Autodial
```
*9SS          - Call emergency slot SS: its tag is said, then the number is dialed
*9<number>    - Call any number directly
*D            - Hang up
```
Slots are 2-digit numbers in `/opt/app_rpt/lib/emergency_autodialers.txt` (`<slot> <number> <tag>`). The shipped numbers are made up and are refused until you replace them. `*9` works in every operating mode, needs an `[e911]` context with a phone route, and says "phone patch off" when there is none. Child nodes get the hub's list.

### Autopatch Readback & Redial
`*A` reads the number back in groups before dialing it ("4 1 2 ... 5 5 5 ... 1 2 1 2"), as the RC-850 and CAT controllers did. The number is dialed 1.5 seconds after the last digit. A number the node's `[pbx]` context has no match for is refused with "program error" and not dialed.
```
*A<number>  - Read the number back, then dial it
*AA         - Redial the last number called with *A or *60, within 10 minutes
              ("no number" when there isn't one)
*D          - Hang up
```

### Remote Base (`*B`)
A Kenwood TM-V71A or TM-D710G/GA on its own USB interface, controlled over its PC port by `710.sh` from [AI3I/Kenwood](https://github.com/AI3I/Kenwood). Every change is read back: side, frequency, offset direction and amount, tone, modulation (when not FM), reverse and power, e.g. "remote side A 1 4 6 point 9 4 0 minus 6 0 0 kilo hertz encode 1 0 0 point 0 power high".
```
*B0           Read back the remote's setting
*B0MMM        Read memory MMM (3 digits) without changing to it
*B1MMMMFFF    Frequency: four MHz digits (padded with 0), then the rest:
              *B10146520 = 146.520, *B104460125 = 446.0125,
              *B11296100 = 1296.100 (23 cm, side B receive only).
              Standard offset applied (RBAUTOOFFSET). Same band only:
              recall a memory to change bands
*B2M          Recall memory M (1-3 digits)
*B29MMM       Store the current setting in memory MMM (3 digits)
*B30/31/32    Simplex / minus / plus (standard offset if none is set)
*B40          Tone off
*B41TT        Tone (encode only) by table ID: *B4112 = 100.0
*B41TTTT      ...or by tenths of a hertz: *B411000 = 100.0
*B42TT        CTCSS (encode and decode) by table ID: *B4208 = 88.5
*B42TTTT      ...or by tenths of a hertz: *B42885 = 88.5
              (tone IDs: docs/TABLES.md, Remote Base Tones)
*B43CCC       DCS by code: *B43023
*B51/52/53    Power low / medium / high
*B61/62       Side A / B (also *B6A, *B6B); PTT and control follow
*B71/72/70    Link the remote's node transceive / monitor only; unlink
*B81/82/83    FM / NFM / AM (AM is for the air band)
*B90/91       Reverse off / on
```

**Setting it up:**
1. Install [AI3I/Kenwood](https://github.com/AI3I/Kenwood) so `710.sh`, `710.py` and `client710.py` are together (e.g. clone it to `/opt/Kenwood` and link `710.sh` to `/usr/local/bin/710.sh`), with `python3-serial` and `bc`. Set the radio's PC port speed to 57600. The `asterisk` user must be in the `dialout` group.
2. Give the radio's USB audio interface its own private node: a `simpleusb.conf` device stanza and an `rpt.conf` node stanza (`rxchannel=SimpleUSB/<device>`, `duplex=0`), with the node listed in `[nodes]`.
3. In `config.ini`, set `RBNODE` to that node number. Set `RBPORT` if more than one USB serial cable is plugged in, and set `RBCTL` if `710.sh` is somewhere other than `/usr/local/bin`.
4. Test from the shell: `sudo -u asterisk /opt/app_rpt/bin/remotebase.sh 0`.

### ID and Tail Message Control
```
*C801#  - Enable Special ID
*C802#  - Disable Special ID
*C803#  - Enable tail messages
*C804#  - Disable tail messages
*C805#  - Enable ID rotation
*C806#  - Disable ID rotation
```

## Daily Operation Scenarios

### Scenario 1: Starting Your Day (Morning Routine)

**Goal**: Switch from nighttime to daytime operations

```bash
# Via DTMF:
*C901#    # Switch to day operations

# Or via command line (remote management):
ssh user@repeater.example.com "sudo -u asterisk /opt/app_rpt/bin/statekeeper.sh day"
```

**What happens automatically:**
- Tail messages switch to daytime rotation
- Timers adjust for active operations
- Temperature announcements enabled
- Operating mode changes to "day"

### Scenario 2: A Weekly Net

**Goal**: The repeater announces the net, changes to net mode and changes back, with nobody pressing anything

Put the net in `[schedule]` in _rpt.conf_ (macro = minute hour day month weekday). This one is on Tuesdays from 19:30 to 20:30:
```ini
7104=15 19 * * 2    ; Announce net in fifteen minutes
7103=20 19 * * 2    ; Announce net in ten minutes
7102=25 19 * * 2    ; Announce net in five minutes
9003=28 19 * * 2    ; Net Operations
7101=29 19 * * 2    ; Announce net in one minute
9001=30 20 * * 2    ; Day Operations
```
If the [login lock](#control-operator-login) is on, run `authkeeper.sh apply` as root afterward; it changes `9003` and `9001` to the macros the scheduler can use. Then reload app_rpt.

**What net mode does:**
- Uses the net courtesy tone (`CTNET`)
- Turns off the time-out
- Uses the special ID, and plays tail messages at most once an hour
- Ignores weather alerts and kerchunking

**By hand**, only when something isn't on the schedule or doesn't go to plan:
```
*C903#    # Net mode, for a net that isn't scheduled or runs over
*CB#      # Back to normal, if a net ends early
```
Net mode also ends by itself after 30 quiet minutes (see [Forgotten Modes](#forgotten-modes)).

### Scenario 3: Weather Alert Response

**When NOAA alert detected**, weatheralert.sh automatically:
1. Detects alert via API poll (every minute)
2. Switches to weather alert or severe weather mode
3. Changes tail message to announce alert
4. (Severe only) Sends two-tone page

**Manual weather alert invocation:**
```
*C908#    # Weather alert (routine)
*C909#    # Severe weather alert (aggressive)
```

**Check current weather:**
```
*8370#    # Temperature
*8371#    # Wind
*8372#    # Pressure
*8373#    # Humidity
```

**Check space weather:**
```
*8362#    # Geomagnetic storm (if active)
*8365#    # Radio blackout (if active)
*8368#    # Solar radiation (if active)
```

**Return to normal after alert clears:**
```
*C900#    # weatheralert.sh will auto-clear when alert expires
```

### Scenario 4: Command Operations

**Goal**: An event or emergency net with a distinct courtesy tone and no interruptions

```
*C904#    # Command operations (formerly tactical)
```

**What command operations do:**
- Command courtesy tone (`CTTAC` in config.ini)
- Special ID in place of the normal IDs
- Tail messages only once an hour
- Scheduler, kerchunk monitoring and NWS alert handling off

**If the repeater should say nothing but its CW ID, and drop off the network:**
```
*C907#    # Secure operations (formerly stealth)
```

**Return to normal:**
```
*C900#    # Automatic operations
```

## Utility Scripts Reference

These user-facing utilities aren't in cron but are available for manual invocation or DTMF integration:

### sayip.sh
**Purpose**: Announces IP addresses for remote management

**Usage:**
```bash
/opt/app_rpt/bin/sayip.sh [interface]

# Examples:
/opt/app_rpt/bin/sayip.sh eth0     # LAN IP address
/opt/app_rpt/bin/sayip.sh wlan0    # WiFi IP address
/opt/app_rpt/bin/sayip.sh tun0     # VPN IP address
/opt/app_rpt/bin/sayip.sh          # All configured interfaces
```

**DTMF Integration (add to rpt.conf):**
```ini
[functions]
9001=cmd,/opt/app_rpt/bin/sayip.sh eth0
9002=cmd,/opt/app_rpt/bin/sayip.sh wlan0
```

**What it does:**
1. Reads IP address from `ip addr show`
2. Converts to TMS5220 speech: "ethernet address 192.168.1.100"
3. Plays via `rpt localplay`

**Use case**: You're on the road, need to SSH into your repeater, but don't remember the IP. Key *9001# and listen!

### speaktext.sh
**Purpose**: Spell out text character-by-character using phonetic alphabet

**Usage:**
```bash
/opt/app_rpt/bin/speaktext.sh "text" [File]

# Examples:
/opt/app_rpt/bin/speaktext.sh "w3xyz"
# Spells: "W 3 X Y Z" and plays immediately

/opt/app_rpt/bin/speaktext.sh "192.168.1.1" File
# Spells: "1 9 2 POINT 1 6 8 POINT 1 POINT 1"
# Generates /tmp/speakfile.ulaw without playing
```

**How it works:**
1. Converts text to lowercase
2. Processes character-by-character:
   - Letters (A-Z): Uses `letters/` directory
   - Digits (0-9): Uses `digits/` directory
   - Special chars: `. + - = @ # *` (says "point", "plus", "minus", etc.)
3. Concatenates character audio into `/tmp/speakfile.ulaw`
4. Plays via `rpt localplay` (unless "File" argument given)

**Use case**: Spelling out callsigns, IP addresses, serial numbers, or short identifiers

**Note**: This script spells character-by-character, it does NOT speak full words. For word-based speech, use the TMS5220 vocabulary files directly (see TABLES.md) or record custom messages with `msgwriter.sh`.

### saymsg.sh
**Purpose**: Say a phrase built from sound files, vocabulary words and spelled text. The readbacks (`*57`, `*81`, `*82`, mail, `*54`, `*60`) all use it.

**Usage:**
```bash
/opt/app_rpt/bin/saymsg.sh <token> ...             # say it on the node
/opt/app_rpt/bin/saymsg.sh -f <file> <token> ...   # only build <file>.ulaw

# Examples:
/opt/app_rpt/bin/saymsg.sh rpt/current_time        # the time (*81)
/opt/app_rpt/bin/saymsg.sh rpt/version :version    # "version 2 point 0 point 13" (*57)
/opt/app_rpt/bin/saymsg.sh W1AW mobile             # "W 1 A W mobile"
```

**Tokens** (separated by spaces):
- Contains `/`: a sound file under `/opt/app_rpt/sounds` (no `.ulaw`), e.g. `rpt/current_time`, `custom/mailbox_0`, `_male/15`
- All lowercase: a word from `sounds/_male` (`home`, `police`, `a_m`); one that isn't there is spelled out and logged
- Anything else: spelled like `speaktext.sh` (letters, digits, `. + - = @ # *`)
- `,`: a short pause
- `:version`: the app_rpt__ultra version

### gpio.sh
**Purpose**: Control GPIO pins for external hardware (relays, indicators, sensors)

**Usage:**
```bash
/opt/app_rpt/bin/gpio.sh <pin> <on|off|read>

# Examples:
/opt/app_rpt/bin/gpio.sh 17 on      # Turn on GPIO17 (relay/LED)
/opt/app_rpt/bin/gpio.sh 17 off     # Turn off GPIO17
/opt/app_rpt/bin/gpio.sh 27 read    # Read GPIO27 status (sensor)
```

**DTMF Integration for remote control:**
```ini
[functions]
9101=cmd,/opt/app_rpt/bin/gpio.sh 17 on    # Activate relay 1
9102=cmd,/opt/app_rpt/bin/gpio.sh 17 off   # Deactivate relay 1
9111=cmd,/opt/app_rpt/bin/gpio.sh 27 on    # Activate relay 2
9112=cmd,/opt/app_rpt/bin/gpio.sh 27 off   # Deactivate relay 2
```

**Real-world applications:**
- **Repeater site control**: Turn on/off equipment (fans, heaters, transmitters)
- **Status indicators**: LED panel showing repeater mode
- **Security**: Door locks, camera triggers
- **Sensors**: Read door status, temperature sensors, battery voltage

**Hardware requirements:**
- Raspberry Pi or similar with GPIO pins
- Relay modules for switching AC/DC loads
- LEDs with current-limiting resistors
- Sensors with appropriate interfaces

**Example: Remote fan control**
```bash
# Check temperature
TEMP=$(asterisk -rx "rpt stats 1999" | grep -i temperature | awk '{print $NF}')

# If over 80°F, turn on fan via GPIO
if [[ ${TEMP%%.*} -gt 80 ]]; then
    /opt/app_rpt/bin/gpio.sh 17 on
    # Play pre-recorded message (create with msgwriter.sh)
    asterisk -rx "rpt localplay 1999 /opt/app_rpt/sounds/custom/fan_on"
fi
```

### wireless.sh
**Purpose**: Announce WiFi connection status and signal strength

**Usage:**
```bash
/opt/app_rpt/bin/wireless.sh [interface]

# Examples:
/opt/app_rpt/bin/wireless.sh wlan0    # Specific interface
/opt/app_rpt/bin/wireless.sh          # Default wireless interface
```

**DTMF Integration:**
```ini
[functions]
9003=cmd,/opt/app_rpt/bin/wireless.sh
```

**What it announces:**
- Connected/disconnected status
- SSID name
- Signal strength (excellent/good/fair/poor)
- Link quality percentage

**Use case**: Remote site monitoring - is the wireless backhaul still connected?

**Output example**: "wireless connected to repeater backhaul signal strength excellent"

## Integration Scenarios

### Scenario: Automated Weather Response

**Goal**: Automatically switch modes based on NOAA alerts

**How it works (already configured):**
1. `weatheralert.sh` polls NOAA every minute
2. Detects alerts for your NWSZONE
3. Classifies severity (routine vs. severe)
4. Calls `statekeeper.sh` automatically:
   - Routine: `statekeeper.sh weatheralert`
   - Severe: `statekeeper.sh severeweather` (with two-tone page)

**What you hear:**
- **Routine alert**: Tail message changes to "weather alert", normal operations
- **Severe alert**: Two-tone page (330Hz + 569Hz), tail message "severe weather alert", timers relaxed

**Manual testing:**
```bash
# Simulate weather alert
sudo -u asterisk /opt/app_rpt/bin/statekeeper.sh weatheralert

# Simulate severe weather
sudo -u asterisk /opt/app_rpt/bin/statekeeper.sh severeweather

# Return to normal
sudo -u asterisk /opt/app_rpt/bin/statekeeper.sh automatic
```

### Scenario: Scheduled State Changes

**Goal**: Automatically switch between daytime/nighttime modes

**Method 1: *Asterisk* scheduler (`rpt.conf`)**
```ini
[schedule]
; At 0700 local time, switch to daytime
0 7 * * * = C901    ; Day operations

; At 2200 local time, switch to nighttime
0 22 * * * = C902   ; Night operations
```

**Method 2: Cron job**
```bash
# Add to asterisk user crontab:
0 7 * * *    /opt/app_rpt/bin/statekeeper.sh day scheduled
0 22 * * *   /opt/app_rpt/bin/statekeeper.sh night scheduled
```

**Why use scheduler vs. cron?**
- **Scheduler**: Integrated with *Asterisk*, respects local timezone, can be overridden via DTMF
- **Cron**: Independent of *Asterisk*, survives *Asterisk* restarts, more flexible

### Scenario: Custom Message on Net Start

**Goal**: Play custom "net starting" message before switching to net mode

**Steps:**
1. **Build the message** (log in first if the login lock is on), here in slot 51, from 3-digit word codes in [TABLES.md](TABLES.md):
   ```
   *C7051D967751920    # "please call me" in slot 51
   ```

2. **Create macro in `rpt.conf`:**
   ```ini
   [macro]
   9900=*8351#*C903#    ; Play slot 51, then switch to net mode
   ```

3. **Use it:**
   ```
   *509900   # Plays your custom message, then enters net mode
   ```

### Scenario: Multi-Site Weather Data Sharing

**Goal**: Hub fetches weather data once, child nodes use cached data

**Hub node configuration (`config.ini`):**
```ini
FETCHLOCAL=0           # Hub fetches from Weather Underground
WUAPIKEY=your_key      # Your Weather Underground API key
WUSTATION=KSTEXAS123    # Local weather station
```

**Child node configuration (`config.ini`):**
```ini
FETCHLOCAL=1                     # Pull from hub
FETCHPOINT=hub.example.com       # Hub hostname/IP
AUTOUPGRADE=1                    # Auto-upgrade when hub version changes
```

**What happens:**
- Hub runs `weatherkeeper.sh` every 15 minutes, fetches from WU API
- Hub stores data in `/opt/app_rpt/lib/wunderground.out`
- On child nodes, `weatherkeeper.sh` (also every 15 minutes) pulls the hub's
  `wunderground.out` via `rsync` instead of calling the API
- Child nodes build their announcements from the hub's data (no API calls)
- All nodes announce same weather data
- API rate limits: 1 request serves 10 nodes!

**Benefits:**
- Single API key for entire network
- Consistent weather data across sites
- Centralized version control
- Auto-upgrade capability

### Scenario: Remote Site Monitoring via DTMF

**Goal**: Check remote repeater site status from any radio

**Custom monitoring script (`/opt/app_rpt/bin/sitestatus.sh`):**
```bash
#!/bin/bash
source /opt/app_rpt/bin/common.sh

# Announce site name
asterisk -rx "rpt localplay ${MYNODE} ${SOUNDS}/custom/site_name"

# IP address
/opt/app_rpt/bin/sayip.sh eth0

# Wireless status
/opt/app_rpt/bin/wireless.sh wlan0

# Temperature
asterisk -rx "rpt localplay ${MYNODE} ${SOUNDS}/wx/temp"

# System uptime (spell out the number)
UPTIME_DAYS=$(awk '{print int($1/86400)}' /proc/uptime)
/opt/app_rpt/bin/speaktext.sh "${UPTIME_DAYS}"  # Spells digits: "3 5" for 35 days
```

**DTMF integration (rpt.conf):**
```ini
[functions]
9999=cmd,/opt/app_rpt/bin/sitestatus.sh    # Site status report
```

**Usage**: Key *9999# from any radio to hear complete site status!

## Customization Recipes

### Recipe 1: Add Your Own Courtesy Tone

**Goal**: Create a custom courtesy tone using Audacity or other audio editor

**Steps:**
1. **Record/edit audio**:
   - Keep it short (< 500ms)
   - Export as 8kHz, mono, µlaw (.ulaw)

2. **Upload to repeater:**
   ```bash
   scp my_custom_ct.ulaw user@repeater.example.com:/tmp/
   ssh user@repeater.example.com "sudo mv /tmp/my_custom_ct.ulaw /opt/app_rpt/sounds/custom/ct99.ulaw"
   ```

3. **Configure in config.ini:**
   ```ini
   CTCUSTOM=ct99    # Your custom tone
   ```

4. **Use in statekeeper.sh** or apply manually:
   ```bash
   /opt/app_rpt/bin/ctkeeper.sh ct99
   ```

### Recipe 2: Create a Custom Tail Message

**Goal**: Add your own voice announcement as tail message

**Method 1: Via DTMF (easiest)**
```
*C7011D967751920    # "please call me" in slot 11 (tail_message_1)
```

**Method 2: Your own voice**
```bash
# Record it on a computer or phone as 8 kHz mono .ulaw, then upload it
scp my_tail.ulaw user@repeater.example.com:/tmp/
ssh user@repeater.example.com "sudo mv /tmp/my_tail.ulaw /opt/app_rpt/sounds/tails/tail_message_1.ulaw"
```

**Enable rotation:**
```ini
# config.ini
ROTATETMSG=1     # Enable tail rotation
TAILMSG=1        # Use tail_message_1
```

### Recipe 3: Add Space Weather to Tail Rotation

**Goal**: Include space weather alerts in tail message rotation

**Edit tailkeeper.sh** (around line 50):
```bash
# Add after temperature/time logic:
if [[ -f "${SOUNDS}/weather/space_geomag_minor.ulaw" ]]; then
    asterisk -rx "rpt playback ${MYNODE} ${SOUNDS}/weather/space_geomag_minor"
elif [[ -f "${SOUNDS}/weather/space_radio_moderate.ulaw" ]]; then
    asterisk -rx "rpt playback ${MYNODE} ${SOUNDS}/weather/space_radio_moderate"
fi
```

**Or use DTMF manually when storm detected:**
```
*8362#    # Play geomagnetic storm alert (if active)
```

### Recipe 4: GPIO-Based Emergency Broadcast

**Goal**: Physical panic button triggers emergency broadcast

**Hardware**: Button connected to GPIO23 (pull-down resistor)

**Monitoring script** (`/opt/app_rpt/bin/panic_monitor.sh`):
```bash
#!/bin/bash
while true; do
    # Read GPIO23
    STATUS=$(/opt/app_rpt/bin/gpio.sh 23 read)

    if [[ "$STATUS" == "HIGH" ]]; then
        # Panic button pressed!
        asterisk -rx "rpt localplay 1999 /opt/app_rpt/sounds/custom/emergency_broadcast"

        # Send two-tone page
        asterisk -rx "rpt localplay 1999 |it330,569,3000"

        # Switch to command operations
        /opt/app_rpt/bin/statekeeper.sh command

        # Wait for button release
        sleep 5
    fi

    sleep 1
done
```

**Run as systemd service** (survives reboots):
```bash
# Create /etc/systemd/system/panic-monitor.service
sudo systemctl enable panic-monitor
sudo systemctl start panic-monitor
```

## Quick Troubleshooting

**Problem**: Temperature not announcing
```bash
# Check if weatherkeeper is running
sudo crontab -u asterisk -l | grep weatherkeeper

# Check if API key configured
grep WUAPIKEY /opt/app_rpt/config.ini

# Manually run to see errors
sudo -u asterisk /opt/app_rpt/bin/weatherkeeper.sh

# Check generated file
ls -lh /opt/app_rpt/sounds/wx/temp.ulaw
```

**Problem**: IDs not rotating
```bash
# Check rotation enabled
grep ROTATEIIDS /opt/app_rpt/config.ini    # Should be 1

# Check cron job
sudo crontab -u asterisk -l | grep idkeeper

# Manually trigger rotation
sudo -u asterisk /opt/app_rpt/bin/idkeeper.sh

# Check which ID is active
grep idrecording /etc/asterisk/rpt.conf
```

**Problem**: Kerchunk detection not working
```bash
# Check service running
sudo systemctl status kerchunkd

# Check logs
tail -f /opt/app_rpt/log/app_rpt.log | grep -i kerchunk
tail -f /opt/app_rpt/log/kerchunk_stats.log

# The daemon reads the activity log, so archivedir must be set
grep ^archivedir /etc/asterisk/rpt.conf

# Verify configuration
grep ^KERCHUNK /opt/app_rpt/config.ini
```

**Problem**: DTMF commands not working
```bash
# Check macro defined
grep "^9000=" /etc/asterisk/rpt.conf

# Test from Asterisk CLI
asterisk -rx "rpt fun 1999 *81"

# Control operator (*C) commands: "rpt fun" obeys the login lock, rptop does not
rptop 900

# Check function vs. macro syntax
# Functions: single action
# Macros: multiple actions (needs macro= section)
```

## Summary: Your Toolbox

You now have:
- ✅ **10 system states** for different operations
- ✅ **100 message slots** for dynamic content
- ✅ **Automated weather** monitoring and alerts
- ✅ **Space weather** integration
- ✅ **Kerchunk detection** (passive logging or active deterrence)
- ✅ **Custom courtesy tones** and messages
- ✅ **GPIO control** for site automation
- ✅ **Network utilities** (IP address, wireless status)
- ✅ **Distributed architecture** for multi-site deployments
- ✅ **DTMF remote control** for everything

**Next**: Dive into the detailed [Script Reference](REFERENCE.md) to understand each component in depth!

