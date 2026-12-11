# 426c: New engine in the app, Accounts data, month status and typed balances

Status: merged on main 61ec54e (empire-ios PR52, 2026-12-11; aresium PR26 89d1852)  
Branch: `codex/426c-engine-integration` · Worktree: `../empire-ios-426c-engine-integration` · Engine branch: aresium `codex/426c-statement-balances` in `../aresium-426c-statement-balances` · Model: `gpt-6.2-sol`, effort `high` (settled contract on both sides; integration work, full review after)  
Review: full review (both families), run by the lead

## Goal

The app runs the reviewed 426b engine. Numbers, averages, the widget, reviews and the Accounts data all follow the
engine's month status and counted bookings; typed balances can be set and cleared through the store; checked CAMT and
MT940 statement balances become Accounts evidence. After this, only the look (426d) is missing for the update.

## Read first

- [AGENTS.md](../AGENTS.md), [CLAUDE.md](../CLAUDE.md), [Aresium](../docs/apps/Aresium.md) and its storage-and-engine topic.
- For part 1: aresium's `AGENTS.md` (in its worktree).
- [Council record](../docs/reviews/2026-12-10-aresium-leave-out-accounts.md) (Corrected).
- [426a brief](426a-counted-payments.md) and its PR (empire-ios PR51): the known limits and the "For 426c" lines.
- The engine contract: aresium `prompts/426b-accounts-engine.md` → API, and aresium PR25's known limits.
- The design note at the end of this brief: balance evidence and statement balances.

Do not start reviews or other agents; the lead runs them. Stay within `empire-ios` and `aresium`, each in its own
worktree. Never commit or push.

The Mac is shared: before every `scripts/test-unit.sh` or `xcodebuild test`, wait until no other `xcodebuild test` runs
(`pgrep -f 'xcodebuild.*test'`) and the 1-minute load average is below 20, checking once a minute. Never run two suites
at once. A simulator launch failure under load is not a result: re-run. Prefer `-only-testing` while iterating.

## Build

**Part 1, aresium (engine readers), first:**
1. `src/engine/readers/camt.ts` and `mt940.ts`: set `balanceChecked: true` on every booking of a statement that has
   both an opening and a closing balance and whose running total matched the closing. Today `closing === undefined ||`
   also emits computed balances without a closing, so an unparseable skipped entry gives wrong running balances that
   already feed the existing balance line (`accountDayClosings`). Publish computed balances only when they are checked;
   otherwise none. Pin both readers (checked, no closing, mismatch) and say in the report which fixtures change and why.
2. `npm run typecheck`, `npm test`, `npm run engine`; the all-included comparison as in 426b, with every difference named.

**Part 2, empire-ios (app):**
1. Refresh the bundle: `bash scripts/aresium-engine.sh ../aresium-426c-statement-balances` (never edit the bundle).
2. Swift DTOs and engine calls match the 426b contract exactly: `Month.coverage`, `overview.barMonthKeys` (look up by
   key in `byMonth`, never by position: 426b's known limit), `categoryChangedPaymentIds`, `suspendedPaybacks`,
   `accounts` incl. `error`, `BankTxn.balanceChecked`. Remove the legacy compatibility path and its new-bundle
   detection (426a review #25); one engine, one path.
3. Validate payback links from stored data. Restore checks the whole graph. A write checks the touched payers and
   targets, and a new or raised link also requires two live candidates. Unlinking skips link validation. Engine
   diagnostics describe the live count and do not refuse writes or restores.
4. Month status everywhere: Numbers, averages, current-month choice, widget selection, month reviews and messages use
   the engine's month status and bar months; a left-out month never shows as a zero month.
5. Numbers' Accounts row and Result open the same month route (data and navigation only; the row's look is 426d).
6. Typed balances: store methods to set and clear an account's typed balance through the 426a validator, revision-
   checked; the dashboard rebuilds. No editor UI (426d).
7. The payment detail and the category editor use the engine's effective category (`categoryChangedPaymentIds` / the
   dashboard's category), not the stored PayPal category (426a review #19).
8. Accounts error state: the app shows Accounts as unavailable (data state only) and keeps Result; never a crash or a
   blank Numbers.
9. End to end through JavaScriptCore: cent cases (Result + attributed adjustments = booked change), the revision
   cases, a checked CAMT statement giving an Accounts anchor, an unchecked one giving none, and backup round trips
   (schemas 11 and 12 restore, then the dashboard builds).

## Settled: do not re-open

- The 426b contract and the 426a store/backup format (both reviewed SAFE).
- Balance evidence: anchors fail closed; the duplicate matcher's two tiers; statement balances are anchor evidence
  only, never matcher input (design pass, 2026-12-10).
- `balanceByDay` still ends at the last Result month (426b known limit); Accounts runs to today.

## Out of scope

The look of every new row, sheet and preview (426d), the tour (waits for the owner), the store screenshots.

## Done when

- aresium: typecheck, `npm test` all pass, `npm run engine`; comparison differences named.
- empire-ios: `bash scripts/test-unit.sh Aresium` passes; `python3 scripts/strings.py check` 0 problems (new English keys
  listed; the lead writes German); the app builds; the sample dashboard opens in the simulator with Accounts data.

## Final message

As in AGENTS.md: per item what changed and which tests pin it, the comparison, test counts, anything unresolved.

## Design note: statement balances as evidence (design pass, 2026-12-10, §3)

Yes, as anchor evidence only, never as matcher input, and only when the reader marks the balance closing-checked.
- Readers (`camt.ts`, `mt940.ts` in the aresium engine) compute opening + cumulative amounts in statement order, only if
  booking dates don't decrease; if a closing exists the total must equal it. Gap: `closing === undefined ||` also
  emits balances without a closing.
- Attachment rule: the engine reader sets `balanceChecked: true` on every booking of a statement that has both opening
  and closing and whose sum matched. Each such booking carries its own running balance as
  `ImportBalanceEvidence(cents, suppliers: [attemptID], calculated: true)` (per booking, because `reliableDayClosing`
  needs an observation on every row of a day without `statementOrder`).
- Not matcher input: within-day order can differ between a CSV and a statement (false vetoes on every overlap).
- Legacy rows: stored CAMT/MT940 balances carry no flag and never become evidence; re-importing the file adds it.
- Sequencing: the reader flag is this brief's engine part. 426a (merged) has the Swift side; an absent flag means no
  evidence, which is today's behaviour.
