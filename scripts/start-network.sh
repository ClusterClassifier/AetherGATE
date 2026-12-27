#!/usr/bin/env bash
# AetherGATE startup script: saves host sysctls, activates 5 GHz AP, loads nftables,
# starts Podman Quadlets, and executes post-start health checks.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="${AETHERGATE_ENV_FILE:-${SCRIPT_DIR}/.env}"
if [[ -f "$ENV_FILE" ]]; then
    # shellcheck source=/dev/null
    source "$ENV_FILE"
fi

CON="${AETHERGATE_CON_NAME:-aethergate}"
GW="${AETHERGATE_GATEWAY_IP:-10.20.30.1}"
IFACE="${AETHERGATE_LAN_IF:-wlan0}"
SAVE="/run/aethergate-sysctl.bak"

ok()   { printf '[OK]   %s\n' "$1"; }
warn() { printf '[WARN] %s\n' "$1" >&2; }

[[ $EUID -eq 0 ]] || exec sudo "$0" "$@"

SYSCTL_KEYS=(
    "net.ipv4.ip_forward"
    "net.ipv6.conf.all.forwarding"
    "net.ipv4.conf.all.rp_filter"
    "net.ipv4.conf.all.route_localnet"
    "net.ipv4.conf.${IFACE}.route_localnet"
)

# Save original host sysctl values once before modifying
if [[ ! -f "$SAVE" ]]; then
    : > "$SAVE"
    for key in "${SYSCTL_KEYS[@]}"; do
        if val="$(sysctl -n "$key" 2>/dev/null)"; then
            printf '%s=%s\n' "$key" "$val" >> "$SAVE"
        fi
    done
    ok "Saved original host sysctl state to ${SAVE}"
fi

# Apply dual-stack gateway sysctl tunables
sysctl -q -w net.ipv4.ip_forward=1
sysctl -q -w net.ipv6.conf.all.forwarding=1
sysctl -q -w net.ipv4.conf.all.rp_filter=2
sysctl -q -w net.ipv4.conf.all.route_localnet=1
sysctl -q -w "net.ipv4.conf.${IFACE}.route_localnet=1"
ok "Applied dual-stack forwarding, rp_filter=2, and route_localnet=1"

# Verify an upstream WAN default route is present
if ip route show default | grep -q '^default '; then
    ok "Upstream WAN default route detected"
else
    warn "No default WAN route found (gateway will operate in LAN-only mode until WAN connects)"
fi

# Bring up the 5 GHz Access Point
if nmcli con up "$CON" >/dev/null 2>&1; then
    ok "5 GHz AP (${CON}) is up"
else
    warn "Failed to bring up AP profile '${CON}'"
    exit 1
fi

# Load nftables ruleset and start containerized workloads
if systemctl restart aethergate-nftables.service; then
    ok "nftables gateway ruleset loaded"
else
    warn "aethergate-nftables.service failed to start"
fi

if systemctl start aethergate.target; then
    ok "aethergate.target started"
else
    warn "aethergate.target failed to start"
fi

# Brief stabilization wait before verification probes
sleep 2

if curl -fs -o /dev/null "http://${GW}:43819"; then
    ok "AdGuard Home UI reachable at http://${GW}:43819"
else
    warn "AdGuard Home UI not responding on port 43819"
fi

if dig @"${GW}" -p 54912 example.com +short +time=3 +tries=1 | grep -qE '^[0-9a-fA-F.:]+$'; then
    ok "DNS resolving through AdGuard Home (${GW}:54912)"
else
    warn "AdGuard Home DNS probe did not return an address (check upstreams)"
fi

if nft list table inet aethergate_gateway >/dev/null 2>&1; then
    ok "nftables table inet aethergate_gateway active"
else
    warn "nftables table inet aethergate_gateway missing"
fi

if ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1; then
    ok "Upstream internet reachable"
else
    warn "No upstream internet reachability detected"
fi
