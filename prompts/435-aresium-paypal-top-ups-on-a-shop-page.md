# 435: Aresium, PayPal top-ups on a shop's page say what they are (and the engine bundle after aresium PR18)

Status: building since 2026-12-10 (aresium main fe09907 carries PR18, PR20, PR21, PR22; empire-ios PR46 merged as e666265)
Branch: `claude/435-paypal-top-ups` · Worktree: `../empire-ios-435-paypal-top-ups` · Builder: a Claude agent on Opus
(a small screen-wording change plus one engine export; the look is Claude's, and the review comes from Codex)

## Goal

A person who imports both their bank's file and PayPal's sees, on a shop's page (for example a subscription paid
through PayPal), the bank's lines that moved the money into PayPal under "Not counted", labelled only with "Own
transfers · VR Bank". The owner read that as "your subscription wasn't counted", which isn't true: the PayPal purchase
is the counted expense. After this brief such a row says what it is, so the page reads right: the subscription counts
once, as an expense, and its top-ups are visibly the same money on its way through PayPal (owner, 2026-12-10: the
subscription is an expense, so it must show as one at least once).

## Read first

- `AGENTS.md` and `CLAUDE.md` (always), `docs/apps/Aresium.md` and its topic file for name pages
- `Aresium/Aresium/Screens/NameScreen.swift` (the "Not counted" section, brief 387), `Aresium/Aresium/Model/NotCounted.swift`
  (`NotCountedPayment.line()`), `Aresium/Aresium/Model/PaymentRename.swift` (`NamePage`, `NameWording.summary`),
  `Aresium/Aresium/Model/ShopIdentities.swift` (`shopSnapshot`: the one engine call that already batches the name keys
  and the card-statement checks, `nameKeys(input, lines:)`)
- aresium: `src/engine/sorting/transfers.ts` (`isPaypalBankLine`, the PayPal rule and its date window),
  `src/engine/paypal.ts` (`isPaypalBankFunding`), `src/engine/source.ts` (which PayPal rows the dashboard leaves out)

## Build

1. **Engine bundle.** Refresh it from aresium main with `scripts/aresium-engine.sh` (it carries aresium PR18: a card
   descriptor such as `SHOP* PRODUCT` now joins its plain `SHOP` on a name page, and the currency-code fix). Run the
   Aresium tests on the new bundle before anything else and fix what the engine change breaks in the app, if
   anything. Note in the PR what changed for the app's name pages.
2. **Tell a PayPal top-up apart, in the engine.** Add to the engine's answer the app already asks for its names (the
   batch with the card-statement checks) one flag per payment: money out on a bank account that the engine's PayPal
   rule treats as the bank side of a PayPal purchase (`isPaypalBankLine`, money out). Reuse the engine's own checks;
   never copy the PayPal name patterns into Swift (CLAUDE.md: a service's logic is never copied into the app). This is
   an aresium change: its own small PR there (made-up data, a test), merged by the lead, then the bundle refresh of
   step 1 again. Check first with made-up rows whether PayPal's own funding rows ("Bankgutschrift auf PayPal-Konto")
   ever reach a name page; the dashboard leaves them out (`source.ts`), so likely not: say what you found.
3. **The row.** In a name page's "Not counted" section, such a payment's second line reads **"PayPal top-up · the
   purchase counts"** (German **"PayPal-Aufladung · der Einkauf zählt"**) in place of "Own transfers · VR Bank". The
   tile, the amount and the tap stay as they are. Every other not-counted row stays as it is. The month pages' "Not
   counted" rows (brief 387, `NotCountedSection`) stay unchanged.
4. Strings through the catalogs (`scripts/strings.py sync`, the German, `check` 0 problems).

## Settled: do not re-open

- The PayPal purchase stays the counted expense; the top-up stays an own transfer, not counted (the engine's rule).
  Only the wording on a shop's page changes.
- Money moving from PayPal back to the bank keeps today's line (it isn't a top-up).
- No new heading or explanation box; the row's second line carries it.

## Out of scope

- The fixed-cost finder, the page's display name after a join (it shows the newest spelling), the 946 € gap, the
  receipt preset's learned category (`learnedCategory(for:)` asks the engine with partial keys on purpose; a known
  limit from aresium PR18's review).

## Done when

- `bash scripts/test-unit.sh Aresium` passes (shared Mac: before every test run wait until no other test suite runs
  and the 1-minute load is below 20, with the gate script the lead gives you), with tests for the
  flag (a PayPal bank line out → top-up; a PayPal payout in, a normal bank payment, a PayPal export row → not) and for
  the row's text in both languages.
- A made-up sample shop page with a PayPal purchase and its top-up, on the simulator: `build/435-*.png`, English and
  German, light and dark, and the largest text size.
- One PR in empire-ios (and one in aresium for step 2), not merged.

## Final message

Files changed in each repo, the exact test summary lines, what changed for name pages with the new bundle, the
screenshots' paths, anything doubtful.
