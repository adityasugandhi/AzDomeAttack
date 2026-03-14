#!/usr/bin/env bash
# setup.sh — One-time server setup for AzDome Dashcam Auto-Sync
set -euo pipefail

# ── Colors ────────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

info()    { echo -e "${CYAN}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
error()   { echo -e "${RED}[ERROR]${NC} $*"; }
header()  { echo -e "\n${BOLD}═══ $* ═══${NC}\n"; }

ask_yes_no() {
    local prompt="$1"
    local default="${2:-n}"
    local yn
    if [[ "$default" == "y" ]]; then
        read -rp "$(echo -e "${CYAN}$prompt [Y/n]:${NC} ")" yn
        yn="${yn:-y}"
    else
        read -rp "$(echo -e "${CYAN}$prompt [y/N]:${NC} ")" yn
        yn="${yn:-n}"
    fi
    [[ "$yn" =~ ^[Yy] ]]
}

INSTALL_DIR="/opt/azdome"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Step 1: Root check ───────────────────────────────────────────────────────
header "AzDome Dashcam Auto-Sync Setup"

if [[ $EUID -ne 0 ]]; then
    error "This script must be run as root (use sudo)."
    exit 1
fi
success "Running as root."

# ── Step 2: Create install directory and user ────────────────────────────────
header "Creating system user and directories"

if ! id -u azdome &>/dev/null; then
    useradd --system --no-create-home --home-dir "$INSTALL_DIR" --shell /usr/sbin/nologin azdome
    success "Created system user: azdome"
else
    success "User azdome already exists."
fi

mkdir -p "$INSTALL_DIR"
success "Install directory: $INSTALL_DIR"

# ── Step 3: Install system dependencies ──────────────────────────────────────
header "Installing system dependencies"

apt-get update -qq
apt-get install -y -qq curl wpa_supplicant python3 python3-pip > /dev/null 2>&1
success "Installed: curl, wpa_supplicant, python3, pip"

# ── Step 4: Install Python packages ─────────────────────────────────────────
header "Installing Python packages"

pip3 install --quiet --break-system-packages \
    google-api-python-client \
    google-auth-httplib2 \
    google-auth-oauthlib 2>/dev/null \
|| pip3 install --quiet \
    google-api-python-client \
    google-auth-httplib2 \
    google-auth-oauthlib

success "Installed: google-api-python-client, google-auth-httplib2, google-auth-oauthlib"

# ── Step 5: Optional RTL8821AU driver ────────────────────────────────────────
header "WiFi Adapter Driver"

echo -e "If you are using a ${BOLD}TP-Link Archer T2U Plus${NC} (or similar RTL8812AU/RTL8821AU"
echo -e "chipset adapter), you need the out-of-tree driver.\n"

if ask_yes_no "Install RTL8812AU/RTL8821AU driver?"; then
    info "Installing build dependencies..."
    apt-get install -y -qq dkms build-essential "linux-headers-$(uname -r)" > /dev/null 2>&1
    success "Build dependencies installed."

    DRIVER_DIR="/tmp/rtl8812au"
    if [[ -d "$DRIVER_DIR" ]]; then
        rm -rf "$DRIVER_DIR"
    fi

    info "Cloning rtl8812au driver..."
    git clone --depth 1 https://github.com/aircrack-ng/rtl8812au "$DRIVER_DIR"

    info "Building and installing via DKMS (this may take a few minutes)..."
    cd "$DRIVER_DIR"
    make dkms_install
    cd "$SCRIPT_DIR"

    success "RTL8812AU driver installed."
else
    info "Skipping driver installation."
fi

# ── Step 6: Detect WiFi interface ────────────────────────────────────────────
header "Detecting WiFi interface"

DETECTED_IFACE=""
for iface in /sys/class/net/wlx* /sys/class/net/wlan*; do
    if [[ -e "$iface" ]]; then
        DETECTED_IFACE="$(basename "$iface")"
        break
    fi
done

if [[ -n "$DETECTED_IFACE" ]]; then
    success "Detected WiFi interface: $DETECTED_IFACE"
else
    warn "No WiFi interface detected (wlx* or wlan*)."
    warn "Make sure your USB WiFi adapter is plugged in."
    warn "You can set WIFI_IFACE manually in $INSTALL_DIR/config.env later."
    DETECTED_IFACE=""
fi

# ── Step 7: Copy project files ──────────────────────────────────────────────
header "Copying project files to $INSTALL_DIR"

for file in config.env azdome-sync.sh youtube-upload.py dashcam-route.sh; do
    if [[ -f "$SCRIPT_DIR/$file" ]]; then
        cp "$SCRIPT_DIR/$file" "$INSTALL_DIR/"
        success "Copied $file"
    else
        warn "File not found: $file (skipping)"
    fi
done

chmod +x "$INSTALL_DIR/azdome-sync.sh" 2>/dev/null || true
chmod +x "$INSTALL_DIR/dashcam-route.sh" 2>/dev/null || true
chmod +x "$INSTALL_DIR/youtube-upload.py" 2>/dev/null || true

# ── Step 8: Install wpa_supplicant config ────────────────────────────────────
header "Installing wpa_supplicant configuration"

if [[ -f "$SCRIPT_DIR/dashcam-wifi.conf" ]]; then
    cp "$SCRIPT_DIR/dashcam-wifi.conf" /etc/wpa_supplicant/wpa_supplicant-dashcam.conf
    chmod 600 /etc/wpa_supplicant/wpa_supplicant-dashcam.conf
    success "Installed wpa_supplicant config to /etc/wpa_supplicant/wpa_supplicant-dashcam.conf"
else
    warn "dashcam-wifi.conf not found in $SCRIPT_DIR"
fi

# ── Step 9: Update config.env with detected interface ────────────────────────
header "Updating configuration"

if [[ -n "$DETECTED_IFACE" ]]; then
    sed -i "s/^WIFI_IFACE=\"\"/WIFI_IFACE=\"$DETECTED_IFACE\"/" "$INSTALL_DIR/config.env"
    success "Set WIFI_IFACE=$DETECTED_IFACE in config.env"
else
    info "WIFI_IFACE left empty — set it manually in $INSTALL_DIR/config.env"
fi

# ── Step 10: Set up routing hook ─────────────────────────────────────────────
header "Setting up network routing hook"

DHCLIENT_HOOK="/etc/dhcp/dhclient-exit-hooks.d/azdome-route"
cat > "$DHCLIENT_HOOK" << 'HOOK'
#!/usr/bin/env bash
# dhclient exit hook — fix routing when dashcam WiFi gets a DHCP lease
if [[ "$interface" == wlx* || "$interface" == wlan* ]]; then
    if [[ "$reason" == "BOUND" || "$reason" == "RENEW" || "$reason" == "REBIND" ]]; then
        /opt/azdome/dashcam-route.sh "$interface" 2>&1 | logger -t azdome-route
    fi
fi
HOOK
chmod +x "$DHCLIENT_HOOK"
success "Installed dhclient exit hook: $DHCLIENT_HOOK"

# ── Step 11: Install and enable systemd service ──────────────────────────────
header "Installing systemd service"

if [[ -f "$SCRIPT_DIR/azdome-sync.service" ]]; then
    cp "$SCRIPT_DIR/azdome-sync.service" /etc/systemd/system/azdome-sync.service
    systemctl daemon-reload
    systemctl enable azdome-sync.service
    success "Service installed and enabled: azdome-sync.service"
    info "Start it with: sudo systemctl start azdome-sync"
else
    warn "azdome-sync.service not found in $SCRIPT_DIR"
fi

# ── Step 12: Create download directory ───────────────────────────────────────
header "Creating download directory"

DOWNLOAD_DIR="/opt/azdome/footage"
mkdir -p "$DOWNLOAD_DIR"
chown -R azdome:azdome "$DOWNLOAD_DIR"
success "Created: $DOWNLOAD_DIR"

# ── Step 13: Initialize manifest file ───────────────────────────────────────
MANIFEST_FILE="$INSTALL_DIR/synced-manifest.txt"
touch "$MANIFEST_FILE"
success "Initialized manifest: $MANIFEST_FILE"

# Set ownership on entire install dir
chown -R azdome:azdome "$INSTALL_DIR"

# ── Step 14: YouTube OAuth2 setup ────────────────────────────────────────────
header "YouTube OAuth2 Credentials"

echo -e "To upload footage to YouTube, you need OAuth2 credentials.\n"
echo -e "  1. Go to ${BOLD}https://console.cloud.google.com/${NC}"
echo -e "  2. Create a project (or use an existing one)"
echo -e "  3. Enable the ${BOLD}YouTube Data API v3${NC}"
echo -e "  4. Go to ${BOLD}Credentials${NC} > Create Credentials > ${BOLD}OAuth 2.0 Client ID${NC}"
echo -e "     - Application type: ${BOLD}Desktop app${NC}"
echo -e "  5. Download the JSON and save it as:"
echo -e "     ${BOLD}/opt/azdome/client_secrets.json${NC}\n"

if [[ -f "$INSTALL_DIR/client_secrets.json" ]]; then
    success "client_secrets.json found!"
    if ask_yes_no "Run OAuth flow now to generate YouTube token?"; then
        info "Starting OAuth flow..."
        # Run as root since we need to write the token file, then chown after
        python3 "$INSTALL_DIR/youtube-upload.py" --auth-only && \
            success "YouTube authentication complete!" || \
            warn "OAuth flow failed. You can retry later with: python3 /opt/azdome/youtube-upload.py --auth-only"
        chown azdome:azdome "$INSTALL_DIR/youtube-token.json" 2>/dev/null || true
    fi
else
    warn "client_secrets.json not found in $INSTALL_DIR"
    info "Place it there and run: python3 /opt/azdome/youtube-upload.py --auth-only"
fi

# ── Step 15: Summary ────────────────────────────────────────────────────────
header "Setup Complete"

echo -e "${GREEN}${BOLD}AzDome Dashcam Auto-Sync is ready!${NC}\n"
echo -e "  Install directory:    ${BOLD}$INSTALL_DIR${NC}"
echo -e "  Download directory:   ${BOLD}$DOWNLOAD_DIR${NC}"
echo -e "  Manifest file:        ${BOLD}$MANIFEST_FILE${NC}"
echo -e "  Systemd service:      ${BOLD}azdome-sync.service${NC}"
if [[ -n "$DETECTED_IFACE" ]]; then
    echo -e "  WiFi interface:       ${BOLD}$DETECTED_IFACE${NC}"
else
    echo -e "  WiFi interface:       ${YELLOW}not detected — set WIFI_IFACE in config.env${NC}"
fi
echo -e "  wpa_supplicant conf:  ${BOLD}/etc/wpa_supplicant/wpa_supplicant-dashcam.conf${NC}"
echo -e "  Routing hook:         ${BOLD}$DHCLIENT_HOOK${NC}"
echo ""
echo -e "  ${CYAN}Commands:${NC}"
echo -e "    sudo systemctl start azdome-sync    # Start the daemon"
echo -e "    sudo systemctl status azdome-sync   # Check status"
echo -e "    sudo journalctl -u azdome-sync -f   # Follow logs"
echo ""
