#!/usr/bin/env bash
# AetherGATE deterministic teardown script.
# Stops all services and removes all NetworkManager profiles, systemd units,
# Podman Quadlets, dnsmasq drop-ins, and sudoers entries, leaving zero host residue.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${AETHERGATE_ENV_FILE:-${SCRIPT_DIR}/.env}"
if [[ -f "$ENV_FILE" ]]; then
    # shellcheck source=/dev/null
    source "$ENV_FILE"
fi

CON="${AETHERGATE_CON_NAME:-aethergate}"
SRC="${AETHERGATE_INSTALL_DIR:-/opt/aethergate}"

[[ $EUID -eq 0 ]] || exec sudo "$0" "$@"

echo "[1/6] Stopping active AetherGATE runtime stack..."
if [[ -x "${SRC}/stop-network.sh" ]]; then
    "${SRC}/stop-network.sh" || true
else
    systemctl stop aethergate.target aethergate-ntopng.service aethergate-redis.service \
        aethergate-adguard.service aethergate-nftables.service 2>/dev/null || true
    nft delete table inet aethergate_gateway 2>/dev/null || true
    nmcli con down "$CON" >/dev/null 2>&1 || true
fi

echo "[2/6] Removing NetworkManager AP profile and drop-ins..."
nmcli con delete "$CON" >/dev/null 2>&1 || true
rm -f /etc/NetworkManager/dnsmasq-shared.d/aethergate.conf
rm -f /etc/NetworkManager/conf.d/aethergate-powersave.conf

echo "[3/6] Removing systemd units and Podman Quadlets..."
rm -f /etc/systemd/system/aethergate.target
rm -f /etc/systemd/system/aethergate-nftables.service
rm -f /etc/containers/systemd/aethergate-adguard.container
rm -f /etc/containers/systemd/aethergate-redis.container
rm -f /etc/containers/systemd/aethergate-ntopng.container
systemctl daemon-reload

echo "[4/6] Removing sudoers entry and sysctl drop-ins..."
rm -f /etc/sudoers.d/aethergate-toggle
rm -f /etc/sysctl.d/*aethergate*.conf
rm -rf /run/aethergate-redis

echo "[5/6] Re-enabling standard Wi-Fi autoconnect..."
nmcli -t -f UUID,TYPE con show \
    | awk -F: '$2=="802-11-wireless" {print $1}' \
    | while IFS= read -r uuid; do
        nmcli con modify uuid "$uuid" connection.autoconnect yes || true
    done

echo "[6/6] Teardown complete."
echo "Note: Persistent configuration in ${SRC} was preserved. Remove ${SRC} manually if desired."
