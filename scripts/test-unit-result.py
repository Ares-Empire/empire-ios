"""Print counts, failing names and each failure's first line (tests use invented data only); the rest stays in
the local result bundle.

    test-unit-result.py <app> <bundle> <status> <elapsed> <summary file> [<rerun bundle> <rerun status>]
    test-unit-result.py --rerunnable <bundle> <xcodebuild log> <xcodebuild status>

On GitHub (test-unit.sh --ci) a test that fails is run once more on its own, because GitHub's virtual Macs run the
suites four to five times slower than a Mac and real-time deadlines in some tests then run out (2026-12-06: Arestia
460-685 s there, 125 s on the Mac). A test that passes on its rerun counts as passed but stays visible: it is printed
as flaky and gets a GitHub warning. --rerunnable prints the first run's failing tests, one per line, only when a rerun
can help: one to three failed tests, each named by its suite, in a run that ended normally with xcodebuild's
test-failure status (65) and no crash. A broken build, a crash, a runner or destination error, or a run with many
failures prints nothing and is not run a second time."""
import json
import os
import subprocess
import sys

MAX_RERUN = 3


def xcresult(kind, path):
    result = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", kind, "--path", path, "--compact"],
        capture_output=True, text=True,
    )
    return json.loads(result.stdout)


def summary(path):
    """Counts and failures of a result bundle, or None when it can't be read."""
    try:
        data = xcresult("summary", path)
        failed, texts = {}, []
        for failure in data["testFailures"]:
            name = failure.get("testIdentifierString") or failure.get("testName", "Unknown test")
            text = (failure.get("failureText") or "").strip()
            texts.append(text)
            lines = text.splitlines()
            failed.setdefault(name, lines[0][:300] if lines else "")
        return dict(tests=data["totalTestCount"] - data["skippedTests"], failures=data["failedTests"],
                    duration=data.get("finishTime", 0) - data.get("startTime", 0),
                    passed=data["result"] == "Passed", failed=failed, texts=texts)
    except (ValueError, KeyError):
        return None


def results_by_name(path):
    """{"Suite/test()": (result, {argument case: result})} for every test case the bundle ran: result "Passed",
    "Failed", "Skipped", ...; the argument cases of a parameterized test by their own identifier (Xcode's
    `...?args=<hash>`), none for a plain test."""
    found = {}

    def walk(node):
        if node.get("nodeType") == "Test Case" and node.get("nodeIdentifier"):
            cases = {child.get("nodeIdentifierURL") or child.get("name"): child.get("result")
                     for child in node.get("children", []) if child.get("nodeType") == "Arguments"}
            found[node["nodeIdentifier"]] = (node.get("result"), cases)
        for child in node.get("children", []):
            walk(child)

    try:
        for node in xcresult("tests", path).get("testNodes", []):
            walk(node)
    except ValueError:
        pass
    return found


# A crash ends the run early or restarts it: tests after it may never have run, so rerunning only the crashed test
# could pass a suite that did not run. Such a run is never rerun, and neither is one that did not end normally.
CRASH_SIGNS = ("Restarting after unexpected exit", "Early unexpected exit", "crashed with signal", "Test crashed")


def rerunnable(bundle, log_path, status):
    # 65 is xcodebuild's status when tests ran and some failed; anything else (a destination or runner error, an
    # interruption) is not something a rerun can clear.
    if status != "65":
        return []
    first = summary(bundle)
    try:
        with open(log_path, errors="replace") as file:
            log = file.read()
    except OSError:
        return []
    # Every failure message counts here, not only each test's first: a test may record an issue and then crash.
    if (not first or first["tests"] == 0 or "** TEST FAILED **" not in log or any(sign in log for sign in CRASH_SIGNS)
            or any(text.startswith("Crash") for text in first["texts"])):
        return []
    # Each failed test is named exactly once by its suite, and the count of failed tests matches the names.
    if 0 < first["failures"] == len(first["failed"]) <= MAX_RERUN and all("/" in name for name in first["failed"]):
        return sorted(first["failed"])
    return []


if sys.argv[1] == "--rerunnable":
    print("\n".join(rerunnable(sys.argv[2], sys.argv[3], sys.argv[4])))
    sys.exit(0)

app, path, status, elapsed, output = sys.argv[1:6]
rerun_path, rerun_status = (sys.argv[6:8] + [None, None])[:2]
first = summary(path)
flaky, again = [], []
if first is None:
    tests, failures, duration, ok, failed = 0, 0, float(elapsed), False, {}
else:
    tests, failures, duration, failed = first["tests"], first["failures"], first["duration"], first["failed"]
    ok = status == "0" and failures == 0 and tests > 0 and first["passed"]
    if rerun_path is not None:
        rerun = summary(rerun_path)
        before, ran = results_by_name(path), results_by_name(rerun_path)
        if rerun:
            duration += rerun["duration"]

        def passed_again(name):
            # The rerun passed this test and every argument case the first run had, matched by identifier. A test
            # missing from either run's tree (unreadable, or not run) does not pass.
            if name not in before or name not in ran:
                return False
            result, cases = ran[name]
            return result == "Passed" and all(cases.get(case) == "Passed" for case in before[name][1])

        flaky = sorted(name for name in failed if passed_again(name))
        again = sorted(name for name in failed if not passed_again(name))
        # Every test that failed in the first run ran again and passed; the rerun's status also carries the runner's
        # own checks (Arestia's live suites).
        ok = (tests > 0 and not again and rerun is not None and rerun["passed"] and rerun["failures"] == 0
              and rerun_status == "0")
        if ok:
            failures, failed = 0, {}
note = f" ({len(flaky)} flaky: failed, then passed on a rerun)" if ok and flaky else ""
print(f"{app}: {tests} tests, {failures} failures, {duration:.2f}s{note}" + ("" if ok else " (FAILED)"))
for name in sorted(failed):
    rerun_note = " [failed again on its rerun]" if name in again else " [passed on its rerun]" if name in flaky else ""
    print(f"  {name}{rerun_note}" + (f": {failed[name]}" if failed[name] else ""))
if not ok and not failed:
    print(f"  No failing test names available (build/launch/result failure; see build/test-unit/{app}.log).")
if ok:
    first_lines = first["failed"] if first else {}
    for name in flaky:
        print(f"  flaky: {name}" + (f": {first_lines[name]}" if first_lines.get(name) else ""))
        if os.environ.get("GITHUB_ACTIONS") == "true":
            # A GitHub annotation keeps the flake visible on a green run. Workflow commands end at a newline and
            # treat %, CR and LF specially, so those are escaped.
            text = f"{app}: {name} failed, then passed on a rerun. First failure: {first_lines.get(name, '')}"
            text = text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")
            print(f"::warning title=Flaky test ({app})::{text}")
with open(output, "a") as file:
    file.write(json.dumps(dict(tests=tests, failures=failures, duration=duration, ok=ok, flaky=len(flaky) if ok else 0))
               + "\n")
sys.exit(0 if ok else 1)
