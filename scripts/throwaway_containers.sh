# shellcheck shell=bash
# Sourced by the scripts that start Docker containers (live_servers.sh,
# screenshots/server.sh); not run by itself.
#
# A container belongs to one run of one command. It carries the label
# spokenshelf.run=<host>/<pid>/<start time> of the script that started it,
# and that script removes it, with its volumes, when it ends: done,
# failed, interrupted or terminated. A run killed outright (SIGKILL, a
# closed terminal that took it down, a reboot) cannot, so every run first
# removes the labelled containers whose owner is no longer running. The
# start time tells a live owner from a new process that was given the same
# pid. Containers without the label are never touched.

RUN_LABEL=spokenshelf.run

run_owner() { # pid
  echo "$(hostname)/$1/$(ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' _)"
}
OWNER=$(run_owner $$)

remove_dead_runs() {
  local id owner pid
  docker ps -a --filter "label=$RUN_LABEL" --format "{{.ID}} {{.Label \"$RUN_LABEL\"}}" |
    while read -r id owner; do
      case "$owner" in "$(hostname)/"*) ;; *) continue ;; esac
      pid=${owner#*/}; pid=${pid%%/*}
      [ "$(run_owner "$pid")" = "$owner" ] || docker rm -f -v "$id" >/dev/null || true
    done
}

remove_this_run() {
  local ids
  ids=$(docker ps -aq --filter "label=$RUN_LABEL=$OWNER" 2>/dev/null) || true
  # shellcheck disable=SC2086 # one id a word
  [ -z "$ids" ] || docker rm -f -v $ids >/dev/null 2>&1 || true
}

# Call first, with the function that removes what the run made (it should
# call remove_this_run).
begin_run() { # cleanup-function
  # shellcheck disable=SC2064 # the name is fixed now
  trap "$1" EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
  remove_dead_runs
}

# Runs the command with this shell's input and returns its status. It runs
# in the background so that a signal to this script is acted on at once
# rather than when the command ends: the command is asked to stop with
# SIGTERM (a background command ignores SIGINT), and the script exits,
# cleaning up, once it has.
run_command() { # command [args...]
  "$@" <&0 &
  CHILD=$!
  trap 'kill -TERM "$CHILD" 2>/dev/null' INT TERM HUP
  while kill -0 "$CHILD" 2>/dev/null; do wait "$CHILD" || true; done
  wait "$CHILD"
}
