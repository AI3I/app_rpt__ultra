# Configuration Guide

## System-Specific Configuration Files

**IMPORTANT:** The following files contain node-specific settings and are **NOT** tracked in git:

- `asterisk/rpt.conf` - Asterisk app_rpt configuration
- `asterisk/extensions_custom.conf` - Custom Asterisk dialplan
- `app_rpt/config.ini` - app_rpt__ultra settings

## Using Template Files

Template files (`.example`) are provided as starting points:

### First-Time Setup

```bash
# Copy templates to create your configs
cp asterisk/rpt.conf.example asterisk/rpt.conf
cp asterisk/extensions_custom.conf.example asterisk/extensions_custom.conf
cp app_rpt/config.ini.example app_rpt/config.ini

# Edit each file and customize:
# - Replace %MYNODE% with your node number
# - Replace %MYCALL% with your callsign
# - Configure your network settings
# - Set your API keys
# - Customize DTMF codes
```

### Placeholders in Templates

Templates use the following placeholders:

| Placeholder | Replace With | Example |
|-------------|--------------|---------|
| `%MYNODE%` | Your node number | `504380` |
| `%MYCALL%` | Your callsign | `AI3I` |
| `%WUAPIKEY%` | Weather Underground API key | `your_key_here` |
| `%WUSTATION%` | Weather station ID | `KPASTATE1` |
| `%NWSZONE%` | NWS zone code | `PAZ060` |

## AllMon3 Configuration

AllMon3 is typically installed in `/etc/allmon3/` and is **NOT** part of this repository.

### Command Menu

[allmon3/web.ini.example](allmon3/web.ini.example) is a ready-made menu of the `rpt.conf.example` commands for web administrators: operating modes, control operator login, readbacks, messages, paging tones and system commands. Copy its `[syscmds]` section over the one in `/etc/allmon3/web.ini`, add your own link commands and restart Allmon3.

Each node can have its own menu:

- **On the hub's Allmon3**, `[syscmds]` is for every node and `[syscmds-<node>]` adds commands for one, such as the links it can make.
- **On a child node's own Allmon3**, put its `web.ini` in the hub's `backups/<node>/`; the child picks it up at the next hourly sync.

A child node's Allmon3 needs its own login before it runs commands: `sudo allmon3-passwd <user>` on that node.

> [!WARNING]
> A menu entry runs whatever its number does on the node, whatever its label says. The mode numbers changed in v2.0.13 and the installer and upgrade don't touch Allmon3, so a menu from before then runs the wrong modes: its "Weather Operations" (`*C907`) puts the node in secure operations.

### Message Slot References

Message slots moved in v2.0.5:

**Slot Organization:**
- Slot 00: CW ID trigger
- Slots 60-61: Weather alerts
- Slots 62-69: Space weather (reserved)
- Slots 70-79: Weather telemetry
- Slots 96-99: Net operations

See [SLOTS.md](SLOTS.md) for complete slot mapping details.

## Message Slot Reorganization (v2.0.5)

### What Changed

**Moved Slots:**
- Slot 51 → 61 (Weather Alert tail message)
- Slot 52 → 60 (Severe Weather Alert tail message)
- Slot 53 → 96 (Net in 1 minute)
- Slot 54 → 97 (Net in 5 minutes)
- Slot 55 → 98 (Net in 10 minutes)

**Added Slots:**
- Slot 79 (UV Index warning - auto-generated)
- Slot 99 (Net in 15 minutes)
- Slots 62-69 (Reserved for space weather)

**Freed Up:**
- Slots 51-59 now available for custom messages!

### Why the Change

1. **Organized Weather Block (60-69)**: All weather and space weather in one logical section
2. **Net Operations at End (96-99)**: Sequential high-number slots for net operations
3. **Freed Slots 51-59**: More slots available for custom use
4. **AllMon3 Friendly**: Logical slot grouping for easier integration

### Updating Your System

After upgrading to v2.0.5:

1. **messagetable.txt** - automatically updated by upgrade
2. **config.ini** - weather alert paths: v2.0.5 briefly moved these to
   `weather/wx_*`; v2.0.6 restored the original paths, which are the current
   default and match slots 60-61:
   ```ini
   SVWXALERT=tails/severe_weather_alert
   RTWXALERT=tails/weather_alert
   ```
   Upgrades keep whatever value a node already has. Both paths work
   (`weatheralert.sh` writes the alert audio to whichever is set), but
   `tails/*` is the supported default.

3. **AllMon3 web.ini** - Update slot references as shown above

4. **Your messages** - If you customized slots 51-55, rebuild them in new locations using msgwriter.sh

## Security Best Practices

### Never Commit These Files

- ❌ `asterisk/rpt.conf` - Contains your DTMF codes
- ❌ `app_rpt/config.ini` - Contains API keys
- ❌ `/etc/allmon3/web.ini` - Contains node-specific commands
- ❌ Custom message .ulaw files - Your voice IDs

### Safe to Commit

- ✅ `.example` template files (generic)
- ✅ `app_rpt/bin/*.sh` scripts
- ✅ `app_rpt/lib/*.txt` lookup tables (messagetable.txt, vocabulary.txt, etc.)
- ✅ Documentation (README.md, *.md files)

## DTMF Code Organization

When customizing your DTMF codes in `rpt.conf`, organize them logically for easy recall:

### Standard AllStarLink Prefixes
- Single/double digit codes for core functions (disconnect, connect, status)
- Macro prefixes for complex command sequences
- Message playback slots

### Custom Command Organization
- Group related functions together (weather, operations, admin, GPIO)
- Use consistent patterns for similar operations
- Document your codes in a separate private reference file (NOT in git)

## Support

For questions about configuration:
- Check the [README.md](README.md) for feature documentation
- See [SLOTS.md](SLOTS.md) for message slot details
- See [Script Reference](docs/REFERENCE.md#msgwritersh) for message creation with `msgwriter.sh`

---

**Remember:** Never share your actual configuration files publicly. They contain sensitive information like API keys, node numbers, and your custom DTMF codes.
