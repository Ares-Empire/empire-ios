# Arestia phone tests

The Debug-only `ArestiaPhoneUITests` scheme drives Arestia and the named iOS surfaces through XCUITest. The
regular Arestia scheme, `scripts/test-unit.sh` and CI run the unit tests separately.

## Before a phone session

- Get the owner's OK for **each session**. The owner stays present and keeps the paired development iPhone
  unlocked and awake on the desk. Enable
  **UI Automation** under **Settings → Developer** (**Einstellungen → Entwickler**).
- Switch Wi-Fi / the conditioner yourself before the session.
- Use the team's signed Debug build. The device build (`build-for-testing` only) passes `-allowProvisioningUpdates`,
  so Xcode creates the UI-test runner's development profile on the first run. Xcode keeps what it creates (profiles,
  and a development certificate if the Mac had none) in its profile cache and the login Keychain, outside `build/`,
  for later builds. Simulator runs and CI never pass it. A device run installs it over the TestFlight app (the same bundle id, so the
  pairing stays); put TestFlight Arestia back afterwards. A device run builds with the Mac's private remote zone
  (`ARESTIA_REMOTE_ZONE_FILE` if set, else the default file), like the lead's Debug builds.
  Arestia must already be paired to the intended test service. Add the named Arestia control to the first
  Control Center page. For Shortcuts, leave the named shortcut visible in All Shortcuts with no dialog open.
  Dismiss any previous result. Use an owner-approved shortcut that only performs the intended Arestia
  action and shows a result.
- The runner reads the device lock state before building and before each run. Start on the Home Screen, in
  Arestia or in Shortcuts. `quit-app` needs Arestia in the foreground if it is running. The test requires a
  confirmed unlocked surface before acting and stops with `LOCKED: unlock the phone` if it cannot confirm one.
  Credentials and lock-screen interactions stay manual.

Pass the UDID locally with `--device` or set `PHONE_TEST_DEVICE`. Positional flow arguments with spaces take quotes.

```bash
scripts/phone-test.sh --device "$PHONE" --flow control Fans --runs 3 --gap 5
scripts/phone-test.sh --device "$PHONE" --flow shortcut "Demo cooking"
scripts/phone-test.sh --device "$PHONE" --flow app-status 45
scripts/phone-test.sh --device "$PHONE" --flow quit-app
scripts/phone-test.sh --flow control Fans --dry-run
```

The runner builds once, then runs the selected method once per iteration. It waits the requested gap after each
successful iteration and stops on the first failure. A dry run prints the plan without contacting a device.
Only `phone-test.sh --simulator` forces a missing `ARESTIA_REMOTE_ZONE_FILE` to use the Debug ATS fallback.
Device runs use the Mac's zone as described above. Builders running Xcode or the unit-test script directly
must set their own missing-file override.

## Flows

| Flow | Test method | What it does |
| --- | --- | --- |
| `control <label>` | `testControl` | Opens Control Center over Arestia and taps the uniquely identified Fans/Ventilatoren or Cooking/Kochen control once after reading its initial value. Records value changes and confirms a changed value that stays stable for 1.5 s. Reports an unconfirmed result after up to 25 s. The flat action is left in effect. |
| `shortcut <name>` | `testShortcut` | Confirms All Shortcuts, opening it from the library sidebar when needed, and taps a unique tile by exact name. Waits up to 25 s for an identified Shortcuts result surface, then reads its text. If an alert appears, the flow records its text and fails. The shortcut's action is left in effect. |
| `app-status <seconds>` | `testAppStatus` | Brings Arestia to Home and records the initial connection status, then each change observed during the requested window. The test aims for a quarter-second poll interval, plus XCTest UI read time. The run fails if it never reads non-empty status text. Close any in-app sheets before starting. |
| `quit-app` | `testQuitApp` | Requires Arestia in the unlocked foreground before terminating it and confirming the process stopped. It records an already stopped app as such. |

`control` and `shortcut` require the phone's installed Control Center controls and prepared Shortcuts library.
Control Center taps require its own page container, an unlocked foreground witness and the named control's
exact identifier. The iOS 27.0 simulator exposed `de.ares-empire.arestia.cooking` on the inner Cooking button.
First real-iPhone pass (iOS 27, 2026-11-30): all four flows passed. Two device findings are built in: a tap on a
tile's centre opens the shortcut's page, so the flow taps the tile's nested ▶ (`shortcut.button.run`); the result
appears as a SpringBoard banner (`junior_link_result_platter_view`), which the flow reads and then closes with its
Fertig/Done button only with `--close-results`. By default the owner closes the card; the next run refuses while any
result card shows. Only a platter inside Arestia's attribution (`junior_attribution: Arestia`) counts, only while it
is the one platter on screen (one SpringBoard snapshot), and its text leaves out the labels inside its buttons.
With `--close-results` the Done tap happens only while that snapshot still shows the text just read. The first
UI-test run also asks the owner for the passcode once to allow UI Automation. When the result does not appear, the
run records the platter and attribution counts; `--keep-ui-trees` also keeps the full Shortcuts and SpringBoard UI
trees in the local result bundle (they can hold notification text, so only for a session that needs them).

## Simulator

Use an owned iPhone 17 simulator with iOS 27.0. Wait for any other `xcodebuild test` or `test-without-building` run
to finish. Delete the owned simulator after use.

Start the existing fake flatd in a separate terminal.

```bash
python3 scripts/fake-flatd.py --host 127.0.0.1 --port 0 --no-bonjour
```

Pass its printed fake pairing JSON in `PHONE_TEST_FAKE_PAIRING` for `app-status`. The test sends it to Debug
Arestia through the existing `-flatdPairing` and `-tab home` launch arguments. Stop the fake during observation to
exercise the connection-status change. To exercise termination, launch Arestia and keep it in the
foreground before `quit-app`.

```bash
PHONE_TEST_FAKE_PAIRING="$FAKE_PAIRING" scripts/phone-test.sh --simulator --device "$SIM" --flow app-status 30
xcrun simctl launch "$SIM" de.ares-empire.arestia
scripts/phone-test.sh --simulator --device "$SIM" --flow quit-app
```

The iOS 27.0 simulator selector check opened Control Center over Arestia and found the exact Cooking
button. An unrelated identifier returned no element. With Control Center up on the lock screen, the page
container was still present and the foreground check stopped the flow. In All Shortcuts, the test found
a synthetic Text tile by its run button and exact title. A toolbar label, a title prefix and a different
capitalization returned no tile. With Arestia running in the background, `quit-app` returned `LOCKED`
and left the process running.

## Logs

Each `PHONE-TEST ` line carries JSON with UTC wall-clock `time` (ISO 8601 with milliseconds), monotonic
`elapsed` seconds from the most recent tap or equivalent action, `flow`, `session`, `run`, `step`, `text` when read and
`outcome`. The runner records `tap-dispatching` before calling XCTest's `tap()` and `tap-returned` when the call
returns. Shortcuts stamps the first poll whose SpringBoard snapshot holds Arestia's one result platter, with the
text read from that same snapshot. The platter can be in the accessibility tree a moment before it is fully on screen
and hittable, so the stamp can be slightly early. Timestamps are recorded to 1 ms. Detection resolution is a 250 ms
poll interval plus the snapshot time. Tap dispatch and accessibility updates also contribute to the measured interval.
Match `time` to the service log. The runner merges console and attachment events and
writes the JSON without the prefix to `build/phone-tests/<flow>-<UTC timestamp>.jsonl`, alongside local build and
test logs and result bundles. The runner also collects the active run after `TERM` or `INT`, even if `xcodebuild`
has already exited. A completed ending requires a zero `xcodebuild` exit status and no recorded failure.
Keep these ignored outputs local. They may contain device metadata and exact UI text.

A `control` or `shortcut` run that failed or was interrupted after a `tap-dispatching` event may have reached the
flat, whatever its last event is (for example, the action ran but its result was not recognised). Check the flat's
state before retrying that run. The only failure that allows a retry without checking is the runner's own
`LOCKED` preflight stop (`check-lock` failed), because XCTest never started for that run. After any other failed
or interrupted `control` or `shortcut` run, check the flat first: an empty or partial result file, or a failure
event without a visible `tap-dispatching`, does not prove the tap never happened.

## Known limits

With `--close-results`, the check that the one Arestia result card still shows the text just read and the Done tap
are separate operations, as with the lock check below. A second Arestia result card appearing in between could get
the tap. A result card's Done only closes that card; nothing runs.

XCTest checks the unlocked foreground surface just before every tap and app lifecycle action. The check and
touch delivery are separate operations, so the phone can still lock in between. The lead's session setup
assumes the owner is present, approves each session and keeps the phone unlocked on the desk. Under design
decision B, Arestia's controls and intents ask for the passcode on a locked phone and send nothing unless it
is unlocked. The owner's phone has Control Center access disabled on the lock screen. These are the lead's
reasons for accepting the remaining window.

Visible alerts stop the run. The UI interruption monitor records the dialog text and fails the test without
pressing a dialog button. It claims interruptions XCTest routes to it, stopping the monitor chain there.
XCTest provides no public API that guarantees its default dialog handling is disabled in every path.
