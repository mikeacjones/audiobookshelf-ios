#!/bin/sh
# Xcode Cloud runs this after cloning, before it resolves or builds.
#
# A build started by a release tag (vMAJOR.MINOR.PATCH, see
# .github/workflows/release.yml) takes its marketing version from the tag.
# Any other build (the Default workflow's builds of main) takes the patch
# version after the highest release tag: App Store Connect refuses an upload
# whose version is not above the last one approved, so main must stay ahead
# of the releases. With no release tag yet, the project's version is kept.
# Xcode Cloud sets the build number itself.
set -eu

# Xcode Cloud starts in ci_scripts; the variable is unset when run by hand.
repo="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
project="$repo/SpokenShelf.xcodeproj/project.pbxproj"
tag="${CI_TAG:-}"

semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'

if [ -n "$tag" ] && [ "$tag" != "${tag#v}" ] && printf '%s' "${tag#v}" | grep -Eq "$semver"; then
  version="${tag#v}"
  echo "Release build: version $version from tag $tag."
else
  # Xcode Cloud's clone may not carry the tags; a failed fetch just means
  # the project's version is kept.
  git -C "$repo" fetch --tags --quiet 2>/dev/null || true
  latest="$(git -C "$repo" tag --list 'v*' --sort=-v:refname 2>/dev/null | sed 's/^v//' | grep -E "$semver" | head -n 1 || true)"
  if [ -z "$latest" ]; then
    echo "No release tag yet; keeping the project's version."
    exit 0
  fi
  version="${latest%.*}.$((${latest##*.} + 1))"
  echo "Development build: version $version, one patch after release $latest."
fi

# Every target (the app and its widget must match) carries the setting.
sed -i '' -E "s/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = $version;/g" "$project"

if ! grep -q "MARKETING_VERSION = $version;" "$project"; then
  echo "error: could not set MARKETING_VERSION in $project" >&2
  exit 1
fi
if grep "MARKETING_VERSION = " "$project" | grep -qv "MARKETING_VERSION = $version;"; then
  echo "error: some targets kept another MARKETING_VERSION" >&2
  exit 1
fi
