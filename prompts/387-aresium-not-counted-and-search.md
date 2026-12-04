# 387: Aresium, seeing and finding everything

Status: merged as PR18 (2026-12-04)
Branch: `claude/387-aresium-not-counted-and-search` · Worktree: `../empire-ios-387-aresium-not-counted`, from `main` after 386 is merged · Model: a Claude agent on Opus (it is mostly about the look)
Review: parts 1 and 2 full, as `build/387-part-1.patch` and `-2.patch` (they change past totals without showing it); the rest one fresh Codex reviewer

## Goal

Every payment can be seen, found and corrected. Today those in Own transfers and Savings & investing are shown nowhere, so
nobody can correct one that was sorted there wrongly. Choosing categories works with two of them and with forty.

## Read first

- `AGENTS.md`, `CLAUDE.md`, `docs/apps/Aresium.md`; in `docs/apps/aresium/`: `dashboard-and-graph.md`,
  `categories-and-sorting.md`, `names-and-search.md`, `storage-and-engine.md`
- The drafts: `15-not-counted-in-month`, `16-not-counted-savings`, `17-not-counted-transfers` and `18-layout-graph` in
  `~/empire-ios/drafts/aresium-app-store/aresium-layouts/screens/`, and `../NOTES.md`. Take content and order from them, and
  build with the app's own pieces.

## Build

### 1. Savings & investing always exists

A fund purchase left in Not sorted counts as spending. So this category becomes always there, like Own transfers.

- `PhoneCategoryList.sortingIDs` always contains it, once. In Settings → Categories its row stays, with a tick that can't
  be taken off, so it can still be renamed. Like Own transfers, it is no longer offered as an extra category.
- **Don't insert it into the stored list.** An empty list means "no categories chosen yet", and the first-run screens
  depend on that (`hasChosenCategories`, `waitsForCategories`). An entry somebody has stays, with its own name. Renaming
  without an entry may create one, and that alone must not count as having chosen.
- **People who had unticked it:** purchases waiting in Not sorted move there with the next sort, so past months show less
  spending. Make that sort run once after the update, even if the engine didn't change. Payments they moved elsewhere stay.
- **Links of money paid back are never lost to this.** A sort deletes a link when either end becomes a transfer
  (`removeTransferPaybacks`). The sort after the update, and every later automatic one, therefore leaves a payment with a
  link where it is; only the person's own move ends a link, as today. Test both ends, on the update and after a restore.
- **The export:** `LedgerExport.validate` refuses a payment in a category that isn't chosen. Accept this one, also as an
  extra category on an old payment; otherwise the app writes exports it can't restore. The set of transfer categories that
  paybacks use (`transferCategoryIDs`) includes it too. No new store version. The export gets the next schema number, so that an older
  build says it can't read the file instead of calling it damaged; every older schema still restores.

### 2. "Not counted" at the end of each month

- As in draft 15, on Current and a month's page, on both sides, below the categories and Cash. Only rows with payments in
  that month; without any, no heading. Not on Overview.
- **The numbers**, positive and in the second ink:
  - Savings & investing: paid in minus taken out, "Paid in, not spent". If more was taken out, the difference with
    "Taken out, not earned".
  - Own transfers: the larger of the two sums, out or in, "Between your accounts". A transfer seen from both accounts
    counts once.
- No engine change: these payments are already in `dashboard.transactions`, with `categoriesIn` and `incomeBuckets` empty
  (read in `buildDashboard`, not run: check it with the first test). PayPal's own side of a transfer is dropped before
  that, so only the bank's side shows.
- A row opens the month's list, as drafts 16 and 17: out and in together, signed, in ink, the account's name in the second
  line. A payment opens its page, and Change category works there, on the long press and for a selection.
- **Trap:** a change for several payments allows one direction only (`batchSelected` refuses otherwise). With both ticked,
  Category is off and one line says why.
- **Search** finds them by name. They stay out of `PaymentNameGroup.rows`, `amounts` and `months`, which the name's totals
  read: keep them beside these, and show them on the name's page under "Not counted". A name with nothing else opens too.

### 3. The month's result

One small line under the total, as in draft 18: "€2,664 received · Result +€897"; on the Income side "€1,767 spent ·
Result …". Income minus expenses from `store.totals`, so linked money paid back is respected. Months only, also a month's
page. A running month says "Result so far" / "Ergebnis bisher". Second ink, no red or green, no arrow, no tap.

### 4. A search field for categories

- In Settings → Categories, and in the window that changes a category (`RecategoriseSheet`, one payment or a selection):
  `SearchField`, matching with `NameSearch.matches`, on the shown name and the category's original name in both languages.
- In the change window only from 12 categories on, and without opening the keyboard. The picked one stays visible.
- **No match:** New category takes over the typed text. Typing "Rent" already brings back the built-in one that way.

### 5. When only a few categories are ticked

- **The sorting (`QuickSortCard`) shows first what Aresium would choose itself**, also if that isn't ticked, marked as a
  suggestion. One tap ticks it and sorts the card. Undo takes both back (today it only brings removed categories back).
- The suggestion is the engine's own: the dry run behind the picker's numbers (`categoryCounts`) already sorts the waiting
  payments with every default category. Take a card's most frequent result. Run it when the sorting opens, not with every
  dashboard. No suggestion, no tile.
- **On the picker**, at the top: "Use the 15 that fit" / "Die 15 passenden verwenden", while some category that fits
  isn't ticked, also when others are. The question on Done stays for a list with nothing ticked.

### 6. Readable names in light mode

- The names in the change window's and the sorting's tiles and in the payment page's chip are written in ink, as in the
  dashboard's rows. Icons, outlines, fills and bars keep their colours.
- The income green as text (heading, amounts) becomes #12784A in light mode, as in the drafts (4.7 to 1 on the wall). Graph
  lines and bars keep the bright one. Overview's average line takes the second ink.
- At least 4.5 to 1 for each, also on tinted tiles. Dark and red mode keep their look.

### 7. Larger text

- Heading and total stand below each other when they don't fit side by side. An amount is never cut, and no heading breaks
  inside a word; also in the lists, on the payment's page, in the new section and the result line.
- Fewer labels under the graph when they would touch. Category names wrap. In the tiles the icon never lies on the text.

## Settled: do not re-open

- The large layouts, the accounts and the chooser are not decided. Build none of it, and nothing that stands in its way:
  "Not counted", the result and their numbers are pieces of their own that take a month, not parts of `StartPage`.
- Savings & investing is always there, also where that lowers past months' spending: it is the right number. The build's
  What to Test says so.
- A payment counts by the direction it went. Transfers count in no total.
- The words "Not counted" / "Nicht gezählt" (already in the catalogue) and "Result" / "Ergebnis".
- The quiet grey for side notes and the expenses' red stay as they are, apart from the average line.

## Out of scope

Learned rules (386 and 388), a search field in the sorting, searching amounts and texts, new tour steps. Don't run
`scripts/aresium-engine.sh`.

## Tests

- **Savings & investing:** unticked before, with purchases in Not sorted: after the update spending falls by exactly their
  sum and everything else is equal. Nothing chosen yet: the first-run screens still come. Renamed, with and without an
  entry. Export and restore with payments in it and no entry, also as an extra category; exports of every older schema.
- **Not counted:** both sides of a transfer, only one side, more taken out than paid in, an empty month. Income, expenses,
  fixed costs, averages and name totals are the same before and after part 2.
- Moving a payment out of Own transfers and back; importing a later file afterwards; a selection with both directions.
- The result with money paid back, in a loss, in a running month. The suggestion: not ticked, ticked, none; Undo.
- Contrast computed from the palette for each changed text.

## Done when

- `bash scripts/test-unit.sh Aresium` passes, and `--all` once at the end.
- **Machine rule:** only one Xcode build or test run at a time on this Mac. Look at `uptime` and for running `xcodebuild`
  first, and wait if one runs. Own simulator, named after this brief.
- Screenshots `build/387-*.png` of every changed screen in German and English, light, dark and red, on the iPhone 17 and
  17e; the start screen, a list, a payment and the sorting also at the largest normal and the largest accessibility size.
- `scripts/strings.py check` shows 0 problems; the topic files describe the new behaviour.

**For the reviewer, where harm would stay silent:** the totals after part 1, an export that can't be restored, a name's
totals that include transfers.

## Final message

As in `AGENTS.md`, plus: the totals before and after part 1 on the made-up data, the contrast table, and where you left
the drafts.
