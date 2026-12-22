#!/usr/bin/env bash
# Signs an app with Apple's cloud signing and uploads it to TestFlight (internal testing only).
# Usage (from the app folder): ../.github/scripts/testflight.sh <Project.xcodeproj> <Scheme>
# Needs the repo secrets ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 and APPLE_TEAM_ID (entered by Max in GitHub settings).
# Nothing secret is printed or written into the repo; the key file lives only on the runner for this job.
set -euo pipefail
PROJECT="$1"; SCHEME="$2"

for v in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8 APPLE_TEAM_ID; do
  if [ -z "${!v:-}" ]; then echo "::warning::Secret $v is missing, TestFlight upload skipped."; exit 0; fi
done

KEY_DIR="$RUNNER_TEMP/private_keys"
mkdir -p "$KEY_DIR"
KEY_PATH="$KEY_DIR/AuthKey_${ASC_KEY_ID}.p8"
printf '%s\n' "$ASC_KEY_P8" > "$KEY_PATH"
chmod 600 "$KEY_PATH"
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")

# Every upload needs a new build number: the GitHub run number always goes up.
BUILD_NUMBER="${GITHUB_RUN_NUMBER:-1}"

# The archive is built unsigned: a signed archive would need a development profile, and that needs a
# registered device. The export step below signs it for distribution with Apple's cloud signing.
set -o pipefail
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$RUNNER_TEMP/app.xcarchive" \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Automatic CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  archive 2>&1 | tee archive.log | grep -E "error:|BUILD|ARCHIVE (SUCCEEDED|FAILED)|Signing|provision" || true
test -d "$RUNNER_TEMP/app.xcarchive" || { echo "::error::Archive failed, see archive.log"; exit 1; }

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
  echo "::error::Upload to App Store Connect failed, see export.log"; exit 1
fi
rm -f "$KEY_PATH"
echo "Uploaded build $BUILD_NUMBER to TestFlight (internal testing only)."
