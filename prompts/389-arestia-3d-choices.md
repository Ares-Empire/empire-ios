# 389: Arestia keeps the 3D view's choices; the always-day setting moves into the 3D view

Status: running
Branch: `codex/389-arestia-3d-choices` · Worktree: `../empire-ios-389-arestia-3d-choices` · Model: `gpt-6.2-sol`, effort
`high` (bounded Swift plumbing with tests; no screen design)

## Goal

The 3D page gets its own small panel (built in the page, in the private flat repo): light Live / Day / Evening, the desk,
cooking ventilation, the square lamp's levels. The app has to remember the page's choices between visits and hand them
back, and the always-daylight switch leaves Settings because it now lives in the 3D view (owner, 2026-12-03).

## Read first

- `AGENTS.md` and `CLAUDE.md`, `docs/apps/Arestia.md`, then `docs/ARESTIA-APP.md` where it covers the 3D tab
- `Arestia/Arestia/Model/ViewerBridge.swift`, `Arestia/Arestia/Screens/FlatScreen.swift`,
  `Arestia/Arestia/Screens/ConnectionSection.swift`, `Arestia/ArestiaTests/WordsTests.swift`, `scripts/fake-flatd.py`

## Build

1. **Page to app, new message** `{"v":1,"type":"prefs","prefs":{…}}`: the app keeps the `prefs` object exactly as it came,
   without reading what is in it. Accept only a JSON object of at most 4 KB when serialised; ignore anything else and log
   it without its content. Same rules as the other messages for which document may speak.
2. **App to page:** `config` carries `"prefs": {…}` whenever the app has a stored object, next to its other fields. `lighting`
   leaves `config` and the code.
3. **Moving the old setting:** an iPhone that had "Always daylight" on and has no stored prefs starts with `{"light":"day"}`.
   After that the old key is removed. Off or never set: no prefs.
4. **Settings → 3D flat:** the always-daylight row goes. If nothing else is in that section, the section goes too. Remove its
   texts from the String Catalogs (`scripts/strings.py`).
5. **Requests from the page with other bodies:** the page will send `{"level":"low"}`, `{"level":"mid"}`, `{"level":"high"}`
   for the square lamp and `{"active":true}` for the cooking mode (today it only ends it). Check that both reach the
   service unchanged and that their results and errors come back to the page as for `{"on":true}`; fix what stands in the
   way. A level takes 3 s and more to be confirmed, and a second level command during the first gets a 409.
6. `scripts/fake-flatd.py`'s stand-in page: show the `prefs` it received instead of the lighting mode, with a button that sends
   a changed object.
7. **A timing-sensitive test** on `main`: `CrashingCopyTests/tryAgainAfterACrashingCopyFetchesFlatdsPageWhole` fails now and
   then on GitHub. Find what it races with, make it wait for the event instead of for time, and prove it with 30 runs in a
   row under load (`xcodebuild test -only-testing … -test-iterations 30`). If the race is in the app, fix the app.
8. Docs: `docs/apps/Arestia.md` (and `docs/ARESTIA-APP.md` where it names the setting), as built.

## Settled: do not re-open

- The app doesn't interpret `prefs`: the page owns its choices, so new ones need no app build.
- The panel is in the page, not native.
- No version bump, no TestFlight upload: the lead does that with the owner's go.

## Out of scope

The page itself, flatd, remote access, every other app, the look of any screen.

## API

`~/Documents/Wohnung Garching/Interior/smart-home/service/API.md` (read only): `POST /api/devices/{id}` with `level` ("Lights
with levels") and `POST /api/modes/{id}` with `active`. The page contract is `viewer/BRIDGE.md` in the same repo; the `prefs`
wording above is the contract. Never contact the real flat: tests and runs use `scripts/fake-flatd.py` only.

## Done when

- `bash scripts/test-unit.sh Arestia` passes on your own simulator, with new tests for: storing and returning `prefs`
  unchanged (nested values, numbers against booleans), the size limit, junk, the move of the old setting (on, off, already
  moved), `level` and `active` bodies going through unchanged with their results
- `scripts/strings.py check` says 0 problems
- Screenshots of Settings without the row (English, German, light, dark) in `build/389-*.png`

## Final message

As in `AGENTS.md`: files changed, the exact build and test summary lines, what is missing or doubtful.
