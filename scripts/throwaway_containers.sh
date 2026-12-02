# shellcheck shell=bash
# Sourced by live_servers.sh and screenshots/server.sh, which label every
# container they start with RUN and trap end_run on exit. A run killed
# outright cannot, so sourcing this first removes the labelled containers
# whose run is gone. The label holds the run's pid and start time, so a new
# process given the same pid is not taken for it; the time is read in the
# C locale and UTC, so runs with other settings read it the same way.

started() { LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' _; }
RUN="spokenshelf.run=$$/$(started $$)"

# The script's own children go first: a run ending on a signal must not
# leave its command (or the screenshot proxy) going against servers that
# are about to go.
end_run() {
  pkill -TERM -P $$ || true
  docker ps -aq --filter "label=$RUN" | xargs docker rm -f -v >/dev/null
}

docker ps -a --filter label=spokenshelf.run --format '{{.ID}} {{.Label "spokenshelf.run"}}' |
  while read -r id run; do
    # Another run starting now may have removed it already.
    [ "$run" = "${run%%/*}/$(started "${run%%/*}")" ] || docker rm -f -v "$id" >/dev/null 2>&1 || true
  done
