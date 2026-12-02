# shellcheck shell=bash
# Sourced by live_servers.sh and screenshots/server.sh, which label every
# container they start with RUN and remove it with remove_run_containers
# on exit. A run killed outright cannot, so sourcing this first removes the
# labelled containers whose run is gone. The label holds the run's pid and
# start time, so a new process given the same pid is not taken for it. The
# time is read in the C locale and UTC, so that runs with different locale
# or TZ settings write and read it the same way.

started() { LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' _; }
RUN="spokenshelf.run=$$/$(started $$)"

remove_run_containers() {
  local ids
  ids=$(docker ps -aq --filter "label=$RUN")
  # shellcheck disable=SC2086 # one id a word
  [ -z "$ids" ] || docker rm -f -v $ids >/dev/null
}

docker ps -a --filter label=spokenshelf.run --format '{{.ID}} {{.Label "spokenshelf.run"}}' |
  while read -r id run; do
    # Another run starting now may have removed it already.
    [ "$run" = "${run%%/*}/$(started "${run%%/*}")" ] || docker rm -f -v "$id" >/dev/null 2>&1 || true
  done
