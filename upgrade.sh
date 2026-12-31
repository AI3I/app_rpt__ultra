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

set -euo pipefail

# ==============================================================================
#    upgrade.sh - Safe upgrade tool for app_rpt__ultra
# ==============================================================================
#
#    This script safely upgrades an existing app_rpt__ultra installation to
#    the latest version, handling configuration migration, script updates,
#    and validation with automatic rollback on failure.
#

# Version information
readonly SCRIPT_NAME="upgrade.sh"
readonly REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Installation paths
readonly INSTALL_BASE="/opt/app_rpt"
readonly AST_SOUNDS_RP="/usr/share/asterisk/sounds/rp"
readonly CONFIG_FILE="$INSTALL_BASE/config.ini"
readonly VERSION_FILE="$INSTALL_BASE/VERSION"
readonly BACKUP_BASE="$INSTALL_BASE/backups"

# Colors for output
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly CYAN='\033[0;36m'
readonly NC='\033[0m' # No Color

# ==============================================================================
#    Logging Functions
# ==============================================================================

log_info() {
    echo -e "${GREEN}[INFO]${NC} $*" >&2
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $*" >&2
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $*" >&2
}

log_step() {
    echo -e "${BLUE}[STEP]${NC} $*" >&2
}

log_success() {
    echo -e "${CYAN}[✓]${NC} $*" >&2
}

# ==============================================================================
#    Help Text
# ==============================================================================

show_help() {
    cat <<'EOF'
app_rpt__ultra Upgrade Tool

Usage: sudo ./upgrade.sh [options]

Options:
  --dry-run          Show what would change without making changes
  --force            Skip version check, force upgrade even if same version
  --no-backup        Skip backup creation (NOT RECOMMENDED)
  --auto-yes         Assume yes to all prompts (dangerous!)
  --help             Show this help message

Examples:
  sudo ./upgrade.sh                    # Interactive upgrade with prompts
  sudo ./upgrade.sh --dry-run          # Preview changes without applying
  sudo ./upgrade.sh --force            # Force upgrade/reinstall

Description:
  This script safely upgrades an existing app_rpt__ultra installation to
  the latest version. It will:

  1. Create a backup of your current installation
  2. Migrate your config.ini (preserving all your settings)
  3. Install the new common.sh library
  4. Update all 21+ scripts
  5. Validate the installation
  6. Update the version file

  If any step fails, it will automatically rollback to the backup.

Exit Codes:
  0 - Upgrade successful
  1 - Pre-flight checks failed or user cancelled
  2 - Backup failed
  3 - Config migration failed
  4 - Script installation failed
  5 - Validation failed (rollback triggered)

EOF
}

# ==============================================================================
#    Pre-flight Checks
# ==============================================================================

check_prerequisites() {
    log_step "Running pre-flight checks..."

    # Must run as root
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root (use sudo)"
        exit 1
    fi

    # Check if installation exists
    if [[ ! -d "$INSTALL_BASE" ]]; then
        log_error "Installation not found at $INSTALL_BASE"
        log_error "Please run install.sh first"
        exit 1
    fi

    # Check config.ini exists
    if [[ ! -f "$CONFIG_FILE" ]]; then
        log_error "Configuration file not found: $CONFIG_FILE"
        log_error "Installation appears incomplete"
        exit 1
    fi

    # Check if asterisk user exists
    if ! id asterisk &>/dev/null; then
        log_error "asterisk user not found"
        log_error "Please ensure Asterisk/ASL3 is installed"
        exit 1
    fi

    # Check required commands
    local missing_cmds=()
    for cmd in jq rsync curl python3 awk sed grep; do
        if ! command -v "$cmd" &>/dev/null; then
            missing_cmds+=("$cmd")
        fi
    done

    if [[ ${#missing_cmds[@]} -gt 0 ]]; then
        log_error "Missing required commands: ${missing_cmds[*]}"
        log_error "Install with: sudo apt install ${missing_cmds[*]}"
        exit 1
    fi

    # Check Asterisk is installed (optional, might be in custom path)
    if ! command -v asterisk &>/dev/null; then
        log_warn "asterisk command not found in PATH"
        log_warn "Will continue but Asterisk integration may fail"
    fi

    log_success "Pre-flight checks passed"
}

# ==============================================================================
#    Version Management
# ==============================================================================

get_installed_version() {
    if [[ -f "$VERSION_FILE" ]]; then
        cat "$VERSION_FILE"
    else
        echo "unknown"
    fi
}

get_repo_version() {
    if [[ -f "$REPO_DIR/VERSION" ]]; then
        cat "$REPO_DIR/VERSION"
    else
        echo "unknown"
    fi
}

# Install a file by writing it next to the destination and renaming it into
# place.  A script that is running while it is upgraded (configkeeper.sh runs
# upgrade.sh during an auto-upgrade) keeps reading its old copy instead of
# having its file rewritten under it.
install_atomic() {   # src dest mode owner
    local src="$1" dest="$2" mode="$3" owner="$4" tmp
    tmp="$(dirname "$dest")/.$(basename "$dest").new.$$"
    cp "$src" "$tmp" && chmod "$mode" "$tmp" && chown "$owner" "$tmp" && mv -f "$tmp" "$dest"
}

escape_sed_replacement() {
    # Escape characters that have special meaning in sed replacement strings
    # (when using '/' as the delimiter): backslash, forward slash, ampersand
    printf '%s' "$1" | sed 's/[\\&/]/\\&/g'
}

compare_versions() {
    local current="$1"
    local new="$2"

    # If current is unknown, always upgrade
    if [[ "$current" == "unknown" ]]; then
        return 0  # Needs upgrade
    fi

    # Simple string comparison
    if [[ "$current" == "$new" ]]; then
        return 1  # Same version
    fi

    # Different version, needs upgrade
    return 0
}

check_version() {
    local current_version
    local repo_version

    current_version=$(get_installed_version)
    repo_version=$(get_repo_version)

    log_info "Current version: $current_version"
    log_info "Repository version: $repo_version"

    if compare_versions "$current_version" "$repo_version"; then
        log_info "Upgrade available: $current_version → $repo_version"
        return 0
    else
        if [[ "$FORCE_UPGRADE" == true ]]; then
            log_warn "Versions are the same, but --force specified"
            return 0
        else
            log_info "System is already up to date (v$repo_version)"
            log_info "Use --force to reinstall/repair"
            exit 0
        fi
    fi
}

# ==============================================================================
#    Backup Creation
# ==============================================================================

create_backup() {
    if [[ "$SKIP_BACKUP" == true ]]; then
        log_warn "Skipping backup (--no-backup specified)"
        echo ""
        return 0
    fi

    log_step "Creating backup..."

    local timestamp
    timestamp=$(date +%Y%m%d_%H%M%S)
    local backup_dir="$BACKUP_BASE/upgrade_backup_$timestamp"

    if [[ "$DRY_RUN" == true ]]; then
        log_info "[DRY RUN] Would create backup at: $backup_dir"
        echo "$backup_dir"
        return 0
    fi

    mkdir -p "$backup_dir"

    # Backup critical files
    log_info "Backing up config.ini..."
    cp "$CONFIG_FILE" "$backup_dir/config.ini.bkp"

    log_info "Backing up bin scripts..."
    mkdir -p "$backup_dir/bin"
    if [[ -d "$INSTALL_BASE/bin" ]]; then
        cp -a "$INSTALL_BASE/bin/"* "$backup_dir/bin/" 2>/dev/null || true
    fi

    log_info "Backing up lib files..."
    mkdir -p "$backup_dir/lib"
    if [[ -d "$INSTALL_BASE/lib" ]]; then
        cp -a "$INSTALL_BASE/lib/"* "$backup_dir/lib/" 2>/dev/null || true
    fi

    # Backup Asterisk config
    if [[ -f /etc/asterisk/rpt.conf ]]; then
        log_info "Backing up rpt.conf..."
        cp /etc/asterisk/rpt.conf "$backup_dir/rpt.conf.bkp"
    fi

    # Backup crontab
    if crontab -u asterisk -l &>/dev/null; then
        log_info "Backing up crontab..."
        crontab -u asterisk -l > "$backup_dir/crontab.bkp" 2>/dev/null || true
    fi

    # Save version info
    echo "$(get_installed_version)" > "$backup_dir/VERSION.old"
    echo "$(get_repo_version)" > "$backup_dir/VERSION.new"

    log_success "Backup created: $backup_dir"
    echo "$backup_dir"
    return 0
}

# ==============================================================================
#    Platform Detection
# ==============================================================================

detect_platform() {
    # Detect AllStarLink appliance type to determine hardware expectations
    if dpkg -l 2>/dev/null | grep -q "ii.*asl3-appliance-pi"; then
        echo "pi"
    elif dpkg -l 2>/dev/null | grep -q "ii.*asl3-appliance-pc"; then
        echo "pc"
    elif dpkg -l 2>/dev/null | grep -q "ii.*asl3-appliance"; then
        echo "generic"
    else
        echo "unknown"
    fi
}

# ==============================================================================
#    Network Interface Detection
# ==============================================================================

detect_network_interfaces() {
    # Try to detect actual network interfaces
    local lan_iface=""
    local wlan_iface=""
    local vpn_iface=""
    local platform
    platform=$(detect_platform)

    # Find primary ethernet interface
    lan_iface=$(ip -o link show | awk -F': ' '{print $2}' | grep -E '^(eth|enp|ens)' | head -1)
    [[ -z "$lan_iface" ]] && lan_iface="eth0"

    # Find wireless interface (platform-aware)
    wlan_iface=$(ip -o link show | awk -F': ' '{print $2}' | grep -E '^(wlan|wlp)' | head -1)
    if [[ -z "$wlan_iface" ]]; then
        # Only default to wlan0 on Pi platform (which always has wireless)
        if [[ "$platform" == "pi" ]]; then
            wlan_iface="wlan0"
        else
            # On PC/generic, leave empty if no wireless found
            wlan_iface=""
        fi
    fi

    # VPN interface (usually tun0 or wg0, empty if none found)
    vpn_iface=$(ip -o link show | awk -F': ' '{print $2}' | grep -E '^(tun|wg)' | head -1)
    # Don't default to tun0 if no VPN interface exists
    [[ -z "$vpn_iface" ]] && vpn_iface=""

    echo "$lan_iface,$wlan_iface,$vpn_iface"
}

# ==============================================================================
#    Configuration Migration
# ==============================================================================

# Line the comments after settings in config.ini $1 up again
align_config() {
    local out
    out=$(awk '
        match($0, /^[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|[^ \t"]*)[ \t]+#/) {
            setting = substr($0, 1, RLENGTH - 1)
            note = substr($0, RLENGTH)
            sub(/[ \t]+$/, "", setting)
            $0 = sprintf("%-45s %s", setting, note)
        }
        { print }' "$1") && [[ -n "$out" ]] || return 0
    printf '%s\n' "$out" >"$1"
}

# Replace each KEY=value line in the template ($2) with the operator's line from
# the old config ($1) when the old value is non-empty and the template value is
# not an absolute path.  Keys only in the old config (removed settings) are
# dropped; keys only in the template (new settings) keep their defaults.
carry_over_settings() {
    local old_config="$1" template="$2" label="${3:-}"
    local merged="$template.merged"
    # A deliberately empty old value (e.g. no NWSZONE) is also kept when the
    # template value is only a placeholder (%MYNODE%, XXX000, empty).
    awk '
        NR == FNR {
            if (match($0, /^[A-Za-z_][A-Za-z0-9_]*=/)) {
                key = substr($0, 1, RLENGTH - 1)
                val = substr($0, RLENGTH + 1)
                # The template has the comments; old ones on the line go
                if (val !~ /^"/) sub(/[ \t]+#.*$/, "", $0)
                else if (match($0, /="[^"]*"/)) $0 = substr($0, 1, RSTART + RLENGTH - 1)
                sub(/[ \t]*#.*$/, "", val)
                if (val != "") old[key] = $0
                else blank[key] = $0
            }
            next
        }
        match($0, /^[A-Za-z_][A-Za-z0-9_]*=/) {
            key = substr($0, 1, RLENGTH - 1)
            tval = substr($0, RLENGTH + 1)
            # The comment in the template stays with the setting
            note = ""
            if (match($0, /^[A-Za-z0-9_]+=("[^"]*"|[^ \t"]*)[ \t]+#/)) note = " " substr($0, RLENGTH)
            sub(/[ \t]*#.*$/, "", tval)
            if ((key in old) && tval !~ /^"?\//) { print old[key] note; kept++; next }
            if ((key in blank) && tval ~ /^(%[A-Z_]+%|XXX000|empty)$/) { print blank[key] note; kept++; next }
        }
        { print }
        END { print kept + 0 > "/dev/stderr" }
    ' "$old_config" "$template" > "$merged" 2> "$merged.count"
    mv "$merged" "$template"
    align_config "$template"
    log_info "Carried over $(cat "$merged.count") existing settings${label:+ ($label)}"
    rm -f "$merged.count"
}

# Hubs keep each child's config.ini in $BACKUP_BASE/<node>/ and children pull
# it every hour (configkeeper.sh).  Migrate those copies with the same rules,
# or each child gets an old-format config back right after its own upgrade.
migrate_hub_backup_configs() {
    local backup_dir="$1"
    local template="$REPO_DIR/app_rpt/config.ini.example"
    [[ -f "$template" ]] || template="$REPO_DIR/app_rpt/config.ini"
    local cfg node tmp changed=0 current=0 failed=0
    local -a cfgs=()

    for cfg in "$BACKUP_BASE"/*/config.ini; do
        [[ -f "$cfg" ]] || continue
        node=$(basename "$(dirname "$cfg")")
        [[ "$node" =~ ^[0-9]+$ ]] && cfgs+=("$cfg")
    done
    [[ ${#cfgs[@]} -gt 0 ]] || return 0
    if [[ ! -f "$template" ]]; then
        log_warn "No config template in $REPO_DIR; hub backup configs not migrated"
        return 0
    fi

    log_step "Migrating hub backup configs (${#cfgs[@]} node(s))..."
    for cfg in "${cfgs[@]}"; do
        node=$(basename "$(dirname "$cfg")")
        # Never guess at a copy that doesn't even load: report it and move on
        if ! bash -c "set -euo pipefail; source '$cfg'" >/dev/null 2>&1; then
            log_warn "  $node: existing config does not load cleanly; left unchanged"
            failed=$((failed + 1))
            continue
        fi
        tmp=$(mktemp "/tmp/config.ini.$node.XXXXXX")
        cp "$template" "$tmp"
        carry_over_settings "$cfg" "$tmp" "node $node"
        sed -i "s|%%BASEDIR%%|$INSTALL_BASE|g" "$tmp"

        if ! bash -c "set -euo pipefail; source '$tmp'" >/dev/null 2>&1; then
            log_warn "  $node: migrated config failed validation; left unchanged"
            failed=$((failed + 1))
        elif cmp -s "$cfg" "$tmp"; then
            current=$((current + 1))
        elif [[ "$DRY_RUN" == true ]]; then
            log_info "  [DRY RUN] $node: would migrate $cfg"
            changed=$((changed + 1))
        else
            if [[ -n "$backup_dir" ]]; then
                mkdir -p "$backup_dir/hub_backups/$node"
                cp -p "$cfg" "$backup_dir/hub_backups/$node/config.ini"
            fi
            install -o asterisk -g asterisk -m 644 "$tmp" "$cfg"
            log_info "  $node: migrated"
            changed=$((changed + 1))
        fi
        rm -f "$tmp"
    done
    log_success "Hub backup configs: $changed migrated, $current already current, $failed left unchanged"
}

migrate_config() {
    log_step "Migrating configuration..."

    # Read existing config to extract user values
    set +u  # Temporarily allow undefined variables
    source "$CONFIG_FILE" || {
        log_error "Failed to source existing config"
        exit 3
    }
    set -u

    # Save critical user values
    local user_mynode="${MYNODE:-}"
    local user_nwszone="${NWSZONE:-}"
    local user_wustation="${WUSTATION:-}"
    local user_wuapikey="${WUAPIKEY:-}"
    local user_fetchlocal="${FETCHLOCAL:-0}"
    local user_fetchpoint="${FETCHPOINT:-localhost}"
    local user_retention="${RETENTION:-60}"

    # Check if network interface vars already exist
    local user_landevice="${landevice:-}"
    local user_wlandevice="${wlandevice:-}"
    local user_vpndevice="${vpndevice:-}"

    # If they don't exist, detect them
    if [[ -z "$user_landevice" ]] || [[ -z "$user_wlandevice" ]] || [[ -z "$user_vpndevice" ]]; then
        log_info "Detecting network interfaces..."
        IFS=',' read -r detected_lan detected_wlan detected_vpn <<< "$(detect_network_interfaces)"

        user_landevice="${user_landevice:-$detected_lan}"
        user_wlandevice="${user_wlandevice:-$detected_wlan}"
        user_vpndevice="${user_vpndevice:-$detected_vpn}"

        log_info "  LAN interface: $user_landevice"
        log_info "  WLAN interface: $user_wlandevice"
        log_info "  VPN interface: $user_vpndevice"
    else
        log_info "Using existing network interface settings:"
        log_info "  LAN interface: $user_landevice"
        log_info "  WLAN interface: $user_wlandevice"
        log_info "  VPN interface: $user_vpndevice"
    fi

    # Validate critical values
    if [[ -z "$user_mynode" ]] || [[ "$user_mynode" == "%MYNODE%" ]]; then
        log_error "MYNODE not set in config.ini"
        log_error "Cannot upgrade without valid node number"
        exit 3
    fi

    # Create new config from template
    local temp_config="/tmp/config.ini.new.$$"
    # Use config.ini.example as template (config.ini no longer in repo as of v2.0.5)
    if [[ -f "$REPO_DIR/app_rpt/config.ini.example" ]]; then
        cp "$REPO_DIR/app_rpt/config.ini.example" "$temp_config"
    elif [[ -f "$REPO_DIR/app_rpt/config.ini" ]]; then
        cp "$REPO_DIR/app_rpt/config.ini" "$temp_config"
    else
        log_error "Could not find config.ini or config.ini.example in repository"
        return 3
    fi

    # Carry over every setting the operator has given a value (AUTOUPGRADE,
    # ID/tail rotation, KERCHUNK_*, CT names, timers, ...).  Paths (template
    # values starting with /) stay release-managed; empty old values fall
    # through to the placeholder/detection handling below.
    carry_over_settings "$CONFIG_FILE" "$temp_config"

    # Replace placeholders with user values
    # Values are escaped to prevent special characters (\, /, &) from breaking sed
    sed -i -E "s/^MYNODE=%MYNODE%([[:space:]].*)?$/MYNODE=$(escape_sed_replacement "$user_mynode")\1/" "$temp_config"
    sed -i -E "s/^NWSZONE=XXX000([[:space:]].*)?$/NWSZONE=$(escape_sed_replacement "$user_nwszone")\1/" "$temp_config"
    sed -i -E "s/^WUSTATION=empty([[:space:]].*)?$/WUSTATION=$(escape_sed_replacement "$user_wustation")\1/" "$temp_config"
    sed -i -E "s/^WUAPIKEY=empty([[:space:]].*)?$/WUAPIKEY=$(escape_sed_replacement "$user_wuapikey")\1/" "$temp_config"
    sed -i -E "s/^FETCHLOCAL=0([[:space:]].*)?$/FETCHLOCAL=$(escape_sed_replacement "$user_fetchlocal")\1/" "$temp_config"
    sed -i -E "s/^FETCHPOINT=localhost([[:space:]].*)?$/FETCHPOINT=$(escape_sed_replacement "$user_fetchpoint")\1/" "$temp_config"
    sed -i -E "s/^RETENTION=60([[:space:]].*)?$/RETENTION=$(escape_sed_replacement "$user_retention")\1/" "$temp_config"

    # Update network interface variables
    sed -i -E "s/^landevice=eth0([[:space:]].*)?$/landevice=$(escape_sed_replacement "$user_landevice")\1/" "$temp_config"
    sed -i -E "s/^wlandevice=wlan0([[:space:]].*)?$/wlandevice=$(escape_sed_replacement "$user_wlandevice")\1/" "$temp_config"
    sed -i -E "s/^vpndevice=tun0([[:space:]].*)?$/vpndevice=$(escape_sed_replacement "$user_vpndevice")\1/" "$temp_config"

    # Replace %%BASEDIR%% placeholder
    sed -i "s|%%BASEDIR%%|$INSTALL_BASE|g" "$temp_config"
    align_config "$temp_config"


    # Validate new config can be sourced
    if ! bash -c "set -euo pipefail; source '$temp_config'" 2>/dev/null; then
        log_error "New config.ini failed validation"
        log_error "Aborting upgrade"
        rm -f "$temp_config"
        exit 3
    fi

    log_success "Configuration migrated successfully"
    echo "$temp_config"
}

# ==============================================================================
#    Sound Layout Migration
# ==============================================================================

# Pre-"rp" installs keep sounds in a real /opt/app_rpt/sounds directory, sometimes
# with /usr/share/asterisk/sounds symlinked to it (so sounds/rp would live INSIDE
# it).  migrate-lang.sh handles every such layout without deleting anything; run
# it before any other step touches the sounds paths.
migrate_sounds_layout() {
    if [[ -L "$INSTALL_BASE/sounds" ]] || [[ ! -e "$INSTALL_BASE/sounds" ]]; then
        return 0
    fi

    log_step "Migrating sounds to the rp layout..."
    if [[ "$DRY_RUN" == true ]]; then
        log_info "[DRY RUN] Would run migrate-lang.sh ($INSTALL_BASE/sounds is a real directory)"
        return 0
    fi

    local migrator="$REPO_DIR/migrate-lang.sh"
    if [[ ! -f "$migrator" ]]; then
        log_error "$INSTALL_BASE/sounds is a real directory and migrate-lang.sh was not found in $REPO_DIR"
        return 1
    fi
    if ! bash "$migrator" "$INSTALL_BASE" >&2; then
        log_error "migrate-lang.sh failed; sounds left as they were"
        return 1
    fi
    log_success "Sounds migrated to $AST_SOUNDS_RP"
}

# Keep a copy of this release in $INSTALL_BASE/src.  Child nodes with
# AUTOUPGRADE=1 pull it from their hub (configkeeper.sh) and run src/upgrade.sh,
# which needs the full tree (app_rpt/, VERSION, ...), not just util/.
stage_release() {
    local src_dir="$INSTALL_BASE/src"
    if [[ "$(readlink -f "$REPO_DIR")" == "$(readlink -f "$src_dir")" ]]; then
        return 0
    fi
    if [[ "$DRY_RUN" == true ]]; then
        log_info "[DRY RUN] Would stage release in $src_dir"
        return 0
    fi
    log_info "Staging release in $src_dir for child node auto-upgrade..."
    mkdir -p "$src_dir"
    if rsync -a --delete --exclude=.git "$REPO_DIR/" "$src_dir/"; then
        chown -R asterisk:asterisk "$src_dir"
        log_success "Release staged in $src_dir"
    else
        log_warn "Could not stage $src_dir — child auto-upgrade from this hub will be skipped"
    fi
}

# ==============================================================================
#    Directory Structure
# ==============================================================================

ensure_directories() {
    log_info "Ensuring all required directories exist..."

    if [[ "$DRY_RUN" == false ]]; then
        # Ensure all sound subdirectories exist (add weather/ for v2.0.5+)
        mkdir -p "$INSTALL_BASE"/sounds/{ids,rpt,tails,wx,weather,letters,digits,custom}
        mkdir -p "$INSTALL_BASE"/sounds/{_male,_female,_sndfx}
        log_success "Directory structure verified"
    else
        log_info "[DRY RUN] Would ensure directory structure"
    fi
}

update_lib_files() {
    log_info "Updating library files..."

    # Files that should be updated from repo (system-managed)
    local update_files=(
        "messagetable.txt"
        "vocabulary.txt"
        "characters.txt"
        "defaultmessages.txt"
    )

    # Files that should be preserved (user-managed)
    local preserve_files=(
        "autodialers.txt"
        "mailboxes.txt"
        "emergency_autodialers.txt"
        "exemptions.txt"
    )

    if [[ "$DRY_RUN" == false ]]; then
        # Update system-managed files
        for file in "${update_files[@]}"; do
            if [[ -f "$REPO_DIR/app_rpt/lib/$file" ]]; then
                cp "$REPO_DIR/app_rpt/lib/$file" "$INSTALL_BASE/lib/$file"
                chmod 644 "$INSTALL_BASE/lib/$file"
                chown asterisk:asterisk "$INSTALL_BASE/lib/$file"
                log_info "Updated $file"
            fi
        done

        # Create empty output files if they don't exist
        touch "$INSTALL_BASE/lib/nwsalerts.out"
        touch "$INSTALL_BASE/lib/wunderground.out"
        chmod 644 "$INSTALL_BASE/lib"/*.out
        chown asterisk:asterisk "$INSTALL_BASE/lib"/*.out

        log_success "Library files updated"
    else
        log_info "[DRY RUN] Would update library files"
    fi
}

# ==============================================================================
#    Recordings
# ==============================================================================

# Archive recordings as 16-bit PCM WAV (archiveformat=wav), which every browser
# plays, instead of app_rpt's default wav49 (GSM), which none do.  Added only
# where archiving is on and no format is chosen, in the live rpt.conf and in a
# hub's copies for its children (which they pick up via configkeeper.sh).
migrate_archive_format() {
    local f live_changed=0 changed=0
    local -a files=(/etc/asterisk/rpt.conf)
    for f in "$BACKUP_BASE"/*/rpt.conf; do
        [[ "$(basename "$(dirname "$f")")" =~ ^[0-9]+$ ]] && files+=("$f")
    done
    for f in "${files[@]}"; do
        [[ -f "$f" ]] || continue
        grep -q '^archivedir[[:space:]]*=' "$f" || continue
        grep -q '^archiveformat[[:space:]]*=' "$f" && continue
        if [[ "$DRY_RUN" == true ]]; then
            log_info "[DRY RUN] Would add archiveformat=wav to $f"
        else
            sed -i '/^archivedir[[:space:]]*=/a archiveformat=wav' "$f"
            log_info "Added archiveformat=wav to $f"
            [[ "$f" == /etc/asterisk/rpt.conf ]] && live_changed=1
        fi
        changed=$((changed + 1))
    done
    if [[ $live_changed -eq 1 ]] && asterisk -rx "core show version" &>/dev/null; then
        if asterisk -rx "module reload app_rpt.so" &>/dev/null; then
            log_info "app_rpt reloaded: new recordings are PCM WAV"
        else
            log_warn "app_rpt reload failed; recordings stay GSM until Asterisk restarts"
        fi
    fi
    [[ $changed -gt 0 ]] && log_success "Recording format set to wav in $changed rpt.conf file(s)"
    return 0
}

# Recordings page (/opt/asterisk/index.html, served at /recordings/), the Apache
# snippet that keeps the .txt activity logs from being served, and the
# cron jobs that build the page's recordings.json (recordkeeper.sh) and upload a
# child's recordings to its hub (datadumper.sh upload).
# Packages features added since the first install use.  Optional: without one,
# only its feature is missing.
install_optional_package() {   # command package consequence
    command -v "$1" &>/dev/null && return 0
    command -v apt-get &>/dev/null || return 0
    if DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "$2" &>/dev/null; then
        log_info "Installed $2"
    else
        log_warn "Could not install $2; $3"
    fi
}

install_recordings_page() {
    local cron_line="* * * * *      $INSTALL_BASE/bin/recordkeeper.sh    >/dev/null 2>&1"
    local upload_line="3-59/10 * * * * $INSTALL_BASE/bin/datadumper.sh upload >/dev/null 2>&1"
    local current

    if [[ "$DRY_RUN" == true ]]; then
        log_info "[DRY RUN] Would install the recordings page, its Apache snippet and the recordkeeper.sh and datadumper.sh upload cron jobs"
        return 0
    fi

    mkdir -p /opt/asterisk
    install -o asterisk -g asterisk -m 644 "$REPO_DIR/app_rpt/www/recordings/index.html" /opt/asterisk/index.html
    log_info "Recordings page installed: /opt/asterisk/index.html"

    # Hubs only: recordkeeper.sh decodes AFSK packets with Dire Wolf's atest.
    # Only its tools are used; the package leaves its service disabled.
    if ! grep -q '^FETCHLOCAL=1' "$INSTALL_BASE/config.ini" 2>/dev/null; then
        install_optional_package atest direwolf "the recordings page won't show packets"
    fi

    if [[ -d /etc/apache2/conf-available ]] && [[ -f "$REPO_DIR/app_rpt__ultra-recordings.conf" ]]; then
        install -o root -g root -m 644 "$REPO_DIR/app_rpt__ultra-recordings.conf" \
            /etc/apache2/conf-available/app_rpt__ultra-recordings.conf
        a2enconf -q app_rpt__ultra-recordings >/dev/null 2>&1 || true
        if apache2ctl configtest >/dev/null 2>&1; then
            systemctl reload apache2 2>/dev/null || true
            log_info "Apache: .txt activity logs under /recordings/ are not served"
        else
            a2disconf -q app_rpt__ultra-recordings >/dev/null 2>&1 || true
            log_warn "Apache rejected app_rpt__ultra-recordings.conf; left disabled, so .txt activity logs under /recordings/ are still served"
        fi
    fi

    current=$(crontab -u asterisk -l 2>/dev/null || true)
    if ! grep -qF "$INSTALL_BASE/bin/recordkeeper.sh" <<<"$current"; then
        if printf '%s\n%s\n' "$current" "$cron_line" | crontab -u asterisk -; then
            log_info "Cron job added: recordkeeper.sh (every minute)"
        else
            log_warn "Could not add the recordkeeper.sh cron job; the recordings page won't list new recordings"
        fi
    fi

    current=$(crontab -u asterisk -l 2>/dev/null || true)
    if ! grep -qF "$INSTALL_BASE/bin/datadumper.sh upload" <<<"$current"; then
        if printf '%s\n%s\n' "$current" "$upload_line" | crontab -u asterisk -; then
            log_info "Cron job added: datadumper.sh upload (every 10 minutes, child nodes only)"
        else
            log_warn "Could not add the datadumper.sh upload cron job; recordings reach the hub nightly only"
        fi
    fi
    if ! grep -qF "$INSTALL_BASE/bin/configkeeper.sh accounts" <<<"$current"; then
        if { crontab -u asterisk -l 2>/dev/null; echo "2-59/5 * * * * $INSTALL_BASE/bin/configkeeper.sh accounts >/dev/null 2>&1"; } | crontab -u asterisk -; then
            log_info "Cron job added: configkeeper.sh accounts (every 5 minutes, child nodes only)"
        else
            log_warn "Could not add the configkeeper.sh accounts cron job; accounts and lists reach this node hourly only"
        fi
    fi
    log_success "Recordings page ready"
}

# Hubs only: the account page (accountkeeper.sh) and the signed-in side of the
# recordings page (markkeeper.sh), which uses its sign-in.
install_account_page() {
    local name
    local -a enabled=()
    [[ -d /etc/apache2/conf-available && -f "$REPO_DIR/app_rpt__ultra-account.conf" ]] || return 0
    ! grep -q '^FETCHLOCAL=1' "$INSTALL_BASE/config.ini" 2>/dev/null || return 0
    if ! python3 -c 'import argon2' 2>/dev/null; then
        install_optional_package python3-argon2 python3-argon2 "nobody can sign in at /account/"
    fi
    install -d -o www-data -g www-data -m 755 /var/lib/app_rpt__ultra
    install -D -o root -g root -m 644 "$REPO_DIR/app_rpt/www/account/index.html" "$INSTALL_BASE/www/account/index.html"
    sed "s|/opt/app_rpt/|$INSTALL_BASE/|" "$REPO_DIR/app_rpt__ultra-account.service" >/etc/systemd/system/app_rpt__ultra-account.service
    systemctl daemon-reload 2>/dev/null || true
    systemctl enable app_rpt__ultra-account >/dev/null 2>&1 || true
    if ! systemctl restart app_rpt__ultra-account 2>/dev/null; then
        log_warn "The account service didn't start; nobody can sign in at /account/ (journalctl -u app_rpt__ultra-account)"
    fi
    # A module that runs scripts only works after a full restart, not a reload
    local how=reload
    apache2ctl -M 2>/dev/null | grep -q cgid || how=restart
    a2enmod -q cgid headers >/dev/null 2>&1 || true
    for name in app_rpt__ultra-recordings-private app_rpt__ultra-account allmon3-app_rpt__ultra; do
        [[ "$name" != allmon3-* || -e /etc/apache2/conf-enabled/allmon3.conf ]] || continue
        sed "s|/opt/app_rpt/|$INSTALL_BASE/|g" "$REPO_DIR/$name.conf" >"/etc/apache2/conf-available/$name.conf"
        a2enconf -q "$name" >/dev/null 2>&1 || true
        if apache2ctl configtest >/dev/null 2>&1; then
            enabled+=("$name")
        else
            a2disconf -q "$name" >/dev/null 2>&1 || true
            log_warn "Apache rejected $name.conf; left disabled"
        fi
    done
    [[ ${#enabled[@]} -eq 0 ]] || systemctl "$how" apache2 2>/dev/null || true
    log_info "Account page: https://<this hub>/account/.  To make yourself an administrator: sudo $INSTALL_BASE/bin/accountkeeper.sh level <callsign> administrator"
}

# Child nodes whose hub has accounts: their own Allmon3 pages only show things,
# and commands are sent from the hub's page, which checks who can send them
# (allmon3-app_rpt__ultra.conf).
install_allmon3_check() {
    local name=allmon3-app_rpt__ultra how=reload
    [[ -d "$INSTALL_BASE/lib/hubsync/accounts" && -e /etc/apache2/conf-enabled/allmon3.conf ]] || return 0
    grep -q '^FETCHLOCAL=1' "$INSTALL_BASE/config.ini" 2>/dev/null || return 0
    apache2ctl -M 2>/dev/null | grep -q cgid || how=restart
    a2enmod -q cgid >/dev/null 2>&1 || true
    sed "s|/opt/app_rpt/|$INSTALL_BASE/|g" "$REPO_DIR/$name.conf" >"/etc/apache2/conf-available/$name.conf"
    a2enconf -q "$name" >/dev/null 2>&1 || true
    if apache2ctl configtest >/dev/null 2>&1; then
        systemctl "$how" apache2 2>/dev/null || true
    else
        a2disconf -q "$name" >/dev/null 2>&1 || true
        log_warn "Apache rejected $name.conf; left disabled"
    fi
}

# Append a block of extensions_custom.conf.example (from the line matching
# $1 up to, not including, the line matching $2) to the live dialplan and to
# the hub's per-node copies (backups/<node>/extensions.conf, which children
# pull), unless context [$3] is already there.
add_dialplan_block() {
    local start="$1" stop="$2" context="$3" label="$4" ext block live_changed=0
    local ext_src="$REPO_DIR/asterisk/extensions_custom.conf.example"
    local -a files=(/etc/asterisk/custom/extensions.conf)
    [[ -f "$ext_src" ]] || return 0
    for ext in "$BACKUP_BASE"/*/extensions.conf; do
        [[ "$(basename "$(dirname "$ext")")" =~ ^[0-9]+$ ]] && files+=("$ext")
    done
    block=$(sed -n "/$start/,/$stop/p" "$ext_src" | sed '$d' | sed "s|/opt/app_rpt|$INSTALL_BASE|g")
    [[ -n "$block" ]] || return 0
    for ext in "${files[@]}"; do
        [[ -f "$ext" ]] || continue
        grep -q "^\[$context\]" "$ext" && continue
        printf '\n%s\n' "$block" >>"$ext"
        log_info "$label dialplan contexts added to $ext"
        [[ "$ext" == /etc/asterisk/custom/extensions.conf ]] && live_changed=1
    done
    if [[ $live_changed -eq 1 ]]; then
        asterisk -rx "dialplan reload" &>/dev/null || true
    fi
    return 0
}

# Add rpt.conf.example's [functions] lines matching $2 to the live rpt.conf
# and the hub's per-node copies, after the line matching $3 (or at the end
# of [functions]).  A file whose [functions] already has a key matching $1
# is left alone, with a warning unless it already has these lines ($4).
add_rpt_functions() {
    local keys="$1" lines="$2" after="$3" mine="$4" label="$5" f ins live_changed=0
    local -a files=(/etc/asterisk/rpt.conf)
    ins=$(grep -E "$lines" "$REPO_DIR/asterisk/rpt.conf.example" | sed "s|/opt/app_rpt|$INSTALL_BASE|g")
    [[ -n "$ins" ]] || return 0
    for f in "$BACKUP_BASE"/*/rpt.conf; do
        [[ "$(basename "$(dirname "$f")")" =~ ^[0-9]+$ ]] && files+=("$f")
    done
    for f in "${files[@]}"; do
        [[ -f "$f" ]] || continue
        if awk -v k="$keys" '{ sub(/^;(auth|linksoff|patchoff); /, "") } /^\[/ { infn = ($0 ~ /^\[functions(-control)?\]/) } infn && $0 ~ k { found = 1 } END { exit !found }' "$f"; then
            grep -q "$mine" "$f" ||
                log_warn "$f already defines $label keys in [functions]; add them by hand (see docs/OPERATIONS.md)"
            continue
        fi
        awk -v ins="$ins" -v after="$after" '
            # [functions-control], right after [functions], has the ones that need a login
            /^\[/ { now = ($0 ~ /^\[functions(-control)?\]/); if (infn && !now && !done) { print ins; done = 1 } infn = now }
            { print }
            infn && !done && after != "" && $0 ~ after { print ins; done = 1 }
            END { if (infn && !done) print ins }
        ' "$f" >"$f.fntmp" && cat "$f.fntmp" >"$f" && rm -f "$f.fntmp"
        log_info "$label commands added to $f"
        [[ "$f" == /etc/asterisk/rpt.conf ]] && live_changed=1
    done
    if [[ $live_changed -eq 1 ]] && asterisk -rx "core show version" &>/dev/null; then
        asterisk -rx "module reload app_rpt.so" &>/dev/null ||
            log_warn "app_rpt reload failed; $label commands work after Asterisk restarts"
    fi
    return 0
}

# The shipped example mailboxes were 3-digit (000, 999) before boxes became
# 2-digit.  An untouched example file is replaced; a file with real 3-digit
# boxes is left alone with a warning, since only the operator can renumber it.
migrate_mailboxes() {
    local f="$INSTALL_BASE/lib/mailboxes.txt"
    [[ -f "$f" ]] || return 0
    if [[ "$(grep -v '^[[:space:]]*$' "$f")" == $'000 MYC4LL\n999 URC4LL' ]]; then
        cp "$REPO_DIR/app_rpt/lib/mailboxes.txt" "$f"
        chown asterisk:asterisk "$f"
        log_info "mailboxes.txt: example boxes renumbered to 2 digits (00, 99)"
    elif grep -qE '^[0-9]{3}[[:space:]]' "$f"; then
        log_warn "$f has 3-digit mailboxes; mailboxes are now 2 digits (00-99), so renumber them or they can't be used"
    fi
    return 0
}

# Stock ASL [functions] carry app_rpt's own remote base commands (B01=remote,140
# ... B91234=remote,99,...).  They only work on a node that is itself an
# app_rpt remote base; app_rpt rejects them from a repeater's radio or a link.
# They also make *B (remotebase.sh) unreachable, so drop them, but only when
# every B key in [functions] is one of them, leaving custom B commands alone.
drop_stock_remote_functions() {
    local f
    local -a files=(/etc/asterisk/rpt.conf)
    for f in "$BACKUP_BASE"/*/rpt.conf; do
        [[ "$(basename "$(dirname "$f")")" =~ ^[0-9]+$ ]] && files+=("$f")
    done
    for f in "${files[@]}"; do
        [[ -f "$f" ]] || continue
        awk '/^\[/ { infn = ($0 ~ /^\[functions\]/) }
             infn && /^B/ { b++; if ($0 ~ /^B[0-9]+[[:space:]]*=[[:space:]]*remote,/) r++ }
             END { exit !(b > 0 && b == r) }' "$f" || continue
        awk '/^\[/ { infn = ($0 ~ /^\[functions\]/) }
             !(infn && /^B[0-9]+[[:space:]]*=[[:space:]]*remote,/)' "$f" >"$f.fntmp" &&
            cat "$f.fntmp" >"$f" && rm -f "$f.fntmp"
        log_info "Removed app_rpt's stock remote base commands (B..=remote) from $f; *B is the remote base now"
    done
    return 0
}

# The stock *A dialed straight into [pbx].  Point it at [autopatch], which
# reads the number back, remembers it for *AA and then goes to [pbx]; only
# the stock line is changed, and only once [autopatch] is in the dialplan.
migrate_autopatch_function() {
    local f new stock='^A=autopatchup,context=pbx,noct=1,farenddisconnect=1,dialtime=300000,quiet=0'
    local -a files=(/etc/asterisk/rpt.conf)
    grep -q '^\[autopatch\]' /etc/asterisk/custom/extensions.conf 2>/dev/null || return 0
    for f in "$BACKUP_BASE"/*/rpt.conf; do
        [[ "$(basename "$(dirname "$f")")" =~ ^[0-9]+$ ]] && files+=("$f")
    done
    for f in "${files[@]}"; do
        [[ -f "$f" ]] && grep -qE "$stock" "$f" || continue
        new=$(grep -m1 -E '^A=autopatchup,context=autopatch' "$REPO_DIR/asterisk/rpt.conf.example" | sed 's/[\/&]/\\&/g')
        [[ -n "$new" ]] || return 0
        sed -i -E "s/${stock}[[:space:]]*(;.*)?$/$new/" "$f"
        if grep -q '^A=autopatchup,context=autopatch' "$f"; then
            log_info "*A now reads the number back and *AA redials ($f)"
        else
            log_warn "Could not point *A at [autopatch] in $f; *A still dials without a readback"
            continue
        fi
        [[ "$f" == /etc/asterisk/rpt.conf ]] && asterisk -rx "module reload app_rpt.so" &>/dev/null
    done
    return 0
}

# *9 dialed whatever was keyed, so a slot number (*910) called "10".  Look
# slots up in emergency_autodialers.txt, and say so when a call can't be made.
# The node's own trunk and rules in [e911] stay as they are.
add_emergency_slots() {
    local ext live_changed=0
    for ext in /etc/asterisk/custom/extensions.conf "$BACKUP_BASE"/*/extensions.conf; do
        [[ -f "$ext" ]] || continue
        grep -q '^\[e911\]' "$ext" || continue
        # Already there, or two-digit rules of the owner's own
        sed -n '/^\[e911\]/,/^\[[^e]/p' "$ext" | grep -qE '^exten => _XX,|autodialer\.sh emergency' && continue
        awk -v base="$INSTALL_BASE" '
            /^\[/ { in911 = ($0 ~ /^\[e911\]/) }
            { print }
            /^\[e911\]/ {
                print "exten => _XX,1,NoOp(Emergency autodial: slot ${EXTEN})"
                print " same => n,System(" base "/bin/autodialer.sh emergency ${EXTEN})"
                print " same => n,GotoIf($[\"${SYSTEMSTATUS}\" != \"SUCCESS\"]?done)"
                print " same => n,Set(EANUM=${DB(autodial/e${EXTEN})})"
                print " same => n,GotoIf($[\"${EANUM}\" = \"\"]?done)"
                print " same => n,Goto(e911,${EANUM},1)"
                print " same => n(done),Hangup()"
            }
            in911 && /^(exten| same) *=> *(_X\.,)?n,Dial\(/ {
                print " same => n,ExecIf($[\"${DIALSTATUS}\" = \"CHANUNAVAIL\" | \"${DIALSTATUS}\" = \"CONGESTION\"]?System(" base "/bin/saymsg.sh phone patch off))"
            }' "$ext" >"$ext.new"
        if [[ -s "$ext.new" ]]; then
            cat "$ext.new" >"$ext" # keeps its owner and mode
            log_info "Emergency autodial slots (*9 + slot) work: $ext"
            [[ "$ext" == /etc/asterisk/custom/extensions.conf ]] && live_changed=1
        fi
        rm -f "$ext.new"
    done
    if [[ $live_changed -eq 1 ]]; then asterisk -rx "dialplan reload" &>/dev/null || true; fi
    return 0
}

# Settings app_rpt doesn't read come out of rpt.conf and the hub's copies: the
# time-out timer is totime, not tx_timeout and rx_timeout, so every node had
# app_rpt's 3 minutes, which it keeps.  node_lookup_method belongs in [general].
tidy_rpt_settings() {
    local f method
    for f in /etc/asterisk/rpt.conf "$BACKUP_BASE"/*/rpt.conf; do
        [[ -f "$f" ]] || continue
        cp "$f" "$f.tidy"
        if ! grep -qE '^totime[[:space:]]*=' "$f.tidy"; then
            sed -i -E 's/^tx_timeout[[:space:]]*=.*/totime=180000/' "$f.tidy"
        fi
        sed -i -E '/^(tx_timeout|rx_timeout|rx_cosflap|irxgain|itxgain|irlpann|startup_macro_delay)[[:space:]]*=/d' "$f.tidy"
        # Old notes about the slots *51-*60 use now
        sed -i -E '/^; (51-59 = Reserved for future use|60    = Reserved for autodial slots)$/d' "$f.tidy"
        method=$(sed -nE 's/^node_lookup_method[[:space:]]*=[[:space:]]*([a-z]+).*/\1/p' "$f.tidy" | head -1)
        if [[ -n "$method" ]] && ! grep -q '^\[general\]' "$f.tidy"; then
            sed -i -E '/^node_lookup_method[[:space:]]*=/d' "$f.tidy"
            { printf '[general]\nnode_lookup_method=%s\n\n' "$method"; cat "$f.tidy"; } >"$f.tidy2" && mv "$f.tidy2" "$f.tidy"
        fi
        if grep -qE '^C913=.*statekeeper\.sh idle' "$f.tidy" && ! grep -qE '^;?rptinact(time|macro)' "$f.tidy"; then
            sed -i '/^litzcmd=/a rptinacttime=1800\nrptinactmacro=*C913#' "$f.tidy"
        fi
        if ! cmp -s "$f" "$f.tidy"; then
            cat "$f.tidy" >"$f" # keeps its owner and mode
            log_info "Settings tidied: $f"
        fi
        rm -f "$f.tidy"
    done
    return 0
}

# Operating modes are numbered automatic *C900, then day, night, net, command,
# limited, service, secure, the weather alerts, LiTZ, clock and the readback
# (*C912), and named for what the readback says.  An rpt.conf whose
# *C900-*C919 are all statekeeper.sh commands gets the new block; its macros
# that mirror them (90NN=*C9NN#) and the schedule entries that run those
# macros are moved to the new numbers by mode name.  Anything else in that
# range is left alone, with a warning, since only the operator knows it.
mode_alias() {
    case "$1" in
    default | full | standard) echo automatic ;;
    daytime) echo day ;;
    nighttime) echo night ;;
    tactical) echo command ;;
    stealth | off) echo secure ;;
    *) echo "$1" ;;
    esac
}

renumber_mode_functions() {
    local f n name newnum remap ins_fn ins_mac
    local -A newpos=()
    local -a files=(/etc/asterisk/rpt.conf)
    local ex="$REPO_DIR/asterisk/rpt.conf.example"
    ins_fn=$(grep -E '^C9[01][0-9]=cmd,sudo .*statekeeper\.sh ' "$ex" | sed "s|/opt/app_rpt|$INSTALL_BASE|g")
    ins_mac=$(grep -E '^90[01][0-9]=\*C9[01][0-9]#' "$ex")
    [[ -n "$ins_fn" ]] || return 0
    while read -r n name; do newpos[$name]=$n; done < <(sed -nE 's/^C9([01][0-9])=cmd,sudo .*statekeeper\.sh ([a-z]+).*/\1 \2/p' "$ex")
    for f in "$BACKUP_BASE"/*/rpt.conf; do
        [[ "$(basename "$(dirname "$f")")" =~ ^[0-9]+$ ]] && files+=("$f")
    done
    for f in "${files[@]}"; do
        [[ -f "$f" ]] || continue
        # Already the new layout?
        # (sorted: authkeeper.sh moves the locked ones to [functions-control])
        if diff -q <(grep -E '^C9[01][0-9]=' "$f" | sed -E 's/[[:space:]]*;.*$//; s/[[:space:]]+$//' | sort) \
            <(sed -E 's/[[:space:]]*;.*$//; s/[[:space:]]+$//' <<<"$ins_fn" | sort) &>/dev/null; then
            continue
        fi
        if awk '/^\[/ { infn = ($0 ~ /^\[functions(-control)?\]/) } infn && /^C9[01][0-9][[:space:]]*=/ && !/statekeeper\.sh/ { bad = 1 } END { exit !bad }' "$f"; then
            log_warn "$f has its own commands among *C900-*C919; operating mode commands not renumbered (see docs/OPERATIONS.md)"
            continue
        fi
        remap=""
        while read -r n name; do
            name=$(mode_alias "$name")
            [[ -n "${newpos[$name]:-}" ]] && remap+="$n:${newpos[$name]} "
        done < <(sed -nE 's/^C9([01][0-9])[[:space:]]*=[[:space:]]*cmd,sudo .*statekeeper\.sh ([a-z]+).*/\1 \2/p' "$f")
        awk -v fn="$ins_fn" -v mac="$ins_mac" -v remap="$remap" '
            BEGIN { n = split(remap, r, " "); for (i = 1; i <= n; i++) { split(r[i], kv, ":"); map[kv[1]] = kv[2] } }
            /^\[/ { sect = $0 }
            sect ~ /^\[functions(-control)?\]/ && /^C9[01][0-9][[:space:]]*=/ { if (!fdone) { print fn; fdone = 1 } next }
            sect ~ /^\[macro\]/ && /^90[01][0-9][[:space:]]*=[[:space:]]*\*C9[01][0-9]#/ {
                if (substr($0, 3, 2) == substr($0, match($0, /C9/) + 2, 2)) { if (!mdone) { print mac; mdone = 1 } next }
            }
            sect ~ /^\[schedule\]/ && /^90[01][0-9][[:space:]]*=/ {
                k = substr($0, 3, 2); if (k in map) { $0 = "90" map[k] substr($0, 5) }
            }
            { print }
        ' "$f" >"$f.fntmp" && cat "$f.fntmp" >"$f" && rm -f "$f.fntmp"
        log_info "Operating mode commands renumbered in $f: *C900 automatic, *C901 day, *C902 night, *C903 net, *C904 command, *C905 limited, *C906 service, *C907 secure, *C908-*C909 weather alerts, *C910 LiTZ, *C911 clock, *C912 mode readback"
        [[ "$f" == /etc/asterisk/rpt.conf ]] && asterisk -rx "module reload app_rpt.so" &>/dev/null
    done
    return 0
}

# The kerchunk threshold shipped as 3 until 2.0.15, when detection began to use
# real transmission lengths; 4 suits that better.  KERCHUNK_MIN_DURATION, gone
# since, marks a config that is still from before.
migrate_kerchunk_threshold() {
    local f
    for f in "$CONFIG_FILE" "$BACKUP_BASE"/*/config.ini; do
        [[ -f "$f" ]] && grep -q '^KERCHUNK_MIN_DURATION=' "$f" && grep -qE '^KERCHUNK_THRESHOLD=3([^0-9]|$)' "$f" || continue
        if [[ "$DRY_RUN" == true ]]; then
            log_info "[DRY RUN] Would set KERCHUNK_THRESHOLD to 4 in $f"
        else
            sed -i 's/^KERCHUNK_THRESHOLD=3/KERCHUNK_THRESHOLD=4/' "$f"
            log_info "KERCHUNK_THRESHOLD set to the new default, 4, in $f"
        fi
    done
    return 0
}

# *64 ran ilink,10, which app_rpt doesn't have.  It drops the outside links
# now (linkkeeper.sh).  A *64 that was changed to something else is left alone.
migrate_outside_links() {
    local f n=0
    for f in /etc/asterisk/rpt.conf "$BACKUP_BASE"/*/rpt.conf; do
        [[ -f "$f" && ( "$f" == /etc/* || "$(basename "$(dirname "$f")")" =~ ^[0-9]+$ ) ]] || continue
        grep -qE '^64=ilink,10([[:space:]]|$)' "$f" || continue
        awk -v cmd="64=cmd,sudo $INSTALL_BASE/bin/linkkeeper.sh outside" '
            /^64=ilink,10([ \t]|$)/ { c = index($0, ";"); $0 = c ? sprintf("%-" (c - 1) "s; Disconnect outside links, keep our own nodes", cmd) : cmd }
            { print }' "$f" >"$f.lktmp" && cat "$f.lktmp" >"$f"
        rm -f "$f.lktmp"
        n=1
        log_info "$f: *64 disconnects the outside links"
    done
    for f in /etc/allmon3/web.ini "$BACKUP_BASE"/*/web.ini; do
        if [[ -f "$f" ]]; then sed -i 's/ \*64 = Disconnect all temporary links$/ *64 = Disconnect outside links, keep our own nodes/' "$f"; fi
    done
    if [[ $n -eq 1 ]] && asterisk -rx "core show version" &>/dev/null; then
        asterisk -rx "module reload app_rpt.so" &>/dev/null || log_warn "app_rpt reload failed; *64 works after Asterisk restarts"
    fi
    return 0
}

# Courtesy tones are sorted: 01-77 tone sequences, single tones before two-tone
# ones, each from the fewest notes to the most; 78-85 sound effects; 86-95 Morse
# letters.  The shipped table replaces the old one, and every setting that names
# a slot (CT* in config.ini; unlinkedct, linkunkeyct and remotect) follows its
# tone, matched by contents, to the new number.  Slots with the operator's own
# contents stay as they are.  Runs before the new config.ini is built from its
# template, so only settings that still use the old numbers are moved.
migrate_courtesy_tones() {
    local f out
    local -a files=(/etc/asterisk/rpt.conf "$CONFIG_FILE")
    log_step "Sorting courtesy tones..."
    for f in "$BACKUP_BASE"/*/rpt.conf; do
        [[ "$(basename "$(dirname "$f")")" =~ ^[0-9]+$ ]] && files+=("$f" "$(dirname "$f")/config.ini")
    done
    if [[ "$DRY_RUN" == true ]]; then
        log_info "[DRY RUN] Would sort the courtesy tones and move the settings that name them"
        return 0
    fi
    if ! out=$(python3 -I - "$REPO_DIR/asterisk/rpt.conf.example" "${files[@]}" <<'PY' 2>&1
import re, sys

EMPTY = "rpt/empty"
# Tones shipped until 2.0.13 whose sound was changed -> the first notes of what
# replaced them: one raised an octave, clear of CTCSS, and six that faded by
# beating two close tones: five without the swell before the fade, one a chime
CHANGED = {"|t(261,0,100,2048)(392,0,100,2048)(329,0,100,2048)(523,0,100,2048)": "|t(523,0,100,2048)(784,",
           "|t(1000,997,225,3072)": "|t(587,-586,", "|t(784,781,250,3072)": "|t(784,-783,",
           "|t(880,877,250,3072)": "|t(880,-879,", "|t(660,657,275,3072)": "|t(660,-659,",
           "|t(494,491,285,3072)": "|t(494,-493,", "|t(440,437,300,3072)": "|t(440,-439,"}
SLOT = re.compile(r"^(ct(\d\d)\s*=\s*)([^;\s]*)(.*)$", re.S)

def slots(lines):
    """{slot: (line number, contents)} from [telemetry]"""
    found, section = {}, ""
    for i, line in enumerate(lines):
        if line.startswith("["):
            section = line.split("]")[0]
        m = SLOT.match(line) if section == "[telemetry" else None
        if m:
            found[int(m[2])] = (i, m[3])
    return found

def read(path):
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        return f.readlines()

def write(path, lines):
    with open(path, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.writelines(lines)

new = {s: v for s, (_, v) in slots(read(sys.argv[1])).items()}
place = {v: s for s, v in new.items()}
for old, start in CHANGED.items():
    place.update({old: s for s, v in new.items() if v.startswith(start)})
for rpt, config in zip(sys.argv[2::2], sys.argv[3::2]):
    try:
        lines = read(rpt)
        settings = read(config)
    except OSError as e:
        print(f"{rpt}: courtesy tones left as they are ({e})")
        continue
    have = slots(lines)
    now = {s: v for s, (_, v) in have.items()}
    own = {s for s, v in now.items() if v not in place}
    if all(now[s] == new.get(s) for s in now if s not in own):
        continue    # already sorted
    lost, moves = [], []

    def follow(line, names):
        m = re.match(rf"^({names})(\s*=\s*)ct(\d\d)\b", line)
        if not m or int(m[3]) in own or int(m[3]) not in now:
            return line
        to = place[now[int(m[3])]]
        if to in own or to not in now:
            lost.append(f"{m[1]} (ct{m[3]})")
            return line
        if to != int(m[3]):
            moves.append(f"{m[1]} {m[3]}->{to:02d}")
        return f"{m[1]}{m[2]}ct{to:02d}" + line[m.end():]

    lines = [follow(l, "unlinkedct|linkunkeyct|remotect") for l in lines]
    settings = [follow(l, "CT[A-Z]+") for l in settings]
    if lost:
        print(f"{rpt}: courtesy tones left as they are: slots with your own contents take the new place of "
              "the tones for " + ", ".join(lost))
        continue
    for s, (i, _) in have.items():
        if s in new and s not in own:
            lines[i] = SLOT.sub(lambda m: m[1] + new[s] + m[4], lines[i])
    write(rpt, lines)
    write(config, settings)
    print(f"{rpt}: courtesy tones sorted; moved with them: " + (", ".join(moves) or "nothing"))
    if own:
        print(f"{rpt}: slots with your own contents kept: " + " ".join(f"{s:02d}" for s in sorted(own)))
PY
    ); then
        log_warn "Courtesy tones not sorted: ${out//$'\n'/ }"
        return 0
    fi
    while IFS= read -r f; do
        [[ -n "$f" ]] && log_info "$f"
    done <<<"$out"
    if grep -q '^/etc/asterisk/rpt.conf: courtesy tones sorted' <<<"$out"; then
        asterisk -rx "module reload app_rpt.so" &>/dev/null || true
    fi
    return 0
}

# Mailboxes, demonstration messages, version readback and autodial (*51-*57,
# *60) and the remote base (*B): the mail purge cron job, their dialplan
# contexts and rpt.conf functions, each added only when missing.
install_new_features() {
    local cron_line="15 * * * *     $INSTALL_BASE/bin/mailkeeper.sh purge >/dev/null 2>&1"
    local boot_line="@reboot        sleep 90 && $INSTALL_BASE/bin/statekeeper.sh reassert >/dev/null 2>&1"
    local s
    local current

    if [[ "$DRY_RUN" == true ]]; then
        log_info "[DRY RUN] Would add the mailkeeper.sh and warnkeeper.sh cron jobs, mailbox/demo/autodial/autopatch/pad test/remote base dialplan contexts, *51-*60, *A readback and *B"
        return 0
    fi

    install_optional_package qrencode qrencode "authkeeper.sh won't show QR codes"

    migrate_mailboxes
    mkdir -p "$INSTALL_BASE/lib/say"

    # [ctwriter] passed the literal text {$EXTEN}, so *C60 always failed
    local ext
    for ext in /etc/asterisk/custom/extensions.conf "$BACKUP_BASE"/*/extensions.conf; do
        [[ -f "$ext" ]] && grep -qF 'ctwriter.sh {$EXTEN}' "$ext" || continue
        sed -i 's|ctwriter.sh {\$EXTEN}|ctwriter.sh ${EXTEN}|' "$ext"
        [[ "$ext" == /etc/asterisk/custom/extensions.conf ]] && asterisk -rx "dialplan reload" &>/dev/null
        log_info "Fixed the [ctwriter] dialplan context in $ext (*C60 now gets its digits)"
    done
    chown asterisk:asterisk "$INSTALL_BASE/lib/say"

    current=$(crontab -u asterisk -l 2>/dev/null || true)
    if ! grep -qF "$INSTALL_BASE/bin/mailkeeper.sh" <<<"$current"; then
        if printf '%s\n%s\n' "$current" "$cron_line" | crontab -u asterisk -; then
            log_info "Cron job added: mailkeeper.sh purge (hourly)"
        else
            log_warn "Could not add the mailkeeper.sh cron job; old mail won't expire"
        fi
    fi

    current=$(crontab -u asterisk -l 2>/dev/null || true)
    if ! grep -qF "$INSTALL_BASE/bin/warnkeeper.sh" <<<"$current"; then
        if printf '%s\n%s\n' "$current" "* * * * *      $INSTALL_BASE/bin/warnkeeper.sh check   >/dev/null 2>&1" | crontab -u asterisk -; then
            log_info "Cron job added: warnkeeper.sh check (every minute)"
        else
            log_warn "Could not add the warnkeeper.sh cron job; there won't be warnings about logins, power, heat or disks"
        fi
    fi

    current=$(crontab -u asterisk -l 2>/dev/null || true)
    if ! grep -qF "statekeeper.sh reassert" <<<"$current"; then
        if printf '%s\n%s\n' "$current" "$boot_line" | crontab -u asterisk -; then
            log_info "Cron job added: statekeeper.sh reassert at boot (puts the operating mode back)"
        else
            log_warn "Could not add the statekeeper.sh boot job; after a reboot the control state is 0 until the next mode change"
        fi
    fi

    # Operating mode profiles: add any that are missing, never replace one
    # the operator has edited
    # automatic.conf and README as of 2.0.13-2.0.16
    local old_profiles="86c01e9a095e7ab77fdfad8c76264f71855eeed133ea3bf2c783a417baef3d4d b0bc2f23d87b3d07fbf752504467c3d360e8336dbe967f2f65be3b983a0fa17b c6898cfa46f134674bf74656b73e7bc4cfd6150c39b5c2aa3412822ca16ca5ce 0f3d7a1ff9f218cd526181db1dbc5fa91173fdad6540e66e76add65782858622 360be0c81a3e693b7b3269b8dd2a5a84136bb0ebc741018e3d74941c814357b3"
    mkdir -p "$INSTALL_BASE/lib/states"
    for s in "$REPO_DIR"/app_rpt/lib/states/*; do
        if [[ -e "$INSTALL_BASE/lib/states/$(basename "$s")" ]]; then
            # Except ones still as an earlier release shipped them
            [[ " $old_profiles " == *" $(sha256sum "$INSTALL_BASE/lib/states/$(basename "$s")" | cut -d' ' -f1) "* ]] || continue
        fi
        cp "$s" "$INSTALL_BASE/lib/states/"
        log_info "Operating mode profile installed: lib/states/$(basename "$s")"
    done
    chown -R asterisk:asterisk "$INSTALL_BASE/lib/states"

    add_dialplan_block '^; Mailboxes & Demonstration' '^; Autodial' mailwriter "Mailbox and demonstration"
    add_dialplan_block '^; Autodial' '^; Autopatch Readback' autodial "Autodial"
    add_dialplan_block '^; Autopatch Readback' '^; Touch-Tone pad test' autopatch "Autopatch readback and redial"
    add_dialplan_block '^; Touch-Tone pad test' '^; Remote Base' padtest "Touch-Tone pad test"
    add_dialplan_block '^; Remote Base' '^; Courtesy Tone Management' remotebase "Remote base"
    # Mail message 0 records, 1-9 and A-D are predefined (2.0.23)
    for s in /etc/asterisk/custom/extensions.conf "$BACKUP_BASE"/*/extensions.conf; do
        grep -q '^exten => _XXXXX,1,NoOp(Mailbox Leave' "$s" 2>/dev/null || continue
        sed -i -e 's/^exten => _XXXXX,1,NoOp(Mailbox Leave/exten => _XXXX[0-9A-Da-d],1,NoOp(Mailbox Leave/' \
            -e 's/^exten => _XXXXXX\.,1,NoOp(Mailbox Leave/exten => _XXXX[0-9A-Da-d]X.,1,NoOp(Mailbox Leave/' \
            -e 's/^exten => _X,1,NoOp(Mailbox Preview/exten => _[0-9A-Da-d],1,NoOp(Mailbox Preview/' "$s"
        # One digit after the message didn't match before
        sed -i "/^exten => _XXXX\[0-9A-Da-d\]X\.,1,NoOp(Mailbox Leave/i exten => _XXXX[0-9A-Da-d]X,1,NoOp(Mailbox Leave: \${EXTEN})\n same => n,System($INSTALL_BASE/bin/mailkeeper.sh leave \${EXTEN})\n same => n,Hangup()" "$s"
        [[ "$s" == /etc/asterisk/custom/extensions.conf ]] && asterisk -rx "dialplan reload" &>/dev/null
        log_info "Mailbox messages 0-9 and A-D in the dialplan: $s"
    done
    add_rpt_functions '^5[1-4][[:space:]]*=' '^5[1-4]=autopatchup,context=(mail|demo)' '^50[[:space:]]*=' \
        'context=mailwriter' "Mailbox and demonstration (*51-*54)"
    add_rpt_functions '^5[5-7][[:space:]]*=' '^5[5-7]=' '^54[[:space:]]*=' \
        'mailkeeper.sh list' "Who has mail, mail preview and version (*55-*57)"
    add_rpt_functions '^60[[:space:]]*=' '^60=autopatchup,context=autodial' '^57[[:space:]]*=' \
        'context=autodial' "Autodial (*60)"
    add_rpt_functions '^5[89][[:space:]]*=' '^5[89]=' '^57[[:space:]]*=' \
        'context=padtest' "Pad test and signal report (*58, *59)"
    migrate_autopatch_function
    renumber_mode_functions
    # LiTZ kept its old number when the modes were renumbered (2.0.13): *C909 is
    # severe weather now.  *C2009, in the shipped example, was never a command.
    for s in /etc/asterisk/rpt.conf "$BACKUP_BASE"/*/rpt.conf; do
        grep -qE '^litzcmd=\*C(909|2009)#' "$s" 2>/dev/null && grep -qE '^C910=.*statekeeper\.sh litzalert' "$s" || continue
        sed -i -E 's/^litzcmd=\*C(909|2009)#/litzcmd=*C910#/' "$s"
        log_info "Long Tone Zero runs the LiTZ alert again (*C910): $s"
    done
    # Secure operations keeps the transmitter on (2.0.17)
    for s in /etc/asterisk/rpt.conf "$BACKUP_BASE"/*/rpt.conf; do
        grep -q '^9=rptdis,totena,apdis,lnkdis,skdis,ufdis,atena,noice,slpds' "$s" 2>/dev/null || continue
        sed -i 's/^9=rptdis,totena,apdis,lnkdis,skdis,ufdis,atena,noice,slpds/9=rptena,totena,apdis,lnkdis,skdis,ufdis,atena,noice,slpds/' "$s"
        log_info "Secure operations no longer turns the transmitter off: $s"
    done
    # Allmon3 sends *AA (redial) in lower case
    for s in /etc/asterisk/custom/extensions.conf "$BACKUP_BASE"/*/extensions.conf; do
        grep -q '^exten => A,1,NoOp(Autopatch: redial)' "$s" 2>/dev/null && ! grep -q '^exten => a,1,Goto(A,1)' "$s" || continue
        sed -i 's/^exten => A,1,NoOp(Autopatch: redial)/exten => a,1,Goto(A,1) ; as Allmon3 sends it\n&/' "$s"
        log_info "Redial works from Allmon3: $s"
    done
    drop_stock_remote_functions
    add_rpt_functions '^C913[[:space:]]*=' '^C913=' '^C912[[:space:]]*=' \
        'statekeeper.sh idle' "Leave a forgotten mode (*C913)"
    tidy_rpt_settings
    add_emergency_slots
    add_rpt_functions '^B' '^B=autopatchup,context=remotebase' '^D[[:space:]]*=' \
        'context=remotebase' "Remote base (*B)"
    add_rpt_functions '^C[A-D][[:space:]]*=' '^C[A-D]=' '^B[[:space:]]*=' \
        'authkeeper.sh say' "Control operator login and back to normal (*CA-*CD)"
    # A locked rpt.conf in the current layout (authkeeper.sh); does nothing when
    # the login is off.  The commands are the same, so no reload
    "$INSTALL_BASE/bin/authkeeper.sh" apply ||
        log_warn "authkeeper.sh apply failed; rpt.conf was left as it was"
    log_success "Mailboxes, demonstration messages, readbacks, pad test, signal report, autodial, autopatch readback and remote base commands ready"
    return 0
}

# ==============================================================================
#    Script Installation
# ==============================================================================

install_scripts() {
    local temp_config="$1"

    log_step "Installing scripts..."

    # CRITICAL: Install common.sh FIRST before updating any other scripts
    log_info "Installing common.sh (required by all scripts)..."

    local temp_common="/tmp/common.sh.new.$$"
    cp "$REPO_DIR/app_rpt/bin/common.sh" "$temp_common"
    sed -i "s|%%BASEDIR%%|$INSTALL_BASE|g" "$temp_common"

    if [[ "$DRY_RUN" == false ]]; then
        install_atomic "$temp_common" "$INSTALL_BASE/bin/common.sh" 755 asterisk:asterisk
    fi
    rm -f "$temp_common"

    # Test that common.sh can be sourced
    if [[ "$DRY_RUN" == false ]]; then
        if ! sudo -u asterisk bash -c "source '$INSTALL_BASE/bin/common.sh'" 2>/dev/null; then
            log_error "common.sh failed to source correctly"
            log_error "Aborting upgrade"
            exit 4
        fi
        log_success "common.sh installed and validated"
    else
        log_info "[DRY RUN] Would install common.sh"
    fi

    # Now install all other scripts
    local script_count=0
    for script in "$REPO_DIR/app_rpt/bin/"*.sh; do
        local script_name
        script_name=$(basename "$script")

        # Skip common.sh (already installed)
        [[ "$script_name" == "common.sh" ]] && continue

        log_info "Installing $script_name..."

        local temp_script="/tmp/$script_name.new.$$"
        cp "$script" "$temp_script"
        sed -i "s|%%BASEDIR%%|$INSTALL_BASE|g" "$temp_script"

        if [[ "$DRY_RUN" == false ]]; then
            install_atomic "$temp_script" "$INSTALL_BASE/bin/$script_name" 755 asterisk:asterisk
        fi

        rm -f "$temp_script"
        ((script_count++))
    done

    # Control operator commands from a root shell
    if [[ "$DRY_RUN" == false && ! -e /usr/local/bin/rptop ]]; then
        mkdir -p /usr/local/bin && ln -sfn "$INSTALL_BASE/bin/rptop.sh" /usr/local/bin/rptop ||
            log_warn "Could not add the rptop command"
    fi

    log_success "Installed $script_count scripts"

    # Install utility scripts (install, upgrade, repair, uninstall)
    log_info "Installing utility scripts..."
    local util_count=0

    # Create util directory if it doesn't exist
    if [[ "$DRY_RUN" == false ]]; then
        mkdir -p "$INSTALL_BASE/util"
    fi

    # Copy utility scripts from repo root to /opt/app_rpt/util/
    local util_scripts=("install.sh" "upgrade.sh" "repair.sh" "uninstall.sh" "migrate-lang.sh")

    for util_name in "${util_scripts[@]}"; do
        if [[ -f "$REPO_DIR/$util_name" ]]; then
            log_info "Installing $util_name..."

            local temp_util="/tmp/$util_name.new.$$"
            cp "$REPO_DIR/$util_name" "$temp_util"
            sed -i "s|%%BASEDIR%%|$INSTALL_BASE|g" "$temp_util"

            if [[ "$DRY_RUN" == false ]]; then
                install_atomic "$temp_util" "$INSTALL_BASE/util/$util_name" 755 asterisk:asterisk
            fi

            rm -f "$temp_util"
            ((util_count++))
        else
            log_info "Utility script not found: $util_name"
        fi
    done

    if [[ $util_count -gt 0 ]]; then
        log_success "Installed $util_count utility scripts"
    else
        log_info "[DRY RUN] Would install utility scripts"
    fi

    # Install kerchunkd systemd service
    if [[ "$DRY_RUN" == false ]]; then
        if [[ -f "$REPO_DIR/kerchunkd.service" ]]; then
            log_info "Updating kerchunkd systemd service..."
            cp "$REPO_DIR/kerchunkd.service" /etc/systemd/system/kerchunkd.service
            systemctl daemon-reload
            # Turned on once, with 2.0.15: until then it was often left off for
            # miscounting.  KERCHUNK_ENABLE=0 or disabling it again turns it off.
            local kstate kver
            kstate=$(systemctl is-enabled kerchunkd 2>/dev/null) || true
            kver=$(get_installed_version)
            if [[ "$kstate" == disabled && "$kver" =~ ^[0-9] && "$kver" != 2.0.15 ]] &&
                [[ "$(printf '%s\n' "$kver" 2.0.15 | sort -V | head -1)" == "$kver" ]]; then
                systemctl enable kerchunkd 2>/dev/null && log_info "kerchunkd turned on (KERCHUNK_ENABLE and KERCHUNK_MODE in config.ini set what it does)"
            fi
            # Restart whenever enabled: a daemon stuck crash-looping (or stopped
            # by the start limit) must pick up the new script too
            if systemctl is-enabled --quiet kerchunkd 2>/dev/null; then
                systemctl reset-failed kerchunkd 2>/dev/null || true
                systemctl restart kerchunkd
                log_success "kerchunkd service updated and restarted"
            else
                log_success "kerchunkd service updated (not enabled)"
            fi
        else
            log_info "kerchunkd.service not found in repo — skipping systemd update"
        fi

        if [[ -f "$REPO_DIR/app_rpt__ultra.logrotate" ]]; then
            install -o root -g root -m 644 "$REPO_DIR/app_rpt__ultra.logrotate" /etc/logrotate.d/app_rpt__ultra
            log_success "Log rotation installed: /etc/logrotate.d/app_rpt__ultra"
        fi
    else
        log_info "[DRY RUN] Would update kerchunkd.service, reload systemd and install log rotation"
    fi

    # Install new config.ini
    if [[ "$DRY_RUN" == false ]]; then
        log_info "Installing new config.ini..."
        cp "$temp_config" "$CONFIG_FILE"
        chmod 644 "$CONFIG_FILE"
        chown asterisk:asterisk "$CONFIG_FILE"
        log_success "config.ini updated"
    else
        log_info "[DRY RUN] Would install new config.ini"
    fi

    rm -f "$temp_config"

    # Ensure AST_SOUNDS_RP exists as a real directory and the convenience symlink
    # at INSTALL_BASE/sounds points to it.  The secondary /var/lib path is also symlinked.
    if [[ "$DRY_RUN" == false ]]; then
        mkdir -p "$AST_SOUNDS_RP"/{ids,rpt,tails,wx,weather,letters,digits,custom,_male,_female,_sndfx}
        log_success "Real sounds directory: $AST_SOUNDS_RP"

        # /opt/app_rpt/sounds — must be a symlink to AST_SOUNDS_RP.  A real
        # directory here was migrated by migrate_sounds_layout before this step;
        # never delete it (it holds user IDs, tails and custom messages).
        if [[ -d "$INSTALL_BASE/sounds" ]] && [[ ! -L "$INSTALL_BASE/sounds" ]]; then
            log_error "sounds/ is still a real dir — run migrate-lang.sh; leaving it untouched"
        elif [[ ! -e "$INSTALL_BASE/sounds" ]]; then
            ln -s "$AST_SOUNDS_RP" "$INSTALL_BASE/sounds"
            log_success "Created symlink: $INSTALL_BASE/sounds -> $AST_SOUNDS_RP"
        elif [[ -L "$INSTALL_BASE/sounds" ]] && [[ "$(readlink "$INSTALL_BASE/sounds")" == "$AST_SOUNDS_RP" ]]; then
            log_info "sounds symlink already correct"
        elif [[ -L "$INSTALL_BASE/sounds" ]]; then
            log_warn "$INSTALL_BASE/sounds points to $(readlink "$INSTALL_BASE/sounds"), not $AST_SOUNDS_RP — run repair.sh to fix it"
        fi

        # /var/lib/asterisk/sounds/rp — secondary Asterisk search path
        local lib_rp="/var/lib/asterisk/sounds/rp"
        if [[ -d "/var/lib/asterisk/sounds" ]]; then
            if [[ ! -L "$lib_rp" ]] || [[ "$(readlink "$lib_rp")" != "$AST_SOUNDS_RP" ]]; then
                rm -f "$lib_rp"
                ln -sf "$AST_SOUNDS_RP" "$lib_rp"
                log_success "Symlink: $lib_rp -> $AST_SOUNDS_RP"
            else
                log_info "Secondary sounds symlink already correct"
            fi
        fi
    else
        log_info "[DRY RUN] Would ensure $AST_SOUNDS_RP exists and symlinks are correct"
    fi

    # defaultlanguage in asterisk.conf covers ALL channel types — including the
    # pseudo channels app_rpt creates for sound playback.  chan_dahdi.conf only
    # covers DAHDI trunk channels and is not sufficient on its own.
    local ast_conf="/etc/asterisk/asterisk.conf"
    local dahdi_conf="/etc/asterisk/chan_dahdi.conf"

    if [[ -f "$ast_conf" ]]; then
        if grep -q "^defaultlanguage = rp" "$ast_conf"; then
            log_info "asterisk.conf already has defaultlanguage = rp"
        else
            if [[ "$DRY_RUN" == false ]]; then
                if grep -q "^;*defaultlanguage" "$ast_conf"; then
                    sed -i 's/^;*defaultlanguage\s*=.*/defaultlanguage = rp/' "$ast_conf"
                else
                    sed -i '/^\[options\]/a defaultlanguage = rp' "$ast_conf"
                fi
                log_success "Set defaultlanguage = rp in asterisk.conf"
            else
                log_info "[DRY RUN] Would set defaultlanguage = rp in asterisk.conf"
            fi
        fi
    else
        log_warn "asterisk.conf not found — set defaultlanguage = rp manually"
    fi

    if [[ -f "$dahdi_conf" ]]; then
        if grep -q "^language=rp" "$dahdi_conf"; then
            log_info "chan_dahdi.conf already has language=rp"
        else
            if [[ "$DRY_RUN" == false ]]; then
                if grep -q "^language=" "$dahdi_conf"; then
                    sed -i 's/^language=.*/language=rp/' "$dahdi_conf"
                elif grep -q "^;language=en" "$dahdi_conf"; then
                    sed -i 's/^;language=en/language=rp/' "$dahdi_conf"
                else
                    sed -i '/^\[general\]/a language=rp' "$dahdi_conf"
                fi
                log_success "Set language=rp in chan_dahdi.conf"
            else
                log_info "[DRY RUN] Would set language=rp in chan_dahdi.conf"
            fi
        fi
    else
        log_warn "chan_dahdi.conf not found — skipping"
    fi
}

# ==============================================================================
#    Post-Upgrade Validation
# ==============================================================================

validate_installation() {
    log_step "Validating installation..."

    local errors=0

    # Check all required scripts exist
    log_info "Checking script files..."
    local required_scripts=(
        "common.sh" "asterisk.sh" "cmdparser.sh" "configkeeper.sh"
        "auditkeeper.sh" "authkeeper.sh" "ctkeeper.sh" "ctwriter.sh" "datadumper.sh" "datekeeper.sh"
        "gpio.sh" "idkeeper.sh" "msgreader.sh" "msgwriter.sh"
        "linkkeeper.sh" "restart.sh" "sayip.sh" "speaktext.sh" "statekeeper.sh"
        "system.sh" "tailkeeper.sh" "timekeeper.sh" "weatheralert.sh"
        "weatherkeeper.sh" "wireless.sh" "kerchunkd.sh" "recordkeeper.sh" "mailkeeper.sh" "markkeeper.sh" "accountkeeper.sh" "demoreader.sh" "remotebase.sh"
        "saymsg.sh" "autodialer.sh" "sigreport.sh" "rptop.sh"
    )

    for script in "${required_scripts[@]}"; do
        if [[ ! -f "$INSTALL_BASE/bin/$script" ]]; then
            log_error "Missing: $INSTALL_BASE/bin/$script"
            ((errors++))
        elif [[ ! -x "$INSTALL_BASE/bin/$script" ]]; then
            log_error "Not executable: $INSTALL_BASE/bin/$script"
            ((errors++))
        fi
    done

    # Test common.sh can be sourced
    log_info "Testing common.sh..."
    if ! sudo -u asterisk bash -c "source '$INSTALL_BASE/bin/common.sh'" 2>/dev/null; then
        log_error "common.sh failed to source"
        ((errors++))
    fi

    # Test config.ini is valid
    log_info "Validating config.ini..."
    if ! sudo -u asterisk bash -c "source '$CONFIG_FILE'" 2>/dev/null; then
        log_error "config.ini contains errors"
        ((errors++))
    fi

    # Check required config variables
    log_info "Checking config variables..."
    set +u
    source "$CONFIG_FILE"
    local required_vars=(
        "MYNODE" "BASEDIR" "BINDIR" "SOUNDS" "RPTCONF"
        "landevice" "vpndevice"
    )

    for var in "${required_vars[@]}"; do
        if [[ -z "${!var:-}" ]]; then
            log_error "Missing config variable: $var"
            ((errors++))
        fi
    done

    # wlandevice is optional (may be empty on non-Pi systems)
    if [[ ! -v wlandevice ]]; then
        log_error "Missing config variable: wlandevice (must be defined, but can be empty)"
        ((errors++))
    fi
    set -u

    # Check Asterisk config
    if command -v asterisk &>/dev/null; then
        log_info "Testing Asterisk configuration..."
        if ! asterisk -rx "core show version" &>/dev/null; then
            log_warn "Asterisk not running or not responding (not critical)"
        fi
    fi

    if [[ $errors -gt 0 ]]; then
        log_error "Validation failed with $errors error(s)"
        return 1
    fi

    log_success "All validation checks passed"
    return 0
}

# ==============================================================================
#    Version File Update
# ==============================================================================

update_version_file() {
    log_step "Updating version information..."

    if [[ "$DRY_RUN" == false ]]; then
        echo "$(get_repo_version)" > "$VERSION_FILE"
        chown asterisk:asterisk "$VERSION_FILE"
        log_success "Version set to $(get_repo_version)"
    else
        log_info "[DRY RUN] Would set version to $(get_repo_version)"
    fi
}

# ==============================================================================
#    Fix Ownership and Permissions
# ==============================================================================

fix_permissions() {
    log_step "Verifying ownership and permissions..."

    if [[ "$DRY_RUN" == false ]]; then
        # Ensure all of /opt/app_rpt is owned by asterisk:asterisk
        chown -R asterisk:asterisk "$INSTALL_BASE"
        log_info "Set ownership on $INSTALL_BASE"

        # Ensure critical Asterisk directories have correct ownership
        local asterisk_dirs=(
            "/usr/share/asterisk"
            "/var/lib/asterisk"
            "/var/log/asterisk"
            "/var/spool/asterisk"
            "/var/run/asterisk"
        )

        for dir in "${asterisk_dirs[@]}"; do
            if [[ -d "$dir" ]]; then
                chown -R asterisk:asterisk "$dir"
            fi
        done

        # Ensure log directory exists and migrate from old /var/log location
        mkdir -p /opt/app_rpt/log
        chown asterisk:asterisk /opt/app_rpt/log
        chmod 775 /opt/app_rpt/log
        for _log in app_rpt.log kerchunk_stats.log state_history.log; do
            if [[ -f /var/log/$_log ]] && [[ ! -f /opt/app_rpt/log/$_log ]]; then
                mv /var/log/$_log /opt/app_rpt/log/$_log
            fi
            if [[ -f /opt/app_rpt/log/$_log ]]; then
                chown asterisk:asterisk /opt/app_rpt/log/$_log
                chmod 664 /opt/app_rpt/log/$_log
            fi
        done

        log_success "Ownership and permissions verified"
    else
        log_info "[DRY RUN] Would verify ownership and permissions"
    fi
}

# ==============================================================================
#    Rollback Function
# ==============================================================================

rollback_upgrade() {
    local backup_dir="$1"

    log_error "Upgrade failed, rolling back..."

    if [[ ! -d "$backup_dir" ]]; then
        log_error "Backup directory not found: $backup_dir"
        log_error "Cannot rollback automatically"
        return 1
    fi

    log_info "Restoring from backup: $backup_dir"

    # Restore config.ini
    if [[ -f "$backup_dir/config.ini.bkp" ]]; then
        cp "$backup_dir/config.ini.bkp" "$CONFIG_FILE"
        log_info "✓ Restored config.ini"
    fi

    # Restore rpt.conf (config.ini names courtesy tones by their slot in it)
    if [[ -f "$backup_dir/rpt.conf.bkp" ]]; then
        cat "$backup_dir/rpt.conf.bkp" > /etc/asterisk/rpt.conf
        log_info "✓ Restored rpt.conf"
    fi

    # Restore bin scripts
    if [[ -d "$backup_dir/bin" ]]; then
        rm -rf "$INSTALL_BASE/bin/"*
        cp -a "$backup_dir/bin/"* "$INSTALL_BASE/bin/"
        log_info "✓ Restored bin scripts"
    fi

    # Restore lib files
    if [[ -d "$backup_dir/lib" ]]; then
        cp -a "$backup_dir/lib/"* "$INSTALL_BASE/lib/"
        log_info "✓ Restored lib files"
    fi

    # Restore VERSION
    if [[ -f "$backup_dir/VERSION.old" ]]; then
        cp "$backup_dir/VERSION.old" "$VERSION_FILE"
        log_info "✓ Restored version file"
    fi

    log_info "Rollback complete"
    log_info "System restored to pre-upgrade state"

    return 0
}

# ==============================================================================
#    Upgrade Summary
# ==============================================================================

show_upgrade_summary() {
    local current_version="$1"
    local new_version="$2"

    echo ""
    echo "========================================"
    echo "  app_rpt__ultra Upgrade Summary"
    echo "========================================"
    echo ""
    echo "Current version: $current_version"
    echo "New version:     $new_version"
    echo ""
    echo "What's new: see CHANGELOG.md, section [$new_version]"
    echo ""
    echo "This upgrade will:"
    echo "  1. Back up the current installation"
    echo "  2. Move a pre-rp sounds directory into sounds/rp (only if needed)"
    echo "  3. Migrate config.ini, and on a hub every backups/<node>/config.ini (settings kept)"
    echo "  4. Install scripts, utilities, the kerchunkd service and log rotation"
    echo "  5. Sync release sound files (ids/, tails/ and custom/ are not touched)"
    echo "  6. Validate, fix ownership and set the version to $new_version"
    echo "  7. Stage this release in $INSTALL_BASE/src for child nodes"
    echo ""
    echo "Backup location: $BACKUP_BASE/upgrade_backup_*"
    echo ""
}

# ==============================================================================
#    Command Line Parsing
# ==============================================================================

# Parse command line options
DRY_RUN=false
FORCE_UPGRADE=false
SKIP_BACKUP=false
AUTO_YES=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --dry-run) DRY_RUN=true; shift ;;
        --force) FORCE_UPGRADE=true; shift ;;
        --no-backup) SKIP_BACKUP=true; shift ;;
        --auto-yes) AUTO_YES=true; shift ;;
        --help) show_help; exit 0 ;;
        *) echo "Unknown option: $1"; show_help; exit 1 ;;
    esac
done

# ==============================================================================
#    Main Execution
# ==============================================================================

main() {
    local current_version
    local repo_version
    local backup_dir=""

    # Banner
    echo ""
    echo "╔═══════════════════════════════════════╗"
    echo "║  app_rpt__ultra Upgrade Tool          ║"
    printf "║  Version %-29s║\n" "$(get_repo_version)"
    echo "╚═══════════════════════════════════════╝"
    echo ""

    # Pre-flight
    check_prerequisites
    current_version=$(get_installed_version)
    repo_version=$(get_repo_version)
    check_version

    # Show summary
    if [[ "$DRY_RUN" == true ]]; then
        log_warn "DRY RUN MODE - No changes will be made"
        echo ""
    fi

    show_upgrade_summary "$current_version" "$repo_version"

    # Confirm with user
    if [[ "$AUTO_YES" == false ]] && [[ "$DRY_RUN" == false ]]; then
        read -p "Proceed with upgrade? [y/N] " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log_info "Upgrade cancelled by user"
            exit 0
        fi
    fi

    echo ""

    # Execute upgrade steps
    set +e  # Don't exit on error, handle it ourselves

    # Step 1: Backup
    backup_dir=$(create_backup)
    if [[ $? -ne 0 ]] && [[ "$SKIP_BACKUP" == false ]]; then
        log_error "Backup failed"
        exit 2
    fi
    echo ""

    # Step 1.5: Move a pre-rp sounds directory into sounds/rp (before anything
    # else creates directories under the old paths)
    if ! migrate_sounds_layout; then
        log_error "Sound layout migration failed — nothing else was changed"
        exit 3
    fi
    echo ""

    # Step 1.7: Sort the courtesy tones, and move the settings that name them
    # while config.ini still has the old numbers throughout
    migrate_courtesy_tones
    migrate_outside_links
    migrate_kerchunk_threshold
    echo ""

    # Step 2: Migrate config
    local new_config
    new_config=$(migrate_config)
    if [[ $? -ne 0 ]]; then
        log_error "Config migration failed"
        exit 3
    fi
    echo ""

    # Step 2.5: Bring the hub's copies of child configs to the same format
    migrate_hub_backup_configs "$backup_dir"
    echo ""

    # Step 3: Ensure directory structure
    ensure_directories

    # Step 3.5: Update library files
    update_lib_files

    # Step 4: Install scripts
    install_scripts "$new_config"
    if [[ $? -ne 0 ]]; then
        log_error "Script installation failed"
        [[ -n "$backup_dir" ]] && rollback_upgrade "$backup_dir"
        exit 4
    fi

    # Step 4.2: Recording format, recordings page and its cron job
    migrate_archive_format
    install_recordings_page
    [[ "$DRY_RUN" == true ]] || install_account_page
    [[ "$DRY_RUN" == true ]] || install_allmon3_check
    install_new_features
    # Reloads above put app_rpt's control state back to 0; restore the mode's
    if [[ "$DRY_RUN" == false ]] && asterisk -rx "core show version" &>/dev/null; then
        sudo -u asterisk "$INSTALL_BASE/bin/statekeeper.sh" reassert &>/dev/null &&
            log_info "Operating mode reasserted: $(cat "$INSTALL_BASE/lib/last_state_"* 2>/dev/null | head -1 || echo standard)" ||
            log_warn "statekeeper.sh reassert failed; the control state stays 0 until the next mode change"
    fi
    echo ""

    # Step 4.5: Sync sound files from repo (skips user dirs: ids/ tails/ custom/)
    if [[ "$DRY_RUN" == false ]]; then
        local sounds_src="$REPO_DIR/app_rpt/sounds"
        if [[ -d "$sounds_src" ]]; then
            log_info "Syncing sound files to $AST_SOUNDS_RP ..."
            for subdir in rpt _male _female _sndfx letters digits wx weather; do
                if [[ -d "$sounds_src/$subdir" ]]; then
                    cp -r "$sounds_src/$subdir/." "$AST_SOUNDS_RP/$subdir/"
                fi
            done
            # The repo's rpt/current_time and rpt/current_date are empty
            # placeholders; rebuild them now rather than leave *81, *82 and the
            # date announcement silent until the next minute or midnight.
            sudo -u asterisk "$INSTALL_BASE/bin/timekeeper.sh" &>/dev/null || true
            sudo -u asterisk "$INSTALL_BASE/bin/datekeeper.sh" &>/dev/null ||
                log_warn "datekeeper.sh failed; the date announcement is silent until midnight"
            # Mailbox messages 0-8 of 2.0.22 and earlier are 1-9 now
            if built=$(sudo -u asterisk "$INSTALL_BASE/bin/mailkeeper.sh" renumber 2>/dev/null); then
                [[ -z "$built" ]] || log_info "$built"
            else
                log_warn "mailkeeper.sh renumber failed; the mailbox messages keep their old numbers"
            fi
            # Canned mailbox and demonstration messages, only into empty slots
            if built=$(sudo -u asterisk "$INSTALL_BASE/bin/msgwriter.sh" defaults 2>/dev/null); then
                log_info "${built}"
            else
                log_warn "msgwriter.sh defaults failed; empty mailbox and demonstration slots stay empty"
            fi
            log_success "Sound files synced"
        fi
    else
        log_info "[DRY RUN] Would sync sound files from repo to $AST_SOUNDS_RP"
    fi
    echo ""

    # Step 4: Validate (skip in dry-run)
    if [[ "$DRY_RUN" == false ]]; then
        if ! validate_installation; then
            log_error "Validation failed"
            rollback_upgrade "$backup_dir"
            exit 5
        fi
        echo ""
    fi

    # Step 5: Fix ownership and permissions
    fix_permissions
    echo ""

    # Step 6: Update version
    update_version_file
    echo ""

    # Step 7: Stage this release for child nodes' auto-upgrade
    stage_release
    echo ""

    set -e

    # Success!
    echo "╔═══════════════════════════════════════╗"
    echo "║  ✓ Upgrade Complete!                  ║"
    echo "╚═══════════════════════════════════════╝"
    echo ""
    log_success "Upgraded from v$current_version to v$repo_version"
    if [[ -n "$backup_dir" ]]; then
        log_info "Backup saved to: $backup_dir"
    fi
    echo ""
    log_info "Next steps:"
    echo "  1. Review /opt/app_rpt/log/app_rpt.log for any errors"
    echo "  2. Test critical functions (IDs, messages, etc.)"
    echo "  3. Monitor system for 24 hours"
    if [[ -n "$backup_dir" ]]; then
        echo "  4. If issues occur, restore from: $backup_dir"
    fi
    echo ""

    if [[ "$DRY_RUN" == true ]]; then
        echo ""
        log_warn "DRY RUN MODE - No actual changes were made"
        echo ""
    fi
}

# Execute main
main "$@"
