# 401: Aresium, the Numbers start screen polished: the result, Income and Expenses

Status: merged (PR38, 7 Dec; variant A, owner)
Branch: `claude/401-numbers-start-polish` · Worktree: `../empire-ios-401-numbers-start-polish` · Model: a fresh Claude
agent on Opus (the look of a screen with clear style rules: `CLAUDE.md` → Who builds; global CLAUDE.md → Claude models)
Check: one fresh Codex reviewer, the screen only

## Goal

The owner tried 1.0 on his iPhone (2026-12-06) and finds it "very good", but: "I feel like the main summe screen can
look a bit better, Im not exactly sure what to do but the summe and the tabs for income and expenses can be polished a
bit I think." Make the top of the Numbers start screen (the month's big result with "Summe"/"Result" under it, and the
Income and Expenses cards) look finished and calm, as the best screens of the app and the Empire's desktop hub do.
He isn't sure what he wants, so show him: your best version built, and up to two other directions as screenshots.

What it looks like today: `docs/app-store/aresium/de/01-numbers.png` (dark) and `06-numbers-light.png` (light). From
top: the header, "NOVEMBER 2026" in spaced caps, "+897 €" very large, "Summe" in grey under it, then two equal cards
"Einnahmen" (green label, chevron) "2.600 €" and "Ausgaben" (red label, chevron) "1.703 €", then MONATE / ÜBERBLICK
and the months list with bars. Things you may weigh (your judgment, not a list to do): the result's size and weight
against the cards, the "Summe" label's place and role, the spacing rhythm between month label, result and cards, the
cards' surface and how their labels, chevrons and amounts sit, the bright green and red labels, how the result relates
to the month's bar in the list below, and how it all reads at the largest text size and in red mode.

## Read first

- `AGENTS.md`, `CLAUDE.md` (→ The look, → Languages, → Building, testing, screenshots), `docs/apps/Aresium.md` (its
  look and layouts parts: Numbers is one of three layouts, brief 390)
- Design language: `~/ares-empire/EMPIRE.md`, its design section only (near-black, gold only as an accent, no slogans,
  one accent colour per app, red is the app's special mode; the desktop hub is the bar)
- The code: `Aresium/Aresium/Screens/NumbersScreen.swift` (all of it: `MonthNumber`, `BigNumber`, `SideCards`,
  `SideCard`, `MonthsList`), what it uses (`ThreeNumbers`, `MonthResultLine`, `GlassCard`, `CapsLink`, `AppFont`,
  `Ink`, `AppAccent`, `StatusTone`, `Palette`), and the other two layouts' tops for what the app already does
  (`ThreeNumbersHead` in `DashboardScreens.swift`/`ThreeNumbers.swift`). `prompts/390*.md` for how Numbers was designed.
- `scripts/showcase.py` and `scripts/app-store-screenshots.py` for the sample launch arguments (`NUMBERS`,
  `-sampleTourOnly`, `-sampleRed`, …); the ios-simulator skill (`~/.claude/skills/ios-simulator/SKILL.md`) for AXe.

## Build

1. Your recommended version, in code, in `NumbersScreen.swift` (and a shared component only where it truly is the
   same piece elsewhere; then check those screens too).
2. Up to two other directions you considered worth showing: build each briefly, take its screenshots, save it as a
   patch (`git diff > build/401-variant-<b|c>.patch`), then return the worktree to your recommended version. Don't
   keep variant switches in the code.
3. Keep: what each number is and how it's computed, what each tap opens (a card opens that side of the month's page,
   a month row shows that month above, Overview opens Overview), accessibility labels and identifiers the tests use,
   the months list (it may follow the new spacing, but its rows and bars stay).

## Rules

- Only views, layout and styles (and words, if a label changes: English in code, German in the catalog,
  `scripts/strings.py sync`/`fill`/`check` = 0). No model or store changes.
- The repo's look rules: light/dark pairs and red mode, wrap never shrink, 44 pt taps, no `.shadow` around content
  (a surface's shape-style shadow only, as `GlassCard` does), no material under shadow/mask, Reduce Motion for any new
  motion. Check an animated state with `scripts/offscreens/offscreens.sh` if you add motion.
- Brief 400 runs in parallel and changes `DashboardScreens.swift` (`DashboardPages`, `PagesScreen`) and the import
  screens: don't edit those. If your change needs them, say so in the report.
- One Xcode build or test at a time on this Mac (brief 400's Codex job and another session build too): check
  `pgrep -fl xcodebuild` before you start one and wait while another runs. Your own named simulator (iPhone 17 Pro Max,
  iOS 27.0, so the screenshots match the App Store ones), deleted at the end; derived data in `build/`. Bash sandbox
  off for Xcode, `axe` and `simctl`.
- Made-up sample data only. Don't commit or push; leave your changes in the worktree for the lead.

## Done when

- `bash scripts/test-unit.sh Aresium` passes (983 tests, 0 failures before this brief) and `scripts/strings.py check`
  says 0 problems.
- Screenshots `build/401-<before|after|variant-b|variant-c>-<de|en>-<dark|light|red|large>.png` of the start screen's
  top (the "before" set from `main` as it is, so the owner can compare). Look yourself at each set in German dark,
  light, red and largest text.
- Report: what you changed and why, in plain words the owner can follow without the code; each variant in one or two
  sentences; the files changed; test and strings results; the screenshot list.
