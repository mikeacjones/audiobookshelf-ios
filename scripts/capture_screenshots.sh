#!/bin/bash
# Captures App Store screenshots by running SpokenShelfUITests/ScreenshotTests
# on each required simulator and exporting the attachments into
# fastlane/screenshots/<locale>/, where `fastlane deliver` picks them up.
#
# The tests run against the built-in demo library (public-domain books,
# generated covers), so no server or credentials are needed.
#
# Usage: scripts/capture_screenshots.sh ["Simulator Name" ...]
set -euo pipefail

cd "$(dirname "$0")/.."

LOCALE="${SCREENSHOT_LOCALE:-en-US}"
OUT="fastlane/screenshots/$LOCALE"

# iPhone 18 Pro Max fills the 6.9-inch slot (1320x2868), which App Store
# Connect scales down for smaller iPhones. iPhone Duo screenshots
# (1398x2034) are required from April 2027 for apps built with the iOS 27.1
# SDK or later.
if [ "$#" -gt 0 ]; then
  DEVICES=("$@")
else
  DEVICES=("iPhone 18 Pro Max" "iPhone Duo")
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUT"

for device in "${DEVICES[@]}"; do
  slug="$(echo "$device" | tr ' ' '-')"
  echo "==> $device"

  xcrun simctl boot "$device" 2>/dev/null || true
  xcrun simctl bootstatus "$device" -b >/dev/null
  # The clean status bar Apple uses in its own marketing shots.
  xcrun simctl status_bar "$device" override \
    --time "9:41" --batteryState charged --batteryLevel 100 \
    --wifiBars 3 --cellularBars 4 --dataNetwork wifi

  result="$WORK/$slug.xcresult"
  set +e
  xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelfUITests \
    -destination "platform=iOS Simulator,name=$device" \
    -only-testing:SpokenShelfUITests/ScreenshotTests \
    -resultBundlePath "$result" test > "$WORK/$slug.log" 2>&1
  status=$?
  set -e
  xcrun simctl status_bar "$device" clear || true
  if [ "$status" -ne 0 ]; then
    tail -30 "$WORK/$slug.log"
    echo "Screenshot tests failed on $device" >&2
    exit "$status"
  fi

  export_dir="$WORK/$slug-attachments"
  xcrun xcresulttool export attachments --path "$result" --output-path "$export_dir"

  # Attachments are exported under generated names; manifest.json maps them
  # back to the names the tests gave them ("01-Home", ...).
  rm -f "$OUT/$slug"-*.png
  python3 - "$export_dir" "$OUT" "$slug" <<'PY'
import json, os, re, shutil, sys
export_dir, out, slug = sys.argv[1:4]
count = 0
for test in json.load(open(os.path.join(export_dir, "manifest.json"))):
    for attachment in test.get("attachments", []):
        name = attachment.get("suggestedHumanReadableName", "")
        match = re.match(r"(\d\d-[A-Za-z]+)", name)
        if not match:
            continue
        source = os.path.join(export_dir, attachment["exportedFileName"])
        shutil.copyfile(source, os.path.join(out, f"{slug}-{match.group(1)}.png"))
        count += 1
if count == 0:
    sys.exit("No screenshots were exported")
print(f"    {count} screenshots")
PY
done

echo "Screenshots written to $OUT"
