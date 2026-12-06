# 397: Aresium, the App Store page for 1.0: texts and screenshots

Status: merged as PR29 (2026-12-06)
Builder: a Claude agent (texts and screenshots are look and wording: Claude's, `CLAUDE.md` → Who builds) · Worktree:
`../empire-ios-397-store-page` on branch `claude/397-aresium-store-page`
Review: no separate review (texts and images the owner looks at before anything is entered in App Store Connect)

## Goal

Aresium 1.0 goes to the App Store. Its page needs texts in German and English and screenshots in the sizes App Store
Connect requires. After this brief they exist in the repo, ready for the owner to read and for the lead to enter with
`scripts/asc.py`. Nothing is entered in App Store Connect by this brief.

## Read first

- `AGENTS.md`, `CLAUDE.md`, `docs/apps/Aresium.md` (what the app does and its decisions), `docs/APP-STORE.md` (the
  Aresium parts: the privacy answers, the review notes, the Beta App Description; the steps list at the end)
- `ares-empire/EMPIRE.md` → the design language and "How we build apps" (plain, classy, no slogans)
- `scripts/showcase.py` (Aresium's DEBUG sample launch arguments: `NUMBERS`, `-sampleOverview`, `-sampleIncome`,
  `-sampleTransaction`, `-sampleRed`, …); the ios-simulator skill (`~/.claude/skills/ios-simulator/SKILL.md`) for AXe
- What the app has that a stranger would care about: import of CSV, CAMT, MT940, Excel and ZIP exports from Files, the
  share sheet or a drop; categories it sorts by itself and learns from corrections; months with income, expenses and
  "Not counted" (own transfers, savings and investing); three layouts (Numbers, Categories, Graph); receipts read with
  the camera on the iPhone; money paid back linked to the purchase; fixed costs; widgets; the lock; red mode; German and
  English; everything stays on the iPhone, no account, no bank connection.

## Build

### 1. Texts (German and English)

In a new section of `docs/APP-STORE.md`, "App Store page (Aresium 1.0)", for `de-DE` and `en-US`, each within Apple's
limits (count characters, say the count):

- **Name:** Aresium.
- **Subtitle** (30): what it is in a few words.
- **Promotional text** (170).
- **Description** (4000; aim for 900–1500): what it does, in the order a new person meets it (import → categories →
  months → the rest); that nothing leaves the iPhone; what it doesn't do (no bank connection, no transfers, no advice).
- **Keywords** (100, comma-separated, no spaces after commas, no words already in name or subtitle, no other apps'
  or banks' brand names).
- **Copyright:** `2026 Ares Empire`.
- **Category:** Finance (primary), none secondary. **Age rating:** the questionnaire's answers (all "None"/"No"; say
  which question could be read otherwise and why the answer holds).

Style: plain and short, "du" in German, the app's own terms (Buchung, Ausgaben, Einnahmen, Nicht gezählt, Kategorien),
no superlatives, no slogans, no claims the app can't back ("secure", "bank-grade"); facts only. Every feature named is in
1.0 (not the accounts page, not search beyond what exists, not leaving an import out).

### 2. Screenshots

- Size: **6.9-inch, 1320 × 2868 portrait** (an iPhone 17 Pro Max simulator, iOS 27.0, made by you and deleted at the
  end). That size alone covers every iPhone in App Store Connect.
- Six screens, plain (no drawn iPhone, no captions, no added text), each in German and English: (1) Numbers, the start
  screen, dark; (2) a month's categories or the overview with its chart; (3) the import (the file picker step or the
  result with "new · already there"); (4) a payment's page; (5) a receipt read by the camera (the tour's or a sample's,
  made-up); (6) Numbers in light mode or the Graph layout. Use the DEBUG sample arguments and the tour's made-up data
  only; status bar clean (`xcrun simctl status_bar … override --time 9:41 --batteryLevel 100 --cellularBars 4`).
- Files: `docs/app-store/aresium/<de|en>/NN-name.png` (committed: made-up data only) and a contact sheet of all twelve
  at `build/397-contact-sheet.png`.
- If a screen can't be reached with an existing launch argument, add a DEBUG-only one next to the others and name it in
  the notes. No change to Release code.

### 3. Notes

One line in `docs/APP-STORE.md`'s steps list pointing at the new section and the screenshots folder, and how to make the
screenshots again (the commands you used), since they get redone when the accounts page lands.

## Settled: do not re-open

- The name stays Aresium; the icon stays the bust (owner).
- Plain screenshots without captions: the Empire's design restraint (no slogans).
- Nothing goes to App Store Connect from this brief; the owner reads texts and screenshots first.

## Out of scope

- Version number, build upload, App Store Connect entries, the privacy answers (already in `docs/APP-STORE.md`), the
  review notes (already there), the `ares-empire` docs.

## Done when

- The texts are in `docs/APP-STORE.md` with their character counts, both languages.
- Twelve screenshots at 1320 × 2868 in `docs/app-store/aresium/`, checked by eye for German text that wraps or is cut,
  made-up data only, and the contact sheet.
- If you added a launch argument: `bash scripts/test-unit.sh Aresium` passes.
- Leave the changes uncommitted in the worktree (`AGENTS.md`: builders don't commit or push); the lead commits and merges.

## Final message

Files changed, the character counts, anything you were unsure about (a feature you weren't sure 1.0 has, a German word),
and the path of the contact sheet.
