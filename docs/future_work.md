# Future Work & Extensibility Roadmap

AetherGATE is designed as a modular baseline appliance. The following enhancements are planned to extend observability, resilience, and deployment automation:

## 1. Automated Layer-2 MAC Allowlist Management
- Add a lightweight CLI helper (`scripts/manage-macs.sh`) to add, list, and revoke client hardware addresses inside `@allowed_macs` dynamically via `nft add/delete element` without reloading the firewall table.

## 2. Multi-WAN Failover & Policy-Based Routing
- Integrate a lightweight link-health daemon monitoring primary Ethernet and secondary cellular WAN interfaces, automatically shifting default route metrics and flushing stale conntrack entries on failover.

## 3. Long-Term Metrics Export (Prometheus & Grafana)
- Keep Redis strictly ephemeral for `ntopng` session state while optionally scraping AdGuard Home `/control/stats` and `nftables` drop counters (`[AETHERGATE-DROP]`) into a Prometheus exporter for longitudinal uptime, block-rate, and WAN packet-loss dashboards.

## 4. Automated CI & Containerized Integration Tests
- Add a GitHub Actions workflow running `shellcheck` on `scripts/*.sh`, `yamllint` on `config/AdGuardHome.yaml`, and `nft -c -f` syntax checks on `config/aethergate.nft` on every commit.

## 5. Declarative Per-Client Egress Profiles
- Extend `aethergate.nft` with named IPv4/IPv6 client sets (`@iot_clients`, `@trusted_workstations`) so IoT devices can be restricted strictly to local LAN and NTP/HTTPS while developer workstations retain full SSH and Tailscale mesh access.
