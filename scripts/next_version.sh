#!/bin/bash
# Prints the next semantic version (MAJOR.MINOR.PATCH, no "v").
#
# Usage: scripts/next_version.sh <major|minor|patch> [current]
#
# The current version is the highest vMAJOR.MINOR.PATCH tag in the
# repository, or MARKETING_VERSION in project.yml when there are no release
# tags yet. Pass it as the second argument to skip the lookup.
#
#   major  breaking or headline release   1.4.2 -> 2.0.0
#   minor  new features                   1.4.2 -> 1.5.0
#   patch  fixes only                     1.4.2 -> 1.4.3
set -euo pipefail

cd "$(dirname "$0")/.."

bump="${1:-}"
current="${2:-}"

if [ -z "$current" ]; then
  current="$(git tag --list 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname \
    | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | head -n 1 | sed 's/^v//' || true)"
fi
if [ -z "$current" ]; then
  current="$(sed -n 's/^ *MARKETING_VERSION: *"\([0-9.]*\)".*/\1/p' project.yml | head -n 1)"
fi
if ! [[ "$current" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "error: current version '$current' is not MAJOR.MINOR.PATCH" >&2
  exit 1
fi
major="${BASH_REMATCH[1]}"
minor="${BASH_REMATCH[2]}"
patch="${BASH_REMATCH[3]}"

case "$bump" in
  major) echo "$((major + 1)).0.0" ;;
  minor) echo "$major.$((minor + 1)).0" ;;
  patch) echo "$major.$minor.$((patch + 1))" ;;
  *)
    echo "usage: $0 <major|minor|patch> [current]" >&2
    exit 2
    ;;
esac
