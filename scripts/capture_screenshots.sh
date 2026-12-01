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
# IPHONES="iPhone 18 Pro Max" scripts/capture_screenshots.sh   one simulator (comma-separated for more)
# SKIP_WATCH=1 scripts/capture_screenshots.sh                  no watch run
# SKIP_IPHONES=1 scripts/capture_screenshots.sh                the watch only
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
# apps built with the iOS 27.1 SDK or later. A Duo simulator shows the
# outer display only while it is folded, which a new one is and one that
# has been opened in Simulator is not, and nothing on the command line
# folds it again; so the Duo captures come from a simulator of this
# script's own, made if it is missing. "Name=Slug" names the files after
# Slug instead of the simulator.
DUO="SpokenShelf Screenshots Duo"
DUO_TYPE=com.apple.CoreSimulator.SimDeviceType.iPhone-Duo
IFS=',' read -r -a DEVICES <<< "${IPHONES:-iPhone 18 Pro Max,iPhone 18 Pro,$DUO=iPhone-Duo}"
# One watch size serves every watch. A simulator paired with no iPhone: on a
# paired one the system removes the app partway through a test run.
WATCH="${WATCH_SIMULATOR:-SpokenShelf Screenshots Watch}"
WATCH_TYPE=com.apple.CoreSimulator.SimDeviceType.Apple-Watch-Series-12-46mm

WORK="$(mktemp -d)"
# Build products: a folder of this run's own unless one is given, so a
# capture never shares derived data with other builds on this Mac.
DERIVED="${SCREENSHOT_DERIVED_DATA:-$WORK/derived}"
STARTED_SERVER=0
# Simulators this run booted are shut down when it ends; one that was
# already running is left as it was.
BOOTED_HERE=()
boot() { # device
  if ! xcrun simctl list devices | grep -F "$1 (" | grep -q "(Booted)"; then
    xcrun simctl boot "$1"
    BOOTED_HERE+=("$1")
  fi
  xcrun simctl bootstatus "$1" -b >/dev/null
}
cleanup() {
  for device in ${BOOTED_HERE[@]+"${BOOTED_HERE[@]}"}; do xcrun simctl shutdown "$device" 2>/dev/null || true; done
  # SCREENSHOT_KEEP_WORK=1 keeps the logs and result bundles, to see what
  # a failed run had on screen.
  if [ -n "${SCREENSHOT_KEEP_WORK:-}" ]; then echo "Kept: $WORK"; else rm -rf "$WORK"; fi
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
# Wi-Fi and battery, and 9:41 by convention. "discharging" at 100 draws a
# full battery; "charged" adds a charging bolt to it.
status_bar() { # device
  xcrun simctl status_bar "$1" override \
    --time "9:41" --batteryState discharging --batteryLevel 100 \
    --wifiBars 3 --cellularBars 4 --dataNetwork wifi
}

for entry in "${DEVICES[@]}"; do
  [ -n "${SKIP_IPHONES:-}" ] && break
  device="${entry%%=*}"
  slug="$(echo "${entry#*=}" | tr ' ' '-')"
  echo "==> $device"

  if [ "$device" = "$DUO" ] && ! xcrun simctl list devices | grep -qF "$DUO ("; then
    # The newest iOS runtime that has this device type.
    for runtime in $(xcrun simctl list runtimes | awk '/^iOS/ {print $NF}' | sort -r); do
      xcrun simctl create "$DUO" "$DUO_TYPE" "$runtime" >/dev/null 2>&1 && break
    done
  fi
  boot "$device"
  status_bar "$device"
  # In the light appearance, whatever the simulator was left in: the tests
  # choose dark in the app for the dark screenshots. Put back afterwards.
  was="$(xcrun simctl ui "$device" appearance 2>/dev/null || echo light)"
  xcrun simctl ui "$device" appearance light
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
  [ "$was" = dark ] && xcrun simctl ui "$device" appearance dark
  if [ "$status" -ne 0 ]; then
    tail -40 "$WORK/$slug.log"
    echo "Screenshot tests failed on $device" >&2
    exit "$status"
  fi
  # Only this simulator's: "iPhone-18-Pro-" also begins the Pro Max's names.
  rm -f "$RAW/$slug"-[0-9][0-9]-*.png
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
  boot "$WATCH"
  # No clock override here: simctl status_bar answers "Operation not
  # supported" for a watch simulator, so watch captures show the time they
  # were taken.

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
  if [ "$status" -ne 0 ]; then
    tail -40 "$WORK/watch.log"
    echo "Screenshot tests failed on $WATCH" >&2
    exit "$status"
  fi
  rm -f "$RAW"/Apple-Watch-[0-9][0-9]-*.png
  export_attachments "$result" "Apple-Watch"
fi

compose
echo "Raw captures: $RAW"
echo "Screenshots:  $OUT"
