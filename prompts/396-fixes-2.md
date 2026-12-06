# 396 fix round 2 (after the fix check of round 1, 2026-12-06)

The fix check (review-verify `261206-061327-empire-ios-396-i`) confirmed one high finding: when a file has a payment
P's own key and one of P's aliases, the repair removes the alias and adds the row as a new payment Q with only the
current import Y; the import X that first brought that row through the alias stays in P's `importIDs`. Deleting Y then
removes Q although X still has it, and P can survive only through X. Its test (`canonicalAndAliasCollisionKeepsBoth
RowsThroughRestoreAndReimport`) asserts that loss. Fix the structure, not only this path. Same rules as before; end
with the final message, saying for each path below how it now keeps memberships right.

## Memberships follow keys

- Every key a payment answers to (its own key and each alias) records the imports that brought a row with that key
  (provenance). A payment's import memberships are exactly the union over its keys (plus, for a match without a key of
  its own, the import recorded on the key the match created). There is no second, independent membership list that can
  drift: either derive `importIDs` from the provenance or keep it equal to that union in every save, checked by
  `validate`.
- **Collision repair:** the retired alias's provenance moves with its row: Q gets the alias's imports (X) plus Y; P keeps
  only the imports of its remaining keys. If X then has no key left on P, X leaves P.
- **The repaired row** goes through the normal same-day passes of its own group (it may match or be marked against any
  free candidate there, P included); it is never pre-marked against P alone (fix check #3).
- Check every path that adds, moves or removes a key or alias, and assume this kind of defect recurs in each: import
  (key match, alias match, quiet match, added, marked), collision repair, "Same payment, remove this copy", "Different
  payments, keep both", import deletion (keys and aliases lose that import; a key with no import left goes; a payment
  with no key left that any import has goes), the V8 → V9 migration ("Earlier imports" on the own key), export, restore
  of schemas 10 and 11, and Retry.

## Tests (each fails on the branch before the fix)

- The collision case in both row orders: after the repair, deleting Y keeps Q (X has it) and deleting X and Y removes
  Q; P stays while any import has one of its keys. Fix the existing test's expectation.
- A merge, then deleting the import that brought the copy: the stored payment keeps exactly the imports of its other
  keys; reimporting brings the copy back as a row.
- For a store after a mixed sequence (import, quiet match, mark, merge, collision, delete, restore): every payment's
  memberships equal the union of its keys' provenance (a property check over the test store).
- `bash scripts/test-unit.sh Aresium` and `python3 scripts/strings.py check` pass.
