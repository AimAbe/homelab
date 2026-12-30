# Phase 21 — RomM (Game ROM Library)

## Goal

One organized, browsable library for your game ROMs (dumps of games you own) at
`http://romm.homelab`. RomM scans a folder per console, matches each file against
online databases, pulls in box art and descriptions, and lets you play many older
systems right in the browser. Saves and save states are stored on the lab.

On the DevOps side it's a second database-backed app after Paperless, so it repeats
the patterns that matter: secrets in `.env`, a pinned database version, a healthcheck
the app waits on, and a backup that dumps the database instead of copying live files.

## Prerequisites

- Phase 12 done: the media drive is mounted at `/mnt/media`
- Phase 15 done (DNS), for `romm.homelab` on every device
- Phase 10 backups working. ROM files can be re-copied, but your saves can't.
- Optional, for better box art and descriptions: free accounts with the metadata
  providers listed in `stacks/romm/.env.example`. RomM works without them, using
  hash matching only.

## How the library is organized

RomM expects one folder per console, named with RomM's platform names (the
"Supported Platforms" list in RomM's docs). Matching ignores case, and the
folder names used by Batocera, RetroBat and ES-DE work too.

```
/mnt/media/games/
├─ roms/
│  ├─ nes/
│  │  └─ Super Mario Bros. 3 (USA).nes
│  ├─ snes/
│  ├─ gb/
│  ├─ gba/
│  ├─ n64/
│  ├─ genesis/
│  └─ ps/
│     └─ Final Fantasy VII (USA)/        ← multi-disc game: one folder
│        ├─ Final Fantasy VII (USA) (Disc 1).chd
│        ├─ Final Fantasy VII (USA) (Disc 2).chd
│        └─ manual/                       ← extras get shown as tags
└─ bios/
   └─ ps/
      └─ scph1001.bin                     ← only for systems that need firmware
```

House rules, so the library stays tidy as it grows:

- **Name files the way No-Intro / Redump do:** `Title (Region).ext`. Matching works
  best with clean names, and it keeps duplicates obvious.
- **One folder per multi-file game.** Discs, patches, translations, manuals and DLC go
  inside it, in subfolders named `patch`, `translation`, `manual`, `dlc`, `hack` and so
  on. RomM shows those as tags.
- **Compress disc images to `.chd`** (`chdman` from MAME) to save space on the drive.
  PSP is the exception: store PSP games as `.cso` (made with `maxcso`), which the
  in-browser PSP emulator plays. Converting the library's 46 PSP games took them from
  39.7 GB to 30.7 GB.
- **Organize the rest in RomM itself:** favourites, collections ("Played with the
  kids", "Finished"), and per-game notes. Those live in the database, so the folder
  layout stays simple.

## Steps

1. Create the library folders on the media drive:
   ```
   ssh homelab
   mkdir -p /mnt/media/games/bios /mnt/media/games/roms/{nes,snes,gb,gba,n64,genesis,ps}
   ```
2. Copy your ROMs in, one console folder at a time (from your laptop over Tailscale):
   ```
   rsync -avh --progress ~/ROMs/snes/ homelab:/mnt/media/games/roms/snes/
   ```
3. Copy the stack, create secrets, and start it:
   ```
   scp -r stacks/romm homelab:~/homelab/
   ssh homelab
   cd ~/homelab/romm
   mkdir -p mysql db-dump assets config resources redis-data   # before first start
   cp .env.example .env && chmod 600 .env && vim .env
   docker compose up -d
   ```
   Both containers run as uid 1000, so every folder (saves included) stays owned by
   you and readable by the nightly backup. Create the folders **before** the first
   start, or Docker makes them root-owned and MariaDB can't write.
   `romm` waits for the database's healthcheck, so the first start takes a minute.
   Watch it with `docker compose ps` and `docker compose logs -f romm`.
4. Open `http://romm.homelab` and create the admin account in the setup wizard.
5. Run a scan (**Scan** in the sidebar). Start with **New platforms**. Once your
   metadata keys are in, run **Complete rescan** to pull in the art.
6. Fix anything matched wrongly: open the game, then **Match** and search by hand.
   Unmatched files usually have a messy name. Renaming the file fixes most of them.
7. Add RomM to Homepage: copy `stacks/homepage/config/services.yaml` to the lab
   (the RomM tile is enabled there), then restart Homepage.
8. The backup script (`scripts/restic-backup.sh`) already dumps RomM's database before
   each backup once `~/homelab/romm` exists. Test the dump by hand once:
   `docker compose exec -T romm-db sh -c 'mariadb-dump -u root -p"$MARIADB_ROOT_PASSWORD" --single-transaction romm > /dump/romm.sql'`
9. HTTPS, needed for PSP in the browser. Its emulator uses threads, which browsers only
   allow on secure pages. In the Tailscale admin console, under **DNS**, enable **HTTPS
   Certificates** (this puts the machine's name in a public certificate log). Then, on
   the lab:
   ```
   sudo tailscale serve --bg --https=443 http://127.0.0.1:8091
   ```
   RomM is now also at `https://homelab.<your-tailnet>.ts.net`, for devices on your
   tailnet only. The setting survives reboots, but a rebuilt lab needs it again: Ansible
   doesn't set it. To undo it: `sudo tailscale serve --https=443 off`.

## Backups

| What | Backed up? | Why |
|---|---|---|
| `assets/` (saves, save states) | Yes | Can't be recreated |
| `config/` | Yes | Small, hand-edited |
| `db-dump/romm.sql` | Yes | Collections, favourites, notes, matches. Written by `mariadb-dump` just before each backup |
| `mysql/` | No | A live database folder isn't reliably restorable; the dump is |
| `resources/`, `redis-data/` | No | Re-downloaded or rebuilt by a rescan |
| `/mnt/media/games` | No (same as the Jellyfin media) | Large and re-copyable. Keep your original copies somewhere else |

## Verification

- `docker compose ps` shows `romm-db` as `healthy` and `romm` as running
- `http://romm.homelab` loads on your phone, off Wi-Fi
- A scan finds every console folder, and most games show box art
- A game plays in the browser, and its save is still there after
  `docker compose restart romm`
- `https://homelab.<your-tailnet>.ts.net` loads RomM, and a PSP game plays there
- After a backup run, `restic ls latest | grep romm.sql` lists the dump

## Troubleshooting

- **A console folder isn't picked up:** its name doesn't match a RomM platform name.
  Rename it, or map your name in `config/config.yml` under `system.platforms`.
- **RomM refuses to start, complaining about the folder structure:** something in
  `/mnt/media/games` looks like the other layout (`snes/roms/`). Use the
  `roms/<console>/` layout shown above.
- **`romm` keeps restarting:** `docker compose logs romm-db`. Usually `.env` has a
  different `ROMM_DB_PASSWORD` than the one the database was first created with. If
  you haven't added anything yet, `docker compose down`, delete `mysql/`, and start
  again.
- **No box art:** no metadata keys in `.env`, or `docker compose up -d` wasn't re-run
  after adding them. Hasheous alone matches games but brings little art.
- **A game won't play in the browser:** not every system has an in-browser core, and
  PlayStation needs its BIOS in `bios/ps/`.
- **A PSP game says it needs HTTPS:** open RomM at its `https://` address (step 9), not
  `http://romm.homelab`.
