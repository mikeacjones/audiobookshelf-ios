#!/bin/bash
# Two throwaway Audiobookshelf servers with different libraries, for the
# live tests and for trying multi-account work by hand.
#
#   scripts/live_servers.sh run <command> [args...]
#
# Starts two fresh servers, creates their users and libraries, and runs the
# command with the TEST_RUNNER_SPOKENSHELF_LIVE* variables pointing at them.
# When the command ends, however it ends, both servers are removed with all
# their data; the exit status is the command's. Every run has servers of its
# own on free ports, so runs at the same time never meet. To work by hand:
# `scripts/live_servers.sh run bash` (the addresses are printed first).
#
# Server A: Pride and Prejudice, A Study in Scarlet, The Adventures of
#   Sherlock Holmes (six files); users root and reader.
# Server B: Emma, Persuasion, The Adventures of Sherlock Holmes; user root.
#   One title is on both, so "the same book on two servers" is covered; A's
#   second user covers "two users on one server".
#
# The audio is the demo library's public-domain Pride and Prejudice clip
# (SpokenShelf/Demo/SOURCES.md) in every file; the other titles are test
# data, not credits; every cover is the app's icon. Needs Docker, curl,
# jq and sips (macOS).
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
AUDIO="${LIVE_SERVERS_AUDIO:-$REPO/SpokenShelf/Demo/Fixtures/Audio}"
# Pinned: the app's tests were written against what this version answers.
IMAGE="${LIVE_SERVERS_IMAGE:-ghcr.io/advplyr/audiobookshelf:2.38.0}"
PASSWORD="${LIVE_SERVERS_PASSWORD:-spokenshelf-test}"
# shellcheck source=scripts/throwaway_containers.sh
. "$REPO/scripts/throwaway_containers.sh"

if [ "${1:-}" != run ] || [ $# -lt 2 ]; then
  sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2
fi
shift

name() { echo "spokenshelf-live-$$-$1"; }

# The books are put together in STAGE and copied into the containers, so
# no server reads or writes anything on this Mac.
STAGE=
cleanup() { remove_this_run; rm -rf "$STAGE"; }

book() { # server folder file...
  local dir="$STAGE/$1/$2"; shift 2
  mkdir -p "$dir"
  cp "$STAGE/cover.jpg" "$dir/cover.jpg"
  local n=1
  for f in "$@"; do
    cp "$AUDIO/$f" "$dir/$(printf '%02d' $n) - $f"
    n=$((n+1))
  done
}

# Folders are Author/Title or Author/Series/"N - Title", which the server
# reads as author, series and sequence. Server A's Sherlock Holmes is six
# files and over ten minutes long: the live tests want a book with three or
# more files and one longer than ten minutes.
content() {
  local c=demo-audio-pride-and-prejudice.m4a
  # Every book has a cover, for the cover tests: the app's icon.
  sips -s format jpeg -Z 600 "$REPO/SpokenShelf/Assets.xcassets/AppIcon.appiconset/icon-1024.png" \
    --out "$STAGE/cover.jpg" >/dev/null
  book a "Jane Austen/Pride and Prejudice" $c
  book a "Arthur Conan Doyle/Sherlock Holmes/1 - A Study in Scarlet" $c
  book a "Arthur Conan Doyle/Sherlock Holmes/3 - The Adventures of Sherlock Holmes" $c $c $c $c $c $c
  book b "Jane Austen/Emma" $c
  book b "Jane Austen/Persuasion" $c
  book b "Arthur Conan Doyle/Sherlock Holmes/3 - The Adventures of Sherlock Holmes" $c $c
}

create() { # server
  # The sign-in rate limit (40 requests per 10 minutes by default) is
  # lifted: test runs sign in far more often than a person does. Docker
  # picks a free port.
  docker create --name "$(name "$1")" --label "$RUN_LABEL=$OWNER" -p 127.0.0.1::80 \
    -e RATE_LIMIT_AUTH_MAX=0 "$IMAGE" >/dev/null
  docker cp "$STAGE/$1/." "$(name "$1"):/audiobooks"
}

address() { # server
  echo "http://$(docker port "$(name "$1")" 80/tcp | head -1)"
}

wait_up() { # address
  local deadline=$((SECONDS + 60))
  until curl -fsS "$1/status" >/dev/null 2>&1; do
    [ $SECONDS -lt $deadline ] || { echo "No server answered at $1" >&2; exit 1; }
    sleep 0.2
  done
}

setup() { # address library-name books [second-user]
  local base=$1 t lib total=0 deadline=$((SECONDS + 60))
  curl -fsS -X POST "$base/init" -H 'Content-Type: application/json' \
    -d "{\"newRoot\":{\"username\":\"root\",\"password\":\"$PASSWORD\"}}" >/dev/null
  t=$(curl -fsS -X POST "$base/login" -H 'Content-Type: application/json' -H 'x-return-tokens: true' \
    -d "{\"username\":\"root\",\"password\":\"$PASSWORD\"}" | jq -r '.user.accessToken // .user.token')
  lib=$(curl -fsS -X POST "$base/api/libraries" -H "Authorization: Bearer $t" -H 'Content-Type: application/json' \
    -d "{\"name\":\"$2\",\"folders\":[{\"fullPath\":\"/audiobooks\"}],\"mediaType\":\"book\",\"provider\":\"audible\"}" | jq -r .id)
  curl -fsS -X POST "$base/api/libraries/$lib/scan" -H "Authorization: Bearer $t" >/dev/null
  until [ "$total" -ge "$3" ]; do
    [ $SECONDS -lt $deadline ] || { echo "$base lists $total books, expected $3" >&2; exit 1; }
    sleep 0.2
    total=$(curl -fsS "$base/api/libraries/$lib/items?limit=1" -H "Authorization: Bearer $t" | jq -r .total)
  done
  if [ -n "${4:-}" ]; then
    # A new user is inactive unless asked for otherwise, and an inactive
    # user cannot sign in.
    curl -fsS -X POST "$base/api/users" -H "Authorization: Bearer $t" -H 'Content-Type: application/json' \
      -d "{\"username\":\"$4\",\"password\":\"$PASSWORD\",\"type\":\"user\",\"isActive\":true}" >/dev/null
  fi
}

for tool in docker jq curl; do
  command -v "$tool" >/dev/null || { echo "Needs $tool" >&2; exit 1; }
done
docker info >/dev/null 2>&1 || { echo "Docker is not running" >&2; exit 1; }

begin_run cleanup
STAGE=$(mktemp -d)
content
create a; create b
rm -rf "$STAGE"
docker start "$(name a)" "$(name b)" >/dev/null
URL_A=$(address a); URL_B=$(address b)
wait_up "$URL_A"; wait_up "$URL_B"
setup "$URL_A" "Shelf A" 3 reader & A=$!
setup "$URL_B" "Shelf B" 3 & B=$!
wait $A; wait $B

export TEST_RUNNER_SPOKENSHELF_LIVE_URL="$URL_A"
export TEST_RUNNER_SPOKENSHELF_LIVE_USER=root
export TEST_RUNNER_SPOKENSHELF_LIVE_PASS="$PASSWORD"
export TEST_RUNNER_SPOKENSHELF_LIVE_USER2=reader
export TEST_RUNNER_SPOKENSHELF_LIVE_PASS2="$PASSWORD"
export TEST_RUNNER_SPOKENSHELF_LIVE2_URL="$URL_B"
export TEST_RUNNER_SPOKENSHELF_LIVE2_USER=root
export TEST_RUNNER_SPOKENSHELF_LIVE2_PASS="$PASSWORD"
{
  echo "Server A: $URL_A  users root, reader   books: Pride and Prejudice, A Study in Scarlet, The Adventures of Sherlock Holmes"
  echo "Server B: $URL_B  user root            books: Emma, Persuasion, The Adventures of Sherlock Holmes"
  echo "Password for every user: $PASSWORD. Both are removed when this command ends: $*"
} >&2
run_command "$@"
