# Phase 7 — Docker, Docker Compose, Directory Layout

## Goal

Docker installed from the official repo (not Debian's older packaged version), plus
the directory structure this whole repo's `stacks/` assume.

## Prerequisites

- Phase 6 done

## Steps

1. Install Docker from the official repository (per current Docker docs — commands
   below match Debian 13 as of this writing, double-check
   https://docs.docker.com/engine/install/debian/ for changes):
   ```
   sudo install -m 0755 -d /etc/apt/keyrings
   curl -fsSL https://download.docker.com/linux/debian/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
   sudo chmod a+r /etc/apt/keyrings/docker.gpg
   echo \
     "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian \
     $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
     sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
   sudo apt update
   sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
   ```
2. Add your user to the `docker` group so `sudo` isn't needed for every command:
   ```
   sudo usermod -aG docker $USER
   ```
   Log out and back in (or `newgrp docker`) for this to take effect.
3. Create the working directory layout used by every stack in this repo:
   ```
   mkdir -p ~/homelab/{monitoring,gitea,portainer,traefik,jellyfin,code-server,obsidian}
   ```
4. Free practice before stacking anything on top — get comfortable with the basics:
   ```
   docker run --rm hello-world
   docker run -it --rm alpine sh
   docker volume create test-vol
   docker network create test-net
   docker ps -a
   docker image ls
   ```
   Clean up when done (`docker volume rm test-vol`, `docker network rm test-net`).

5. **Docker bypasses UFW — bind published ports to the Tailscale IP.** Docker writes
   its own iptables rules for published ports, and they're evaluated before UFW's. So
   `ports: - "3000:3000"` is reachable from the whole LAN even though phase 6 only
   allows SSH from it. Every stack in this repo therefore publishes ports as
   `"${TS_IP:-127.0.0.1}:3000:3000"`: bound to the Tailscale address when `TS_IP` is
   set, and to localhost only (safe default) when it isn't. Set it system-wide in
   `/etc/environment`, which PAM loads for every login, including one-off
   `ssh homelab 'docker compose ...'` commands (`~/.bashrc` would not work for those:
   Debian's version exits early in non-interactive shells):
   ```
   echo "TS_IP=$(tailscale ip -4)" | sudo tee -a /etc/environment
   exit                 # reconnect so the new login picks it up
   ```
   Then, after `ssh homelab`:
   ```
   echo $TS_IP                  # should print your 100.x.y.z address
   ssh homelab 'echo $TS_IP'    # from the laptop: same address, non-interactive
   ```
   A device's Tailscale IP is stable, so a fixed value is fine. Docker Compose reads
   `TS_IP` from the environment (or from a `.env` file next to a stack's
   `docker-compose.yml`). Use the same pattern for any port you add yourself and never
   publish a bare `"PORT:PORT"`. AdGuard's DNS port 53 (phase 15) follows it too:
   tailnet devices reach it through split DNS, and nothing on the LAN needs it.

   Quick demo of the problem and the fix:
   ```
   docker run -d --rm --name bypass-test -p 8888:80 nginx:alpine
   # from the laptop on the LAN: curl http://<lab-lan-ip>:8888  → works (bad!)
   docker stop bypass-test
   docker run -d --rm --name bypass-test -p "$TS_IP:8888:80" nginx:alpine
   # curl http://<lab-lan-ip>:8888  → connection refused
   # curl http://homelab:8888       → works over Tailscale
   docker stop bypass-test
   ```

## Verification

- `docker compose version` and `docker ps` both run without `sudo`.
- `docker run --rm hello-world` prints the confirmation message.
- `~/homelab/` has the expected subdirectories.
- `ssh homelab 'echo $TS_IP'` (from the laptop) prints the lab's Tailscale address.
- `sudo ss -tlnp | grep docker-proxy` never shows `0.0.0.0` or `[::]` for a stack
  port (only `100.x.y.z` or `127.0.0.1`).

## Troubleshooting

- **`docker: permission denied`**: the group membership hasn't taken effect yet in your
  current shell — log out/in, or `newgrp docker` for the current session.
- **A container port is reachable from the LAN despite UFW**: it was published
  without a bind address — see step 5. `ufw status` won't show it; check
  `sudo ss -tlnp` instead.
- **Container fails to start with `cannot assign requested address`**: `TS_IP` points
  at an address the host doesn't have (Tailscale down or IP changed) — check
  `tailscale ip -4` and `echo $TS_IP`.
- **`docker compose` not found**: confirms the plugin package
  (`docker-compose-plugin`) — the old standalone `docker-compose` (with a hyphen) binary
  is a different, older tool; this repo uses the `docker compose` (space) plugin syntax
  throughout.
