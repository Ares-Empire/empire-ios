#!/bin/bash
# One login for all Empire apps: the Empire app saves a test token in the shared Keychain, then Arestemis must read it.
# Usage: scripts/check-shared-login.sh <simulator udid>. Parallel testing stays off: it runs tests on throw-away
# clones of the simulator, which share no Keychain between the two runs.
set -euo pipefail
cd "$(dirname "$0")/.."
SIM="$1"; TOKEN="shared-login-probe-$(date +%s)"
export TEST_RUNNER_SHARED_LOGIN_PROBE_TOKEN="$TOKEN"
TEST_RUNNER_SHARED_LOGIN_PROBE=write xcodebuild test -project Empire/Empire.xcodeproj -scheme Empire \
  -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath build/shared-login/Empire \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO -parallel-testing-enabled NO -only-testing:EmpireTests/SharedLoginProbe -quiet && echo "Empire app saved the token"
TEST_RUNNER_SHARED_LOGIN_PROBE=read xcodebuild test -project Arestemis/Arestemis.xcodeproj -scheme Arestemis \
  -destination "platform=iOS Simulator,id=$SIM" -derivedDataPath build/shared-login/Arestemis \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO -parallel-testing-enabled NO -only-testing:ArestemisTests/SharedLoginProbe -quiet && echo "PASS: Arestemis read the Empire app's login"
