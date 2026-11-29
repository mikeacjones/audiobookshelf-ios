#!/bin/bash
# Two local Audiobookshelf servers with different libraries, for the
# two-server live tests and for trying multi-account work by hand.
#
#   scripts/live_servers.sh up      start both, create users and libraries (safe to repeat)
#   scripts/live_servers.sh env     print the variables the live tests take
#   scripts/live_servers.sh down    stop and remove the containers (data kept)
#   scripts/live_servers.sh reset   down, delete all data, up
#
# Server A (port 13401): Pride and Prejudice, A Study in Scarlet, The
#   Adventures of Sherlock Holmes (six files); users root and reader.
# Server B (port 13402): Emma, Persuasion, The Adventures of Sherlock Holmes;
#   user root. One title is on both, so "the same book on two servers" is
#   covered; A's second user covers "two users on one server".
#
# The audio is the app's bundled public-domain clips (SpokenShelf/Demo/
# SOURCES.md); titles other than Pride and Prejudice and Sherlock Holmes
# reuse a clip and are test data, not credits. Needs Docker, curl and jq.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
DATA="${LIVE_SERVERS_DIR:-$REPO/.live-servers}"
AUDIO="${LIVE_SERVERS_AUDIO:-$REPO/SpokenShelf/Demo/Fixtures/Audio}"
# Pinned: the app's tests were written against what this version answers.
IMAGE="${LIVE_SERVERS_IMAGE:-ghcr.io/advplyr/audiobookshelf:2.38.0}"
PASSWORD="${LIVE_SERVERS_PASSWORD:-spokenshelf-test}"
PORT_A=13401
PORT_B=13402

name() { echo "spokenshelf-live-$1"; }
url() { if [ "$1" = a ]; then echo "http://127.0.0.1:$PORT_A"; else echo "http://127.0.0.1:$PORT_B"; fi; }
port() { if [ "$1" = a ]; then echo $PORT_A; else echo $PORT_B; fi; }

COVERS="${LIVE_SERVERS_COVERS:-$REPO/SpokenShelf/Demo/Fixtures/Covers}"

book() { # server folder cover file...
  local dir="$DATA/$1/audiobooks/$2" cover=$3; shift 3
  mkdir -p "$dir"
  cp -n "$COVERS/demo-cover-li-$cover.jpg" "$dir/cover.jpg" 2>/dev/null || true
  local n=1
  # Copied to a temporary name and renamed, so an interrupted run never
  # leaves half a file that a later run would keep.
  for f in "$@"; do
    local to="$dir/$(printf '%02d' $n) - $f"
    [ -f "$to" ] || { cp "$AUDIO/$f" "$to.part" && mv "$to.part" "$to"; }
    n=$((n+1))
  done
}

# Folders are Author/Title or Author/Series/"N - Title", which the server
# reads as author, series and sequence. Server A's Sherlock Holmes is six
# files and over ten minutes long: the live tests want a book with three or
# more files and one longer than ten minutes.
content() {
  local pp=demo-audio-pride-and-prejudice.m4a s1=demo-audio-scandal-in-bohemia-1.m4a s2=demo-audio-scandal-in-bohemia-2.m4a
  book a "Jane Austen/Pride and Prejudice" pride-and-prejudice $pp
  book a "Arthur Conan Doyle/Sherlock Holmes/1 - A Study in Scarlet" a-study-in-scarlet $s2
  book a "Arthur Conan Doyle/Sherlock Holmes/3 - The Adventures of Sherlock Holmes" the-adventures-of-sherlock-holmes $s1 $s2 $s1 $s2 $s1 $s2
  book b "Jane Austen/Emma" emma $pp
  book b "Jane Austen/Persuasion" persuasion $pp
  book b "Arthur Conan Doyle/Sherlock Holmes/3 - The Adventures of Sherlock Holmes" the-adventures-of-sherlock-holmes $s1 $s2
}

start() { # server
  local s=$1
  mkdir -p "$DATA/$s/config" "$DATA/$s/metadata" "$DATA/$s/audiobooks"
  if docker ps --format '{{.Names}}' | grep -qx "$(name $s)"; then return; fi
  docker rm -f "$(name $s)" >/dev/null 2>&1 || true
  # The sign-in rate limit (40 requests per 10 minutes by default) is
  # lifted: test runs sign in far more often than a person does.
  docker run -d --name "$(name $s)" -p "127.0.0.1:$(port $s):80" \
    -e RATE_LIMIT_AUTH_MAX=0 \
    -v "$DATA/$s/config:/config" -v "$DATA/$s/metadata:/metadata" -v "$DATA/$s/audiobooks:/audiobooks" \
    "$IMAGE" >/dev/null
}

wait_up() { # server
  for _ in $(seq 1 60); do
    if curl -fsS "$(url $1)/status" >/dev/null 2>&1; then return; fi
    sleep 1
  done
  echo "Server $1 did not answer at $(url $1)" >&2; exit 1
}

token() { # server user
  curl -fsS -X POST "$(url $1)/login" -H 'Content-Type: application/json' -H 'x-return-tokens: true' \
    -d "{\"username\":\"$2\",\"password\":\"$PASSWORD\"}" | jq -r '.user.accessToken // .user.token'
}

setup() { # server library-name expected-books
  local s=$1 base; base=$(url $s)
  if [ "$(curl -fsS "$base/status" | jq -r .isInit)" != true ]; then
    curl -fsS -X POST "$base/init" -H 'Content-Type: application/json' \
      -d "{\"newRoot\":{\"username\":\"root\",\"password\":\"$PASSWORD\"}}" >/dev/null
  fi
  local t; t=$(token $s root)
  local lib; lib=$(curl -fsS "$base/api/libraries" -H "Authorization: Bearer $t" | jq -r '.libraries[0].id // empty')
  if [ -z "$lib" ]; then
    lib=$(curl -fsS -X POST "$base/api/libraries" -H "Authorization: Bearer $t" -H 'Content-Type: application/json' \
      -d "{\"name\":\"$2\",\"folders\":[{\"fullPath\":\"/audiobooks\"}],\"mediaType\":\"book\",\"provider\":\"audible\"}" | jq -r .id)
  fi
  curl -fsS -X POST "$base/api/libraries/$lib/scan" -H "Authorization: Bearer $t" >/dev/null
  local total=0
  for _ in $(seq 1 60); do
    total=$(curl -fsS "$base/api/libraries/$lib/items?limit=1" -H "Authorization: Bearer $t" | jq -r .total)
    [ "$total" -ge "$3" ] 2>/dev/null && break
    sleep 1
  done
  # At least: a book folder added by hand for a test is not an error.
  if ! [ "$total" -ge "$3" ] 2>/dev/null; then echo "Server $s lists $total books, expected at least $3" >&2; exit 1; fi
  if [ "$s" = a ]; then
    # A new user is inactive unless asked for otherwise, and an inactive
    # user cannot sign in.
    local id; id=$(curl -fsS "$base/api/users" -H "Authorization: Bearer $t" | jq -r '.users[] | select(.username == "reader") | .id')
    if [ -z "$id" ]; then
      curl -fsS -X POST "$base/api/users" -H "Authorization: Bearer $t" -H 'Content-Type: application/json' \
        -d "{\"username\":\"reader\",\"password\":\"$PASSWORD\",\"type\":\"user\",\"isActive\":true}" >/dev/null
    else
      curl -fsS -X PATCH "$base/api/users/$id" -H "Authorization: Bearer $t" -H 'Content-Type: application/json' \
        -d '{"isActive":true}' >/dev/null
    fi
  fi
}

env_lines() {
  cat <<LINES
TEST_RUNNER_SPOKENSHELF_LIVE_URL=$(url a)
TEST_RUNNER_SPOKENSHELF_LIVE_USER=root
TEST_RUNNER_SPOKENSHELF_LIVE_PASS=$PASSWORD
TEST_RUNNER_SPOKENSHELF_LIVE_USER2=reader
TEST_RUNNER_SPOKENSHELF_LIVE_PASS2=$PASSWORD
TEST_RUNNER_SPOKENSHELF_LIVE2_URL=$(url b)
TEST_RUNNER_SPOKENSHELF_LIVE2_USER=root
TEST_RUNNER_SPOKENSHELF_LIVE2_PASS=$PASSWORD
LINES
}

needs() {
  for tool in docker jq curl; do
    command -v "$tool" >/dev/null || { echo "Needs $tool" >&2; exit 1; }
  done
  docker info >/dev/null 2>&1 || { echo "Docker is not running" >&2; exit 1; }
}

up() {
  needs
  content
  start a; start b
  wait_up a; wait_up b
  setup a "Shelf A" 3
  setup b "Shelf B" 3
  echo "Server A: $(url a)  users root, reader   books: Pride and Prejudice, A Study in Scarlet, The Adventures of Sherlock Holmes"
  echo "Server B: $(url b)  user root            books: Emma, Persuasion, The Adventures of Sherlock Holmes"
  echo "Password for every user: $PASSWORD"
  echo
  env_lines
}

down() { docker rm -f "$(name a)" "$(name b)" >/dev/null 2>&1 || true; }

case "${1:-}" in
  up) up ;;
  env) env_lines ;;
  down) down ;;
  reset) needs; down; rm -rf "$DATA"; up ;;
  *) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
