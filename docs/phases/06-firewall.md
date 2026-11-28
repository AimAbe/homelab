# Phase 6 — UFW Firewall

## Goal

Default-deny inbound, with Tailscale trusted broadly and a LAN SSH fallback in case
Tailscale ever breaks.

## Debian 13 notes

Debian 13 (trixie) has no firewall active out of the box and uses **nftables** as its
packet-filtering backend. That's fine for UFW: the `iptables` it calls is the
`iptables-nft` compatibility layer (`readlink -f /usr/sbin/iptables` →
`xtables-nft-multi`), so UFW's rules land in nftables. Tested with ufw 0.36.2,
iptables 1.8.11 and nftables 1.1.3. Two consequences:

- `sudo ufw status` is the source of truth. `sudo nft list ruleset` also shows UFW's
  rules (as `ufw-*` chains), plus Tailscale's (`ts-*`) and later Docker's.
- The `nftables` package is installed but its service is **disabled**, and it should
  stay that way. Its `/etc/nftables.conf` starts with `flush ruleset`, so enabling it
  would wipe UFW's rules at every boot.

## Prerequisites

- Phase 5 done
- Know your actual LAN subnet: `ip a` on the lab machine, look at the wired/Wi-Fi
  interface's address (e.g. `192.168.1.0/24`) — **use your real subnet below, not the
  example.**

## Steps

1. Install and check UFW's default state:
   ```
   sudo apt install -y ufw
   sudo ufw default deny incoming
   sudo ufw default allow outgoing
   ```
2. Trust the Tailscale interface broadly:
   ```
   sudo ufw allow in on tailscale0
   ```
3. Allow SSH from the LAN subnet only, as a fallback if Tailscale ever misbehaves —
   **replace with your actual subnet**:
   ```
   sudo ufw allow from 192.168.1.0/24 to any port 22 proto tcp
   ```
4. Enable UFW (do this over a session you can recover — see caution below):
   ```
   sudo ufw enable
   ```
   It warns `Command may disrupt existing ssh connections. Proceed (y|n)?`. Answer `y`.
   The current SSH session stays up because steps 2–3 already allow it.
5. Confirm rules:
   ```
   sudo ufw status verbose
   ```

## Verification

- `sudo ufw status verbose` shows `Status: active`, `Default: deny (incoming), allow
  (outgoing)`, the `tailscale0` rule (plus a `(v6)` copy), and the LAN port 22 rule (IPv4 only,
  because it names an IPv4 subnet).
- `systemctl is-enabled ufw` prints `enabled`, so the rules come back after a reboot.
- `systemctl is-enabled nftables` prints `disabled` (see Debian 13 notes).
- `ssh homelab` over Tailscale still works.
- `ssh <user>@<lab-lan-ip>` from a machine on the same physical LAN still works.
- From an external network with no Tailscale connection, port 22 is unreachable
  (e.g. `nmap -p 22 <public-ip>` from outside — or simpler, just trust that nothing is
  forwarded on the router, since nothing has been port-forwarded at any point in this
  plan).

## Troubleshooting

- **Locked out after `ufw enable`**: if you got the subnet wrong, you may lose LAN SSH
  access. Physical access to the machine (keyboard + monitor) is the recovery path —
  `sudo ufw disable` locally, fix the rule, re-enable.
- **`systemctl status ufw` says `inactive (dead)` but `ufw status` says active**:
  normal until the next reboot. `ufw enable` loads the rules directly without starting
  the systemd unit, which is a oneshot that runs at boot. Trust `sudo ufw status`.
- **Rules gone after a reboot**: check `systemctl is-enabled nftables`. If it says
  `enabled`, run `sudo systemctl disable --now nftables && sudo ufw reload`.
- **A Docker container is reachable from the LAN even though UFW denies it**: Docker
  publishes ports with its own rules that UFW doesn't see. Phase 7 step 5 covers it.
- **Tailscale SSH stops working**: confirm `tailscale0` still shows in
  `ip a` and the `ufw allow in on tailscale0` rule is present in `ufw status verbose`.
