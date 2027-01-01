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
  while [ "$(stat -f %z "shots/$SHOT-$name.png")" -lt 180000 ]; do
    tries=$((tries + 1))
    [ "$tries" -le 8 ] || { echo "::warning::$SHOT-$name is still empty"; break; }
    echo "$SHOT-$name: empty after launch, try $tries"
    sleep 4
    xcrun simctl io "$UDID" screenshot "shots/$SHOT-$name.png"
  done
}
quit () { xcrun simctl terminate "$UDID" "$BUNDLE" || true; }

shoot empty 8
quit
for scene in $SCENES; do
  if [[ "$scene" == *_dunkel || "$scene" == *_gross ]]; then
    # The same scene at night, or with very big text.
    if [[ "$scene" == *_dunkel ]]; then xcrun simctl ui "$UDID" appearance dark; else xcrun simctl ui "$UDID" content_size accessibility-extra-large; fi
    shoot "$scene" 14 -screenshotScene "${scene%_*}" -heft.finger $([ "$SHOT" = ipad ] && echo 2 || echo 1)
    xcrun simctl ui "$UDID" appearance light; xcrun simctl ui "$UDID" content_size large
  elif [ "$scene" = ask ]; then
    shoot ask 25 -screenshotScene ask
    # Sample data only: what the on-device model did with the question (debug builds write this file).
    echo "== model diagnosis ($DEVICE)"
    cat "$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)/Documents/model-diagnosis.txt" | tee "shots/$SHOT-model.txt" || true
  elif [ "$scene" = alles ] || [ "$scene" = wordseiten ]; then
    shoot "$scene" 35 -screenshotScene "$scene"
  elif [ "$scene" = heftfrage ]; then
    shoot heftfrage 30 -screenshotScene heftfrage
    # Example notebook only: what Vision read in the drawn letters.
    echo "== handwriting ($DEVICE)"
    cat "$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)/Documents/handwriting.txt" | tee "shots/$SHOT-handwriting.txt" || true
  elif [ "$scene" = selftest ]; then
    # Notebooks, PDF export and the text editor against the real UIKit, PencilKit and disk.
    xcrun simctl launch "$UDID" "$BUNDLE" "${GERMAN[@]}" -screenshotScene selftest
    RESULT="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)/Documents/selftest.txt"
    for _ in $(seq 1 90); do
      grep -q "^done" "$RESULT" 2>/dev/null && break
      # Crashed: no need to wait for the rest.
      RUNNING=$(xcrun simctl spawn "$UDID" launchctl list || echo "$BUNDLE")
      [[ "$RUNNING" == *"$BUNDLE"* ]] || break
      sleep 4
    done
    echo "== selftest ($DEVICE)"
    cp "$RESULT" "shots/$SHOT-selftest.txt" && cat "$RESULT" && echo
    grep -q "^done" "$RESULT" || sleep 15
    for f in $(ls -t ~/Library/Logs/DiagnosticReports/FaecherAssistent*.ips 2>/dev/null | head -1); do
      echo "== crash"; python3 - "$f" <<'PY'
import json, sys
body = open(sys.argv[1]).read().split("\n", 1)[1]
r = json.loads(body)
print(r.get("exception"), r.get("asi"), r.get("termination"))
images = r["usedImages"]
for t in r["threads"]:
    if t.get("triggered"):
        for fr in t["frames"][:25]:
            print(images[fr["imageIndex"]].get("name"), fr.get("symbol", ""), fr.get("sourceFile", ""), fr.get("sourceLine", ""))
PY
    done
    if ! grep -q "^done" "$RESULT" || grep -q "^FAIL" "$RESULT"; then echo "::error::selftest failed on $DEVICE"; SELFTEST_FAILED=1; fi
  elif [ "$scene" = stress ]; then
    # On demand: does the ink of a notebook always appear, and how soon after a cold start? If not: what hangs?
    for i in 1 2 3 4 5 6 7 8; do
      APP_PID=$(xcrun simctl launch "$UDID" "$BUNDLE" "${GERMAN[@]}" -screenshotScene heftbild -heft.finger 2 | awk '{print $NF}')
      for t in 8 16 40; do
        sleep $([ $t = 40 ] && echo 24 || echo 8)
        xcrun simctl io "$UDID" screenshot "shots/$SHOT-stress-$i-$t.png" >/dev/null 2>&1
        SIZE=$(stat -f %z "shots/$SHOT-stress-$i-$t.png"); echo "start $i after $t s: $SIZE"
        [ "$SIZE" -gt 800000 ] && break
        if [ $t != 8 ]; then sample "$APP_PID" 1 -file "shots/$SHOT-sample-$i-$t.txt" >/dev/null 2>&1 || true; fi
      done
      quit
    done
  elif [[ "$scene" =~ ^(heft|notiz|daneben|dateien) ]]; then
    shoot "$scene" 14 -screenshotScene "$scene" -dateien.sortierung $([ "$scene" = dateientyp ] && echo kind || echo date) -heft.finger $([ "$SHOT" = ipad ] && echo 2 || echo 1)
  elif [ "$scene" = tag ]; then shoot tag 6 -screenshotScene tag -termine.ansicht day
  elif [ "$scene" = leertag ]; then shoot leertag 6 -screenshotScene leertag -termine.ansicht day
  elif [ "$scene" = leerwoche ]; then shoot leerwoche 6 -screenshotScene leerwoche -termine.ansicht week
  elif [ "$scene" = woche ]; then shoot woche 6 -screenshotScene woche -termine.ansicht week
  elif [ "$scene" = liste ]; then shoot liste 6 -screenshotScene liste -termine.ansicht list
  else
    shoot "$scene" 6 -screenshotScene "$scene"
  fi
  quit
done
ls -la shots
exit "${SELFTEST_FAILED:-0}"
