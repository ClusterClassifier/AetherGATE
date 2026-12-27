# Engineering Methodology

This document details the kernel networking rationale, firewall security design, SELinux container isolation strategy, and statistical benchmarking protocol behind AetherGATE.

---

## 1. Kernel Networking & Mobile WAN Optimization

Routing LAN traffic over variable-MTU uplinks (such as cellular modems or tethered WAN connections) introduces asymmetric routing and Path MTU Discovery (PMTUD) edge cases. AetherGATE applies four runtime `sysctl` tunables (saved prior to activation in `/run/aethergate-sysctl.bak` and restored on shutdown) plus kernel-level TCP MSS clamping:

| Parameter / Rule | Value | Engineering Rationale |
| :--- | :--- | :--- |
| `net.ipv4.ip_forward` | `1` | Enables kernel IPv4 packet forwarding between `wlan0`, `tailscale0`, and WAN. |
| `net.ipv6.conf.all.forwarding` | `1` | Enables IPv6 forwarding for shared-prefix dual-stack LAN clients. |
| `net.ipv4.conf.<LAN_IF>.route_localnet` | `1` | Allows `nftables` PREROUTING DNAT rules to redirect LAN port 53 packets to host-local AdGuard sockets. |
| `net.ipv4.conf.all.rp_filter` | `2` | Loose Reverse Path Filtering prevents silent drops on asymmetric return paths across multi-homed WAN, LAN, and `tailscale0` interfaces. |
| `tcp flags syn tcp option maxseg size set 1360` | `1360 B` | Clamps TCP Maximum Segment Size during SYN negotiation, preventing PMTUD blackholes and stalled TLS handshakes over encapsulated cellular links. |

---

## 2. Deterministic Firewalling & Security Posture

AetherGATE uses a single reload-safe `nftables` table (`table inet aethergate_gateway`) that declares, deletes, and atomically reloads all rules without leaving stale state.

### Default-Deny Forward Policy
The `forward` chain enforces `policy drop` at priority `filter - 5` (evaluating ahead of standard host firewall chains). Only explicitly enumerated protocols are permitted from the LAN subnet:

- **TCP Egress Allowlist:** `22` (SSH), `80` (HTTP), `443` (HTTPS), `465`/`587`/`993` (Encrypted Mail Submission & IMAP), `853` (DNS-over-TLS), `5223`/`5228` (Apple/Android Push Notifications).
- **UDP Egress Allowlist:** `123` (NTP), `443` (HTTP/3 / QUIC), `3478` (STUN), `41641` (Tailscale WireGuard), `51820` (Standard WireGuard).
- **Mesh Forwarding:** Dedicated rules allow `100.64.0.0/10` (Tailscale IPv4 CGNAT) and `fd7a:115c:a1e0::/48` (Tailscale IPv6 ULA) directly onto `tailscale0`.
- **Audit Logging:** Any unauthorized outbound connection, C2 beacon port, or lateral probe hits `log prefix "[AETHERGATE-DROP] " drop` and is recorded in the kernel journal.

### Atomic WAN Air-Gap Kill-Switch
An `ipv4_addr` interval set (`@wan_killswitch`) is evaluated as the first rule in the `forward` chain:

```nft
ip saddr @wan_killswitch reject with icmpx type admin-prohibited
```

Inserting `0.0.0.0/0` (or `10.20.30.0/24`) via `toggle-offline.sh` severs all forwarded WAN egress instantaneously with an active ICMP admin-prohibited response (so clients fail fast rather than hanging on TCP retransmissions), while leaving the 5 GHz AP, local DNS rewrites (`*.aethergate.lan`), and host-hosted services 100% operational.

### Optional Layer-2 MAC Allowlisting
An `ether_addr` set (`@allowed_macs`) is pre-defined in `config/aethergate.nft`. Uncommenting the two `ether saddr != @allowed_macs drop` lines in `input` and `forward` restricts gateway access strictly to authorized hardware addresses.

---

## 3. SELinux & Podman Quadlet Isolation

Deploying `ntopng` with `CAP_NET_RAW` and a shared `systemd`-managed Unix socket (`/run/aethergate-redis`) on SELinux-enforcing Fedora hosts requires careful label handling:

1. **No `:Z` Relabeling on `/run/aethergate-redis`:** Applying Podman's `:Z` volume flag to a `systemd` `RuntimeDirectory` relabels `var_run_t` directories and causes AVC denials across `systemd` and sibling containers.
2. **Scoped Label Exemption (`--security-opt label=disable`):** Both `aethergate-redis.container` and `aethergate-ntopng.container` mount `/run/aethergate-redis:/run/redis` cleanly and set `PodmanArgs=--security-opt label=disable`, eliminating SELinux denials during `NET_RAW` packet capture while preserving `AdGuardHome`'s `:Z`-labeled persistent volumes (`/opt/aethergate/adguard/{conf,work}`).
3. **Deterministic Offline Boot (`Pull=never`):** All Quadlets set `Pull=never` and strip `[Install]` sections during `setup.sh` so the appliance never starts unexpectedly at boot or blocks on remote container registries when operating in air-gapped mode.

---

## 4. Benchmarking & Verification Protocol

All empirical performance metrics in [benchmarks/Benchmark-Report.md](../benchmarks/Benchmark-Report.md) follow a repeatable 10-trial ($N=10$) protocol:

- **Statistical Rigor:** Each metric reports sample mean ($\bar{x}$), sample standard deviation ($s$, Bessel-corrected `ddof=1`), and two-sided 95% Student-$t$ confidence intervals ($t_{0.975, df=9} = 2.262$).
- **LAN Throughput:** Measured via `iperf3` between a connected 5 GHz client and the AetherGATE host across 20 MHz and 40 MHz channel widths on non-DFS Channel 149.
- **DNS Resolution Latency:** Measured from a LAN Windows client across 10 uncached (cold) and 10 cached (warm) lookups routed transparently through port 53 DNAT into AdGuard Home (`:54912`).
- **WAN Baseline & Path Diagnostics:** Measured via 10 runs of 10 ICMP probes (`ping_wan.csv`) and a 20-cycle `mtr` trace (`mtr_wan.txt`) to `1.1.1.1`.
- **Orchestration & Resource Overhead:** Measured via cold-to-ready stack restart timings (`startup_time.csv`) and 10-sample `podman stats` snapshots (`podman_stats.csv`).
- **Static Quality Gates:** Validated with `nft -c -f` (zero syntax errors) and ShellCheck static analysis across all lifecycle scripts.
