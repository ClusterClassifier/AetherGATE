# System Architecture

AetherGATE is engineered as a modular, kernel-enforced dual-stack gateway appliance running on a standard Linux host (tested on Fedora). It integrates five primary planes: wireless access, transparent DNS interception, Layer-7 Deep Packet Inspection (DPI), deterministic `nftables` forwarding/NAT, and encrypted Tailscale mesh routing.

---

## 1. Dual-Stack Packet Lifecycle

Every packet entering the wireless AP interface (`wlan0`, serving IPv4 `10.20.30.0/24` with gateway `10.20.30.1` alongside a shared IPv6 prefix) traverses four netfilter hooks inside `table inet aethergate_gateway`:

```text
[LAN Clients: Windows / Android / Linux / IoT]
        │
        │  5 GHz 802.11ac/ax (WPA2-CCMP) via wlan0
        │  IPv4: 10.20.30.0/24 (GW: 10.20.30.1) | IPv6: Shared Prefix
        ▼
┌──────────────────────────────────────────────────────────────────────────────┐
│ LINUX GATEWAY KERNEL (table inet aethergate_gateway)                         │
│                                                                              │
│  [1] PREROUTING (type nat, priority dstnat / -100)                           │
│      • IPv4 TCP/UDP :53  ──► DNAT to 10.20.30.1:54912 (AdGuard Home)         │
│      • IPv6 TCP/UDP :53  ──► REDIRECT to :54912 (AdGuard Home)               │
│      • tailscale0 IPv4 :53 ──► DNAT to 10.20.30.1:54912                      │
│                                                                              │
│  [2] INPUT (type filter, priority filter - 5)                                │
│      • Accepts IPv4 & IPv6 LAN traffic on wlan0 for local services,          │
│        AdGuard UI (:43819), AdGuard DNS (:54912), and ntopng UI (:51942).    │
│      • Accepts management/return traffic on upstream WAN interfaces.         │
│                                                                              │
│  [3] FORWARD (type filter, priority filter - 5, policy DROP)                 │
│      • Air-Gap Check     : Rejects any source in @wan_killswitch             │
│      • MSS Clamping      : Clamps TCP SYN MSS to 1360 bytes                  │
│      • Stateful Return   : Accepts ct state { established, related }         │
│      • Container Egress  : Permits podman* bridge traffic                    │
│      • ICMP / NDP        : Accepts ICMPv4 and ICMPv6 Neighbor Discovery      │
│      • Mesh Routing      : Routes 100.64.0.0/10 & fd7a:115c:a1e0::/48        │
│                            directly to tailscale0                            │
│      • Egress Allowlist  : Permits TCP { 22, 80, 443, 465, 587, 853, 993,    │
│                            5223, 5228 } and UDP { 123, 443, 3478, 41641,     │
│                            51820 } over both IPv4 and IPv6                   │
│      • Audit Logging     : Logs & drops all other packets ([AETHERGATE-DROP])│
│                                                                              │
│  [4] POSTROUTING (type nat, priority srcnat / 100)                           │
│      • IPv4 Masquerade   : Translates 10.20.30.0/24 ──► WAN / tailscale0     │
│      • Container NAT     : Translates 10.88.0.0/16  ──► WAN                  │
│      • IPv6 Masquerade   : Translates wlan0 IPv6    ──► WAN / mesh           │
└──────────────────────────────────────────────────────────────────────────────┘
        │                                               │
        ▼ (Upstream WAN Interface)                      ▼ (tailscale0: Mesh)
[Public Internet / Encrypted DoH Upstreams]     [Tailscale Peer Nodes]
```

### Non-Standard Service Port Allocation

All user-space listeners are intentionally mapped to high ports to prevent socket collisions with host `systemd-resolved` (`53`), mDNS/Avahi (`5353`), or locally hosted applications (`80`, `443`, `3000`, `8080`):

| Service | Bind Scope | Port / Socket | Purpose |
| :--- | :--- | :--- | :--- |
| AdGuard Home (DNS) | `0.0.0.0` | `TCP/UDP 54912` | Receives DNAT/redirected LAN & mesh DNS queries |
| AdGuard Home (Web UI) | `0.0.0.0` | `TCP 43819` | Filtering dashboard, query logs, and DNS rewrites |
| ntopng (Web UI) | Host network | `TCP 51942` | Real-time Layer-7 DPI flows, host inventory, alerts |
| Redis (Alpine) | Unix socket only | `/run/aethergate-redis/redis.sock` | Zero-TCP, zero-disk IPC backend for ntopng |

---

## 2. Wireless Access Point Engineering (5 GHz WPA2-CCMP)

Wireless AP stability across heterogeneous clients (Windows, Android, iOS, embedded Linux) requires explicit override of NetworkManager defaults:

- **Pure WPA2-PSK (RSN / CCMP):** Locks `key-mgmt=wpa-psk`, `proto=rsn`, `pairwise=ccmp`, `group=ccmp`, and `pmf=1` (optional). This prevents NetworkManager from broadcasting mixed WPA3-SAE/SHA256 beacons that cause four-way handshake timeouts on certain wireless chipsets and legacy IoT stations.
- **Non-DFS 5 GHz Channel Allocation:** Defaults to Channel 149 (5745 MHz) — or configurable channels 36, 40, 44, 48 — avoiding Dynamic Frequency Selection (DFS) radar-detection sweeps that force abrupt channel switches and client disconnections.
- **Power-Save Suppression:** Writes `wifi.powersave = 2` into `/etc/NetworkManager/conf.d/aethergate-powersave.conf`, eliminating radio sleep cycles that introduce beacon jitter and periodic latency spikes.
- **DHCP-Only `dnsmasq`:** Places a single authoritative drop-in in `/etc/NetworkManager/dnsmasq-shared.d/aethergate.conf` with `port=0` (disabling `dnsmasq`'s internal DNS resolver so it never conflicts with AdGuard Home), while advertising the gateway DNS address (`dhcp-option=6,10.20.30.1`) and Tailscale search domain (`dhcp-option=119,ts.net`).
- **Dual-Stack Prefix Sharing:** Enables `ipv6.method shared` alongside `ipv4.method shared`, preventing modern dual-stack OS clients from bypassing IPv4 DNS filtering via unintercepted IPv6 DNS servers.

---

## 3. Transparent DNS Sinkhole & Tailscale MagicDNS

AetherGATE unifies public encrypted DNS, local `.aethergate.lan` rewrites, and Tailscale MagicDNS resolution inside a single AdGuard Home instance (`0.0.0.0:54912`):

1. **Encrypted Public Upstreams (DoH):** Standard internet queries are load-balanced across DNS-over-HTTPS resolvers (`https://dns.quad9.net/dns-query` and `https://cloudflare-dns.com/dns-query`) with DNSSEC validation enabled (`enable_dnssec: true`) and `ANY` queries refused (`refuse_any: true`).
2. **Conditional MagicDNS Forwarding:** Any query under `*.ts.net` is conditionally routed to Tailscale's local resolver (`[/ts.net/]100.100.100.100`), achieving sub-millisecond local resolution (0.69 ms measured mean).
3. **Private Reverse DNS (rDNS):** `100.100.100.100` is registered under `local_ptr_upstreams` with `use_private_ptr_resolvers: true`, resolving Tailscale CGNAT addresses (`100.64.0.0/10`) to readable node names in query logs and telemetry dashboards.
4. **Wildcard Local Rewrites:** `*.aethergate.lan -> 10.20.30.1` allows LAN clients to reach host-based services by domain name even when WAN egress is air-gapped.
5. **Direct Peer-to-Peer Mesh Routing:** By permitting outbound `UDP 3478` (STUN) and `UDP 41641` (WireGuard) alongside direct forwarding to `tailscale0`, LAN clients running Tailscale negotiate direct peer-to-peer tunnels instead of falling back to high-latency cloud DERP relays.

---

## 4. Real-Time DPI & Zero-Disk Telemetry Plane

Traffic observability is decoupled into two rootful Podman Quadlets coordinated by `systemd`:

- **`aethergate-redis.container`:** Runs `docker.io/library/redis:alpine` with TCP completely disabled (`--port 0`) and binds strictly to `/run/redis/redis.sock` (`--unixsocketperm 777`). `systemd` provisions `/run/aethergate-redis` in RAM (`tmpfs`) via `RuntimeDirectory=aethergate-redis` and cleans it automatically on service stop.
- **`aethergate-ntopng.container`:** Runs `docker.io/ntop/ntopng:latest` with `Network=host`, `AddCapability=NET_RAW`, and `Requires=aethergate-redis.service`. It captures across all host interfaces (`-i any`), classifies local subnet flows (`--local-networks "10.20.30.0/24"`), and serves its dashboard on port `51942`.
- **Ephemeral State Hygiene:** Because Redis runs purely in `tmpfs` without RDB/AOF disk persistence, restarting `aethergate-redis.service` flushes all session history cleanly with zero SSD wear.
