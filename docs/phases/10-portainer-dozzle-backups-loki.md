# Phase 10 — Portainer, Dozzle, restic Backups, Loki

Per `docs/pacing-schedule.md`, this phase is suggested for **after** Traefik, Jellyfin,
and the dev environment (phases 11–13) — it's numbered 10 because it was in the original
plan, but the extra Compose-practice phases were deliberately inserted ahead of it.
Nothing here depends on 11–13 except the Traefik labels already in the compose files,
which are inert until Traefik exists.

## Goal

A container management UI (Portainer), a live log viewer (Dozzle), local backups
(restic to an external USB drive), and log aggregation (Loki + Grafana Alloy, queryable from
Grafana).

## Prerequisites

- Phase 7 done (Docker); phase 8 done if you want Loki wired into the same Grafana
- An external USB drive dedicated to backups (see `docs/00-architecture.md`)

## Steps

### Portainer + Dozzle

1. Copy and start the stack:
   ```
   ssh homelab 'mkdir -p ~/homelab/portainer'
   scp stacks/portainer-dozzle/docker-compose.yml homelab:~/homelab/portainer/
   ssh homelab 'cd ~/homelab/portainer && docker compose up -d'
   ```
   The lab directory is `portainer`, not `portainer-dozzle` (the Ansible stacks role
   uses the same name).
2. By the suggested pacing, Traefik (phase 11) already exists at this point, so both
   services are only reachable by hostname (no ports are published directly on the
   host in this stack's compose file) — visit `http://portainer.homelab` and complete
   the initial admin setup **within 5 minutes of the container starting**. After
   that, Portainer locks setup for security; `docker restart portainer` reopens the
   window. Setup asks for a one-time token, printed in the logs at each start:
   ```
   ssh homelab 'docker logs portainer 2>&1 | grep -A1 setup_token'
   ```
3. Dozzle needs no setup — visit `http://dozzle.homelab` to see live container logs.
   If you're doing phase 10 *before* Traefik for some reason, temporarily add a
   `ports:` mapping to each service in `stacks/portainer-dozzle/docker-compose.yml`
   (e.g. `"9000:9000"` and `"8080:8080"`) to reach them directly instead.

### restic backups

1. Follow `scripts/restic-init.md` once, in full, before anything else here.
2. Install the script and a systemd timer on the lab machine:
   ```
   ssh homelab 'mkdir -p ~/bin' && scp scripts/restic-backup.sh homelab:~/bin/
   ```
   Named Docker volumes (Gitea's `gitea-data`, for one) live under `/var/lib/docker`,
   which the script can't read and doesn't list. Services whose data lives in a volume
   get a dump step at the top of the script instead: Gitea via `gitea dump`, Portainer
   via `docker cp`, Paperless via its exporter, RomM via `mariadb-dump`. A new service
   with a named volume needs one too, or it isn't actually backed up.

   If a dump fails (say, its container is stopped), the script still backs up everything
   else, then exits with an error so BackupFailed fires. On Sundays it also runs
   `restic check`, reading back 5% of the data to catch a failing drive.
   Create `/etc/systemd/system/restic-backup.service`:
   ```ini
   [Unit]
   Description=restic backup of homelab config/data
   # Fail loudly if the backup drive isn't mounted, rather than running without it.
   RequiresMountsFor=/mnt/backup
   After=docker.service

   [Service]
   Type=oneshot
   ExecStart=/home/<user>/bin/restic-backup.sh
   User=<user>
   ```
   And `/etc/systemd/system/restic-backup.timer`:
   ```ini
   [Unit]
   Description=Nightly restic backup

   [Timer]
   OnCalendar=*-*-* 03:30
   RandomizedDelaySec=15m
   Persistent=true

   [Install]
   WantedBy=timers.target
   ```
   Then:
   ```
   sudo systemctl daemon-reload
   sudo systemctl enable --now restic-backup.timer
   ```

### Loki + Alloy

Loki stores logs; Grafana Alloy collects them. Alloy replaced Promtail, which reached
end of life in early 2026. Alloy ships two kinds of logs:
- every container's output, read through the Docker API, labelled `container` and
  `compose_project`;
- the host's systemd journal (sshd, docker, tailscaled, `restic-backup.service`, the
  kernel), labelled `unit` and `level`. Each SSH login's `session-N.scope` is
  collapsed into `session.scope`, so logins don't each create a new Loki stream.

Loki keeps 30 days (`loki-config.yml`); without the compactor settings there, it
would keep logs forever.

1. Copy and start the stack (requires the `monitoring` network from phase 8):
   ```
   ssh homelab 'mkdir -p ~/homelab/loki'
   scp stacks/loki/* homelab:~/homelab/loki/
   ssh homelab 'cd ~/homelab/loki && docker compose up -d'
   ```
2. The Grafana data source is provisioned
   (`stacks/monitoring/grafana/provisioning/datasources/loki.yml`). Copy it over and
   restart Grafana:
   ```
   scp -r stacks/monitoring/grafana/provisioning homelab:~/homelab/monitoring/grafana/
   ssh homelab 'docker restart grafana'
   ```
   Prometheus also scrapes `loki` and `alloy`, so TargetDown fires if either stops.
3. In Grafana → Explore → Loki, try:
   - `{container="jellyfin"}`: one container's logs
   - `{unit="ssh.service"}`: SSH logins on the host
   - `{unit="restic-backup.service"}`: last night's backup run
   - `{source="docker"} |= "error"`: errors from any container

## Verification

- `http://portainer.homelab` and `http://dozzle.homelab` both load.
- `restic snapshots` (with the env vars from `scripts/restic-init.md` exported) lists at
  least one snapshot after a manual or timer-triggered run.
- `systemctl list-timers | grep restic` shows the next scheduled run.
- Grafana's Explore view returns log lines for a running container when queried by
  Loki.

## Troubleshooting

- **`restic backup` "repository already locked"**: see `docs/troubleshooting.md`.
- **No logs in Grafana**: `docker logs alloy` for errors; Alloy's UI at
  `http://alloy:12345` (from another container on `monitoring`) shows each
  component's health. Both containers must be on the `monitoring` network.
- **`/ready` returns 503 right after starting Loki**: normal for about 15 seconds.
- **Portainer says the instance timed out**: setup wasn't finished within 5 minutes.
  `docker restart portainer` and try again.
- **Timer never fires**: `systemctl status restic-backup.timer` and
  `journalctl -u restic-backup.service` for the actual error.
