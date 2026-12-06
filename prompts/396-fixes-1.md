# 396 fix round 1 (after the full review, 2026-12-06)

The full review (review-verify `261206-051526-empire-ios-396-i`) found the same-day matching too loose. The original
council seats and one fresh seat agree it is local: add and mark stays. Apply these to the branch; keep everything else
of brief 396 v4. Same rules as before: wait while another xcodebuild or simulator suite runs, never two at once; don't
commit, push or merge; end with the brief's final message (plus which finding each change closes).

## 1. The quiet match (section 2b, `ImportBookingMatch.swift`, `PhoneImports.swift`)

- **Fold into words:** lowercase, no diacritics, split on anything that is not a letter or digit. Names and texts are
  compared as word sequences; "contains" means whole words, in order. Placeholders ("(no description)", "NOTPROVIDED")
  and the SEPA reference segments are removed first, as now.
- **Veto** (never quiet; "Same payment, remove this copy" refused, with the reason shown) when both sides have the field
  and it differs: end-to-end reference; balance after booking, only when both balances come from the bank file itself
  (the CAMT reader computes its own: never a veto, never evidence); counterparty IBAN; counterparty name (neither
  contains the other as whole words).
- **Quiet when no veto and either:**
  (A) the same end-to-end reference, or the same bank-given balance after booking; or
  (B) the same counterparty IBAN, or name or text containment as whole words, **and the pairing is unique**: the row has
  exactly one such candidate in the group and that candidate has exactly one such row in the file.
- **Everything else** in a group with free candidates is added and marked with every viable candidate. No tie-break by
  `sequence`: a tie is marked. Assignment is one-to-one over the whole group, strongest evidence first (A before B).

## 2. Aliases and keys (#3)

- Reserve every canonical key in the file before any alias, whatever the file order. Within one file a stored payment is
  taken at most once, by key, alias or match.
- When a file has a payment's canonical key and one of its aliases on two different rows, the alias was wrong: in the
  same save, remove that alias, add the alias's row as a new payment of the import, and mark it against that payment.
  No key may ever be both an alias and a canonical key (the export check stays).
- **Provenance:** each alias records the imports that matched through it. Deleting an import removes it from every
  alias; an alias with no import left is removed. A merged copy's own key and aliases carry the copy's imports. So
  deleting the import that brought a wrongly merged copy and importing that file again brings the row back (the
  recovery path; no undo button). Export and restore carry the provenance; `validate` checks it.

## 3. Screens (#6)

- The check shows, per side, which file and import it came from, and the fields that differ highlighted: day, amount,
  counterparty, IBAN, reference and bank-given balance when present. The subline is built from what differs ("Other
  name", "Other IBAN", …), never a fixed text.
- "Same payment, remove this copy" asks once more and names what goes (a category or name given to the copy, receipts
  that wait again).

## 4. Deletion plan (#4)

The deletion plan's dry run also names payback links the re-sort would remove (an own transfer paired anew), and the
confirmation counts them.

## Tests (each fails on the branch before the fix)

- PayPal-style debits with one shared IBAN, different references, same day and amount: marked, not merged.
- One-letter or partial-word names ("A" vs "Amazon", "Rewe" vs "Rewetest"): no quiet match.
- A balance that differs only because CAMT computes it: still quiet when the reference matches; CSV vs CSV balances
  that differ: veto.
- Alias collision in both row orders: the wrong alias is removed, the row is added and marked; then export, restore,
  delete and reimport stay consistent.
- Deleting the import that brought a merged copy removes its alias; reimporting brings the row back.
- A two-row tie is marked with both candidates.
- The existing realistic CSV/CAMT pair still imports quietly in both orders (extend it with card rows without a
  reference: they may be marked only if their pairing is not unique).
- `bash scripts/test-unit.sh Aresium` and `python3 scripts/strings.py check` (new texts get German) pass.

## Known limits (no fix; say if you see a cheap one)

- Two same-day, same-amount card payments at one shop with no reference, when the stored one's row is missing from the
  new file: matched quietly (pairing unique, no field to veto).
- Identical rows of one bank's CSV in two partial exports share a key (the reader's key, unchanged).
- Receipt questions live in memory; a crash before one is shown drops it until the receipt is opened again.
- Very large same-day groups cost m·n comparisons.
