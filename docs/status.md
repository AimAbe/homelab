# Where the Lab Stands

**Last checked: 2026-12-29**, after the Ansible run and reboot that morning. The checks
were run on the server over SSH. Update this page whenever the lab changes, so the repo
stays a true record of what's running.

## At a glance

| | Now |
|---|---|
| Containers | 26 running, all came back by themselves after the 2026-12-29 reboot |
| Internal SSD (`/`) | 64% used, about 155 GB free |
| USB drive (Samsung T7, 1 TB, `/mnt/backup`) | 55% used, about 420 GB free (was 94% on 2026-12-28) |
| Backups | restic nightly at 03:30; new script ran by hand on 2026-12-29 with no errors, 13 snapshots |
| Alerts | none active; the USB-drive-not-mounted rule is loaded |
| Outside check | Healthchecks.io heartbeat (phase 17) |
| Docker / Tailscale | updated by the 2026-12-29 Ansible run |

## Phase by phase

| Phase | What | State |
|---|---|---|
| 0–6 | Prep, BIOS, Debian 13, hardening, SSH keys, Tailscale, firewall | Done (Oct 2026) |
| 7 | Docker + Compose | Done. Boot ordering (Docker waits for Tailscale and the media drive) verified by the 2026-12-29 reboot |
| 8 | Prometheus, Grafana, exporters | Done; the off-Wi-Fi milestone passed |
| 9 | Gitea + Obsidian Git | Laptop sync works. iPhone sync deferred (the plugin failed on the phone); laptop auto-commit not rechecked since early December |
| 10 | Portainer, Dozzle, restic, Loki + Alloy | Done. Backups now include Portainer |
| 11 | Traefik | Done |
| 12 | Jellyfin | Done (Quick Sync on the Intel iGPU) |
| 13 | tmux/neovim + code-server | Done; code-server mount fixed for Ansible runs (PR 31) |
| 14 | k3s | Not started. Deliberately last |
| 15 | AdGuard Home (split DNS for `*.homelab`) | Done. Ad blocking is off by choice (no Override DNS) |
| 16 | Homepage | Done |
| 17 | Alertmanager + ntfy, runbooks, outside heartbeat | Done; phone alerts tested |
| 18 | Diun | Done (Saturday notices to ntfy) |
| 19 | Paperless-ngx | Done |
| 20 | Ansible | First real run on 2026-12-29: dry run and full run, 0 failures. Still to do: a second run that reports `changed=0`, then the rebuild drill |
| 21 | RomM | Done. 2,840 games, none missing. PSP games stored as CSO; PSP plays in the browser over HTTPS (`tailscale serve`) |
| 22 | Audiobookshelf | Done. Audiobooks on the SSD; Humble Bundle ebooks and Audible audiobooks imported |
| 23 | Seerr, Sonarr, Radarr, Prowlarr, qBittorrent via PIA | Ready to deploy (PR 26) without qBittorrent and Gluetun, which wait for a PIA account |

## What changed in the Dec 28–29 cleanup

- **Storage:** the USB drive went from 94% to 55% full.
  - Identical book files were hardlinked, saving about 65 GiB.
  - 191 PDFs were deleted where the same book exists as EPUB or CBZ. PDFs were kept for
    technical books and for low-quality CBZs.
  - Audiobooks (378 books, 1,161 files, 244 GiB) moved from the USB drive to the SSD,
    checksum-verified, then the old copy was deleted.
  - 46 PSP games were converted from ISO to CSO, each verified byte for byte (39.7 GB
    to 30.7 GB).
- **RomM over HTTPS** for in-browser PSP (PR 29).
- **Ansible fixes** found before the first run: the Tailscale apt source conflict and
  bind-mount permissions (PR 30), and the code-server path under root (PR 31).
- **Drive-not-mounted alert** and runbook (PR 27).
- **Boot ordering** for Docker after Tailscale and the media drive (PR 24), verified by
  a real reboot.

## Known risks

- **One USB drive holds both the media and the backup repository.** Losing it loses
  both. A bigger drive box or small NAS has been priced; nothing is bought yet.
- **Audiobooks have no second copy.** They live only on the SSD, by choice, since a
  copy would use much of the space the cleanup freed. They're excluded from restic.
- **The SSD dropped out once** (2026-12-14). It hasn't happened again since the NVMe
  power-saving fix. If it does, reseat or replace it.
- **Backups are local only.** Offsite (for example Backblaze B2) is a documented future
  upgrade.

## Running on the server but not in this repo yet

- **Libation** (`~/homelab/libation`) and the Audible download script. Libation's
  config isn't in the backup list either.
- **The read-only health check script** written after the 2026-12-28 power outage.

## Open items

1. Run the Ansible playbook a second time and confirm `changed=0`.
2. Practice a restic restore, then do the Ansible rebuild drill.
3. Test the Audiobookshelf phone app: a book should resume where the laptop left off.
4. Retry Obsidian sync on the iPhone. Tailscale HTTPS certificates are now on, which may
   fix it.
5. Add the remaining 37 PSP games, which were skipped while the drive was full.
6. Use Audiobookshelf's **Match** on the books still missing covers after the Humble
   import.
7. Commit the Libation setup (without credentials) and the health check script.
8. Deploy phase 23 (PR 26) without the downloader, then turn on the `vpn` profile when a
   PIA account exists (phase 23, part 2).
9. Decide the Kubernetes approach, then phase 14.
