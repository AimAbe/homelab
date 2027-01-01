# ThinkPad T480 Homelab

A headless home lab built on a repurposed ThinkPad T480, accessible remotely over
Tailscale via CLI and web UIs — no port forwarding, nothing exposed to the open
internet.

**Status (2026-12-29):** phases 0–13 and 15–22 are running: 26 containers, all of
which came back by themselves after a test reboot. Ansible (phase 20) has had its first
real run; the second `changed=0` run and the rebuild drill are still to do. Phase 23
media automation is ready to deploy without its downloader, which waits for a PIA
account. Storage is under control again: a cleanup took the USB drive from
94% to 55% full. Still ahead: k3s (phase 14, deliberately last) and the
[future projects](#future-projects). Details, risks and open items:
[`docs/status.md`](docs/status.md).

This repo is both the runbook and the record of what's running on the machine: the
phases explain how each piece was built, and changes to the lab are committed here.

## Goals

- Docker / container practice
- Kubernetes learning (k3s, later — deliberately last)
- Observability & DevOps practice (Prometheus + Grafana)
- Self-hosted apps
- A coding/dev environment reachable over SSH
- Media server (Jellyfin)
- Remote access to an Obsidian vault
- Internal DNS + ad blocking (AdGuard Home) and a start page (Homepage)
- Alerting to my phone (Alertmanager + ntfy) and image update notices (Diun)
- A searchable document archive (Paperless-ngx)
- An organized game ROM library with in-browser play (RomM)
- Audiobooks, podcasts and ebooks with synced progress (Audiobookshelf)
- Show and movie requests and library management (Seerr, Sonarr, Radarr, Prowlarr)
- Infrastructure as code (Ansible)

## Architecture at a glance

See [`docs/00-architecture.md`](docs/00-architecture.md) for the full decisions table
and rationale. Short version:

| Layer | Choice |
|---|---|
| Base OS | Debian 13, minimal, no desktop |
| Remote access | Tailscale + SSH (keys only) |
| Containers | Docker + Docker Compose |
| Reverse proxy | Traefik |
| Observability | Prometheus, Grafana, node_exporter, cAdvisor, Loki |
| Obsidian sync | Gitea + Obsidian Git plugin |
| Media | Jellyfin |
| Books | Audiobookshelf (audiobooks on the SSD; podcasts and ebooks on the USB drive) |
| Dev environment | tmux + neovim over SSH, plus code-server |
| Backups | restic → external USB drive (nightly, 03:30) |
| Internal DNS | AdGuard Home (`*.homelab` on every Tailscale device) |
| Dashboard | Homepage |
| Alerting | Prometheus rules → Alertmanager → ntfy (phone), with runbooks |
| Outside check | cron heartbeat → Healthchecks.io, for when the lab itself is down |
| Update notices | Diun → ntfy |
| Documents | Paperless-ngx |
| Game library | RomM (in-browser play; HTTPS via `tailscale serve` for PSP) |
| Config management | Ansible (`ansible/`) |
| Media automation | Seerr, Sonarr, Radarr, Prowlarr; qBittorrent via PIA is off until there's an account |
| Kubernetes | k3s (after a month+ of Compose-only operation) |

## How to use this repo

1. Work through `docs/phases/` in the order given by the pacing schedule (phases
   15–23 were added later, so they come *before* k3s even though they're numbered
   after it). Each phase is Goal → Prerequisites → Steps → Verification →
   Troubleshooting.
2. Follow the suggested cadence in [`docs/pacing-schedule.md`](docs/pacing-schedule.md)
   rather than rushing — especially don't jump to k3s (phase 14) early.
3. Compose stacks referenced by the phase docs live in `stacks/<name>/docker-compose.yml`
   — copy each to the lab machine (e.g. `~/homelab/<name>/`) when you reach that phase.
4. Want to know what's actually running? [`docs/status.md`](docs/status.md) is kept
   up to date with the server.
5. Hit a snag? Check [`docs/troubleshooting.md`](docs/troubleshooting.md) first.
6. An alert fired? [`docs/runbooks.md`](docs/runbooks.md) has one section per alert.
7. After phase 20, deploy with Ansible (`ansible/`) instead of `scp`.

## Future projects

Not part of the phase plan yet — pick these up after the Compose consolidation stretch.

- **homelab-agent** — a phone-accessible conversational AI agent backed by an MCP
  server on the lab. Plan: [`docs/future/homelab-agent.md`](docs/future/homelab-agent.md);
  starter stack: [`stacks/homelab-agent/`](stacks/homelab-agent/).
- **Kubernetes approach (undecided)** — a laptop sandbox (kind/k3d) now, and/or k3s
  alongside Compose on the lab later instead of phase 14's stop-everything approach.
  Options and decision criteria: [`docs/future/kubernetes-options.md`](docs/future/kubernetes-options.md).
- **Observability lakehouse on Databricks** — export Prometheus metrics and Loki logs
  to Databricks Free Edition, process them bronze → silver → gold, and deploy the
  pipeline, dashboard and alerts from GitHub Actions. Plan:
  [`docs/future/databricks-lakehouse.md`](docs/future/databricks-lakehouse.md).

## The milestone

Get off your home Wi-Fi (e.g. use a phone hotspot) and load `http://homelab:3000` (or,
once phase 11 is done, `http://grafana.homelab`). If Grafana renders, you have a
genuinely remote-accessible lab.

## Caveat

These docs describe a common home-lab architecture and starter configs, refined through
conversation with Claude — not vetted by an infrastructure professional. Cross-check
version-sensitive install steps (Tailscale, Docker, k3s, Traefik, Helm charts) against
current official docs before running them, since commands and recommended practices
change over time.
