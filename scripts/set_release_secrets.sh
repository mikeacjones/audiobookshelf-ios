#!/bin/bash
# Puts an App Store Connect API key where the release pipeline reads it.
# Run it yourself: it handles a private key, which should not pass through
# anything but your own terminal.
#
# Before running:
#   1. App Store Connect, Users and Access, Integrations, App Store Connect
#      API, Team Keys: generate a key with the App Manager role.
#   2. Download the .p8 file (it can be downloaded once) and note the Key ID
#      and the Issuer ID shown on that page.
#
# Usage: scripts/set_release_secrets.sh <KEY_ID> <ISSUER_ID> <path/to/AuthKey_KEYID.p8>
#
# It then:
#   - stores the key as the ASC_API_KEY_JSON secret of the GitHub
#     environment "app-store" (created if missing), for listing.yml;
#   - copies the same JSON to the clipboard, for you to paste into the Xcode
#     Cloud "Release" workflow as a secret environment variable.
# The key is never printed and never written inside the repository.
set -euo pipefail

if [ "$#" -ne 3 ]; then
  sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
fi
key_id="$1"
issuer_id="$2"
p8="$3"

[ -f "$p8" ] || { echo "error: $p8 does not exist" >&2; exit 1; }
grep -q "BEGIN PRIVATE KEY" "$p8" || { echo "error: $p8 is not a .p8 private key" >&2; exit 1; }
[[ "$key_id" =~ ^[A-Z0-9]{8,12}$ ]] || { echo "error: '$key_id' does not look like a Key ID" >&2; exit 1; }
[[ "$issuer_id" =~ ^[0-9a-fA-F-]{36}$ ]] || { echo "error: '$issuer_id' does not look like an Issuer ID" >&2; exit 1; }

cd "$(dirname "$0")/.."
repo="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"

json="$(KEY_ID="$key_id" ISSUER_ID="$issuer_id" python3 -c '
import json, os, sys
print(json.dumps({"key_id": os.environ["KEY_ID"], "issuer_id": os.environ["ISSUER_ID"], "key": open(sys.argv[1]).read()}))
' "$p8")"

gh api --method PUT "repos/$repo/environments/app-store" >/dev/null
printf '%s' "$json" | gh secret set ASC_API_KEY_JSON --env app-store --repo "$repo"
echo "GitHub: ASC_API_KEY_JSON set in the app-store environment of $repo."

printf '%s' "$json" | pbcopy
cat <<'NEXT'

The key JSON is on your clipboard. In App Store Connect:
  Xcode Cloud > SpokenShelf > Workflows > Release > Environment Variables > Add
    Name:  ASC_API_KEY_JSON   Value: paste   tick "Secret"
    Name:  UPLOAD_LISTING     Value: true
  then Save.

Afterwards clear the clipboard (copy anything else) and keep the .p8 file
somewhere safe outside this repository, or delete it.
NEXT
