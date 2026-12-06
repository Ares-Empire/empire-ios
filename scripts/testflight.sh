#!/usr/bin/env bash
# Archive one app and upload it to App Store Connect, where it shows up in TestFlight.
#
#   scripts/testflight.sh <Aresium|Empire|Arestemis|Aresus|Arestoteles|Arestia> [--export-only]
#
# --export-only signs the app for the App Store and writes the .ipa to build/testflight/<App>/ without uploading.
# Before every new upload of an app, raise CURRENT_PROJECT_VERSION in its project (README → Releasing): App Store
# Connect refuses a build number it already has. The archive is kept where Xcode's Organizer lists it.
#
# Signs without Xcode's Apple account, so a locked screen doesn't matter (docs/SHARED.md → Apple Developer Program):
# the App Store Connect key (scripts/asc.py) talks to Apple, the archive is signed for development as before, and the
# export signs with the Mac's own Apple Distribution certificate and App Store profiles (scripts/store-profiles.py).
set -euo pipefail

APP="${1:?usage: scripts/testflight.sh <App> [--export-only]}"
MODE="${2:-}"
case "$MODE" in
  "") DESTINATION=upload ;;
  --export-only) DESTINATION=export ;;
  *) echo "Unknown option: $MODE" >&2; exit 1 ;;
esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT/$APP/$APP.xcodeproj"
[ -d "$PROJECT" ] || { echo "No project at $PROJECT" >&2; exit 1; }

# An uploaded build must match a commit, so its build number can be traced back.
if [ -n "$(git -C "$ROOT" status --porcelain -- "$APP" Shared)" ]; then
  echo "Uncommitted changes in $APP/ or Shared/: commit them first." >&2
  exit 1
fi

setting() {
  xcodebuild -project "$PROJECT" -scheme "$APP" -configuration Release -showBuildSettings 2>/dev/null \
    | awk -F' = ' -v key="$1" '$1 ~ "^ *"key"$" { print $2; exit }'
}
TEAM="$(setting DEVELOPMENT_TEAM)"
VERSION="$(setting MARKETING_VERSION)"
BUILD="$(setting CURRENT_PROJECT_VERSION)"
[ -n "$TEAM" ] || { echo "$APP has no DEVELOPMENT_TEAM" >&2; exit 1; }

OUT="$ROOT/build/testflight/$APP"   # build/ is gitignored
mkdir -p "$OUT"
LOG="$OUT/xcodebuild.log"
ARCHIVE="$HOME/Library/Developer/Xcode/Archives/$(date +%Y-%m-%d)/$APP $VERSION ($BUILD) $(date +%H.%M).xcarchive"


fail() { echo "$1 failed. Errors:" >&2; grep -E "error:|Error|FAILED" "$LOG" | sort -u | head -20 >&2; echo "Full log: $LOG" >&2; exit 1; }

# The key goes to xcodebuild as a file in a folder only this run can read, deleted when the run ends however it ends.
# The log keeps no key ID or issuer ID.
KEYDIR="$(mktemp -d)"
chmod 700 "$KEYDIR"
KEY_ID="" KEY_ISSUER=""
cleanup() {
  rm -rf "${KEYDIR:?}"
  if [ -n "$KEY_ID" ] && [ -f "$LOG" ]; then
    sed -i '' -e "s/$KEY_ID/<key id>/g" -e "s/$KEY_ISSUER/<issuer id>/g" "$LOG"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
KEY_LINE="$(python3 "$ROOT/scripts/asc.py" key-file "$KEYDIR")"
read -r KEY_PATH KEY_ID KEY_ISSUER <<< "$KEY_LINE"
[ -f "$KEY_PATH" ] && [ -n "$KEY_ID" ] && [ -n "$KEY_ISSUER" ] || { echo "Could not read the App Store Connect key." >&2; exit 1; }
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY_PATH" -authenticationKeyID "$KEY_ID"
      -authenticationKeyIssuerID "$KEY_ISSUER")

caffeinate -i -w $$ &   # no idle sleep in between; the screen may lock

echo "Archiving $APP $VERSION ($BUILD), team $TEAM ..."
xcodebuild archive -project "$PROJECT" -scheme "$APP" -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" "${AUTH[@]}" > "$LOG" 2>&1 || fail "Archive"

SIGNING="$(python3 "$ROOT/scripts/store-profiles.py" "$ARCHIVE")" || { echo "App Store profiles failed (above)." >&2; exit 1; }
cat > "$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>destination</key><string>$DESTINATION</string>
	<key>teamID</key><string>$TEAM</string>
	<key>signingStyle</key><string>manual</string>
$SIGNING
	<key>uploadSymbols</key><true/>
	<key>manageAppVersionAndBuildNumber</key><false/>
	<!-- false: the build may also go to external testers and the App Store later (README → Releasing). -->
	<key>testFlightInternalTestingOnly</key><false/>
</dict>
</plist>
EOF

if [ "$DESTINATION" = upload ]; then echo "Uploading to App Store Connect ..."; else echo "Exporting ..."; fi
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT" "${AUTH[@]}" >> "$LOG" 2>&1 || fail "Export"

echo "Done: $APP $VERSION ($BUILD)."
echo "Archive: $ARCHIVE"
[ "$DESTINATION" = upload ] && echo "App Store Connect processes it for a few minutes, then it shows in TestFlight."
exit 0
