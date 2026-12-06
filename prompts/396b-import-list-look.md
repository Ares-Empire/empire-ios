# 396b: Aresium, the import list: the look of its screens

Status: merged with PR31 (0b1d11b, 2026-12-06; fix check 261206-0719, four fixes in 99e32bd, targeted check 261206-0729: SAFE)
Branch: `codex/396-aresium-import-list` (same worktree as brief 396, on top of `8e04b4d`, PR31) · Model: a fresh Claude
agent on Opus (the look of screens with clear style rules) · Check: one fresh Codex reviewer, screens only

## Goal

Codex built the import list's screens as structure (brief 396, section 8); the data behind them is reviewed and SAFE
for `8e04b4d`. Give those screens the Aresium look, built from the app's existing components, so they read as calmly
as the rest of Settings and the import flow. **Nothing about what is stored, deleted, counted or matched changes.**

## Read first

`AGENTS.md`, `CLAUDE.md` (→ The look, → Languages, → Building, testing, screenshots), `docs/apps/Aresium.md` (its look
and Settings parts only), `prompts/396-aresium-import-list.md` → "8. Screens" and "Settled". Design language:
`~/ares-empire/EMPIRE.md`, its design section only (gold only as an accent, no slogans, one accent colour per app, red is
the app's special mode). Then the code: `Screens/ImportHistoryScreens.swift` (all of it), `Model/ImportPresentation.swift`
(the words), and the entry points: `ContentView.swift` (the dashboard's "N payments to check" row, `.importReview`),
`Screens/ImportControls.swift` (the Import screen's menu entry and the import result banner), `Screens/PhoneScreens.swift`
(`PhoneSettingsSection`: the Imports row next to Receipts). Find look-alikes to copy in the existing screens (Settings
rows and sections, the receipt pages, the fixed-cost and payback screens, `GlassCard`, `SettingsRow`, the app's button
styles, `AppFont`, `Ink`, `AppAccent`, `StatusTone`); don't invent new decoration.

Codex's structure screenshots: `build/396-*.png` and `build/396-fix1-*.png` (look at a few, not all). How to reach each
screen in the sample: `build/396-fix1-capture.sh` (`-samplePhone -sampleImportChecks`, `-sampleMergeCheck`, `-sampleRed`).

## The screens

1. **Settings → Imports** (`ImportHistoryScreen`): newest first, "Earlier imports" last. Each row today is six lines of
   grey text (file, date and time, account, the bookings' range with full weekday names that wrap, "When imported: 1
   new · 0 already there", "1 marked at import"). Make a row scannable: the file name leads; when, account and range
   read as one or two quiet lines (short dates, no weekday names; a single day is one date); the counts as a short
   line; an open mark visible at a glance (the accent or `StatusTone`, not a wall of text). A row opens its page.
2. **An import's page** (`ImportDetailScreen`): the same facts laid out as the app's detail pages are, its open marks
   (each leads to the check), and "Delete import…" as the app's destructive action, set apart at the end.
3. **The delete confirmation**: the live plan's lines (brief 396 → section 8, the example) must all stay; make them
   readable as a short list rather than one paragraph, with the "Earlier imports" warning and "only the entry goes"
   cases. Delete stays destructive, Cancel plain. If it is a system alert that can't hold this, use the app's existing
   confirmation pattern for a bigger plan (look for one, e.g. receipts or categories) instead of a new one.
4. **The check after an import** (`ImportReviewScreen`, and its "Same payment, remove this copy?" alert): the question
   as title, the brief's subline ("Same day and amount, but the name or description differs.") with what differs, "1 of
   3". "In this file" and each "In Aresium · from <file>, <date>" candidate as cards that stay readable: side by side
   squeezes them already at normal text, so stack them (or stack from a text size on, your call, but the largest text
   must read well). Today "Same payment, remove this copy" is a bare text line apart from its card: it belongs to its
   candidate (on or right under that card, clearly a button); "Different payments, keep both" is the main answer;
   Later stays reachable where the app puts a sheet's close/later action. A missing part shows "—".
5. **"N payments to check"** on the dashboard (the row above the start screen), in the Import screen's menu and on the
   import result: make each sit in its place like the app's other notices there, not a raw Settings row on the
   dashboard. It disappears at 0 as today.

## Rules

- Only views, layout, styles and the words in `ImportPresentation` (and the catalogs). No change to `PhoneImports`,
  `PhoneLedger`, `PhoneStore`, `ImportBookingMatch`, `DashboardStore` or any other model logic; no change to which
  numbers a text shows or when a screen opens or closes. If the look seems to need one, stop and say so in the report.
- Keep accessibility identifiers and labels the tests use; update a test only where it pins a wording you changed.
- The repo's look rules (light/dark pairs, red mode, wrap never shrink, 44 pt, no pathless shadow around content, no
  blur under shadow/mask, Reduce Motion, alert buttons) and language rules (English in code, German in the catalogs,
  `scripts/strings.py sync`, `fill`, `check` = 0 problems; German "du", short; "Buchung" for payment, "Import").
- One Xcode build or test at a time on this Mac: check `pgrep -fl xcodebuild` before you start one and wait if another
  runs. Make your own named simulator (iOS 27.0) and delete it at the end; derived data stays in `build/`. Bash sandbox
  off for Xcode, `axe` and `simctl`.
- Made-up sample data only. Don't commit, push or touch PR31; leave your changes in the worktree for the lead.

## Done when

- `bash scripts/test-unit.sh Aresium` passes (983 tests, 0 failures before this step) and `scripts/strings.py check`
  says 0 problems.
- Screenshots `build/396-look-<screen>-<de|en>-<light|dark|red|large>.png` for screens 1–5 (all eight per screen; the
  delete confirmation also once for "Earlier imports"). Look yourself at German light, dark, red and largest text of
  each and at English light once; you needn't open every file.
- Report: per screen what changed and which existing component it follows; the files changed; test and strings
  results; the screenshot list; anything you'd have liked to change but left because it touched logic.
