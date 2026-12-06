# 396: Aresium, the import list: every import can be deleted

Status: draft v3.1: the owner's answers of 2026-12-06 are in (leaving out as an update; a same-day, same-amount match
with a different text is asked, section 2b); the plan check asked for a council on 2b (blockers applied in v3.1)
Branch: `codex/396-aresium-import-list` · Worktree: `../empire-ios-396-import-list` · Model: chosen at the start
Review: full review (deletes data, new store version)

## Goal

Today one wrong import (the wrong file, the wrong account, someone else's file) can only be undone by deleting all of
Aresium's data. After this brief, Settings lists every import: when, which file, which account, what it brought. Any
import can be **deleted**: its payments go, except those another import also has. The owner's idea (2026-12-05). It goes
into 1.0 because it can only record imports made after it ships. **Leaving an import out of the numbers** (the idea's
second half) comes as an update: this brief records what it will need.

## Read first

- `AGENTS.md`, `CLAUDE.md`, `docs/apps/Aresium.md`, `docs/apps/aresium/storage-and-engine.md` (store versions, export),
  the council record `docs/reviews/2026-12-06-aresium-import-list.md`
- `PhoneLedger.swift`: `add` (the "already there" check: key match, then the bank fallback by day, cents and currency,
  `BankBookingGroup`), `export`, `restore`, `unjoin`, `forgetPaidFrom`, `deleteReceipt`, `applySort`
- `PhoneBackend.swift`: `importFiles`, `load` and `refreshAfterSortingIfNeeded` (brief 395), `restore`;
  `ImportStore.swift`: `importBatch`, `attempted`, Retry; `PhoneStore.swift`: `LedgerSchemaV8`, `LedgerMigrationPlan`,
  `LedgerSchemaCurrent`; `LedgerExport.swift`: schema 10, `decode`, `validate`
- `PaybackLedger.swift`, `Paybacks.swift`, `PhoneFixedCostMarks.swift`, `EngineFixedCosts.swift` (a mark's id contains
  its anchor), `BatchLedger.swift` (the batch token: ledger identity and revision), `PhonePickerWork.swift` (`sort`,
  `cachedDashboard`), `DashboardStore.swift` (publishing to the widget), `PhoneCash.swift`, `PhoneReceipts.swift`
  (`matchWaitingReceipts`), `TransactionDetailStore.swift`
- `PhoneScreens.swift`: `PhoneSettingsSection`, "Your data on this iPhone"

## Facts (checked 2026-12-06)

- Payments don't record their import; the file name is stored nowhere. `ImportFile` holds name and data only.
- A payment in two overlapping files is stored once: key `account␟source␟externalId`, and for bank files a fallback that
  matches a stored payment of that account by day, cents and currency. The fallback only counts; it can't tell which
  stored payment a row is, and it can be wrong (the council's Café/Books case).
- `add` saves once per file; sorting and receipt matching save separately after it.
- No single bank payment can be deleted today. Things that point at a payment id: `Receipt.paymentID`,
  `Receipt.declined`, `Receipt.paidFrom` (a withdrawal or a cash-received entry), payback links (`paybackData`),
  `FixedCostExclusion.anchor` (checked by `validate`), batch undo tokens. Not keyed by payment id: learned rules, shop
  names, payment names, category sums, the widget, messages.

## Design

### 1. Store version V9

- New model `ImportRecord`: `id` (UUID, unique), `account` (the `Account.id`), `fileName` (nil for earlier imports),
  `importedAt`, `earlier` (Bool), `newCount`, `alreadyCount`, `askedCount` (what the file brought when imported, section
  2b). New model `ImportQuestion` (section 2b).
- `Payment` gains `importIDs: [UUID]` (imports that contain it: by key, by the same text, or confirmed by the person)
  and `possibleImportIDs: [UUID]` (imports whose row the person called the same payment when several candidates were
  left, section 2b). Both default to empty.
- New model `PendingFollowUp`: `id`, `kind` (sort; or sort and match receipts for an import's new payments),
  `importID` (optional), `createdAt`. Saved in the same save as the change it follows; deleted by the worker that did it.
- V9 is a full copy of the models plus these (the repo's rule), with a lightweight stage from V8.

### 2. Recording an import

- `ImportStore` gives every queued file an attempt id; Retry of the same attempt keeps it, a new file selection gets a
  new one. `add` takes the file's name and that id.
- `add` creates the record (id = the attempt id) in the same save as the file's new payments, plus a `PendingFollowUp`
  for the sort and receipt matching after it. If a record with that id exists already (a Retry after the save got
  through), section 2b's Retry rule holds: nothing changes.
- New payments and key matches get the record's id in `importIDs`. A row matched only by the bank fallback (a stored
  payment of its account with the same day, cents and currency that the file's keys don't match) follows section 2b.
  Counts stay as they are today, except that rows asked about (2b) count in `askedCount`, not as already there.
- A file of which no row could be read makes no record. A file whose every row was already there makes one (0 new).
- PayPal files the same, with the PayPal account.

### 2b. Same day and amount, different text: ask (owner, 2026-12-06)

Today a bank row that matches no key in the store takes one free slot of its `BankBookingGroup` (the account's stored
bank payments with the same day, rounded cents and currency that no key of the whole file matches; one slot per such
payment), in file order, and is dropped silently. When the two are different payments (the council's Café/Books case),
a payment is lost; with two formats of one file, the wrong row can take the slot and a payment is stored twice. The
groups, their rounding and day cut, bank-only candidates and the whole-file key reservation stay exactly as they are.
Inside each group, three passes replace "take the next slot":

1. **Same text.** Text is the pair (counterparty, payment text) of the row and the stored payment (`counterparty`,
   `text`), each folded for case, diacritics and whitespace, a missing one read as empty. Equal when both parts are
   equal and at least one is not empty. A row with the same text as a free candidate takes that candidate (the lowest
   `sequence` when several are equal): not added, counted as already there, the record's id in that payment's
   `importIDs`. Candidates taken are no longer free.
2. **Asked.** Each remaining row, while the group has free slots, takes one slot and becomes an `ImportQuestion` (new
   model in V9: `id`, `importID`, `account`, the row as the engine read it, `candidateIDs` = the group's candidates no
   same-text row took, `createdAt`), saved in the same save as the import's payments. Not added yet; counted in the
   record's `askedCount`.
3. **New.** Rows left when the slots run out are added as new payments, as today.

The record's counts (`newCount`, `alreadyCount`, `askedCount`) are what the file brought when it was imported. They never
change afterwards; open questions are shown live beside them. The import's result says "42 new · 3 already there ·
1 to check" and the question is asked right after the import (section 8): "1 payment has the same day and amount as one
already stored, but a different text", the file's row beside every live candidate. Answers, each in one save that
first checks the question still exists:
- **Different payment, add it**: if a payment with the row's key is stored by now (a later import), the record's id
  joins its `importIDs`; otherwise the row is added as a new payment with `importIDs` = the record, and a
  `PendingFollowUp` sorts it and matches receipts.
- **Same payment**: the row is dropped; the record's id goes into the candidate's `importIDs` (one live candidate) or
  every live candidate's `possibleImportIDs` (several).
- **Don't add it** (only when no candidate is left, below): the row is dropped.
Each answer deletes the question. Later answers nothing; open questions stay on the import's page in the list.

- **Retry:** if the attempt's record exists already, the save got through: `add` changes nothing and returns the
  record's counts, and the import's follow-up runs if it is still due. Questions are never made twice.
- **Deletion:** deleting an import deletes its questions. A deletion that removes a question's candidate removes that id
  from `candidateIDs` in the same save; a question with none left offers Add it / Don't add it. An account stays while
  any import record of it remains (a question may need it); it goes with its last record. The deletion plan counts
  questions as nothing to delete.

### 3. Earlier imports

When the store opens (first thing in `load`) and inside the restore's save: each payment with no import of either kind
joins its account's "Earlier imports" record (found or made, `earlier = true`) in `importIDs`. Idempotent, one save. The
list pins it to the end with the date range of its bookings.

### 4. Deleting

- `deletionPlan(import)` (may await the engine) returns, with the batch token it was made at:
  - payments that go: no other import has them, by key or possibly;
  - payments that stay because another import has them by key;
  - payments that stay only because another import possibly has them (same account, day and amount);
  - what goes with those deleted: categories set by hand, own names, joined receipts (they wait again), payback links,
    fixed-cost marks (dropped);
  - payments in other imports whose category changes when sorted without the deleted ones (a dry run of the sort).
- `deleteImport(import, plan)` refuses when the token changed (the screen makes a new plan and asks again); it checks
  again after any await. Otherwise in **one save**: the import's id leaves `importIDs` and `possibleImportIDs` of every
  payment; payments with neither left are deleted; receipts joined to them are unjoined (no `unjoin` save; the receipt
  keeps its own category); deleted ids leave every receipt's `declined`; `paidFrom` naming them is cleared; payback
  links to them are removed from every surviving payment; fixed-cost marks anchored on them are dropped; the record and its
  questions go; an account then left with no payments and no import record goes too (section 2b); a `PendingFollowUp`
  for a sort is saved.
- After the save: the sort runs (never the general receipt matcher), then refresh, dashboard and widget; the follow-up is
  deleted. A failing sort leaves it due (brief 395's path) and the deletion still counts as done.
- Learned rules, shop names and payment names stay. No undo: the confirmation says what goes.

### 5. Writes that must not bring deleted ids back

- The ledger refuses a cash entry whose `paidFrom` is neither a stored payment nor a stored cash-received entry (insert,
  edit, assignment), so a stale draft can't write a deleted id.
- Writes to `declined` drop ids that are not stored payments; receipt questions whose payment is gone are retired.
- Selections and batch changes drop or refuse ids that are no longer stored instead of failing with `invalidSelection`.

### 6. Sorting and the dashboard after a change

- `sort` takes the batch token with its snapshot; `applySort` refuses when it moved, and `sort` tries again with a new
  snapshot, at most three times in all. When it gives up, the import or deletion is still reported as done and its
  follow-up stays due.
- A dashboard built from an older revision is not published (to the screen or the widget) after a newer change.
- `load` runs the pending follow-ups after brief 395's sort, each through the same no-lockout path.

### 7. Export and restore

Export schema 11: an `imports` list (the record's fields, `askedCount` included), the open `questions` (section 2b), and
`importIDs` and `possibleImportIDs` per payment.
`validate`: every payment has at least one import; every id a payment names is listed, unique, of the payment's account;
every record's account exists; every question names a listed import of its account, and its `askedCount` matches.
Follow-ups are not exported. Older schemas restore without imports; section 3 makes the
earlier records inside the restore's save.

### 8. Screens (structure here; the look is Claude's, after the data)

- Settings → Your data on this iPhone → **Imports**, next to Receipts. Newest first, "Earlier imports" last. A row: date
  and time, file name, account, the bookings' date range, and "When imported: 23 new · 12 already there · 1 to check".
- An import's page: the same facts, its open questions (section 2b) and "Delete import…".
- The question after an import (section 2b): one question at a time with "1 of 3", the stored payment and the file's row
  side by side (day, amount, counterparty, payment text), the two answers, and Later.
- The confirmation shows the live plan in a few lines, for example: "23 payments are deleted. 12 stay, because another
  import has them. 2 stay because another file has a payment on the same day with the same amount. Also gone: categories
  you chose on 3 of them, 1 name. 1 receipt waits for its payment again. 4 payments in other imports are sorted again."
  Plus: the file itself stays where it is; importing it again brings the payments back, not what you did on them. For
  "Earlier imports": that this can remove years of bookings of this account. When nothing would be deleted: only the
  entry in the list goes. Delete (destructive), Cancel.
- Open screens after a deletion: a payment page whose payment is gone closes; a receipt page reloads (it waits again);
  selections drop deleted ids; pending undo offers for the store's old revision go.

## Settled: do not re-open

- The owner's idea: a list of imports, any import can be deleted (2026-12-05). It replaces a plain undo of the last import.
- A payment stays while another import has it, by key or possibly; deleting removes only payments no other import has.
- Older payments: one "Earlier imports" entry per account.
- Leaving out comes as an update after 1.0, built on a single read boundary (council 2026-12-06; owner, 2026-12-06:
  release early, improvements as updates).
- A row matched only by day and amount is never dropped silently any more: same text joins the payment, a different
  text is asked (section 2b; owner, 2026-12-06). A payment possibly in two imports (several candidates, answered "Same
  payment") still stays when one of them is deleted, and the confirmation says how many.
- Deleting data gets a full review.

## Out of scope

- Leaving out, a single read boundary, deleting a single payment.
- Better duplicate detection for bank files of different formats, beyond section 2b's text comparison.
- The look of the screens (Claude, next step).

## API

None.

## Done when

- `bash scripts/test-unit.sh Aresium` passes, with tests that fail on today's code for the reason they name:
  1. a populated V8 store on disk (made by the V8 schema in the test) opens as V9 with every payment in its account's
     earlier record;
  2. Café/Books: the second file's Books row (same day and amount as the stored Café, another text) is asked, not
     dropped; "Different payment, add it" adds it to the second import; then deleting the first file removes Café and
     keeps Books. The same row with Café's text (in other case and spacing) joins Café silently;
  2b. the three passes: a file of another format with Books before Café takes Café by text and adds Books (no
     question); a different-text row with a free slot is asked; past the slots it is added; a question answered "Same
     payment" with one and with several candidates; "Different payment, add it" after a later import stored its key
     joins that payment; a Retry of a saved import makes no second question; a question whose candidates were deleted
     offers Add it / Don't add it and keeps its account; deleting an import deletes its questions; a question survives
     export and restore;
  3. overlap: two files share payments; deleting either keeps the shared ones, deleting both removes them;
  4. one fixture with every kind of reference (a joined receipt, `declined`, `paidFrom` on a withdrawal and on a
     cash-received entry, paybacks in both directions, a fixed-cost anchor): after deleting, the export validates and
     restores, and the plan named each;
  5. a stale plan (an import, a sort or a batch change in between) is refused;
  6. an interruption after the import's save, then Retry, then one deletion removes everything;
  7. a crash between a deletion's save and its sort: the next `load` sorts; the receipt matcher doesn't rejoin the
     receipt that waits;
  8. deleting a PayPal file re-sorts the bank's PayPal lines, and the plan counted them;
  9. a stale sort result is not applied after a deletion; a stale dashboard isn't published;
  10. a cash entry with a deleted `paidFrom` is refused; one paid from a cash-received entry is accepted;
  11. schema 11 round trip; a schema 10 export restores with earlier records; malformed memberships are refused.
- `python3 scripts/strings.py check` says 0 problems.
- On your simulator: the list, an import's page, the question after an import and the confirmation, in German, as
  `build/396-*.png` (structure only).

## Final message

As in `AGENTS.md`: files changed, the exact build and test summary lines, what is missing or doubtful. Also list every
place that deletes or rewrites a payment id after your change, and why each is safe.
