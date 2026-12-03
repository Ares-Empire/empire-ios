# 388: a salary doesn't follow a spending rule

Status: merged 2026-12-03 (aresium PR4, `39de6ce`); reaches the app with the next `scripts/aresium-engine.sh`
Repo: `aresium` (the engine only) · Branch: `codex/388-learned-spending-and-salary` · Worktree: `~/aresium-388-learned-spending-and-salary` · Model: `gpt-6.2-sol`, effort `high`
Review: one fresh Claude reviewer (nothing stored changes shape; payments sorted meanwhile keep their category)
Reaches the app with the engine bundle the lead makes after brief 382 (together with 383)

## Goal

What the app learns belongs to a name, whichever way the money went. Made-up example: lunch is paid to the employer,
"Beispiel GmbH", and sorted into Eating out; the next salary follows it. The salary should be sorted as a salary.

## The decision

Storing a spending and an income rule per name was designed and dropped. In the owner's ledger (1,605 payments, 127 rules)
one payment was sorted wrongly this way; 19 rules belong to names with money both ways. A migration of the only copy of
somebody's data, with guessed directions for old rules, costs more than that is worth. What remains is covered by "Only
this one", which teaches nothing after brief 386.

## Build

In `sortPayments` (`src/engine/sorting/sort.ts`): for money **in**, a learned **default spending** category gives way to
**Salary**, and only to it, if the built-in list finds Salary for this payment by itself and the text names no
reimbursement (Erstattung, Auslagen, Spesen, Reisekosten, refund, reimbursement, expenses; as whole words or word
beginnings, whatever fits German compounds like "Reisekostenerstattung"). Then:

- **Only with a clear salary word in the payment's text** (changed after the review of `3c8ebff`): Gehalt, Lohn and their
  compounds on the built-in list, such as Gehaltszahlung or Lohnabrechnung. The sender's name alone, "Vergütung", "Honorar"
  and "Bezüge" are not enough: the pay office also pays Beihilfe, and a "EEG-Vergütung" is no salary. A person's own
  correction must win there, as it does today.
- Salary, if it is on the person's list; if not, the payment stays not sorted, so it shows up and can be corrected.
- Other income categories don't do this: a refund from momox learned as Hobbies stays there, although the list knows the
  name as Selling things. "Reisekostenerstattung laut Gehaltsabrechnung" from an employer learned as Work stays in Work.
- **The other way round:** for money **out**, a learned Salary is ignored, and the built-in list, the shop code and the
  places decide. Somebody who corrects the salary teaches the name as Salary, and the next lunch would follow it. Only
  Salary: other income categories are used for money out on purpose (Parents & family, for example).
- Everything else stays: a refund from a shop learned as Clothes stays in Clothes (the built-in list finds no income
  category there); learned income and transfer categories win as today for money in; money out
  is otherwise unchanged.
- A person's own categories win as today, whatever side they have: the engine isn't told their side, and an own category
  for a job must not lose to Salary. Known limit, in the comment.
- What stands before learned rules today stays there (Trade Republic's own types, PayPal, paired transfers), and a credit
  by IBAN alone still gives way to a learned choice, with the new rule applied to it like to any other.

## Never change

The shape of `learned`, `learn`, the website's results apart from this case, anything stored.

## Tests

The salary with and without a salary word, with Salary on and off the list; a refund, whole and in part, from a learned
shop; interest, a tax refund, a momox refund and a travel reimbursement
with a salary word from a name learned as spending; an own category; a learned income category; money out to
a name learned as Salary and to one learned as Parents & family; lunch, salary, correction, lunch, salary in that order;
amount 0. Those that show the defect fail before the change. `npm run typecheck`,
`npm test -- --test-concurrency=1`, `npm run engine` and the sorting evaluation with its numbers before and after. No other
bank fixture changes its result.

## Final message

As in `aresium/AGENTS.md`, plus the payments of the fixtures and the evaluation whose result changes, if any.
