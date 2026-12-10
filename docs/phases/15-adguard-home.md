# Phase 15 — AdGuard Home (Internal DNS + Ad Blocking)

## Goal

Real internal DNS for the lab: `*.homelab` resolves on **every** Tailscale device,
phone included, so the `/etc/hosts` workaround from phase 11 goes away.

This lab uses Tailscale **split DNS**: only `*.homelab` lookups go to AdGuard, and
everything else uses each device's normal DNS. So if the lab is off, the internet
still works everywhere; only `*.homelab` stops resolving. The trade-off is no ad
blocking on your devices. To get blocking too, use **Override DNS servers** instead
(see "Optional: ad blocking for the whole tailnet" below), and accept that every
device then loses DNS whenever the lab is down.

## Prerequisites

- Phase 11 done (Traefik)
- The lab's Tailscale IP: `tailscale ip -4` on the lab machine (a `100.x.y.z` address)

## Steps

1. Make sure nothing on the host already holds port 53:
   ```
   sudo ss -tulpn | grep ':53 '
   ```
   A minimal Debian 13 install normally has nothing there. If `systemd-resolved` shows
   up, set `DNSStubListener=no` in `/etc/systemd/resolved.conf` and restart it.
2. Copy the stack and do the first launch. AdGuard runs as uid 1000 so the nightly
   backup can read its config, but it refuses its *first* launch as non-root, so
   that one launch runs as root and the files are handed over afterwards:
   ```
   ssh homelab 'mkdir -p ~/homelab/adguard/conf ~/homelab/adguard/work'
   scp stacks/adguard/docker-compose.yml homelab:~/homelab/adguard/
   ssh homelab 'cd ~/homelab/adguard && ADGUARD_USER=0:0 docker compose up -d'
   ```
3. Run the setup wizard. Either open `http://adguard.homelab` (add it to the laptop's
   `/etc/hosts` one last time) and choose **All interfaces, port 3000** for the admin
   UI (the Traefik label points there) and **All interfaces, port 53** for DNS, or
   do it through the API from the lab without a browser:
   ```
   cd ~/homelab/adguard
   (umask 077; head -c 24 /dev/urandom | base64 | tr -d '\n=/+' > .admin-password)
   api() { docker run --rm --network proxy curlimages/curl:latest -sSf -u "admin:$(cat .admin-password)" \
             -X "$1" -H 'Content-Type: application/json' ${3:+--data "$3"} "http://adguard:3000$2"; }
   api POST /control/install/configure "{\"web\":{\"ip\":\"0.0.0.0\",\"port\":3000},\"dns\":{\"ip\":\"0.0.0.0\",\"port\":53},\"username\":\"admin\",\"password\":\"$(cat .admin-password)\"}"
   ```
   Homepage (phase 16) uses this login too.
4. Hand the files to your user and restart as non-root:
   ```
   docker exec adguard chown -R 1000:1000 /opt/adguardhome/conf /opt/adguardhome/work
   docker compose up -d     # ADGUARD_USER unset: back to 1000:1000
   docker exec adguard id   # uid=1000
   ```
5. Upstreams and the `*.homelab` records (UI: **Settings → DNS settings** and
   **Filters → DNS rewrites**, or with the `api` helper above):
   ```
   api POST /control/dns_config '{"upstream_dns":["https://dns.quad9.net/dns-query","https://cloudflare-dns.com/dns-query"],"upstream_mode":"parallel"}'
   api POST /control/rewrite/add "{\"domain\":\"*.homelab\",\"answer\":\"$TS_IP\",\"enabled\":true}"
   api POST /control/rewrite/add "{\"domain\":\"homelab\",\"answer\":\"$TS_IP\",\"enabled\":true}"
   ```
   The wildcard doesn't cover the bare name, hence the second record: with split DNS,
   a lookup for plain `homelab` can reach AdGuard too.
6. In the **Tailscale admin console → DNS → Nameservers → Add nameserver → Custom**:
   nameserver `<lab Tailscale IP>`, turn on **Restrict to domain**, domain `homelab`.
   Leave **Override DNS servers** off and **MagicDNS** on.
7. Remove the `*.homelab` lines from `/etc/hosts` on the laptop.

### Optional: ad blocking for the whole tailnet

Add the same nameserver *without* "Restrict to domain" and turn on **Override DNS
servers**. Every lookup on every tailnet device then goes through AdGuard and gets
filtered. If the lab is down, nothing resolves until you toggle Tailscale off on
that device; adding a public resolver as a second nameserver softens that, at the
cost of blocking and `*.homelab` only working sometimes.

## Verification

- From the laptop: `dig grafana.homelab` returns the lab's Tailscale IP, and
  `/etc/hosts` no longer has those lines.
- **On your phone, off home Wi-Fi, with Tailscale on:** `http://grafana.homelab` loads.
  This fixes the long-standing phone caveat.
- AdGuard's query log shows lookups arriving from your devices' `100.x` addresses.
- From the LAN, the lab doesn't answer DNS at all: port 53 is published on the
  Tailscale IP only.

## Troubleshooting

- **`this is the first launch of adguard home; you must run it as administrator`**:
  the first launch ran as uid 1000. Use `ADGUARD_USER=0:0` for it (step 2).
- **Backup fails with "permission denied" under `adguard/conf`**: AdGuard is running
  as root. Steps 4 and onward.
- **`*.homelab` doesn't resolve on a device**: check its Tailscale is on and accepting
  DNS (`tailscale set --accept-dns=true` on Linux). On Linux, `resolvectl query
  adguard.homelab` should say `link: tailscale0`.
- **All DNS breaks on tailnet devices when the lab is down:** only with *Override DNS
  servers*; see the optional section above.
- **`bind: address already in use` on port 53:** see step 1.
- **Wizard was set to port 80 by mistake:** edit `bind_port` under `http:` in
  `~/homelab/adguard/conf/AdGuardHome.yaml` (`address: 0.0.0.0:3000` on newer
  versions), then `docker compose restart`.
- **A site is broken by blocking:** Query Log → find the blocked domain → Unblock.
