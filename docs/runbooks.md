# Runbooks

One section per alert in `stacks/monitoring/alerts.yml`. Tapping an ntfy alert opens
its section. Each one follows the same shape: **what it means → check → fix →
afterwards**. When an alert fires and the runbook didn't help, update it. That's the
habit worth building.

Handy everywhere: `http://home.homelab` (status), `http://dozzle.homelab` (logs),
`http://grafana.homelab` (history), `http://alerts.homelab` (silence an alert while
you work).

---

## TargetDown

**Means:** Prometheus can't scrape an exporter. You're blind to that part of the lab.

**Check:**
1. `docker ps -a --filter name=<job>` — is the exporter container running?
2. `docker logs <container> --tail 50`
3. If `job="node-exporter"` or `cadvisor` and the container is up: are they still on
   the `monitoring` network? `docker network inspect monitoring`

**Fix:** `cd ~/homelab/monitoring && docker compose up -d`. If it's restart-looping,
see [ContainerRestarting](#containerrestarting).

**Afterwards:** if you don't know why it stopped, look at `journalctl -u docker` around
the time it fired.

---

## DiskSpaceLow

**Means:** a filesystem is under 15% free (warning) or 5% (critical).

**Check:**
1. Which mount? It's in the alert (`/` or `/mnt/media`).
2. `/`: `docker system df`, then `sudo du -xh / --max-depth=2 | sort -h | tail -20`
3. `/mnt/media`: `du -sh /mnt/media/*`

**Fix (`/`):**
- `docker image prune -a` (removes images not used by any container)
- `docker builder prune`
- Check Loki/Prometheus retention if their volumes are large
- `sudo journalctl --vacuum-time=14d`

**Fix (`/mnt/media`):** delete or move media. That's a human decision.

**Afterwards:** if the same thing fills up again, add retention for it instead of
cleaning by hand.

---

## DriveNotMounted

**Means:** `/mnt/backup` or `/mnt/media` has been unmounted for 2+ minutes. They're the
same USB drive (`/mnt/media` is a bind mount of a folder on it), so expect both.
Audiobookshelf, RomM and Jellyfin keep running, and can look healthy, with no files.
Backups can't run.

**Until it's fixed:** no library scans or "remove missing" cleanups, and don't copy
anything into `/mnt/media`: it would land on the SSD.

**Check:**
1. The drive itself: power, light, cable. A power cut can drop it while the T480 stays
   up on battery (likely what happened on 2026-12-28).
2. `lsblk -f`: is the drive listed? Note its partition, which may no longer be `sda1`.
3. `sudo journalctl -k --since today | grep -iE 'usb|sd[a-z]|I/O error'`: when and why it
   dropped.

**Fix:** once `lsblk` lists it, either reboot (simplest, worked on 2026-12-28), or:
1. `docker stop audiobookshelf romm jellyfin homepage`
2. `findmnt /mnt/backup /mnt/media` must print nothing. Then `sudo fsck /dev/<partition>`.
   If it says the device is in use, stop and reboot instead.
3. `sudo mount /mnt/backup && sudo mount /mnt/media`
4. `docker start audiobookshelf romm jellyfin homepage`. The restart matters: a running
   container keeps its old, dead view of the drive.

**Afterwards:** `docker exec jellyfin ls /media` lists real folders. If the drive was out
overnight, run `sudo systemctl start restic-backup.service`. If it drops again without a
power cut, check it with `smartctl`.

---

## HighMemoryUsage

**Means:** over 90% of 16 GB in use for 10+ minutes. Swapping or the OOM killer may
follow.

**Check:**
1. Grafana → cAdvisor dashboard: which container grew?
2. `docker stats --no-stream --format "table {{.Name}}\t{{.MemUsage}}" | sort -k2 -h`
3. Usual suspects: Paperless during a big OCR batch, Jellyfin transcoding, k3s if it's
   running.

**Fix:** restart the offender (`docker restart <name>`). If it's expected load (an OCR
batch), let it finish. If it's chronic, add a `mem_limit` to that service.

**Afterwards:** check `dmesg | grep -i oom` to see whether anything was killed.

---

## HighCpuUsage

**Means:** CPU over 90% averaged for 15 minutes.

**Check:** `docker stats`, then `htop` on the host. Usually Jellyfin transcoding (is
QuickSync on? See phase 12) or Paperless OCR.

**Fix:** stop the runaway, or accept it if it's a known batch job. Repeated alerts
during normal Jellyfin use mean transcoding is falling back to CPU.

---

## HighTemperature

**Means:** a sensor has been above 85°C for 5 minutes. Laptops with the lid closed run
hot.

**Check:** `sensors` (package `lm-sensors`). Is CPU load also high?

**Fix:**
- Short-term: reduce load (see HighCpuUsage).
- Physical: make sure the vents aren't blocked. Stand the T480 on its edge or prop the
  back up. Clean the fan.
- If chronic: consider repasting the CPU (a common T480 fix).

---

## CriticalContainerMissing

**Means:** one of the containers worth paging on (traefik, adguard, jellyfin, ntfy,
gitea, paperless) isn't running.

**Check:**
1. `docker ps -a --filter name=<name>`: exited? Never created?
2. `docker logs <name> --tail 100`
3. Was it a deliberate `docker compose down`? Then silence the alert in Alertmanager
   next time *before* doing maintenance.

**Fix:** `cd ~/homelab/<stack> && docker compose up -d`, then confirm it in Homepage.

**Impact notes:**
- **adguard down** means `*.homelab` names stop resolving on every tailnet device.
  Normal internet DNS keeps working, because of split DNS (phase 15). Plain
  `homelab` may stop resolving too; if so, use the lab's Tailscale IP.
- **traefik down** means all `*.homelab` URLs fail, but direct ports still work:
  Grafana `homelab:3000`, Gitea `homelab:3001`, Jellyfin `homelab:8096`. (`homelab:8080`
  is Traefik's own dashboard, so it's down too.)
- **ntfy down** means *you won't get alerts at all*, including this one. Check Homepage
  occasionally.

---

## ContainerRestarting

**Means:** a container restarted more than twice in 15 minutes (crash loop).

**Check:** `docker logs <name> --tail 200`. The error just before each restart is the
answer, usually a bad config, a missing `.env` value, a full disk, or a dependency
(database) that isn't up.

**Fix:** fix the cause. Don't just keep restarting. If a recent update broke it,
roll back by pinning the previous image tag in the compose file.

**Afterwards:** if an update caused it, write that down in the Diun routine notes.

---

## BackupStale

Also covers **BackupFailed**.

**Means:** the nightly restic backup hasn't succeeded in 36 hours (BackupStale), or
its last run exited with an error (BackupFailed). New changes aren't protected.

**Check:**
1. `journalctl -u restic-backup.service -n 50`: the error is near the end.
2. `findmnt /mnt/backup`: is the drive mounted? If it was unplugged, the service
   refuses to start (`RequiresMountsFor`), and the journal says so.
3. `systemctl list-timers restic-backup.timer`: is the timer still scheduled?
4. `cat ~/homelab/monitoring/textfile/*.prom`: what the script last reported.

**Fix:**
- Drive unplugged: plug it in, `sudo mount /mnt/backup`.
- "repository is already locked": see `docs/troubleshooting.md`.
- A dump step failed (Gitea, Portainer, Paperless, RomM): the journal says
  `FAILED: <name> dump`. That container is probably down or renamed. Everything else
  was still backed up. Fix it, then run the backup by hand.
- `FAILED: restic check`: the repository may be damaged. Run `restic check` by hand, and
  check the drive with `smartctl` before trusting old snapshots.

Then run it now rather than waiting for tonight:
`sudo systemctl start restic-backup.service`.

**Afterwards:** `restic snapshots` shows a new snapshot, and the Backups dashboard's
"Last success" panel resets.

---

## Outside check (Healthchecks.io)

**Means:** this one comes from Healthchecks.io, not Alertmanager. Either the pings
stopped for 15 minutes (server, SSD, power or internet down), or the script reported a
failure. Don't expect a matching ntfy alert, since ntfy may be down too.

**Check:**
1. The check's event log on healthchecks.io: a failure ping says what broke.
2. `ping homelab`, then `ssh homelab`. No ping: check power and the internet connection.
3. Ping works but SSH resets, or commands give `Input/output error`: the SSD has
   dropped out. See `docs/troubleshooting.md`.
4. SSH works: `journalctl -t heartbeat -n 20`, then run `~/bin/heartbeat.sh` by hand.

**Fix:** a stopped container: `docker compose up -d` in its stack. SSD dropout: full
power-off, as described in the troubleshooting table.

**Afterwards:** Healthchecks.io reports the check is up within 5 minutes. After an SSD
dropout, run a backup.
