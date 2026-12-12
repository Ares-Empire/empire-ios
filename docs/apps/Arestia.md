# Arestia (iPhone)

The owner's flat through his flat service flatd on the home network and through its enrolled remote listener. Decisions and details: `docs/ARESTIA-APP.md`. Rules for every app: `CLAUDE.md`. Owner decisions are tagged "(owner, date)"; when one changes, change its line (git keeps the old one).

## Decisions and rules in force

- No Ares account (owner, 2026-11-19).
- The flat and flatd's contract stay outside every repo; devices, names, modes and the 3D page come from flatd at
  runtime. One flat per install; device names live in flatd.
- Trust: HTTPS only, a pinned SHA-256 of flatd's public key, no redirects; Bonjour addresses are only candidates. The
  pairing code is only the JSON with `spki_sha256`, never a key alone, an address with `?token=`, plain HTTP or an
  `arestia://` link carrying the key. Its own Keychain group, readable after first unlock.
- Simulator work uses the fake flatd, never the real one; files passed with `--viewer`/`--devices` are never committed.
- The 3D viewer's own panel holds the light, desk, cooking ventilation and square lamp choices (owner, 2026-12-03).
- The alarm follows flatd's live state. Turn on starts the leaving phase at home and arms away immediately on the
  remote route. Staying home or letting the leaving timer expire without opening the entry door arms home mode.
  An enrolled turn-off key lets the owner turn off the alarm on either route with fresh Face ID or the passcode
  (owner, 2026-12-11). Without a key, turn-off requires the home route (owner, 2026-12-10).
- The mark is real fire, busts were rejected (owner, 2026-11-20); no
  Automations card (owner, 2026-11-20).

## Phone tests

The dedicated XCUITest scheme and Mac runner are described in [Arestia phone tests](../PHONE-TESTS.md).

## Gate build (tests only)

The P3 iPhone gate uses a disposable flatd probe. The commands below build Debug with `ARESTIA_GATE`. The gate
gives requests 120 seconds and records action timing for Cooking and Fans controls, Shortcuts, and Cooking on Home
and in the 3D viewer.
Standard Debug and Release builds omit the flag.

From the repository root, set `PHONE` to the connected iPhone's UDID shown by `xcrun xctrace list devices`.

```bash
bash scripts/arestia-gate.sh install "$PHONE"
```

Pair the gate build with the probe's identity A and use mobile data for the phone run. Create the ignored
`arestia-gate.local.json` in the repository root. Use the URL of the probe route, the pins from the probe's A and B
pairing codes, and only the probe's disposable token.

```json
{
  "url": "https://probe.example.net:8443",
  "pin_a": "<64 hex digits from identity A>",
  "pin_b": "<64 hex digits from identity B>",
  "token": "<disposable probe token>",
  "echo_seconds": 120
}
```

Omit `echo_seconds` for the two-minute default. The test command copies the file to the app's `Library/Caches`.
The device tests skip with a message if the copy is missing. Both pin tests keep A pinned while the served identity
changes. The command succeeds only when the selected test runs once and passes. Run each negative test separately
with the probe serving `--key b`.

```bash
bash scripts/arestia-gate.sh test "$PHONE" wrong-websocket
bash scripts/arestia-gate.sh test "$PHONE" wrong-post
```

Check the probe log after each command for a fresh TCP accept followed by a failed TLS handshake and zero requests.
Restart the probe with `--key a` before running the right-pin and echo checks.

```bash
bash scripts/arestia-gate.sh test "$PHONE" right
bash scripts/arestia-gate.sh test "$PHONE" echo
```

The echo test schedules 100-byte messages every 20 ms, skips missed slots, reports the achieved cadence, and
prints p50/p95 round-trip times for a conclusive run. A run is inconclusive if more than 5% of slots were missed
or its p95 send spacing exceeded 40 ms. For the timing runs, disconnect the debugger.
In the app, open **Settings → Gate timing log** for newest-first entries. Pull down to refresh, tap the share
button to export the text file, or tap the trash button to clear it. The app and the controls append to
`Library/Application Support/Arestia/arestia-gate-timing.txt` in the Arestia App Group and log to the
`gate-timing` unified logging category. Dispatch records when the first command POST starts, after service
verification and device lookup. A Fans action records one completion with the outcome after all fan commands settle.
The final stamp records the result handed back to iOS, Home, or the viewer document, including errors before
dispatch. An abandoned Home or viewer action records `action ended` with its outcome.
A completed timing run also requires seeing the result on the phone.

## As built

### Arestia app

**Arestia app** (2026-11-19, `Arestia/`, bundle id `de.ares-empire.arestia`, URL scheme `arestia`; decisions
`docs/ARESTIA-APP.md`): the owner's flat through his own flat service **flatd** (its contract and the flat stay private, outside every repo; nothing of the flat is in this one: devices, names, modes and the 3D page come
from flatd at runtime). **No Ares account** (owner: "no account needed, just me"): `EmpireAppIdentity.arestia`
(outside `EmpireAppIdentity.all`), no login, no account section in Settings, the contact form without a login; its
own App Group `group.de.ares-empire.arestia` and Keychain group `de.ares-empire.arestia` (device names, language;
the pairing, flatd's address, key and identity pin as one item, readable after the first unlock), shared with **`ArestiaControlsExtension`** (`Arestia/ArestiaControls/`,
`de.ares-empire.arestia.controls`: Control Center's Cooking, Fans and Blind controls). `Arestia/ArestiaShared/` is
compiled into both: the contract's types (`FlatdModels`, read leniently, states merged key by key), `FlatdClient`
(every call but health with the Bearer key; 401 refused, 404 unknown, 409 not possible, 504 no answer from the
device), `FlatdConnection`, **trust** (`FlatdPin`: the SHA-256 of flatd's public key from the pairing code;
`FlatdTransport`: HTTPS only, one URLSession per pin whose delegate accepts only a server holding that key, no
redirects; decisions and reasons in `docs/ARESTIA-APP.md`, "Pairing once, and who the app trusts"), Bonjour
(`FlatdBonjour`, `FlatdReach`: the saved address, else every advertised `_flatd._tcp` address, each only a candidate
until the pinned key answered there), `PairingCode` (only JSON `{"url", "token", "spki_sha256"}` from `flatd pair`'s QR
code, read by the app's own scanner or pasted; never a key alone, an address with `?token=`, a plain-HTTP address or
an `arestia://` link with the key),
`FlatActions` and what the intents share (`IntentSupport`). **Each intent lives in one target:** the Siri, Shortcuts
and NFC ones in the app (`Arestia/Intents/FlatIntents.swift`, the phrases in `AppShortcuts.xcstrings`), the Control
Center ones in the extension (`ArestiaControls/ControlIntents.swift`); an intent compiled into both was run by iOS in
the extension, which has no `AppShortcutsProvider`, so Spotlight's App Shortcut failed with "Couldn't find shortcut"
(2026-11-19; checked after the split: Spotlight's Lüften ran in the app and reached flatd, the Cooking control in
Control Center toggled flatd's mode). The
app: `FlatStore` (the event stream's snapshot and events, route selection, reconnecting with growing pauses and route-specific pings, commands
with their answers shown at once, listeners for the 3D page), `FlatWords` and `DeviceNames` (the words and a name's rules, pure),
`ViewerBridge` (the viewer's `BRIDGE.md` v1: handler `flat3d`, `flat3d.receive`, one `result` per request), screens
Home, Flat (the WKWebView with one protected, ETag-checked copy per pairing), Connect and Settings' Flat service section.
The installed app saves the viewer's `prefs` JSON object in its defaults and includes it in every `config` (`{}` until
the viewer has saved choices). The same document checks apply as for other bridge messages. The app accepts
objects up to 4 KB serialized and logs rejected messages without their contents. An enabled Always daylight
setting becomes `{"light":"day"}` when the viewer first needs its config, provided no object was already saved.
The old key is then removed.
The viewer can start or end cooking and set lamp levels. Each accepted body goes to flatd unchanged. Level commands
from the viewer use a 45-second confirmation timeout. While a level change is pending in Arestia, another level
request from the page gets the same `refused` result as a flatd 409.
Known limit (review of PR14): a lamp's Off tapped during a level change waits in the app until the change is done (up to
45 s). Locking the phone in that time can delay it to the next time the app is open, or lose it; the lamp then stays on.
When the visible viewer reports the Evening look, the app uses light status-bar text until the look ends or the
viewer is hidden.
The real phone viewer was checked in the
WKWebView on the simulator through the fake (`--viewer`, `--devices`, local files only): WebGL2 works, a blind tapped
in 3D moved through the app. Accent: hearth ember (`AppAccent.arestia`), the
mark real fire (owner, 2026-11-20: "lets go real fire"; busts were rejected): the icon an opaque flame on black,
the `Mark` image with a light-appearance variant (`mark-light.png`: the same flame with a gold core and an orange
fringe, which the plain one turned pink on the light wall). **The fake flatd** for the simulator:
`python3 scripts/fake-flatd.py` (HTTPS on port 8790 with its own identity in `build/fake-flatd/`, pairing code printed, also alone with `--pairing`; `--new-identity` = flatd lost its key; Bonjour "flatd (fake)", made-up Fan 1/2, Desk lamp, Blind 1/2, `--extra`
Plug 1, renaming as flatd 1.3 does (`--no-rename`: a flatd before it, PATCH answers 405), a stand-in `/viewer` that speaks the bridge, test hooks under `/fake/`; `--viewer <file>` and `--devices
<file>` serve a local page and its device ids instead, never committed). Its stand-in page shows the preferences
returned in `config` and can send a changed object. Simulator runs use this fake service. Its key has letters
and digits only: AXe types through the simulator's German keyboard, where "y", "z" and "-"
land elsewhere. Test hooks: `curl -k https://127.0.0.1:8790/fake/…`. DEBUG launch arguments: `-flatdPairing '<the pairing code>'` (pair without the screen; AXe
cannot tap the connect screen's system paste button), `-connectCode '<the pairing code>'` (the connect sheet with that code, as scanned: another flat's is refused, Forget first), `-forgetFlatd`, `-tab home|flat`, `-openSheet settings|connect`,
`-scrollToEnd`, `-scrollTo lights|blinds`, `-renameDevice <id>` (its name's field open; `-renameText <text>`), `-probeViewer` (logs WebGL2, frames and the page's text every 5 s,
category `viewer`). Screenshots: `axe screenshot` (`xcrun simctl io … screenshot` caught the launch screen at times). Tests: `ArestiaTests` (contract, client, actions, store, words,
bridge; a fake transport and event stream; `TrustTests`: the pin against made-up certificates, the pairing code,
rediscovery past a server without flatd's key; `OneFlatTests`: one flat per install, Forget ending every piece of the old
flat's work, another flat's code refused, a fresh code of the same flat, the page's handover, one scene;
`ReviewRound5Tests`: Keychain hiccups, the 3D tab's loading, Reconnecting, a released blind, Cooking's failures, a gone
blind; and `LiveFlatdTests`, the pinned URLSession and WebSocket over real TLS against a fake flatd that
`scripts/test-unit.sh Arestia` starts for the run, on loopback and a free port, locally and on GitHub alike).

### One flat per install

**One flat per install** (2026-11-20, `docs/ARESTIA-APP.md`): `FlatSession` holds the store for the saved pairing;
Settings → Forget this flat retires it and builds a new one; a store never changes flat. **`scripts/strings.py fill` writes a key's German into every catalog
that has it** (an "Up" meant for blinds overwrote Aresus's uptime "Laufzeit" once): give it only new keys, and read
`git diff` of the other apps' catalogs after it.

### Renaming and Lighting

**Renaming and Lighting** (2026-11-20, after build 2; `docs/ARESTIA-APP.md` → "After build 2"): a device's name lives in
flatd (contract v1.3, `PATCH /api/devices/{id}`, the `device` event, `default_label`), so every client shows one
name; on Home a long press on a device's row offers Rename (the name becomes a field where it stands, Cancel beside
it, Return or a scroll saves an edited name, an untouched field sends nothing, empty = flatd's name) and Original
name (`Screens/DeviceNameViews.swift`, `FlatStore.rename`, shown muted until flatd confirmed it, Rename again only
once flatd answered; a flatd before 1.3 gets a calm line). The names kept for Shortcuts and the controls are one
file in the App Group (`DeviceNameFile`, never `UserDefaults`: its values reach the other process late), read and
replaced under the lock the app and the extension share: a snapshot replaces the list, a confirmed rename changes its
device alone (`rememberName`), a list a request read is kept only if nothing was kept since it began
(`remember(_:for:readSince:)`), and every consumer shows the name kept (`FlatActions.read`; `NameFileTests`). Lights have their own
section, Lighting / Licht, after Fans; the Automations card is gone (owner: "I dont think we need them").

### Lamp levels and Toggle cooking

Lights that advertise the level control and at least two levels (flatd v1.6) show a picker in the service's stepping
order, using the same segmented control as the fan timers. The row disables both controls while flatd confirms a
change. The level command waits up to 40 seconds. If flatd cannot reach the target (502), Home shows the error and
always reads the device once, applying the read unless the state shown is newer by flatd's `updated_at`. Known limit
(lead's call, 2026-11-26): a stream snapshot taken during the run but delivered after that read still replaces it,
until the next update; the stream deliberately applies states without an `updated_at` check, so a flatd whose clock
started wrong can't freeze the app. The Toggle cooking shortcut reads the cooking
mode and sends the opposite state to the same paired service. Its dialog reports the confirmed state and any devices
that did not follow.

### Dimmers and motion lights (B379c)

Home uses flatd 1.8's brightness control for dimmers and keeps the level picker for stepped lamps. It sends a
brightness command when the slider is released. Linked motion lights open a schedule editor for daily, split
weekday/weekend, or per-day plans. The editor sends the whole schedule with the revision it opened, shows flatd's
validation problems beside the draft, and reloads after a revision conflict. Schedules with an unfamiliar mode or
plan key are read-only. The sensor card reads battery, light level, last seen and signal from flatd and warns under
20 percent battery. The fake flatd supplies a corridor dimmer and motion light for simulator work.

The look (B379d): the dimmable row is a switch row (name, status in the ember while on, power button); while on, the
slider in the ember between round 44 pt − and + buttons, the percent in JetBrains Mono; a quiet Motion well at the
bottom says what the motion light does now ("Night until 06:00", "Off until 17:00", "Off") and pushes the Motion
screen. That screen has the app's header with a back arrow (the system's back swipe stays, `backSwipe()`) and glass
cards under small-capitals headings: the switch; Now (the phase in big type, its times, brightness and stay-on, who
holds the light); Schedule (the mode as a menu, the day as segments, the 24-hour bar, the phase rows, Add phase);
Sensor (readings with symbols; offline shows only the last seen time and the battery marked "Last known"). The bar
marks 0, 6, 12, 18, 24; a phase crossing midnight runs to 24. A bar's morning belongs to the previous day's crossing
phases, as a phase belongs to the day it starts on (B379d2): every day, the plan's own; each day, the day before's
(Monday's bar starts with Sunday's night, and a tap there opens Sunday's phase); weekdays & weekend has none, as its
bars follow different days. The morning part is dashed and fainter; where a night's morning is not on its own bar,
"→ 06:00" under the bar's end says where it ends. Each segment takes taps over 44 pt where there is room, split at the
midpoint between neighbours (`PhaseBarLayout`); short phases side by side open from their rows. VoiceOver reads the
bar as one summary. Now is marked on today's bar, and the screen opens on today's plan; day and minute come from one
clock tick, so at 00:00 the mark moves to the new day by itself (a night that started yesterday runs in the morning
part). Home's Motion link and the Now card say "until 17:00" only when a phase with motion starts then. The phase
sheet: flatd's problems above the fields (at accessibility sizes the title heads them, where it wraps), the
name, From and To wheels side by side (stacked at accessibility sizes), the switches, the same slider, the stay-on
capsules with the note, Show on the wall as an outlined button (disabled with its reason while the light is on),
Delete at the bottom. The mode change asks in an alert whose Save is a plain button in ink. Warnings and problems use
`StatusTone.issueColor` (`WarningLine`), not `FormProblem`'s ink, which is too close to the ember. DEBUG launch
arguments with `-openMotion <id>`: `-openPhase <plan>:<index>`, `-changeMode <mode>` (the confirmation), `-showPlan
<plan>`, `-scrollToEnd` (the sensor card).

### Climate and doors (B421)

flatd 1.9's climate devices (`ht` temperature and humidity sensors, `trv` radiator thermostats, `contact` door and
window contacts) read through accessors in `ArestiaShared/FlatdClimate.swift` over the state the app already keeps
(everything the app needs is in `state` or `room`): the flat's one temperature (`FlatTemperature`, see B450c1 below),
the thermostat's − / + stepping on its `target_step_c` grid in tenths (`ThermostatTarget`), a door's `leaf` (from
`open` when the word is missing or new). The three kinds count as online only with flatd's `online: true`
(`isReportedOnline`; the switches still take a missing field as online). On Home:
**Climate**, one card with the flat's temperature big (how many places it is the mean of, how many are offline, any low
battery), which opens the **Climate screen** (each place with its temperature, humidity and when it was last seen; an
offline one muted with "Offline · last seen 18:35", never in the issue colour; the movable sensor with its room and a
Room menu of its `room_choices`, sent as `PATCH {"room": …}`), then each radiator thermostat (its status, the target big,
− / + and a target slider, the temperature at the radiator). − / + send once the taps stop (0.9 s), the slider
when let go, through the device POST path (`FlatdClient.setTarget`, 20 s for the gateway); the target is in the ember
while it is on its way: "Sending 22.0 °C…" until flatd answered, "Setting to 22.0 °C…" while `pending_target_c` is set,
then the confirmed target. A 504 there means flatd sent nothing, so the line says that instead of "didn't confirm".
Offline, the row shows only the target flatd confirmed (`target_c`), never a draft or a request on its way, and a draft
not sent yet is dropped. Leaving Home sends what − / + chose but not a slider still under the finger; what is sent is
compared with the thermostat as it is then (someone else may have set that target meanwhile). When flatd gives up on a
target (`pending_target_c` back to null without `target_c` reaching it, after a 200), the row says so in the issue colour
("Didn't take 24.0 °C · still 19.0 °C") until the next change of the target (`FlatStore.targetNotTaken`). Only for the
newest target this phone asked for (`targetAsked`): not for a target set elsewhere, not for a pending target flatd
clears because this phone's replacement couldn't reach the gateway (504), and not for a status read older by
`updated_at` than the state shown (one that crossed the command's answer). A snapshot keeps or clears it but never finds
one, since a pending target gone across a reconnect may be flatd's restart. Known limit (accepted): a target queued
behind this phone's earlier command is checked against the state when queued, not again when sent, so another client
setting the same value meanwhile makes one extra POST that restarts flatd's confirmation.
The Climate screen shows how fresh it is as Home does (`LinkHeading`, `LastSeenLine`): not live, the readings are
quieter, and dimmed while flatd can't be reached. Names wrap at any text size; a door's state goes under its name at
the accessibility sizes.
**Doors**: each online contact reads Closed, Tilted or Open (open in the ember). An offline contact has a muted sensor symbol, the word Offline and its last seen time. A battery shows
only below 20 %. The kinds stay out of More. The pinned readings client can fetch measured samples, time buckets
and sensor placements for future charts. The fake flatd has five sensors (one offline, one with a low battery, one movable),
a thermostat (a target pending for `--trv-confirm` seconds; `/fake/pending`, `/fake/fail` for a 504 that also clears a
pending target, `/fake/ignore` for a target flatd gives up on) and two doors
(`/fake/door`). DEBUG launch arguments: `-openClimate`, `-scrollTo climate|doors`.

Home shows temperature and flatd's chosen tiles first, then active Cooking, Fans, Lighting, Blinds, Climate, Doors and More. Home hides untiled actions when flatd supplies tile fields (owner, 2026-12-09).

### Flat temperature and target slider (B450c1)

With flatd API v1.14, the flat temperature averages `temp_c` from online temperature and humidity sensors with
`counts_for_flat: true`. Each sensor without that flag falls back to `movable: false`. The mean rounds to 0.1 °C,
with ties away from zero. The flat has no reading when no sensor contributes. The Climate screen names the room
when all contributing readings come from the same known room and gives the number of places otherwise. Places
includes every sensor, grouped by the first available `room_choices` order, then by config order for rooms
outside that list. A movable sensor appears under its current room, or under Not placed at the end.

`ThermostatSlider` gives Off (4 °C) its own stop before the inclusive `slider_min_c`–`slider_max_c` range.
The − button at the minimum goes straight to Off and + at Off goes straight to the minimum. Targets set elsewhere
keep their numeric value with the thumb at the nearer end of the range above Off. A slider release selects a target
only when the thumb ends on a different stop from where the touch started. Older flatd
states use their existing `target_min_c`–`target_max_c` range. The accepted POST targets still run from 4 to 30 °C.

`ClimateUITests` in the `ArestiaPhoneUITests` scheme drives the room groups and slider on the simulator. Start
a fresh `scripts/fake-flatd.py` on loopback with `--no-bonjour --port 0 --trv-confirm 1 --trv-target 12.3` and pass its printed pairing
JSON through the test runner's `TEST_RUNNER_PHONE_TEST_FAKE_PAIRING` environment variable.

### The alarm (B423d, B443c)

The card on Home reads the live alarm from flatd. Plain **Turn on** uses the server's default and works with older
flatd versions that support alarms. **Turn on (away)**, **Staying home**, and **Switch to away** require flatd 1.13 or
later. The app keeps the original wording when older responses omit the mode and leaving-phase information.

The app reads the cause, unwatched contacts and trouble as device IDs or as objects that can include an ID,
a label, a reason or a timestamp. It uses the reported label when present and looks up a bare ID in the device list. An unfamiliar state shows "Alarm:
unknown". An unreadable alarm in a snapshot also shows an unknown state. An event without a readable state is
ignored. A snapshot with no alarm removes the card.

- **Turn on** at home starts the leaving phase. **Turn on (away)** on the remote route arms away immediately.
- During the leaving phase the card shows the current instruction and any time flatd supplies. **Staying home**
  arms home immediately. Without a turn-off key, **Cancel** works on the home route without Face ID because its
  request only cancels arming during the leaving phase. If the alarm has armed by the time the request arrives, the app leaves it armed, shows
  the returned state and explains that cancellation was too late.
- The armed card shows when protection started, with separate wording for home mode. **Switch to away** is
  available remotely in home mode and on both routes after an exit expiry. The home-mode coverage line describes
  contacts by role until flatd exposes their labels by role. Unwatched contacts, missing remote alerts and trouble
  still appear when flatd reports them.
- entry: the card in the issue colour, "Front door opened: turn off within 1:15" counting down to flatd's `deadline`
  each second, and the one big button **It was me: turn off**; the status line's "All quiet" is hidden then, and stays
  hidden while entry or alarm was the last state heard and the link is down;
- alarm: "ALARM 22:31: Front door" (the cause's name and time), the same button;
- an opening flatd heard of late (its radio frame came out of order, after arming; `cause.note` "late report",
  `cause.at` the time the door opened) is a real opening with its own time: "Front door opened 22:46 (reported late):
  turn off within 1:15", "ALARM 22:46: Front door (reported late)". flatd no longer alarms on a gap in a door's packets
  (owner, 2026-12-10), so the app has no words for one;
- not live (connecting, reconnecting, not reachable): "Alarm: unknown (no connection)", no buttons.

An arming refusal that names unwatched doors asks "Arm anyway?" with one line per door and why (open,
offline), the confirm a plain button in ink. The question closes by itself on any `alarm` event or snapshot, when the
link drops, and after 60 s; a refusal older than an `alarm` event that came meanwhile, or heard while not live, asks
nothing. "Arm anyway" posts arm once more without accepting: when flatd's list then lies within what the question
named (the same doors for the same reasons, or fewer), `accept_unwatched: true` follows (flatd's yes is for whatever is
unwatched, so the app checks first); anything new is asked again. Without an enrolled key, Turn off and It was me ask for fresh Face ID or the passcode on the home route.
The app checks that the alarm is still live and in the same state and start time after authentication and before
sending. The remote buttons are disabled with "Turning off works on the home Wi-Fi". Each command waits for flatd's
answer. A more recent alarm event takes precedence over that answer. The largest text
sizes drop the shield and let the buttons wrap. `NSFaceIDUsageDescription` in English and German.

#### Turn-off key (B447)

Settings → Alarm → **Turn off from anywhere** takes a setup code on the home route. The lead gives the owner the
one-time code privately at home and compares the eight-character fingerprint in Settings with the start of the key
ID in flatd's CLI. A mismatch or failed setup calls for revocation from the maintenance socket and a fresh grant.
The app uses a generic device name. The candidate P-256 key is created in the Secure Enclave in the device-only
Keychain with `WhenPasscodeSetThisDeviceOnly` and `privateKeyUsage` plus `userPresence`. It is saved before the
enrolment request, and the pinned home status can recover an interrupted enrolment by key ID. Setup can replace
an unusable leftover candidate. Settings checks for the local key before showing "On, this iPhone". Removing or
replacing the server key is managed on flatd.

The app pins the challenge's DER SPKI to the paired home identity and then verifies its P-256 signature. It compares
the challenge's state and raw microsecond start time with both the alarm tapped and the live alarm after the prompt.
Turn off and remote Cancel sign action 1 with a fresh unevaluated `LAContext` (reuse 0), sign once, and invalidate
that context under `SystemPrompt`. Cancel at home uses the state-limited command without an authentication prompt.
A route handoff can use an existing challenge once the replacement stream has delivered a live matching alarm.
Flatd checks challenge expiry against its own clock. An alarm change shows the current state and requires a new tap.
A 401 reads key status and can retry once with a new challenge and fresh authentication. Only current status
authenticated over home TLS can confirm that a local key should be removed. A remote mismatch shows
"Set up again at home" and is rechecked on the home route.

The original home command can serve as a fallback for definite key failures while flatd allows it. An unanswered
signed POST shows an uncertainty message and refreshes the alarm through the live stream.
The maintenance switch `signed_only` controls flatd's acceptance of home token disarm. Before enabling it, the
owner verifies on the TestFlight build that every signature prompts, signing right after unlock still prompts,
the passcode fallback works, and a passcode change keeps the key. A bearer holder can delay remote turn-off by
filling the challenge slots.

For simulator checks, launch the Debug app with `-fakeTurnOffSigner` and use the fake flatd with
`--turn-off-remote-port`. After the app learns the fake's remote URL at home, relaunch with `-fakeTurnOffRemote`
to select its loopback remote listener. The simulator signer uses a disposable software key and permits only loopback HTTPS.
The fake issues a test grant at `POST /fake/turn-off-grant` on its home listener. The unit test vector uses public,
deterministically generated test keys.

Known limits (full review of PR41, round 1): an `alarm` event delayed on the socket behind an HTTP answer can briefly
show the older state until the next event (flatd sends its own event for the change first, on the same ordered socket);
the entry countdown uses the iPhone's clock against flatd's `deadline`, so a skewed clock shifts it.

### Phone presence (B453)

Settings → Alarm → **Recognise this iPhone** sets up a separate presence key. The owner enters a one-time
code at home and confirms with Face ID or the passcode. Compare the eight hex digits in Settings with the
start of the enrolled ID in `flatd presence-keys`. If they disagree, remove the key on the box and check
before issuing a new code. Only `presence-remove` removes an enrolment on the box.

The app persists a P-256 candidate in its own Secure Enclave slot before the home TLS POST. The existing
key stays in use until the pinned reply or a pinned home read confirms the candidate. A lost reply can
therefore be recovered after relaunch. The pairing's Keychain record holds flatd's DER public key, checked
against the home pin, and the Bluetooth identifier for its current revision. A new address keeps the
pairing ID. Forget retires callbacks, cancels the link, clears both key slots, the record and local history,
and requests accessory removal asynchronously. Arestia keeps the IDs awaiting removal in its own defaults,
outside the pairing. Each picker session retries removal for IDs still listed by AccessorySetupKit. They
cannot be selected or connected until they disappear from that list. A refusal or a remote response
never deletes a key.

The system picker uses the service UUID alone. With several boards, keep the saved selection or ask the
owner to pair again. The owner can remove extra boards. The app never scans, advertises or requests bonding.
The app delegate recreates the central from the saved ID before waiting for AccessorySetupKit. It adopts
restored subscriptions and pending connects, holding early notifications until the link is ready.
A fresh connection subscribes to the result first. A signed
97-byte challenge from flatd permits one 73-byte response. The key works after the first unlock, including
while locked, and cannot turn the alarm off. There is no background HTTP for presence.

Home reads this key's state over pinned home TLS. Away or after a failed read it shows the local link and
the time of the last verification. Three consecutive unverified attempts, a bad signature result or an
unknown key stop reconnects. The failure count survives relaunch and resets on verification or a restart
of a stopped link. Only a 201 from this phone starts the minute when an unknown key counts as a failed
attempt. Recovering a key by reading the registry gives it no grace period. Each unknown-key stop gets
one foreground home check as soon as setup finishes, even if cancelled. Only that answer can restart
the link for a listed key. Reopening the app, setup and cycling Bluetooth can also restart the link.
The `presence` log category records timing, write limits and stop reasons without payloads.

**Limits.** This trial only records. A phone left at home and a radio relay can look like the owner's
presence. Copying the board address can stop the link until the app opens again. Replaying a genuine
challenge produces a response for a nonce flatd has spent. No state changes the alarm or delays alerts.
There is no enrolment report yet. Add one before presence affects the alarm or skips Face ID.

- If the iPhone rejects discovery by service UUID alone, the picker finds no board and setup cannot
  finish. Test this on day 1 and add the second discriminator Apple requires if the picker rejects it.
- Core Bluetooth callbacks carry no attempt number. The adapter tags them with the current attempt.
  If a late GATT result from an old connection reaches a reused characteristic while a new response is
  outstanding, it could set the local verified time. That time is for display only.
- If the app enters the background just after admitting a foreground request, that request may still
  go out, including an enrolment POST. No new presence requests are admitted in the background.

**Day 1 on a phone.** After verifying the fingerprint, pair via the picker, check for no broad Bluetooth
prompt and confirm `here` on the home route. Check the advertised service and MTU against the board trace.
Test overnight locked, going out of range and returning, toggling Bluetooth in Control Center, swiping away,
restarting before and after the first unlock, a TestFlight update, Low Power Mode and Wi-Fi off. Use the
trial log to measure board `CONN` to verified result on a cold locked relaunch, recording the toggle,
swipe-away and update separately, including any missed relaunch or 10-second deadline. Check removal in
iOS Settings and Forget. [TN3115](https://developer.apple.com/documentation/technotes/tn3115-bluetooth-state-restoration-app-relaunch-rules)
requires a pending operation and its corresponding event. The iOS 26 AccessorySetupKit rule covers the
Control Center toggle. The table still says no for force quit and the note has led to conflicting reports.
TestFlight updates are undocumented.

**Simulator.** Use the loopback fake with `--host 127.0.0.1 --no-bonjour`. The fake home listener provides
`POST /fake/presence-grant` and `POST /fake/presence?state=here` (also `not%20here`, `unknown`, `missing`,
optional `id`). Debug simulator launches with `-fakePresenceLink live` use a software key. For screenshots
use `-fakePresenceLink` with `setup`, `remote`, `pair`, `on`, `missing`, `empty` or `error` in Settings and
`here`, `away`, `unknown`, `missing`, `verified`, `connecting`, `off`, `stopped`, `unknownKey`, `badSignature`,
`locked` or `unauthorized` on Home.

### Remote enrollment and controls (B357, P7a)

A live home snapshot queues `GET /api/remote` with the stream's pairing identity, even if the store's
Keychain read fails. The enrollment worker checks the current pairing before asking flatd 1.7. It saves
the validated listener URL, pin and enrollment generation against the pairing revision read before asking.
When only remote enrollment changed since the stream opened, the worker still uses the stream's live
home address.
A validated change gets its lock-budgeted commit attempt before any new pairing read. It stays pending
through lock contention until it commits or the pairing changes. A revision change triggers a fresh lookup.
Transient pairing read failures and expiry before dispatch retry with a pause in the same worker. The stream applies events
while enrollment and name-cache writes wait for the lock in the background. Two nulls clear enrollment
and a 404 leaves it as it was. Re-enrolling after a clearance creates a fresh generation even for the same
listener. B359 extends route selection to the app's screens and event stream.

A pending enrollment change lives only in the app process. If the process ends before the write, the next
home snapshot refreshes the cache. Enrollment stores public facts about the listener, its URL and public-key
pin. Stale enrollment can cost remote reachability. Withdrawal shuts off both the listener and its server
route. If a remote private key may have been disclosed, the server invalidates the old token before changing
the key and listener label (design 340, sections 3 and 7.1).

Renewing with a new token clears the old remote enrollment before the app learns the new listener at home.
Once the renewal write is admitted, the caller waits for the Keychain result through expiry or cancellation.
On success the current session restarts the stream for that pairing and reloads the controls, even after a
root rebuild.

Shortcuts, Siri and Control Center can select the saved home address, a Bonjour candidate, or the enrolled
remote listener. Only token-free health probes race. Each route uses its own pinned identity. An intent
has 15 s from entry, including cold connection setup and route choice. With Wi-Fi, wired Ethernet or an
unknown path, choice has up to 5 s and the remote probe gets up to 4 s within it. On a known path with
neither Wi-Fi nor wired Ethernet, only the remote probe runs and it gets the full choice of up to 7 s (B363).
Both choices end by the intent's deadline. A write needs 3 s left to start. An expired
in-flight write may have taken effect and is never replayed. For an action with a deadline, a started
write without an HTTP reply reports that same uncertainty after a timeout or a dropped connection.
A completed pairing read that finds the flat gone overrides the result. A stalled read or optional
name, address or trouble cache leaves a started write's result intact. Caller cancellation takes precedence.
The intent schedules the control reload in the background and checks cancellation before returning.
A fan batch reports when only some fans confirmed, with an unlock instruction if the marker refused one.
An unanswered POST takes precedence. Store commands retain their existing transport error mapping.

HTTPS and WebSocket tasks are prepared while suspended. The paired client supplies the stream's request,
pin and gate. The dispatch gate takes the lock shared with
Forget, checks the saved pairing and token, and on the remote route also checks the URL, pin and
enrollment generation. The marker read is the final blocking call. A remote task must resume within
1 s of the start of that read. Admission commits the request's resume against the same attempt
that handles expiry and cancellation. A stalled system call can hold the lock while its caller leaves
at the cap. A failed attempt requests cancellation of the prepared task before returning and schedules
transport cleanup in the background. A worker returning from a stall cannot
resume an ended attempt. A marker read that stalls for 1 s denies remote admission while the worker
still holds the lock. A home retry can probe while it waits for the worker to release the lock.

The app creates the shared Keychain marker in the background on activation with
`WhenPasscodeSetThisDeviceOnly`. The control extension reads it. Before any write has started, a
remote lock refusal gets one home-only choice within the original deadline. If home answers, the
action runs there. A marker lookup that times out during choice also withholds remote. Arestia
consults LocalAuthentication only when it will show the unlock error. Home dispatch works after
first unlock. Forget has one deadline of up to 10 s for queueing, acquiring the lock and admitting
deletion. Once deletion starts, the worker finishes and the session reports its outcome even if the
caller cancels or its deadline passes.
After successful deletion the current session retires the store, clears the viewer cache and reloads
controls, even after a root rebuild.
If the lock stays busy, Settings shows the existing failure message and the owner can retry.

The app and control extension read their ATS zone from `$ARESTIA_REMOTE_ZONE_FILE`, or
`~/.config/arestia/remote-zone` when the variable is unset. Use one lowercase DNS name with at least two
labels. Debug defaults to `home.example.net` when the file is missing. Release requires the file and the
release audit requires a zone different from the Debug default. The build rejects malformed values and
requires a regular file. Each target's sandboxed ATS phase declares its source plist, generator and resolved
zone path as inputs. The phase runs on every build, so the generator can handle a missing input. The
generated plist goes through Xcode's processing and signing. HTTPS and pin checks apply to each connection.

Debug `-deadFlatdHome` replaces the saved home address with a test address. To exercise rediscovery in a
control, launch before advertising the replacement home listener. The unified-log category `route` records
the route, method, path and remaining action budget at dispatch. Gate builds use a 600 s action budget to
preserve the 120 s request measurements and probe a home-only timing pairing over cellular as well.

The fake flatd can serve remote enrollment with `--remote-url` and `--remote-pin`. The unit runner starts
two loopback listeners with separate identity folders and checks their arrivals logs for failed TLS handshakes
and zero HTTP requests when a route is offered the other route's key.

**Known limits** (owner's decision 2026-11-28: merge once a review finds no security issue, write down the rest; the
deciding review found none). Each costs reachability or responsiveness, never the token:
- A pending enrollment change lives only in the app process; if the process ends before the write, the next home
  snapshot refreshes it.
- If the home connection drops an enrollment reply, remote control may stay unavailable until the next home snapshot.
- A stall while iOS starts a health probe can delay the route choice and leave too little time to send the action
  (the action then ends without sending; probes carry no token).
- The length of the window when the marker is still readable after locking and the effect of removing the
  passcode still need phone tests.

### App route switching (B359, P7b)

`FlatStore` chooses a pinned home or remote client through the same selector as intents and controls, with an
eight-second choice cap. The remote probe gets the full choice on a known path without Wi-Fi or wired Ethernet
(B363). With a possible home route, the remote probe gets up to 4 s. Gaining or losing Wi-Fi cancels the current
stream and starts a fresh choice immediately.
While the remote stream is live on Wi-Fi, the store probes home on a fixed 60-second cadence and switches back when home
answers.
Only the loop that published the live address and route can clear them.

A dropped healthy stream triggers one immediate choice. The stream must deliver a snapshot and either stay open for
10 seconds or complete a ping/pong exchange to reset backoff. If the first attempt at cold start opens a stream that
ends before its snapshot, the store also retries immediately. Further failures use the normal backoff, capped at
30 seconds. The Home and Settings status changes to **Not reachable** on the first unreachable choice, with the last
snapshot still on Home. The WebSocket schedules pings on a fixed grid: every 10 seconds with a five-second pong timeout
away, or every 20 seconds with an eight-second timeout at home in normal builds.
Home and 3D commands use the live route or choose before dispatch. A marker refusal before a command starts a write
gives it one home-only choice. A route change never resends an in-flight command.
The store reloads each control kind whose displayed state changes, at most once every five seconds per kind, with a
trailing reload for updates during the interval. Pairing changes can refresh every kind.
The B357 dispatch gate still checks the saved pairing and the remote unlock marker before each authenticated request
starts, including the event stream and the page.

The 3D tab hands a valid cached page to WebKit before selecting a route for the ETag check. With an empty cache it
can fetch `/viewer` over the remote route. **Settings → Flat service** shows whether away access is enrolled and
the current stream's route, and labels the pin from the pairing code **Home identity**. Two nulls from the home
enrollment response clear **Ready**. If the Keychain cannot be read, Settings keeps the last enrollment status it
learned, including the saved enrollment at launch, or shows **Unknown** if it has no reading yet.

**Known limits** (owner's decision 2026-11-28, applied to P7b; its deciding review found no security or
correctness issue):
- Scene replies report failures without returning device states. If the stream misses a scene's effects, the next
  snapshot supplies them for Home, the viewer and control reloads.
- If iOS services every control reload for several changed control kinds and many configured Blind controls at once,
  a burst can exceed the modelled normal session's request count (normal use stays under 30 HTTP requests in 10 s).
- Real request counts still need a phone test.

### P7 phone measurements

Measured 2026-11-28 and 2026-11-29 on the owner's iPhone, on mobile data unless noted.

- With a dead saved home address and the replacement advertised over Bonjour, 10 of 10 controls reached home.
- The relayed home listener received zero requests with the token. The test ran on the home Wi-Fi with the
  home listener off. The design's case on a Wi-Fi network that isn't home remains untested.
- With the test server delaying health by 3.5 s and the device read by 5.5 s, 10 of 10 Fans control runs
  succeeded. The POST started about 9.3 s into the action.
- With the POST left unanswered, exactly one POST arrived per run. The action ended at its deadline.
  Shortcuts showed "didn't answer in time, may still have done it" after about 16 s in two timed runs.
  Control Center showed no text. iOS shows a control's error in Shortcuts and Siri.
- On a locked phone, iOS asked for the passcode before a control or Shortcut ran, at home and away
  (design 340, section 7.4, decision B). No request was sent. A state read with the key arrived when
  Control Center opened a few seconds after locking, while the Keychain was still readable.
- With the route turned off on the server, the Shortcut failed immediately and no request arrived.
- With the test server and tunnel frozen to simulate the box losing power, the store showed "Not reachable"
  after 7 to 11 s in two stopwatch runs. It went live 30.7 s, 29.9 s and 6.2 s after service returned.
  Recovery depends on the store's retry cycle of about 30 s and the tunnel's 5 s reconnect.
- Before B363, seven slow or near-cap Shortcut runs failed with nothing sent. The phone's route log showed
  the remote health check still in flight when each action ended at 4.0 s.
- Removing the passcode needs a spare iPhone. The after-locking window still needs measurements at
  different delays.

### Build 10 uploaded 2026-12-11 18:51

**Build 10 uploaded 2026-12-11 18:51** from `14cff8e` (PR #54, brief 447c with its fix round; the owner's OK in the
session, board T1181). It adds the Face ID turn-off key ("Turn-off key (B447)" above): Settings → Alarm → **Turn off
from anywhere** takes a one-time setup code at home, and from then on Turn off and remote Cancel sign with a fresh Face ID
or passcode prompt on either route. Before the upload: GitHub's checks on PR54 (the Aresium unit run failed once on a
timing test, `CoverSheetTests`, and passed on rerun; Arestia passed), the setup screenshots checked by the lead, and the
release resource audit on the archive passed. The box runs flatd `95e265d` and the remote proxy rules from it since
2026-12-11 12:57. Tested on the iPhone simulator against the fake flatd, then on the owner's iPhone the same evening
(19:39–19:44, at home with the lead): setup with a one-time code, the fingerprint matched flatd's key id, two
turn-offs in a row each asked Face ID, a turn-off right after unlocking still asked, the passcode fallback worked,
the key kept working after a passcode change, and a turn-off over the remote route (Wi-Fi off) arrived signed. flatd
logged every one as `source: key`. `signed_only` on since 19:44:51; a token turn-off on the home network now gets 403.
Known limits are in PR #54's comment.

### Build 9 uploaded 2026-12-11 00:30

**Build 9 uploaded 2026-12-11 00:30** from `03d4a07` (PR #50, brief 443c with its fix rounds; the owner's OK, board
T1133). It shows flatd 1.13's alarm modes: one **Turn on** (from away: **Turn on (away)**), the leaving phase with
**Staying home** and Cancel ("Home mode at {time} if it stays shut"), armed away, **home mode** (front door watched,
other alarm doors only logged; after the exit time ran out "the front door didn't open" with **Switch to away**), and
door rows that read **Offline** with their last-seen time. "Arm now" is gone. Before the upload: GitHub's 14 checks on
PR50's last commit, 112 screenshots checked by the lead (both languages, light and dark, the largest text size for
leaving and home mode), and the release resource audit on the archive passed. Tested on the iPhone simulator against
the fake flatd; the box runs flatd `14f4e4a` and Aresus `2c7124c` since 2026-12-10 22:54. Not yet used on the owner's
iPhone. Known limits are in PR #50's comment. Follow-ups: home mode names the doors only once flatd says which doors
have which role (`AlarmWords.modeDetails` TODO); the German home-mode line is narrow beside Ausschalten on the home
route; the 3D page's bottom inset is counted twice (board T1135).

### Build 8 uploaded 2026-12-10 15:27

**Build 8 uploaded 2026-12-10 15:27** from `e3d499a` (PRs #40 and #41: the climate screens of brief 421 and the alarm card
of brief 423d, with their fix rounds). It shows flatd 1.12: the alarm card on Home (arm, the exit countdown, an entry or
alarm with its cause, "reported late" openings, turning off with Face ID, only on the home network), the BLU temperature
and radiator screens, door contacts, and the Home tiles (Cooking, Lamp) from flatd's tile order. Before the upload: GitHub's
checks on PR41's last commit and the release resource audit passed. Tested on the iPhone simulator; not yet used on the
owner's iPhone against the real box. The known limits are in the comments of PRs #40 and #41.

### Build 7 uploaded 2026-12-05 02:52

**Build 7 uploaded 2026-12-05 02:52** from `cefe879` (PRs #20 and #21, briefs 379c and 379d with their fix rounds). It shows
flatd 1.8's hall corner light: Home has a row for a dimmable light with a brightness slider and a link to its Motion screen.
The Motion screen holds the "motion turns the light on" switch and what applies now. It also has the schedule's phases on a
24-hour bar and the sensor's readings. A phase sets times, brightness, how long the light stays on, and "only when dark".
Tested on the iPhone simulator against the fake flatd; not yet used on the owner's iPhone against the real box. The known
limits are in PR #21's description. The upload waited until the Mac's screen was unlocked (02:50), so Xcode kept its Apple account.

### Build 6 uploaded 2026-12-04 12:41

**Build 6 uploaded 2026-12-04 12:41** from `73df286` (app code as reviewed in `8f07810`; only a test file changed since). It keeps
the 3D view's choices (light, desk) and returns them as `config.prefs`, and the square lamp's levels from the 3D view get enough
time to answer. The always-day switch left Settings, because it is in the 3D view now. Tested on the iPhone simulator against the
fake flatd; not yet used on the owner's iPhone. A first try at 04:19 failed: the Mac's screen was locked, and with it the
Keychain, so Xcode lost its Apple account.

### Build 5 uploaded 2026-12-03 19:40

**Build 5 uploaded 2026-12-03 19:40** (commit `7ba7d31`: remote access away from home, Settings' "Away from home" and
"Current route" rows; Release resource audit passed). The same code as the Debug build checked on the owner's iPhone that
evening: the live stream held 7½ min on mobile data, both off switches (server front, box) closed it and the app came
back on its own, and after a token rotation the old key got 401 and the re-paired phone worked at home and away. Build 4
predates remote access: TestFlight's "Install" on build 4 had replaced the Debug build the night before.

### Build 4 uploaded 2026-11-26 23:56

**Build 4 uploaded 2026-11-26 23:56** (lamp levels and Toggle cooking for flatd 1.6; the offline text names the flat
service, not the Mac, since flatd runs on its own always-on box; 239 tests, Release resource audit passed).

### Build 3 uploaded 2026-11-20 17:15

**Build 3 uploaded 2026-11-20 17:15** (renaming in flatd 1.3, Lighting, no Automations card, 3D walk mode, the page kept
on the phone; PRs #2 and #3). **Build 2 uploaded 2026-11-20** (internal group "Arestia"). Build 1 was refused by Apple (ITMS-90626, Invalid Siri
Support): App Intent titles, descriptions and phrases may not name Apple products ("Mac", "iPhone", "Siri" …);
in-app texts may.
