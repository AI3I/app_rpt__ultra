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
#    install.sh - Installer for app_rpt__ultra
# ==============================================================================
#
#    Usage: sudo ./install.sh [OPTIONS]
#
#    Options:
#        -d, --dest DIR      Installation directory (default: /opt/app_rpt)
#        -n, --node NODE     AllStarLink node number
#        -c, --call CALL     Callsign
#        -z, --zone ZONE     NWS weather zone (e.g., PAC001)
#        -y, --yes           Non-interactive mode (skip confirmations)
#        -h, --help          Show this help message
#
#    Examples:
#        sudo ./install.sh
#        sudo ./install.sh -n 1999 -c W1AW
#        sudo ./install.sh -d /usr/local/app_rpt -n 1999 -c W1AW -z PAC001
#

# ------------------------------------------------------------------------------
#    Configuration
# ------------------------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE_APP_RPT="$SCRIPT_DIR/app_rpt"
SOURCE_ASTERISK="$SCRIPT_DIR/asterisk"

# Canonical Asterisk sounds directory for the "rp" language — this is a real
# directory we own; /opt/app_rpt/sounds symlinks here so scripts still work.
AST_SOUNDS_RP="/usr/share/asterisk/sounds/rp"

# Defaults
DEST_DIR="/opt/app_rpt"
OWNER_USER="asterisk"
OWNER_GROUP="asterisk"
NODE_NUMBER=""
CALLSIGN=""
NWS_ZONE=""
WU_APIKEY=""
WU_STATION=""
LAN_DEVICE=""
WLAN_DEVICE=""
VPN_DEVICE=""
NON_INTERACTIVE=false

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# ------------------------------------------------------------------------------
#    Output Functions
# ------------------------------------------------------------------------------

print_banner() {
    echo -e "${BLUE}"
    cat << 'EOF'
================================================================================

                                 _                  _ _             
  __ _ _ __  _ __     _ __ _ __ | |_          _   _| | |_ _ __ __ _ 
 / _` | '_ \| '_ \   | '__| '_ \| __|        | | | | | __| '__/ _` |
| (_| | |_) | |_) |  | |  | |_) | |_         | |_| | | |_| | | (_| |
 \__,_| .__/| .__/___|_|  | .__/ \__|____ ____\__,_|_|\__|_|  \__,_|
      |_|   |_| |_____|   |_|      |_____|_____|                    

    The Ultimate Controller Experience for Asterisk AllStarLink
================================================================================
EOF
    echo -e "${NC}"
}

print_success() { echo -e "${GREEN}[OK]${NC} $*"; }
print_warning() { echo -e "${YELLOW}[WARN]${NC} $*"; }
print_error() { echo -e "${RED}[ERROR]${NC} $*" >&2; }
print_info() { echo -e "${BLUE}[INFO]${NC} $*"; }
print_step() { echo -e "\n${CYAN}==> $*${NC}"; }

usage() {
    sed -n '24,37p' "$0" | sed 's/^#//'
    exit 0
}

# ------------------------------------------------------------------------------
#    Validation Functions
# ------------------------------------------------------------------------------

check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "This script must be run as root (use sudo)"
        exit 1
    fi
}

check_asl3() {
    if ! command -v asterisk &>/dev/null; then
        print_error "Asterisk not found. Is AllStarLink 3 installed?"
        exit 1
    fi
    print_success "Asterisk found"
}

validate_node() {
    local node="$1"
    if [[ ! "$node" =~ ^[0-9]+$ ]]; then
        print_error "Invalid node number: $node (must be numeric)"
        return 1
    fi
    if [[ ${#node} -lt 4 || ${#node} -gt 6 ]]; then
        print_error "Invalid node number: $node (must be 4-6 digits)"
        return 1
    fi
    return 0
}

validate_callsign() {
    local call="$1"
    # Basic callsign validation (letters and numbers, 3-7 chars)
    if [[ ! "$call" =~ ^[A-Za-z0-9]{3,7}$ ]]; then
        print_error "Invalid callsign: $call"
        return 1
    fi
    return 0
}

validate_nws_zone() {
    local zone="$1"
    # NWS zone format: 3 letters + 3 digits (e.g., PAC001)
    if [[ ! "$zone" =~ ^[A-Za-z]{3}[0-9]{3}$ ]]; then
        print_error "Invalid NWS zone: $zone (format: XXX000, e.g., PAC001)"
        return 1
    fi
    return 0
}

# ------------------------------------------------------------------------------
#    Platform Detection
# ------------------------------------------------------------------------------

detect_platform() {
    # Detect AllStarLink appliance type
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

# ------------------------------------------------------------------------------
#    Network Interface Detection
# ------------------------------------------------------------------------------

detect_network_interfaces() {
    local platform
    platform=$(detect_platform)

    # Detect LAN interface (first non-loopback, non-wireless, non-virtual interface)
    LAN_DEVICE=$(ip -o link show | awk -F': ' '{print $2}' | grep -v '^lo$' | \
        grep -v '^wlan' | grep -v '^wl' | grep -v '^tun' | grep -v '^tap' | \
        grep -v '^docker' | grep -v '^br-' | grep -v '^veth' | head -1 || true)
    LAN_DEVICE="${LAN_DEVICE:-eth0}"

    # Detect WLAN interface (platform-aware)
    WLAN_DEVICE=$(iw dev 2>/dev/null | awk '/Interface/{print $2}' | head -1 || true)
    if [[ -z "$WLAN_DEVICE" ]]; then
        WLAN_DEVICE=$(ip -o link show | awk -F': ' '{print $2}' | grep -E '^wlan|^wl' | head -1 || true)
    fi

    # Only default to wlan0 on Pi platform (which always has wireless)
    if [[ -z "$WLAN_DEVICE" ]]; then
        if [[ "$platform" == "pi" ]]; then
            WLAN_DEVICE="wlan0"
        else
            WLAN_DEVICE=""
        fi
    fi

    # Detect VPN interface (first tun/tap interface, empty if none found)
    VPN_DEVICE=$(ip -o link show | awk -F': ' '{print $2}' | grep -E '^tun|^tap' | head -1 || true)
    # Don't default to tun0 if no VPN interface exists
    VPN_DEVICE="${VPN_DEVICE:-}"
}

# ------------------------------------------------------------------------------
#    Interactive Prompts
# ------------------------------------------------------------------------------

prompt_value() {
    local prompt="$1"
    local default="${2:-}"
    local value=""

    if [[ -n "$default" ]]; then
        read -rp "$prompt [$default]: " value
        echo "${value:-$default}"
    else
        read -rp "$prompt: " value
        echo "$value"
    fi
}

prompt_required() {
    local prompt="$1"
    local validator="${2:-}"
    local value=""

    while true; do
        read -rp "$prompt: " value
        if [[ -z "$value" ]]; then
            print_error "This field is required"
            continue
        fi
        if [[ -n "$validator" ]] && ! $validator "$value"; then
            continue
        fi
        echo "$value"
        return
    done
}

prompt_optional() {
    local prompt="$1"
    local default="${2:-}"
    local validator="${3:-}"
    local value=""

    if [[ -n "$default" ]]; then
        read -rp "$prompt [$default]: " value
        value="${value:-$default}"
    else
        read -rp "$prompt (press Enter to skip): " value
    fi

    if [[ -n "$value" && -n "$validator" ]]; then
        if ! $validator "$value"; then
            echo ""
            return
        fi
    fi
    echo "$value"
}

prompt_yes_no() {
    local prompt="$1"
    local default="${2:-n}"
    local response

    if [[ "$default" == "y" ]]; then
        read -rp "$prompt [Y/n]: " response
        [[ -z "$response" || "$response" =~ ^[Yy] ]]
    else
        read -rp "$prompt [y/N]: " response
        [[ "$response" =~ ^[Yy] ]]
    fi
}

gather_configuration() {
    print_step "Configuration"
    echo ""
    echo "Please provide the following information for your installation."
    echo "Required fields are marked with *"
    echo ""

    # Node number (required)
    if [[ -z "$NODE_NUMBER" ]]; then
        NODE_NUMBER=$(prompt_required "* AllStarLink Node Number" validate_node)
    fi

    # Callsign (required)
    if [[ -z "$CALLSIGN" ]]; then
        CALLSIGN=$(prompt_required "* Callsign" validate_callsign)
    fi
    CALLSIGN="${CALLSIGN^^}"  # Convert to uppercase

    # NWS Zone (optional but recommended)
    if [[ -z "$NWS_ZONE" ]]; then
        echo ""
        echo "NWS Zone is used for weather alerts. Find yours at:"
        echo "  https://www.weather.gov/gis/publiczones"
        NWS_ZONE=$(prompt_optional "  NWS Zone (e.g., PAC001)" "" validate_nws_zone)
    fi

    # Weather Underground (optional)
    echo ""
    if prompt_yes_no "Configure Weather Underground for weather reporting?"; then
        echo "  Get your API key at: https://www.wunderground.com/member/api-keys"
        WU_APIKEY=$(prompt_optional "  Weather Underground API Key")
        if [[ -n "$WU_APIKEY" ]]; then
            WU_STATION=$(prompt_optional "  Weather Underground Station ID")
        fi
    fi

    # Installation directory
    echo ""
    DEST_DIR=$(prompt_value "Installation directory" "$DEST_DIR")
}

confirm_configuration() {
    echo ""
    print_step "Configuration Summary"
    echo ""
    echo "  Installation directory: $DEST_DIR"
    echo "  Node number:            $NODE_NUMBER"
    echo "  Callsign:               $CALLSIGN"
    echo "  NWS Zone:               ${NWS_ZONE:-<not configured>}"
    echo "  Weather Underground:    $([[ -n "$WU_APIKEY" ]] && echo "configured" || echo "<not configured>")"
    echo "  Network interfaces:     LAN=$LAN_DEVICE, WLAN=$WLAN_DEVICE, VPN=$VPN_DEVICE"
    echo ""

    if [[ "$NON_INTERACTIVE" != true ]]; then
        if ! prompt_yes_no "Proceed with installation?"; then
            print_info "Installation cancelled"
            exit 0
        fi
    fi
}

# ------------------------------------------------------------------------------
#    Installation Functions
# ------------------------------------------------------------------------------

install_dependencies() {
    print_step "Installing Dependencies"

    # command:package
    local required=(crontab:cron jq:jq rsync:rsync curl:curl python3:python3)
    local optional=(
        "atest:direwolf:the recordings page won't show packets"
        "qrencode:qrencode:authkeeper.sh won't show QR codes"
        "iwconfig:wireless-tools:the wireless readback won't work"
    )
    local entry cmd package without missing=()

    for entry in "${required[@]}"; do
        command -v "${entry%%:*}" &>/dev/null || missing+=("${entry#*:}")
    done

    if ! command -v apt-get &>/dev/null; then
        [[ ${#missing[@]} -eq 0 ]] ||
            print_warning "Please install these manually for your distribution: ${missing[*]}"
        return 0
    fi

    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq || print_warning "apt-get update failed; trying with the package lists already here"
    if [[ ${#missing[@]} -gt 0 ]]; then
        print_info "Installing ${missing[*]}..."
        if ! apt-get install -y -qq "${missing[@]}"; then
            print_error "Could not install ${missing[*]}, which app_rpt__ultra needs"
            exit 1
        fi
        systemctl enable --now cron 2>/dev/null || true
    fi
    print_success "Required packages present"

    # The direwolf package leaves its service disabled; only its atest is used
    for entry in "${optional[@]}"; do
        IFS=: read -r cmd package without <<<"$entry"
        command -v "$cmd" &>/dev/null && continue
        if apt-get install -y -qq --no-install-recommends "$package"; then
            print_success "$package installed"
        else
            print_warning "Could not install $package; $without"
        fi
    done
}

configure_asterisk_user() {
    print_step "Configuring Asterisk User"

    # Check if asterisk user exists
    if ! id "$OWNER_USER" &>/dev/null; then
        print_error "User '$OWNER_USER' does not exist"
        print_info "AllStarLink 3 should have created this user"
        exit 1
    fi

    # Add asterisk to required groups
    local groups_to_add="sudo,dialout,audio,plugdev"
    print_info "Adding $OWNER_USER to groups: $groups_to_add"
    usermod -aG "$groups_to_add" "$OWNER_USER" || true

    # Set bash shell
    if [[ $(getent passwd "$OWNER_USER" | cut -d: -f7) != "/bin/bash" ]]; then
        print_info "Setting bash shell for $OWNER_USER"
        usermod -s /bin/bash "$OWNER_USER"
    fi

    print_success "Asterisk user configured"
}

configure_sudoers() {
    print_step "Configuring Sudo Access"

    local sudoers_file="/etc/sudoers.d/app_rpt_ultra"

    if [[ -f "$sudoers_file" ]]; then
        print_success "Sudoers configuration already exists"
        return
    fi

    print_info "Creating sudoers configuration..."
    cat > "$sudoers_file" << 'EOF'
# app_rpt__ultra - Allow asterisk user to run commands without password
asterisk ALL=(ALL:ALL) NOPASSWD: ALL
EOF
    chmod 440 "$sudoers_file"

    # Validate sudoers file
    if visudo -c -f "$sudoers_file" &>/dev/null; then
        print_success "Sudoers configured"
    else
        print_error "Invalid sudoers configuration"
        rm -f "$sudoers_file"
        exit 1
    fi
}

create_directories() {
    print_step "Creating Directory Structure"

    mkdir -p "$DEST_DIR"/{bin,lib,lib/say,util,backups}
    mkdir -p /opt/asterisk
    mkdir -p /etc/asterisk/custom

    # An existing pre-rp install keeps user IDs, tails and custom messages in a
    # real sounds/ dir, sometimes with /usr/share/asterisk/sounds symlinked to it.
    # Migrate it (nothing is deleted) before creating anything under those paths.
    if [[ -d "$DEST_DIR/sounds" ]] && [[ ! -L "$DEST_DIR/sounds" ]]; then
        print_info "Existing real sounds/ dir found — migrating it to $AST_SOUNDS_RP"
        if ! bash "$SCRIPT_DIR/migrate-lang.sh" "$DEST_DIR"; then
            print_error "migrate-lang.sh failed; $DEST_DIR/sounds left untouched"
            exit 1
        fi
    fi

    # Real sounds directory lives in Asterisk's own hierarchy under language "rp".
    # /opt/app_rpt/sounds is a symlink here so all scripts work unchanged.
    mkdir -p "$AST_SOUNDS_RP"/{ids,rpt,tails,wx,weather,letters,digits,custom}
    mkdir -p "$AST_SOUNDS_RP"/{_male,_female,_sndfx}

    if [[ ! -e "$DEST_DIR/sounds" ]]; then
        ln -s "$AST_SOUNDS_RP" "$DEST_DIR/sounds"
        print_success "Created symlink: $DEST_DIR/sounds -> $AST_SOUNDS_RP"
    fi

    print_success "Directories created"
}

# /opt/app_rpt/VERSION is what upgrade.sh and child auto-upgrade compare
# (configkeeper.sh skips auto-upgrade while it is missing).
record_version() {
    if [[ -f "$SCRIPT_DIR/VERSION" ]]; then
        cp "$SCRIPT_DIR/VERSION" "$DEST_DIR/VERSION"
        chown asterisk:asterisk "$DEST_DIR/VERSION"
        print_success "Installed version $(cat "$DEST_DIR/VERSION")"
    else
        print_warning "No VERSION file in $SCRIPT_DIR — auto-upgrade will not work for this node"
    fi
}

# Keep a copy of this release in $DEST_DIR/src.  Child nodes with AUTOUPGRADE=1
# pull it from their hub (configkeeper.sh) and run src/upgrade.sh, which needs
# the full tree (app_rpt/, VERSION, ...), not just the util/ scripts.
stage_release() {
    local src_dir="$DEST_DIR/src"
    if [[ "$(readlink -f "$SCRIPT_DIR")" == "$(readlink -f "$src_dir")" ]]; then
        return 0
    fi
    if ! command -v rsync &>/dev/null; then
        print_info "rsync not installed — not staging $src_dir (child auto-upgrade needs it)"
        return 0
    fi
    print_info "Staging release in $src_dir for child node auto-upgrade"
    mkdir -p "$src_dir"
    if rsync -a --delete --exclude=.git "$SCRIPT_DIR/" "$src_dir/"; then
        chown -R asterisk:asterisk "$src_dir"
    else
        print_info "Could not stage $src_dir — child auto-upgrade from this hub will be skipped"
    fi
}

setup_sound_symlinks() {
    print_step "Setting Up Sound Symlinks"

    # /usr/share/asterisk/sounds/rp is the real directory (created in create_directories).
    # /var/lib/asterisk/sounds/rp is a secondary Asterisk search path — symlink it there.
    # /opt/app_rpt/sounds symlink is handled in create_directories.

    local lib_rp="/var/lib/asterisk/sounds/rp"
    local lib_parent="/var/lib/asterisk/sounds"

    if [[ ! -d "$lib_parent" ]]; then
        print_info "Skipping /var/lib symlink (parent absent)"
        return
    fi

    if [[ -L "$lib_rp" ]] && [[ "$(readlink "$lib_rp")" == "$AST_SOUNDS_RP" ]]; then
        print_info "Symlink already correct: $lib_rp -> $AST_SOUNDS_RP"
    else
        rm -f "$lib_rp"
        ln -s "$AST_SOUNDS_RP" "$lib_rp"
        print_success "Created symlink: $lib_rp -> $AST_SOUNDS_RP"
    fi
}

setup_channel_language() {
    print_step "Configuring Asterisk Language"

    # defaultlanguage in asterisk.conf covers ALL channel types (including the
    # pseudo channels app_rpt creates internally for sound playback).
    # language= in chan_dahdi.conf only covers DAHDI trunk channels, so it is
    # not sufficient on its own.
    local ast_conf="/etc/asterisk/asterisk.conf"
    local dahdi_conf="/etc/asterisk/chan_dahdi.conf"

    # asterisk.conf — primary fix
    if [[ -f "$ast_conf" ]]; then
        if grep -q "^defaultlanguage = rp" "$ast_conf"; then
            print_info "asterisk.conf already has defaultlanguage = rp"
        elif grep -q "^;*defaultlanguage" "$ast_conf"; then
            sed -i 's/^;*defaultlanguage\s*=.*/defaultlanguage = rp/' "$ast_conf"
            print_success "Set defaultlanguage = rp in asterisk.conf"
        else
            sed -i '/^\[options\]/a defaultlanguage = rp' "$ast_conf"
            print_success "Added defaultlanguage = rp to asterisk.conf [options]"
        fi
    else
        print_warning "asterisk.conf not found — set defaultlanguage = rp manually"
    fi

    # chan_dahdi.conf — belt-and-suspenders for DAHDI trunk channels
    if [[ -f "$dahdi_conf" ]]; then
        if grep -q "^language=rp" "$dahdi_conf"; then
            print_info "chan_dahdi.conf already has language=rp"
        elif grep -q "^language=" "$dahdi_conf"; then
            sed -i 's/^language=.*/language=rp/' "$dahdi_conf"
            print_success "Set language=rp in chan_dahdi.conf"
        elif grep -q "^;language=en" "$dahdi_conf"; then
            sed -i 's/^;language=en/language=rp/' "$dahdi_conf"
            print_success "Set language=rp in chan_dahdi.conf"
        else
            sed -i '/^\[general\]/a language=rp' "$dahdi_conf"
            print_success "Added language=rp to chan_dahdi.conf [general]"
        fi
    fi
}

install_scripts() {
    print_step "Installing Scripts"

    cp -r "$SOURCE_APP_RPT/bin/"* "$DEST_DIR/bin/"

    # Replace %%BASEDIR%% placeholder
    find "$DEST_DIR/bin" -name "*.sh" -type f -exec \
        sed -i "s|%%BASEDIR%%|$DEST_DIR|g" {} \;

    chmod +x "$DEST_DIR/bin/"*.sh

    # Control operator commands from a root shell
    [[ -e /usr/local/bin/rptop ]] || { mkdir -p /usr/local/bin && ln -sfn "$DEST_DIR/bin/rptop.sh" /usr/local/bin/rptop; }

    # Install kerchunkd systemd service
    if [[ -f "$SCRIPT_DIR/kerchunkd.service" ]]; then
        cp "$SCRIPT_DIR/kerchunkd.service" /etc/systemd/system/kerchunkd.service
        systemctl daemon-reload
        systemctl enable kerchunkd 2>/dev/null || true
        systemctl start kerchunkd 2>/dev/null || true
        print_success "kerchunkd service installed and started"
    else
        print_warning "kerchunkd.service not found in repo — skipping systemd install"
    fi

    if [[ -f "$SCRIPT_DIR/app_rpt__ultra.logrotate" ]]; then
        install -o root -g root -m 644 "$SCRIPT_DIR/app_rpt__ultra.logrotate" /etc/logrotate.d/app_rpt__ultra
        print_success "Log rotation installed: /etc/logrotate.d/app_rpt__ultra"
    fi

    print_success "Scripts installed"
}

install_utils() {
    print_step "Installing Utility Scripts"

    # Copy utility scripts from repo root to /opt/app_rpt/util/
    local util_scripts=("install.sh" "upgrade.sh" "repair.sh" "uninstall.sh" "migrate-lang.sh")

    for script in "${util_scripts[@]}"; do
        if [[ -f "$SCRIPT_DIR/$script" ]]; then
            cp "$SCRIPT_DIR/$script" "$DEST_DIR/util/"
        else
            print_warning "Utility script not found: $script"
        fi
    done

    # Replace %%BASEDIR%% placeholder in util scripts (if any)
    find "$DEST_DIR/util" -name "*.sh" -type f -exec \
        sed -i "s|%%BASEDIR%%|$DEST_DIR|g" {} \;

    chmod +x "$DEST_DIR/util/"*.sh
    print_success "Utility scripts installed (install.sh, upgrade.sh, repair.sh, uninstall.sh)"
}

install_sounds() {
    print_step "Installing Sound Files"

    if [[ -d "$SOURCE_APP_RPT/sounds" ]]; then
        cp -r "$SOURCE_APP_RPT/sounds/"* "$DEST_DIR/sounds/" 2>/dev/null || true
        print_success "Sound files installed"
    else
        print_warning "No sound files found in source directory"
    fi
}

install_lib_files() {
    print_step "Installing Library Files"

    if [[ -d "$SOURCE_APP_RPT/lib" ]]; then
        # A reinstall keeps what the operator has edited
        local f kept=()
        for f in autodialers.txt mailboxes.txt emergency_autodialers.txt exemptions.txt states; do
            if [[ -e "$DEST_DIR/lib/$f" ]]; then kept+=(--exclude="/$f"); fi
        done
        rsync -a "${kept[@]}" "$SOURCE_APP_RPT/lib/" "$DEST_DIR/lib/"
        print_success "Library files installed"
    fi
}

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

install_config() {
    print_step "Installing Configuration"

    local config_file="$DEST_DIR/config.ini"
    local config_example="$SOURCE_APP_RPT/config.ini.example"

    if [[ -f "$config_file" ]]; then
        print_warning "config.ini exists, backing up..."
        cp "$config_file" "${config_file}.bkp.$(date +%Y%m%d%H%M%S)"
    fi

    cp "$config_example" "$config_file"

    # Update paths
    sed -i "s|/opt/app_rpt|$DEST_DIR|g" "$config_file"

    # Update node number
    sed -i "s|MYNODE=%MYNODE%|MYNODE=$NODE_NUMBER|g" "$config_file"
    sed -i -E "s|^MYNODE=[^[:space:]]*|MYNODE=$NODE_NUMBER|" "$config_file"

    # Update NWS zone
    if [[ -n "$NWS_ZONE" ]]; then
        sed -i "s|NWSZONE=XXX000|NWSZONE=$NWS_ZONE|g" "$config_file"
    fi

    # Update Weather Underground settings
    if [[ -n "$WU_APIKEY" ]]; then
        sed -i "s|WUAPIKEY=empty|WUAPIKEY=$WU_APIKEY|g" "$config_file"
    fi
    if [[ -n "$WU_STATION" ]]; then
        sed -i "s|WUSTATION=empty|WUSTATION=$WU_STATION|g" "$config_file"
    fi

    # Update network interface settings
    if [[ -n "$LAN_DEVICE" ]]; then
        sed -i "s|landevice=eth0|landevice=$LAN_DEVICE|g" "$config_file"
    fi
    if [[ -n "$WLAN_DEVICE" ]]; then
        sed -i "s|wlandevice=wlan0|wlandevice=$WLAN_DEVICE|g" "$config_file"
    fi
    if [[ -n "$VPN_DEVICE" ]]; then
        sed -i "s|vpndevice=tun0|vpndevice=$VPN_DEVICE|g" "$config_file"
    fi
    align_config "$config_file"

    print_success "Configuration installed"
}

install_asterisk_configs() {
    print_step "Installing Asterisk Configuration"

    local asterisk_dir="/etc/asterisk"

    # The templates ship as *.example (since v2.0.5); older trees used the bare names
    local rpt_src="$SOURCE_ASTERISK/rpt.conf.example"
    [[ -f "$rpt_src" ]] || rpt_src="$SOURCE_ASTERISK/rpt.conf"
    local ext_src="$SOURCE_ASTERISK/extensions_custom.conf.example"
    [[ -f "$ext_src" ]] || ext_src="$SOURCE_ASTERISK/extensions_custom.conf"

    # Install rpt.conf template
    if [[ -f "$rpt_src" ]]; then
        local rpt_dest="$asterisk_dir/rpt.conf"
        if [[ -f "$rpt_dest" ]]; then
            print_warning "rpt.conf exists, saving template as rpt.conf.app_rpt_ultra"
            cp "$rpt_src" "$rpt_dest.app_rpt_ultra"
        else
            cp "$rpt_src" "$rpt_dest"
        fi

        # Update placeholders in rpt.conf
        local target="$rpt_dest"
        [[ -f "$rpt_dest.app_rpt_ultra" ]] && target="$rpt_dest.app_rpt_ultra"

        sed -i "s|%MYNODE%|$NODE_NUMBER|g" "$target"
        sed -i "s|%MYCALL%|$CALLSIGN|g" "$target"
        sed -i "s|/opt/app_rpt|$DEST_DIR|g" "$target"
    fi

    # Install extensions_custom.conf
    if [[ -f "$ext_src" ]]; then
        cp "$ext_src" "$asterisk_dir/custom/extensions.conf"
        sed -i "s|/opt/app_rpt|$DEST_DIR|g" "$asterisk_dir/custom/extensions.conf"
    fi

    print_success "Asterisk configuration installed"
}

generate_voice_id() {
    print_step "Generating Temporary Voice ID"

    local voice_id_file="$DEST_DIR/sounds/voice_id.ulaw"
    local male_dir="$DEST_DIR/sounds/_male"

    if [[ ! -d "$male_dir" ]]; then
        print_warning "Male voice directory not found, skipping voice ID generation"
        return
    fi

    # Build voice ID from callsign: "THIS IS <callsign> REPEATER"
    local files=("$male_dir/this_is.ulaw")

    # Add each character of the callsign
    for (( i=0; i<${#CALLSIGN}; i++ )); do
        local char="${CALLSIGN:$i:1}"
        char="${char,,}"  # lowercase
        local char_file="$male_dir/${char}.ulaw"
        if [[ -f "$char_file" ]]; then
            files+=("$char_file")
        fi
    done

    files+=("$male_dir/repeater.ulaw")

    # Concatenate files
    local valid_files=()
    for f in "${files[@]}"; do
        [[ -f "$f" ]] && valid_files+=("$f")
    done

    if [[ ${#valid_files[@]} -gt 0 ]]; then
        cat "${valid_files[@]}" > "$voice_id_file"
        print_success "Generated voice ID: THIS IS $CALLSIGN REPEATER"
    else
        print_warning "Could not generate voice ID (missing sound files)"
    fi
}

# Recordings page: /opt/asterisk is served at /recordings/; index.html plays
# from recordings.json (built by recordkeeper.sh), and the Apache snippet keeps
# the .txt activity logs (DTMF commands, telemetry) from being served.
install_recordings_page() {
    print_step "Installing Recordings Page"

    install -o "$OWNER_USER" -g "$OWNER_GROUP" -m 644 \
        "$SOURCE_APP_RPT/www/recordings/index.html" /opt/asterisk/index.html
    print_success "Recordings page installed: /opt/asterisk/index.html"

    if [[ -d /etc/apache2/conf-available ]]; then
        install -o root -g root -m 644 "$SCRIPT_DIR/app_rpt__ultra-recordings.conf" \
            /etc/apache2/conf-available/app_rpt__ultra-recordings.conf
        a2enconf -q app_rpt__ultra-recordings >/dev/null 2>&1 || true
        if apache2ctl configtest >/dev/null 2>&1; then
            systemctl reload apache2 2>/dev/null || true
            print_success "Apache: .txt activity logs under /recordings/ are not served"
        else
            a2disconf -q app_rpt__ultra-recordings >/dev/null 2>&1 || true
            print_warning "Apache rejected app_rpt__ultra-recordings.conf; left disabled, so .txt activity logs under /recordings/ are still served"
        fi
    fi
    if [[ ! -e /var/www/html/recordings ]]; then
        print_info "/var/www/html/recordings doesn't exist; the page is served once it links to /opt/asterisk"
    fi
}

# Hubs only: the account page (accountkeeper.sh) and the signed-in side of the
# recordings page (markkeeper.sh), which uses its sign-in.
install_account_page() {
    local name
    local -a enabled=()
    [[ -d /etc/apache2/conf-available && -f "$SCRIPT_DIR/app_rpt__ultra-account.conf" ]] || return 0
    ! grep -q '^FETCHLOCAL=1' "$DEST_DIR/config.ini" 2>/dev/null || return 0
    if ! python3 -c 'import argon2' 2>/dev/null; then
        apt-get install -y -q python3-argon2 >/dev/null 2>&1 || true
    fi
    install -d -o www-data -g www-data -m 755 /var/lib/app_rpt__ultra
    install -D -o root -g root -m 644 "$SCRIPT_DIR/app_rpt/www/account/index.html" "$DEST_DIR/www/account/index.html"
    sed "s|/opt/app_rpt/|$DEST_DIR/|" "$SCRIPT_DIR/app_rpt__ultra-account.service" >/etc/systemd/system/app_rpt__ultra-account.service
    systemctl daemon-reload 2>/dev/null || true
    systemctl enable app_rpt__ultra-account >/dev/null 2>&1 || true
    if ! systemctl restart app_rpt__ultra-account 2>/dev/null; then
        print_warning "The account service didn't start; nobody can sign in at /account/ (journalctl -u app_rpt__ultra-account)"
    fi
    # A module that runs scripts only works after a full restart, not a reload
    local how=reload
    apache2ctl -M 2>/dev/null | grep -q cgid || how=restart
    a2enmod -q cgid headers >/dev/null 2>&1 || true
    for name in app_rpt__ultra-recordings-private app_rpt__ultra-account allmon3-app_rpt__ultra; do
        [[ "$name" != allmon3-* || -e /etc/apache2/conf-enabled/allmon3.conf ]] || continue
        sed "s|/opt/app_rpt/|$DEST_DIR/|g" "$SCRIPT_DIR/$name.conf" >"/etc/apache2/conf-available/$name.conf"
        a2enconf -q "$name" >/dev/null 2>&1 || true
        if apache2ctl configtest >/dev/null 2>&1; then
            enabled+=("$name")
        else
            a2disconf -q "$name" >/dev/null 2>&1 || true
            print_warning "Apache rejected $name.conf; left disabled"
        fi
    done
    [[ ${#enabled[@]} -eq 0 ]] || systemctl "$how" apache2 2>/dev/null || true
    print_info "Account page: https://<this hub>/account/.  To make yourself an administrator: sudo $DEST_DIR/bin/accountkeeper.sh level <callsign> administrator"
}

install_crontab() {
    print_step "Installing Crontab"

    local crontab_file
    crontab_file=$(mktemp)

    # Get existing crontab
    crontab -u "$OWNER_USER" -l > "$crontab_file" 2>/dev/null || true

    # Add the jobs that aren't there yet
    local job command added=0
    while IFS= read -r job; do
        command="${job#*"$DEST_DIR"}"
        command="$DEST_DIR${command%% >*}"
        command="${command%"${command##*[! ]}"}"
        # datadumper.sh and "datadumper.sh upload" are different jobs
        if grep -vE '^[[:space:]]*#' "$crontab_file" | grep -F "$command" | grep -qE "$command[[:space:]]*(>|$)"; then
            continue
        fi
        if [[ $added -eq 0 ]] && ! grep -q '^# app_rpt__ultra cron jobs' "$crontab_file"; then
            printf '\n# %s\n# app_rpt__ultra cron jobs\n# %s\n' "$(printf '=%.0s' {1..78})" "$(printf '=%.0s' {1..78})" >>"$crontab_file"
        fi
        printf '%s\n' "$job" >>"$crontab_file"
        added=$((added + 1))
    done << EOF
* * * * *      $DEST_DIR/bin/idkeeper.sh        >/dev/null 2>&1
* * * * *      $DEST_DIR/bin/tailkeeper.sh      >/dev/null 2>&1
* * * * *      $DEST_DIR/bin/timekeeper.sh      >/dev/null 2>&1
* * * * *      $DEST_DIR/bin/weatheralert.sh    >/dev/null 2>&1
*/15 * * * *   $DEST_DIR/bin/weatherkeeper.sh   >/dev/null 2>&1
0 0 * * *      $DEST_DIR/bin/datekeeper.sh      >/dev/null 2>&1
0 0 * * *      $DEST_DIR/bin/datadumper.sh      >/dev/null 2>&1
3-59/10 * * * * $DEST_DIR/bin/datadumper.sh upload >/dev/null 2>&1
2-59/5 * * * * $DEST_DIR/bin/configkeeper.sh accounts >/dev/null 2>&1
* * * * *      $DEST_DIR/bin/recordkeeper.sh    >/dev/null 2>&1
15 * * * *     $DEST_DIR/bin/mailkeeper.sh purge >/dev/null 2>&1
* * * * *      $DEST_DIR/bin/warnkeeper.sh check   >/dev/null 2>&1
@reboot        sleep 90 && $DEST_DIR/bin/statekeeper.sh reassert >/dev/null 2>&1
EOF

    if [[ $added -eq 0 ]]; then
        print_success "Crontab entries already present"
        rm -f "$crontab_file"
        return
    fi

    crontab -u "$OWNER_USER" "$crontab_file" || { rm -f "$crontab_file"; print_error "Failed to install crontab"; exit 1; }
    rm -f "$crontab_file"

    print_success "Crontab installed ($added jobs added)"
}

set_permissions() {
    print_step "Setting Permissions"

    # Set ownership on app_rpt installation
    chown -R "$OWNER_USER:$OWNER_GROUP" "$DEST_DIR"
    chmod 755 "$DEST_DIR"
    chmod 644 "$DEST_DIR/config.ini"
    chmod 755 "$DEST_DIR/bin/"*.sh
    chmod 755 "$DEST_DIR/util/"*.sh 2>/dev/null || true

    # Set ownership on recordings directory
    if [[ -d /opt/asterisk ]]; then
        chown -R "$OWNER_USER:$OWNER_GROUP" /opt/asterisk
    fi

    # Set ownership on Asterisk config directory
    if [[ -d /etc/asterisk ]]; then
        chown -R "$OWNER_USER:$OWNER_GROUP" /etc/asterisk
    fi

    # Ensure critical Asterisk runtime directories exist with proper ownership
    local asterisk_dirs=(
        "/usr/share/asterisk"
        "/var/lib/asterisk"
        "/var/log/asterisk"
        "/var/spool/asterisk"
        "/var/run/asterisk"
    )

    for dir in "${asterisk_dirs[@]}"; do
        if [[ ! -d "$dir" ]]; then
            mkdir -p "$dir"
            print_info "Created Asterisk directory: $dir"
        fi
        chown -R "$OWNER_USER:$OWNER_GROUP" "$dir"
        chmod 755 "$dir"
    done

    # Create log directory and file with proper permissions
    mkdir -p /opt/app_rpt/log
    chown "$OWNER_USER:$OWNER_GROUP" /opt/app_rpt/log
    chmod 775 /opt/app_rpt/log
    touch /opt/app_rpt/log/app_rpt.log
    chown "$OWNER_USER:$OWNER_GROUP" /opt/app_rpt/log/app_rpt.log
    chmod 664 /opt/app_rpt/log/app_rpt.log

    print_success "Permissions set (all directories owned by $OWNER_USER:$OWNER_GROUP)"
}

run_initial_setup() {
    print_step "Running Initial Setup"

    # Generate today's date
    print_info "Generating current date announcement..."
    sudo -u "$OWNER_USER" "$DEST_DIR/bin/datekeeper.sh" 2>/dev/null || true

    # Canned mailbox and demonstration messages (lib/defaultmessages.txt)
    print_info "Building default messages..."
    sudo -u "$OWNER_USER" "$DEST_DIR/bin/msgwriter.sh" defaults 2>/dev/null || true

    print_success "Initial setup complete"
}

print_summary() {
    echo ""
    echo -e "${GREEN}================================================================================"
    echo "                        Installation Complete!"
    echo -e "================================================================================${NC}"
    echo ""
    echo "  Installation directory: $DEST_DIR"
    echo "  Node number:            $NODE_NUMBER"
    echo "  Callsign:               $CALLSIGN"
    echo "  Log file:               /opt/app_rpt/log/app_rpt.log"
    echo ""
    echo -e "${YELLOW}Next steps:${NC}"
    echo ""
    echo "  1. Review and customize your configuration:"
    echo -e "     ${CYAN}$DEST_DIR/config.ini${NC}"
    echo ""
    if [[ -f "/etc/asterisk/rpt.conf.app_rpt_ultra" ]]; then
        echo "  2. Review the rpt.conf template and merge with your existing config:"
        echo -e "     ${CYAN}/etc/asterisk/rpt.conf.app_rpt_ultra${NC}"
        echo ""
    fi
    echo "  $(if [[ -f "/etc/asterisk/rpt.conf.app_rpt_ultra" ]]; then echo "3"; else echo "2"; fi). Restart Asterisk to apply changes:"
    echo -e "     ${CYAN}sudo systemctl restart asterisk${NC}"
    echo ""
    echo "  $(if [[ -f "/etc/asterisk/rpt.conf.app_rpt_ultra" ]]; then echo "4"; else echo "3"; fi). Test your voice ID:"
    echo -e "     ${CYAN}sudo asterisk -rx \"rpt localplay $NODE_NUMBER voice_id\"${NC}"
    echo ""
    echo -e "${BLUE}Documentation:${NC} See README.md for detailed operation instructions"
    echo ""
}

# ------------------------------------------------------------------------------
#    Main
# ------------------------------------------------------------------------------

main() {
    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            -d|--dest)
                DEST_DIR="$2"
                shift 2
                ;;
            -n|--node)
                NODE_NUMBER="$2"
                shift 2
                ;;
            -c|--call)
                CALLSIGN="$2"
                shift 2
                ;;
            -z|--zone)
                NWS_ZONE="$2"
                shift 2
                ;;
            -y|--yes)
                NON_INTERACTIVE=true
                shift
                ;;
            -h|--help)
                usage
                ;;
            *)
                print_error "Unknown option: $1"
                usage
                ;;
        esac
    done

    print_banner

    # Pre-flight checks
    check_root
    check_asl3

    # Gather configuration interactively if not provided
    if [[ -z "$NODE_NUMBER" || -z "$CALLSIGN" ]]; then
        if [[ "$NON_INTERACTIVE" == true ]]; then
            print_error "Node number (-n) and callsign (-c) required in non-interactive mode"
            exit 1
        fi
        gather_configuration
    fi

    # Validate provided values
    validate_node "$NODE_NUMBER" || exit 1
    validate_callsign "$CALLSIGN" || exit 1
    [[ -n "$NWS_ZONE" ]] && { validate_nws_zone "$NWS_ZONE" || NWS_ZONE=""; }

    CALLSIGN="${CALLSIGN^^}"

    # Detect network interfaces
    print_step "Detecting Network Interfaces"
    detect_network_interfaces
    print_info "LAN:  $LAN_DEVICE"
    print_info "WLAN: $WLAN_DEVICE"
    print_info "VPN:  $VPN_DEVICE"

    confirm_configuration

    # Run installation
    install_dependencies
    configure_asterisk_user
    configure_sudoers
    create_directories
    setup_sound_symlinks
    setup_channel_language
    install_scripts
    install_utils
    install_sounds
    install_lib_files
    install_config
    install_asterisk_configs
    generate_voice_id
    install_crontab
    install_recordings_page
    install_account_page
    record_version
    stage_release
    set_permissions
    run_initial_setup

    print_summary
}

main "$@"
