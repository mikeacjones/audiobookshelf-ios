#!/bin/bash
# Two throwaway Audiobookshelf servers with different libraries, for the
# live tests and for trying multi-account work by hand.
#
#   scripts/live_servers.sh run <command> [args...]
#
# Starts two fresh servers on free ports, runs the command with the
# TEST_RUNNER_SPOKENSHELF_LIVE* variables pointing at them, and removes
# both with all their data when it ends, however it ends. The exit status
# is the command's. `scripts/live_servers.sh run bash` gives a shell.
#
# Server A: Pride and Prejudice (tags Classics, Romance, Book Club), A
#   Study in Scarlet (none), The Adventures of Sherlock Holmes (six files;
#   Classics, Mystery); users root, reader, and limited (may edit, sees
#   only books tagged Classics: _USER3/_PASS3).
# Server B: Emma (Classics, Romance), Persuasion (none), The Adventures of
#   Sherlock Holmes (Mystery, Short Stories); user root.
#   One title is on both, so "the same book on two servers" is covered; A's
#   other users cover "two users on one server".
#
# Every file is the demo library's public-domain Pride and Prejudice clip
# (SpokenShelf/Demo/SOURCES.md); the other titles are test data, not
# credits. Every cover is the app's icon. Needs Docker, curl, jq and the
# bsdtar that macOS has as tar (it reads mtree file lists).
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
AUDIO="${LIVE_SERVERS_AUDIO:-$REPO/SpokenShelf/Demo/Fixtures/Audio}"
# Pinned: the app's tests were written against what this version answers.
IMAGE="${LIVE_SERVERS_IMAGE:-ghcr.io/advplyr/audiobookshelf:2.38.0}"
PASSWORD="${LIVE_SERVERS_PASSWORD:-spokenshelf-test}"

if [ "${1:-}" != run ] || [ $# -lt 2 ]; then
  sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 2
fi
shift

for tool in docker jq curl; do
  command -v "$tool" >/dev/null || { echo "Needs $tool" >&2; exit 1; }
done
docker info >/dev/null 2>&1 || { echo "Docker is not running" >&2; exit 1; }

# shellcheck source=scripts/throwaway_containers.sh
. "$REPO/scripts/throwaway_containers.sh"
trap end_run EXIT

name() { echo "spokenshelf-live-$$-$1"; }

# A book as lines of an mtree file list, which tar turns into an archive
# of the repository's files under their names in the library; the archive
# goes straight into the container, so nothing is staged on this Mac.
book() { # folder file...
  local dir=$1 n=1; shift
  entry "$dir/cover.png" "$REPO/SpokenShelf/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
  for f in "$@"; do
    entry "$dir/$(printf '%02d' $n) - $f" "$AUDIO/$f"
    n=$((n+1))
  done
}
entry() { # path-in-container source
  # mtree writes a space in a name as \040.
  printf 'audiobooks/%s type=file mode=0644 contents=%s\n' "${1// /\\040}" "${2// /\\040}"
}

# Folders are Author/Title or Author/Series/"N - Title", which the server
# reads as author, series and sequence. Server A's Sherlock Holmes is six
# files and over ten minutes long: the live tests want a book with three or
# more files and one longer than ten minutes.
c=demo-audio-pride-and-prejudice.m4a
books_a() {
  book "Jane Austen/Pride and Prejudice" $c
  book "Arthur Conan Doyle/Sherlock Holmes/1 - A Study in Scarlet" $c
  book "Arthur Conan Doyle/Sherlock Holmes/3 - The Adventures of Sherlock Holmes" $c $c $c $c $c $c
}
books_b() {
  book "Jane Austen/Emma" $c
  book "Jane Austen/Persuasion" $c
  book "Arthur Conan Doyle/Sherlock Holmes/3 - The Adventures of Sherlock Holmes" $c $c
}

for s in a b; do
  # The sign-in rate limit (40 requests per 10 minutes by default) is
  # lifted: test runs sign in far more often than a person does.
  docker create --name "$(name $s)" --label "$RUN" -p 127.0.0.1::80 \
    -e RATE_LIMIT_AUTH_MAX=0 "$IMAGE" >/dev/null
  { echo '#mtree'; "books_$s"; } | tar -cf - @- | docker cp - "$(name $s):/"
done
docker start "$(name a)" "$(name b)" >/dev/null
URL_A="http://$(docker port "$(name a)" 80/tcp | head -1)"
URL_B="http://$(docker port "$(name b)" 80/tcp | head -1)"

# As root on one server, with its items listed: users and tags.
user() { # name [fields to add, as JSON]
  # A new user is inactive unless asked for otherwise, and an inactive
  # user cannot sign in.
  curl -fsS -X POST "$base/api/users" -H "Authorization: Bearer $t" -H 'Content-Type: application/json' \
    -d "$(jq -cn --arg u "$1" --arg p "$PASSWORD" --argjson more "${2:-"{}"}" \
      '{username: $u, password: $p, type: "user", isActive: true} + $more')" >/dev/null
}
tag() { # title tag...
  local id; id=$(jq -r --arg t "$1" '.results[] | select(.media.metadata.title == $t) | .id' <<<"$items"); shift
  curl -fsS -X PATCH "$base/api/items/$id/media" -H "Authorization: Bearer $t" -H 'Content-Type: application/json' \
    -d "$(jq -cn '{tags: $ARGS.positional}' --args "$@")" >/dev/null
}
seed_a() {
  user reader
  # Sees only the books tagged Classics, and may edit them.
  user limited '{"permissions": {"update": true, "accessAllTags": false, "selectedTagsNotAccessible": false}, "itemTagsSelected": ["Classics"]}'
  tag "Pride and Prejudice" Classics Romance "Book Club"
  tag "The Adventures of Sherlock Holmes" Classics Mystery
}
seed_b() {
  tag "Emma" Classics Romance
  tag "The Adventures of Sherlock Holmes" Mystery "Short Stories"
}

setup() { # address library-name server
  local base=$1 t lib items total=0 deadline=$((SECONDS + 60))
  until curl -fsS "$base/status" >/dev/null 2>&1; do
    [ $SECONDS -lt $deadline ] || { echo "No server answered at $base" >&2; exit 1; }
    sleep 0.2
  done
  curl -fsS -X POST "$base/init" -H 'Content-Type: application/json' \
    -d "{\"newRoot\":{\"username\":\"root\",\"password\":\"$PASSWORD\"}}" >/dev/null
  t=$(curl -fsS -X POST "$base/login" -H 'Content-Type: application/json' -H 'x-return-tokens: true' \
    -d "{\"username\":\"root\",\"password\":\"$PASSWORD\"}" | jq -r '.user.accessToken // .user.token')
  lib=$(curl -fsS -X POST "$base/api/libraries" -H "Authorization: Bearer $t" -H 'Content-Type: application/json' \
    -d "{\"name\":\"$2\",\"folders\":[{\"fullPath\":\"/audiobooks\"}],\"mediaType\":\"book\",\"provider\":\"audible\"}" | jq -r .id)
  curl -fsS -X POST "$base/api/libraries/$lib/scan" -H "Authorization: Bearer $t" >/dev/null
  until [ "$total" -ge 3 ]; do
    [ $SECONDS -lt $deadline ] || { echo "$base lists $total books, expected 3" >&2; exit 1; }
    sleep 0.2
    # Counted from the list: a paged request's "total" is cached by the
    # server, so one asked for mid-scan can stay short for good.
    items=$(curl -fsS "$base/api/libraries/$lib/items" -H "Authorization: Bearer $t")
    total=$(jq -r ".results | length" <<<"$items")
  done
  "seed_$3"
}
setup "$URL_A" "Shelf A" a & A=$!
setup "$URL_B" "Shelf B" b & B=$!
wait $A; wait $B

export TEST_RUNNER_SPOKENSHELF_LIVE_URL="$URL_A"
export TEST_RUNNER_SPOKENSHELF_LIVE_USER=root
export TEST_RUNNER_SPOKENSHELF_LIVE_PASS="$PASSWORD"
export TEST_RUNNER_SPOKENSHELF_LIVE_USER2=reader
export TEST_RUNNER_SPOKENSHELF_LIVE_PASS2="$PASSWORD"
export TEST_RUNNER_SPOKENSHELF_LIVE_USER3=limited
export TEST_RUNNER_SPOKENSHELF_LIVE_PASS3="$PASSWORD"
export TEST_RUNNER_SPOKENSHELF_LIVE2_URL="$URL_B"
export TEST_RUNNER_SPOKENSHELF_LIVE2_USER=root
export TEST_RUNNER_SPOKENSHELF_LIVE2_PASS="$PASSWORD"
echo "Server A: $URL_A (root, reader, limited)  Server B: $URL_B (root)  password $PASSWORD" >&2
"$@"
