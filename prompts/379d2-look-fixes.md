# 379d2: Arestia motion screens, review fixes

Status: merged (2026-12-05; fix check NOT SAFE on one residual, fixed in 379d3, targeted fix check SAFE)
Branch: `claude/379d-motion-look` (same worktree, on top of `611107e`) · Model: a fresh Claude agent on Opus (the
findings are in the look's own code: the bar, its taps, its labels) · Fix check: one fresh Codex reviewer

## Goal

Fix what the Codex review of 379d found (`611107e`: NOT SAFE, 2 blocking, 3 material, 2 minor; the review is in the
lead's notes, its findings are restated here). After this, the 24-hour bar never shows or opens a phase on the wrong
day, a tap on the bar opens the phase under the finger, and no line promises motion that won't come.

## Read first

`AGENTS.md`, `CLAUDE.md`, `prompts/379d-arestia-motion-look.md` (your brief; its rules still hold),
`prompts/379c-arestia-motion-lights.md` ("Settled", and the API section: a phase crossing midnight **belongs to the day
it starts on**; flatd's overlap check includes the previous day's crossing phases). Then `Model/MotionWords.swift`
(`segments`, `todayPlan`, `nowPlan`, `linkValue`, `nowWait`, `phaseSummary`) and `Screens/MotionScreen.swift`
(`scheduleCard`, `PhaseBar`).

## Settled for this round (the lead)

**Which morning part a bar shows.** The morning of the day a bar stands for belongs to the crossing phases of the
*previous* day:
- `every_day`: the plan's own crossing phases (the previous day has the same plan): as today.
- `each_day`: day D's bar shows the crossing phases of D−1's plan (Monday's bar shows Sunday's), and a tap on that
  morning part opens **that** phase in **D−1's plan** (the editor gets that plan and index).
- `weekdays_weekend`: the bars stand for several days whose previous days differ (Monday follows the weekend,
  Saturday follows a weekday), so **no morning part**. A crossing phase runs to 24 and says where it ends with a small
  label on or after its segment ("→ 06:00"), as the 379c bar did.
- A bar never draws a morning part over the day's own phases: flatd's overlap check makes that impossible for the
  right source, so if it happens the source is wrong (test it).

**The now mark** goes on the bar of **today's** plan (`todayPlan`), at the current minute, and the screen opens on
today's plan. In `every_day` and `each_day` the mark then sits in the morning part when the night before still runs,
which matches the Now card. Drop `nowPlan`'s use of `now.plan` for this.

## Fix

1. **Blocking: the morning part comes from the wrong day.** `MotionWords.swift:238` (`segments`) and
   `MotionScreen.swift:137`. Today a plan's own crossing phase is drawn at the start of its own bar. With Sunday
   `22:00–01:00` and Monday `01:00–03:00` + `22:00–06:00`, Monday's bar draws Monday night's tail over 00:00–06:00,
   on top of Monday's real 01:00–03:00, and tapping it opens Monday night's phase. Build the segments as settled
   above (the segment carries its source plan and phase index), and pass the plan through to the editor. Tests: that
   example in `each_day` (Monday's bar: Sunday's tail 00:00–01:00, then 01:00–03:00, then 22:00–24:00; the tail opens
   Sunday's phase), `every_day` unchanged, `weekdays_weekend` with no morning part and the end label.
2. **Blocking: short neighbouring phases open each other.** `MotionScreen.swift:463`. Each segment's hit area is
   widened to 44 pt around its centre, and a later segment lies above an earlier one, so two adjacent 20-minute
   phases (centres ~4.6 pt apart on a 333 pt bar) both open the second. Give each segment a hit area that never reaches
   into a neighbour: widen to 44 pt only into free space, split at the midpoint between neighbours otherwise, and when
   a segment's own share is under 44 pt the phase rows below remain the way in (they are full-size). Test the hit
   frames as a pure function.
3. **Material: the now mark can stay on yesterday's plan after midnight.** `MotionScreen.swift:126` and `:448`: the
   mark's position updates in a `TimelineView`, but its plan is chosen outside it. Derive the plan and the minute from
   the same clock tick, so at 00:00 the mark moves to the new day's bar without any event from flatd.
4. **Material: "Off until 17:00" when nothing switches on at 17:00.** `MotionWords.swift:109` and the German "Bewegung
   schaltet erst ab 17:00": both use `now.until`, which is only the next boundary. Say "until" only when the phase that
   starts at `now.until` (in today's plan, or tomorrow's when it is past midnight) has `motion` on; otherwise just
   "Off" (and no wait line). With `enabled` false never show a wait line. Tests for each case, English and German.
5. **Material: VoiceOver.** `MotionScreen.swift:460` hides the whole bar; `MotionWords.swift:138` (`phaseSummary`)
   leaves out "only when dark", which sighted users see as a moon. Give the bar one spoken summary (the phases in
   order with their times, which one runs now, and a morning part as "until 06:00, from the night before"), and add
   "only when dark" to the phase summary (English and German).
6. **Minor: the German sheet title is cut at the largest text size** (`PhaseSheet.swift:58`, screenshot
   `build/379d-ax-sheet-de-dark.png` shows "Phase…"). At accessibility sizes put the full title at the top of the
   sheet's content, where it wraps.
7. **Minor: tap areas and Reduce Motion.** The header's back button is a 42 pt `GlassIconButton` (a shared piece; don't
   change it): give Arestia's back button a 44 pt hit area around it. The slider needs its 44 pt minimum height back
   (`DimmableRow.swift:142`). `PressedScale` on the round buttons and bar segments (`Pieces.swift:153`) must fall back
   to opacity only under Reduce Motion.

## Out of scope

Anything the review found fine (the store, command bodies, the slider's send on release, the delete confirmation,
`PhaseEditor`'s 409 handling, the switch's pending state, the DEBUG launch arguments). Shared pieces in `Shared/`.

## Done when

- `bash scripts/test-unit.sh Arestia` passes (another session shares the simulator: `pgrep -fl xcodebuild` first and
  wait while one runs; make your own named simulator and delete it at the end); `python3 scripts/strings.py check`
  says 0 problems, and other apps' catalogs are unchanged.
- New screenshots in `build/379d2-*.png`, English light unless said: the Motion screen in `each_day` with the
  Sunday/Monday example above (Monday selected), in `weekdays_weekend` with a crossing phase, and the German sheet at
  the largest text size (dark). Look at them yourself.
- Don't commit, merge or push; the lead does.

## Final message

Files changed, the exact test and strings summary lines, the screenshot paths, new strings (English → German), and
anything doubtful.
