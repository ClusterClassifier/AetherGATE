# AetherGATE Benchmark & Validation Report

All benchmarks were executed on a Fedora Linux host running the complete AetherGATE stack (5 GHz WPA2-CCMP AP, `nftables` dual-stack gateway, AdGuard Home, Redis, ntopng, and Tailscale MagicDNS) over a cellular WAN uplink. Statistical summaries reflect $N=10$ independent trials per metric using two-sided 95% Student-$t$ confidence intervals ($t_{0.975, df=9} = 2.262$).

---

## 1. Statistical Summary ($N=10$, 95% Confidence Interval)

| Metric | Unit | Mean | Std Dev | Median | 95% CI (Low – High) | Raw Dataset |
| :--- | :--- | ---: | ---: | ---: | ---: | :--- |
| **LAN Throughput (20 MHz, Ch 149)** | Mbps | 135.28 | 6.21 | 137.64 | `[130.84, 139.72]` | [iperf_20mhz.csv](raw_data/iperf_20mhz.csv) |
| **LAN Throughput (40 MHz, Ch 149+)** | Mbps | 126.46 | 9.34 | 124.27 | `[119.79, 133.14]` | [iperf_40mhz.csv](raw_data/iperf_40mhz.csv) |
| **DNS Latency — Uncached (Cold)** | ms | 250.11 | 201.64 | 211.39 | `[105.86, 394.35]` | [dns_speed_windows.csv](raw_data/dns_speed_windows.csv) |
| **DNS Latency — Cached (Warm)** | ms | 8.15 | 4.66 | 10.89 | `[4.82, 11.48]` | [dns_speed_windows.csv](raw_data/dns_speed_windows.csv) |
| **WAN Ping Latency (`1.1.1.1`)** | ms | 97.35 | 3.08 | 97.88 | `[95.14, 99.55]` | [ping_wan.csv](raw_data/ping_wan.csv) |
| **WAN Packet Loss (`1.1.1.1`)** | % | 22.00 | 13.17 | 20.00 | `[12.58, 31.42]` | [ping_wan.csv](raw_data/ping_wan.csv) |
| **Full Stack Restart Time** | sec | 10.44 | 0.04 | 10.43 | `[10.42, 10.47]` | [startup_time.csv](raw_data/startup_time.csv) |

---

## 2. Wireless LAN Throughput Analysis (20 MHz vs. 40 MHz)

![5 GHz LAN Throughput: 20 MHz vs 40 MHz](../assets/throughput_20_vs_40.png)

- **20 MHz outperforms 40 MHz in congested RF environments:** On Channel 149, 20 MHz achieved a higher mean throughput (**135.28 Mbps** vs. **126.46 Mbps**) with 33.5% lower standard deviation (6.21 vs. 9.34 Mbps).
- **Operational takeaway:** AetherGATE defaults to a 20 MHz non-DFS 5 GHz channel to maximize throughput consistency and minimize adjacent-channel contention.

---

## 3. Transparent DNS Sinkhole & Caching Performance

![AdGuard Home DNS Latency: Uncached vs Cached](../assets/dns_latency.png)

- **30.7× Caching Speedup:** Warm cache hits from a LAN Windows client averaged **8.15 ms** (min 1.17 ms, max 11.43 ms) compared to **250.11 ms** for cold uncached queries over the cellular WAN — a **96.7% latency reduction**.
- **Filtering Effectiveness ([adguard_stats.json](raw_data/adguard_stats.json)):**
  - Total DNS Queries: **1,092**
  - Blocked Queries (Ad/Tracker/Telemetry): **150 (13.74%)**
  - Upstream Breakdown: `1.1.1.1:53` (454 queries, 970.52 ms avg), `9.9.9.9:53` (350 queries, 792.68 ms avg), `100.100.100.100:53` MagicDNS (12 queries, **0.69 ms avg**).

---

## 4. Containerized Telemetry Resource Footprint

![Podman Quadlet Container Resource Footprint](../assets/resource_footprint.png)

Measured across 10 `podman stats` snapshots ([podman_stats.csv](raw_data/podman_stats.csv)):

| Container | Mean CPU (%) | CPU Std Dev | Mean RAM (MB) | RAM Std Dev | Notes |
| :--- | ---: | ---: | ---: | ---: | :--- |
| `aethergate-redis` | 0.15% | 0.00% | 6.20 MB | 0.19 MB | Unix socket in `tmpfs` (`--port 0`) |
| `aethergate-adguard` | 0.07% | 0.00% | 49.60 MB | 0.06 MB | Active DNS filtering + 90-day query log |
| `aethergate-ntopng` | 3.53% | 0.01% | 167.53 MB | 0.55 MB | Continuous `NET_RAW` L7 DPI (`-i any`)\* |
| **Total Stack** | **3.75%** | — | **223.33 MB** | — | Negligible overhead on standard Linux hardware |

*\*Note: Three raw `podman_stats.csv` rows for `aethergate-ntopng` (runs 1, 6, 8) exhibited a decimal-stripping parser artifact (`16899`/`16799` instead of `168.0`/`167.0` MB) and were excluded from the clean memory mean ($N=7$).*

---

## 5. Upstream Cellular WAN Baseline & Diagnostics

![Mobile Cellular WAN Uplink Profile](../assets/wan_diagnostics.png)

- **Baseline WAN Characteristics:** Over the cellular uplink, `1.1.1.1` exhibited **97.35 ms** mean RTT and **22.0% mean ICMP packet loss** (confirmed by the 20-cycle `mtr` trace in [mtr_wan.txt](raw_data/mtr_wan.txt) showing 0% loss at local hops 1–2 and 25% loss at the destination).
- **Why Local DNS Caching & MSS Clamping Matter:** Under lossy cellular uplinks, AetherGATE's local AdGuard Home cache shields LAN clients from repeated 250+ ms cold lookups, while kernel TCP MSS clamping (`1360` bytes) prevents PMTUD fragmentation stalls.

---

## 6. Engineering Validation Checks

- **`nftables` Syntax Verification (`nft -c -f`):** `PASS` ([nft_check.log](raw_data/nft_check.log) empty — zero syntax or semantic errors).
- **ShellCheck Static Analysis:** Original pre-cleanup audit archived in [shellcheck.log](raw_data/shellcheck.log); all reported warnings (`SC2206`, `SC2015`, `SC1097`, `SC2086`) have been remediated in the production scripts under `scripts/`.
- **Orchestration Reliability:** Full cold-to-ready stack restart completed in **10.44 s ± 0.04 s** across all 10 trials ([startup_time.csv](raw_data/startup_time.csv)).
