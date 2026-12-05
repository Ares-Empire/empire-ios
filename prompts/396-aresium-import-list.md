# 396: Aresium, the import list: every import can be deleted or left out

Status: draft, design before a council (not to be built yet)
Branch: `codex/396-aresium-import-list` · Worktree: `../empire-ios-396-import-list` · Model: chosen after the council
Review: full review (deletes data, new store version)

## Goal

Today one wrong import (the wrong file, the wrong account, a file of someone else's) can only be undone by deleting all
of Aresium's data. After this brief, Settings lists every import: when, which file, which account, how many payments were
new and how many were already there. Any import can be **deleted** (its payments go, except those another kept import
also has) or **left out** of the numbers (everything stays, nothing of it counts). The owner's idea (2026-12-05). It goes
into 1.0 because it can only record imports made after it ships.

## Read first

- `AGENTS.md`, `CLAUDE.md`, `docs/apps/Aresium.md`, `docs/apps/aresium/storage-and-engine.md` (store versions, export)
- `PhoneLedger.swift`: `add` (the "already there" check: key match, then the bank fallback by day, cents and currency,
  `BankBookingGroup`), `export`, `restore`, `unjoin`, `forgetPaidFrom`, `deleteReceipt`, `hasPayments`
- `PhoneBackend.swift`: `importFiles`, `load`, `restore`; `PhoneStore.swift`: `LedgerSchemaV8`, `LedgerMigrationPlan`,
  `LedgerSchemaCurrent`; `LedgerExport.swift`: schema 10, `decode`, `validate`
- `PaybackLedger.swift` (`linkedPayments`, `removeTransferPaybacks`), `PhoneFixedCostMarks.swift` (`FixedCostExclusion`
  anchors), `BatchLedger.swift` (`batchSnapshot`, `undoBatch`), `PhonePickerWork.swift` (`cachedDashboard`, `sort`)
- `PhoneScreens.swift`: `PhoneSettingsSection`, "Your data on this iPhone"

## Facts (checked 2026-12-06)

- Payments don't record their import; the file name is stored nowhere. `ImportFile` holds name and data only.
- A payment in two overlapping files is stored once: key `account␟source␟externalId`, and for bank files a fallback that
  matches a stored payment of that account by day, cents and currency. The fallback only counts the match; it does not
  say which stored payment matched.
- `add` saves once per file. Sorting and receipt joining save separately after it.
- There is no way to delete a single bank payment today. Things that point at a payment id: `Receipt.paymentID`,
  `Receipt.declined`, `Receipt.paidFrom`, payback links (`paybackData`, both directions), `FixedCostExclusion.anchor`
  (checked in the export's `validate`), batch undo snapshots. Not keyed by payment id: learned rules, shop names,
  payment names (per merchant), category sums, the widget, messages (account ids and dates only).
- Payments are read with `payments()` in about 35 places (ledger, paybacks, messages, batches, names, receipts).

## Design

### 1. Store version V9

- New model `ImportRecord`: `id` (UUID, unique), `account` (the `Account.id`), `fileName` (String, nil for earlier
  imports), `importedAt` (Date), `earlier` (Bool), `counted` (Bool, default true), `newCount`, `alreadyCount` (what the
  file brought at the time; shown in the list).
- `Payment` gains `importIDs: [UUID]` (default empty): every import that contained it.
- V9 is a full copy of the models plus these (the repo's rule), with a lightweight stage from V8.

### 2. Recording an import

- `add` takes the file's name and creates the record in the same save as the file's new payments. New payments get the
  record's id; every stored payment the file had already gets it added as well.
- For that, the "already there" check names the stored payment it matched. A key match gives it. The bank fallback
  takes, within each (account, day, cents, currency) group, stored payments the file's keys don't match, in stored order
  (`sequence`), each at most once per file. The counts stay exactly as they are today.
- A file of which no row could be read makes no record. A file whose every row was already there makes one (0 new).
- PayPal files the same, with the PayPal account.

### 3. Earlier imports

At every open of the store (in `load`, before the sort) and after a restore: each payment with no import joins its
account's "Earlier imports" record (found or made, `earlier = true`, `importedAt` = the open's time). Idempotent, one save;
it does nothing once every payment has an import. The list shows it as "Earlier imports" with the date range of its
payments.

### 4. Counting

- A payment counts while at least one of its imports is counted.
- Left-out payments are as if they were not there for everything the person sees: numbers, months, lists, search, the
  graph, the widget, messages, fixed costs, paybacks and own-transfer pairing, receipt matching. They stay in the store
  with everything done on them, and come back as they were when the import counts again.
- Structure, so no reader is missed: `payments()` goes away. The ledger has `allPayments()` (the store as it is: the
  "already there" check, export, restore, delete, batch snapshots) and `countedPayments()` (everything else). Every
  current call site picks one, and the brief's final message lists each with the reason. When nothing is left out,
  `countedPayments()` costs nothing extra.
- Leaving out or counting again re-sorts and reloads like a batch change.

### 5. Deleting

- Two steps in the ledger. `deletionPlan(import)` says what would happen: payments that go (only this import has them),
  payments that stay (another import has them), and what the person did on those that go (categories set by hand, own
  names, joined receipts, payback links, fixed-cost marks), with the store's revision.
- `deleteImport(import, plan)` refuses if the revision changed (the screen makes a new plan and asks again). Otherwise, in
  one save: the import's id leaves every payment; payments left with no import are deleted, and with them: a joined
  receipt is unjoined as `unjoin` does (it waits again and takes back the category it gave), `paidFrom` is forgotten
  (`forgetPaidFrom`), payback links on other payments that point at them are removed, fixed-cost exclusions anchored on
  them move to another payment of the same key or go; the record goes; an account with no payments left goes, with its
  earlier record. Then the backend sorts, refreshes, reloads the dashboard and the widget.
- Learned rules, shop names and payment names (per merchant) stay.
- No undo: the confirmation says what goes. Importing the file again brings the payments back, not what was done on them.

### 6. Export and restore

Export schema 11: an `imports` list (the record's fields) and `importIDs` per payment. `validate`: every id a payment
names is listed and of the same account; nothing listed twice. Older schemas restore without imports, and section 3 then
makes the earlier records.

### 7. Screens (structure here; the look is Claude's, after the data)

- Settings → Your data on this iPhone → **Imports**, next to Receipts. Newest first: date and time, file name (or
  "Earlier imports" with its date range), account, "23 new · 12 already there", a mark when left out.
- An import's page: the same facts, a switch "Count in the numbers", and "Delete import…".
- Delete asks with the plan, for example: "23 payments are deleted. 12 stay, because another import has them too. Also
  gone: categories you chose on 3 of them, 1 name. 1 receipt waits for its payment again." Delete (destructive), Cancel.

## Settled: do not re-open

- The owner's idea: a list of imports, delete or leave out (2026-12-05). It replaces a plain undo of the last import.
- A payment stays and counts while a kept, counted import has it; deleting removes only payments no other import has.
- Older payments: one "Earlier imports" entry per account.
- Deleting data gets a full review.

## Questions for the council

1. Is the membership right as `Payment.importIDs`, or should it be a join model or a list on the record? Think of size,
   migration, export, and an import that runs while a deletion is planned.
2. The bank fallback's attribution: can picking "the next stored payment of the group" ever attach an import to the wrong
   payment in a way that a later deletion then removes or keeps wrongly?
3. Is every reference to a payment covered when one is deleted? Is anything left that a later export's `validate` would
   refuse?
4. Leaving out: is "as if not there" for every reader right, and is the `allPayments` / `countedPayments` split the
   structure that keeps it right? Which readers are unclear (paybacks between a counted and a left-out payment, receipts
   joined to a left-out payment, own transfers across accounts, sorting)?
5. What is the smallest version that still gives the owner a way out of a wrong import in 1.0? Is leaving out worth its
   cost in 1.0, or should it come as an update?
