# 383: Trade Republic rows sorted by what they are

Status: merged 2026-12-03 (aresium PR3, `0cc15fc`); reaches the app with the next `scripts/aresium-engine.sh`
Repo: `aresium` (the engine) · Branch: `codex/383-trade-republic-sorting` · Worktree: `~/aresium-383-trade-republic-sorting` · Model: `gpt-6.2-sol`, effort `high` (clear scope, but a wrong rule would miscount money without showing it)

## Goal

A Trade Republic export counts correctly from the first import. The first real file (the owner's, 18 rows, 2026-12-03)
was read completely, and its columns and comma separator match our fixture. Sorting it showed five gaps:

1. **A share purchase can become spending.** `category` `TRADING`, `type` `BUY` is sorted by the security's name, so a
   made-up purchase of Zalando shares becomes Clothes, Deutsche Telekom becomes Internet & phone, Netflix becomes
   Subscriptions. Only funds whose name contains a known word land in Savings & investing.
2. **The card's order fee** (`CARD_ORDERING_FEE`) lands in Savings & investing, because its text names Trade Republic. It
   is a fee.
3. **Interest** (`INTEREST_PAYMENT`) is not sorted.
4. **Card payments carry the shop's category code** (`mcc_code`, ISO 18245; 8 of 8 card rows) and the engine ignores it.
   Three card payments stayed unsorted with the codes 5411, 5732 and 5045.
5. **Money from one's own account is not recognised** when the other account's file doesn't cover that day, although
   the row's `counterparty_iban` is the IBAN of an account the person has imported (6 of 6 transfers in).

## Read first

- `aresium/AGENTS.md`; `docs/ARCHITECTURE.md` for the engine
- `src/engine/sorting/sort.ts` (the order: structural, learned, starter), `transfers.ts`, `payment-purpose.ts`,
  `starter-rules.ts`; `src/engine/categories.ts`
- `src/engine/readers/bank-profiles.ts` → `trade-republic`, `src/engine/fixtures/banks/trade-republic.csv`
- `~/empire-ios` **read-only**: how the app calls `sortPayments` (`Aresium/Aresium/Model/`), above all whether bank rows
  arrive with `raw`, `accountIban` and `counterpartyIban`

## Build

- **By the row's own type**, only for rows the Trade Republic reader produced, never by words a person can type:
  - trades (`TRADING`, purchases and sales) → `savings-investing`; order fee and other fees → `fees`; interest and
    dividends → `interest-dividends`. The type names beyond those above: take them from the public sources the profile
    already names (Portfolio Performance's extractor and its test files; reading those pages is allowed). A type no
    source shows stays unsorted.
  - A trade never gets a shop's category, whether or not `savings-investing` is on the person's list. If it isn't, the
    row stays not sorted.
- **By the shop code:** a small table from `mcc_code` to the default categories, for codes whose meaning is clear (5411
  groceries, 5912 drugstore, 5812 eating out, 5732 and 5045 electronics, fuel, transport, pharmacies and so on). No
  entry where the code is ambiguous. It is used only when neither the person's own choice nor a known shop name
  decides, and before the local places list.
- **Own accounts:** a payment whose other side's IBAN belongs to another account in the same set of payments is an own
  transfer, also without the matching row. Same normalisation as today. Never for the account's own IBAN.
- The person's own learned choice keeps winning over the shop code, as it wins over the starter rules today. If a rule
  of yours has to stand before it, say why.
- Extend the fixture with made-up rows for every new type, with invented names, IBANs and ids, and correct the profile's
  `unconfirmed` line: the comma variant with these columns is confirmed by a real export (2026-12-03).

## Changed by the reviews

Money **out** is never an own transfer by IBAN alone (it hid real spending whenever the other account's files had a gap);
money **in** is, unless the person's learned choice says otherwise. Rules and known limits: the comment at the top of
`aresium/src/engine/sorting/transfers.ts`.

## Settled: do not re-open

- Savings & investing doesn't count as spending (`kind` transfer). Keep it.
- `amount` excludes `fee` and `tax`; the reader adds them. The real file's purchases confirm it for the fee.
- No real bank data anywhere: never open `~/Downloads`. Invent every example.

## Out of scope

The server's own import (`src/import`), the website, the iPhone app's code, new categories, securities as holdings.

## Done when

- Tests show each of the five gaps failing before and passing after, including the shares named like shops, a purchase
  when `savings-investing` is not on the list, a learned choice against the shop code, and an IBAN that belongs to
  nobody's account.
- No other bank's fixture changes its result; the sorting evaluation (`eval/`) is not worse. Give its numbers before and
  after.
- `npm run typecheck`, `npm test -- --test-concurrency=1` and `npm run engine` pass.

## Final message

As in `AGENTS.md`, plus: the list of types and codes with their category and source, the evaluation numbers, and the
exact Swift change the app needs, if it doesn't pass what these rules read.
