# 386: Aresium, fixes from the check before the App Store

Status: draft (2026-12-03)
Branch: `codex/386-aresium-check-fixes` · Worktree: `../empire-ios-386-aresium-check-fixes`, from `main` after 382 is merged · Model: `gpt-6.2-sol`, effort `high` (many small places; one of them changes what the app remembers)
Review: full for 1 and 3 (stored data and export, the lock); the rest is read along. Save each part's diff as `build/386-part-<n>.patch`

## Goal

The app does what its words say: "Only this one" changes one payment, a PDF gets an answer, the lock also hides the
amounts from VoiceOver. The privacy file and the review notes are complete.

## Read first

- `AGENTS.md`, `CLAUDE.md`, `docs/apps/Aresium.md`; in `docs/apps/aresium/`: `categories-and-sorting.md`,
  `names-and-search.md`, `first-run-and-import.md`, `lock-widget-messages.md`, `dashboard-and-graph.md`
- `docs/APP-STORE.md`

## Build

### 1. "Only this one" teaches nothing

Today `PhoneLedger.changeBatch` saves the shop's rule before it asks, so later payments follow whatever the answer is: one
Lidl payment goes to Drugstore, "Only this one", and next month all of Lidl lands there.

- **No rule is written before the answer.** If the app ends first, the payment has moved and nothing was learned.
- **Three answers** where the shop has other payments that can move:
  - "All 12" / "Alle 12": moves them, and new ones follow.
  - "This and new ones" / "Diese und neue": the others stay, new ones follow.
  - "Only this one" / "Nur diese" (the cancel role): no rule is written, and an earlier one stays as it was.
- A selection gets the same: All, "These and new ones" / "Diese und neue", "Only these". Message and count as in the
  rename window: "With All, new payments from … go there too.", the changed ones counted in "All".
- **Also ask, without "All", where the app changes a rule silently today:** nothing can move, but the shop has a rule for
  another category or others set by hand in another one. Title: "Also new payments from …?" / "Auch neue Buchungen
  von …?".
- As today: without another payment or a differing rule it learns without asking; quick sort and a receipt's page teach;
  extra categories never do. The rename window already means its two answers this way and needs no third.
- **The trap:** `rebuildMerchantRules` turns every payment set by hand (`.manual`) into a rule again, after each engine
  change and each restore. So the payment has to remember that it teaches nothing: a new `CategorySource`, raw value
  `single`, treated like `.manual` everywhere except in learning (`keeps`, the reason line, validation, Undo). It stays
  `single` when its category is deleted and its payments move. A payment has it while the question is open; the first two
  answers make it `.manual`.
- **The saved rule wins over the replay.** Today the replay lets the newest hand-set payment overwrite a rule, so an old
  correction can silently take back a newer "All". From now on it only fills names (and shops) that have no rule, for an
  engine change and for a restore. Test: "Only this one" and "All" against an older hand-set payment that disagrees.
- **Stored data:** the source is stored as text, so the store needs no new version. **The export does:** schema 9; 1 to 8
  still restore. Payments set by hand before this update keep teaching: nobody can tell which were one-offs.

### 2. A PDF gets an answer

- The file picker (also the guide's) lets a PDF be picked, and Aresium takes one from the share sheet (`PhoneImportTypes`,
  the document types in `Info.plist`).
- Answer, in the import result's place: "Aresium can't read a PDF. Your bank also offers a file it can read." / "Ein PDF
  kann Aresium nicht lesen. Deine Bank bietet auch eine Datei an, die es lesen kann.", with the button "How do I get my
  file?" to the bank guide. No Retry.
- A PDF together with bank files: those are imported, the PDF is named below them with the same button.
- Its contents are never read. A shared copy is deleted like any shared file, also when it waited behind the lock. Keep
  `pdf` out of `ImportFileReader.extensions`, which also decides what can be dropped; drops stay as they are.
- **The reminder says what to import.** Replace "statements" / "Kontoauszüge" in its notification, its offer, its setting
  and the import's VoiceOver label: "Time for your bank's new file" / "Zeit für die neue Datei deiner Bank", "Import your
  bank's file to …" / "Importiere die Datei deiner Bank, …". The receipts' "waits for the bank statement" stays.

### 3. Nothing behind the lock for VoiceOver

The check found the whole dashboard with its amounts in the accessibility tree behind the lock screen, despite
`.accessibilityHidden(lock.isLocked)` in `ContentView`. The lock is a window of its own (`LockWindow`).

- While locked, hide the app's window and everything presented in it from accessibility, and make the lock window modal.
  Do it in `LockWindow` together with `isLocked`, not after an animation. Remove the old modifier once this is proven.
- Cover: launch while locked, coming back locked with a payment's page open, "Forgot the code?", and unlocking (everything
  is back at once).
- **"Forgot the code?" closes every window behind the lock.** After the deletion only `path` and `day` are reset
  (`ContentView`, where `holder.state` leaves `.open`). Also close quick sort (it can come back showing an old payment
  group), an open payment, Add cash (its Save then does nothing, without a word), the receipts' sheets and a category
  window. Test: each open while everything is deleted; afterwards only the empty start screen shows.
- **Proof:** a unit test that walks the windows' accessibility elements, locked and unlocked; and AXe's `describe-ui`
  before and after the change, saved as `build/386-lock-*.txt`. Locked, it lists only the lock's elements.

### 4. The uptime call

`Model/PickerTiming.swift` calls `systemUptime`, also in the release build, and the privacy file gives no reason for it.
Measure with `ContinuousClock`. The check in `docs/APP-STORE.md` uses `nm -u`, which can't see Objective-C selectors: add
a search of the binary's method names. Show that it finds the call in a release build before the change and not after,
app and widget.

### 5. The review notes (`docs/APP-STORE.md`)

382 rewrote them. Still missing, as a text for App Review beside the TestFlight one:

- Plainly: no bank connection, no money moved, no financial advice; only files the person picks, all on the iPhone.
- Excel and ZIP among the files it reads.
- A made-up bank file to attach: the tour's (`TourData.vrBankCSV`), written out once and kept in the repo.
- No marketing address for Aresium (both roots lead to a login page); support is `https://aresium.de/kontakt`.
- Close the open point about the places file in `docs/apps/Aresium.md`: the address answers.

### 6. Small ones from the check's part B

- **Graph labels.** On the check's screenshots every label starts about 4 pt right of its point, whatever its width ("6",
  "11", "Nov"). Centre it under the point in `SeriesChart`, for days and months; the first and last stay inside.
- "Receipt saved. It belongs to a bank payment and counts once." / "Beleg gespeichert. Er gehört zu einer Buchung und
  zählt nur einmal."
- "Off: the banks' names show. Yours are kept." / "Aus: Die Namen der Banken stehen da. Deine bleiben gespeichert."
- Import → "Choose receipt photo" / "Belegfoto auswählen", also where the receipts page names that button.
- The guide's Consorsbank entry says Aresium can't read Excel. Keep only the part about the PDF; CSV stays the advice.

## The owner decides (the lead asks before the start)

1. The third answer, "This and new ones" / "Diese und neue". Advice: yes. Without it, only "All" teaches.
2. To take a shared PDF, Aresium has to appear in the share list of every PDF on the iPhone. Advice: yes, that is where
   people first try it.

## Settled: do not re-open

- Not in this brief, from part B: taking an import back, the failed import's first line, searching texts and amounts,
  the guide's web address, cash shown twice, the list's lower edge, the tour's length, the small display points, the
  sorting offer's "From 1 name".
- Version 1.0 belongs to the release. Category suggestions, colours and large text are 387's.
- Rules stay per name, not per direction (388 says why). "All" counts and moves what it does today.

## Never change

Payments already sorted, stored rules, the store's version; the lock's Keychain item, marker file and timing.

## Tests

- "Only this one", then a later file: it follows the old rule or the built-in list. The same after a changed engine
  version, and after export and restore.
- Each answer, with and without an earlier rule, for one payment and a selection of two shops; Undo after each; the app
  ended while the question is open.
- Exports of every older schema restore with the same rules; one with `single` restores.
- A PDF picked, shared, shared while locked, and together with a CSV; the shared copy is gone afterwards.
- The lock's test from part 3.

## Done when

- `bash scripts/test-unit.sh Aresium` passes, and `--all` once at the end.
- **Machine rule:** only one Xcode build or test run at a time on this Mac. Look at `uptime` and for running `xcodebuild`
  first, and wait if one runs. Own simulator `codex-386`.
- The three answers, the PDF answer and the lock tapped through; screenshots `build/386-*.png` in both languages and looks,
  the question also at the largest text size.
- `scripts/strings.py check` shows 0 problems. The topic files and the tour's words match the new behaviour.

**For the reviewer, where harm would stay silent:** a place that treats `single` unlike `.manual` (a later sort overwrites
the payment, a restore refuses the export), and a tree that is empty in the test but not on screen. Before the release,
VoiceOver needs one try on a real iPhone.

## Final message

As in `AGENTS.md`, plus: every use of `.manual` and what it does with `single`, existing tests you changed, the two
`describe-ui` results, and the release check's output before and after.
