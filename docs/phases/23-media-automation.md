# Phase 23 — Media Automation (Seerr, Sonarr, Radarr, NZBGet, PIA)

## Goal

Keep Jellyfin's libraries organized automatically. Seerr is the page where you search
and request something. Sonarr tracks shows, Radarr tracks movies, and NZBGet
downloads from Usenet. Finished files are renamed and filed where Jellyfin looks.
NZBGet's traffic goes through your PIA VPN.

Use it for content you have the right to download.

```
Seerr ─► Sonarr, Radarr ──► internet (normal connection: metadata, indexers)
              │
              └─ send jobs to ─► NZBGet ──► Gluetun ──► PIA ──► Usenet provider
                                    │
              /mnt/media/downloads ──► imported into /mnt/media/{shows,movies}
```

Gluetun is the VPN client. NZBGet has no network of its own and borrows Gluetun's, so
if the VPN drops, NZBGet goes offline instead of using your home connection. Seerr,
Sonarr and Radarr stay off the VPN, as [Servarr recommends](https://wiki.servarr.com/vpn).

## Prerequisites

- Phase 12 done (`/mnt/media` mounted, Jellyfin running)
- Phase 15 done (DNS), for the `*.homelab` names
- A PIA subscription
- A Usenet provider account (server, port, username, password) and at least one Usenet
  indexer with an API key. NZBGet can't download anything without them.

## Steps

1. Check the drive is mounted and how much room it has, then create the folders:
   ```
   ssh homelab
   findmnt /mnt/media && df -h /mnt/media
   mkdir -p /mnt/media/{downloads,shows,movies}
   mkdir -p ~/homelab/arr/{sonarr,radarr,nzbget,seerr}
   exit
   ```
   Create them **before** the first start, or Docker makes them root-owned.
2. Copy the stack and fill in the secrets:
   ```
   scp stacks/arr/docker-compose.yml stacks/arr/.env.example homelab:~/homelab/arr/
   ssh homelab
   cd ~/homelab/arr
   cp .env.example .env && chmod 600 .env && vim .env
   ```
3. Start the VPN alone, and check it before anything uses it:
   ```
   docker compose up -d gluetun
   docker compose ps gluetun      # wait for "healthy"
   curl -s https://api.ipify.org; echo
   docker run --rm --network=container:gluetun alpine wget -qO- https://api.ipify.org; echo
   ```
   The two addresses must be **different**. If they match, stop here.
4. Start the rest: `docker compose up -d`
5. **NZBGet**, at `http://nzbget.homelab` (login from `.env`). In **Settings**:
   - *News-Servers*: your Usenet provider's details, with encryption on (usually port 563).
   - *Paths*: `MainDir` should be `/downloads`. If it isn't, set it.
   - *Categories*: check that `Series` and `Movies` exist.
   - *Download Queue*: set `DiskSpace` to `50000`, so it pauses with 50 GB left. This
     matters if the media folder shares a drive with the restic backups.

   Then save and reload.
6. **Sonarr**, at `http://sonarr.homelab`. Create the login it asks for, then in
   **Settings**:
   - *Media Management*: add the root folder `/media/shows`.
   - *Download Clients*: add NZBGet with host `gluetun`, port `6789`, the NZBGet login
     and category `Series`. The host is `gluetun`, not `nzbget`, because NZBGet lives on
     Gluetun's network.
   - *Download Clients → Remote Path Mappings*: host `gluetun`, remote path
     `/downloads/`, local path `/media/downloads/`. The two containers see the same
     folder under different names.
   - *Indexers*: add your indexer.
7. **Radarr**, at `http://radarr.homelab`: the same, with root folder `/media/movies`
   and category `Movies`.
8. **Seerr**, at `http://requests.homelab`. Do this after Sonarr and Radarr have root
   folders:
   - Choose Jellyfin, with host `jellyfin` and port `8096`, and sign in with your
     Jellyfin admin account. Turn on both libraries and scan them.
   - Add Sonarr (host `sonarr`, port `8989`) and Radarr (host `radarr`, port `7878`) with
     their API keys from **Settings → General**. Pick a quality profile and root folder,
     and mark each one as the default server.
   - Anyone with a Jellyfin account can then be given a login. Their requests wait for
     your approval unless you turn on auto-approve for them.
9. In Jellyfin, check that the libraries point at `/media/shows` and `/media/movies`,
   not at `/media` itself. Otherwise unfinished downloads show up in them.
10. Homepage tiles: copy each API key from **Settings → General** into
   `~/homelab/homepage/.env` (`HOMEPAGE_VAR_SONARR_KEY`, `HOMEPAGE_VAR_RADARR_KEY`, `HOMEPAGE_VAR_SEERR_KEY`), plus
   the NZBGet login. Copy `stacks/homepage/config/services.yaml` over, then
   `cd ~/homelab/homepage && docker compose up -d`.
11. Install the updated backup script: `scp scripts/restic-backup.sh homelab:~/bin/`

## Backups

| What | Backed up? | Why |
|---|---|---|
| `sonarr/`, `radarr/` | Yes | Settings, library lists and history. `Backups/` inside each holds the app's own scheduled backups, the safest thing to restore from |
| `seerr/` | Yes | Users, requests and settings |
| `nzbget/`, `.env` | Yes | Settings and logins (the restic repo is encrypted) |
| `logs/`, `MediaCover/` | No | Regenerable |
| `/mnt/media` | No (same as the Jellyfin media) | Large |

## Verification

- The two addresses in step 3 are different.
- `docker compose ps` shows `gluetun` as `healthy` and the other four running.
- **Test** passes on the NZBGet entry in both Sonarr and Radarr.
- A request made in Seerr shows up in Sonarr or Radarr, downloads, is imported, and
  plays in Jellyfin.
- After `docker stop gluetun`, `docker exec nzbget wget -T 5 -qO- https://api.ipify.org`
  fails. Bring it back with `docker compose up -d`.
- After the next backup, `restic ls latest | grep arr/sonarr/sonarr.db` lists the
  database.

## Troubleshooting

- **`gluetun` never becomes healthy:** `docker compose logs gluetun`. `AUTH_FAILED` means
  a wrong PIA login. A region error is followed by the valid names.
- **`nzbget.homelab` gives a 404 while Sonarr works:** the VPN is down. Traefik drops the
  route while Gluetun is unhealthy. Check its log.
- **NZBGet lost its network after Gluetun was updated:** it's still attached to the old
  container. `docker compose up -d --force-recreate nzbget`.
- **Downloads finish but aren't imported, or "path does not exist":** check the remote
  path mapping, including both trailing slashes.
- **`seerr` keeps restarting with a permission error:** Docker created its folder as root.
  `sudo chown -R 1000:1000 ~/homelab/arr/seerr`, then `docker compose up -d`.
- **Permission denied on import:** `ls -ln /mnt/media`. The folders must be owned by 1000.
- **Slow downloads:** PIA runs over OpenVPN here, which is heavy on the CPU. Try a closer
  `PIA_REGION`.
