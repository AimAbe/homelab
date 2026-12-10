# Phase 12 — Media Server (Jellyfin)

## Goal

Self-hosted, open-source media streaming, reachable remotely over Tailscale with no
account or cloud dependency (the reason Jellyfin was chosen over Plex — see
`docs/00-architecture.md`).

## Prerequisites

- Phase 11 done (Traefik), for the `jellyfin.homelab` hostname
- An external drive for media — ideally separate from the restic backup drive so a
  large media library doesn't compete with backup space; if only one drive is
  available, partition it or accept the tradeoff consciously

## Steps

1. Mount the media drive at `/mnt/media`. With a dedicated media drive, mount it by
   UUID like the backup drive (see `scripts/restic-init.md`). Sharing the backup drive
   (the tradeoff above), keep media in a folder on it and bind-mount that folder:
   ```
   sudo mkdir -p /mnt/backup/storage/media/{movies,shows} /mnt/media
   sudo chown -R $USER: /mnt/backup/storage/media
   echo '/mnt/backup/storage/media  /mnt/media  none  bind,nofail,x-systemd.requires-mounts-for=/mnt/backup  0  0' | sudo tee -a /etc/fstab
   sudo systemctl daemon-reload && sudo mount /mnt/media
   ```
   Compose stays pointed at `/mnt/media` either way. Mount it **before** starting
   Jellyfin: if `/mnt/media` doesn't exist, Docker creates an empty root-owned
   directory there and Jellyfin sees an empty library.
2. Copy over your media library (or start adding to it directly on `/mnt/media`), e.g.
   `rsync -avP ~/Videos/Movies/ homelab:/mnt/media/movies/`.
3. Copy and start the stack:
   ```
   scp -r stacks/jellyfin homelab:~/homelab/
   ssh homelab 'cd ~/homelab/jellyfin && mkdir -p config && docker compose up -d'
   ```
   The container runs as uid 1000 with config in `./config`, so the nightly restic
   backup (which covers `~/homelab/jellyfin`) can read it. If `getent group render`
   isn't 992 on your lab, set `RENDER_GID` in `~/homelab/jellyfin/.env`.
4. Visit `http://jellyfin.homelab` from the laptop (Traefik, phase 11), complete the setup
   wizard, and point a library at `/media` (the path inside the container).
5. In Jellyfin's playback settings, enable hardware acceleration → Intel QuickSync
   (QSV) — the T480's Intel UHD 620 handles light transcoding this way; expect it to
   struggle with more than one or two simultaneous transcoded streams.

   **Pick the Intel render device.** Some T480s also have an NVIDIA MX150, whose
   `nouveau` node can take `renderD128`, Jellyfin's default. Check which is Intel:
   ```
   ssh homelab 'for d in /sys/class/drm/renderD*; do echo "$(basename $d): $(basename $(readlink $d/device/driver))"; done'
   ```
   Set the QSV device field to the `i915` one (e.g. `/dev/dri/renderD129`). To confirm
   it works: `docker exec jellyfin /usr/lib/jellyfin-ffmpeg/vainfo --display drm
   --device /dev/dri/renderD129` should list the iHD driver and H.264/HEVC profiles.

   On the phone, use `http://homelab:8096` in the Jellyfin app: the phone can't resolve
   `jellyfin.homelab` until phase 15, and the bare IP or `http://homelab` gets Traefik's
   `404 page not found` because no router matches that hostname. Port 8096 is published
   on the Tailscale IP only, like Grafana's and Gitea's.

## Verification

- A video plays back in the Jellyfin web UI.
- **Off home Wi-Fi**, a video streams from a phone or laptop over Tailscale, via
  `jellyfin.homelab` with the `/etc/hosts` entry set (phone: fall back to accessing
  Traefik directly by IP:80 with a Host header, or add a `ports:` mapping to the
  Jellyfin service temporarily, until real internal DNS exists).
- `docker exec jellyfin ls /dev/dri` shows the render device, confirming hardware
  transcoding access.

## Troubleshooting

- **No `/dev/dri` in the container**: the host kernel needs the `i915` driver loaded
  (`lsmod | grep i915`) — should be automatic on Debian with the T480's iGPU, but worth
  checking if hardware transcoding silently falls back to CPU.
- **Playback stutters remotely**: Tailscale's throughput depends on the path between
  devices (direct vs. relayed — `tailscale status` shows which); also check whether
  Jellyfin is transcoding at all versus direct-playing, in the playback session info.
- **Media not showing up in a library**: confirm the container actually sees new files
  (`docker exec jellyfin ls /media`) — a stale bind mount or wrong path is the usual
  cause.
