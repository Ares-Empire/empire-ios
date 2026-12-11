# 426e: Accounts break over statements that don't add up, plus three small fixes from PR52

Status: merged on main e8ebc12 (empire-ios PR53, 2026-12-11; aresium PR27 820ae3c, deployed)  
Branch: `codex/426e-import-breaks` · Worktree: `../empire-ios-426e-import-breaks` · Engine branch: aresium `codex/426e-statement-problems` in `../aresium-426e-statement-problems` · Model: `gpt-6.2-sol`, effort `high` (tight brief on a reviewed contract; store format change, full review after)  
Review: full review (both families), run by the lead

## Goal

Accounts never shows a carried balance as known across days whose bookings may be incomplete. Today a CAMT or MT940
statement that skipped a booked entry, or whose total doesn't match its closing balance, gives no balances, and
Accounts carries an earlier anchor straight across it as a known "bank" balance (limit L1 of empire-ios PR52). If a
bank's every statement has a booking type the reader skips, that wrong balance stays forever. After this, the reader
reports such statements, the import record keeps a marker with their days, and Accounts breaks there.

## Read first

- [AGENTS.md](../AGENTS.md), [CLAUDE.md](../CLAUDE.md), [Aresium](../docs/apps/Aresium.md) and
  `docs/apps/aresium/storage-and-engine.md`.
- For part 1: aresium's `AGENTS.md` (in its worktree).
- [426c brief](426c-engine-integration.md), its design note at the end (statement balances as evidence) and empire-ios
  PR52's known limits (L1 is this brief).
- The places below were mapped from the code on 2026-12-11; line numbers are approximate.

Do not start reviews or other agents; the lead runs them. Stay within `empire-ios` and `aresium`, each in its own
worktree. Never commit or push.

The Mac is shared. Before every test suite (`scripts/test-unit.sh`, `xcodebuild test`, also a quick rerun) run, as one
command, `bash ~/.claude/capacity/quiet-gate.sh 3600` and start only when it returns 0. Never run two suites at once.
A simulator launch failure under load is not a result: re-run. Prefer `-only-testing` while iterating.

## Build

**Part 1, aresium (engine readers), first:**
1. Per-statement problems. `src/engine/readers/camt.ts` (statement loop ~:147, `clean` ~:150, unreadable entries
   ~:156, currency ~:168, reconciling ~:187-197) and `mt940.ts` (statement per `:20:` ~:110, `:60F:`/`:62F:`
   ~:120-126, unreadable `:61:` ~:133-136, reconciling ~:168-182): report every statement that has a **problem**:
   - `skippedBooked`: a booked entry was skipped (unreadable amount or date, other currency). Pending/info/future
     entries (PDNG, INFO, FUTR) and MT942 lines are not booked and are not a problem.
   - `mismatch`: the statement has both an opening and a closing balance and opening + entries ≠ closing.
   A statement without an opening or closing balance and with nothing skipped is not a problem (CAMT.054 and some
   CAMT.052 files never carry balances; all their bookings were read). Classify every early `continue`/exit of both
   reconcile loops explicitly and list them in the report.
2. Shape: add `statementProblems?: StatementProblem[]` to `BankFile` (`src/engine/types.ts`), each
   `{ reason: 'skippedBooked' | 'mismatch', firstDay?: string, lastDay?: string }` (days `YYYY-MM-DD`). The days are the
   statement's whole period: CAMT `FrToDt` when present, else the opening and closing balance dates (MT940: the
   `:60F:` and `:62F:` dates), always widened to cover the statement's own readable booking days. Leave both absent
   only when no day is known. Absent or empty list = no problem; don't emit an empty list (keeps today's fixtures).
   `BankFile.skipped` stays as it is.
3. ZIP files: `archive.ts` `readArchive` (~:63-66) concatenates the members' `statementProblems`.
4. Tests: in `bank-readers.test.ts` pin for both readers: skipped booked entry (problem, days = period), skipped
   pending entry (no problem), mismatch (problem), no closing and nothing skipped (no problem), a period from `FrToDt`,
   a period from balance dates only, a ZIP with two members. Update the `.expected.json` fixtures only where a fixture
   really has a problem statement, and name each change and why.
5. `npm run typecheck`, `npm test`, `npm run engine`. The engine's own Accounts code needs no change beyond the break
   reason (part 2, item 4); say if aresium's web balance line (`accountDayClosings`) also carries across a problem
   statement (report only, don't change it).

**Part 2, empire-ios (app):**
1. Refresh the bundle: `bash scripts/aresium-engine.sh ../aresium-426e-statement-problems` (never edit the bundle).
   Swift `BankFile` (`EngineTypes.swift` ~:65-108) decodes `statementProblems`.
2. **Store, amend V10 in place** (`PhoneStore.swift`, `LedgerSchemaV10.ImportRecord` ~:2180-2218, and `LedgerImport`
   in `PhoneImports.swift` ~:4-14): add the marker as one optional day range, e.g. `balanceBreakFirstDay` /
   `balanceBreakLastDay` (both nil = no problem; both set otherwise; first ≤ last). One range per import: the union of
   all its problem statements' days. **No V11, no new migration stage:** V10 has never been in an uploaded build
   (build 34 = b17b501 saved V9; V10 landed after it in 62e30ab), so no device has a V10 store. V9→V10
   (`migrateImportsAndBalances`) gives every migrated import no marker. Update the rule in
   `docs/apps/aresium/storage-and-engine.md` (~:22, "a model change always adds the next version, never edits one in
   place") with the exception: a version that no uploaded build has saved may still be amended; V10 was amended for
   426e.
3. Import (`PhoneBackend.importFiles` ~:400-446, `PhoneImports.add` ~:107-258): set the marker from the file's
   `statementProblems`, for the account the import's bookings are filed under (one account per import today, limit L2).
   The range is the union of the problem days and the import's own booking days for that account. A problem without
   days (no period, no balance dates, no readable booking: rare) fails closed: the range runs from the account's
   earliest stored booking day to the import day (the import day alone if the account has none). **A file whose every booked entry was skipped still records
   an import with its marker** (today `add` returns early at ~:112 without a record when there are no transactions).
   A re-import of the same file (all bookings already known) records the marker on its own record too.
4. Accounts break: add a break reason (e.g. `unreliableStatement`) to the engine's `BalanceBreak` reason union
   (`phone-ledger.ts` ~:4-24; the engine never reads the reason, every break blocks alike) and the Swift enum
   (`EngineTypes.swift` ~:361). `PhoneLedger.enginePhoneLedger` (`CountedPayments.swift` ~:211-247) adds one break per
   marked import over its range, for its account, whether the import is included or left out.
5. Backup (`LedgerExport.swift`, schema 12, unreleased like V10: amend it, no schema 13): export and restore the
   marker; schema 12 without the keys restores with no marker; schemas below 12 restore with none (~:1036). Restore
   validation (`validateImports` ~:290-315) refuses a half-set range, first > last, or a malformed day, with
   `invalidExport`.
6. Import summary: `BankFile.skipped` is decoded but shown nowhere. `PhoneImportResult` (`PhoneBackend.swift` ~:33-77)
   carries the count of skipped booked entries and `ImportWording.summary` (~:104-115) adds one plain sentence when it
   is above 0 (e.g. "3 bookings in this file couldn't be read."; plural rules via the strings catalog). Wording only,
   no new view.
7. **PR52 low #1, payback refusal text.** `Paybacks.validateStored` (~:173-184) throws `LedgerError.invalidExport`,
   correct for restore (`LedgerExport.swift` ~:248) but shown for a refused write as "This file is not an Aresium
   export…". Map it at the two write sites (`PaybackLedger.changePayback` ~:66, `changePaybacks` ~:209), not in the
   validator, to an error whose text says what to do: the link touches a payback that can't be read; remove that link,
   then try again. Pattern: `PaybackError` (`Paybacks.swift` ~:37-46). Update the pinning test (`PaybackTests.swift`
   ~:614-623).
8. **PR52 low #3, dead Retry in the batch window.** `SelectionCategoryChange` (`PaymentSelection.swift` ~:277-316):
   a `.changed` refusal is not noted, so Retry calls `save()` again with the same stale revision forever; the same for
   New category in that window (`handleCategoryOptionsError` defaults to false, `CategoryWindow.swift` ~:161-164).
   Copy `TransactionDetailStore`'s fix: `needsEditorReload` (~:70), `recordSaveError` (~:115-118),
   `handleCategoryOptionsError` (~:120-124), `canRetrySave` (~:151-153), `retrySave` (~:327-334): one Retry reloads
   the selection and rebinds; it does not save on its own. Mirror `CategorySideTests` `oneRetryReloadsAfterAStaleCategoryOptionEdit`
   (~:228) for the batch window (the batch test ~:254 checks only the refusal).
9. **PR52 low #4, rebinding without re-reading.** `categoryOptionsChanged` (`PaymentSelection.swift` ~:289) takes the
   dashboard's revision but keeps the old `summary` (a `let`, ~:221). Re-read summary and revision from one read, as
   `TransactionDetailStore.categoryOptionsChanged` (~:133-142) does with `phone.transactionDetail(id:)`; if the read
   fails, keep the old revision so Switch refuses and Retry (item 8) reloads. Test: a ledger change between the option
   edit and the reload is shown, not silently adopted.
10. Tests (Swift): a CAMT statement with a skipped booked entry between an earlier and a later anchor gives no known
   balance on any day of its period (pin a skipped entry on the period's first day and on its last day); a mismatch
   statement likewise; a statement with nothing skipped and no closing carries as today; a file with all entries
   skipped records a marked import with 0 new bookings; a re-import keeps the break; V9→V10 migration gives no
   marker; backup round trip with the marker (schema 12), schema 12 without the keys, schema 11; restore refuses the
   three bad ranges; the import summary sentence (0, 1, several).

## Settled: do not re-open

- The 426b/426c engine contract, the duplicate matcher, statement balances as anchor evidence only (reviewed SAFE).
- A problem statement never gives evidence; this brief only adds the break.
- Amending V10 and backup schema 12 in place (reasons above).
- L2 (one account per file), L3 (chart lines, 426d), L4 (non-EUR CAMT) stay as they are.

## Out of scope

The look of every row, sheet and preview (426d), the tour, store screenshots, aresium's web balance line.

## Done when

- aresium: typecheck, `npm test` all pass, `npm run engine`; every fixture change named.
- empire-ios: `bash scripts/test-unit.sh Aresium` passes; `python3 scripts/strings.py check` 0 problems (new English keys
  listed; the lead writes German); the app builds.

## Final message

As in AGENTS.md: per item what changed and which tests pin it, the reader exits and how each is classified, fixture
changes, test counts, anything unresolved.
