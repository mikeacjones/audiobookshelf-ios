#!/bin/bash
# The Audiobookshelf server the App Store screenshots are taken against: one
# local server in Docker, holding the library that build_library.py makes
# from catalog.json, with a listener whose account is part-way through it.
#
#   scripts/screenshots/server.sh run <command> [args...]
#
# Builds the library if needed, starts a fresh server, sets the account's
# state, and runs the command with SCREENSHOT_SERVER_URL, _USER and _PASS
# set. When the command ends, however it ends, the server is removed with
# its data; the exit status is the command's. scripts/capture_screenshots.sh
# runs itself this way. To look at the library or the account by hand:
# `scripts/screenshots/server.sh run bash` (the addresses are printed first).
# Inside a run, `scripts/screenshots/server.sh restore` puts the account
# back as it was.
#
# The app signs in on 127.0.0.1:13411, a local proxy that passes everything
# through and slows only book downloads, so a screenshot can show one under
# way (slow_proxy.py). That address is fixed because the app shows an
# account's host and port; the server behind it is on a free port.
#
# .screenshot-library/ (not committed) holds what build_library.py makes:
# artwork, covers, audio and the books, slow to make and the same every
# time, so it is kept. The server only reads it; its own data is in the
# container. Needs Docker, curl, python3 and swift.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
DATA="${SCREENSHOT_LIBRARY_DIR:-$REPO/.screenshot-library}"
# Pinned to the version scripts/live_servers.sh uses, which the app's tests
# were written against.
IMAGE="${SCREENSHOT_SERVER_IMAGE:-ghcr.io/advplyr/audiobookshelf:2.38.0}"
PROXY_PORT=13411
# Invented account details, for a server that only this Mac can reach.
ROOT_PASSWORD="${SCREENSHOT_ROOT_PASSWORD:-spokenshelf-screens}"
LISTENER="${SCREENSHOT_USER:-reader}"
LISTENER_PASSWORD="${SCREENSHOT_PASSWORD:-spokenshelf-screens}"
# Bytes a second for a book download through the proxy.
DOWNLOAD_RATE="${SCREENSHOT_DOWNLOAD_RATE:-40000}"

restore() { # server-address
  python3 -I "$HERE/server_state.py" "$1" "$ROOT_PASSWORD" "$LISTENER" "$LISTENER_PASSWORD"
}

case "${1:-}" in
  run) [ $# -ge 2 ] || { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 2; } ;;
  restore)
    [ -n "${SCREENSHOT_SERVER_DIRECT_URL:-}" ] || { echo "restore works inside a run only" >&2; exit 2; }
    restore "$SCREENSHOT_SERVER_DIRECT_URL"; exit ;;
  *) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
shift

# shellcheck source=scripts/throwaway_containers.sh
. "$REPO/scripts/throwaway_containers.sh"

for tool in docker curl python3 swift; do
  command -v "$tool" >/dev/null || { echo "Needs $tool" >&2; exit 1; }
done
docker info >/dev/null 2>&1 || { echo "Docker is not running" >&2; exit 1; }

PROXY=
cleanup() {
  [ -z "$PROXY" ] || kill "$PROXY" 2>/dev/null || true
  remove_this_run
}
begin_run cleanup

# Only what is missing is made; --force rebuilds.
python3 -I "$HERE/build_library.py"

# The sign-in rate limit is lifted: a capture signs in on every simulator,
# several times.
docker run -d --name "spokenshelf-screenshots-$$" --label "$RUN_LABEL=$OWNER" -p 127.0.0.1::80 \
  -e RATE_LIMIT_AUTH_MAX=0 -v "$DATA/library:/audiobooks:ro" "$IMAGE" >/dev/null
SERVER="http://$(docker port "spokenshelf-screenshots-$$" 80/tcp | head -1)"
deadline=$((SECONDS + 90))
until curl -fsS "$SERVER/status" >/dev/null 2>&1; do
  [ $SECONDS -lt $deadline ] || { echo "The server did not answer at $SERVER" >&2; exit 1; }
  sleep 0.2
done
restore "$SERVER"

python3 -I "$HERE/slow_proxy.py" "$PROXY_PORT" "${SERVER##*:}" "$DOWNLOAD_RATE" >/dev/null 2>&1 &
PROXY=$!
until curl -fsS "http://127.0.0.1:$PROXY_PORT/status" >/dev/null 2>&1; do
  kill -0 "$PROXY" 2>/dev/null || { echo "The download proxy could not listen on 127.0.0.1:$PROXY_PORT" >&2; exit 1; }
  sleep 0.2
done

export SCREENSHOT_SERVER_URL="http://127.0.0.1:$PROXY_PORT"
export SCREENSHOT_SERVER_USER="$LISTENER"
export SCREENSHOT_SERVER_PASS="$LISTENER_PASSWORD"
export SCREENSHOT_SERVER_DIRECT_URL="$SERVER"
{
  echo "Server:  $SERVER   (root / $ROOT_PASSWORD, for the web page)"
  echo "Sign in: $SCREENSHOT_SERVER_URL   user $LISTENER, password $LISTENER_PASSWORD"
  echo "Removed when this command ends: $*"
} >&2
run_command "$@"
