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
- A PIA subscription, for part 2 only
- At least one search source (indexer) to add to Prowlarr

## Part 1: everything except the downloader

No PIA account needed. You can search, request and organize, but nothing downloads until
part 2.

1. Check the drive is mounted and how much room it has, then create the folders:
   ```
   ssh homelab
   findmnt /mnt/media && df -h /mnt/media
   mkdir -p /mnt/media/{downloads,shows,movies}
   mkdir -p ~/homelab/arr/{sonarr,radarr,prowlarr,qbittorrent,seerr}
   exit
   ```
   Create them **before** the first start, or Docker makes them root-owned.
2. Copy the stack and start it. It needs no `.env` yet:
   ```
   scp stacks/arr/docker-compose.yml stacks/arr/.env.example homelab:~/homelab/arr/
   ssh homelab
   cd ~/homelab/arr && docker compose up -d
   docker compose ps      # five containers: seerr, sonarr, radarr, prowlarr, flaresolverr
   ```
3. **Sonarr**, at `http://sonarr.homelab`. Create the login it asks for, then in
   **Settings → Media Management** add the root folder `/media/shows`. Under advanced
   settings, check that hardlinks are on.
4. **Radarr**, at `http://radarr.homelab`: the same, with root folder `/media/movies`.
5. **Prowlarr**, at `http://prowlarr.homelab`. Create the login, then:
   - *Indexers*: add the sources you want to search.
   - *Settings → Apps*: add Sonarr and Radarr. The Prowlarr server is
     `http://prowlarr:9696`, and the app servers are `http://sonarr:8989` and
     `http://radarr:7878`. Each API key is in that app's **Settings → General**. Prowlarr
     then copies its indexers into both.
   - *Only if an indexer's test fails with a Cloudflare error*: in **Settings →
     Indexers**, add a **FlareSolverr** proxy with host `http://flaresolverr:8191/` and
     the tag `flaresolverr`, then put the same tag on that indexer. Without a matching tag
     it isn't used. It doesn't always work; if the test still fails, pick another indexer.
6. **Seerr**, at `http://requests.homelab`. Do this after Sonarr and Radarr have root
   folders:
   - Choose Jellyfin, with host `jellyfin` and port `8096`, and sign in with your
     Jellyfin admin account. Turn on both libraries and scan them.
   - Add Sonarr (host `sonarr`, port `8989`) and Radarr (host `radarr`, port `7878`) with
     their API keys. Pick a quality profile and root folder, and mark each one as the
     default server.
   - Anyone with a Jellyfin account can then be given a login. Their requests wait for
     your approval unless you turn on auto-approve for them.
7. In Jellyfin, check that the libraries point at `/media/shows` and `/media/movies`,
   not at `/media` itself. Otherwise unfinished downloads show up in them.
8. Homepage tiles: put the API keys for Sonarr, Radarr, Prowlarr and Seerr in
   `~/homelab/homepage/.env` (names are in `stacks/homepage/.env.example`). Copy
   `stacks/homepage/config/services.yaml` to `~/homelab/homepage/config/`, then
   `cd ~/homelab/homepage && docker compose up -d`.
9. Install the updated backup script: `scp scripts/restic-backup.sh homelab:~/bin/`

Until part 2, Sonarr and Radarr warn that no download client is available, and approved
requests just wait. That's expected.

## Part 2: the downloader, once you have PIA

1. Fill in the secrets. `COMPOSE_PROFILES=vpn` in that file is what turns on Gluetun and
   qBittorrent:
   ```
   ssh homelab
   cd ~/homelab/arr
   cp .env.example .env && chmod 600 .env && vim .env
   ```
2. Refresh the PIA server list, then start the VPN alone and check it before anything
   uses it. The list built into the image can be months old, with addresses PIA no longer
   uses:
   ```
   docker compose run --rm --no-deps gluetun update -enduser -providers "private internet access"
   docker compose up -d gluetun
   docker compose ps gluetun      # wait for "healthy"
   curl -s https://api.ipify.org; echo
   docker run --rm --network=container:gluetun alpine wget -qO- https://api.ipify.org; echo
   ```
   The two addresses must be **different**. If they match, stop here. From then on,
   Gluetun refreshes the list itself after every 24 hours of uptime (`UPDATER_PERIOD`).
3. Start the rest: `docker compose up -d`
4. **qBittorrent**, at `http://qbittorrent.homelab`. The user is `admin`, and the first
   password is in the log: `docker compose logs qbittorrent | grep -i password`. In
   **Tools → Options**:
   - *Web UI*: set your own username and password now. Until you do, every restart makes
     a new temporary one.
   - *Downloads*: set the default save path to `/media/downloads`. The preset path is
     inside the container, where Sonarr and Radarr can't see it.
   - *BitTorrent*: limit active downloads (3 is plenty) and set a seeding limit, by ratio
     or time, that **stops** the torrent. Sonarr and Radarr can then clean it up.
5. Connect it. In **Sonarr → Settings → Download Clients**, add qBittorrent with host
   `gluetun`, port `8080`, the login from step 4 and category `tv`. Do the same in
   **Radarr** with category `movies`. The host is `gluetun`, not `qbittorrent`, because
   qBittorrent lives on Gluetun's network.
6. Homepage: uncomment the qBittorrent tile in `stacks/homepage/config/services.yaml`, add
   its login to `~/homelab/homepage/.env`, and copy the file over as in part 1.
7. Requests made during part 1 aren't searched for again by themselves. Open each one in
   Sonarr or Radarr and run a search.

To turn the downloader off again: `docker compose stop qbittorrent gluetun`, then remove
the `COMPOSE_PROFILES` line from `.env`.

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

Part 1:

- `docker compose ps` shows five containers running, with `seerr` as `healthy`.
- Prowlarr's **Test** passes for both Sonarr and Radarr, and its indexers show up in both.
- A request made in Seerr shows up in Sonarr or Radarr.
- After the next backup, `restic ls latest | grep arr/sonarr/sonarr.db` lists the
  database.

Part 2:

- The two addresses in step 2 are different.
- `docker compose ps` shows seven containers, with `gluetun` as `healthy`.
- **Test** passes on the qBittorrent entry in both Sonarr and Radarr.
- A request downloads, is imported, and plays in Jellyfin.
- After `docker stop gluetun`, `docker exec qbittorrent curl -m 5 https://api.ipify.org`
  fails. Bring it back with `docker compose up -d`, then run the same `curl` again. If it
  still fails, see "qBittorrent lost its network" below.

## Troubleshooting

- **`gluetun` and `qbittorrent` don't start, with no error:** `COMPOSE_PROFILES=vpn` is
  missing from `~/homelab/arr/.env`.
- **`gluetun` never becomes healthy:** `docker compose logs gluetun`. `AUTH_FAILED` means
  a wrong PIA login. A region error is followed by the valid names.
- **`gluetun` logs `TLS key negotiation failed to occur within 60 seconds`:** most likely
  its server list is out of date. The automatic refresh goes through the VPN, so it can't
  help here. Refresh the list by hand over the normal connection, then restart:
  ```
  cd ~/homelab/arr
  docker compose run --rm --no-deps gluetun update -enduser -providers "private internet access"
  docker compose restart gluetun
  ```
- **`qbittorrent.homelab` gives a 404 while Sonarr works:** the VPN is down. Traefik drops the
  route while Gluetun is unhealthy. Check its log.
- **qBittorrent lost its network after Gluetun restarted or was updated:** it's still
  attached to Gluetun's old network. This can also follow a reboot, or a `docker compose up`
  that ends with `dependency failed to start: container gluetun is unhealthy`. Nothing
  leaks; downloads just stop. Wait for `gluetun` to be `healthy`, then run
  `docker compose up -d --force-recreate qbittorrent`. Settings and login are kept.
- **Downloads finish but aren't imported, or "path does not exist":** qBittorrent's save
  path isn't `/media/downloads` (part 2, step 4).
- **Imports use double the space:** hardlinks aren't working. The drive needs a Linux
  filesystem such as ext4 (`findmnt -no FSTYPE -T /mnt/media`); exFAT can't do them.
- **`seerr` keeps restarting with a permission error:** Docker created its folder as root.
  `sudo chown -R 1000:1000 ~/homelab/arr/seerr`, then `docker compose up -d`.
- **Permission denied on import:** `ls -ln /mnt/media`. The folders must be owned by 1000.
- **Slow downloads:** first check that the torrent has seeders. PIA also runs over OpenVPN
  here, which is heavy on the CPU, and no port is forwarded, so fewer peers can connect to
  you. Try a closer `PIA_REGION`.
