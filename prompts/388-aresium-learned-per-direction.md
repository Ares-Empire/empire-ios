# 388: learned categories per direction

Status: draft (2026-12-03)
Two parts, in this order. Model for both: `gpt-6.2-sol`, effort `high` (the design is fixed here; the care goes into stored data)
- **A, the engine:** repo `aresium` · Branch `codex/388-learned-per-direction` · Worktree `~/aresium-388-learned-per-direction`. Can run beside 386.
- **B, the app:** repo `empire-ios` · Branch `codex/388-aresium-learned-per-direction` · Worktree `../empire-ios-388-learned-per-direction`, from `main` after 386 and A are merged.

Review: full for both (stored data, the export, and a wrong category shows no error): finders of both families, findings checked by the other

## Goal

What Aresium learns about a name counts for the way the money went. Today a rule belongs to the name alone. Made-up
example: lunch is paid to the employer, "Beispiel GmbH", and sorted into Eating out. The next salary follows, and
correcting the salary would move the lunches too. Both must stop, while money back from a shop that was sorted into
Clothes still lands in Clothes.

## Read first

- `aresium/AGENTS.md`; `src/engine/sorting/sort.ts`, `shop-identity.ts`, `shop-matcher.ts`; `LedgerSettings.learned` in
  `src/engine/ledger-dashboard.ts`; `web-ledger.ts` (the website already stores `{spend?, income?}` per name)
- `empire-ios`: `AGENTS.md`, `CLAUDE.md`, `docs/apps/aresium/storage-and-engine.md`, `categories-and-sorting.md`. In
  `Aresium/Aresium/Model/`: `PhoneStore`, `PhoneLedger`, `BatchLedger`, `ShopIdentities`, `PaymentNames`
  (`rebuildMerchantRules`), `PaybackLedger` (`unchooseWithUndo`), `PhoneReceipts` (`learnShop`), `LedgerExport`,
  `AresiumEngine`

## The design

**The input.** A value in `learned` is either a category id, as today, which counts both ways, or `{spend?, income?}`.
`learn` writes the side of the payment's amount and keeps the other; without an amount it writes both.

**Which rule counts for a payment:**

1. A rule for its own direction: the exact key, then the first valid key of the same shop, as today within that
   direction. An exact rule for a removed category still blocks the others.
2. Only without one, the other direction's rule, in two cases:
   - It names a transfer category (Savings & investing, Own transfers): counts both ways.
   - **Money back:** the payment is money in, and the same shop has money out on the same or an earlier day, in the same
     currency, of at least this amount. If the built-in list finds an income category (by a salary word, for example),
     that wins, also when it isn't ticked: then the payment waits in Not sorted.
3. Apart from transfer categories, money out never follows a rule for money in. Everything else goes on as today: built-in
   list, shop code, places, Not sorted. An amount of 0 takes the spending side, then the other.

What stands before learned rules today (Trade Republic's own types, PayPal, paired transfers) stays there.

**Own categories' sides, and "also for money in":** they take no part in this. They say where a category is offered, and
that stays so. If they opened the other direction, one refund put into Eating out would bring the salary case back. A rule
learned from money in may name a spending category, and then counts for money in.

**The question after a correction** counts and moves exactly the payments the new rule would take. Get them from the
engine: sort with the new rule and take the shop's payments that then land in the new category. No second copy of the
fallback in Swift. So correcting a salary moves the other salaries and no payment out; correcting a shop takes its
refunds along. Payments set by hand, `single` ones (386) and structural ones stay out, as today.

**Not chosen: strict per direction, as on the website.** Simpler, but a refund from a shop the built-in list doesn't know
would wait in Not sorted until sorted once. Today it is right by itself.

## Build

### A. The engine

- The design above in `sort.ts` and `learn`. Flat maps give exactly today's results: the website calls the same function
  with them, and pushing `main` deploys it.
- `eval/sorting/own-data.ts` accepts exports up to schema 10, the source `single` (counted as set by hand, not learned
  from) and Savings & investing without an entry in the list. It is already behind at schema 7.

### B. The app

- **Bundle** the new engine with `scripts/aresium-engine.sh`. If brief 383 (Trade Republic) isn't in the app yet, it comes
  along; check that the Swift side passes what its rules read.
- **Store: the next schema version.** A rule gets an optional spending and an optional income category. The old field
  becomes optional and stays: filled, it means "not divided yet" and counts both ways. So it is its own once-only marker.
- **Dividing old rules, once,** after opening and before `rebuildLearnedKeys` or any sort (precedent:
  `giveCategoriesSides`). A rule gets
  - the side its category belongs to (own categories: the stored side); both for a transfer category, or if no side is
    known;
  - and every direction in which a payment of that shop, set by hand, has this category.

  No rule is dropped and no payment changes. Safe to run again after being interrupted.
- **After that, per direction everywhere:** `rebuildMerchantRules` (each payment set by hand teaches its own side; `single`
  teaches nothing), `remember` and the batch's twin, `ShopIdentities.rules`, Undo, deleting or unticking a category, the
  waiting rules of an unticked one. A receipt teaches and reads the spending side.
- **Export: schema 10**, with both sides per rule. 1 to 9 still restore; their rules are divided after the payments are in,
  with the same step. `validate` refuses a rule without any side, and the same name twice.

## Order and compatibility

A merges first. B then bundles the engine and changes the Swift side in one merge. The engine is inside the app, so an old
app never meets the new engine. **Between A and B nobody else runs the bundling script:** `learn` answers in a new shape
that today's Swift side can't read. The website stores nothing new.

## Never change

- Payments already sorted: the update moves none. A salary sorted wrongly before stays until it is corrected once; then
  "All" takes the others along.
- The website's results, the order of the sorting, and what a side or "also for money in" offers.
- The frozen schema versions in `PhoneStore`, and how exports 1 to 9 are read.

## Known limits, to write into `categories-and-sorting.md`

- A salary that isn't higher than an earlier payment to the same employer and carries no salary word follows the spending
  rule.
- A refund whose purchase isn't in the files, or that covers several purchases at once, waits in Not sorted. So does money
  from a friend that is more than you ever sent them. One tap teaches it for money in.

## Tests

**A**
- The salary with and without a salary word; the refund, whole and in part, before any purchase, higher than every
  purchase, in another currency; a rule for money in and money out; a transfer category both ways; both sides learned
  differently; two keys of one shop, with a removed category; an amount of 0.
- Every existing test with flat maps and the website's ledger tests unchanged, the sorting evaluation equal.

**B**
- **The migration**, on a store written with the frozen version before it and on the fixtures `ledger-v1` to `v3`: the same
  number of rules, each on the expected side, for default, own, income, transfer and unticked categories and a shop set by
  hand in both directions. Payments are identical; a second opening changes nothing.
- **The export:** 1 to 9 restore without losing a rule; 10 goes out and back unchanged; a broken rule restores nothing.
- The goal's cases through an import, the correction and the next import. The question's number equals what moves.
- Undo after each answer; deleting a category used on one side; an engine change; a receipt.

## Done when

- **A:** `npm run typecheck`, `npm test -- --test-concurrency=1`, `npm run engine` and `npm run eval:sorting` pass, with
  the evaluation's numbers before and after.
- **B:** `bash scripts/test-unit.sh Aresium` passes, and `--all` once at the end. `scripts/strings.py check`: 0 problems. The
  topic files describe the rules per direction and the new versions.
- **Machine rule:** only one Xcode build or test run at a time on this Mac. Look at `uptime` and for running `xcodebuild`
  first, and wait if one runs. Own simulator `codex-388`.
- **The update, rehearsed on `codex-388`:** install the build before this one, import a made-up file with a salary and
  purchases, teach both, save an export; install the new build over it: same payments, same rule count, and the next
  file sorts right. Restore the old export in the new build: the same.

**For the reviewer, where harm would stay silent:** a rule that lost its side in the migration (nothing looks wrong until
the next import), a question that counts other payments than it moves, and flat maps that no longer give today's results.

## Final message

As in each repo's `AGENTS.md`, plus: rules before and after on every fixture, the evaluation's numbers, and the rehearsal's
observations.
