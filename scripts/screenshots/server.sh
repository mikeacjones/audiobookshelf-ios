#!/bin/bash
# The Audiobookshelf server the App Store screenshots are taken against: one
# local server in Docker, holding the library that build_library.py makes
# from catalog.json, with a listener whose account is part-way through it.
#
#   scripts/screenshots/server.sh up      build the library if needed, start the server, set the account's state (safe to repeat)
#   scripts/screenshots/server.sh env     print the variables the capture takes
#   scripts/screenshots/server.sh down    stop the server (data kept)
#   scripts/screenshots/server.sh reset   down, delete the server's data (not the library), up
#
# The server answers on 127.0.0.1:13410. The app signs in on 13411, a local
# proxy that passes everything through and slows only book downloads, so a
# screenshot can show one under way (slow_proxy.py). Ports 13401 and 13402
# belong to scripts/live_servers.sh and are not touched.
#
# Everything generated is in .screenshot-library/, which is not committed.
# Needs Docker, curl, python3 and swift.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
DATA="${SCREENSHOT_LIBRARY_DIR:-$REPO/.screenshot-library}"
# Pinned to the version scripts/live_servers.sh uses, which the app's tests
# were written against.
IMAGE="${SCREENSHOT_SERVER_IMAGE:-ghcr.io/advplyr/audiobookshelf:2.38.0}"
NAME=spokenshelf-screenshots
PORT=13410
PROXY_PORT=13411
# Invented account details, for a server that only this Mac can reach.
ROOT_PASSWORD="${SCREENSHOT_ROOT_PASSWORD:-spokenshelf-screens}"
LISTENER="${SCREENSHOT_USER:-reader}"
LISTENER_PASSWORD="${SCREENSHOT_PASSWORD:-spokenshelf-screens}"
# Bytes a second for a book download through the proxy.
DOWNLOAD_RATE="${SCREENSHOT_DOWNLOAD_RATE:-60000}"
PIDFILE="$DATA/server/proxy.pid"

needs() {
  for tool in docker curl python3 swift; do
    command -v "$tool" >/dev/null || { echo "Needs $tool" >&2; exit 1; }
  done
  docker info >/dev/null 2>&1 || { echo "Docker is not running" >&2; exit 1; }
}

start_server() {
  mkdir -p "$DATA/server/config" "$DATA/server/metadata"
  if ! docker ps --format '{{.Names}}' | grep -qx "$NAME"; then
    docker rm -f "$NAME" >/dev/null 2>&1 || true
    # The sign-in rate limit is lifted: a capture signs in on every
    # simulator, several times. The library is read-only to the server.
    docker run -d --name "$NAME" -p "127.0.0.1:$PORT:80" \
      -e RATE_LIMIT_AUTH_MAX=0 \
      -v "$DATA/server/config:/config" -v "$DATA/server/metadata:/metadata" -v "$DATA/library:/audiobooks:ro" \
      "$IMAGE" >/dev/null
  fi
  for _ in $(seq 1 90); do
    if curl -fsS "http://127.0.0.1:$PORT/status" >/dev/null 2>&1; then return; fi
    sleep 1
  done
  echo "The server did not answer at http://127.0.0.1:$PORT" >&2; exit 1
}

stop_proxy() {
  if [ -f "$PIDFILE" ]; then
    kill "$(cat "$PIDFILE")" 2>/dev/null || true
    rm -f "$PIDFILE"
  fi
}

start_proxy() {
  stop_proxy
  nohup python3 -I "$HERE/slow_proxy.py" "$PROXY_PORT" "$PORT" "$DOWNLOAD_RATE" >/dev/null 2>&1 &
  echo $! > "$PIDFILE"
  for _ in $(seq 1 20); do
    if curl -fsS "http://127.0.0.1:$PROXY_PORT/status" >/dev/null 2>&1; then return; fi
    sleep 0.5
  done
  echo "The download proxy did not answer at http://127.0.0.1:$PROXY_PORT" >&2; exit 1
}

env_lines() {
  cat <<LINES
SCREENSHOT_SERVER_URL=http://127.0.0.1:$PROXY_PORT
SCREENSHOT_SERVER_USER=$LISTENER
SCREENSHOT_SERVER_PASS=$LISTENER_PASSWORD
LINES
}

up() {
  needs
  # Only what is missing is made; --force rebuilds.
  python3 -I "$HERE/build_library.py"
  start_server
  python3 -I "$HERE/server_state.py" "http://127.0.0.1:$PORT" "$ROOT_PASSWORD" "$LISTENER" "$LISTENER_PASSWORD"
  start_proxy
  echo "Server:  http://127.0.0.1:$PORT   (root / $ROOT_PASSWORD, for the web page)"
  echo "Sign in: http://127.0.0.1:$PROXY_PORT   user $LISTENER, password $LISTENER_PASSWORD"
  echo
  env_lines
}

down() {
  stop_proxy
  docker rm -f "$NAME" >/dev/null 2>&1 || true
}

case "${1:-}" in
  up) up ;;
  env) env_lines ;;
  down) down ;;
  reset) needs; down; rm -rf "$DATA/server"; up ;;
  *) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
