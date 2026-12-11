# Council: Aresium's import leave-out and the accounts page (brief 426), 2026-12-10

Subject: one design for two approved features that both decide which payments count: leaving an import out of the
numbers without deleting it, and the accounts page (balance per account without investments, and how the month's
Result relates to the change on the accounts). The design draft was written by Codex gpt-6.2-sol (high) against
empire-ios 27a312f and aresium 31da171; it stays local with the seats' full answers. A review council: money and
personal data on the phone, a new store version and export schema. It builds on the import-list councils of
2026-12-06 (`2026-12-06-aresium-import-list.md`, `…-2b.md`), which moved leave-out out of 1.0 for want of one read
boundary.

| Seat | Question | Model |
|---|---|---|
| Numbers | where would the design show a plausible but wrong number? | Claude Opus |
| Data | is the read boundary complete, and is stored data safe (migration, export, restore, races)? | Codex gpt-6.2-sol, high |
| Skeptic and goal | is it the smallest design that gives the owner what he asked, and should it ship as one update? | Claude Opus |

Blind round, then a cross-check on four named conflicts. About 50 minutes in all. Every seat: **Corrected**.

## What stands

- **One boundary:** `PhoneLedger.countedPayments()` returns a value only the ledger can make; a booking counts if at
  least one included import supplies it. Production financial reads take it; maintenance gets an explicitly named
  all-stored read; a test flags raw payment reads (SwiftData fetches and raw value accessors) outside ledger code.
- Store V10 and export schema 12; schemas 1–11 restore with every import included.
- The accounts balances and the month's reconciliation are computed in the engine, never copied into Swift.

## Resolved in the council

1. **Bank payments to PayPal are decided when the numbers are computed** (all three seats after the cross-check).
   Today the bank's top-up line is stored as an own transfer while one PayPal date span (earliest to latest row) covers
   it. Kept as stored, leaving the PayPal import out would remove every PayPal purchase from Expenses while its bank
   top-ups stay not counted: Result better than in any real state of the data, and the accounts equation still closes.
   Rule: coverage is the union of the included PayPal imports' date spans; a top-up outside coverage counts as spending;
   only own-transfer categories set by the PayPal rule are re-decided (a hand-set category stays); the stored sort uses
   the same coverage. This also changes today's numbers for anyone with a never-imported PayPal period: listed as an
   intended difference in the all-included comparison. The engine already computes `paypalTopUps` on every dashboard
   build, so this is one rule in one place.
2. **Automatic work (sorting, receipt matching) keeps running over all stored payments** (Numbers and Skeptic; Data
   preferred counted matching with persisted wake-ups). Restricting matching to counted payments double-counts a
   purchase: a receipt saved while its card import is left out waits and counts as provisional spending, and when the
   import is taken back in nothing matches it again. Over all payments, a receipt joined to a left-out booking leaves
   the numbers with it, and no deferred-work state or export field is needed. Choosing by hand (join, payback picker,
   cash source) offers only counted payments.
3. **Gaps are recorded from V10 on:** deleting an import keeps only its id today, so a typed-only account's history
   would silently miss the deleted months. V10 stores, per account, the booking-date span of removed rows.
4. **A month whose only covering import is left out** shows as left out and is skipped in averages and month bars (it
   would otherwise read "+€0" and pull the monthly average down).
5. **No Earlier-imports backfill outside the known legacy paths** (the V8→V9 upgrade, a pre-11 restore): unreadable
   memberships decode to empty and would otherwise put a left-out booking silently back in the numbers. Malformed data
   is shown as a problem in Imports; it does not blank the Numbers screen.
6. **Data's contracts go into the brief:** the reader table's missing and mixed readers (legacy category backfill,
   rename snapshot, receipt detail, batch selections); restore's success point is the ledger save, a later refresh
   failure is reported apart; dormant payback links stay visible for unlinking, keep their reservation in picker
   capacity, and every link write is validated against the all-included restore rules; rows whose computed category
   differs from the stored one stay out of the payback picker; one committed revision carries dashboard, widget,
   search, details and review scheduling (queued reviews invalidated, widget timeline reloaded); delete and merge
   previews name every effect (sort link changes, receipt unjoins, a typed balance lost) from the same revision.

For the accounts page (whenever it ships):

7. **One cutoff** for Result, balances and the reconciliation (a booking dated after today enters the month's Result
   today, and would be added onto a balance typed today).
8. **The reconciliation's last line is attributed, never a leftover:** Result differs from the booked euro change only
   by payback adjustments, receipt and cash entries, cash covered by receipts, and PayPal folding timing. The engine
   returns these parts, every fixture asserts the identity to the cent, and unattributed cents are a data error.
   Own transfers there is a signed net with "out" and "in" beneath it (Not counted keeps its gross figure, named apart).
9. **One unknown state, as drawn:** any break (no anchor, a bank closing that disagrees with the bookings, a booking
   held only by a left-out import, an uncertain same-day order, a recorded deletion gap, a date before the account's
   first included booking, a balance seen only in a left-out file) makes that account's earlier balance unknown; the
   page shows "change only, N of M known". Euros only, judged by each booking's currency. The absolute chart only for
   months where every listed account is known, otherwise the change line.
10. **A typed balance is today's booked balance by default** (date editable), as the drafts' notes advised; a past
    default would leave a lasting error that grows with each import on accounts with no bank balance to catch it.

## Known limit

- An account with only a typed balance cannot see gaps that left no record: imports deleted before V10 and months
  never imported. Its history is then wrong, and today's balance too if the typed date is earlier. The row's source
  line ("counted on from what you typed") stays as the hint.

## For the owner

- **One update or two:** two seats advised leave-out first, then the accounts page (the accounts calculation is where a
  miss shows a plausible wrong number and will take its own review rounds); one seat would ship both together after
  reviewing the boundary first. **Both ship in one update (owner, 2026-12-10).** So the read boundary and store V10 get
  their own full review before the accounts part is joined to them.
- The reconciliation's last line is "Counted differently" ("Anders gezählt"), one line with its non-zero parts
  beneath; account rows show the picked month's end with each account's change under its balance (owner, 2026-12-11).
- The tour's update waits for the shorter tour's design, so it is not rewritten twice.

## Outcome

**Corrected.** The boundary, the engine-side accounts calculation and V10 stand; the fixes change rules inside them.
General case (all seats): facts saved from all payments (a stored transfer category, one PayPal date span) and a
leftover line as safety net let left-out or missing data shape a believable number; the fix is to decide such facts
from the counted payments where the numbers are computed.
