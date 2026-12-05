# 379d: Arestia, the look of dimmable lights and motion lights

Status: merged (2026-12-05; review NOT SAFE, fixed in 379d2 and 379d3, fix check SAFE)
Branch: `claude/379d-motion-look` · Worktree: `../empire-ios-379d-motion-look`, from `main` after 379c is merged ·
Model: a Claude agent on Opus (it is the look; global CLAUDE.md: visual design stays on Opus)
Review: one fresh Codex reviewer (a normal app change, easy to revert; the data and flows were reviewed in 379c)

## Goal

379c built the data, flows and the screens' structure for flatd 1.8's dimmers and motion lights with plain standard
components. After this brief, the light's row on Home, the Motion screen and the phase sheet look like the rest of
Arestia: same cards, type, accent and spacing. Someone should be able to set the evening and night levels on the wall
and change the schedule without thinking about the screen.

## Read first

- `AGENTS.md`, `CLAUDE.md` (above all "The look" and "Languages"), `docs/apps/Arestia.md`, the parts of
  `docs/ARESTIA-APP.md` about Home and the look.
- `prompts/379c-arestia-motion-lights.md` and `prompts/379c2-fixes.md`: what exists, and the "Settled" list.
- The existing look to follow: `Screens/HomeScreen.swift` (`SwitchCard`, `SwitchRow`, `levelPicker`, `PowerButton`,
  section headings such as LIGHTING), `Screens/Pieces.swift`, `Screens/FlatScreen.swift`, Arestia's Settings sheet,
  and `Shared/Design/EmpireDesign.swift` (`Ink`, `AppAccent.arestia`, `StatusTone`, `AppFont`, `GlassCard`,
  `EmpireSwitchStyle`, `GlassIconButton`). Use these pieces; add a new one only where none fits.
- The new files: `Screens/DimmableRow.swift`, `Screens/MotionScreen.swift`, `Screens/PhaseSheet.swift`,
  `Model/MotionWords.swift`, `Model/PhaseEditor.swift`.

## Build

1. **Home, the dimmable row** (`DimmableRow`): the same row as `SwitchRow` (name, status line in the accent while on,
   `PowerButton`). While on, the brightness slider in the accent with − and + as round 44 pt buttons and the percent in
   JetBrains Mono. The "Motion" row reads as a link inside the card (a quiet icon, the motion light's state as a short
   value, e.g. "Night until 06:00" or "Off", then the chevron).
2. **The Motion screen:** a pushed page in the app's style (the header, back button and wall of the app, not a
   system navigation bar; the back swipe stays the system's). Sections in the app's small-capitals headings, each a
   glass card:
   - the "Motion turns the light on" switch with `EmpireSwitchStyle`;
   - Now: the phase's name big enough to read at a glance, its times, brightness and stay-on as quiet details, and who
     holds the light;
   - Schedule: the mode as a segmented control or menu in the app's style, the day picker for the other two modes, the
     **24-hour bar**, the phase rows and "Add phase";
   - Sensor: battery, light level, last seen, signal as rows with SF Symbols; the low-battery and offline lines in
     `StatusTone`'s warning colour. While the sensor is offline (379c2 shows only "Offline" today), keep "Offline"
     first and add the last-seen time and the last battery reading, marked as the last known values: a dead battery
     is the likeliest reason, and the owner needs to see that.
3. **The 24-hour bar:** hour marks at 0, 6, 12, 18, 24; each phase a segment in the accent (a phase with motion off in
   a quieter tone), its name inside when it fits; a phase crossing midnight runs to 24 and its morning part shows at
   the start of the bar in a quieter tone, so the morning visibly belongs to the night before (the segment function in
   `MotionWords` may change for it, with its tests); a mark for "now" on today's plan. Tapping a segment opens that
   phase.
4. **The phase sheet:** the app's sheet style. Name; From and To side by side where they fit, below each other at large
   text sizes; the brightness slider (the same as the row's); "Stays on after motion ends" as the choices with the note;
   the switches with `EmpireSwitchStyle`; **Show on the wall** as a clear secondary button with a light icon, disabled
   with a short reason while the light is on; Delete at the bottom, destructive, with its confirmation. Problems from
   flatd stand above the fields in the warning colour, as sentences.
5. **The mode change confirmation:** an alert whose ordinary confirm button is a plain button in ink (CLAUDE.md).

## Settled: do not re-open

- Everything in 379c's "Settled" list, and its flows: what is sent, when, and the store's working flags.
- No new features and no new texts beyond what the look needs (each new text in English and German).
- The 3D page and its bridge are not touched.

## Rules that bite here

- Light and dark: colours are pairs (`Ink`, `AppAccent`, `StatusTone`); never `.white`/`.black`/`Color(hex:)`.
- No pathless shadow under anything that moves (the slider, the bar's now-mark, a spinner); check the Motion screen
  and the row with `scripts/offscreens/offscreens.sh`. No material under a shadow, mask or group.
- Text wraps, never shrinks; tap areas at least 44 pt; Reduce Motion falls back to a fade or nothing.
- German labels that wrap get a shorter word, not a smaller font.
- Simulator: one Arestia suite at a time, and not while another session's `xcodebuild` runs (`pgrep -fl xcodebuild`;
  wait if one runs). Make your own named simulator and delete it at the end. Use only `scripts/fake-flatd.py`.

## Done when

- `bash scripts/test-unit.sh Arestia` passes; `python3 scripts/strings.py check` says 0 problems.
- Screenshots with `axe screenshot` in `build/379d-*.png`: Home's row (off, on by motion, on by hand), the Motion
  screen (every day; each day with the day picker; the sensor with the battery warning; offline), the phase sheet (and
  with a problem shown), the mode confirmation. Each in English and German, light and dark; plus the Motion screen and
  the sheet at `accessibility-extra-extra-extra-large`.
- Tapped through with AXe: the row's slider and ± buttons, Motion → a bar segment → the sheet → Save, Add phase,
  Delete, a mode change with its confirmation.
- `docs/apps/Arestia.md`: the 379c section says what the screens look like now, in a few lines.
- Don't commit, merge or push (`AGENTS.md`); the lead checks, commits and merges.

## Final message

Files changed, the exact test summary line, the screenshot list, what you chose where this brief left it open, and
anything doubtful.
