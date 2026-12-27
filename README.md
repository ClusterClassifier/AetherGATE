# AetherGATE

**Dual-Stack 5 GHz Wi-Fi Gateway, Encrypted DNS Sinkhole, Layer-7 DPI Telemetry & Tailscale Mesh Routing Appliance**

`linux-router` `nftables` `podman-quadlet` `adguard-home` `ntopng` `redis` `tailscale` `networkmanager` `ipv6` `dns-sinkhole` `dpi` `edge-networking`

---

## Project Goal

AetherGATE transforms a standard Linux host into a self-contained, reproducible network gateway appliance combining a dedicated 5 GHz WPA2-CCMP wireless access point, an encrypted DNS sinkhole, real-time Layer-7 Deep Packet Inspection (DPI), and direct Tailscale mesh routing. Designed for portable edge deployments and variable-MTU upstream uplinks (such as cellular or tethered WAN connections), AetherGATE solves three operational problems simultaneously:

1. **Zero-Agent Visibility:** Captures 100% of LAN DNS queries and Layer-7 traffic flows across connected Windows, Android, Linux, and IoT clients without installing client-side agents.
2. **Deterministic Egress Control:** Enforces a kernel-level default-deny `nftables` egress firewall, transparent IPv4/IPv6 DNS interception, and an atomic WAN air-gap kill-switch that severs internet egress while keeping local self-hosted services reachable.
3. **Reproducibility & Host Hygiene:** Orchestrates all containerized workloads via rootful Podman Quadlets and `systemd` targets, stores ephemeral telemetry state exclusively in RAM over a Unix domain socket (`/run/aethergate-redis/`), and provides a deterministic teardown script that leaves zero residual configuration on the host OS.

## Tools & Technology Stack

| Category | Tool / Component | Role in AetherGATE | Interface / Port / Scope |
| :--- | :--- | :--- | :--- |
| **Host OS & Init** | Linux (tested on Fedora) & `systemd` | Host kernel, target orchestration, `RuntimeDirectory` lifecycle | `aethergate.target` |
| **Container Runtime** | Rootful Podman & Quadlets | Declarative container orchestration without a background daemon | `/etc/containers/systemd/` |
| **Wireless & DHCP** | NetworkManager & `dnsmasq` | 5 GHz WPA2-CCMP AP management, DHCPv4/IPv6 prefix sharing (`port=0`) | `wlan0` / UDP 67–68 |
| **Firewall & NAT** | `nftables` & Linux `sysctl` | Dual-stack NAT/masquerade, transparent DNS DNAT, egress allowlist, MSS clamping | `table inet aethergate_gateway` |
| **DNS Sinkhole** | AdGuard Home | Encrypted upstream DNS, ad/tracker filtering, local rewrites & MagicDNS forwarding | DNS: `54912` · UI: `43819` |
| **Layer-7 DPI** | ntopng | Real-time flow inspection (`CAP_NET_RAW`), host/protocol telemetry | UI: `51942` (`-i any`) |
| **Ephemeral IPC** | Redis (Alpine) | Zero-disk, TCP-disabled (`--port 0`) session backend for ntopng | `/run/aethergate-redis/redis.sock` |
| **Mesh VPN** | Tailscale & MagicDNS | Encrypted peer-to-peer mesh routing & private reverse DNS (`100.100.100.100`) | `tailscale0` (`100.64.0.0/10`) |
| **Validation & QA** | `iperf3`, `mtr`, `ping`, `dig`, ShellCheck, `nft -c`, Python/Matplotlib | Statistical benchmarking ($N=10$, 95% CI), lint verification & visualization | `benchmarks/` |

---

## Architecture Overview

AetherGATE routes all wireless LAN clients (`10.20.30.0/24` + shared IPv6 prefix) through a single `inet`-family `nftables` table (`aethergate_gateway`) with four deterministic kernel hooks:

```mermaid
flowchart TB
    Clients["LAN Clients (Windows / Android / IoT)<br/>5 GHz WPA2-CCMP · 10.20.30.0/24 + Shared IPv6"]
    AP["Wireless AP Interface (wlan0)<br/>NetworkManager + DHCP-only dnsmasq (port=0)"]
    Pre["nftables PREROUTING (dstnat)<br/>IPv4 & IPv6 Port 53 → AdGuard Home :54912"]
    AdGuard["AdGuard Home (Podman Quadlet)<br/>DNS :54912 · Admin UI :43819"]
    Fwd["nftables FORWARD (policy DROP)<br/>@wan_killswitch · TCP MSS 1360 · Egress Allowlist"]
    Post["nftables POSTROUTING (srcnat)<br/>Dual-Stack Masquerade"]
    DPI["ntopng L7 DPI (:51942)<br/>CAP_NET_RAW · -i any"]
    Redis["Redis Alpine (Unix Socket)<br/>/run/aethergate-redis/redis.sock"]
    WAN["Upstream WAN Interface<br/>(Ethernet / Cellular / Tethered Uplink)"]
    Mesh["Tailscale Mesh (tailscale0)<br/>100.64.0.0/10 · fd7a:115c:a1e0::/48"]

    Clients --> AP --> Pre
    Pre -- "DNS (TCP/UDP 53)" --> AdGuard
    AdGuard -- "/ts.net/ & rDNS" --> Mesh
    AdGuard -- "Encrypted Upstream DNS" --> WAN
    Pre -- "Routed Traffic" --> Fwd --> Post
    Post -- "Internet Egress" --> WAN
    Post -- "Mesh Subnets" --> Mesh
    AP -. "Live Packet Capture" .-> DPI
    DPI <--> Redis
```

For the full packet lifecycle, 5 GHz AP channel engineering, Tailscale MagicDNS integration, and SELinux label-isolation rationale, see [docs/architecture.md](docs/architecture.md) and [docs/methodology.md](docs/methodology.md).

---

## Verified Benchmark Highlights

All metrics were measured over $N=10$ independent trials with 95% Student-$t$ confidence intervals on a Fedora host routing over a variable-MTU cellular WAN uplink. Full raw datasets and methodology are documented in [benchmarks/Benchmark-Report.md](benchmarks/Benchmark-Report.md).

| Metric | Mean | Std Dev | 95% Confidence Interval | Key Takeaway |
| :--- | ---: | ---: | ---: | :--- |
| **LAN Throughput (20 MHz, Ch 149)** | **135.28 Mbps** | 6.21 | `[130.84, 139.72]` | Higher mean & tighter variance than 40 MHz |
| **LAN Throughput (40 MHz, Ch 149+)** | **126.46 Mbps** | 9.34 | `[119.79, 133.14]` | Greater adjacent-channel interference |
| **DNS Latency — Uncached (Cold)** | **250.11 ms** | 201.64 | `[105.86, 394.35]` | Reflects upstream cellular WAN RTT |
| **DNS Latency — Cached (Warm)** | **8.15 ms** | 4.66 | `[4.82, 11.48]` | **30.7× faster** (96.7% latency reduction) |
| **AdGuard Home Filtering Rate** | **13.74%** | — | `150 / 1,092 queries` | Blocks telemetry, ad SDKs & trackers at gateway |
| **MagicDNS Upstream Response** | **0.69 ms** | — | `100.100.100.100:53` | Sub-millisecond local Tailscale resolution |
| **Full Stack Restart Time** | **10.44 s** | 0.04 | `[10.42, 10.47]` | Deterministic cold-to-ready orchestration |
| **Total Container Footprint** | **3.75% CPU** | — | **223.3 MB RAM** | AdGuard (49.6 MB) + Redis (6.2 MB) + ntopng (167.5 MB) |

![AdGuard Home DNS Latency: Uncached vs Cached](assets/dns_latency.png)

![5 GHz LAN Throughput: 20 MHz vs 40 MHz](assets/throughput_20_vs_40.png)

![Podman Quadlet Container Resource Footprint](assets/resource_footprint.png)

---

## Quick Start

### Prerequisites

- Linux host with a 5 GHz AP-capable wireless adapter (`iw list` shows `AP` under *Supported interface modes*)
- `NetworkManager`, `dnsmasq`, `nftables`, `podman` (v4.4+ with Quadlet support), `iw`, `curl`, `dig` (`bind-utils`)
- Optional: `tailscale` authenticated on the host for MagicDNS and mesh routing
- Pre-pulled container images (Quadlets default to `Pull=never` for deterministic offline starts):

```bash
sudo podman pull docker.io/adguard/adguardhome:latest
sudo podman pull docker.io/library/redis:alpine
sudo podman pull docker.io/ntop/ntopng:latest
```

### 1. Configure Environment

Copy the example environment file and set your wireless interface, SSID, passphrase, and regulatory domain:

```bash
cp .env.example .env
# Edit .env with your LAN interface (e.g., wlan0), SSID, and WPA2 passphrase (8–63 chars)
```

### 2. Install & Provision

```bash
sudo mkdir -p /opt/aethergate/adguard/conf /opt/aethergate/adguard/work
sudo cp -r config/* systemd/* scripts/* .env /opt/aethergate/
sudo cp /opt/aethergate/AdGuardHome.yaml /opt/aethergate/adguard/conf/AdGuardHome.yaml
sudo chmod +x /opt/aethergate/*.sh
sudo /opt/aethergate/setup.sh
```

### 3. Operate the Gateway

```bash
# Start 5 GHz AP, apply kernel sysctls, load nftables & start Podman Quadlets
sudo /opt/aethergate/start-network.sh

# Toggle instant WAN air-gap kill-switch (LAN & local services stay online)
sudo /opt/aethergate/toggle-offline.sh

# Stop gateway and restore original host sysctls & Wi-Fi behavior
sudo /opt/aethergate/stop-network.sh

# Full cleanup leaving zero residual state on the host OS
sudo /opt/aethergate/teardown.sh
```

Once running, access the administrative dashboards from the host or any connected LAN client:
- **AdGuard Home UI:** `http://10.20.30.1:43819`
- **ntopng Live DPI Dashboard:** `http://10.20.30.1:51942`

---

## Repository Layout

```text
AetherGATE/
├── README.md                        # Project overview, tool stack, benchmarks & quick start
├── LICENSE                          # MIT License
├── .env.example                     # Configurable interface, SSID, passphrase & subnet variables
├── .gitignore                       # Ignores local secrets (.env) and runtime artifacts
├── assets/                          # Verified benchmark visualizations (PNG)
├── benchmarks/
│   ├── Benchmark-Report.md          # Complete statistical benchmark report (N=10, 95% CI)
│   └── raw_data/                    # Sanitized CSV/JSON/log measurement datasets
├── config/
│   ├── aethergate.nft               # Dual-stack nftables ruleset with @wan_killswitch
│   ├── AdGuardHome.yaml             # AdGuard Home sinkhole & MagicDNS configuration
│   └── dnsmasq-aethergate.conf      # DHCP-only NetworkManager dnsmasq drop-in
├── docs/
│   ├── architecture.md              # Dual-stack network architecture & packet lifecycle
│   ├── methodology.md               # Firewalling, WAN optimization, SELinux & QA methodology
│   ├── workflow.md                  # Operational runbook, verification & troubleshooting matrix
│   └── future_work.md               # Extensible roadmap & planned enhancements
├── scripts/
│   ├── setup.sh                     # One-time provisioning & unit installation
│   ├── start-network.sh             # Runtime startup, sysctl apply & health checks
│   ├── stop-network.sh              # Graceful shutdown & sysctl restoration
│   ├── toggle-offline.sh            # Atomic WAN air-gap kill-switch toggle
│   └── teardown.sh                  # Complete host cleanup & restoration
└── systemd/
    ├── aethergate.target            # Master systemd orchestration target
    ├── aethergate-nftables.service  # Oneshot nftables loader unit
    ├── aethergate-adguard.container # Podman Quadlet: AdGuard Home
    ├── aethergate-redis.container   # Podman Quadlet: Ephemeral Unix-socket Redis
    └── aethergate-ntopng.container  # Podman Quadlet: ntopng L7 DPI telemetry
```

## Documentation Index

- **[System Architecture](docs/architecture.md)** — Packet lifecycle, 5 GHz WPA2-CCMP AP design, Tailscale MagicDNS integration, and zero-disk DPI telemetry plane.
- **[Engineering Methodology](docs/methodology.md)** — Deterministic `nftables` design, cellular WAN MSS clamping & `rp_filter` tuning, SELinux container isolation, and benchmarking protocol.
- **[Operational Workflow & Troubleshooting](docs/workflow.md)** — Lifecycle commands, health verification, kill-switch operation, and compatibility matrix.
- **[Benchmark & Validation Report](benchmarks/Benchmark-Report.md)** — Full statistical breakdown, WAN diagnostics, container resource metrics, and lint/syntax validation.
- **[Future Work](docs/future_work.md)** — Layer-2 MAC allowlisting, multi-WAN failover, Prometheus/Grafana metrics export, and automated CI testing.

## License

Released under the [MIT License](LICENSE).
