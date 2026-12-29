# Interview Prep: Talking Through the Homelab

A study guide for backend, DevOps and SRE interviews. It turns what's in this repo into
answers: what each piece does, why it was chosen, what it costs, how it fails, and the
real incidents behind it.

Everything here comes from the phase docs, the commit history and merged PRs up to
2026-12-29. Lines marked **(fill in)** are things the repo doesn't record. Add the real
detail before you rely on it in an interview, and never claim more than the lab shows.

---

## 1. The 60-second pitch

> I run a headless homelab on a repurposed ThinkPad T480 (i7-8650U, 16 GB RAM, 512 GB
> SSD) running Debian 13. Nothing is exposed to the internet: access is Tailscale plus
> key-only SSH, and every Docker port binds to the Tailscale IP because Docker bypasses
> the host firewall. More than a dozen Compose stacks sit behind Traefik with internal DNS
> from AdGuard Home: monitoring, logs, media, books, a game library, a document archive
> and a dev environment. Prometheus alerts go through Alertmanager to my phone with
> ntfy, every alert links to a runbook, and an outside heartbeat catches the case where
> the lab itself is down. Nightly restic backups report their own success or failure as
> metrics, and the whole host is codified in Ansible. Everything is in git, including
> the postmortem-style fixes from real failures, like an SSD that dropped out and took
> my alerting down with it.

Short version for a phone screen: *"A single-node, Tailscale-only Docker platform with
the observability, alerting, backups and config management you'd expect in production,
and a git history of the incidents I fixed."*

---

## 2. Architecture walkthrough

Draw it in this order: **access → routing → workloads → observability → alerting →
backups → config management.** Full table in [`00-architecture.md`](00-architecture.md).

| Layer | What runs | Why this one | Trade-off to admit |
|---|---|---|---|
| Access | Tailscale + key-only SSH, UFW trusts only `tailscale0` (plus LAN SSH as a fallback) | Zero open ports, WireGuard underneath, MagicDNS | Depends on a third-party coordination service |
| Port exposure | Every stack publishes on `${TS_IP}` only | Docker-published ports skip UFW, so a plain `ports: "80:80"` would be open to the LAN | Needs `ip_nonlocal_bind` so containers can start before Tailscale has its IP |
| Routing | Traefik v3 with Docker labels | Service discovery from labels; more Docker practice than Caddy | More config than Caddy; plain HTTP inside the tailnet |
| DNS | AdGuard Home, `*.homelab` rewrite, served through Tailscale split DNS | One wildcard works on every device, phone included; if AdGuard dies, only `*.homelab` breaks, not all DNS | Another critical container (covered by `CriticalContainerMissing`) |
| HTTPS where it's needed | `tailscale serve` in front of RomM on `127.0.0.1:8091` | The PSP emulator needs a secure page (threads); Tailscale issues a real certificate | Puts the machine name in a public certificate log; not set by Ansible yet |
| Metrics | Prometheus, node_exporter, cAdvisor, Grafana with provisioned dashboards and data source | The standard stack, and dashboards live in git | Single node, so no HA; Prometheus shares the disk it monitors |
| Logs | Loki + Grafana Alloy, 30-day retention | Logs in the same Grafana as metrics | Retention needed the compactor settings; without them logs are kept forever |
| Alerting | Prometheus rules → Alertmanager → alertmanager-ntfy → ntfy app | Self-hosted, no account, works over Tailscale | Runs on the same box it watches (see incident 1) |
| Outside check | `scripts/heartbeat.sh` from cron every 5 min → Healthchecks.io | A dead man's switch: alerts when pings *stop* | One external dependency; ping URL is a secret |
| Updates | Diun → ntfy, weekly manual routine | Notify-only keeps updates deliberate | Slower than Renovate auto-PRs; upgrade path once CI exists |
| Least privilege | docker-socket-proxy for Homepage, Diun and the homelab agent | Full `docker.sock` is root on the host | The agent needed two proxies (see below) |
| Backups | restic to the USB drive, systemd timer, DB dumps first, metrics to node_exporter's textfile collector, weekly `restic check` | Simple, encrypted, deduplicated, and failures become alerts | Not offsite yet: the 3-2-1 rule isn't met |
| Config management | Ansible roles: base, ssh, firewall, tailscale, docker, storage, stacks, backup | Agentless over SSH; second run should report `changed=0` | The full rebuild drill is still ahead **(fill in when done)** |
| Kubernetes | k3s, phase 14, deliberately last | Learn Compose operations first | Not done yet; say so plainly |

### Services worth naming

Jellyfin (video), Audiobookshelf (audiobooks, podcasts, ebooks), RomM (game ROMs, in-
browser play), Paperless-ngx (OCR'd documents), Gitea (git + Obsidian vault sync),
code-server, Homepage (dashboard), Portainer and Dozzle (container UI and logs).

**In review, not running:** phase 23 media automation (Seerr, Sonarr, Radarr, Prowlarr,
qBittorrent with only qBittorrent routed through a PIA tunnel in Gluetun). It's PR 26 and
hasn't been started on the T480. A good design point to mention anyway: qBittorrent
shares Gluetun's network namespace, so if the tunnel drops it goes offline instead of
leaking onto the home connection (a kill switch by design, not by firewall rule).

### Two database-backed apps, one pattern

Paperless and RomM follow the same pattern: database image pinned, a healthcheck the app
waits on, a dump taken before each backup, and the app running as uid 1000. If asked
"how do you back up a database in a container?": *don't back up the live data folder;
dump it first, then back up the dump.*

---

## 3. Incident stories (STAR)

Use these for "tell me about a time something broke." Each one is in the git history.

### Incident 1: the SSD dropped out and took alerting with it (2026-12-14)

- **Situation:** The lab still answered ping, but SSH reset and commands failed with
  `Input/output error`. The NVMe SSD had stopped responding.
- **Task:** Get it back, find out why no alert arrived, and stop it from happening
  silently again.
- **Action:** A full power-off brought the SSD back. SMART data was clean, so NVMe
  power saving became the suspected (not proven) cause; I turned off NVMe and PCIe
  power-saving states in the kernel command line and put the same change in the Ansible
  base role. The bigger lesson was that all my alerting ran on the disk that failed. I
  added an outside heartbeat: a cron script that writes and reads a test file with direct
  I/O (so cached data can't fake a healthy disk), checks the alerting containers, and
  pings Healthchecks.io. If the pings stop, Healthchecks.io alerts from outside.
- **Result:** Self-monitoring now has an external backstop. A troubleshooting entry and
  a runbook section cover the next occurrence. **(fill in: whether it has recurred)**
- **Concepts to name:** dead man's switch, monitoring the monitor, page cache masking
  failures, "suspected vs proven" root cause, codifying a manual fix.

### Incident 2: reboots left containers stopped or libraries empty (fixed 2026-12-25)

- **Situation:** After a reboot, containers that bind the Tailscale IP failed with
  `cannot assign requested address`, and Docker doesn't retry. Media apps could also
  start before the USB drive mounted and see an empty `/mnt/media`, writing to the SSD.
- **Action:** Set `net.ipv4.ip_nonlocal_bind = 1` so Docker can bind the address before
  it exists, and added a systemd drop-in ordering `docker.service` after `tailscaled` and
  `mnt-media.mount` (with `Wants=`, so Docker still starts if either fails). Added a
  `DriveNotMounted` alert for `/mnt/backup` and `/mnt/media`, and mounted the host root
  into node-exporter with `rslave` propagation so it sees drives mounted after it starts.
- **Result:** Merged in PRs 24 and 27. **(fill in: confirm a clean reboot test on the
  T480; applying it was still pending on Dec 29)**
- **Concepts:** boot ordering and dependencies in systemd, race conditions, `Wants=` vs
  `Requires=`, mount propagation in containers, alerting on a silent failure mode.

### Incident 3: running out of storage (Dec 2026, still open)

- **Situation:** The USB drive that holds both backups and media reached 94% full.
- **Action (short term):** Moved audiobooks to the internal SSD (PR 28); ebooks and
  podcasts stayed on the drive. Ansible creates the new folder so Docker doesn't create
  it as root.
- **Action (long term):** Comparing a USB drive enclosure with a small NAS; nothing
  bought yet.
- **What to say about it:** This is capacity planning. `DiskSpaceLow` warns at 15% free
  and goes critical at 5%. It also exposed a design risk worth admitting: `/mnt/media` is
  a bind mount of a folder on the *same* drive as the backups, so one drive failure loses
  both the media and the backups, and the backups aren't offsite.
- **Result:** **(fill in when you choose the storage upgrade)**
- **Concepts:** capacity planning, alert thresholds, single points of failure, 3-2-1
  backups, separating backup and primary storage.

### Incident 4: a power outage and a read-only health check (2026-12-28)

- **Situation:** A brief power outage at home, which may have taken the internet down.
- **Action:** Checked the outside signal first: no Healthchecks.io alert email, so the
  lab likely wasn't down long. That check only covers the SSD and the alerting
  containers, so a read-only script (`homelab-check.sh`) was written to verify boot
  time, failed systemd units, Tailscale, both drives, the expected containers, the web
  pages and the last backup, run over SSH from the laptop. It reports and changes
  nothing.
- **Result:** **(fill in: what the script found)** The script isn't in this repo yet;
  committing it to `scripts/` would make it part of the post-incident routine.
- **Concepts:** check before you change, knowing what your monitoring does *not* cover,
  verification after an event, read-only diagnostics.

### Incident 5: an upstream tool broke (Humble Bundle import, 2026-12-22 to 23)

- **Situation:** Humble rebuilt its site in November 2026, which broke the downloader
  the import used.
- **Action:** Switched to humble-bundler, **pinned to a specific commit**, with a small
  wrapper for its crash on "No Content" items and for rejected download links. A cache
  file records finished downloads so reruns don't duplicate books.
- **Result:** The full import ran and its results are recorded in phase 22.
- **Concepts:** dependency pinning, wrapping rather than forking, idempotent reruns,
  documenting results.

### Smaller ones worth a sentence

- **Backups that failed quietly (PR 23):** one failed database dump used to abort the
  whole backup. Now each step reports separately, a stopped Gitea is reported instead of
  skipped, Portainer is included, and a weekly `restic check` verifies the repository.
  *Lesson: partial failure should be visible, not all-or-nothing and silent.*
- **Ansible caught before the first run (PRs 30 and 31):** Compose runs as root under
  Ansible, so `${HOME}` became `/root` and would have broken the code-server mount;
  setting a mode on bind-mount folders loosened Postgres's `0700` data folder; and a
  leftover apt source from Tailscale's install script conflicted with Ansible's.
  *Lesson: automation runs in a different context than your shell.*
- **First Diun-driven update:** Traefik v3.6 to v3.8 (PR 19). *Patch management with a
  human in the loop.*
- **Locking down the homelab agent (PR 25):** the agent's Docker proxy was split in two,
  one read-only and one that can only stop, restart or kill named containers, because
  `POST` plus `CONTAINERS` on one proxy would let it create containers, which is root on
  the host. It also stopped mounting the host filesystem. *Least privilege for
  automation and AI agents.*

---

## 4. Questions you're likely to get

Practice answering out loud, using the lab as the example.

**Monitoring and alerting**
- *What do you alert on?* Symptoms that need a human: a target down, disk filling, a
  drive unmounted, a critical container missing, a container restart loop, a stale or
  failed backup, plus resource alerts (memory, CPU, temperature). Each links to a runbook
  section with means → check → fix → afterwards.
- *How do you avoid alert fatigue?* `for:` durations, warning vs critical thresholds,
  silencing in Alertmanager during maintenance, and the rule "if the runbook didn't help,
  update it."
- *What if the monitoring system dies?* Incident 1: the outside heartbeat.
- *Metrics vs logs?* Prometheus for numbers over time, Loki for events, both in Grafana.

**Reliability and SLOs**
- *Do you have SLOs?* Be honest: not yet. Name the one you'd write first (for example,
  Jellyfin or Audiobookshelf availability from a blackbox probe) and how you'd turn the
  error budget into an alert. **This is a known gap; doing it before interviews would
  turn it into a strength.**

**Backups and recovery**
- *How do you know backups work?* Metrics from the script feed `BackupStale` and
  `BackupFailed`, a weekly `restic check`, and restore drills (the consolidation stretch
  plans one). **(fill in: date of your last real restore)**
- *What's missing?* Offsite copy (Backblaze B2 is the documented upgrade) and separating
  backup storage from media storage.

**Infrastructure as code**
- *What does idempotent mean, and how do you test it?* Running the playbook twice; the
  second run should report `changed=0`. `--check --diff` shows drift.
- *What went wrong with automation?* The PR 30 and 31 fixes above.

**Containers and security**
- *How do you secure Docker?* Non-root containers (uid 1000) where possible, ports bound
  to the Tailscale IP, socket proxies instead of `docker.sock`, pinned image tags, secrets
  in `.env` files kept out of git.
- *Why not expose services with a reverse proxy on the internet?* No need for it, and
  zero open ports is the smallest attack surface.

**Networking and DNS**
- *Walk me through what happens when your phone opens `books.homelab`.* Tailscale split
  DNS sends the `homelab` domain to AdGuard, the wildcard rewrite returns the lab's
  Tailscale IP, the request goes over WireGuard to Traefik on port 80, and Traefik routes
  by Host header to the Audiobookshelf container on a shared Docker network.

**Kubernetes**
- *Have you used Kubernetes?* Not on this lab yet. k3s is phase 14, kept for after
  Compose operations are routine; `future/kubernetes-options.md` compares a laptop
  sandbox with k3s alongside Compose. Explain what would change (Deployments, Services,
  Ingress, Helm, kube-prometheus-stack) and what wouldn't (the observability ideas).

---

## 5. Gaps, and what closes them

| Gap | Closes it | Where |
|---|---|---|
| No SLOs or error budgets | Blackbox exporter + one SLO and burn-rate alert | new phase |
| No Kubernetes hands-on | k3s or a kind/k3d sandbox | phase 14, `future/kubernetes-options.md` |
| No offsite backup | restic to Backblaze B2 | `00-architecture.md` (Backups) |
| Backups and media on one drive | Storage upgrade | incident 3 |
| No CI | Gitea Actions lint + deploy, then Renovate | `00-architecture.md` (Update notices) |
| No cloud IaC | A small Terraform environment on AWS | outside this repo |
| Rebuild not proven | Ansible + restic rebuild drill | phase 20 |

---

## 6. Drills to do before an interview

Each gives you a fresh, true story.

1. `docker stop jellyfin` and time how long until your phone buzzes; start it and wait
   for "Resolved."
2. In a quiet moment, stop the media containers, unmount `/mnt/media` and watch
   `DriveNotMounted` fire after 2 minutes. Remount, start them again, and follow the
   runbook as if it were real.
3. Restore one file and one database dump from `restic` into a scratch folder.
4. Run the Ansible playbook twice and screenshot `changed=0`.
5. Reboot the T480 and run the read-only health check afterwards.
6. Do one Diun update end to end and write it up as a change record.

Write the outcome of each drill into the matching **(fill in)** line above.
