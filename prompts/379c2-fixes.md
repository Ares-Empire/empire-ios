# 379c2: Arestia motion lights, review fixes

Status: merged (2026-12-04; fix check SAFE by a fresh Claude Opus)
Branch: `codex/379c-motion-lights` (same worktree, on top of `1e0e5af`) · Model: `gpt-6.2-sol`, effort `high` (a
fresh job per fix round; the fixes are small and exact, and Sol built 379c)

## Goal

Fix what the review of 379c found (`1e0e5af`, a fresh Claude reviewer: NOT SAFE, 1 blocking). After this, a 409 never
throws away what the owner typed, the light row doesn't show the motion run's backstop as an off time, and the fake
flatd behaves like the real one where the app's flows depend on it.

## Read first

- `AGENTS.md`, `CLAUDE.md`, and `prompts/379c-arestia-motion-lights.md` (your earlier brief; its "Settled" list still
  holds).
- The real service for item 5: `flatd/motion_lights.py` in the flat repo's `smart-home/service/`
  and `API.md` (v1.8). Read only; never contact a real flatd or device.

## Fix

1. **Blocking: a 409 keeps the draft.** `Model/PhaseEditor.swift` `reload` (about line 50–73) replaces `phase` with
   the stored phase (`phase = phases[match]`). Sequence: the owner edits Night's brightness 1 → 5 %, someone renames
   Evening elsewhere (revision 4 → 5), Save gets a 409, the sheet reloads and the slider jumps back to 1 %, the next
   Save returns 200 with 1 %. Fix: keep `phase` and `storedStayOn` as drafted; update only `index`, `schedule` and
   `revision`. When the original can't be matched uniquely, keep today's `canEdit = false`. Tests: edit, 409, reload,
   the draft is still there; the next save sends the draft with the new revision. Do the same check for a new phase
   (`index == nil`).
2. **Material: no off time during a motion run.** `Model/MotionWords.swift` `lightStatus` (about line 92): flatd
   starts every motion run with `for_s: max_on_s` and renews it (the dimmer's off timer is the run's backstop,
   `motion_lights.py` `_decision`), so `off_at` is always set and moves. While `heldBy == .motion`, return
   "On · motion" and never show `off_at`. Remove the "On · motion · off at %@" text and its catalog entry. Test it.
3. **Minor: key collision.** `Model/FlatStore.swift` (about lines 626, 962, 965) keys motion lights as `"motion:" + id`
   in `lines`, `working` and `revisions`. flatd's sensors are `motion:<name>`, so a sensor named like the motion light
   shares the key. Use a prefix no device id can have, for example `"motion-light:" + id`. Test that a sensor's state
   event during `setMotionEnabled` doesn't drop the answer.
4. **Minor: sensor offline.** `Screens/MotionScreen.swift` `SensorSection` (about line 200): when the sensor's
   `state.online == false`, or the sensor id isn't among the devices, show an "Offline" line (flatd keeps the last
   values of an offline sensor, so they must not look current). Put the wording in `MotionWords` with a test in
   English and German. Structure only; the look comes in 379d.
5. **Minor: the fake flatd mirrors flatd** (`scripts/fake-flatd.py`, as in `motion_lights.py`):
   - `revision` rises only when the schedule changes; `enabled` and `manual_brightness` writes leave it;
   - validation runs before the revision check, so an invalid stale body gets 400, not 409;
   - the plan keys must be exactly the mode's;
   - a 400 carries the first problem only;
   - with `error` set, only a schedule repair is accepted (`enabled` alone answers 400 `field`), as flatd does;
   - an untimed manual on with `brightness` updates `manual_brightness`; a timed one (`for_s`) doesn't.
6. **Missing tests for `take`'s ordering** in the store: a `motion_light` event with a newer revision arrives while a
   save is running, and the save's older answer must not replace it; an event with the old revision (a phase
   boundary) arrives while a save is running, and the save's newer answer must still be taken.

## Out of scope

The look, new features, `project.pbxproj` (unless a new test file needs it), the 3D page and its bridge.

## Done when

- `python3 scripts/strings.py sync`, the German for any new text with `fill`, then `check` says 0 problems.
- `bash scripts/test-unit.sh Arestia` passes. Run it once at the end (another session shares the simulator: check
  first with `pgrep -fl xcodebuild` and wait if one runs). No screenshots needed.
- Don't commit; the lead commits.

## Final message

As in `AGENTS.md`: files changed, the exact test summary line, strings added or removed, anything doubtful.
