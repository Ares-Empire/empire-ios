# Council: Aresium's import list (brief 396), 2026-12-06

Subject: the design in `prompts/396-aresium-import-list.md` at commit 4a8fd78 (every import listed; delete or leave out
an import). A design council: deleting data, a new store version, before 1.0 goes to other people.

Seats (blind round, then a cross-check that also checked the lead's proposed resolutions A–J):

| Seat | Role | Model |
|---|---|---|
| Data | integrity: membership, attribution, references on delete, crash safety | Codex gpt-6.2-sol, high |
| Numbers | what "leave out" must hide and where; what the person sees | Claude Opus |
| Skeptic | goal and the smallest version for 1.0 | Codex gpt-6.2-sol, high |

About 25 minutes in all.

## Findings the seats agree on

- **The bank fallback can attach an import to the wrong payment.** "Already there" for bank files also matches by
  account, day, cents and currency. Picking "the next stored payment" can delete the wrong one: file A has Café and Books
  (both −20 on one day), a shorter file B has only Books under another key; B's membership lands on Café, and deleting A
  then deletes Books with its category and receipt. Even a single candidate can be a false match (a pre-existing
  duplicate check limit: B's Books was never stored). Resolution: fallback matches are recorded apart from exact ones,
  on every candidate of the group; deleting keeps a payment while any import has it either way, and the confirmation
  says how many stay only because of a same-day, same-amount match.
- **Leaving out moves to an update.** Hiding an import correctly needs a single read boundary in the ledger first: about
  45 places read payments, many by direct fetch; paybacks across the line would make backups impossible to restore;
  receipts joined to a hidden payment would show two states; a sort over counted payments writes to the others. 1.0
  records the membership the update needs.
- **Deletion in one save, checked against the store's revision** (the batch token), with every reference cleaned:
  joined receipts unjoined (they wait again), deleted ids removed from every receipt's declined list, `paidFrom`
  cleared, payback links to deleted payments removed from survivors, fixed-cost marks anchored on them dropped and
  named in the confirmation, empty accounts removed.
- **Follow-up work must survive a crash:** stored in the store with the change (not in the defaults), cleared only by
  the worker of that generation. After a deletion only a sort runs, never the general receipt matcher (it could rejoin a
  receipt the confirmation said would wait).
- **A Retry of the same attempt reuses its import record**; otherwise one failed attempt would need two deletions.
- **The deletion plan names the side effects on other payments:** a sort without the deleted payments can change own
  transfers (a PayPal file deleted: the bank's PayPal lines count as spending again).
- Cash may be paid from a withdrawal or from a cash-received entry: the ledger's new write checks accept both.

## Disagreements and open points

- The lead proposed "a Retry makes a second record" (F): both Codex seats showed it wrong; changed.
- The lead proposed the follow-up mark in the defaults (E): both Codex seats showed it can't commit with the store;
  changed to a stored follow-up.
- Remaining limit for the owner: a same-day, same-amount match keeps a payment that perfect attribution would delete.
  The skeptic seat holds that this needs the owner's acceptance before release.

## Wider problems noted

- Several ledger workflows commit data before their derived updates (import then sort, cash direction change then
  `paidFrom` cleanup), so a crash or an error between them can leave an export that restore refuses, or report a
  failure for a change that landed.
- The ledger has no single read boundary, so a rule that cuts across all readers must be threaded by hand.

## Outcome

Redesign of the scope (leaving out moves to an update), which goes to the owner, and corrections to the deletion design,
applied in the brief's next version. The seats' full answers stay local.
