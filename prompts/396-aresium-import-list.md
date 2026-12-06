# 396: Aresium, the import list: every import can be deleted

Status: draft v4 after the council on section 2b (`docs/reviews/2026-12-06-aresium-import-list-2b.md`): add and mark;
ready for the build
Branch: `codex/396-aresium-import-list` · Worktree: `../empire-ios-396-import-list` · Model: gpt-6.2-sol, xhigh (intricate data and deletion from a tight brief; mac-capacity OK 2026-12-06)
Review: full review (deletes data, new store version)

## Goal

Today one wrong import (the wrong file, the wrong account, someone else's file) can only be undone by deleting all of
Aresium's data. After this brief, Settings lists every import: when, which file, which account, what it brought. Any
import can be **deleted**: its payments go, except those another import also has. The owner's idea (2026-12-05). It goes
into 1.0 because it can only record imports made after it ships. **Leaving an import out of the numbers** (the idea's
second half) comes as an update: this brief records what it will need.

## Read first

- `AGENTS.md`, `CLAUDE.md`, `docs/apps/Aresium.md`, `docs/apps/aresium/storage-and-engine.md` (store versions, export),
  the council records `docs/reviews/2026-12-06-aresium-import-list.md` and `…-import-list-2b.md` (section 2b)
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
  `importedAt`, `earlier` (Bool), `newCount`, `alreadyCount`, `markedCount` (what the file brought when imported, section
  2b). New model `DeletedImport` (the attempt id of a deleted import, section 2b).
- `Payment` gains `importIDs: [UUID]` (imports that contain it: by key, by alias, by section 2b's match, or by the
  person's answer), `aliasKeys: [String]` and `checkAgainst: [String]` (section 2b). All default to empty. Every
  membership names one payment; there are no "possible" memberships.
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
  Counts stay as they are today, except that a row section 2b adds is new (and marked) instead of already there.
- A file of which no row could be read makes no record. A file whose every row was already there makes one (0 new).
- PayPal files the same, with the PayPal account.

### 2b. Same day and amount: match what is clearly the same, add and mark the rest (owner, 2026-12-06; council 2026-12-06)

Today a bank row that matches no stored key takes one free slot of its `BankBookingGroup` (the account's stored bank
payments with the same day, rounded cents and currency that no key of the whole file matches), in file order, and is
dropped silently. When the two are different payments (the Café/Books case) a payment is lost; with two formats of one
account the wrong row can take the slot and a payment is stored twice. The groups, their rounding and day cut,
bank-only candidates, the whole-file key reservation and the first-occurrence rule for a key repeated inside the file
stay exactly as they are. What changes is what happens inside a group. Nothing is ever held back: every readable row is
either a stored payment or added.

**Aliases.** `Payment` gains `aliasKeys: [String]`: keys of rows that were found to be this payment. They are reserved
and matched exactly like the payment's own key, over the whole file, before the groups are built. So importing the same
file again matches by key or alias and never repeats a decision.

**Inside a group** (rows without a key or alias match; candidates = the group's stored payments not reserved by the
file), each candidate taken at most once:
1. **Same payment, quietly**, when no veto applies and one of these holds, preferring the strongest:
   (a) both carry the same end-to-end reference (the `EREF:` segment of a CSV text, CAMT's `EndToEndId` where the
   engine's row keeps it in `raw`; ignore "NOTPROVIDED"; don't change the engine for it), or both carry a balance after
   booking and they are equal;
   (b) the counterparty IBANs are equal;
   (c) after stripping SEPA reference segments (`EREF:`, `MREF:`, `CRED:`, `IBAN:`, `BIC:`, `ABWA:`, `SVWZ:` labels and
   what follows each up to the next label) and placeholders ("(no description)", "NOTPROVIDED"), and folding (lowercase,
   no diacritics, letters and digits only), one text contains the other and the shorter has at least 6 characters, or
   one counterparty name contains the other.
   **Veto:** both counterparty IBANs present and different, or both counterparty names present and neither folded name
   contains the other. Ties go to the lowest `sequence`.
   The row is not added; its key becomes an alias key of that payment; the record's id joins its `importIDs`; it counts
   as already there.
2. **Added and marked:** every other row of a group that still has candidates is added as a new payment of the import,
   with `checkAgainst: [paymentID]` = the candidates no row took. It counts as new, and also in the record's
   `markedCount`.
3. Rows of a group without candidates are added as today.

**Marks.** A marked payment counts in the totals like any payment. Its import's result says "42 new · 3 already there ·
1 to check", and the open marks are shown wherever imports happen and on the dashboard until answered (section 8). The
person sees the new payment beside every candidate still stored, and answers in one save (rolled back on failure):
- **Different payments, keep both:** the mark is cleared.
- **Same payment, remove this copy** (the person taps the stored one): refused if one import already contains both as
  separate rows (both payments' `importIDs` share an id). Otherwise the copy is deleted under section 4's rules for one
  payment (its receipts unjoined and waiting again, its paybacks and fixed-cost marks dropped; the confirmation says a
  category or name given to the copy goes); its key and aliases become aliases of the stored payment; its `importIDs`
  join the stored payment's; every other mark that named the copy names the stored payment instead; the stored payment
  leaves `checkAgainst` of the other marked payments of the same import (one-to-one); a mark left with no candidate is
  cleared.
- **Later:** nothing changes.

The record's counts (`newCount`, `alreadyCount`, `markedCount`) are what the file brought when imported and never
change ("marked at import"); open marks are counted live.

- **Retry:** if the attempt's record exists, the save got through: `add` changes nothing and returns the record's counts,
  and a due follow-up runs. A deleted import's attempt id is kept as a tombstone that `add` refuses, and `ImportStore`
  drops the attempt, so a Retry can't bring a deleted import back.
- **Every save** of an import, an answer or a deletion rolls the context back when it fails (the restore's pattern), so a
  failed change is never saved later by another.

### 3. Earlier imports

When the store opens (first thing in `load`) and inside the restore's save: each payment with no import of either kind
joins its account's "Earlier imports" record (found or made, `earlier = true`) in `importIDs`. Idempotent, one save. The
list pins it to the end with the date range of its bookings.

### 4. Deleting

- `deletionPlan(import)` (may await the engine) returns, with the batch token it was made at:
  - payments that go: no other import has them;
  - payments that stay because another import has them;
  - what goes with those deleted: categories set by hand, own names, joined receipts (they wait again), payback links,
    fixed-cost marks (dropped);
  - payments in other imports whose category changes when sorted without the deleted ones (a dry run of the sort).
- `deleteImport(import, plan)` refuses when the token changed (the screen makes a new plan and asks again); it checks
  again after any await. Otherwise in **one save**: the import's id leaves `importIDs` of every
  payment; payments with neither left are deleted; receipts joined to them are unjoined (no `unjoin` save; the receipt
  keeps its own category); deleted ids leave every receipt's `declined`; `paidFrom` naming them is cleared; payback
  links to them are removed from every surviving payment; fixed-cost marks anchored on them are dropped; deleted ids leave
  every `checkAgainst` (a mark left empty is cleared); an account left with no payments goes with its earlier record;
  the record goes and its attempt id is kept as a tombstone (section 2b); a `PendingFollowUp` for a sort is saved.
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

Export schema 11: an `imports` list (the record's fields), and `importIDs`, `aliasKeys` and `checkAgainst` per payment.
Tombstones are not exported.
`validate`: every payment has at least one import; every id a payment names is listed, unique, of the payment's account;
every record's account exists; ids are unique; an alias key equals no payment's key and no other alias; `checkAgainst`
names stored bank payments of the same account and booking group.
Follow-ups are not exported. Older schemas restore without imports; section 3 makes the
earlier records inside the restore's save.

### 8. Screens (structure here; the look is Claude's, after the data)

- Settings → Your data on this iPhone → **Imports**, next to Receipts. Newest first, "Earlier imports" last. A row: date
  and time, file name, account, the bookings' date range, and "When imported: 23 new · 12 already there", with "1 marked at import" when there were marks.
- An import's page: the same facts, its open marks (section 2b) and "Delete import…".
- The check after an import (section 2b): "Is this a payment you already have?", subline "Same day and amount, but the
  name or description differs." One mark at a time with "1 of 3": "In this file" (the new payment) beside "In Aresium ·
  from <file>, <date>" for every candidate still stored (day, amount, counterparty, payment text, "—" for a missing
  part); "Different payments, keep both", "Same payment, remove this copy" (on a candidate), Later.
- Open marks, counted live: on the import result, on the Import screen and on the dashboard ("2 payments to check"),
  until answered. No bulk answer in 1.0.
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
- A payment stays while another import has it; deleting removes only payments no other import has.
- Older payments: one "Earlier imports" entry per account.
- Leaving out comes as an update after 1.0, built on a single read boundary (council 2026-12-06; owner, 2026-12-06:
  release early, improvements as updates).
- A row matched only by day and amount is never dropped silently any more (owner, 2026-12-06). Clearly the same payment
  joins quietly; the rest is added and marked for the person to check: add and mark, not hold back, and no bulk answer
  in 1.0 (council 2026-12-06, `docs/reviews/2026-12-06-aresium-import-list-2b.md`).
- Deleting data gets a full review.

## Out of scope

- Leaving out, a single read boundary, deleting a single payment.
- Better duplicate detection for bank files of different formats, beyond section 2b; changes to the engine's readers.
- The look of the screens (Claude, next step).

## API

None.

## Done when

- `bash scripts/test-unit.sh Aresium` passes, with tests that fail on today's code for the reason they name:
  1. a populated V8 store on disk (made by the V8 schema in the test) opens as V9 with every payment in its account's
     earlier record;
  2. Café/Books: the second file's Books row (same day and amount as the stored Café, another name) is added and
     marked against Café; "Different payments, keep both" clears it; deleting the first file then removes Café and
     keeps Books;
  2b. section 2b: a realistic pair of one account's payments as a VR-style CSV (references in the text, no name on card
     rows) and as CAMT, imported in both orders with an overlap, marks nothing and stores each payment once; Books
     before Café in another format takes Café by match and marks nothing; the veto (two different names) marks; "Same
     payment, remove this copy" moves key, aliases and imports, retargets marks naming the copy, and the same file
     imported again then matches by alias; the merge is refused when one import has both; a Retry of a saved import
     changes nothing; a deleted import's Retry is refused; a failing save leaves nothing staged; aliases and marks
     survive export and restore;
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
- On your simulator: the list, an import's page, the check after an import and the confirmation, in German, as
  `build/396-*.png` (structure only).

## Final message

As in `AGENTS.md`: files changed, the exact build and test summary lines, what is missing or doubtful. Also list every
place that deletes or rewrites a payment id after your change, and why each is safe.
