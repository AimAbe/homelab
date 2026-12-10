# restic One-Time Setup

Run this once, when the external backup drive is connected, before the nightly timer
(phase 10) has anything to run against.

1. Prepare and mount the external USB drive. Format it ext4 with a label (wipes it):
   ```
   lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE    # identify it by model/serial, not by sdX
   sudo wipefs -a /dev/sdX
   sudo parted -s /dev/sdX mklabel gpt mkpart backup ext4 1MiB 100%
   sudo mkfs.ext4 -L backup -m 0 /dev/sdX1   # -m 0: no root-reserved space on a data drive
   ```
   On a server, `sdX` may not be `sda`: a T480 has an SD card reader that shows up as a
   0B `sda` with no card inserted. Then mount it by UUID (`blkid /dev/sdX1`) in
   `/etc/fstab`, with `nofail` so the lab still boots when the drive is unplugged:
   ```
   UUID=<uuid>  /mnt/backup  ext4  defaults,noatime,nofail,x-systemd.device-timeout=10s  0  2
   ```
   ```
   sudo mkdir -p /mnt/backup && sudo systemctl daemon-reload && sudo mount /mnt/backup
   sudo mkdir -p /mnt/backup/restic-repo /mnt/backup/storage
   sudo chown -R $USER: /mnt/backup/restic-repo /mnt/backup/storage
   ```
   `storage/` is free space for other things (ROMs, media), kept apart from the repo.
2. Install restic:
   ```
   sudo apt install -y restic
   ```
3. Pick a strong repository password and store it outside of git:
   ```
   (umask 077; head -c 32 /dev/urandom | base64 | tr -d "\n=" > ~/.restic-password)
   ```
   **Copy it into a password manager now** (`ssh homelab cat ~/.restic-password` from
   your own terminal). It lives only on the lab's internal disk, so if that disk dies,
   the backups on the USB drive can't be decrypted without this copy.
4. Initialize the repository:
   ```
   export RESTIC_REPOSITORY="/mnt/backup/restic-repo"
   export RESTIC_PASSWORD_FILE="$HOME/.restic-password"
   restic init
   ```
5. Do a manual first run of `scripts/restic-backup.sh` to confirm it works before
   automating it:
   ```
   ~/bin/restic-backup.sh
   restic snapshots
   ```
6. Prove a restore works, not just the backup. For example, pull the vault repo out of
   the Gitea dump and check it:
   ```
   d=$(mktemp -d)
   restic dump latest $HOME/homelab/gitea/dump/gitea-dump.tar | tar x -C $d repos
   git --git-dir=$d/repos/admin/obsidian-vault.git fsck && rm -rf $d
   ```

**Never commit `~/.restic-password` or the repo's actual data to git** — only the
script and these instructions belong in version control.
