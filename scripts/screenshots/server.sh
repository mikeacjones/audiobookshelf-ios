#!/bin/bash
# The Audiobookshelf server the App Store screenshots are taken against: one
# local server in Docker, holding the library that build_library.py makes
# from catalog.json, with a listener whose account is part-way through it.
#
#   scripts/screenshots/server.sh run <command> [args...]
#
# Builds the library if needed, starts a fresh server, sets the account's
# state, runs the command with TEST_RUNNER_SCREENSHOT_SERVER_URL, _USER and
# _PASS set, and removes the server with its data when the command ends,
# however it ends. The exit status is the command's.
# `scripts/screenshots/server.sh run bash` gives a shell.
#
# The app signs in on 127.0.0.1:13411, a local proxy that passes everything
# through and slows only book downloads, so a screenshot can show one under
# way (slow_proxy.py). That port is fixed because the app shows an
# account's host and port; the server behind it is on a free port.
#
# .screenshot-library/ (not committed) holds what build_library.py makes,
# slow to make and the same every time; the server mounts it read-only.
# Needs Docker, curl, lsof, python3 and swift.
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

if [ "${1:-}" != run ] || [ $# -lt 2 ]; then
  sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2
fi
shift

for tool in docker curl lsof python3 swift; do
  command -v "$tool" >/dev/null || { echo "Needs $tool" >&2; exit 1; }
done
docker info >/dev/null 2>&1 || { echo "Docker is not running" >&2; exit 1; }

listener() { lsof -nP -tiTCP:"$PROXY_PORT" -sTCP:LISTEN 2>/dev/null; }
if listener >/dev/null; then
  echo "127.0.0.1:$PROXY_PORT is in use (pid $(listener | head -1)): another screenshot server is running" >&2
  exit 1
fi

# shellcheck source=scripts/throwaway_containers.sh
. "$REPO/scripts/throwaway_containers.sh"
PROXY=
# The proxy is stopped here so that the port is free for the next run at
# once; it also ends by itself, within a second, if this script is killed.
trap 'remove_run_containers; [ -z "$PROXY" ] || kill "$PROXY" 2>/dev/null' EXIT

# Only what is missing is made; --force rebuilds.
python3 -I "$HERE/build_library.py"

# The sign-in rate limit is lifted: a capture signs in on every simulator,
# several times.
docker run -d --name "spokenshelf-screenshots-$$" --label "$RUN" -p 127.0.0.1::80 \
  -e RATE_LIMIT_AUTH_MAX=0 -v "$DATA/library:/audiobooks:ro" "$IMAGE" >/dev/null
SERVER="http://$(docker port "spokenshelf-screenshots-$$" 80/tcp | head -1)"
deadline=$((SECONDS + 90))
until curl -fsS "$SERVER/status" >/dev/null 2>&1; do
  [ $SECONDS -lt $deadline ] || { echo "The server did not answer at $SERVER" >&2; exit 1; }
  sleep 0.2
done
python3 -I "$HERE/server_state.py" "$SERVER" "$ROOT_PASSWORD" "$LISTENER" "$LISTENER_PASSWORD"

python3 -I "$HERE/slow_proxy.py" "$PROXY_PORT" "${SERVER##*:}" "$DOWNLOAD_RATE" >/dev/null 2>&1 &
PROXY=$!
# Ready when this run's proxy is the one listening, not another run's.
until [ "$(listener)" = "$PROXY" ]; do
  kill -0 "$PROXY" 2>/dev/null || { echo "The download proxy could not listen on 127.0.0.1:$PROXY_PORT" >&2; exit 1; }
  sleep 0.2
done

# xcodebuild passes TEST_RUNNER_ variables to the tests without the prefix.
export TEST_RUNNER_SCREENSHOT_SERVER_URL="http://127.0.0.1:$PROXY_PORT"
export TEST_RUNNER_SCREENSHOT_SERVER_USER="$LISTENER"
export TEST_RUNNER_SCREENSHOT_SERVER_PASS="$LISTENER_PASSWORD"
echo "Server: $SERVER (root / $ROOT_PASSWORD)  Sign in: http://127.0.0.1:$PROXY_PORT ($LISTENER / $LISTENER_PASSWORD)" >&2
"$@"
