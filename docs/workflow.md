# Operational Workflow & Troubleshooting Runbook

This runbook covers daily gateway operation, health verification, Tailscale routing checks, real-time firewall auditing, and resolution of common deployment issues.

---

## 1. Lifecycle Management

| Action | Command | Effect |
| :--- | :--- | :--- |
| **One-Time Provisioning** | `sudo /opt/aethergate/setup.sh` | Creates 5 GHz WPA2-CCMP AP profile, installs `dnsmasq` drop-in, Quadlets, `systemd` units, and `sudoers` rule. |
| **Start Gateway** | `sudo /opt/aethergate/start-network.sh` | Backs up host `sysctl` values, enables forwarding/`rp_filter`, starts AP, loads `nftables`, launches containers, runs health checks. |
| **Toggle Air-Gap Mode** | `sudo /opt/aethergate/toggle-offline.sh` | Atomically inserts or flushes `0.0.0.0/0` in `@wan_killswitch`. LAN & local services remain online. |
| **Graceful Stop** | `sudo /opt/aethergate/stop-network.sh` | Stops containers, removes `aethergate_gateway` `nftables` table, stops AP, restores saved `sysctl` values. |
| **Complete Teardown** | `sudo /opt/aethergate/teardown.sh` | Removes all NetworkManager profiles, drop-ins, Quadlets, `systemd` units, and `sudoers` rules for zero host residue. |

---

## 2. Verification Commands

### Service & Listening Socket Health
```bash
sudo systemctl status aethergate.target aethergate-nftables \
    aethergate-adguard aethergate-redis aethergate-ntopng --no-pager

sudo ss -tulnp | grep -E "54912|43819|51942"
```

### DNS Sinkhole & Tailscale MagicDNS Resolution
```bash
# Public resolution through AdGuard Home (port 54912)
dig @10.20.30.1 -p 54912 example.com +short

# Tailscale MagicDNS resolution via conditional forwarding (replace peer.tailnet with your node)
dig @10.20.30.1 -p 54912 peer.tailnet.ts.net +short

# Wildcard local service rewrite
dig @10.20.30.1 -p 54912 dashboard.aethergate.lan +short
```

### Tailscale Direct Local Route vs. DERP Relay Check
```bash
tailscale status
tailscale ping <peer-hostname>
```
- `via 10.20.30.x:41641` confirms low-latency direct LAN routing.
- `via DERP(...)` indicates cloud relay fallback (verify `UDP 3478` and `UDP 41641` are permitted in `config/aethergate.nft`).

### Real-Time Egress Drop Auditing
```bash
sudo journalctl -k -f | grep "AETHERGATE-DROP"
```

### Validate `nftables` Syntax Before Reloading
```bash
sudo nft -c -f /opt/aethergate/aethergate.nft
```

---

## 3. Compatibility & Troubleshooting Matrix

| Symptom | Root Cause | Resolution |
| :--- | :--- | :--- |
| **Client stuck on "No internet" despite valid DHCP lease** | Kernel forwarding or loose `rp_filter` inactive, or client Private DNS (DoT/DoH) failing initial captive-portal probe. | Verify `sysctl net.ipv4.ip_forward` (`1`) and `net.ipv4.conf.all.rp_filter` (`2`); temporarily disable client Private DNS during initial association if blocked by upstream captive check. |
| **Windows client fails to resolve Tailscale MagicDNS names** | IPv6 DNS bypassing port 53 interception or stale Windows DNS cache. | Verify `ipv6.method shared` is active on the AP profile and IPv6 port 53 is redirected to `:54912`; run `ipconfig /flushdns` on the Windows client. |
| **AP fails to start with "IP configuration was unavailable"** | Duplicate `port=0` directives across multiple files in `/etc/NetworkManager/dnsmasq-shared.d/`. | Ensure only **one** `.conf` file (`aethergate.conf`) exists inside `/etc/NetworkManager/dnsmasq-shared.d/`. |
| **Host-level NFQUEUE firewall drops forwarded LAN traffic** | Desktop application firewalls hooking `mangle` (`NFQUEUE`) interfere with routed packets not originating from local processes. | Disable conflicting desktop NFQUEUE firewalls while running AetherGATE and rely on `table inet aethergate_gateway`. |
| **ntopng fails to connect to Redis or triggers SELinux alerts** | `/run/aethergate-redis` mounted with `:Z` or missing `label=disable`. | Confirm both `aethergate-redis.container` and `aethergate-ntopng.container` set `PodmanArgs=--security-opt label=disable` and mount `/run/aethergate-redis:/run/redis` without `:Z`. |
| **Stalled TLS handshakes over cellular WAN** | Path MTU Discovery blackhole on lower-MTU mobile carrier links. | Confirm `tcp flags syn tcp option maxseg size set 1360` is active in `nft list chain inet aethergate_gateway forward`. |
