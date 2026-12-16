# Phase 17 — Alerting: Alertmanager + ntfy

## Goal

The lab tells you when something's wrong, without you having to go look. Prometheus
evaluates alert rules, Alertmanager groups and routes them, and ntfy pushes them to
your phone. Tapping a notification opens that alert's runbook. This is the same
pipeline an on-call SRE works with, at lab scale.

```
Prometheus (alerts.yml) ──► Alertmanager ──► alertmanager-ntfy ──► ntfy ──► phone app
                                                                     ▲
                                              Diun (phase 18) ───────┘
```

## Prerequisites

- Phase 8 (monitoring) and phase 15 (AdGuard, so the phone can resolve `ntfy.homelab`)
- The ntfy app on your phone (Android: F-Droid or Play Store; iOS: App Store)

## Steps

### 1. ntfy server

```
ssh homelab 'mkdir -p ~/homelab/ntfy/cache ~/homelab/ntfy/data'
scp stacks/ntfy/docker-compose.yml stacks/ntfy/server.yml homelab:~/homelab/ntfy/
ssh homelab
cd ~/homelab/ntfy
```
Create `cache/` and `data/` first: ntfy runs as uid 1000 so the nightly backup can
read its user database, and Docker would otherwise create them root-owned.
`upstream-base-url` is on in `server.yml` because this lab's phone is an iPhone (the
comment there explains why); comment it out for Android only. Then:
```
docker compose up -d
# Your account (phone + browser), full access. Pick a password you can type on
# the phone: it prompts twice.
docker exec -it ntfy ntfy user add --role=admin aimen
# A publish-only account for Alertmanager and Diun (its password is never used):
docker exec -e NTFY_PASSWORD="$(openssl rand -base64 24)" ntfy ntfy user add bot
docker exec ntfy ntfy access bot 'homelab-*' write-only
docker exec ntfy ntfy token add --label=alertmanager bot   # copy the tk_... token
```
In the phone app: **Settings → Users** → add server `http://ntfy.homelab` with your
`aimen` login. Then add `homelab-alerts` and `homelab-updates`, each with **"Use
another server"** set to exactly `http://ntfy.homelab`: no trailing slash, `http`
not `https`. On iOS the wake-up nudge is keyed on that exact string, so any
difference means notifications only appear when you open the app.

### 2. Alertmanager + bridge

The repo's monitoring stack now includes Alertmanager, the alertmanager-ntfy bridge,
alert rules, and one fix. node-exporter gets `--path.rootfs` so disk metrics reflect
the host.
```
scp -r stacks/monitoring homelab:~/homelab/
ssh homelab
cd ~/homelab/monitoring
mkdir -p alertmanager-data
openssl rand -base64 24 > webhook-password && chmod 600 webhook-password
cp alertmanager-ntfy-auth.example.yml alertmanager-ntfy-auth.yml
chmod 600 alertmanager-ntfy-auth.yml
vim alertmanager-ntfy-auth.yml   # paste webhook-password's contents + the bot token
docker compose up -d
```
Alertmanager and the bridge run as uid 1000: the images' default users can't read
those `600` secret files. `alertmanager-data/` holds silences and is backed up.

### 3. Read the rules and runbooks

Go through `stacks/monitoring/alerts.yml` and `docs/runbooks.md` side by side. Every
alert should answer "what do I do when this fires?" If one doesn't, fix the rule or
the runbook. Tune thresholds to what's actually normal for the T480. Check Grafana
for a week first.

### 4. Outside check (Healthchecks.io)

Everything above runs on the lab, so it dies with the lab: on 2026-12-14 the SSD
dropped out and no outside system noticed. `scripts/heartbeat.sh` reverses it. Every 5
minutes it tests the SSD and the alerting containers, then pings Healthchecks.io,
which alerts you when the pings stop.

1. Sign up at https://healthchecks.io (the free plan is enough) and create a check
   named `homelab`: simple schedule, **period 5 minutes, grace 10 minutes**.
2. Under **Integrations**, keep email on. Don't point it at `ntfy.homelab`, which is
   down exactly when this matters.
3. Install the script and save the check's ping URL. Treat the URL as a secret:
   ```
   scp scripts/heartbeat.sh homelab:~/bin/
   ssh homelab
   (umask 077; echo 'https://hc-ping.com/<your-uuid>' > ~/.heartbeat-url)
   ~/bin/heartbeat.sh && echo sent
   ```
4. `crontab -e`, and add:
   ```
   */5 * * * * $HOME/bin/heartbeat.sh 2>&1 | logger -t heartbeat
   ```

## Verification

- `http://alerts.homelab` loads. In Prometheus (via Grafana Explore or
  `docker exec prometheus wget -qO- localhost:9090/api/v1/rules`) the rules show as
  loaded.
- **Test notification end to end:**
  ```
  docker exec alertmanager amtool alert add TestAlert severity=warning \
    --annotation=summary='"Test alert from the lab"' \
    --annotation=runbook_url='"https://github.com/AimAbe/homelab/blob/main/docs/runbooks.md"' \
    --alertmanager.url=http://localhost:9093
  ```
  Your phone buzzes within about 30s (`group_wait`), **with the app closed**. Tapping
  it opens the runbooks page. (The inner double quotes keep amtool's newer parser from
  warning about the spaces.)
- **Real drill:** `docker stop jellyfin`. About 2–7 minutes later you get
  *Container jellyfin is not running*. `docker start jellyfin` sends *Resolved:*.
- **Outside check drill:** comment out the heartbeat line in `crontab -e`. About 15
  minutes later Healthchecks.io emails you. Put the line back and it reports the check
  is up again. Failures are logged: `journalctl -t heartbeat`.

## Troubleshooting

- **The app says "user aimen is not authorized to read this topic"**: either the
  topic was added on ntfy.sh (the app's default) instead of `http://ntfy.homelab`, or
  the password is wrong. `docker logs ntfy` shows `HTTP 401` from the phone's `100.x`
  address for a wrong password; reset it with
  `docker exec -it ntfy ntfy user change-pass aimen`. Repeated failures hit ntfy's
  login rate limit; `docker compose restart ntfy` clears it.
- **Pushes only appear when you open the iOS app**: the subscription's server isn't
  exactly the `base-url` (`http://ntfy.homelab`), or `upstream-base-url` is off. Add
  `log-level: debug` to `server.yml`, restart, publish, and look for `Publishing poll
  request to https://ntfy.sh/...` in `docker logs ntfy`.

- **amtool alert shows in Alertmanager but no push arrives:** `docker logs
  alertmanager-ntfy`. A 401 or 403 from ntfy means the bot token or its `homelab-*`
  access is wrong. A 401 from Alertmanager's side means `webhook-password` and the
  auth file don't match.
- **Notification arrives on desktop but not on the phone:** Android: in the ntfy app,
  allow background usage / disable battery optimization. iOS: set
  `upstream-base-url` (step 1). If the iOS app refuses a plain-`http` server, use
  `tailscale serve` to put ntfy behind HTTPS on your `*.ts.net` name.
- **Disk alerts show container paths or nothing:** make sure the node-exporter change
  (`--path.rootfs=/rootfs`) is deployed.
- **The container-missing alert takes ~7 minutes:** expected. Prometheus keeps a
  series for 5 minutes after it disappears, then the rule's `for: 2m` applies.
