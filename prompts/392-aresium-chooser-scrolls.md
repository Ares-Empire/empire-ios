# 392: Aresium, the layout chooser scrolls as the system does

Status: running (Claude Opus agent, 2026-12-05)
Branch: `claude/392-chooser-scrolls` · Worktree: `../empire-ios-392-chooser-scrolls` · Model: Claude Opus (a Claude agent; this is
the look and feel of a screen, which is Claude's in this repo; Opus because the brief is tight and the result is checked by touch)

## Goal

The owner compares the chooser's swipe with swiping between wallpapers on the iPhone's lock screen, and that one is "much smoother
still" (owner, 2026-12-05, on build 30, after a first round that made the swipe lighter). Ours is a hand-made `DragGesture` with a
5-point dead zone, our own rest rule (`CardRow.rest`) and our own spring (`ChooserMotion.snap`), and every finger frame writes an
`@Observable` number that each card's modifier reads. After this, the row of cards **is a native horizontal scroll view**: it follows
the finger as UIKit's scrolling does, rests with the system's own paging motion and bounces at the ends with the system's rubber band,
because it *is* the system's. Nothing of ours decides speed, threshold or spring while a finger moves the row.

## Read first

- `AGENTS.md` and `CLAUDE.md` (always); `docs/apps/Aresium.md` → its topic table, then `docs/apps/aresium/dashboard-and-graph.md`
  (the chooser's bullets: how it opens, the cards, "A swipe is light", swipe and tap as one gesture).
- `Aresium/Aresium/Screens/LayoutChooserScreen.swift` and `Aresium/Aresium/Model/LayoutChooser.swift` (all of both), and where the
  chooser is shown: `ContentView.swift` around `LayoutChooserScreen(` and `DashboardCover` (how a layout is put in use under it).
- `Aresium/AresiumTests/LayoutChooserTests.swift`.
- The CLAUDE.md rules on shadows and offscreen passes (The look): the cards' shadow is a shape style's shadow and must stay so.

## Build

1. **The row in the choosing phase is a `ScrollView(.horizontal)`** with the three cards as its content
   (`scrollTargetLayout()`), the system's snapping to cards, one card per swipe however hard the flick (the wallpaper gallery goes one
   at a time: `.viewAligned(limitBehavior: .alwaysByOne)`, or `.paging` on a scroll view one pitch wide with `.scrollClipDisabled()`;
   pick the one whose touches cover the whole row, including the side cards, and say why), the neighbours peeking as today (same
   `CardRow` geometry: card size, gap, pitch, the row's place between the words), no scroll indicators, the system's bounce at both ends.
2. **Taps.** A tap on a side card brings it to the middle (animated scroll); a tap on the middle card uses it, as today. Let the
   scroll view tell taps from swipes (its own delay and cancel of content touches), so a short flick is never a tap: that clash came
   up once already (dashboard-and-graph.md). Cards keep `allowsHitTesting(false)` on their content; the tap target is the card's frame.
3. **What follows the row:** the dots, the middle card's name and line, "Use this layout"/"In use", VoiceOver's adjustable action and
   the tap's card all come from the scroll position (`onScrollGeometryChange` or `scrollPosition`), written into `LayoutChooser`
   (`position`, `middle`). The cards themselves must not read anything that changes while scrolling: scrolling moves layers and
   evaluates no card's body. Check that with a DEBUG count or `Self._printChanges()` while you swipe, and remove it afterwards.
4. **Opening, cancelling and using keep their motions** (`ChooserMotion.away`, `.near`, `.fade`, Reduce Motion fades): the card in use
   grows out of the start screen into the row, Cancel goes back into the start screen, "Use" grows the middle card into the screen.
   Choose how these meet the scroll view, with no visible jump at either end of a motion. Two ways are fine:
   - the cards always live in the scroll view, and the zoom scales and moves the whole row (in `CardRow.pose` the row at any zoom is
     the row at zoom 1 scaled about the middle and moved vertically; only each card's cut and corner radius change with zoom), or
   - the posed cards (`CardPose`) carry the motions and hand over to the scroll view in one frame when the row stands
     (`LayoutChooser.stand`), and back at the scroll view's current offset when it leaves (`leave`).
   Prove "no jump" with frame strips (`-chooserSlow 8`, screenshots before, at and after each hand-over or the first/last frame).
   Cancel after swiping to another card still ends exactly on the start screen in use.
5. **Delete what the scroll view replaces:** the `DragGesture` and `FingerStart`, `CardRow.rest`, `flick`, `enough`, `moves`,
   `trembles`, `position(from:draggedBy:)`, `ChooserMotion.snap`, `shown`/`rests` if nothing needs them, and their tests. Keep
   `CardRow`'s geometry and its tests; add tests for anything new that is pure (for example the offset ↔ position mapping).
6. **Docs:** replace the "A swipe is light" bullet and the "one gesture" sentence in `docs/apps/aresium/dashboard-and-graph.md` with
   one bullet: the row is the system's scrolling, one card a swipe, as the lock screen's wallpapers (owner, 2026-12-05).
   Keep `CADisableMinimumFrameDurationOnPhone` in Info.plist (120 Hz for the zoom motions).

## Settled: do not re-open

- Native scrolling, not tuned constants: the owner's measure is the lock screen's wallpaper gallery, which is the system's paging.
- One card per swipe, three layouts, their order, sizes and the words around them stay as they are.
- The cards stay the real start screens, laid out once, shrunk (not snapshots).
- No haptics, no new decoration.

## Out of scope

- The hold that opens the chooser (`EmptySpotHold`), Settings' way in, `DashboardCover`, the layouts themselves.
- Window order, receipts, anything outside the chooser.

## API

None.

## Done when

- `bash scripts/test-unit.sh Aresium` passes (report the summary line); `python3 scripts/strings.py check` 0 problems.
- Touch checks with AXe on your own simulator (`axe swipe`/`touch`/`tap --tap-style physical`; skill
  `~/.claude/skills/ios-simulator/SKILL.md`; in the chooser `describe-ui` reads the window under it, so tap by coordinates from a
  screenshot), each reported with what you saw: a slow drag follows the finger from its first points; a slow drag of a third of a card
  and release goes back or on as the system decides (report which); quick flicks of 20 and 40 pt left and right each turn one card;
  a hard flick turns one card, not two; a drag past either end bounces back; a tap on a side card brings it to the middle; a tap on
  the middle card uses it; a vertical swipe does nothing; Cancel after a swipe ends on the start screen in use; Use after a swipe puts
  that layout in use. Open from the start screen and from Settings, both.
- Frame strips of opening, cancelling and using (`-chooserSlow 8`), light and dark, in `build/392-*.png`, with no jump at a hand-over.
- `scripts/offscreens/offscreens.sh` on the chooser while it rests: no shadow, mask or group passes.
- Work in the worktree, commit there (messages end with the attribution lines your lead gives you), never push or merge.

## Final message

Files changed, the exact test summary line, the touch checks one by one with what you saw, which scrolling behaviour and which way of
meeting the motions you chose and why, and anything missing or doubtful.
