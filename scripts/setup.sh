#!/usr/bin/env bash
# AetherGATE one-time provisioning script.
# Re-run only when changing SSID, passphrase, interface settings, or unit files.
# Boot-time autostart is intentionally disabled: start manually with start-network.sh.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${AETHERGATE_ENV_FILE:-${SCRIPT_DIR}/.env}"
if [[ -f "$ENV_FILE" ]]; then
    # shellcheck source=/dev/null
    source "$ENV_FILE"
fi

GATEWAY_IP="${AETHERGATE_GATEWAY_IP:-10.20.30.1}"
LAN_IF="${AETHERGATE_LAN_IF:-wlan0}"
SSID="${AETHERGATE_SSID:-AetherGATE-5G}"
PASS="${AETHERGATE_WIFI_PASS:-}"
CHANNEL="${AETHERGATE_WIFI_CHANNEL:-149}"
REG_DOMAIN="${AETHERGATE_REG_DOMAIN:-US}"
SEARCH_DOMAIN="${AETHERGATE_SEARCH_DOMAIN:-ts.net}"
CON="${AETHERGATE_CON_NAME:-aethergate}"
SRC="${AETHERGATE_INSTALL_DIR:-/opt/aethergate}"

if [[ -z "$PASS" ]]; then
    echo "Error: AETHERGATE_WIFI_PASS is not set. Define it in ${ENV_FILE} or export it before running setup.sh." >&2
    exit 1
fi

if (( ${#PASS} < 8 || ${#PASS} > 63 )); then
    echo "Error: WPA2 passphrase must be between 8 and 63 characters." >&2
    exit 1
fi

[[ $EUID -eq 0 ]] || exec sudo --preserve-env=AETHERGATE_ENV_FILE,AETHERGATE_WIFI_PASS "$0" "$@"

echo "[1/6] Removing stale AetherGATE Wi-Fi profiles..."
nmcli -t -f UUID,NAME con show \
    | awk -F: -v a="$CON" -v b="$SSID" '$2==a || $2==b {print $1}' \
    | while IFS= read -r uuid; do
        nmcli con delete uuid "$uuid" || true
    done

echo "[2/6] Restoring standard Wi-Fi autoconnect and clearing stale sysctl drop-ins..."
nmcli -t -f UUID,TYPE con show \
    | awk -F: '$2=="802-11-wireless" {print $1}' \
    | while IFS= read -r uuid; do
        nmcli con modify uuid "$uuid" connection.autoconnect yes || true
    done
rm -f /etc/sysctl.d/*aethergate*.conf

echo "[3/6] Creating 5 GHz WPA2-CCMP AP profile (${SSID} on ${LAN_IF}, channel ${CHANNEL})..."
iw reg set "$REG_DOMAIN"
if ! command -v dnsmasq >/dev/null 2>&1; then
    if command -v dnf >/dev/null 2>&1; then
        dnf install -y dnsmasq
    else
        echo "Error: dnsmasq is required. Install it using your distribution's package manager." >&2
        exit 1
    fi
fi

nmcli con add type wifi ifname "$LAN_IF" con-name "$CON" autoconnect no ssid "$SSID" \
    802-11-wireless.mode ap 802-11-wireless.band a 802-11-wireless.channel "$CHANNEL" \
    ipv4.method shared ipv4.addresses "${GATEWAY_IP}/24" ipv4.never-default yes \
    ipv6.method shared \
    wifi-sec.key-mgmt wpa-psk wifi-sec.proto rsn wifi-sec.pairwise ccmp \
    wifi-sec.group ccmp wifi-sec.pmf 1 wifi-sec.psk "$PASS" \
    connection.zone trusted >/dev/null

# Suppress Wi-Fi power-saving beacon jitter
mkdir -p /etc/NetworkManager/conf.d
printf '[connection]\nwifi.powersave = 2\n' > /etc/NetworkManager/conf.d/aethergate-powersave.conf

echo "[4/6] Configuring DHCP-only dnsmasq drop-in..."
mkdir -p /etc/NetworkManager/dnsmasq-shared.d
rm -f /etc/NetworkManager/dnsmasq-shared.d/*.conf
{
    printf 'port=0\n'
    printf 'dhcp-option=6,%s\n' "$GATEWAY_IP"
    if [[ -n "$SEARCH_DOMAIN" ]]; then
        printf 'dhcp-option=119,%s\n' "$SEARCH_DOMAIN"
    fi
} > /etc/NetworkManager/dnsmasq-shared.d/aethergate.conf

echo "[5/6] Installing systemd units and Podman Quadlets (autostart disabled)..."
mkdir -p /etc/containers/systemd "${SRC}/adguard/conf" "${SRC}/adguard/work"
install -m 0644 "${SRC}/aethergate.target"            /etc/systemd/system/
install -m 0644 "${SRC}/aethergate-nftables.service"  /etc/systemd/system/
install -m 0644 "${SRC}/aethergate-adguard.container" /etc/containers/systemd/
install -m 0644 "${SRC}/aethergate-redis.container"   /etc/containers/systemd/
install -m 0644 "${SRC}/aethergate-ntopng.container"  /etc/containers/systemd/
sed -i '/^\[Install\]/d;/^WantedBy=/d' /etc/containers/systemd/aethergate-*.container
systemctl disable aethergate.target aethergate-nftables.service 2>/dev/null || true

echo "[6/6] Installing validated sudoers rule for wheel group..."
tmp="$(mktemp)"
printf '%%wheel ALL=(ALL) NOPASSWD: %s/toggle-offline.sh, %s/start-network.sh, %s/stop-network.sh\n' \
    "$SRC" "$SRC" "$SRC" > "$tmp"
visudo -cf "$tmp" >/dev/null
install -m 0440 "$tmp" /etc/sudoers.d/aethergate-toggle
rm -f "$tmp"

systemctl daemon-reload
echo "Setup complete. Start the gateway with ${SRC}/start-network.sh."
