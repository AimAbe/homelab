#!/usr/bin/env bash
# Nightly restic backup of the homelab's Compose config/data directories to an
# external USB drive. Installed as a systemd timer — see docs/phases/10-*.md.
set -euo pipefail

# Mount point of the external backup drive (see phase 10 for fstab/mount setup).
export RESTIC_REPOSITORY="/mnt/backup/restic-repo"
export RESTIC_PASSWORD_FILE="$HOME/.restic-password"

# Metrics for Prometheus, via node-exporter's textfile collector (mounted from this
# directory). Two files: last_run is rewritten on every run, success or not, by the
# EXIT trap; last_success only when every step completed.
METRICS_DIR="$HOME/homelab/monitoring/textfile"
mkdir -p "$METRICS_DIR"
RUN_START=$(date +%s)

write_metric_file() {  # name, content: write atomically so a scrape never sees half
  local tmp="$METRICS_DIR/.$1.tmp"
  printf '%s\n' "$2" > "$tmp" && chmod 644 "$tmp" && mv "$tmp" "$METRICS_DIR/$1.prom"
}

on_exit() {
  local rc=$?
  write_metric_file restic_last_run "# HELP restic_backup_last_run_timestamp_seconds When the backup script last finished.
# TYPE restic_backup_last_run_timestamp_seconds gauge
restic_backup_last_run_timestamp_seconds $(date +%s)
# HELP restic_backup_success 1 if the last run succeeded, 0 if it failed.
# TYPE restic_backup_success gauge
restic_backup_success $([ $rc -eq 0 ] && echo 1 || echo 0)
# HELP restic_backup_duration_seconds Wall time of the last run, dumps and prune included.
# TYPE restic_backup_duration_seconds gauge
restic_backup_duration_seconds $(( $(date +%s) - RUN_START ))"
}
trap on_exit EXIT

# Dump steps. A failed one is recorded and the backup carries on, so one stopped
# container can't cost every other service its nightly backup. The script still exits
# non-zero at the end, which fires BackupFailed. Steps for stacks that aren't deployed
# are skipped; a deployed stack whose container is down counts as a failure.
# Each function chains with && because `set -e` is off inside `func || ...`.
FAILURES=()
fail() { FAILURES+=("$1"); echo "FAILED: $1" >&2; }
deployed() { [ -f "$HOME/homelab/$1/docker-compose.yml" ]; }

# Gitea (phase 9): repos, database and config live in the gitea-data named volume
# under /var/lib/docker, which isn't readable here and isn't in BACKUP_PATHS. Dump it
# into ~/homelab/gitea/dump, which is. Uncompressed tar so restic can deduplicate
# unchanged repos between nights (a .zip changes every byte, every run).
dump_gitea() {
  mkdir -p "$HOME/homelab/gitea/dump" &&
  docker exec -u git gitea sh -c 'cd /tmp && rm -f /tmp/gitea-dump.tar &&
    gitea dump -c /data/gitea/conf/app.ini --type tar --file /tmp/gitea-dump.tar --tempdir /tmp' >/dev/null &&
  docker cp gitea:/tmp/gitea-dump.tar "$HOME/homelab/gitea/dump/gitea-dump.tar" &&
  docker exec gitea rm -f /tmp/gitea-dump.tar
}

# Portainer (phase 10): users and settings live in a named volume too. This copies the
# live files, so it isn't a guaranteed-consistent snapshot, but they rarely change.
# Holds password hashes and keys, hence the umask.
dump_portainer() {
  local dir="$HOME/homelab/portainer/dump"
  mkdir -p "$dir" &&
  (umask 077; docker cp portainer:/data - > "$dir/portainer-data.tar.tmp") &&
  mv "$dir/portainer-data.tar.tmp" "$dir/portainer-data.tar"
}

# Paperless (phase 19): export documents + metadata to a consistent, restorable
# snapshot first. Backing up a live Postgres data dir isn't reliably restorable, so
# the export is what actually gets backed up for Paperless.
dump_paperless() {
  docker compose -f "$HOME/homelab/paperless/docker-compose.yml" \
    exec -T webserver document_exporter ../export
}

# RomM (phase 21): same idea — dump MariaDB to a file, back up the dump, not the
# live database folder. Written to a temp name first, so a failed dump doesn't
# overwrite the last good one.
dump_romm() {
  docker compose -f "$HOME/homelab/romm/docker-compose.yml" \
    exec -T romm-db sh -c \
    'mariadb-dump -u root -p"$MARIADB_ROOT_PASSWORD" --single-transaction romm > /dump/romm.sql.tmp &&
     mv /dump/romm.sql.tmp /dump/romm.sql'
}

for service in gitea portainer paperless romm; do
  if deployed "$service"; then
    "dump_$service" || fail "$service dump"
  fi
done

# What to back up: bind-mounted config/data under ~/homelab, plus the Obsidian
# vault clone. Prometheus's own TSDB is excluded — it's high-churn and fully
# regenerable by just re-scraping, not worth the backup size/time.
BACKUP_PATHS=(
  "$HOME/homelab/gitea"
  "$HOME/homelab/portainer"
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
  # Phase 22. Books on the media drive aren't backed up either; config/ (users,
  # progress) and metadata/backups (ABS's own nightly DB backup) are.
  "$HOME/homelab/audiobookshelf"
  # Phase 23. Sonarr, Radarr and Prowlarr also keep their own scheduled backups in Backups/.
  "$HOME/homelab/arr"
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
  --exclude "*/adguard/work"         # query log, stats, downloaded filter lists; conf/ is what matters
  --exclude "*/romm/mysql"           # covered by the dump above
  --exclude "*/romm/resources"       # box art, re-downloaded by a rescan
  --exclude "*/romm/redis-data"      # task cache, regenerable
  --exclude "*/audiobookshelf/metadata/cache"  # resized covers etc., regenerable
  --exclude "*/audiobookshelf/metadata/logs"
  --exclude "*/arr/*/logs"
  --exclude "*/arr/qbittorrent/qBittorrent/logs"
  --exclude "*/arr/seerr/cache"      # images, re-downloaded
  --exclude "*/arr/*/MediaCover"     # posters, re-downloaded
)

# --json --quiet prints a single summary line, kept for the metrics below.
SUMMARY=$(restic backup --json --quiet "${EXISTING_PATHS[@]}" "${EXCLUDES[@]}" | tail -n 1)
echo "$SUMMARY"

# Retention: keep a week of dailies, a month of weeklies, half a year of monthlies.
restic forget --keep-daily 7 --keep-weekly 4 --keep-monthly 6 --prune

# Sundays: verify the repository and read back a random 5% of its data, so a failing
# drive shows up here rather than during a restore.
if [ "$(date +%u)" = 7 ]; then
  restic check --read-data-subset=5% || fail "restic check"
fi

# Everything that could be backed up has been. Stop here if any step failed: the EXIT
# trap records the failure, and last_success stays old so BackupStale can fire too.
if [ ${#FAILURES[@]} -gt 0 ]; then
  printf 'Backup finished with problems: %s\n' "$(IFS=,; echo "${FAILURES[*]}")" >&2
  exit 1
fi

SNAPSHOTS=$(restic snapshots --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')
REPO_BYTES=$(du -sb "$RESTIC_REPOSITORY" | cut -f1)
read -r DATA_ADDED FILES_NEW FILES_CHANGED BYTES_PROCESSED < <(printf '%s' "$SUMMARY" |
  python3 -c 'import json,sys; s=json.load(sys.stdin); print(s["data_added"], s["files_new"], s["files_changed"], s["total_bytes_processed"])')

write_metric_file restic_last_success "# HELP restic_backup_last_success_timestamp_seconds When a backup last completed successfully.
# TYPE restic_backup_last_success_timestamp_seconds gauge
restic_backup_last_success_timestamp_seconds $(date +%s)
# HELP restic_backup_data_added_bytes New data the last successful backup added to the repo.
# TYPE restic_backup_data_added_bytes gauge
restic_backup_data_added_bytes $DATA_ADDED
# HELP restic_backup_files_new Files new in the last successful backup.
# TYPE restic_backup_files_new gauge
restic_backup_files_new $FILES_NEW
# HELP restic_backup_files_changed Files changed in the last successful backup.
# TYPE restic_backup_files_changed gauge
restic_backup_files_changed $FILES_CHANGED
# HELP restic_backup_processed_bytes Total size of everything the last backup read.
# TYPE restic_backup_processed_bytes gauge
restic_backup_processed_bytes $BYTES_PROCESSED
# HELP restic_backup_snapshots Snapshots kept in the repo after pruning.
# TYPE restic_backup_snapshots gauge
restic_backup_snapshots $SNAPSHOTS
# HELP restic_backup_repo_size_bytes Size of the restic repository on disk.
# TYPE restic_backup_repo_size_bytes gauge
restic_backup_repo_size_bytes $REPO_BYTES"
