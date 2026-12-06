# 395: Aresium, a sort that fails never locks the app

Status: merged as PR28 (2026-12-06)
Branch: `codex/395-aresium-sort-never-locks` · Worktree: `../empire-ios-395-sort-never-locks` · Model: `gpt-6.2-sol`, effort `high` (a small change with a clear end; where it can go wrong is which errors may still stop the open, so high effort costs little and buys care there)
Review: one fresh Claude reviewer

## Goal

After an update, `PhoneBackend.load` sorts the stored payments once (`sortIfNeeded`: a new engine bundle or a raised
`sortingRevision`). If that sort throws, the whole open fails, Retry fails the same way, and the only way out is deleting
all of Aresium's data. On phones we can't reach, one bad sort in an update would lock people out of their own data.
After this brief the app opens anyway with the payments as they were stored, and the sort stays due for the next launch.
The same goes for a restore: the file's data is in the store, so the restore succeeds and the sort stays due.

## Read first

- `AGENTS.md`, `CLAUDE.md`, `docs/apps/Aresium.md`, `docs/apps/aresium/categories-and-sorting.md` (the "After the update"
  line and the known limit "If the sort after an update always failed …"), `docs/apps/aresium/storage-and-engine.md`
  (the lines about `sortIfNeeded`)
- `Aresium/Aresium/Model/PhoneBackend.swift`: `load`, `sortIfNeeded`, `remember`, `restore`, `sort`, `end`/`isEnded`
- `Aresium/Aresium/Model/PhoneStoreHolder.swift`: `open`, `reportFailure` (how a thrown `load` becomes the failed state)
- `PhoneSettingsModels.swift`: `restore(from:)` (what the person sees after a restore)
- `rebuildMerchantRules` in `PaymentNames.swift` (runs inside `sortIfNeeded` and can throw too)
- Tests: `SavingsAlwaysThereTests.anInterruptedRestoreAndLaunchLeaveTheSortDue`,
  `PhoneLearnedVersionTests.aFailedForcedRebuildRemovesTheVersionAndRunsAgainAtLaunch` (both pin today's throwing and
  change with this brief), and whatever tests cover `PhoneStoreHolder`'s open

## Build

1. **`load` opens despite a failed sort.** When `sortIfNeeded` fails (the engine version can't be read, the merchant
   rules rebuild throws, the engine's sort throws, the store refuses the sort's writes), `load` goes on to `refresh` and
   returns normally. Nothing is remembered for that launch: neither `learnedVersionKey` nor `sortingRevisionKey` is
   written, so the next launch tries again. The payments keep what they had before the sort.
2. **What still stops the open.** Ending and cancellation are not sort failures: when the backend has ended
   (`isEnded`, `LedgerError.ended`, a store being deleted) or the task was cancelled (`CancellationError`,
   `Task.isCancelled`), `load` throws as today, so the holder never publishes an ended backend. Decide this from the state
   (`isEnded`, cancellation) as well as from the error's type, since an engine call cut short by an ending may throw
   something else. A store that can't be read at all still fails the open, because `refresh` throws then.
3. **`restore` succeeds after a failed sort**, the same way: the file's data is in the store, the keys stay removed, the
   sort runs at the next launch, and the person sees "Restored: … payments." with the dashboard reloaded. Checks before
   the store is written (`validate`, the payback check) still throw as today.
4. **One path for both.** One place in `PhoneBackend` decides "sort failed, go on" versus "stop", used by `load` and
   `restore`. Don't copy the decision.
5. **Log it.** One line in the backend's log when the sort fails and stays due (category as the existing open logs).
   The error's type may be public; its description is `privacy: .private`, since an engine message can quote a payment.
6. **Notes.** `categories-and-sorting.md`: replace the known limit about a sort that always fails with how it is now (the
   app opens with the payments as they were, the sort is tried again at every launch until it succeeds) and add the
   remaining limit below. Adjust the `sortIfNeeded` lines in `storage-and-engine.md` if they no longer fit. No history.

## Settled: do not re-open

- No message to the person when the sort fails. The payments are as they were before the update; the next launch tries
  again. A sort that fails on every launch costs that launch the sort's time, nothing more.
- No second try within the same session (for example before the next import): the next launch is enough.
- No time limit on the sort. A sort that never returns would still hold the open; that is a separate, rarer case
  (remaining limit, written down in the notes).
- No new store version, no change to the export, the engine or its bundle.

## Out of scope

- An engine that can't load at all, or whose `catalog()` fails: the app can't work without it, and the open fails as today.
- The import list, the window order, anything on screen.

## API

None.

## Done when

- `bash scripts/test-unit.sh Aresium` passes. Each case below has a test that fails on today's code. Use the existing
  DEBUG hook `beforeSort` and the injectable `engineVersion` (and a wrapped engine script, as
  `aFailedForcedRebuildRemovesTheVersionAndRunsAgainAtLaunch` does, for the rebuild):
  1. a launch after a new engine version whose sort always throws: `load` returns, the summary and the dashboard show the
     stored payments with the categories they had, neither key is written; a later launch whose sort works sorts them and
     writes both keys;
  2. the same with only `sortingRevision` due (same engine version);
  3. the merchant rules rebuild throws at launch: `load` returns, the version key is not written, a later launch rebuilds;
  4. `engineVersion` throws at launch: `load` returns, nothing is written;
  5. the backend is ended while the sort runs (from `beforeSort`): `load` throws, and the holder does not show the store as
     open; a cancelled open likewise throws;
  6. through `PhoneStoreHolder`: a sort that always throws gives the open state, not the failed one;
  7. a restore whose sort throws: `restore` returns, the payments are the file's, both keys are absent, and the next
     launch sorts and writes them. Through `PhoneDataModel` (or whatever `restore(from:)` lives on): the "Restored"
     message, no problem shown.
- The two existing tests that pin today's throwing are changed to the new behaviour, keeping what they check about the
  keys and the next launch.
- `python3 scripts/strings.py check` says 0 problems (no new strings are expected).

## Final message

As in `AGENTS.md`: files changed, the exact build and test summary lines, what is missing or doubtful. Also list every
error that still makes `load` or `restore` throw after your change, and why each must.
