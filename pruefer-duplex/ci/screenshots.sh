#!/usr/bin/env bash
# Takes the screenshots of one simulator in German. Usage (from the app folder):
#   SHOT=iphone DEVICE="iPhone 17" FALLBACK="iPhone 1" SCENES="overview chat" ci/screenshots.sh <App.app> <bundle id>
set -euo pipefail
APP="$1"; BUNDLE="$2"
mkdir -p shots

find_device () {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, devs in json.load(sys.stdin)["devices"].items():
    if "iOS" not in runtime: continue
    for d in devs:
        if d["name"].startswith(sys.argv[1]):
            print(d["udid"]); sys.exit()
' "$1"
}
UDID=$(find_device "$DEVICE"); [ -n "$UDID" ] || UDID=$(find_device "$FALLBACK")
[ -n "$UDID" ] || { echo "::error::no simulator for $DEVICE"; exit 1; }

# German before the first boot, so the status bar shows "16:20" and system buttons are German.
python3 - "$HOME/Library/Developer/CoreSimulator/Devices/$UDID/data/Library/Preferences/.GlobalPreferences.plist" <<'PY'
import os, plistlib, sys
path = sys.argv[1]
os.makedirs(os.path.dirname(path), exist_ok=True)
prefs = {}
if os.path.exists(path):
    with open(path, "rb") as f: prefs = plistlib.load(f)
prefs.update(AppleLanguages=["de-DE"], AppleLocale="de_DE")
with open(path, "wb") as f: plistlib.dump(prefs, f)
PY
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b | grep -vE "Waiting on|^\s*$|Status=|Elapsed" || true
if ! xcrun simctl spawn "$UDID" defaults read -g AppleLocale | grep -q de_DE; then
  echo "language was reset by the first boot, setting it again"
  xcrun simctl spawn "$UDID" defaults write -g AppleLanguages -array de-DE
  xcrun simctl spawn "$UDID" defaults write -g AppleLocale de_DE
  xcrun simctl spawn "$UDID" launchctl stop com.apple.SpringBoard || true
  sleep 15
fi
xcrun simctl status_bar "$UDID" override --time "16:20" --batteryState charged --batteryLevel 100 --cellularBars 4 || true
xcrun simctl install "$UDID" "$APP"

GERMAN=(-AppleLanguages "(de)" -AppleLocale de_DE)
shoot () { # name, seconds to wait, launch arguments
  local name="$1" wait="$2"; shift 2
  xcrun simctl launch "$UDID" "$BUNDLE" "${GERMAN[@]}" "$@"
  sleep "$wait"
  xcrun simctl io "$UDID" screenshot "shots/$SHOT-$name.png"
  # A picture this small is still the empty launch screen: the runner was slow, take it again and say so.
  local tries=0
  while [ "$(stat -f %z "shots/$SHOT-$name.png")" -lt 90000 ]; do
    tries=$((tries + 1))
    [ "$tries" -le 8 ] || { echo "::warning::$SHOT-$name is still empty"; break; }
    echo "$SHOT-$name: empty after launch, try $tries"
    # A launch that hangs does not recover by waiting.
    if [ "$tries" = 4 ]; then xcrun simctl terminate "$UDID" "$BUNDLE" || true; xcrun simctl launch "$UDID" "$BUNDLE" "${GERMAN[@]}" "$@"; fi
    sleep 4
    xcrun simctl io "$UDID" screenshot "shots/$SHOT-$name.png"
  done
}
quit () { xcrun simctl terminate "$UDID" "$BUNDLE" || true; }

FAILED=0
for scene in $SCENES; do
  # "cut-dark" is the scene "cut" in dark mode, "cut-large" with a large text size, "cut-max" with the largest.
  name="${scene%-dark}"; name="${name%-large}"; name="${name%-max}"
  case "$scene" in *-dark) xcrun simctl ui "$UDID" appearance dark;; *) xcrun simctl ui "$UDID" appearance light;; esac
  case "$scene" in *-large) xcrun simctl ui "$UDID" content_size accessibility-large;; *-max) xcrun simctl ui "$UDID" content_size accessibility-extra-extra-extra-large;; *) xcrun simctl ui "$UDID" content_size large;; esac
  if [ "$name" = autoplay ]; then
    shoot "$scene" 8 -screenshotScene autoplay
    FILE="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)/Documents/autoplay.txt"
    for _ in $(seq 1 40); do [ -f "$FILE" ] && break; sleep 3; done
    cat "$FILE" | tee "shots/autoplay.txt" || true; echo
    grep -q "autoplay OK" "$FILE" || { echo "::error::the typed exam did not run through"; FAILED=1; }
    xcrun simctl io "$UDID" screenshot "shots/$SHOT-$scene-end.png"
  elif [ "$name" = trialmodel ]; then
    # Not in the CI list: on 28 Dec 2026 the simulator claimed "ready" and every request failed (error 1026).
    # Only informative: a simulator may claim to have the model and still not answer.
    shoot "$scene" 8 -screenshotScene trialmodel
    FILE="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)/Documents/trialmodel.txt"
    for _ in $(seq 1 80); do [ -f "$FILE" ] && break; sleep 4; done
    cat "$FILE" | tee "shots/trialmodel.txt" || echo "no report"
    xcrun simctl io "$UDID" screenshot "shots/$SHOT-$scene-end.png"
  else
    shoot "$scene" 5 -screenshotScene "$name"
  fi
  quit
done
ls -la shots
exit $FAILED
