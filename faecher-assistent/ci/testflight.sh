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
printf '%s\n' "$ASC_KEY_P8" > "$KEY_PATH"
chmod 600 "$KEY_PATH"
trap 'rm -f "$KEY_PATH"' EXIT
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")

# Every upload needs a new build number: the GitHub run number always goes up.
BUILD_NUMBER="${GITHUB_RUN_NUMBER:-1}"

# Signed at archive time with the App Store Connect API key (automatic signing, development profile);
# the export step below re-signs for distribution.
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$RUNNER_TEMP/app.xcarchive" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Automatic CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  "${AUTH[@]}" \
  archive 2>&1 | tee archive.log | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" | sort -u || true
grep -q "ARCHIVE SUCCEEDED" archive.log || { explain archive.log; echo "::error::Archive failed, see the lines above"; exit 1; }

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
  echo "::error::Upload to App Store Connect failed, see Apple's error lines above"; exit 1
fi
echo "Uploaded build $BUILD_NUMBER to TestFlight (internal testing only)."
