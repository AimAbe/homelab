# Phase 18 — Diun (Image Update Notifications)

## Goal

Know when your containers have updates, without auto-updating them. Every Saturday
morning Diun checks each running container's image and sends the list of what's
newer to ntfy. Updating stays a deliberate, observed step. That's patch management:
read the release notes, update, verify in Grafana, roll back if needed.

## Prerequisites

- Phase 17 done (ntfy, plus the write-only `bot` token)

## Steps

1. Copy the stack and add the bot token from phase 17:
   ```
   ssh homelab 'mkdir -p ~/homelab/diun/data'
   scp stacks/diun/docker-compose.yml stacks/diun/.env.example homelab:~/homelab/diun/
   ssh homelab
   cd ~/homelab/diun && cp .env.example .env && chmod 600 .env && vim .env
   docker compose up -d
   ```
   Create `data/` first: Diun runs as uid 1000 so the nightly backup can read it.
2. Weekly routine when the notification arrives:
   ```
   cd ~/homelab/<stack>
   docker compose pull && docker compose up -d
   docker image prune -f
   ```
   Then watch Grafana and Dozzle for a few minutes. Note what you updated in your
   Obsidian log or a commit message.

## Verification

- `docker logs diun` shows the configured schedule and the containers it found.
- `docker exec diun diun image list` lists watched images.
- Test delivery without waiting for Saturday: `docker exec diun diun notif test`
  sends one test message to `homelab-updates`. (Setting `DIUN_WATCH_FIRSTCHECKNOTIF`
  also works, but sends one notification per image.)

## Notes

- Almost everything here uses `:latest`, so Diun reports when the image behind
  `latest` changes. Images **pinned to a version** (Traefik `v3.6`, Loki `3.7`,
  Alloy `v1.22.1`) would only be reported if that exact tag were rebuilt, so they
  carry `diun.watch_repo=true` plus a `diun.include_tags` regex: Diun then reports
  new version tags (for example `traefik:v3.7`). To upgrade, edit the pin in git and
  redeploy. Add the same labels when you pin anything else. Postgres in the Paperless stack is pinned to `16` on purpose.
  Major Postgres upgrades need a dump/restore, so treat that notification as a
  planned task, not a routine pull.
- **Graduating to Renovate:** once you're using Gitea Actions, Renovate can open
  update PRs against this repo with pinned versions instead. That's a good
  consolidation-month project.
- To skip a container, add the label `diun.enable=false` to it.
