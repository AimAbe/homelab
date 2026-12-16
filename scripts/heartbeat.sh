#!/usr/bin/env bash
# Outside check: tells Healthchecks.io the lab is alive, every 5 minutes from cron.
# If the pings stop (server, SSD, power or internet down), Healthchecks.io alerts from
# its side, which the lab's own Alertmanager can't do. See docs/phases/17-*.md.
#
# Success ping: the SSD really works and the alerting containers are running.
# /fail ping:   the script can run, but one of those checks failed.
# No ping:      everything else.
set -uo pipefail

URL_FILE="${HEARTBEAT_URL_FILE:-$HOME/.heartbeat-url}"   # secret: anyone with it can fake a ping
CONTAINERS="${HEARTBEAT_CONTAINERS:-prometheus alertmanager alertmanager-ntfy ntfy}"
TEST_FILE="${HEARTBEAT_TEST_FILE:-$HOME/.heartbeat-disk-test}"

[ -s "$URL_FILE" ] || { echo "heartbeat: no ping URL in $URL_FILE" >&2; exit 1; }
read -r URL < "$URL_FILE"

# One run at a time: a hung disk must not pile up processes.
exec 9>"/tmp/heartbeat-$UID.lock"
flock -n 9 || exit 1

problems=()

# Direct I/O skips the page cache. On 2026-12-14 the SSD was gone, but whatever was
# already in memory kept answering, so a normal read could have looked fine.
if ! timeout 20 dd if=/dev/urandom of="$TEST_FILE" bs=4096 count=1 oflag=direct conv=fsync status=none 2>/dev/null ||
   ! timeout 20 dd if="$TEST_FILE" of=/dev/null bs=4096 iflag=direct status=none 2>/dev/null; then
  problems+=("disk read/write failed")
fi

for c in $CONTAINERS; do
  state=$(timeout 20 docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null)
  [ "$state" = "true" ] || problems+=("container $c is not running")
done

if [ ${#problems[@]} -eq 0 ]; then
  curl -fsS -m 10 --retry 3 -o /dev/null "$URL"
else
  message=$(printf '%s\n' "${problems[@]}")
  echo "heartbeat: $message" >&2
  curl -fsS -m 10 --retry 3 -o /dev/null --data-raw "$message" "$URL/fail"
  exit 1
fi
