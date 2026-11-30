#!/bin/bash
# Captures the App Store screenshots and composes the final images.
#
#   1. Starts the local screenshot server (scripts/screenshots/server.sh):
#      public-domain books with public-domain cover art, an invented account.
#   2. Runs SpokenShelfUITests/ScreenshotTests on each iPhone simulator, with
#      the app signed in to that server, and
#      SpokenShelfWatchUITests/WatchScreenshotTests on a watch simulator.
#   3. Exports the captures to fastlane/screenshots-raw/<locale>/.
#   4. Composes them (scripts/compose_screenshots.swift, captions from
#      fastlane/screenshots-raw/captions.json) into
#      fastlane/screenshots/<locale>/, which is what `fastlane deliver`
#      uploads.
#
# Usage: scripts/capture_screenshots.sh            everything
#        scripts/capture_screenshots.sh compose    step 4 only, after editing a caption
#
# IPHONES="iPhone 18 Pro Max" scripts/capture_screenshots.sh   one simulator
# SKIP_WATCH=1 scripts/capture_screenshots.sh                  no watch run
#
# Sizes and the reasons for them are in docs/listing-style.md.
set -euo pipefail

cd "$(dirname "$0")/.."

LOCALE="${SCREENSHOT_LOCALE:-en-US}"
RAW="fastlane/screenshots-raw/$LOCALE"
OUT="fastlane/screenshots/$LOCALE"
CAPTIONS="fastlane/screenshots-raw/captions.json"

compose() {
  swift scripts/compose_screenshots.swift "$RAW" "$CAPTIONS" "$LOCALE" "$OUT"
}

if [ "${1:-}" = compose ]; then
  compose
  exit 0
fi

# iPhone 18 Pro Max: the large iPhone size (1320x2868). iPhone 18 Pro: the
# medium size (1206x2622), the one App Store Connect names as required.
# iPhone Duo: its outer display (1398x2034), required from April 2027 for
# apps built with the iOS 27.1 SDK or later.
IFS=',' read -r -a DEVICES <<< "${IPHONES:-iPhone 18 Pro Max,iPhone 18 Pro,iPhone Duo}"
# One watch size serves every watch. A simulator paired with no iPhone: on a
# paired one the system removes the app partway through a test run.
WATCH="${WATCH_SIMULATOR:-SpokenShelf Screenshots Watch}"
WATCH_TYPE=com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-46mm

WORK="$(mktemp -d)"
# Build products: a folder of this run's own unless one is given, so a
# capture never shares derived data with other builds on this Mac.
DERIVED="${SCREENSHOT_DERIVED_DATA:-$WORK/derived}"
STARTED_SERVER=0
cleanup() {
  rm -rf "$WORK"
  if [ "$STARTED_SERVER" = 1 ]; then scripts/screenshots/server.sh down || true; fi
}
trap cleanup EXIT
mkdir -p "$RAW" "$OUT"

# The server, unless one was given. Its address and the invented account
# reach the tests as TEST_RUNNER_ variables, which xcodebuild passes on
# without the prefix.
if [ -z "${SCREENSHOT_SERVER_URL:-}" ]; then
  scripts/screenshots/server.sh up
  STARTED_SERVER=1
  eval "$(scripts/screenshots/server.sh env | sed 's/^/export /')"
fi
export TEST_RUNNER_SCREENSHOT_SERVER_URL="$SCREENSHOT_SERVER_URL"
export TEST_RUNNER_SCREENSHOT_SERVER_USER="$SCREENSHOT_SERVER_USER"
export TEST_RUNNER_SCREENSHOT_SERVER_PASS="$SCREENSHOT_SERVER_PASS"

# Copies a result bundle's named attachments ("01-Home-light", ...) to
# RAW as "<slug>-<name>.png".
export_attachments() { # result-bundle slug
  local export_dir="$WORK/$2-attachments"
  xcrun xcresulttool export attachments --path "$1" --output-path "$export_dir"
  python3 - "$export_dir" "$RAW" "$2" <<'PY'
import json, os, re, shutil, sys
export_dir, out, slug = sys.argv[1:4]
count = 0
for test in json.load(open(os.path.join(export_dir, "manifest.json"))):
    for attachment in test.get("attachments", []):
        name = attachment.get("suggestedHumanReadableName", "")
        match = re.match(r"(\d\d-[A-Za-z]+(?:-(?:light|dark))?)", name)
        if not match:
            continue
        source = os.path.join(export_dir, attachment["exportedFileName"])
        shutil.copyfile(source, os.path.join(out, f"{slug}-{match.group(1)}.png"))
        count += 1
if count == 0:
    sys.exit("No screenshots were exported")
print(f"    {count} screenshots")
PY
}

# The clean status bar Apple's marketing guidelines ask for: full signal,
# Wi-Fi and battery, and 9:41 by convention.
status_bar() { # device
  xcrun simctl status_bar "$1" override \
    --time "9:41" --batteryState charged --batteryLevel 100 \
    --wifiBars 3 --cellularBars 4 --dataNetwork wifi
}

for device in "${DEVICES[@]}"; do
  slug="$(echo "$device" | tr ' ' '-')"
  echo "==> $device"

  xcrun simctl boot "$device" 2>/dev/null || true
  xcrun simctl bootstatus "$device" -b >/dev/null
  status_bar "$device"
  # From a clean install: a theme or a download left by an earlier run
  # would show in the screenshots.
  xcrun simctl uninstall "$device" tv.cruzjones.spokenshelf 2>/dev/null || true

  result="$WORK/$slug.xcresult"
  set +e
  xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelfUITests \
    -destination "platform=iOS Simulator,name=$device" -derivedDataPath "$DERIVED" \
    -only-testing:SpokenShelfUITests/ScreenshotTests \
    -resultBundlePath "$result" test > "$WORK/$slug.log" 2>&1
  status=$?
  set -e
  xcrun simctl status_bar "$device" clear || true
  if [ "$status" -ne 0 ]; then
    tail -40 "$WORK/$slug.log"
    echo "Screenshot tests failed on $device" >&2
    exit "$status"
  fi
  rm -f "$RAW/$slug"-*.png
  export_attachments "$result" "$slug"
  # The account's place in its books moved while the player ran: put the
  # server back as it was for the next simulator.
  if [ "$STARTED_SERVER" = 1 ]; then scripts/screenshots/server.sh up >/dev/null; fi
done

if [ -z "${SKIP_WATCH:-}" ]; then
  echo "==> $WATCH"
  if ! xcrun simctl list devices | grep -q "$WATCH ("; then
    runtime="$(xcrun simctl list runtimes | awk '/^watchOS/ {id=$NF} END {print id}')"
    xcrun simctl create "$WATCH" "$WATCH_TYPE" "$runtime" >/dev/null
  fi
  xcrun simctl boot "$WATCH" 2>/dev/null || true
  xcrun simctl bootstatus "$WATCH" -b >/dev/null
  xcrun simctl status_bar "$WATCH" override --time "9:41" 2>/dev/null || true

  derived="$DERIVED"
  xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelfWatch \
    -destination "platform=watchOS Simulator,name=$WATCH" -derivedDataPath "$derived" \
    build-for-testing > "$WORK/watch-build.log" 2>&1 || { tail -40 "$WORK/watch-build.log"; echo "The watch app did not build" >&2; exit 1; }

  # Covers reach a real watch as files from the phone, which simulators do
  # not deliver. Put the demo shelf's three where the app keeps received
  # covers (WatchSideLink's cover directory in -demo: tmp/DemoShelfCovers,
  # one <book id>.jpg each). Without them the rows show a placeholder.
  app="$(find "$derived/Build/Products" -maxdepth 2 -name 'SpokenShelfWatch.app' | head -1)"
  library="${SCREENSHOT_LIBRARY_DIR:-.screenshot-library}/covers"
  if [ -n "$app" ] && xcrun simctl install "$WATCH" "$app" 2>/dev/null; then
    container="$(xcrun simctl get_app_container "$WATCH" tv.cruzjones.spokenshelf.watchkitapp data 2>/dev/null || true)"
    if [ -n "$container" ] && [ -d "$library" ]; then
      mkdir -p "$container/tmp/DemoShelfCovers"
      for pair in pride:pride-and-prejudice holmes:the-adventures-of-sherlock-holmes island:treasure-island; do
        sips -s format jpeg -Z 160 "$library/${pair#*:}.jpg" --out "$container/tmp/DemoShelfCovers/${pair%%:*}.jpg" >/dev/null 2>&1 || true
      done
    else
      echo "    covers not placed: the watch shelf will show placeholders" >&2
    fi
  fi

  result="$WORK/watch.xcresult"
  set +e
  xcodebuild -project SpokenShelf.xcodeproj -scheme SpokenShelfWatch \
    -destination "platform=watchOS Simulator,name=$WATCH" -derivedDataPath "$derived" \
    -only-testing:SpokenShelfWatchUITests/WatchScreenshotTests \
    -resultBundlePath "$result" test-without-building > "$WORK/watch.log" 2>&1
  status=$?
  set -e
  xcrun simctl status_bar "$WATCH" clear 2>/dev/null || true
  if [ "$status" -ne 0 ]; then
    tail -40 "$WORK/watch.log"
    echo "Screenshot tests failed on $WATCH" >&2
    exit "$status"
  fi
  rm -f "$RAW"/Apple-Watch-*.png
  export_attachments "$result" "Apple-Watch"
fi

compose
echo "Raw captures: $RAW"
echo "Screenshots:  $OUT"
