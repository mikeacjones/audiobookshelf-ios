#!/bin/sh
# Xcode Cloud runs this after each xcodebuild action.
#
# After a successful archive of a release tag, and only when the workflow
# sets UPLOAD_LISTING=true, upload the App Store listing (text, review
# notes, age rating, screenshots) with the fastlane `metadata` lane. It
# never submits for review. Xcode Cloud's own post-action sends the build
# to TestFlight; this script does not touch the binary.
#
# Environment variables to set on the Xcode Cloud workflow:
#   UPLOAD_LISTING            "true" to upload the listing (otherwise skipped)
#   ASC_API_KEY_JSON          secret: the whole App Store Connect API key file,
#                             {"key_id": "...", "issuer_id": "...", "key": "..."}
#   DELIVER_SKIP_SCREENSHOTS  optional "true": leave the screenshots alone
#   DELIVER_DEMO_USER, DELIVER_DEMO_PASSWORD   optional secrets, see docs/RELEASING.md
set -eu

if [ "${UPLOAD_LISTING:-}" != "true" ]; then
  echo "UPLOAD_LISTING is not true; leaving the App Store listing alone."
  exit 0
fi
if [ "${CI_XCODEBUILD_ACTION:-}" != "archive" ] || [ "${CI_XCODEBUILD_EXIT_CODE:-1}" != "0" ]; then
  echo "Not a successful archive; leaving the App Store listing alone."
  exit 0
fi
case "${CI_TAG:-}" in
  v[0-9]*.[0-9]*.[0-9]*) ;;
  *)
    echo "Not a release tag build; leaving the App Store listing alone."
    exit 0
    ;;
esac
if [ -z "${ASC_API_KEY_JSON:-}" ]; then
  echo "error: UPLOAD_LISTING is true but the ASC_API_KEY_JSON secret is not set" >&2
  exit 1
fi

repo="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"

# The key lives in a private temporary file for the length of the upload.
umask 077
key_dir="$(mktemp -d)"
trap 'rm -rf "$key_dir"' EXIT
printf '%s' "$ASC_API_KEY_JSON" > "$key_dir/asc_key.json"

# macOS ships Ruby 2.6, too old for fastlane; Homebrew's fastlane brings
# its own Ruby.
HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew install fastlane

cd "$repo"
# The tag names the App Store version the listing belongs to; the lane
# creates that version in App Store Connect when it does not exist yet.
RELEASE_VERSION="${CI_TAG#v}" ASC_KEY_PATH="$key_dir/asc_key.json" fastlane ios metadata
