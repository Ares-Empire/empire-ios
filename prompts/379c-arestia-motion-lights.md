# 379c: Arestia: dimmable lights and motion lights (data, flows, screen structure)

Status: merged (2026-12-04; review NOT SAFE, fixed in 379c2, fix check SAFE)
Branch: `codex/379c-motion-lights` · Worktree: `../empire-ios-379c-motion-lights` · Model: `gpt-6.2-sol`, effort `high`
(an app change against a written contract: data, client, store, pure functions and tests; the look follows in 379d by
Claude)

## Goal

The owner's flat service (flatd 1.8) now has dimmable lights and **motion lights**: a motion sensor switches a dimmer
on during **phases** (named time spans with a brightness and a stay-on time), on a schedule that is the same every day,
split into weekdays and weekend, or set per day. After this brief, Arestia can:
- switch and dim such a light on Home;
- show whether motion or the owner switched it on;
- edit the schedule on a new Motion screen.

This brief builds the data, client, store, flows and the screens' **structure** with existing components. Claude
restyles the screens afterwards (379d); don't spend effort on the look.

## Read first

- `AGENTS.md` and `CLAUDE.md` (always); `docs/apps/Arestia.md`, then `docs/ARESTIA-APP.md`
- `Arestia/ArestiaShared/FlatdModels.swift`: `DeviceState`, `Device`, `FlatEvent`, lenient decoding
- `Arestia/ArestiaShared/FlatdClient.swift`: commands, status codes, `rename` as a PATCH example
- `Arestia/Arestia/Model/FlatStore.swift`: the snapshot and events, `setFan`, `setLevel`, `isWorking`, `rename`
- `Arestia/Arestia/Screens/HomeScreen.swift`: `SwitchCard`, `SwitchRow`, `levelPicker` (built in brief 341)
- `Arestia/Arestia/Model/FlatWords.swift` and its tests: where pure wording lives
- `scripts/fake-flatd.py`: the simulator's made-up flat service
- Tests: `LampLevelTests`, `StoreTests`, `ClientTests`, `TestSupport`

## Build

1. **Models** (`FlatdModels.swift`, read leniently as everything there):
   - `DeviceState` gains `brightness: Int?`, `offAt: Date?` and `fade` (on, brightness, ends at).
   - `Device` gains `isDimmable` (its `controls` contain `"brightness"`).
   - New `MotionLight` with its `Schedule`, `Phase`, `now` and `heldBy`. A schedule whose `mode` or plan keys the app
     doesn't know is kept as it is and shown **read-only**; the app never sends it back. An unknown `held_by` is
     read as unknown.
   - `FlatEvent` gains `.motionLight(MotionLight, source:)`.
   - The snapshot gains `motionLights: [MotionLight]?`. Absent (an older flatd) means none, not an error.
2. **Client** (`FlatdClient.swift`):
   - `motionLights()` sends `GET /api/motion-lights`; a 404 means flatd has none, not an error.
   - `updateMotionLight(id, patch)` sends `PATCH /api/motion-lights/{id}` and answers with one of:
     - `.saved(MotionLight)`;
     - `.problems([Problem])` on a 400 carrying `problems`;
     - `.changedElsewhere(MotionLight)` on a 409;
     - or throws as other calls do.
   - Light commands use the existing command call with the bodies below.
3. **Store** (`FlatStore.swift`):
   - `motionLights`, filled from the snapshot and the events, plus `motionLight(forLight:)`: the motion light whose
     `light` is that device.
   - Light actions:
     - `setLight(id, on:)` sends `{"on": bool, "fade_s": 1}`;
     - `setBrightness(id, percent)` sends `{"on": true, "brightness": n, "fade_s": 0.5}`, once, when the slider is
       released;
     - `previewBrightness(id, percent)` sends `{"on": true, "brightness": n, "fade_s": 0.5, "for_s": 20}`.
   - Settings actions:
     - `setMotionEnabled(id, Bool)`;
     - `saveSchedule(id, schedule, revision)`, which gives the sheet `.saved`, `.problems`, `.changedElsewhere`
       (the store takes the current `MotionLight`) or `.failed`.
   - Each action uses the store's existing working flags, so its control is disabled while it runs. A failure shows
     the way other commands show theirs.
4. **Pure functions with tests** (in `FlatWords`, or a new `MotionWords` beside it; each takes
   `language: AppLanguage = .current`):
   - **Mode conversions**, all six (Settled below), each returning the new schedule plus the days whose own phases
     would be dropped (for the confirmation).
   - **Problem sentences:** each problem kind as a sentence in the app's words, naming the phase and, for `overlap`,
     the other phase and its day ("Overlaps Night (Sunday)").
   - **The light row's status line:**
     - "On · motion" (`held_by` motion);
     - "On · until you switch it off" (`held_by` manual);
     - "On" (`held_by` null);
     - "Off · motion until 21:00" (in a phase with motion on);
     - "Off · motion from 17:00" (between phases);
     - "Off · motion off" (`enabled` false).
   - **The Motion screen's "Now" line,** with the phase's name, times, brightness and stay-on, or "Between phases:
     motion does nothing until 17:00".
   - **The brightness slider's mapping:** position 0…1 ↔ 1…100 %. The bottom third covers 1–10 %, because night
     levels sit there. It round-trips every whole percent.
   - **Stay-on choices:** 0, 15, 30, 60, 120, 300, 600 s. A stored value outside the list is shown as it is.
   - **The 24-hour bar's segments** for a plan's own phases. A phase crossing midnight is drawn to the end of the bar,
     with its end time as a label.
   - `off_at` is shown only when under 12 h away.
5. **Screens** (structure only, standard components):
   - **Home → Lighting:** a dimmable light gets a `DimmableRow`:
     - the name (renamable as now), the status line and the power button;
     - while on, a brightness slider with − and + buttons for one step;
     - a "Motion" row with a chevron when a motion light links the light. It pushes the Motion screen.

     Lights with levels keep `SwitchRow`.
   - **`MotionScreen`**, in this order:
     1. "Motion turns the light on" (`enabled`);
     2. the Now card, with who holds the light;
     3. the mode picker (Every day / Weekdays & weekend / Each day);
     4. for the last two, a day picker (Weekdays | Weekend, or Mon–Sun);
     5. the 24-hour bar, the phase rows and "Add phase";
     6. a sensor card from the sensor's existing state: battery, light level, last seen, signal. Under 20 % battery
        it adds a warning line.
   - **`PhaseSheet`:**
     - fields: name, from and to (time wheels), "Motion turns the light on", brightness (the same slider), stays on
       after motion ends (the choices, with the note "The sensor already waits 1 minute"), "Only when dark";
     - **Show on the wall**, enabled only while the light is off;
     - Delete (with a confirmation) and Save.
     - Save sends the whole schedule with the revision the screen read. A `.problems` answer shows the sentences on
       the sheet and keeps it open. A `.changedElsewhere` answer reloads and says "Changed elsewhere".
   - **Changing the mode** shows the converted schedule and a confirmation naming the dropped days. Nothing is saved
     before the confirmation.
   - **DEBUG launch arguments** for screenshots, like the existing ones: `-openMotion <id>` and
     `-openPhase <plan>:<index>`.
6. **Fake flatd** (`scripts/fake-flatd.py`), made-up names only:
   - a dimmable "Corridor light" (`light:corridor`): on/off, brightness, `for_s`, `off_at` and `fade`, shaped like
     the contract;
   - a "Corridor motion" sensor (`motion:corridor`);
   - a motion light `corridor` with a two-phase seed;
   - `GET`/`PATCH /api/motion-lights`, with flatd's validation, revision and 409, the snapshot key and
     `motion_light` events;
   - test hooks `/fake/motion?on=1|0`, which start or end a run (the light on at the phase's brightness, `held_by`
     motion);
   - a simple `now` (no DST precision needed).
7. **Strings:** English in the code, German in the catalogs (`scripts/strings.py sync`, `fill`, `check` with 0
   problems). Plain, short German with "du".

## Settled: do not re-open

- **flatd is the only one that validates a schedule.** The sheet only keeps times in `HH:MM` (wheels) and names
  non-empty. A 400's problems are the truth, shown in the app's words.
- **The slider sends on release,** not while dragging. The power button sends `fade_s` 1. A plain on sends no
  `brightness`: flatd adds its `manual_brightness`. The slider's position while the light is off is
  `manual_brightness`.
- **Show on the wall** lasts 20 s, only while the light is off. It is a manual command, so motion leaves the light
  alone meanwhile.
- **Mode conversions:**
  - every day → weekdays & weekend: the plan into both;
  - every day → each day: into all seven;
  - weekdays & weekend → each day: weekdays into Mon–Fri, weekend into Sat and Sun;
  - weekdays & weekend → every day: weekdays;
  - each day → weekdays & weekend: Monday into weekdays, Saturday into weekend;
  - each day → every day: Monday.

  The confirmation names the days whose own phases differ and are dropped.
- **Nothing in this repo names the owner's devices or rooms.** The app finds lights and motion lights at runtime.
- No Shortcut or Control Center control, and no change to the 3D page or its bridge.

## Out of scope

- The look (fonts, colours, spacing, the bar's drawing beyond working segments): 379d, by Claude.
- Settings, pairing and trust code. `project.pbxproj` only if a new file needs it.

## API (flatd contract v1.8, the parts this build uses)

**Dimmable light** (`kind` `light`, `controls` `["on", "brightness", "fade_s", "for_s"]`):
- **state:** `{"on": bool, "brightness": int|null, "off_at": ISO|null, "fade": null|{"on": bool, "brightness": int,
  "ends_at": ISO}, "online": bool, "power_w"?: number}`.
  - `on` and `brightness` show the target during a fade.
  - `brightness` is null while off.
- **`POST /api/devices/{id}`** takes:
  - `on` (bool), required;
  - `brightness` (1–100), only with on;
  - `fade_s` (0.5–60);
  - `for_s` (above 0, up to 604800), only with on.

  It answers with the `Device` once confirmed (it doesn't wait for a fade), 400 for a bad body, 504 if the device
  didn't answer.

**Motion lights:**
- `GET /api/motion-lights` → `{"motion_lights": [MotionLight]}`.
- `GET /api/motion-lights/{id}` → `MotionLight`.
- **`PATCH /api/motion-lights/{id}`** takes any of `{"enabled": bool}`, `{"manual_brightness": 1–100}` and
  `{"schedule": Schedule, "revision": n}`. It answers:
  - 200 with the `MotionLight`;
  - 400 `{"error", "problems": [{"kind", "plan"?, "phase"?, "other"?: {"plan", "phase"}}]}`. The kinds are
    `overlap`, `same_times`, `time`, `name`, `brightness`, `stay_on`, `too_many`, `mode` and `field`;
  - 409 `{"error", "motion_light": MotionLight}` when the revision is stale.

```json
{"id": "corridor", "label": "Corridor", "sensor": "motion:corridor", "light": "light:corridor",
 "timezone": "Europe/Berlin", "enabled": true, "manual_brightness": 60,
 "schedule": {"mode": "every_day", "plans": {"every_day": [
   {"name": "Evening", "from": "17:00", "to": "21:00", "motion": true, "brightness": 10, "stay_on_s": 30,
    "only_when_dark": true},
   {"name": "Night", "from": "21:00", "to": "06:00", "motion": true, "brightness": 1, "stay_on_s": 15,
    "only_when_dark": false}]}},
 "revision": 4, "updated_at": "…Z",
 "now": {"plan": "every_day", "phase": 1, "until": "…Z"}, "held_by": "motion", "error": null}
```

- **`schedule.mode`** sets the plan keys:
  - `every_day`: `every_day`;
  - `weekdays_weekend`: `weekdays`, `weekend`;
  - `each_day`: `mon` … `sun`.
- **Phases:**
  - each has all seven fields; at most 8 per plan; names 1–40 characters;
  - `from` and `to` are local `HH:MM` and differ;
  - `to < from` crosses midnight and belongs to the day it starts on;
  - `stay_on_s` is 0–3600.
- **`now`:**
  - `now.plan` and `now.phase` (zero-based) are null between phases;
  - `now.until` is when that changes (null with no phases);
  - the times shown are local to the phone, which is in the flat's zone.
- **`held_by`** is `"motion"`, `"manual"` or null. **`error`** is null, or why the stored settings can't be used (show
  it, and offer the editor so a save repairs it).
- **Events:** the snapshot carries `"motion_lights": [...]`, and `{"type": "motion_light", "motion_light":
  MotionLight, "source"}` comes on every change, including a phase boundary.

## Simulator timing

Write and commit the code first, but run **no `xcodebuild` and no simulator** until the lead's message says the Mac's
simulator is free (another session's tests run tonight). If the message hasn't come when the code is written, end the
turn with what is done, and the lead continues the job for the build and the tests.

## Done when

- `bash scripts/test-unit.sh Arestia` passes, with new tests for:
  - decoding (a dimmable light, a motion light in every mode, an unknown mode kept read-only, a snapshot without
    `motion_lights`);
  - the client's PATCH outcomes (200, 400 with problems, 409);
  - the store's bodies for on, off, brightness and preview;
  - the six mode conversions with their dropped days;
  - every problem sentence in English and German;
  - the status and Now lines;
  - the slider mapping;
  - the bar's segments.
- On your simulator against `scripts/fake-flatd.py`:
  - Home shows the dimmable row (on and off);
  - the Motion screen and the phase sheet open and save;
  - an overlapping save shows its sentence.
  - Screenshots go to `build/379c-*.png`: structure only, English, light mode.

## Final message

As in `AGENTS.md`: files changed, the exact build and test summary lines, the strings added, what is missing or
doubtful.
