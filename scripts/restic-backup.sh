#!/usr/bin/env bash
# Nightly restic backup of the homelab's Compose config/data directories to an
# external USB drive. Installed as a systemd timer — see docs/phases/10-*.md.
set -euo pipefail

# Mount point of the external backup drive (see phase 10 for fstab/mount setup).
export RESTIC_REPOSITORY="/mnt/backup/restic-repo"
export RESTIC_PASSWORD_FILE="$HOME/.restic-password"

# Gitea (phase 9): repos, database and config live in the gitea-data named volume
# under /var/lib/docker, which isn't readable here and isn't in BACKUP_PATHS. Dump it
# into ~/homelab/gitea/dump, which is. Uncompressed tar so restic can deduplicate
# unchanged repos between nights (a .zip changes every byte, every run).
if docker ps --format '{{.Names}}' | grep -qx gitea; then
  mkdir -p "$HOME/homelab/gitea/dump"
  docker exec -u git gitea sh -c 'cd /tmp && rm -f /tmp/gitea-dump.tar &&
    gitea dump -c /data/gitea/conf/app.ini --type tar --file /tmp/gitea-dump.tar --tempdir /tmp' >/dev/null
  docker cp gitea:/tmp/gitea-dump.tar "$HOME/homelab/gitea/dump/gitea-dump.tar"
  docker exec gitea rm -f /tmp/gitea-dump.tar
fi

# Paperless (phase 19): export documents + metadata to a consistent, restorable
# snapshot first. Backing up a live Postgres data dir isn't reliably restorable, so
# the export is what actually gets backed up for Paperless.
if [ -f "$HOME/homelab/paperless/docker-compose.yml" ]; then
  docker compose -f "$HOME/homelab/paperless/docker-compose.yml" \
    exec -T webserver document_exporter ../export
fi

# RomM (phase 21): same idea — dump MariaDB to a file, back up the dump, not the
# live database folder.
if [ -f "$HOME/homelab/romm/docker-compose.yml" ]; then
  docker compose -f "$HOME/homelab/romm/docker-compose.yml" \
    exec -T romm-db sh -c \
    'mariadb-dump -u root -p"$MARIADB_ROOT_PASSWORD" --single-transaction romm > /dump/romm.sql'
fi

# What to back up: bind-mounted config/data under ~/homelab, plus the Obsidian
# vault clone. Prometheus's own TSDB is excluded — it's high-churn and fully
# regenerable by just re-scraping, not worth the backup size/time.
BACKUP_PATHS=(
  "$HOME/homelab/gitea"
  "$HOME/homelab/monitoring"
  "$HOME/homelab/traefik"
  "$HOME/homelab/jellyfin"
  "$HOME/homelab/code-server"
  "$HOME/homelab/obsidian"
  # Added with phases 15–19 (missing directories are skipped):
  "$HOME/homelab/adguard"
  "$HOME/homelab/homepage"
  "$HOME/homelab/ntfy"
  "$HOME/homelab/diun"
  "$HOME/homelab/paperless"
  # Phase 21. The ROMs themselves live on the media drive and aren't backed up,
  # same as Jellyfin's media.
  "$HOME/homelab/romm"
)

EXISTING_PATHS=()
for p in "${BACKUP_PATHS[@]}"; do
  [ -e "$p" ] && EXISTING_PATHS+=("$p")
done

EXCLUDES=(
  --exclude "*/prometheus-data/*"
  --exclude "*/grafana-data/*"
  --exclude "*/paperless/pgdata"     # covered by the export above
  --exclude "*/paperless/redisdata"  # queue only, regenerable
  --exclude "*/ntfy/cache"           # message cache, regenerable
  --exclude "*/romm/mysql"           # covered by the dump above
  --exclude "*/romm/resources"       # box art, re-downloaded by a rescan
  --exclude "*/romm/redis-data"      # task cache, regenerable
)

restic backup "${EXISTING_PATHS[@]}" "${EXCLUDES[@]}"

# Retention: keep a week of dailies, a month of weeklies, half a year of monthlies.
restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune
