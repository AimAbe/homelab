# Phase 23 — Media Automation (Seerr, Sonarr, Radarr, Prowlarr, qBittorrent, PIA)

## Goal

Keep Jellyfin's libraries organized automatically. Seerr is the page where you search
and request something. Sonarr tracks shows, Radarr tracks movies, Prowlarr supplies them
with places to search, and qBittorrent downloads. Finished files are renamed and filed
where Jellyfin looks. qBittorrent's traffic goes through your PIA VPN.

Use it for content you have the right to download. Torrents also upload to other people
while they run, and a VPN doesn't change what's legal.

```
Seerr ─► Sonarr, Radarr ─► Prowlarr ─► search sources (normal connection)
              │
              └─ send jobs to ─► qBittorrent ──► Gluetun ──► PIA ──► peers
                                      │
                /mnt/media/downloads ──► imported into /mnt/media/{shows,movies}
```

Gluetun is the VPN client. qBittorrent has no network of its own and borrows Gluetun's,
so if the VPN drops, qBittorrent goes offline instead of using your home connection. The
others stay off the VPN, as [Servarr recommends](https://wiki.servarr.com/vpn).

## Prerequisites

- Phase 12 done (`/mnt/media` mounted, Jellyfin running)
- Phase 15 done (DNS), for the `*.homelab` names
- A PIA subscription
- At least one search source (indexer) to add to Prowlarr

## Steps

1. Check the drive is mounted and how much room it has, then create the folders:
   ```
   ssh homelab
   findmnt /mnt/media && df -h /mnt/media
   mkdir -p /mnt/media/{downloads,shows,movies}
   mkdir -p ~/homelab/arr/{sonarr,radarr,prowlarr,qbittorrent,seerr}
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
5. **qBittorrent**, at `http://qbittorrent.homelab`. The user is `admin`, and the first
   password is in the log: `docker compose logs qbittorrent | grep -i password`. In
   **Tools → Options**:
   - *Web UI*: set your own username and password now. Until you do, every restart makes
     a new temporary one.
   - *Downloads*: set the default save path to `/media/downloads`. The preset path is
     inside the container, where Sonarr and Radarr can't see it.
   - *BitTorrent*: limit active downloads (3 is plenty) and set a seeding limit, by ratio
     or time, that **stops** the torrent. Sonarr and Radarr can then clean it up.
6. **Sonarr**, at `http://sonarr.homelab`. Create the login it asks for, then in
   **Settings**:
   - *Media Management*: add the root folder `/media/shows`. Under advanced settings,
     check that hardlinks are on.
   - *Download Clients*: add qBittorrent with host `gluetun`, port `8080`, the login from
     step 5 and category `tv`. The host is `gluetun`, not `qbittorrent`, because
     qBittorrent lives on Gluetun's network.
7. **Radarr**, at `http://radarr.homelab`: the same, with root folder `/media/movies`
   and category `movies`.
8. **Prowlarr**, at `http://prowlarr.homelab`. Create the login, then:
   - *Indexers*: add the sources you want to search.
   - *Settings → Apps*: add Sonarr and Radarr. The Prowlarr server is
     `http://prowlarr:9696`, and the app servers are `http://sonarr:8989` and
     `http://radarr:7878`. Each API key is in that app's **Settings → General**. Prowlarr
     then copies its indexers into both.
9. **Seerr**, at `http://requests.homelab`. Do this after Sonarr and Radarr have root
   folders:
   - Choose Jellyfin, with host `jellyfin` and port `8096`, and sign in with your
     Jellyfin admin account. Turn on both libraries and scan them.
   - Add Sonarr (host `sonarr`, port `8989`) and Radarr (host `radarr`, port `7878`) with
     their API keys. Pick a quality profile and root folder, and mark each one as the
     default server.
   - Anyone with a Jellyfin account can then be given a login. Their requests wait for
     your approval unless you turn on auto-approve for them.
10. In Jellyfin, check that the libraries point at `/media/shows` and `/media/movies`,
    not at `/media` itself. Otherwise unfinished downloads show up in them.
11. Homepage tiles: put the API keys for Sonarr, Radarr, Prowlarr and Seerr, plus the
    qBittorrent login, in `~/homelab/homepage/.env` (names are in
    `stacks/homepage/.env.example`). Copy `stacks/homepage/config/services.yaml` over, then
    `cd ~/homelab/homepage && docker compose up -d`.
12. Install the updated backup script: `scp scripts/restic-backup.sh homelab:~/bin/`

**Watch the disk.** qBittorrent doesn't stop when the drive gets low. If the media folder
shares a drive with the restic backups, a full drive breaks those too. The DiskSpaceLow
alert fires at 15% free: pause qBittorrent when it does.

## Backups

| What | Backed up? | Why |
|---|---|---|
| `sonarr/`, `radarr/`, `prowlarr/` | Yes | Settings, library lists and history. `Backups/` inside each holds the app's own scheduled backups, the safest thing to restore from |
| `seerr/` | Yes | Users, requests and settings |
| `qbittorrent/`, `.env` | Yes | Settings and logins (the restic repo is encrypted) |
| `logs/`, `MediaCover/` | No | Regenerable |
| `/mnt/media` | No (same as the Jellyfin media) | Large |

## Verification

- The two addresses in step 3 are different.
- `docker compose ps` shows `gluetun` as `healthy` and the other five running.
- **Test** passes on the qBittorrent entry in both Sonarr and Radarr, and Prowlarr's
  indexers show up in both.
- A request made in Seerr shows up in Sonarr or Radarr, downloads, is imported, and
  plays in Jellyfin.
- After `docker stop gluetun`, `docker exec qbittorrent curl -m 5 https://api.ipify.org`
  fails. Bring it back with `docker compose up -d`.
- After the next backup, `restic ls latest | grep arr/sonarr/sonarr.db` lists the
  database.

## Troubleshooting

- **`gluetun` never becomes healthy:** `docker compose logs gluetun`. `AUTH_FAILED` means
  a wrong PIA login. A region error is followed by the valid names.
- **`qbittorrent.homelab` gives a 404 while Sonarr works:** the VPN is down. Traefik drops the
  route while Gluetun is unhealthy. Check its log.
- **qBittorrent lost its network after Gluetun was updated:** it's still attached to the old
  container. `docker compose up -d --force-recreate qbittorrent`.
- **Downloads finish but aren't imported, or "path does not exist":** qBittorrent's save
  path isn't `/media/downloads` (step 5).
- **Imports use double the space:** hardlinks aren't working. The drive needs a Linux
  filesystem such as ext4 (`findmnt -no FSTYPE -T /mnt/media`); exFAT can't do them.
- **`seerr` keeps restarting with a permission error:** Docker created its folder as root.
  `sudo chown -R 1000:1000 ~/homelab/arr/seerr`, then `docker compose up -d`.
- **Permission denied on import:** `ls -ln /mnt/media`. The folders must be owned by 1000.
- **Slow downloads:** first check that the torrent has seeders. PIA also runs over OpenVPN
  here, which is heavy on the CPU, and no port is forwarded, so fewer peers can connect to
  you. Try a closer `PIA_REGION`.
