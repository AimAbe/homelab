#!/usr/bin/env bash
# Download Humble Bundle ebooks into the Audiobookshelf library. Safe to rerun:
# finished files are skipped. See docs/phases/22-audiobookshelf.md.
#
# With ~/.config/humble-bundler/missing-bundles.txt (one bundle ID per line) only those
# bundles are downloaded. Without it, the whole library is.
set -uo pipefail

CONF="$HOME/.config/humble-bundler"
PYTHON="$HOME/.local/share/pipx/venvs/humble-bundler/bin/python"
LIBRARY=/mnt/media/books

exec 9>"$CONF/download.lock"
flock -n 9 || { echo "A download is already running." >&2; exit 1; }
mountpoint -q /mnt/media || { echo "/mnt/media is not mounted." >&2; exit 1; }

keys=()
if [ -e "$CONF/missing-bundles.txt" ]; then
  mapfile -t keys < <(grep -v '^[[:space:]]*$' "$CONF/missing-bundles.txt")
  [ "${#keys[@]}" -gt 0 ] || { echo "missing-bundles.txt is empty." >&2; exit 1; }
  keys=(-k "${keys[@]}")
fi

rm -f "$CONF/last-exit"
"$PYTHON" "$HOME/bin/humble-bundler-fixed.py" download \
  -c "$CONF/cookie.txt" -l "$LIBRARY" -p ebook -e mobi --progress "${keys[@]}"
rc=$?
echo "$rc" > "$CONF/last-exit"
echo "humble download finished, exit code $rc"
exit "$rc"
