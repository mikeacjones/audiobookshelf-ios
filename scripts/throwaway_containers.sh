# shellcheck shell=bash
# Sourced by live_servers.sh and screenshots/server.sh, which label every
# container they start with RUN and trap end_run on exit. A run killed
# outright cannot, so sourcing this first removes the labelled containers
# whose run is gone. The label holds the run's pid and start time, so a new
# process given the same pid is not taken for it; the time is read in the
# C locale and UTC, so runs with other settings read it the same way.

started() { LC_ALL=C TZ=UTC0 ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' _; }
RUN="spokenshelf.run=$$/$(started $$)"

# What the script itself started (the command, the screenshot proxy) goes
# first: a run ending on a signal must not leave it going against servers
# that are about to go. Only these pids: after an `exec`, the script's
# shell may have other children that are not the run's.
OWN=
end_run() {
  # shellcheck disable=SC2086 # one pid a word
  [ -z "$OWN" ] || kill -TERM $OWN 2>/dev/null || true
  docker ps -aq --filter "label=$RUN" | xargs docker rm -f -v >/dev/null
}

# Runs the command with this shell's input and returns its status. In the
# background so that its pid is known, and a signal ends the script (and,
# through end_run, the command) at once.
run_command() { # command [args...]
  "$@" <&0 &
  OWN="$OWN $!"
  wait $!
}

# By container id only, the label read from that id: nothing in a label
# can name another container.
for id in $(docker ps -aq --filter label=spokenshelf.run); do
  run=$(docker inspect -f '{{index .Config.Labels "spokenshelf.run"}}' "$id" 2>/dev/null) || continue
  # Another run starting now may have removed it already.
  [ "$run" = "${run%%/*}/$(started "${run%%/*}")" ] || docker rm -f -v "$id" >/dev/null 2>&1 || true
done
