# Phase 4 — SSH Keys, Hardened sshd, Client Shortcut

## Goal

Key-only SSH access from the Omarchy laptop, with password auth disabled on the lab
machine.

## Prerequisites

- Phase 3 done
- **Keep your current SSH session to the lab open for all of this phase** — don't close
  it until a brand-new connection with the new setup succeeds.

## Steps

1. On the Omarchy laptop, generate a key if you don't already have one for this purpose:
   ```
   ssh-keygen -t ed25519 -C "omarchy-to-homelab" -f ~/.ssh/homelab_ed25519
   ```
2. Copy the public key to the lab machine:
   ```
   ssh-copy-id -i ~/.ssh/homelab_ed25519.pub <user>@<lab-ip>
   ```
3. **In a new terminal** (keep the old session open), confirm key-based login works:
   ```
   ssh -i ~/.ssh/homelab_ed25519 <user>@<lab-ip>
   ```
4. Only after step 3 succeeds, harden sshd with a drop-in file instead of editing
   `/etc/ssh/sshd_config` directly (Debian's main config already `Include`s
   `sshd_config.d/*.conf`, and a drop-in survives package upgrades):
   ```
   sudo tee /etc/ssh/sshd_config.d/10-hardening.conf > /dev/null <<'EOF'
   PasswordAuthentication no
   KbdInteractiveAuthentication no
   PermitRootLogin no
   EOF
   ```
5. Check the config parses, then restart sshd. `sshd -t` prints nothing when the
   config is valid — never restart if it prints an error:
   ```
   sudo sshd -t && sudo systemctl restart ssh
   ```
6. **In yet another new terminal**, verify you can still log in with the key before
   closing your original session. If this fails, use the still-open original session to
   revert the config.
7. On the Omarchy laptop, add a shortcut to `~/.ssh/config`:
   ```
   Host homelab
       HostName <lab-ip-or-tailscale-name-later>
       User <user>
       IdentityFile ~/.ssh/homelab_ed25519
   ```
   Now `ssh homelab` just works.

## Verification

- `ssh homelab` logs in without a password prompt.
- `ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password <user>@<lab-ip>`
  fails with `Permission denied (publickey)` — password auth is off. (Just passing
  `-o PasswordAuthentication=yes` proves nothing: the client still offers your key
  first and logs straight in.)
- `sudo sshd -T | grep -Ei 'passwordauth|permitroot'` shows `no` for both.

## Troubleshooting

- **Locked out after restarting sshd**: this is exactly why the original session stays
  open — use it to fix `sshd_config` and `sudo systemctl restart ssh` again.
- **Plain `ssh <user>@<lab-ip>` fails with `publickey`**: expected — the key has a
  non-default name (`homelab_ed25519`), so ssh doesn't try it unless you use `-i` or the
  `homelab` alias from step 7.
- **`ssh-copy-id` not found on Omarchy/Arch**: it's in the `openssh` package, which
  should already be installed; otherwise copy the `.pub` file's contents manually into
  `~/.ssh/authorized_keys` on the lab machine.
