# Architecture & Decisions

## Hardware

- ThinkPad T480, running headless (lid closed, external power)
- Intel UHD 620 iGPU — usable for light hardware-accelerated video transcoding
  (Jellyfin), not much else
- Internal 512 GB NVMe SSD: the OS, Docker volumes and app config, and (since
  2026-12-28) the audiobooks in `~/media/audiobooks`. About 155 GB free as of
  2026-12-29.
- One external USB drive (a 1 TB Samsung T7) mounted at `/mnt/backup`. It holds the
  restic repository *and* the media library: `/mnt/media` is a bind mount of
  `/mnt/backup/storage/media` (phase 12). That makes it a single point of failure for
  both media and backups. An alert fires if it isn't mounted (phase 17).
- Storage: the USB drive reached 94% full in late December 2026. The Dec 28–29 cleanup
  (hardlinked duplicate books, removed duplicate PDFs, audiobooks moved to the SSD,
  PSP games converted to CSO) brought it down to 55%. A bigger drive box or small NAS
  has been priced for later; nothing is bought yet. See [`status.md`](status.md).

## Decisions and rationale

| Area | Choice | Rationale |
|---|---|---|
| Base OS | Debian 13 (minimal, no desktop) | Stable, headless-friendly, keeps the lab separate from the Omarchy workstation |
| Remote access | Tailscale + SSH (keys only) | No port forwarding, nothing exposed to the open internet |
| Containers | Docker + Docker Compose | Foundation for nearly all workloads |
| Reverse proxy | Traefik | Docker-label-based service discovery — deliberately chosen over the simpler Caddy for the extra Docker practice it gives (reading/writing Compose labels, shared networks, live service discovery) |
| Observability | Prometheus, Grafana, node_exporter, cAdvisor, Loki | Canonical DevOps stack; Loki added in phase 10 for log aggregation |
| Kubernetes | k3s (deliberately last) | Lightweight, full K8s API on a single machine; delayed until Compose is second nature |
| Obsidian sync | Gitea + Obsidian Git plugin | More educational than Syncthing — real git workflow, self-hosted, no cloud dependency |
| Media server | Jellyfin | Fully open-source and self-hosted; no account or cloud dependency, unlike Plex, which stays consistent with the Tailscale-only / nothing-exposed approach |
| Dev environment | tmux + neovim over SSH, plus optional code-server | Terminal workflow matches existing CLI comfort; code-server available behind Traefik when a browser GUI is preferred |
| Backups | restic → external USB drive | Simple, free, local; accepted as not-offsite for now, with cloud (e.g. Backblaze B2) as a documented future upgrade |
| Internal DNS | AdGuard Home | Real DNS for `*.homelab` across the tailnet (fixes the phone caveat) via Tailscale split DNS, so the lab being down never breaks general DNS; ad blocking available by switching to Override DNS; chosen over Pi-hole for built-in DNS-over-HTTPS upstreams and DNS rewrites in one container |
| Dashboard | Homepage | YAML-configured, so it lives in git like everything else; live container status via a read-only socket proxy |
| Alerting | Alertmanager → alertmanager-ntfy → ntfy | Standard Prometheus alerting path; ntfy is self-hosted, no account, works over Tailscale; each alert links to a runbook |
| Update notices | Diun (over Renovate, for now) | Notify-only keeps updates deliberate; Renovate PRs are the upgrade once Gitea Actions CI exists |
| Documents | Paperless-ngx | OCR + full-text search for household paperwork; trimmed (no Tika/Gotenberg) for 16 GB RAM |
| Game library | RomM | Scans a folder-per-console ROM library, adds box art and metadata, plays older systems in the browser, and keeps saves on the lab; a second database-backed app after Paperless |
| Media automation | Seerr, Sonarr, Radarr, Prowlarr, qBittorrent | One page for requests; files shows and movies into Jellyfin's libraries under consistent names |
| VPN egress | Gluetun → PIA | Only qBittorrent uses it, by sharing Gluetun's network, so a dropped tunnel takes it offline instead of leaking; the others stay direct, as Servarr advises. Both sit behind the `vpn` Compose profile, so the rest runs without a PIA account |
| Config management | Ansible | Agentless (just SSH), readable YAML, the most common IaC tool for configuring hosts |
| Docker API access | docker-socket-proxy for read-mostly tools | Homepage/Diun only get the API calls they need, instead of full root-equivalent access via `docker.sock`; the homelab agent gets two proxies, one read-only and one that can only stop/restart/kill, so it can never create containers |
| Outside check | cron `scripts/heartbeat.sh` → Healthchecks.io | Alerting runs on the lab, so it went down with the SSD on 2026-12-14; an outside dead man's switch alerts when the pings stop (phase 17) |
| Boot ordering | `ip_nonlocal_bind` + `docker.service` after `tailscaled` and `mnt-media.mount` | Without it, a reboot can leave Tailscale-bound containers stopped and media apps looking at an empty folder (phase 7, step 6) |
| HTTPS (where required) | `tailscale serve` → RomM on `127.0.0.1:8091` | RomM's PSP emulator needs a secure page; everything else stays plain HTTP inside the tailnet (phase 21, step 9) |

## Network / access model

```
                          ┌─────────────────────────────┐
  Omarchy laptop  ───┐    │        ThinkPad T480          │
  Phone            ──┼──► │  (Debian 13, headless)        │
  (via Tailscale)    │    │                                │
                      │    │  Tailscale (tailscale0) ◄──── only interface UFW trusts widely
                      │    │       │                        │
                      │    │       ▼                        │
                      │    │  sshd (key-only)                │
                      │    │  Traefik :80 ──► grafana, gitea, jellyfin, code, │
                      │    │                   books, romm, home, ... .homelab│
                      │    │  Docker network(s) for each Compose stack       │
                      └───►│  UFW: LAN SSH fallback on the physical subnet   │
                          └─────────────────────────────┘
```

- Tailscale is the only way in from outside the LAN; MagicDNS gives you the `homelab`
  hostname.
- UFW trusts `tailscale0` broadly and allows SSH from the LAN subnet as a physical-access
  fallback if Tailscale ever breaks — see `phases/06-firewall.md`.
- Traefik terminates HTTP for all web UIs and routes by hostname
  (`grafana.homelab`, etc.). Hostname resolution for those is via `/etc/hosts` entries on
  admin machines (see `phases/11-reverse-proxy-traefik.md`) until phase 15, when
  AdGuard Home takes over: a single `*.homelab` DNS rewrite, served to every tailnet
  device (phone included) via a Tailscale custom nameserver restricted to `homelab`
  (split DNS).
- Docker-published ports bypass UFW, so every stack publishes on the Tailscale IP
  only (`${TS_IP}`), AdGuard's 53 included: nothing is reachable from the LAN.

## Directory layout on the lab machine

```
~/homelab/
  monitoring/   → stacks/monitoring/docker-compose.yml
  gitea/        → stacks/gitea/docker-compose.yml
  portainer/    → stacks/portainer-dozzle/docker-compose.yml
  traefik/      → stacks/traefik/docker-compose.yml
  jellyfin/     → stacks/jellyfin/docker-compose.yml
  code-server/  → stacks/code-server/docker-compose.yml
  loki/         → stacks/loki/docker-compose.yml
  adguard/      → stacks/adguard/docker-compose.yml
  homepage/     → stacks/homepage/ (compose + config/)
  ntfy/         → stacks/ntfy/docker-compose.yml
  diun/         → stacks/diun/docker-compose.yml
  paperless/    → stacks/paperless/docker-compose.yml
  romm/         → stacks/romm/docker-compose.yml
  arr/          → stacks/arr/docker-compose.yml (Seerr, Sonarr, Radarr, Prowlarr, FlareSolverr; qBittorrent + Gluetun with the `vpn` profile)
  audiobookshelf/ → stacks/audiobookshelf/docker-compose.yml
  libation/     → server only, not in this repo yet (Audible downloads)
  obsidian/     → vault clone (see phase 09)
```

Each subdirectory holds its own `docker-compose.yml` (copied from this repo's
`stacks/`) plus any bind-mounted config/data — which is exactly what
`scripts/restic-backup.sh` backs up.
