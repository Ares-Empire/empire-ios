# 426a: Counted payments, import leave-out, and ledger V10

Status: merged 2026-12-10 (PR51, 62e30ab)  
Branch: `codex/426a-counted-payments` · Worktree: `../empire-ios-426a-counted-payments` · Model: `gpt-6.2-sol`, effort `high` (settled contract, with a full review after the build)  
Review: full review (both families), run by the lead before integration with Accounts

## Goal

In Imports, a person can leave a file out and take it back in without losing bookings or edits. Give every financial reader the same answer about which bookings count. Establish and review the store and backup format before joining the Accounts engine.

## Read first

- [AGENTS.md](../AGENTS.md), [CLAUDE.md](../CLAUDE.md), [README.md](../README.md), [development](../docs/DEVELOPMENT.md), [Aresium](../docs/apps/Aresium.md), and the storage, payback, receipts and Cash, dashboard, and messages topics linked there.
- [Council record](../docs/reviews/2026-12-10-aresium-leave-out-accounts.md), especially items 1–6, balance evidence in item 9, and the known limit.
- Under `Aresium/Aresium/Model/`, start with `PhoneStore.swift`, `PhoneLedger.swift`, `PhoneImports.swift`, `LedgerExport.swift`, `PhonePickerWork.swift`, `PhoneBackend.swift`, and `ImportPresentation.swift`. Use the reader table below for the other entry points.

Do not start reviews or other agents; the lead runs them; stay within the two repos named (`empire-ios` and `aresium`). This package changes `empire-ios` only.

The Mac is shared: before every `scripts/test-unit.sh` or `xcodebuild test`, wait until no other `xcodebuild test` runs
(`pgrep -f 'xcodebuild.*test'`) and the 1-minute load average is below 20, checking once a minute. Never run two suites at
once. Prefer `-only-testing` runs while iterating; the full suite once at the end.

## Build

1. **Store and export.** Freeze `LedgerSchemaV9` and add V10. Store a required `isLeftOut` flag on each import, default `false`. Store an optional account anchor as an ISO closing day and signed EUR cents. Use one validator for typed edits and schema 12 restore. Require exact cents and a valid day, and reject a future date when accepting a new edit. The record and validator land here. The editor lands in 426c/426d.

   Record the inclusive booking-date span of physically removed rows per account and currency in the same save as deletion. Keep disjoint spans distinct. Membership loss alone creates no deletion gap, and merging two copies of one booking creates no gap. Retain the gap under the stable account ID if deletion removes the account record, so a later import can find it. Export those detached gaps without manufacturing account rows. Overlapping date ranges alone do not prove a gap filled.

   Keep bank closing evidence with its supplying import and payment. On new and overlapping imports preserve the source’s running-balance observation, including a balance supplied by an included copy of a booking first read elsewhere. Carry evidence with the correct booking when an alias moves or copies merge. Drop the deleted import’s evidence. For legacy canonical balances without an identifiable supplier, retain the original set of possible suppliers and use the observation only while that entire set remains included. Never let a change to the primary key or a shrinking membership set prove where a balance came from.

   Export schema 12 carries all stored payments, import flags, membership, anchor and gap records, and balance evidence. Require the flag in 12. Schemas 1–11 restore with all imports included and no typed anchors or deletion gaps. Preserve the pre-11 Earlier imports path. Keep V9 provenance decoding failures distinct from empty legacy provenance. Assign Earlier imports only during a known legacy upgrade or pre-11 restore. Recover an interrupted legacy assignment only with affirmative evidence of that migration. An empty or corrupt payload alone is insufficient. Report malformed provenance in Imports, omit affected bookings from the projection, and prevent an invalid export. Healthy bookings still build Numbers.

2. **Admission and readers.** Implement `PhoneLedger.countedPayments()` and a revision-bound `CountedPayments` value only the ledger can construct. A booking enters once if at least one valid live membership refers to an included import. Reuse this rule in previews and commits. Replace unqualified raw payment access with a named all-stored ledger read and explicitly scoped ID lookups. Keep the financial projection and its supporting metadata on the ledger executor.

   | Reader | Scope |
   |---|---|
   | Dashboard, Result, Not counted, Cash, fixed costs, averages, day and month lists, sums, search and name groups | Counted projection. Fixed-cost marks stay stored and can become dormant. |
   | Automatic sorting, transfer evidence, merchant-rule rebuild, and legacy category-side backfill | All stored. Keep the original booking fields and existing protected category sources. Pass the included PayPal spans to sorting as specified below. |
   | Category picker counts, dry-run suggestions, and quick sort | Counted rows, with all-stored structural context where needed. Category deletion, move-all, side constraints, and explicitly confirmed whole-shop edits use all stored. Their confirmation counts must match their actual scope. |
   | Names and batch actions | Counted for a financial selection, its displayed bank name, and ordinary detail. All stored for the scope of a whole-shop rename and its confirmation count. Recheck selected IDs and revision at commit. Batch undo restores its existing edit fields and expires on a later save. |
   | Receipts and Cash | Automatic matching, including on save and import follow-up, uses all stored. Manual join and cash-source choices offer counted candidates and recheck at commit, including the fallback path. Receipt detail can resolve a stored join to an omitted booking and explain its status. The financial input omits a receipt joined to a left-out booking. A saved `paidFrom` pointing to an omitted withdrawal stays saved. Pass its unchanged preference through routine edits and let Cash use the engine fallback. Revalidate a newly selected source. |
   | Paybacks | Counted and engine-eligible candidates only. An effective category different from the stored category disqualifies the row. Use stored links for dormant reservations in single and batch capacity, and show dormant links for unlinking. Validate the proposed complete link graph with the same all-included checks as restore, in both write paths, before saving. |
   | Storage summary, first-run eligibility, backup, import recount and duplicate review | All stored. Keep Settings and Imports reachable with everything left out. Derive a separate active summary for empty financial views. |
   | Widget and local messages | Widget and review amounts use the committed dashboard. Review account membership comes from that same counted revision. Import-reminder history records actual successful file reads, including duplicate-only reads. A toggle is no import event. |

3. **Import operations and plain screens.** Extend `PhoneImports.swift`, `PhoneBackend.swift`, `ImportPresentation.swift`, and `ImportHistoryScreens.swift`. Implement an idempotent set-by-ID operation and a live transition count, such as “2 of 5 payments leave the numbers.” The denominator is distinct members; the numerator is the before/after admission difference. Show the reverse count on take-back. Keep original import statistics. Retry of the same attempt preserves its flag. A new import defaults to included and can reactivate an existing booking without duplicating it.

   Extend deletion preview to distinguish **deleted**, **retained and counted**, and **retained only outside the numbers**, including which rows newly leave. Add revision-bound merge confirmation. Show discarded edits and links, receipt unjoins including reappearing provisional spending, cash-source changes, fixed-cost marks, re-sort category and payback-link changes, and any typed balance lost with an account. Plan sorting against the prospective state even if no booking is physically removed. Apply the confirmed destructive effects in the same save and revision check. If anything changes, refresh the plan and ask again. Continue to show duplicate checks for retained files.

4. **Commit and publish.** Keep the existing save revision, date, language, preferences, and engine cache key. Carry one committed revision through dashboard, search, details, pickers, widget, and month-review membership. An old answer or selection cannot publish or write after admission changes. Retire queued and pending superseded month reviews, then replan from the new snapshot. Clear or replace the old widget snapshot under the publication gate and request a WidgetKit timeline reload. Recover display state from the committed ledger if publication fails. Restore succeeds at the ledger save. Report a later sorting or refresh failure separately, without inviting a second restore into a populated store.

## Settled: do not re-open

- **Record, What stands and items 3, 5, 6.** One boundary, V10, schema 12, and explicit coverage gaps. Bad provenance has an Imports problem state and never silently becomes Earlier imports.
- **Items 1 and 2.** Automatic work uses all stored bookings. Hand choices use counted candidates. PayPal coverage changes the financial category through the shared engine. A toggle preserves stored categories, receipts, and links.
- **Items 4 and 7–10.** Pass the information needed for omitted months, a single cutoff, typed points, and reliable closings. Accounts arithmetic and chart eligibility belong to 426b.
- **Record, For the owner.** Both features ship in one update. The lead reviews this package before joining Accounts. The shorter tour design comes first.

## Out of scope

Accounts UI, styling, the starting-balance editor, engine source or bundle changes, and tour edits. Use plain screen structure for the import operations and their confirmations.

## API

In-process JSON through `EngineTypes.swift` and `AresiumEngine.swift`. Mirror this contract in Swift. The contract test can use a stub answer while the checked-in bundle is still old. 426c connects the new bundle and removes any legacy adapter path needed to exercise 426a independently.

- `DashboardSourceInput.transactions` carries **admitted original bookings**, with stable `accountId`, ISO booking date, original signed amount and currency, `categorySource`, and existing metadata and links. Add stable `id` to `SourceCategory` for category decisions independent of language. Keep standalone receipts and Cash, and retain an admitted join’s `paymentId`. Omit a receipt with a left-out join. Pass the existing `today` as the inclusive cutoff.
- Optional `phoneLedger` carries `importSpans: {accountId, source, firstDay, lastDay, isIncluded}[]`, `excludedPaymentIds: string[]`, `transferContext: (TransferPayment & {id: string})[]` for all stored structural evidence, and `accounts: {id, typedBalance?}[]`. `source` is `bank` or `paypal`. Spans are inclusive min/max booking dates per valid import using its member rows, including duplicate-only imports. Omit empty spans. Keep spans separate. `typedBalance` is `{day, cents, currency: "EUR"}`.
- `phoneLedger.balanceObservations` carries `{accountId, paymentId, day, cents}[]` for admitted EUR observations with included provenance. Keep conflicting observations distinct. `phoneLedger.balanceBreaks` carries `{accountId, firstDay, lastDay, reason}[]` for known EUR gaps, with `reason` one of `leftOutBooking`, `deletedBooking`, `leftOutBalance`. Pass actual statement order only when the file establishes it. The sort bridge passes all sorting rows and optional `phoneCoverage: {today, importSpans}`.
- 426b adds `Month.coverage: "leftOut" | "normal"`, `categoryChangedPaymentIds`, `suspendedPaybacks: {from, to}[]`, and `accounts` to the phone dashboard. `accounts` has the latest and monthly projections specified in [426b](../../aresium/prompts/426b-accounts-engine.md). Missing additive fields remain decodable with the old bundle. Until integration, the old bundle path receives admitted bookings and only live payback links so expected suspensions do not enter its error path. Restore checks use the full retained ledger, never that live projection.

## Done when

- `bash scripts/test-unit.sh Aresium` passes. Extend `PhoneStoreTests` and `ImportHistoryTests` for V9→V10, the known legacy migration and every readable backup version, schema 12 round-trip, a missing schema 12 flag, malformed membership, save failure, and post-save refresh failure. Check that the app restores its own export and refuses restore over a fully left-out ledger.
- Test sole and shared membership, Earlier imports, duplicate-only re-import, same-attempt retry, merge and all three deletion outcomes. A stale preview cannot write. Confirm a left-out booking’s receipt can become provisional on deletion and that the preview says so. Verify deletion gaps survive last-account deletion, export, restore, and re-import under the same account key. Verify an included copy without a balance cannot lend credibility to a balance supplied only by the omitted copy.
- In `PhoneCountingTests`, `PhonePickerBatchTests`, `NameSearchTests`, `FixedCostLedgerTests`, `BatchChangesTests`, `ReceiptJoinTests`, `CashTests`, `PaybackTests`, and `PaybackGroupTests`, pin actual amounts and IDs before leave-out, while left out, and after take-back. Include automatic matching of a receipt saved while its exact booking is omitted, rejected manual join and Cash choices, an unchanged dormant `paidFrom`, dormant reservations at both ends of a payback, single and batch writes rejected by all-included validation, and all-stored shop confirmation counts with counted selected IDs.
- Add a source audit for raw payment fetches **and** raw value accessors outside ledger maintenance. In `WidgetTests` and `MessageTests`, hold an old dashboard or review across a toggle and prove it cannot publish or schedule from mixed revisions. Check the bridge payload with separate PayPal spans, a duplicate-only covering file, and a known gap.
- On the owned simulator, exercise the plain leave-out and take-back controls, confirm all three deletion outcomes, and recover from all imports being left out via Settings. Save `build/426a-imports.png` and `build/426a-delete-preview.png`. Use made-up data.

## Final message

As in [AGENTS.md](../AGENTS.md). Include files changed, exact commands and summary lines, new English strings, contract cases exercised with a stub or the current bundle, and any unverified behavior.
