# Script Reference

This document provides detailed technical reference for all 24 scripts in `app_rpt__ultra`. Each script's purpose, invocation method, configuration parameters, and usage examples are documented here.
## Script Operations
> [!NOTE]
> All scripts reference `/opt/app_rpt/config.ini` for both runtime and master configuration data. Should you make any edits to scripts within `/opt/app_rpt/bin/`, please be cognizant of any changes that may need to be carried over to `config.ini` accordingly!
### statekeeper.sh
#### BY INVOCATION ONLY (`*C900`-`*C912`, the scheduler, _weatheralert.sh_)
Operating modes, after the RC-850's macro sets. Each mode is a profile, `lib/states/<mode>.conf`, that sets everything the mode owns: control state, telemetry, scheduler, IDs, tail messages, courtesy tones, remote base tones and the related _config.ini_ settings. The whole profile is applied every time, so the repeater ends up the same whichever mode it came from. Profiles are bash, sourced after _config.ini_, so they use its settings (`$CTNET`, `$TMTIMEX`, `$SSNET`, ...); `lib/states/README` lists the keys. Adding a mode means adding a file; the upgrade adds missing profiles but never replaces one you've edited.

The weather alerts are **overlays**: applied on top of the base mode (changing only courtesy tones, tail timing, IDs and alert handling) and removed with `restore` when the alert clears, which returns to whatever mode was in effect, not to automatic. Choosing another mode during an alert keeps the alert on top; `automatic` clears it. Modes are named for what `*C912` says; the earlier names (default, full, standard, daytime, nighttime, tactical, stealth) still work.

A change made by hand (Touch-Tones, or running the script) is answered with the mode's announcement. Changes made by the scheduler, the startup macro or a weather alert are silent (the alert itself is still announced). The script tells them apart by whether a `[schedule]` entry for that mode is due that minute, or Asterisk started less than two minutes ago; a script or cron job that wants silence gives a trigger, such as `statekeeper.sh night scheduled`.

app_rpt speaks an acknowledgement for every `cop` command, on the node and on those linked to it, so the control state, scheduler and telemetry settings are written to _rpt.conf_ instead: `telemdefault`, and a generated stanza `[control-states-mode]` whose line 0, the one a reload selects, is the mode's own. Edit `[control-states]`, not the generated copy. `rpt stats` therefore always shows system state 0; use `*C912` or `lib/last_state_<node>` for the mode. `reassert` puts the mode back if _rpt.conf_ doesn't have it (run after reloads and at boot). When _configkeeper.sh_ pulls a new _rpt.conf_ from the hub, `reapply` puts the node's mode back into it. Before a reload, it waits until the node has stopped transmitting, so announcements aren't cut off.
```
statekeeper.sh <mode> [trigger]   change mode (trigger is logged)
statekeeper.sh restore [trigger]  remove a weather overlay
statekeeper.sh idle               leave net, command or limited (INACTIVEMODES) for the scheduled
                                  mode; rptinactmacro runs it (*C913) after rptinacttime seconds
                                  without anyone keying up
statekeeper.sh status             say the mode (*C912): "mode net operation"
statekeeper.sh reassert|reapply   put the current mode back (silent)
```
Changes are logged to `log/state_history.log` as `time, previous, new, trigger, node`, with an overlay shown as `net+weatheralert`.
|Mode|`*C9..`|Spoken (`*C912`)|Behaviors|
|-|-|-|-|
|automatic|00|automatic operation|Formerly standard and default; `*C9..` numbers were renumbered in 2.0.13 (the upgrade moves stock lines, macros and schedules). Normal operation; alerts watched. Choosing it also clears a weather alert (raised again within a minute if still in effect) and resets link settings (EchoLink announcements, link activity timer).|
|day|01|day operation|Formerly daytime. As automatic (scheduled 06:30).|
|night|02|night operation|Formerly nighttime. Control state `SSNGT` (8: autopatch off) (scheduled 22:30).|
|net|03|net operation|Time-out timer off (control state 2), special ID, kerchunk off, 1-hour tails, net courtesy tone, alerts ignored.|
|command|04|command operation|Formerly tactical (still accepted). Scheduler off, special ID, kerchunk off, 1-hour tails, command courtesy tone (`CTTAC`), alerts ignored.|
|limited|05|limited operation|Drops all links and refuses new ones and incoming connections (control state `SSLIM`, 6); limited courtesy tone (`CTLIM`); scheduler off so it holds until changed. Links stay down afterwards until reconnected (`*74` reconnects those that were up).|
|service|06|service operation|For work at the site or testing: scheduler (control state `SSSVC`, 7), kerchunk monitoring and NWS alerts off, so nothing changes mode underneath you; service courtesy tone (`CTSVC`).|
|secure|07|secure operation|Formerly stealth. The repeater works but says nothing except its CW ID: no telemetry, voice ID, tails or courtesy tones. Control state 9: no new links, incoming connections, autopatch or scheduler. Links already up stay up.|
|weatheralert|08|weather alert|Overlay: weather alert courtesy tone, 5-minute tails; keeps the base mode's control state.|
|severeweather|09|severe weather alert|Overlay: severe weather courtesy tone, 3-minute tails, special ID, scheduler off, page and alert tone.|
|litzalert|10||Event, not a mode: LiTZ pages and announcements for control operators, and mail for box 99.|
|clock|11||Event, not a mode: the CAT-1000 grandfather clock chime, then the time.|
### idkeeper.sh
#### CRONTAB: every minute
This script makes calls into Asterisk to determine current repeater and identifier states, and based upon _config.ini_ and pre-defined behaviors in _statekeeper.sh_ will determine what identifiers it plays, and when.
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|SPECIALID|0 or 1 (_boolean_)|Override all IDs with the Special ID?|
|ROTATEIIDS|0 or 1 (_boolean_)|Whether Initial IDs are rotated or not?|
|ROTATEPIDS|0 or 1 (_boolean_)|Whether Pending IDs are rotated or not?|
|INITIALID|{ 1 .. 3 } (_fixed range integer_)|Selection of a specific Initial ID.|
|PENDINGID|{ 1 .. 5 } (_fixed range integer_)|Selection of a specific Pending ID.|
### tailkeeper.sh
#### CRONTAB: every minute
This follows _statekeeper.sh_ behavior and adjusts tail messages based upon operational condition and weather conditions.  By default, it will rotate in messages for current time and local temperature, if Weather Underground is configured.
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|ENABLETAIL|0 or 1 (_boolean_)|Whether the tail messages are enabled or not?|
|ENABLETIME|0 or 1 (_boolean_)|Whether periodic time announcements are given in tail messages or not?|
|ENABLETEMP|0 or 1 (_boolean_)|Whether periodic temperature readings are given in tail messages or not?[^2]|
|ROTATETMSG|0 or 1 (_boolean_)|Whether to rotate tail messages or not?|
|TAILMSG|{ 1 .. 9 } (_fixed range integer_)|Selection of a specific tail message.|
|MAILTAIL|{ 0 .. 2 } (_fixed range integer_)|Waiting mail as a tail message: _**0**_ never, _**1**_ in rotation with the other tails, _**2**_ ahead of them (default).|
### mailkeeper.sh
#### CRONTAB: hourly (`purge`); also run by the `[mailwriter]`, `[mailreader]`, `[mailclear]` and `[mailpreview]` dialplan contexts and by `*55`
Mailboxes, after the RC-850. Everyone has a 2-digit mailbox (00-99) in `mailboxes.txt`; mail is left for one box from another: a recording (message 0), one of the predefined messages in slots 41-49 (1-9), or one of those for the control operators (A-C in slots 57-59, and D for Long Tone Zero, only from box 00 or 99), optionally followed by up to 11 digits. `*51<to><from><n>[<digits>]` leaves message _n_, `*52<box>` reads a mailbox (who from, when, the message and digits), `*53<box>` clears it, `*55` says who has mail and `*56<n>` previews message _n_. Leaving the same mail twice keeps one copy. A message whose slot is no longer recorded is skipped (and logged) when the mailbox is read. Whenever mail changes, `tails/mail_waiting.ulaw` ("messages for <callsign> ...") is rebuilt or removed for _tailkeeper.sh_. `purge` also drops lines in an older format.
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|MAILBOX|/opt/app_rpt/lib/mailboxes.txt|Mailboxes: `<2-digit box> <callsign or name>` per line.|
|MAILINDEX|/opt/app_rpt/lib/mailindex.txt|Mail: `<to box> <from box> <message 0-9, A-D> <epoch> [<digits>]` per line, kept by _mailkeeper.sh_.|
|MAILRETAIN|{ 0 .. } (_integer_)|Days mail is kept; _**0**_ keeps it until cleared.|
### warnkeeper.sh
#### CRONTAB: every minute (`check`); also run by _statekeeper.sh_ (`litz`) and _accountkeeper.sh_ (`web`)
Warnings for the control operators: mail for box 99 from box 00, on the node and on its hub, and an email from the hub to every administrator (`accountkeeper.sh mail` sets up email). See [Warnings](OPERATIONS.md#warnings).
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|WARNTEMP|_integer_|Processor temperature to warn at, in degrees C (default 80); _**0**_ never.|
|WARNDISK|{ 0 .. 100 } (_integer_)|Percent of a disk in use to warn at (default 90); _**0**_ never.|
|WATCHNODES|_node numbers_|On the hub: nodes that should always be on. One that isn't in touch for 20 minutes gets a warning. Leave out mobile and portable nodes.|
### demoreader.sh
#### Run by the `[demoreader]` dialplan context (`*54`)
The RC-850's "demo tag": `*54<n><box>` speaks the callsign of mailbox _box_ (from `MAILBOX`, `mailboxes.txt`), then demonstration message _n_ (1-5 = slot 25-29). The input is always three digits. A demonstration message alone is `*8325`-`*8329`.
### autodialer.sh
#### Run by the `[autodial]` dialplan context (`*60`)
Autodial slots. `dial <slot>` reads the slot back (tag, then the number in groups), waits for the readback, and leaves the number in the Asterisk database (`autodial/<slot>`) for the `[autodial]` context, which dials it through `[pbx]`. `say <slot>` only reads it back. Tags are read by _saymsg.sh_: capitals and digits spelled, lowercase words from `_male`.
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|AUTODIAL|/opt/app_rpt/lib/autodialers.txt|Autodial slots: `<3-digit slot> <number> <tag ...>` per line.|

`number <digits>` (the `[autopatch]` context, `*A`) reads a number back in the same groups before it's dialed, after checking that `[pbx]` has a match for it.
### linkkeeper.sh
#### Run by `*64`
Disconnects every system linked directly to the node that isn't ours, including EchoLink stations and permanent links. On a hub, ours are the child nodes it keeps settings for in _$BACKUPDIR_. On a child node, they are its hub and the nodes in `[nodes]` in _rpt.conf_. It doesn't stop an outside system from connecting again; the allowlist does. `linkkeeper.sh list` shows the links and which are ours, without changing anything.

### rptop.sh
#### BY INVOCATION ONLY, as root
Runs a control operator command (`*C...`) on this node from the command line, as `rptop`. `rpt fun` obeys the [login lock](#authkeepersh), so a locked command sent with it does nothing; `rptop` needs no login.

|Command|Does|
|-|-|
|`rptop`|Lists the commands|
|`rptop 6144`|Runs `*C6144`|
|`rptop -n 6144`|Shows what it would run, without running it|

Notes:
* In the Asterisk console, put `!` in front: `!rptop 6144`. The console must have been opened by root.
* Only root can use it, so it is out of reach of Allmon3 and linked nodes.
* It looks the command up in _rpt.conf_ each time, so commands you add or change work too. For a command that uses the dialplan, it runs the script from that context itself; a context that does more than run one script is refused.
* Each command is logged with the name of whoever used `sudo`.
* Use `rpt fun` for the other commands, and for the login (`*CA`-`*CD`).
* Child nodes get it from the hub with the other scripts. The short name is added by the sync after that, up to an hour later.

### sigreport.sh
#### Run by `*59`
Signal report test. It arms app_rpt's "parrot once" (`cop,55`), so the rest of the transmission carrying `*59` is recorded and played back. With `SIGREPORT_RSSI` set, it samples the receiver's RSSI every half second while the user is keyed, averages it, converts volts to dBm along the line through the two `SIGREPORT_CAL` points, and after the playback says the S-meter reading. `sigreport.sh read` prints one reading (volts, dBm, S-units).
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|SIGREPORT_RSSI|_(empty)_|How RSSI is read: empty (no reading), `ads1115`, or a command that prints volts.|
|SIGREPORT_ADC|"1 0x48 0"|ADS1115 I2C bus, address and input (0-3).|
|SIGREPORT_DIVIDER|1|Multiplier from ADC volts back to receiver volts (undoes an input divider).|
|SIGREPORT_CAL|"0.5:-120 3.5:-40"|Two `<volts>:<dBm>` calibration points (MTR2000 nominal).|
|SIGREPORT_S9|-93|dBm read as S9 (-93 above 30 MHz, -73 below).|
|SIGREPORT_PARROTDELAY|1|Seconds app_rpt waits after unkey before playing back.|

The Raspberry Pi has no analog inputs, so RSSI needs an ADC; the ADS1115 (I2C, 16-bit) is supported directly: enable I2C (`raspi-config`), install `i2c-tools` and add `asterisk` to the `i2c` group. Its inputs must stay below its supply (3.3 V from the Pi), so a receiver whose RSSI goes above about 3.3 V needs a divider, undone with `SIGREPORT_DIVIDER`. Calibrate with a signal generator: note the volts `sigreport.sh read` reports at two known levels (say -110 and -60 dBm) and put them in `SIGREPORT_CAL`.
### saymsg.sh
#### Run by `*57`, `*81` and `*82`, and by _mailkeeper.sh_, _demoreader.sh_ and _autodialer.sh_
Says a phrase built from tokens: a token with `/` is a sound file under `SOUNDS`, an all-lowercase token is a word from `SNDMALE` (spelled out, and logged, if it isn't there), anything else is spelled character by character, `,` is a short pause and `:version` is the app_rpt__ultra version. Each reply gets its own file in `lib/say/`, so replies that overlap don't cut each other off; files older than 10 minutes are removed. `-f <file>` builds `<file>.ulaw` without playing it. See [OPERATIONS.md](OPERATIONS.md#saymsgsh).
### remotebase.sh
#### Run by the `[remotebase]` dialplan context (`*B`)
Remote base control, after the RC-850, for a Kenwood TM-V71A or TM-D710G/GA through `710.sh` (one CAT exchange per call; it starts `710.py -c` itself when no `710.py` is running). Frequency, offset, tone, modulation and reverse are written as a whole VFO record (`FO`). Changing them while on a memory copies the memory to the VFO first. Memories are read with `ME`/`MN` and stored with `ME`. The side chosen with `*B6` is kept in `lib/remotebase.state`. `*B7` links `RBNODE` with `ilink 3/2/1`. See [OPERATIONS.md](OPERATIONS.md#remote-base-b) for the commands.
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|RBNODE|_node number_|Private node of the remote radio's own USB interface.|
|RBCTL|/usr/local/bin/710.sh|Path to `710.sh`; `710.py` and `client710.py` must be beside it.|
|RBPORT|_empty_ or /dev/ttyUSB0|Serial port of the radio's PC port; empty lets `710.sh` find the cable.|
|RBSIDE|A or B|Side controlled until someone picks one with `*B6`.|
|RBAUTOOFFSET|0 or 1 (_boolean_)|Apply the standard repeater offset when a frequency is entered.|
### weatheralert.sh
#### CRONTAB: every minute
This monitors NOAA National Weather Service alerts, if configured for your NWS zone, and will trigger _statekeeper.sh_ to change to a weather alert or severe weather alert, if enabled.
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|NWSZONE|XXX000|The default value is invalid and should be replaced with your local NWS zone.<br />[NWS Public Forecast Zones](https://www.weather.gov/gis/publiczones)|
|NWSFILE|/opt/app_rpt/lib/nwsalerts.out|Explicit file path where weather alerting data is kept for parsing by **jq**.|
|SEVEREWEATHER|{ 0 .. 4 } (_fixed range integer_)|_**0**_: disables the feature<br />_**1**_: indicates a _severe_ weather alert<br />_**2**_: indicates a weather alert<br />_**3**_: deactivated; conditions are normal<br />_**4**_: alerts are ignored (net, command, service and secure modes)|
|RTWXALERT|tails/weather_alert|Relative file path of tail message to be played for routine weather alert.|
|SVWXALERT|tails/severe_weather_alert|Relative file path of tail message to be played for severe weather alert.|
### weatherkeeper.sh
#### CRONTAB: every 15 minutes
This comprehensive weather monitoring script provides local weather conditions via Weather Underground[^2] and space weather monitoring via NOAA Space Weather Prediction Center (SWPC). All weather data is automatically synthesized into TMS5220 audio messages and made available through message slots.

**Features:**
- **Local Weather Conditions**: Temperature, humidity, wind, pressure, precipitation, UV index
- **Space Weather Monitoring**: Geomagnetic storms, radio blackouts, solar radiation
- **UV Index Warnings**: Automated alerts for dangerous UV levels (8+)
- **TMS5220 Audio Synthesis**: All conditions converted to voice announcements
- **Message Slot Integration**: Weather data available via slots 60-79

**Configuration Variables:**
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|FETCHLOCAL|0 or 1 (_boolean_)|Whether to pull data from a local system (i.e. hub system that collates your weather data).<br />The default is _**0**_.|
|WUAPIKEY|_empty_|Should be populated with your Weather Underground API key.[^2]|
|WUSTATION|_empty_|ID of a Weather Underground station that provides you with local weather data.[^2]|
|WUOUTPUT|/opt/app_rpt/lib/wunderground.out|Explicit file path where raw JSON data is kept for parsing by **jq**.|

**Local Weather Conditions (Weather Underground):**
The script fetches and synthesizes the following conditions into message slots 70-79:
- **Temperature** (slot 70): Current temperature with heat index or wind chill
- **Wind** (slot 71): Speed and direction
- **Pressure** (slot 72): Barometric pressure
- **Humidity** (slot 73): Relative humidity percentage
- **Wind Chill** (slot 74): Apparent temperature (cold weather)
- **Heat Index** (slot 75): Apparent temperature (hot weather)
- **Dew Point** (slot 76): Dew point temperature
- **Precipitation Rate** (slot 77): Current rainfall rate
- **Precipitation Total** (slot 78): Total rainfall accumulation
- **UV Index** (slot 79): Current UV index with warnings for dangerous levels

**Space Weather Monitoring (NOAA SWPC):**
Fetches real-time data from NOAA Space Weather Prediction Center and generates TMS5220 warnings for slots 62-69:

**Geomagnetic Storms (G Scale)** - Slots 62-64:
- **G1 (Minor)** - slot 62: "light geo storm alert"
  - Minor power grid fluctuations, aurora visible at high latitudes
- **G2 (Moderate)** - slot 63: "moderate geo storm alert"
  - Voltage alarms on power systems, aurora visible at mid-latitudes
- **G3+ (Strong/Severe)** - slot 64: "severe geo storm warning"
  - Widespread power system issues, aurora visible at low latitudes

**Radio Blackouts (R Scale)** - Slots 65-67:
- **R1 (Minor)** - slot 65: "light radio condition alert"
  - Weak degradation of HF radio on sunlit side
- **R2 (Moderate)** - slot 66: "moderate radio condition alert"
  - Limited HF radio blackouts, loss of contact for tens of minutes
- **R3+ (Strong/Severe)** - slot 67: "severe radio condition warning"
  - Wide area HF blackouts, loss of radio contact for about an hour

**Solar Radiation Storms (S Scale)** - Slots 68-69:
- **S1 (Minor)** - slot 68: "low S storm alert"
  - Minor impacts on polar HF propagation
- **S2+ (Moderate/Strong)** - slot 69: "high S storm warning"
  - Effects on HF propagation, radiation hazard to astronauts

**UV Index Warnings (slot 79):**
Automated warnings for dangerous UV exposure levels:
- **UV 8-10 (Very High)**: "high U V warning"
- **UV 11+ (Extreme)**: "severe U V warning"
- **UV < 8**: No warning file generated

**TMS5220 Audio Innovation:**
- Uses creative word concatenation: "G" + "O" = "geo" (for geomagnetic)
- Uses letter "S" for solar radiation to distinguish from regular storms
- Uses "U V" (spelled out) for UV index warnings
- All vocabulary verified to exist in TMS5220 library

**Data Sources:**
- Local Weather: `https://api.weather.com/v2/pws/observations/current`
- Space Weather: `https://services.swpc.noaa.gov/products/noaa-scales.json`

**Logging:**
All weather updates logged to `/var/log/app_rpt.log`:
```
Weather data updated successfully
Space weather data updated: G0, S0, R0
UV index 6 (MODERATE) - no warning needed
Geomagnetic storm G2 (MODERATE) - geo-storm alert generated
```
### configkeeper.sh
#### RPT.CONF SCHEDULER: hourly at :05 (child nodes only; exits immediately when FETCHLOCAL=0)
This script keeps a child node in sync with its hub.  It pulls the node's config files from the hub's `backups/<node>/` copies (applied only when a copy changes, so `statekeeper.sh` state changes are kept), mirrors scripts and `rpt/` sounds, copies recorded IDs, and can automatically upgrade the child when the hub's `VERSION` changes.  Asterisk and allmon3 are reloaded only when a config file was applied.  See [Architecture](ARCHITECTURE.md#what-gets-synchronized) for details.
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|FETCHLOCAL|0 or 1 (_boolean_)|Whether this node pulls from a hub system.<br />_**0**_: standalone or hub node<br />_**1**_: child node (pulls from FETCHPOINT)|
|FETCHPOINT|_hostname_|The hub system hostname/IP to pull configuration from.<br />Only used when FETCHLOCAL=1.|
|AUTOUPGRADE|0 or 1 (_boolean_)|Whether to automatically upgrade child nodes when hub version changes.<br />_**0**_: manual upgrades only (default)<br />_**1**_: automatic upgrades via configkeeper.sh<br />**NOTE:** Only applies to child nodes (FETCHLOCAL=1).|
### kerchunkd.sh
#### SYSTEMD SERVICE: continuous daemon
This daemon counts quick keyups (kerchunks) in a row on the local receiver. In passive mode it only logs them; in active mode it also asks for identification.

**How It Works:**
1. Follows the node's activity log (`archivedir` in _rpt.conf_, required) twice a second and times each signal on the local receiver; linked nodes are not counted. app_rpt's own "Kerchunks" statistic isn't used: it goes up for every unkey that gets a courtesy tone, however long the transmission was
2. A keyup of up to `KERCHUNK_MAX_DURATION` counts; a longer one, or `KERCHUNK_RESET` seconds of quiet, starts the count over
3. At `KERCHUNK_THRESHOLD` the reminder is due `KERCHUNK_WARNDELAY` seconds after the last keyup. It waits for the channel to clear, and is dropped if someone starts talking or the channel stays busy for 15 seconds
4. Reminders are at least `KERCHUNK_WAITLIMIT` seconds apart
5. Settings are read for every transmission, so operating modes and edits take effect without a restart

**Configuration Variables:**
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|KERCHUNK_ENABLE|0 or 1 (_boolean_)|Enable kerchunk monitoring.<br />_**0**_: disabled<br />_**1**_: enabled (default)<br />**Note:** Set by the operating mode: off in net, secure, command and service|
|KERCHUNK_MODE|passive or active|Detection mode.<br />_**passive**_: log only (default)<br />_**active**_: log + play the reminder|
|KERCHUNK_THRESHOLD|_integer_|Quick keyups in a row before the reminder.<br />Default: _**4**_|
|KERCHUNK_MAX_DURATION|_decimal_|Longest keyup (seconds) that counts. The activity log has whole seconds, so 1.5 counts keyups logged as 0 or 1 second.<br />Default: _**1.5**_ seconds|
|KERCHUNK_RESET|_integer_|Seconds of quiet that start the count over.<br />Default: _**30**_ seconds|
|KERCHUNK_WAITLIMIT|_integer_|Least seconds between reminders.<br />Default: _**30**_ seconds|
|KERCHUNK_WARNDELAY|_integer_|Seconds after the last keyup before the reminder. app_rpt writes its activity log every 2 seconds, so less than 2 makes little difference.<br />Default: _**2**_ seconds|

**Default Message:**
- Uses TMS5220 vocabulary: "Please identify"
- Joined from `_male/please.ulaw` and `_male/identify.ulaw` into `lib/kerchunk_reminder.ulaw`

**Custom Message (Optional):**
You can record a custom message and save it as:
```
/opt/app_rpt/sounds/custom/kerchunk_reminder.ulaw
```
The daemon automatically uses the custom file if it exists.

**Service Management:**
```bash
# Check status
sudo systemctl status kerchunkd.service

# Start/stop/restart
sudo systemctl start kerchunkd.service
sudo systemctl stop kerchunkd.service
sudo systemctl restart kerchunkd.service

# Enable/disable auto-start on boot
sudo systemctl enable kerchunkd.service
sudo systemctl disable kerchunkd.service

# View logs
sudo journalctl -u kerchunkd.service -f
tail -f /opt/app_rpt/log/app_rpt.log | grep -i kerchunk
```

**Statistics Logging:**
The daemon logs all transmissions to `/opt/app_rpt/log/kerchunk_stats.log` in CSV format:
```
Timestamp, Node, Duration, Consecutive_Count, Reminder, Type, State
2026-01-07 20:00:00, 1999, 0s, 1, no, kerchunk, state_day
2026-01-07 20:00:03, 1999, 1s, 2, no, kerchunk, state_day
2026-01-07 20:00:05, 1999, 0s, 3, no, kerchunk, state_day
2026-01-07 20:00:08, 1999, 0s, 4, no, kerchunk, state_day
2026-01-07 20:00:10, 1999, 0s, 4, no-passive, reminder, state_0
2026-01-07 20:00:30, 1999, 5s, 0, no, normal, state_0
```
The hub's recordings page also marks kerchunking, from the activity logs.

A `reminder` line says `yes` (played), `no-passive` (would have been, in active mode) or `skipped` (channel stayed busy).

This provides valuable data for analyzing transmission patterns and tuning detection parameters.

**Testing Passive Mode (default):**
1. Set `KERCHUNK_ENABLE=1` and `KERCHUNK_MODE=passive` in config.ini
2. Make 4 short transmissions (0.5-1.0 seconds each) within a few seconds of each other
3. Check logs: `tail -f /opt/app_rpt/log/kerchunk_stats.log`
4. Look for a `reminder, no-passive` line; nothing is played in passive mode

**Testing Active Mode:**
1. Set `KERCHUNK_MODE=active` in config.ini
2. Make 4 short transmissions (0.5-1.0 seconds each) within a few seconds of each other
3. Wait 2-3 seconds after the last one
4. Listen for "Please identify"

**Tuning Detection:**
- Raise `KERCHUNK_THRESHOLD` if ordinary short replies set it off
- Review `/opt/app_rpt/log/kerchunk_stats.log` to analyze actual transmission patterns

**Note:** The daemon requires `asterisk.service` to be running and an `archivedir` in _rpt.conf_.
### datadumper.sh
#### CRONTAB: midnight daily; `datadumper.sh upload` every 10 minutes
This purges old recordings after they have aged by the defined period in the script.\
On a child node it also copies recordings and activity logs to the hub: new ones every 10 minutes, and the whole archive is checked against the hub's copy at midnight.  Uploads give way to traffic: one starts after 5 seconds without any, and stops within a second or two when the node receives or transmits or a linked node keys up.  It carries on where it left off once the node is quiet again.
|Variables|Values|Description & Behaviors (config.ini)|
|-|-|-|
|RETENTION|_integer_|The number of days to keep recordings.<br />The default is _**60**_ days and recordings are stored in _/opt/asterisk_ with status logs.|
|UPLOADRATE|_integer_|The most bandwidth an upload may use, in KB/s.<br />The default is _**64**_ (about half a megabit per second).|
### datekeeper.sh
#### CRONTAB: midnight daily
This generates a new date message at midnight daily for playback by invocation.\
_There are no configurable options._
### timekeeper.sh
#### CRONTAB: every minute
This generates time messages every minute for playback either in tail messages or by invocation.\
_There are no configurable options._
## Message Management
### msgreader.sh
This reads back messages stored in the message table listed below.
#### EXAMPLES
* We want to hear the current temperature outside:
```
msgreader.sh 70
```
* We want to hear Repeaterism #16 because it's cute:
```
msgreader.sh 84
```
* We want to check to make sure our Special ID is as we programmed it:
```
msgreader.sh 10
```
#### BY INVOCATION ONLY
### msgwriter.sh
#### BY INVOCATION ONLY
This script can write messages into slots using the vocabulary and character tables listed below.
> [!NOTE]
> 1. Slot _**00** is special_ and is for the CW ID, which writes to the _**idtalkover**_ parameter in rpt.conf.
> 2. Slots **01** through **49** and **51** through **59** are customizable through the message writer, while slot **50** (the LiTZ alert) and slots **60** through **99** are system or auto-generated and cannot be overwritten by this tool.
> 3. Character `D` delimits the slot from the message. The codes after it are fixed width (2-digit CW characters for slot 00, 3-digit vocabulary words otherwise), so they need nothing between them: that is the form to key over the air, where `*` would start a new command. From the shell, `*` between codes still works.

#### EXAMPLES
* We want to write CW ID into slot 00 with "MYC4LL":
```
msgwriter.sh 00D619323045353        # or, from the shell, 00D61*93*23*04*53*53
```
* We want to write a voice message into slot 04 for the Anxious ID that reads back "_M Y C 4 L L REPEATER_":
```
msgwriter.sh 04D061093023004053053080   # over the air: *C7004D061093023004053053080
```
* We want any empty mailbox or demonstration slot to get its default message (install and upgrade do this):
```
msgwriter.sh defaults
```
It builds each slot listed in `lib/defaultmessages.txt` (`<slot> <words>`, read like _saymsg.sh_) whose file is missing or empty, and never touches a slot that already has a message.
> [!TIP]
> _msgwriter.sh_ is `*C70` in the shipped _rpt.conf_, so messages can be written over the air: `*C70` + slot + `D` + the codes, with no `*` between them.
## Courtesy Tone Management
### ctwriter.sh
#### BY INVOCATION ONLY
This is an invaluable script to write courtesy tones into various positions.  Special care was given to ensure three usable types could be written:  voice messages, tone stanzas, and CW characters.  Please refer to the examples below to understand how these are constructed.
#### TELEMETRY TYPES
|Delineator|Type|Description|
|-|-|-|
|A|vocabulary|Uses a voice vocabulary word or sound effect|
|B|CW characters|Uses a CW character|
|C|tone telemetry|This is the standard sine wave tonal format|
#### USABLE TYPES
|Slot(s)|Type|Description|
|-|-|-|
|00..95|_standard_|Standard courtesy tones|
|96|remotemon|Issued when system is in remote monitoring mode|
|97|remotetx|Issued when system is in remote transmit mode|
|98|cmdmode|Issued when command mode is in operation|
|99|functcomplete|Issued when a function is complete|
#### EXAMPLES
> [!NOTE]
> 1. Slot **00** _is special_; while it can be overwritten, it is intended to be silent.
> 2. Slots **01** through **95** are customizable for general use and playback.
> 3. Slots **96** through **99** have special purposes, as listed above...do be careful!
> 4. A tone is four values, frequency 1 (Hz), frequency 2 (Hz, 0 for a single tone), duration (ms) and amplitude (1-32767), separated by `A`. Character `D` strings tones together. Over the air, `*` can't be used (app_rpt takes it as the start of a new command); from the shell, `*` between values still works. Frequencies above 4000 Hz and durations above 5000 ms are refused.

* We want to write the word "BATTERY" to courtesy tone 47:
```
ctwriter.sh 47A142
```
* We want to put CW character "N" (#62 from the CW table) in for our net courtesy tone in slot 54:
```
ctwriter.sh 54B62
```
* We want the "bumblebee" courtesy tone (a sequential 330, 500 and 660 Hz sequence) to reside in slot 36 with 100 millisecond tone lengths and an amplitude of 2048:
```
ctwriter.sh 36C330A0A100A2048D500A0A100A2048D660A0A100A2048
```
* We want the "piano chord" courtesy tone (a chorded 660 and 880 Hz sequence) to reside in slot 12 with a 150 millisecond duration and amplitude of 4096:
```
ctwriter.sh 12C660A880A150A4096      # over the air: *C6012C660A880A150A4096
```
> [!TIP]
> _ctwriter.sh_ is `*C60` in the shipped _rpt.conf_, so courtesy tones can be written from your radio's keypad: `*C60` + slot + type + value.
>
> Every slot from 01 to 95 ships filled, so writing one replaces what is there. The slots in use are the `CT*` settings in _config.ini_ and `unlinkedct`, `linkunkeyct` and `remotect` in _rpt.conf_; upgrades keep the ones you write.
### auditkeeper.sh

Adds the commands this node was given to `/opt/asterisk/<node>/YYYYMMDD-commands.txt`, from app_rpt's activity log and Asterisk's `messages.log`. `recordkeeper.sh` runs it every minute; children upload the result with their recordings. Each line has the time, the source (`radio`, `link <node>`, `phone <node>`, `schedule`, `startup`, or `macro`, which includes Allmon3), who was logged in, `refused` or `unknown` if it didn't work, the code and its name from `rpt.conf`. A login belongs to the node, so the name is who was logged in, not proof of who keyed the command. Give users a callsign with `authkeeper.sh adduser <ID> <callsign>`; without one they appear as "operator".

### markkeeper.sh

The signed-in side of the recordings page on hubs, run by Apache at `/recordings-private` (HTTPS only). See [Keeping recordings](OPERATIONS.md#keeping-recordings).

### accountkeeper.sh

The accounts behind the hub's `/account/` page, as a service (`app_rpt__ultra-account`), and a command for root. Accounts are in `/var/lib/app_rpt__ultra-accounts`, readable only by root. See [Accounts](OPERATIONS.md#accounts).

### authkeeper.sh
#### `*CC`; the rest from a root shell only
Puts control operator commands behind app_rpt's [TOTP authentication](https://allstarlink.github.io/adv-topics/totp-auth/). Off until enabled, on each node separately.

|Command|Does|
|-|-|
|`adduser <4-digit ID>`|Adds a user to _/etc/asterisk/rpt_auth.conf_ and shows the secret (and a QR code, if `qrencode` is installed) once|
|`deluser <ID>`|Removes a user|
|`enable` / `disable`|Locks or unlocks the commands that start with an `AUTHLOCK` prefix (_config.ini_)|
|`status`|Shows the locked commands, users and session|
|`apply`|Locks a replaced _rpt.conf_ again (run by _configkeeper.sh_)|
|`say`|Says "control operator on" or "off" (`*CC`)|

Notes:
* A login belongs to the node, not the person: until it ends, anyone commanding that node has the locked commands.
* Reloading app_rpt ends the login, so every mode change and courtesy tone change does too.
* A refused login or locked command gets no answer at all.
* The scheduler and other automatic macros can't log in. app_rpt has no setting for that, so while locked the commands they need get a copy with an `M` in front (`MC901`), run by schedule entries and macros ending in `M` (`9001M`). A keypad has no `M` and `*50` only takes digits. Someone with console access to a linked node could still send one; only the commands your schedule, startup macro and `litzcmd` use have copies.
* `*500` still runs the startup macro without a login.
* While locked, those commands are in `[functions-control]`, right after `[functions]`: edit them there. `disable` moves them back.

You can use the same trick yourself for any command you want in macros but not on the air: give it a name in `[functions]` with a letter other than A-D or P, such as `MX1=cmd,...`, and use `*MX1#` in a macro. Schedule entries must start with a number (`9100M`), and the macro needs a name with a letter too, or `*50` can run it.

### ctkeeper.sh
#### BY INVOCATION ONLY
This script lends the ability to select from 95 different courtesy tones to suit your needs.
#### USABLE TYPES
|Types|Values|Description|
|-|-|-|
|linkunkeyct|{ 00 .. 95 }|Issued when link unkeys|
|remotect|{ 00 .. 95 }|Issued when remote is activated|
|unlinkedct|{ 00 .. 95 }|Issued when system is unlinked altogether|

#### EXAMPLES
* We want to change _linkunkeyct_ to courtesy tone 24:
```
ctkeeper.sh linkunkeyct 24
```
* We want to change _unlinkedct_ to courtesy tone 78:
```
ctkeeper.sh unlinkedct 78
```
> [!TIP]
> Add _ctkeeper.sh_ into your _rpt.conf_ for ability to change courtesy tones remotely!
## Message Tables
