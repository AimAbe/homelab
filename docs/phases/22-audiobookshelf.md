# Phase 22 — Audiobookshelf (Audiobooks, Podcasts, Ebooks)

## Goal

One place for audiobooks, podcasts and ebooks at `http://books.homelab`, with listening
and reading progress synced between the phone app and the browser. It's the "books"
counterpart to Jellyfin: same pattern (uid 1000, config under `~/homelab`). Audiobooks
are on the internal SSD in `~/media/audiobooks`; ebooks and podcasts are on the media
drive.

## Prerequisites

- Phase 12 done (`/mnt/media` mounted from the external drive)
- Phase 15 done (DNS), so `books.homelab` works on the phone

## Steps

1. Create the library folders, then copy and start the stack:
   ```
   ssh homelab 'mkdir -p ~/media/audiobooks /mnt/media/{books,podcasts}'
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
   ~/media/audiobooks/Author Name/Book Title/*.m4b (or *.mp3)
   ~/media/audiobooks/Author Name/Series Name/Book 1 - Title/*.mp3
   /mnt/media/books/Author Name/Book Title/book.epub
   ```
   From the laptop: `rsync -avP "Book Title/" "homelab:media/audiobooks/Author/Book Title/"`.
   Or upload in the web UI (**Upload** in the top bar).
6. Phone: install the **Audiobookshelf** app (or the third-party **ShelfPlayer**) and
   connect it to `http://books.homelab`. Download books for offline listening before
   a trip.
7. Homepage tile: in ABS, go to **Settings → API Keys** and create a key named
   `homepage`. Put it in `~/homelab/homepage/.env` as `HOMEPAGE_VAR_AUDIOBOOKSHELF_KEY`,
   then `cd ~/homelab/homepage && docker compose up -d`.

## Import a Humble Bundle library

[humble-bundler](https://github.com/jeanhaley32/humble-bundler) downloads the ebooks and
comics in the account straight onto the media drive. It signs in with the browser's session
cookie, so there's no password to store. Humble rebuilt its site in November 2026, which
broke the older `humblebundle-downloader` and its `_simpleauth_sess` cookie.

Two scripts wrap it:

- `scripts/humble-bundler-fixed.py` works around a crash on "No Content" entries and
  retries the download-link requests that Humble often rejects.
- `scripts/humble-download.sh` checks the mount, refuses to run twice at once, and starts
  the download.

1. Install the tool on the lab, pinned to a known commit, since it handles your session
   cookie:
   ```
   sudo apt install -y pipx
   pipx install git+https://github.com/jeanhaley32/humble-bundler.git@cc0eb1397e890cbab69b5c0fbfbf74de40de33a3
   mkdir -p ~/bin ~/.config/humble-bundler
   ```
   Then copy the scripts from the laptop:
   ```
   scp scripts/humble-bundler-fixed.py scripts/humble-download.sh homelab:bin/
   ssh homelab 'chmod +x ~/bin/humble-download.sh'
   ```
2. In the laptop's browser, log in to humblebundle.com and open the dev tools (F12):
   **Application → Cookies** in Chrome, **Storage → Cookies** in Firefox. Find the cookie
   whose name starts with `ory_session_`. It works like a password: never commit it.
3. On the lab, save it as one line, `name=value`, with the full cookie name:
   ```
   read -rs HB            # paste ory_session_...=VALUE, press Enter (nothing is shown)
   (umask 077; printf '%s\n' "$HB" > ~/.config/humble-bundler/cookie.txt); unset HB
   chmod 600 ~/.config/humble-bundler/cookie.txt
   ~/.local/bin/humble-bundler login-check -c ~/.config/humble-bundler/cookie.txt
   ```
   It should say `Logged in`.
4. Check the space, and pick bundles if you don't want them all:
   ```
   df -h /mnt/media
   ~/.local/bin/humble-bundler list -c ~/.config/humble-bundler/cookie.txt
   ```
   Comics are big: the first import here was 24 bundles and about 309 GB. To download only
   some bundles, put their IDs in `~/.config/humble-bundler/missing-bundles.txt`, one per
   line. Without that file, the script downloads everything.

   **Leave out bundles you've already filed by hand.** The tool only recognises its own
   folders and its cache, so it would download those books again as duplicates.
5. Download in tmux, as your normal user and **not** with `sudo`, so uid 1000 owns the files:
   ```
   tmux new -s humble
   ~/bin/humble-download.sh
   ```
   Detach with `Ctrl+B`, then `D`. It skips MOBI, the old Kindle format, and keeps every
   other ebook format, so many comics arrive as both CBZ and PDF.
6. When it finishes, scroll up and look for `Failed`. Run the script again until there are
   none: finished files are skipped.
7. ABS picks up new files by itself. If some books are missing, open the *Ebooks* library
   and scan it. Items that are only a ZIP file never appear, because ABS doesn't read those.

Files land in `Bundle Name/Book Title/`. That's one folder per book, as ABS wants, but
the bundle name sits where the author should be. A book with no author in its own
metadata shows the bundle as its author; fix it with **Match**. Many comics that come only
as PDF also arrive without a cover, which **Match** can add.

Finished files are recorded in `/mnt/media/books/.cache.json`, so don't delete it. With it
in place, you can move a downloaded book to an `Author/Title/` folder and it won't be
downloaded again.

After buying a bundle, add its ID to `missing-bundles.txt` if you use that file, then run the
script again, with a fresh cookie if the old one has expired.

Bundles that only contain keys for another site have no files here. Redeem those from their
page in the Humble library.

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
  and `~/media` must be owned by uid 1000 (`ls -ln /mnt/media ~/media`). Fix with
  `chown -R 1000:1000`.
- **Chapters split into separate books:** the files aren't in one folder per book.
  Move them into a single `Author/Title/` folder and rescan.
- **Wrong cover or metadata:** open the book → **Match** → pick the right result
  (Audible / Google Books / Open Library).
- **`humble-bundler` says "Not logged in":** the cookie expired, or its name or value was cut
  off when copied. Log in again and save a fresh one (Humble step 3).
- **"Signed url request was not accepted":** Humble rejected a request for download links. The
  script retries. If it still ends in `Failed to process bundle`, that bundle was skipped, so
  run the script again.
- **"Failed to process bundle" for every bundle, or a Python traceback:** Humble may have
  changed its site again. Check the humble-bundler repo for a newer commit.
- **Checksum warnings, or a file size that differs from Humble's list:** normal. Humble's
  catalog is out of date for some re-uploaded files. In the first import, 150 of 1,687 files
  had a different size, and all 150 passed a check for damaged or cut-off files.
- **Restoring:** restore `~/homelab/audiobookshelf` from restic. Or, on a fresh
  install, use **Settings → Backups → Upload** with a file from `metadata/backups`.
  The books themselves aren't in restic: audiobooks are only on the internal SSD
  (`~/media/audiobooks`), ebooks and podcasts only on the media drive. Keeping no
  second copy of the audiobooks is a deliberate choice for now, to save space on the
  drive.
