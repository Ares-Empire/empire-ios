# Council 2026-12-06: Aresium import list, section 2b (same day and amount)

Subject: brief 396 v3.1 (5e821b7), section 2b: what happens to a bank row that matches no stored key but has the same
day, amount and currency as a stored payment of its account. The owner asked (2026-12-06) never to drop such a row
silently when it is a different payment (the Café/Books case), "nicely if possible". A Codex plan check of v3 (Sol,
medium) asked for a council: 2b changes which payments survive a deletion, which the first council did not consider.

Seats (blind round, then a cross-check with the lead's proposal):

| Seat | Role | Model |
|---|---|---|
| Data | membership, slots, Retry, answers, deletion, export | Codex gpt-6.2-sol, high |
| Person | when people see it, wording, the smallest version | Claude Opus |

About 40 minutes in all.

## Findings

- **Holding a row back as a question is the wrong shape** (data seat, five blocking findings with one cause): a held-back
  row is pending state outside the payments, so later imports, deletions, Retry, answers and export must all keep it
  consistent with the group's slots and candidates. Overflow could still store a payment twice after a correct answer.
- **A format switch would ask about most overlapping rows** (person seat): keys never match across CSV and CAMT, and the
  readers build texts differently (the VR CSV puts SEPA references into the text, card rows often have no name; CAMT's
  text is only the remittance field). Tests and fixtures use identical texts in both formats, so they could not show it.
  Reasoned from the readers' code; no real CAMT export was run.
- Also: aliases are needed, or importing the same file again repeats every decision; failed saves must roll back; a
  deleted import's Retry must not bring it back; the first-occurrence rule for a key repeated in the file stays.

## Outcome

Both seats chose **add and mark**: every readable row is stored; clearly the same payment joins quietly (shared end-to-end
reference or balance, equal counterparty IBAN, or one cleaned text containing the other, with a veto when both names or
both IBANs are present and differ); the rest is added and marked for the person to check ("Different payments, keep
both" / "Same payment, remove this copy" / Later), with the open count shown on the import result, the Import screen and
the dashboard. A merge moves the copy's key, aliases and imports to the stored payment, retargets marks, and is refused
when one import has both. Rejected: holding back (most state; a real payment missing until answered) and a silent
word-overlap match (shared words like "Lastschrift" would merge Café and Books again). Disagreement settled by the lead:
the data seat wanted only strict identifiers, the person seat a loose text match; the brief layers them (identifier,
then IBAN, then containment after stripping SEPA segments, under a veto). No bulk answer in 1.0 (the data seat: it can
hide distinct rows); a realistic CSV/CAMT pair must import quietly in both orders.

Applied in brief 396 v4. The seats' full answers stay local.
