# 425: Aresium: foreign-currency payments under "Not counted"

Status: draft
Branch: `aresium/425-foreign-currency` · Worktree: `../empire-ios-425-foreign-currency` · Model: Claude Opus (a Claude
agent: mostly the look of one row and its list, with a little model plumbing; clear style rules, so Opus, not Fable)

## Goal

Since aresium PR6 (merge 6808365) the engine leaves a payment in a currency other than euro out of every euro total and
marks it with `uncountedCurrency` (the ISO code, e.g. `"CHF"`). The app's engine bundle is still older, and the app
has no place for such payments: after a bundle refresh they would vanish from every list. After this brief the app
runs the new engine, and a month's "Not counted" shows them in a row of their own, in their own currency, so nothing
disappears and nothing is shown as euros that isn't.

## Read first

- `AGENTS.md` and `CLAUDE.md` (always); `docs/apps/Aresium.md`, then `docs/apps/aresium/dashboard-and-graph.md`
  (Not counted) and `docs/apps/aresium/storage-and-engine.md` (the bundle)
- `Aresium/Aresium/Model/NotCounted.swift`, `Aresium/Aresium/Screens/NotCountedScreens.swift`,
  `Aresium/AresiumTests/NotCountedTests.swift`
- Engine side (read only, in `~/aresium`): `src/engine/dashboard.ts` (how a marked row keeps its original amount and
  gets `uncountedCurrency`), `src/engine/source.ts` (`foreignCurrency`), `docs/API-DATA.md` (`uncountedCurrency`)
- `scripts/aresium-engine.sh` (refreshes the bundle and records the aresium commit in `engine-version.txt`)

## Build

1. **Engine bundle:** run `scripts/aresium-engine.sh` against `~/aresium` at `origin/main` (no engine change after
   6808365 besides PR6 itself; check with `git -C ~/aresium log 6808365..origin/main -- src/engine`, and stop and
   report if that is not empty). Don't edit `~/aresium`; check it is clean and on main first.
2. **Model:** `Transaction` reads the optional `uncountedCurrency` leniently (missing = euro, an unknown code is
   kept as text). A marked payment counts on no side already (empty `categoriesIn`/`incomeBuckets`); make sure no
   app-side sum (month totals, category lists, selection sums in `selecting-several.md`, search totals, widgets,
   the fixed-cost and average pages, paid back) adds its amount as euros. List each place you checked in the
   final message.
3. **Not counted:** a third kind of row after Own transfers and Savings & investing: **"Foreign currency" /
   "Fremdwährung"**, only in a month that has such payments. Its value is the sum per currency in that currency
   ("CHF 120.50", two currencies on two lines or "CHF 120.50 · USD 15.00", whichever reads better at the largest
   text size), never a euro number. Its line: "Not in euros, so in no total" / "Nicht in Euro, daher in keiner
   Summe" (shorten if it wraps badly in German). Tapping opens the list of those payments, as the other rows do.
4. **Every place one payment shows its amount** (lists, search results, the payment page, the receipt join if it
   can reach one): a marked payment shows its own currency (`FormatStyle.Currency(code:)` with the app's locale),
   never "€". Changing its category stays possible; it still counts on no side.
5. Tests: decoding with and without the field; the row's per-currency sums; no euro total contains a marked
   amount (one test over a small dashboard with one CHF payment is enough); the amount formatting in both
   languages (`language: .german`).
6. Texts: `scripts/strings.py sync`, German via `fill`, `check` = 0 problems.
7. Docs: one paragraph in `docs/apps/aresium/dashboard-and-graph.md` (Not counted) and the engine commit in
   `storage-and-engine.md` if it names one.

## Settled: do not re-open

- Foreign payments are never converted to euros: bank exports carry no rate, and a guessed one would put a wrong
  number into totals (PR6's decision).
- The row sits in Not counted (board T898), not in a new screen or setting.
- No sample data change unless the screens can't be shown otherwise: another agent is editing
  `Aresium/Aresium/Model/PhoneSample.swift` on PR44 right now. For your screenshots prefer a test fixture or a
  DEBUG-only launch path; if you must touch `PhoneSample.swift`, keep it to one appended payment and say so.

## Out of scope

- The engine itself (`~/aresium`), the website, balances (`accountBalanceSeries` mixes currencies: a PR6 known limit).
- The fixed-cost finder (brief 427) and the import list (brief 426).

## API

None (local engine bundle). Field: `uncountedCurrency?: string` on a dashboard transaction (`src/engine/dashboard.ts`).

## Done when

- `bash scripts/test-unit.sh Aresium` passes. **Shared Mac:** before every build or test run check that no
  `xcodebuild` is running (`pgrep -fl xcodebuild`) and the 1-minute load is below 20; wait and re-check otherwise;
  never two runs at once.
- Screenshots `build/425-*.png`: the month's Not counted with the new row, its list, one payment's page; English and
  German, light and dark, and the largest text size (CLAUDE.md → Screenshots).
- Committed on your branch, pushed, a PR opened against main (no merge). No `Co-Authored-By` or model trailers.

## Final message

Files changed, the exact test summary line, the places checked in step 2, the screenshots' paths, anything doubtful.
