#!/usr/bin/env bash
# AetherGATE graceful stop script: stops containers, flushes nftables table,
# brings down the 5 GHz AP, and restores original host sysctl values.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${AETHERGATE_ENV_FILE:-${SCRIPT_DIR}/.env}"
if [[ -f "$ENV_FILE" ]]; then
    # shellcheck source=/dev/null
    source "$ENV_FILE"
fi

CON="${AETHERGATE_CON_NAME:-aethergate}"
SAVE="/run/aethergate-sysctl.bak"

[[ $EUID -eq 0 ]] || exec sudo "$0" "$@"

echo "[1/4] Stopping AetherGATE services and containers..."
systemctl stop aethergate.target aethergate-ntopng.service aethergate-redis.service \
    aethergate-adguard.service aethergate-nftables.service 2>/dev/null || true

echo "[2/4] Removing nftables gateway table..."
nft delete table inet aethergate_gateway 2>/dev/null || true

echo "[3/4] Taking down 5 GHz AP profile (${CON})..."
nmcli con down "$CON" >/dev/null 2>&1 || true

echo "[4/4] Restoring original host sysctl settings..."
if [[ -f "$SAVE" ]]; then
    while IFS='=' read -r k v; do
        if [[ -n "$k" && -n "$v" ]]; then
            sysctl -q -w "${k}=${v}" 2>/dev/null || true
        fi
    done < "$SAVE"
    rm -f "$SAVE"
fi

echo "AetherGATE stopped and host network state restored."
