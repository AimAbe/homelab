# Phase 22 — Audiobookshelf (Audiobooks, Podcasts, Ebooks)

## Goal

One place for audiobooks, podcasts and ebooks at `http://books.homelab`, with listening
and reading progress synced between the phone app and the browser. It's the "books"
counterpart to Jellyfin: same pattern (uid 1000, files on the media drive, config under
`~/homelab`).

## Prerequisites

- Phase 12 done (`/mnt/media` mounted from the external drive)
- Phase 15 done (DNS), so `books.homelab` works on the phone

## Steps

1. Create the library folders on the media drive, then copy and start the stack:
   ```
   ssh homelab 'mkdir -p /mnt/media/{audiobooks,books,podcasts}'
   scp -r stacks/audiobookshelf homelab:~/homelab/
   ssh homelab 'cd ~/homelab/audiobookshelf && mkdir -p config metadata && docker compose up -d'
   ```
   Create the folders **before** starting. Otherwise Docker creates them as root and
   the container (uid 1000) can't write to them.
2. Open `http://books.homelab` and create the **root** user. That's the admin account.
3. Add libraries (**Settings → Libraries → Add**):
   - *Audiobooks*: type "Books", folder `/audiobooks`
   - *Ebooks*: type "Books", folder `/books`
   - *Podcasts*: type "Podcasts", folder `/podcasts`
4. Turn on its own database backups: **Settings → Backups**, enable automatic backups,
   daily at 03:00, keep 7. These land in `metadata/backups`, which the 03:30 restic run
   picks up. A backup ABS took itself is a safer restore point than a copy of a live
   SQLite file.
5. Add books. Folder layout matters: ABS treats **one folder as one book**:
   ```
   /mnt/media/audiobooks/Author Name/Book Title/*.m4b (or *.mp3)
   /mnt/media/audiobooks/Author Name/Series Name/Book 1 - Title/*.mp3
   /mnt/media/books/Author Name/Book Title/book.epub
   ```
   From the laptop: `rsync -avP "Book Title/" "homelab:/mnt/media/audiobooks/Author/Book Title/"`.
   Or upload in the web UI (**Upload** in the top bar).
6. Phone: install the **Audiobookshelf** app (or the third-party **ShelfPlayer**) and
   connect it to `http://books.homelab`. Download books for offline listening before
   a trip.
7. Homepage tile: in ABS, go to **Settings → API Keys** and create a key named
   `homepage`. Put it in `~/homelab/homepage/.env` as `HOMEPAGE_VAR_AUDIOBOOKSHELF_KEY`,
   then `cd ~/homelab/homepage && docker compose up -d`.

## Import a Humble Bundle library

[humblebundle-downloader](https://github.com/xtream1101/humblebundle-downloader) pulls
every ebook in the account straight onto the media drive. It signs in with the browser's
session cookie, so there's no password to store.

1. On the laptop, log in to humblebundle.com and open the dev tools (F12):
   **Application → Cookies** in Chrome, **Storage → Cookies** in Firefox. Copy the value
   of `_simpleauth_sess`. It works like a password: never commit it.
2. On the lab, install the tool and check the free space:
   ```
   sudo apt install -y pipx
   pipx install humblebundle-downloader
   pipx ensurepath        # then log out and back in
   df -h /mnt/media
   ```
3. Download as your normal user, **not** with `sudo`, so uid 1000 owns the files:
   ```
   mountpoint /mnt/media  # must say "is a mountpoint", or the books fill the SSD
   read -rs HB            # paste the cookie, press Enter (nothing is shown)
   hbd -s "$HB" --library-path /mnt/media/books --progress --platform ebook --exclude mobi
   unset HB
   ```
   `--exclude mobi` skips the old Kindle copies and keeps EPUB and PDF.
4. In ABS, open the *Ebooks* library and scan it.

Files land in `Bundle Name/Book Title/`. That's one folder per book, as ABS wants, but
the bundle name sits where the author should be. A book with no author in its own
metadata shows the bundle as its author; fix it with **Match**.

Run step 3 again after buying a bundle, with a fresh cookie if the old one has expired.
Finished files are recorded in `/mnt/media/books/.cache.json` and skipped, so don't
delete it. Moving a book to another folder is safe too. Add `--update` to also check for
revised editions of books you already have.

## Verification

- An audiobook plays in the phone app. Pause it, open it in the browser, and it resumes
  at the same spot.
- An EPUB opens in the browser reader.
- If you imported from Humble Bundle: a book from it opens in the *Ebooks* library.
- The Homepage tile shows library counts.
- After the next nightly run: `restic ls latest | grep audiobookshelf/config` lists
  the database.

## Troubleshooting

- **Library scan finds nothing / "permission denied":** the folders under `/mnt/media`
  must be owned by uid 1000 (`ls -ln /mnt/media`). Fix with `chown -R 1000:1000`.
- **Chapters split into separate books:** the files aren't in one folder per book.
  Move them into a single `Author/Title/` folder and rescan.
- **Wrong cover or metadata:** open the book → **Match** → pick the right result
  (Audible / Google Books / Open Library).
- **`hbd` says "Unable to download user-data, cookies missing?":** the cookie expired or
  was cut off when copied. Log in again and copy a fresh value.
- **Restoring:** restore `~/homelab/audiobookshelf` from restic. Or, on a fresh
  install, use **Settings → Backups → Upload** with a file from `metadata/backups`.
  The books themselves are on the media drive and aren't in restic.
