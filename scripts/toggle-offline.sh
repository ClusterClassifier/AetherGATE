#!/usr/bin/env bash
# AetherGATE atomic WAN air-gap kill-switch toggle.
# Blocks or restores all forwarded WAN egress while keeping LAN Wi-Fi and local services online.
set -euo pipefail

[[ $EUID -eq 0 ]] || exec sudo "$0" "$@"

TABLE_FAMILY="inet"
TABLE_NAME="aethergate_gateway"
SET_NAME="wan_killswitch"

if nft get element "$TABLE_FAMILY" "$TABLE_NAME" "$SET_NAME" '{ 0.0.0.0/0 }' >/dev/null 2>&1; then
    nft flush set "$TABLE_FAMILY" "$TABLE_NAME" "$SET_NAME"
    echo "[ONLINE]  WAN air-gap kill-switch DISABLED — LAN internet egress restored."
else
    nft add element "$TABLE_FAMILY" "$TABLE_NAME" "$SET_NAME" '{ 0.0.0.0/0 }'
    echo "[OFFLINE] WAN air-gap kill-switch ENABLED — all forwarded WAN egress blocked; LAN services remain online."
fi
