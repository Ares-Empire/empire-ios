#!/bin/bash
# The same isolated simulator unit-test run locally and on GitHub. Bash 3.2 compatible.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    echo 'Usage: bash scripts/test-unit.sh [--all | <App> ...] [--timing] [--ci] [--keep-simulator]'
}
apps=()
all=0 timing=0 keep=0 ci=0
for argument in "$@"; do
    case "$argument" in
        --all) all=1 ;;
        --timing) timing=1 ;;
        --keep-simulator) keep=1 ;;
        --ci) ci=1 ;;
        -h|--help) usage; exit 0 ;;
        Aresium|Empire|Arestemis|Aresus|Arestoteles|Arestia) apps+=("$argument") ;;
        *) usage >&2; exit 2 ;;
    esac
done
if (( all && ${#apps[@]} )); then usage >&2; exit 2; fi
if (( all || ${#apps[@]} == 0 )); then apps=(Aresium Empire Arestemis Aresus Arestoteles Arestia); fi

# Explicit inventory: keep budgets in the tests unchanged. Measurements run only with --timing.
timing_tests() {
    case "$1" in
        Aresium) printf '%s\n' \
            'AresiumTests/NameSearchTests/indexedSearchOfFiveThousandPaymentsStaysFast()' \
            'AresiumTests/PickerTimingTests' \
            'AresiumTests/LocalPlacesMeasurementTests' \
            'AresiumTests/EngineTests/timings()' \
            'AresiumTests/PhonePickerBatchTests/oneSortWithThe5000PaymentTimingSource()' \
            'AresiumTests/BatchChangesTests/fiveHundredRowsFromSixtyShopsStaysWithinBudget()' \
            'AresiumTests/FixedCostTimingTests' ;;
        Arestemis) printf '%s\n' 'ArestemisTests/SpellingTests/timeoutReturnsWithinBudget()' ;;
        Arestoteles) printf '%s\n' 'ArestotelesTests/VaultTimingTests' \
            'ArestotelesTests/BestMatchesTests/noAnswerInTimeShowsNothingAndCancelsTheRequest()' ;;
    esac
}

# Tests GitHub's virtual Macs cannot run (--ci, the workflow): Vision's barcode detection finds nothing there, so the
# receipt tests that read the made-up receipt's code fail on every run (2026-11-07, runs 42335907317 and 42337157408).
# They still run on this Mac.
ci_skips() {
    case "$1" in
        Aresium) printf '%s\n' \
            'AresiumTests/ReceiptBookTests/theMadeUpReceiptIsReadByTheEngine()' \
            'AresiumTests/ReceiptCaptureTests/aLongReceiptInTwoPagesContinuesBelowTheFirst()' \
            'AresiumTests/ReceiptCaptureTests/readsAPickedPhoto()' \
            'AresiumTests/ReceiptCaptureTests/readsTheMadeUpReceipt()' \
            'AresiumTests/ReceiptCaptureTests/theSheetShowsTheReadingThenTheCheckWindow()' \
            'AresiumTests/ReceiptCaptureTests/turnsAPhotoUprightBeforeReading()' ;;
    esac
}

flatd_pairing() {
    local log="$1" pairing
    # Up to 30 s: a fresh CI runner makes the identity and starts Python more slowly than a warm Mac.
    for _ in $(seq 1 150); do
        pairing=$(sed -n 's/^pairing code: //p' "$log" 2>/dev/null || true)
        if [[ -n "$pairing" ]]; then
            printf '%s\n' "$pairing"
            return
        fi
        sleep 0.2
    done
    echo "The fake flatd did not start ($log):" >&2
    cat "$log" >&2 2>/dev/null || true
    return 1
}

arestia_setting='SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) ARESTIA_UNIT_TESTS'

# One xcodebuild test run into its own result bundle and log. Sets status.
run_tests() {
    local app="$1" bundle="$2" log="$3"
    shift 3
    rm -rf "$bundle"
    # Avoid a ten-minute simulator sysdiagnose after an assertion failure; test issues stay in the result bundle.
    # Ad-hoc signing preserves simulator entitlements (Keychain/App Groups) without an Apple account.
    env -u TEST_RUNNER_SHARED_LOGIN_PROBE -u TEST_RUNNER_SHARED_LOGIN_PROBE_TOKEN \
        TEST_RUNNER_PICKER_TIMINGS="$timing" TEST_RUNNER_VAULT_TIMINGS="$timing" TEST_RUNNER_FIXED_COST_TIMINGS="$timing" \
        TEST_RUNNER_LOCAL_PLACES_MEASURE="$timing" TEST_RUNNER_LOCAL_PLACES_PACKED=1 \
        TEST_RUNNER_LOCAL_PLACES_SCRIPT="$PWD/Aresium/Aresium/Engine/aresium-engine.js" \
        TEST_RUNNER_LOCAL_PLACES_GZIP="$PWD/Aresium/Aresium/Engine/de.places.bin.gz" \
        xcodebuild test -project "$app/$app.xcodeproj" -scheme "$app" -configuration Debug \
        -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "build/test-unit/$app" \
        -resultBundlePath "$bundle" -parallel-testing-enabled NO -collect-test-diagnostics never "$@" \
        CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
        >"$log" 2>&1 &
    child=$!
    status=0
    wait "$child" || status=$?
    child=''
}

# The result bundle's own record for NameFileTests/<test>: "Passed", not a skip or a cancel.
names_result() {
    xcrun xcresulttool get test-results tests --path "$1" --compact 2>/dev/null | python3 -c '
import json, sys
def find(node, path):
    if node.get("nodeType") == "Test Case" and path[-1:] == ["NameFileTests"] and node.get("name") == sys.argv[1]:
        return node.get("result")
    for child in node.get("children", []):
        found = find(child, path + [node.get("name")])
        if found:
            return found
try:
    print(next((r for r in (find(n, []) for n in json.load(sys.stdin).get("testNodes", [])) if r), "missing"))
except ValueError:
    print("unreadable")
' "$2"
}

# Arestia's runner checks: the live TLS suites and the cross-process names test ran and passed. With a rerun (log and
# bundle as third and fourth arguments), a suite or test that ran to its end and failed in the first run counts if it
# passed in its rerun; a suite that never finished in the first run gets no credit from a rerun of part of it.
arestia_checks() {
    local log="$1" bundle="$2" rerun_log="${3:-}" rerun_bundle="${4:-}" ok=0 suite result
    local names_test='aSecondProcessesWriteIsReadUnderTheLock()'
    for suite in LiveFlatdTests RouteTLSTests; do
        if ! grep -q "Suite $suite passed" "$log" \
            && ! { [[ -n "$rerun_log" ]] && grep -q "Suite $suite failed" "$log" \
                   && grep -q "Suite $suite passed" "$rerun_log"; }; then
            echo "Arestia: the live TLS suite $suite did not run and pass." >&2
            ok=1
        fi
    done
    result=$(names_result "$bundle" "$names_test")
    if [[ "$result" == Failed && -n "$rerun_bundle" ]]; then result=$(names_result "$rerun_bundle" "$names_test"); fi
    if [[ "$result" != Passed ]]; then
        echo "Arestia: NameFileTests/$names_test must run and pass in the unit-test runner (result: $result)." >&2
        grep -F -e "Test $names_test was cancelled" -e "Test $names_test skipped" "$log" ${rerun_log:+"$rerun_log"} >&2 || true
        ok=1
    fi
    return "$ok"
}

mkdir -p build/test-unit
udid='' child='' summary='' fake='' remote_fake=''
locks=()
cleanup() {
    cleanup_status=$?
    trap - EXIT INT TERM
    if [[ -n "$child" ]]; then
        kill -TERM "$child" 2>/dev/null || true
        wait "$child" 2>/dev/null || true
    fi
    for server in "$fake" "$remote_fake"; do
        if [[ -n "$server" ]]; then
            kill -TERM "$server" 2>/dev/null || true
            wait "$server" 2>/dev/null || true
        fi
    done
    if [[ -n "$udid" ]]; then
        if (( keep )); then
            echo "Kept simulator: $udid"
        elif ! xcrun simctl delete "$udid" >/dev/null; then
            echo "Could not delete owned simulator $udid." >&2
            if (( cleanup_status == 0 )); then cleanup_status=1; fi
        fi
    fi
    # Bash 3.2 treats expansion of an empty array as unbound under set -u.
    if (( ${#locks[@]} )); then
        for lock in "${locks[@]}"; do
            if ! rmdir "$lock" && (( cleanup_status == 0 )); then cleanup_status=1; fi
        done
    fi
    if [[ -n "$summary" ]]; then rm -f "$summary"; fi
    exit "$cleanup_status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# Different apps may run together; never overwrite another invocation's result or derived data.
for app in "${apps[@]}"; do
    lock="build/test-unit/.$app.lock"
    if ! mkdir "$lock" 2>/dev/null; then
        echo "$app: another run owns $lock (remove it only if that run has ended)." >&2
        exit 2
    fi
    locks+=("$lock")
done
runtime=$(xcrun simctl list runtimes --json | python3 -c '
import json, sys
runtimes = [r["identifier"] for r in json.load(sys.stdin)["runtimes"]
            if r.get("isAvailable") and r.get("version", "").split(".")[:2] == ["27", "0"] and r["name"].startswith("iOS ")]
if not runtimes:
    sys.exit("An available iOS 27.0 simulator runtime is required.")
print(sorted(runtimes)[0])')
udid=$(xcrun simctl create "test-unit-$(uuidgen)" 'iPhone 17' "$runtime")
failed=0
summary=$(mktemp "$PWD/build/test-unit/summary.XXXXXX")
for app in "${apps[@]}"; do
    filters=()
    if (( ! timing )); then filters+=("-only-testing:${app}Tests"); fi
    while IFS= read -r test; do
        [[ -n "$test" ]] || continue
        if (( timing )); then
            filters+=("-only-testing:$test")
        else
            echo "Skipping $test: speed/measurement test; use --timing."
            filters+=("-skip-testing:$test")
        fi
    done < <(timing_tests "$app")
    if (( ci && ! timing )); then
        while IFS= read -r test; do
            [[ -n "$test" ]] || continue
            echo "Skipping $test: needs Vision's barcode detection, which GitHub's virtual Macs lack (--ci)."
            filters+=("-skip-testing:$test")
        done < <(ci_skips "$app")
    fi
    if (( timing && ${#filters[@]} == 0 )); then
        echo "$app: 0 tests, 0 failures, 0.00s (no timing tests)"
        continue
    fi
    case "$app" in
        Arestemis|Empire) filters+=("-skip-testing:${app}Tests/SharedLoginProbe") ;;
        Arestia) filters+=("$arestia_setting") ;;
    esac
    # Use two independently pinned loopback listeners. Port 0 lets the OS assign the ports atomically.
    if [[ "$app" == Arestia ]] && (( ! timing )); then
        python3 scripts/test-arestia-remote-zone.py
        export TEST_RUNNER_ARESTIA_HELPER_PYTHON
        TEST_RUNNER_ARESTIA_HELPER_PYTHON=$(python3 -c 'import os, sys; print(os.path.realpath(sys.executable))')
        fake_root="$PWD/build/test-unit/fake-flatd"
        mkdir -p "$fake_root"
        python3 scripts/fake-flatd.py --host 127.0.0.1 --port 0 --no-bonjour \
            --identity-dir "$fake_root/remote" --arrivals "$fake_root/remote.arrivals" >"$fake_root/remote.log" 2>&1 &
        remote_fake=$!
        TEST_RUNNER_ARESTIA_REMOTE_FLATD=$(flatd_pairing "$fake_root/remote.log")
        remote_pin=$(python3 -c 'import json,sys; print(json.load(sys.stdin)["spki_sha256"])' <<< "$TEST_RUNNER_ARESTIA_REMOTE_FLATD")
        remote_port=$(python3 -c 'import json,sys,urllib.parse; print(urllib.parse.urlsplit(json.load(sys.stdin)["url"]).port)' <<< "$TEST_RUNNER_ARESTIA_REMOTE_FLATD")
        python3 scripts/fake-flatd.py --host 127.0.0.1 --port 0 --no-bonjour \
            --identity-dir "$fake_root/home" --arrivals "$fake_root/home.arrivals" \
            --remote-url "https://listener.home.example.net:$remote_port" --remote-pin "$remote_pin" >"$fake_root/home.log" 2>&1 &
        fake=$!
        TEST_RUNNER_ARESTIA_HOME_FLATD=$(flatd_pairing "$fake_root/home.log")
        TEST_RUNNER_ARESTIA_LIVE_FLATD=${TEST_RUNNER_ARESTIA_LIVE_FLATD:-$TEST_RUNNER_ARESTIA_HOME_FLATD}
        export TEST_RUNNER_ARESTIA_LIVE_FLATD TEST_RUNNER_ARESTIA_HOME_FLATD TEST_RUNNER_ARESTIA_REMOTE_FLATD
        export TEST_RUNNER_ARESTIA_ARRIVALS="$fake_root"
    fi
    result="build/test-unit/$app.xcresult"
    log="build/test-unit/$app.log"
    started=$SECONDS
    run_tests "$app" "$result" "$log" "${filters[@]}"
    rerun_result='' rerun_log=''
    if (( ci && ! timing )); then
        # On GitHub a test that failed runs once more on its own (scripts/test-unit-result.py says why); one that then
        # passes is reported as flaky. Many failures, a crash or a broken build are not run twice.
        rerun_filters=()
        while IFS= read -r test; do
            [[ -n "$test" ]] || continue
            rerun_filters+=("-only-testing:${app}Tests/$test")
        done < <(python3 scripts/test-unit-result.py --rerunnable "$result" "$log" "$status")
        if (( ${#rerun_filters[@]} )); then
            echo "$app: ${#rerun_filters[@]} failed test(s); running them once more:"
            printf '  %s\n' "${rerun_filters[@]#-only-testing:}"
            if [[ "$app" == Arestia ]]; then rerun_filters+=("$arestia_setting"); fi
            first_status=$status
            rerun_result="build/test-unit/$app.rerun.xcresult"
            rerun_log="build/test-unit/$app.rerun.log"
            run_tests "$app" "$rerun_result" "$rerun_log" "${rerun_filters[@]}"
            rerun_status=$status
            status=$first_status
        fi
    fi
    if [[ "$app" == Arestia ]] && (( ! timing )); then
        if [[ -n "$rerun_result" ]]; then
            arestia_checks "$log" "$result" "$rerun_log" "$rerun_result" || rerun_status=1
        else
            arestia_checks "$log" "$result" || status=1
        fi
    fi
    if [[ -n "$rerun_result" ]]; then
        report=("$rerun_result" "$rerun_status")
    else
        report=()
    fi
    if ! python3 scripts/test-unit-result.py "$app" "$result" "$status" "$((SECONDS-started))" "$summary" \
        ${report[@]+"${report[@]}"}; then
        failed=1
    fi
done
python3 - "$summary" <<'PY'
import json, sys
with open(sys.argv[1]) as file:
    rows = [json.loads(line) for line in file]
flaky = sum(r.get('flaky', 0) for r in rows)
print(f"Total: {sum(r['tests'] for r in rows)} tests, {sum(r['failures'] for r in rows)} failures, "
      f"{sum(r['duration'] for r in rows):.2f}s; {sum(not r['ok'] for r in rows)} app runs failed"
      + (f"; {flaky} flaky (passed on a rerun)" if flaky else ""))
PY
rm "$summary"
exit "$failed"
