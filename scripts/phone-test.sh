#!/bin/bash
# Keep this compatible with the macOS system Bash.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    cat <<'USAGE'
Usage: scripts/phone-test.sh --device <udid> --flow <flow> [--runs N] [--gap seconds] [--keep-ui-trees] [--close-results] [--dry-run]
       scripts/phone-test.sh --simulator --device <owned simulator UDID> --flow <flow>

Flows:
  control <Fans|Cooking|Ventilatoren|Kochen>
  shortcut <exact name>
  app-status <seconds>
  quit-app

PHONE_TEST_DEVICE can supply the UDID. --simulator supports app-status and quit-app only.
--keep-ui-trees keeps the full Shortcuts and SpringBoard UI trees of a run whose result never appeared
(they can hold notification text); without it the run records only selector match counts.
--close-results lets the shortcut flow tap Done on its own Arestia result card (see docs/PHONE-TESTS.md, Known limits);
without it the owner closes the card before the next run.
USAGE
}

fail() {
    echo "$*" >&2
    exit 2
}

device=${PHONE_TEST_DEVICE:-}
flow='' argument='' runs=1 gap=0 dry=0 simulator=0 keep_trees=0 close_results=0
while (( $# )); do
    case "$1" in
        --device|--runs|--gap)
            (( $# >= 2 )) && [[ "$2" != --* ]] || fail "Missing value for $1."
            case "$1" in
                --device) device=$2 ;;
                --runs) runs=$2 ;;
                --gap) gap=$2 ;;
            esac
            shift 2 ;;
        --flow)
            [[ -z "$flow" ]] || fail "Choose exactly one flow."
            (( $# >= 2 )) || fail "Missing flow."
            flow=$2
            shift 2
            if [[ "$flow" != quit-app ]]; then
                (( $# )) && [[ -n "$1" && "$1" != --* ]] || fail "Missing argument for $flow."
                argument=$1
                shift
            fi ;;
        --dry-run) dry=1; shift ;;
        --keep-ui-trees) keep_trees=1; shift ;;
        --close-results) close_results=1; shift ;;
        --simulator) simulator=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) fail "Unknown option: $1" ;;
    esac
done

positive_seconds='^[0-9]+([.][0-9]+)?$'
case "$flow" in
    control)
        method=testControl
        case "$argument" in Fans|Cooking|Ventilatoren|Kochen) ;; *) fail "Choose Fans or Cooking." ;; esac ;;
    shortcut) method=testShortcut ;;
    app-status)
        method=testAppStatus
        [[ "$argument" =~ $positive_seconds && "$argument" =~ [1-9] ]] || fail "Expected positive seconds." ;;
    quit-app) method=testQuitApp ;;
    *) usage >&2; fail "Choose a supported flow." ;;
esac
[[ "$runs" =~ ^[1-9][0-9]*$ && ${#runs} -le 9 ]] || fail "--runs must be a positive integer of at most nine digits."
[[ "$gap" =~ $positive_seconds ]] || fail "--gap must be a nonnegative number of seconds."
if (( simulator )) && [[ "$flow" != app-status && "$flow" != quit-app ]]; then
    fail "$flow requires a real iPhone."
fi
[[ -z "$device" || "$device" =~ ^[[:alnum:]-]+$ ]] || fail "Use a device UDID."
if [[ -z "$device" ]] && (( ! dry )); then fail "Pass the UDID with --device or PHONE_TEST_DEVICE."; fi

target=ArestiaPhoneUITests
test_id="$target/$target/$method"
platform=iOS
signing=()
# Only the device build may create or refresh signing assets: the UI-test runner's development profile may not exist
# yet. Xcode keeps what it creates in the login Keychain and its profile cache, outside build/, for later builds.
provisioning=(-allowProvisioningUpdates)
if (( simulator )); then
    provisioning=()
    platform='iOS Simulator'
    signing=(CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO)
fi
destination="platform=$platform,id=${device:-<udid>}"
options=(-project Arestia/Arestia.xcodeproj -scheme "$target" -configuration Debug -destination "$destination")
test_options=(-parallel-testing-enabled NO -collect-test-diagnostics never "-only-testing:$test_id")
if (( ${#signing[@]} )); then options+=("${signing[@]}"); fi
show_command() {
    printf ' %q' "$@"
    printf '\n'
}
if (( dry )); then
    printf 'Flow %s, %s run(s), %s seconds between runs.\n' "$flow" "$runs" "$gap"
    if (( ! simulator )); then
        printf 'Check lock state before the build and before each run.\n'
        show_command xcrun devicectl device info lockState --device "${device:-<udid>}" --json-output '<private temporary path>'
    fi
    show_command xcodebuild build-for-testing "${options[@]}" ${provisioning[@]+"${provisioning[@]}"} \
        -derivedDataPath 'build/phone-tests/<session>/DerivedData'
    opt_in=()
    if (( keep_trees )); then opt_in+=(TEST_RUNNER_PHONE_TEST_KEEP_UI_TREES=1); fi
    if (( close_results )); then opt_in+=(TEST_RUNNER_PHONE_TEST_CLOSE_RESULTS=1); fi
    show_command env "TEST_RUNNER_PHONE_TEST_FLOW=$flow" "TEST_RUNNER_PHONE_TEST_ARGUMENT=$argument" \
        'TEST_RUNNER_PHONE_TEST_RUN=<run>' 'TEST_RUNNER_PHONE_TEST_SESSION=<session>' ${opt_in[@]+"${opt_in[@]}"} \
        xcodebuild test-without-building "${options[@]}" \
        -derivedDataPath 'build/phone-tests/<session>/DerivedData' -resultBundlePath '<run.xcresult>' "${test_options[@]}"
    printf 'Collect PHONE-TEST events in build/phone-tests/%s-<UTC timestamp>.jsonl.\n' "$flow"
    exit 0
fi

umask 077
stamp=$(python3 -c 'from datetime import datetime, timezone; print(datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S.%fZ"))')
base="build/phone-tests/$flow-$stamp"
mkdir -p build/phone-tests
mkdir "$base"
# Use a fresh, missing path. Device runs inherit the caller's override or use the Mac's default.
if (( simulator )); then export ARESTIA_REMOTE_ZONE_FILE="$PWD/$base/missing-remote-zone"; fi
events="$base.jsonl"
: > "$events"
printf 'Phone test results: %s\n' "$events"
options+=(-derivedDataPath "$base/DerivedData")

check_lock() {
    (( ! simulator )) || return 0
    local lock_json="$base/lock-state.json"
    if ! xcrun devicectl device info lockState --device "$device" --timeout 15 --json-output "$lock_json" \
        >"$base/lock-state.log" 2>&1; then
        fail "Could not check the phone's lock state. See $base/lock-state.log."
    fi
    python3 - "$lock_json" "$flow" "$1" "$events" <<'PY'
from datetime import datetime, timezone
import json
from pathlib import Path
import sys

lock_file, flow, run, events = sys.argv[1:]
try:
    status = json.loads(Path(lock_file).read_text())["result"]
    required = status.get("passcodeRequired", status.get("isPasscodeRequired"))
    if type(required) is not bool:
        raise ValueError()
except (OSError, ValueError, KeyError, TypeError):
    sys.exit("Could not read the phone's lock state from CoreDevice.")
if required or status.get("unlockedSinceBoot", status.get("hasBeenUnlockedSinceBoot")) is False:
    message = "LOCKED: unlock the phone"
    event = dict(time=datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
                 elapsed=0, flow=flow, run=int(run), step="check-lock", text=message, outcome="failed")
    line = json.dumps(event, ensure_ascii=False)
    with open(events, "a") as output:
        output.write(line + "\n")
    print("PHONE-TEST " + line)
    sys.exit(message)
PY
}

if (( simulator )); then
    # Check before building and again immediately before each test invocation.
    wait_for_test_slot() {
        local active
        while :; do
            active=$(ps -ww -axo pid=,args= | awk '
                $0 ~ /^[[:space:]]*[0-9]+[[:space:]]+([^[:space:]]*\/)?xcodebuild[[:space:]]/ &&
                $0 ~ /(^|[[:space:]])test(-without-building)?([[:space:]]|$)/ {print $1}
            ')
            [[ -n "$active" ]] || return 0
            printf 'Waiting for the active xcodebuild test process to finish.\n'
            for pid in $active; do
                while kill -0 "$pid" 2>/dev/null; do sleep 3; done
            done
        done
    }
    wait_for_test_slot
fi
check_lock 1
if (( ! simulator )); then scripts/require-unlocked-mac.sh; fi
if ! xcodebuild build-for-testing "${options[@]}" ${provisioning[@]+"${provisioning[@]}"} >"$base/build.log" 2>&1; then
    fail "Build for testing failed. See $base/build.log."
fi

unset TEST_RUNNER_PHONE_TEST_FAKE_PAIRING TEST_RUNNER_PHONE_TEST_KEEP_UI_TREES TEST_RUNNER_PHONE_TEST_CLOSE_RESULTS
if (( keep_trees )); then export TEST_RUNNER_PHONE_TEST_KEEP_UI_TREES=1; fi
if (( close_results )); then export TEST_RUNNER_PHONE_TEST_CLOSE_RESULTS=1; fi
if (( simulator )) && [[ "$flow" == app-status && -n "${PHONE_TEST_FAKE_PAIRING:-}" ]]; then
    export TEST_RUNNER_PHONE_TEST_FAKE_PAIRING="$PHONE_TEST_FAKE_PAIRING"
fi

collect_run() {
    if [[ -d "$result" ]]; then
        xcrun xcresulttool export attachments --path "$result" --output-path "$attachments" \
            --filter 'PHONE-TEST-events*' >>"$log" 2>&1 || true
    fi
    python3 scripts/phone-test-result.py "$attachments" "$log" "$events" "$flow" "$run" "$status" "$stamp"
}

interrupted() {
    trap '' INT TERM
    # A signal can arrive after xcodebuild started but before $! was saved: then stop every background child.
    local pids=${test_pid:-}
    if [[ -z "$pids" ]]; then pids=$(jobs -p); fi
    if [[ -n "$pids" ]]; then
        # shellcheck disable=SC2086 # one or more PIDs, word-split on purpose
        kill -TERM $pids 2>/dev/null || true
        # shellcheck disable=SC2086
        wait $pids 2>/dev/null || true
    fi
    if (( run_pending )); then
        status=$1
        collect_run || true
    fi
    fail "Run interrupted. See $events."
}
run_pending=0
trap 'interrupted 130' INT
trap 'interrupted 143' TERM

for (( run=1; run<=runs; run++ )); do
    if (( run > 1 )); then sleep "$gap"; fi
    if (( simulator )); then wait_for_test_slot; fi
    check_lock "$run"
    result="$base/run-$run.xcresult"
    log="$base/run-$run.log"
    attachments="$base/run-$run-attachments"
    printf 'Run %s/%s\n' "$run" "$runs"
    status=0
    run_pending=1
    TEST_RUNNER_PHONE_TEST_FLOW="$flow" TEST_RUNNER_PHONE_TEST_ARGUMENT="$argument" \
        TEST_RUNNER_PHONE_TEST_RUN="$run" TEST_RUNNER_PHONE_TEST_SESSION="$stamp" \
        xcodebuild test-without-building "${options[@]}" "${test_options[@]}" -resultBundlePath "$result" \
        >"$log" 2>&1 &
    test_pid=$!
    wait "$test_pid" || status=$?
    test_pid=''
    if collect_run; then
        run_pending=0
        printf 'Run %s passed.\n' "$run"
    else
        fail "Run $run failed or produced no completion record. See $log and $events."
    fi
done
