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

## Verification

- An audiobook plays in the phone app. Pause it, open it in the browser, and it resumes
  at the same spot.
- An EPUB opens in the browser reader.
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
- **Restoring:** restore `~/homelab/audiobookshelf` from restic. Or, on a fresh
  install, use **Settings → Backups → Upload** with a file from `metadata/backups`.
  The books themselves are on the media drive and aren't in restic.
