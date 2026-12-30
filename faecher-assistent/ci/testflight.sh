#!/usr/bin/env bash
# Signs an app with Apple's cloud signing and uploads it to TestFlight (internal testing only).
# Own copy of .github/scripts/testflight.sh, so changes here don't touch the other apps.
# Usage (from the app folder): ci/testflight.sh <Project.xcodeproj> <Scheme>
# Needs the repo secrets ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 and APPLE_TEAM_ID (entered by Max in GitHub settings).
# Nothing secret is printed or written into the repo; the key file lives only on the runner for this job.
set -euo pipefail
PROJECT="$1"; SCHEME="$2"

for v in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8 APPLE_TEAM_ID; do
  if [ -z "${!v:-}" ]; then echo "::warning::Secret $v is missing, TestFlight upload skipped."; exit 0; fi
done

# Says in plain words what a known signing failure means.
explain () {
  if grep -qiE "Cloud signing permission error|cloud-managed distribution" "$1"; then
    echo "::error title=TestFlight needs an Admin API key::The App Store Connect API key may not use Apple's cloud-managed distribution certificate. App build and tests are not affected (see their own jobs). Fix (Max): create an API key with the Admin role in App Store Connect and replace the secrets ASC_KEY_ID and ASC_KEY_P8."
  fi
}

KEY_DIR="$RUNNER_TEMP/private_keys"
mkdir -p "$KEY_DIR"
KEY_PATH="$KEY_DIR/AuthKey_${ASC_KEY_ID}.p8"
trap 'rm -f "$KEY_PATH" "$KEY_PATH.raw"' EXIT
# Pasted text can carry Windows line breaks or odd wrapping. openssl reads that, Xcode only says "Authentication
# failed". So the key is written anew, in the form Apple hands it out.
(umask 077; printf '%s\n' "$ASC_KEY_P8" | tr -d '\r' > "$KEY_PATH.raw"
 openssl pkcs8 -topk8 -nocrypt -in "$KEY_PATH.raw" -out "$KEY_PATH")
rm -f "$KEY_PATH.raw"
ASC_KEY_ID=$(printf '%s' "$ASC_KEY_ID" | tr -d '[:space:]'); ASC_ISSUER_ID=$(printf '%s' "$ASC_ISSUER_ID" | tr -d '[:space:]')
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")

# Every upload needs a new build number: the GitHub run number always goes up.
BUILD_NUMBER="${GITHUB_RUN_NUMBER:-1}"

# The archive is built unsigned and signed for distribution by the export step below (Apple's cloud signing).
# Signing at archive time was tried on 26 Dec 2026 (run 51899598082): it needs a development profile, and Apple
# refuses one while the team has no registered device ("Your team has no devices ...").
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$RUNNER_TEMP/app.xcarchive" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Automatic CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  archive 2>&1 | tee archive.log | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" | sort -u || true
grep -q "ARCHIVE SUCCEEDED" archive.log || { echo "::error::Archive failed, see the lines above"; exit 1; }

# An unsigned archive carries no entitlements, so the export would drop the App Group and the widget would stay
# empty. An ad-hoc signature (no certificate) puts them in; the export replaces it with the real signature.
APP_IN_ARCHIVE="$RUNNER_TEMP/app.xcarchive/Products/Applications/FaecherAssistent.app"
codesign --force --sign - --entitlements Widget/FaecherWidget.entitlements "$APP_IN_ARCHIVE/PlugIns/FaecherWidget.appex"
codesign --force --sign - --entitlements App/FaecherAssistent.entitlements "$APP_IN_ARCHIVE"

cat > "$RUNNER_TEMP/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyLists-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>${APPLE_TEAM_ID}</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>testFlightInternalTestingOnly</key><true/>
</dict></plist>
PLIST

xcodebuild -exportArchive -archivePath "$RUNNER_TEMP/app.xcarchive" \
  -exportOptionsPlist "$RUNNER_TEMP/ExportOptions.plist" -exportPath "$RUNNER_TEMP/export" \
  "${AUTH[@]}" 2>&1 | tee export.log | grep -E "error|Upload|EXPORT (SUCCEEDED|FAILED)|uploaded" || true
if ! grep -q "EXPORT SUCCEEDED" export.log; then
  # Print only Apple's error descriptions from the distribution logs (the repo is public, so no full log dump).
  LOGDIR=$(grep -o '/[^"]*\.xcdistributionlogs' export.log | head -1 || true)
  if [ -n "$LOGDIR" ] && [ -d "$LOGDIR" ]; then
    grep -rhoE '(NSLocalizedDescription|NSLocalizedFailureReason|NSLocalizedRecoverySuggestion|NSUnderlyingError)[^;]{0,250}' "$LOGDIR" \
      | sort -u | head -20 | sed 's/^/apple: /' || true
  fi
  explain export.log
  if grep -q "Authentication failed" export.log; then
    # An API key can neither create an App Group nor assign it to an app ID, and Xcode calls that "Authentication
    # failed" too. Signing once without the group, uploading nothing, tells the two apart.
    codesign --force --sign - "$APP_IN_ARCHIVE/PlugIns/FaecherWidget.appex"
    codesign --force --sign - "$APP_IN_ARCHIVE"
    sed -i '' 's#<string>upload</string>#<string>export</string>#' "$RUNNER_TEMP/ExportOptions.plist"
    if xcodebuild -exportArchive -archivePath "$RUNNER_TEMP/app.xcarchive" -exportOptionsPlist "$RUNNER_TEMP/ExportOptions.plist" \
         -exportPath "$RUNNER_TEMP/probe" "${AUTH[@]}" > probe.log 2>&1; then
      echo "::error title=App Group missing::Signing works without the App Group, so the key is right. Fix (Max): create the App Group group.de.maxkoch.faecher at developer.apple.com and tick it for both app IDs."
    else
      echo "Signing without the App Group fails too:"; grep -E "error:" probe.log | sort -u || true
    fi
  fi
  echo "::error::Upload to App Store Connect failed, see Apple's error lines above"; exit 1
fi
echo "Uploaded build $BUILD_NUMBER to TestFlight (internal testing only)."
