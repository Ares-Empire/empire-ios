# 426d: The Accounts page, typed balances and Imports, drawn

Status: merged on main 50f860a (empire-ios PR55, 2026-12-11)  
Branch: `claude/426d-look` · Worktree: `../empire-ios-426d-look` · Builder: Claude agents on Opus, one fresh agent per
step (screens' look is Claude's; Opus by default for visual work; the contract and data are settled and reviewed)  
Review: one fresh Codex reviewer, run by the lead (focus: every displayed number comes from the engine's fields,
unknown never shows as zero, signs, gaps)

## Goal

The Accounts page, the typed-balance sheet and the Imports screens look and read as the approved drafts. 426c wired
the data but drew only a bare list (Result, "Booked change", one balance per account); most of the page doesn't exist
yet. After this the update (426a–e) is ready for TestFlight.

## Read first

- [AGENTS.md](../AGENTS.md), [CLAUDE.md](../CLAUDE.md) (→ The look, Languages), [Aresium](../docs/apps/Aresium.md)
  and the topic files it names for the screens you touch.
- The approved drafts (images and notes, in the lead's drafts folder; the lead copies them into
  `build/426d-drafts/` in your worktree before you start): `09-tap-result-accounts.png`, `10-accounts-dark.png`,
  `11-accounts-sale-month.png`, `13-before-answer-accounts.png`, `17-not-counted-transfers.png`,
  `27-german-accounts.png`, `NOTES.md`; and the owner's chosen drawings for the per-account change and the last line
  (`426d-chosen/`: A1 + B1, contact sheet with the options he did not pick). Where the chosen drawings and the older
  drafts differ, the chosen ones win.
- [Council record](../docs/reviews/2026-12-10-aresium-leave-out-accounts.md), items 7–10 and "Known limit".
- [426c brief](426c-engine-integration.md) (what the data is) and [426e brief](426e-import-breaks.md) (breaks).
- The decoded contract: `Aresium/AresiumShared/AccountsProjection.swift`, `Aresium/AresiumShared/Dashboard.swift:27`.

Do not start reviews or other agents; the lead runs them. Stay within your worktree. Never commit or push.

The Mac is shared: before every `scripts/test-unit.sh` or `xcodebuild test`, run `bash ~/.claude/capacity/quiet-gate.sh
3600` (it waits until no other suite runs and the load is low). Never run two suites at once. A simulator launch
failure under load is not a result: re-run. Prefer `-only-testing` while iterating.

## Where things are now (found 2026-12-11 at main a67c0dc)

- Accounts page: `Aresium/Aresium/Screens/AccountsMonthScreen.swift` (40 lines: Result, "Booked change", rows with
  `balanceCents` or "—", "Accounts unavailable"). Route `.accounts(month:)`: `Screens/DashboardScreens.swift:15`,
  `:40`, `:215`; header in `ContentView.swift:1050–1072`. Opened from Numbers' Accounts row and its big Result
  (`Screens/NumbersScreen.swift:58–105`).
- Data per month (`AccountsProjection.Month`): `resultCents`, `savingsAndInvestingCents` (+ `…OutCents`/`…InCents`),
  `ownTransfersCents` (+ out/in), `paybackAdjustmentCents`, `receiptAndCashEntriesCents`, `coveredCashCents`,
  `paypalFoldingTimingCents`, `bookedChangeCents`, `totalCents?`, `knownCount`, `accountCount`, `openingCents?`,
  `changeSinceStartCents`, `notCountedGrossCents`. The engine checks booked change = the sum of the parts to the cent;
  a miss comes back as failure `reconciliationMismatch`. Per account (`BalanceRow`): `balanceCents?`, `changeCents`,
  `source?` (`bank`/`typed`), `sourceDay?`. Chart: `absolutePoints[]` (`totalCents?`), `changePoints[]`. A break or a
  missing anchor arrives only as nil (no reason, no range).
- Chart: `SeriesChart` (`Screens/Components.swift:299–383`) ignores `ChartPoint.segment`, so it would join a line
  across a gap or a left-out month (PR52 limit L3). `store.balanceChart(_:)` (`Model/DashboardStore.swift:625`) is unused.
- Typed balance: no sheet. API `DashboardStore.setTypedBalance(_:accountID:matching:)` (`Model/DashboardStore.swift:298`,
  nil removes; a stale revision throws `BatchChangeError.changed`; pass `store.currentLedgerRevision`, `:269`);
  `TypedBalance` (`Model/CountedPayments.swift:4`, euros only, day not after today).
- Imports: `Screens/ImportHistoryScreens.swift`, wording in `Model/ImportPresentation.swift` (list `:8–108`, import page
  `:182–266` with the leave-out note and button, delete sheet `:270–336` from `deletion()` `:250–294`, merge alert
  `:380–391` from `merge()` `:225–248`). Left-out month label `Model/CurrentMonth.swift:51`.
- Unread bookings (426e): one more line in the bold import summary (`Model/PhoneBackend.swift:106–119`, drawn in
  `Screens/ImportControls.swift:162`).
- All imports left out: Numbers shows "No payments in the numbers." with no way to Imports (`NumbersScreen.swift:86`,
  `DashboardStore.swift:262`); Imports is reachable only through Settings (`Screens/PhoneScreens.swift:719`).
- No launch argument opens Accounts, an import's page or the delete sheet; no sample has a left-out import, a typed
  balance, a break or an all-left-out ledger (`Model/PhoneSample.swift:63–123`; `-sampleImportResult` at
  `ContentView.swift:869` has no unread count). `scripts/showcase.py` shots 01–02 show Numbers (its Accounts row).
- Components to reuse: `GlassCard`/`.glassCard()`, `FormButtonStyle`, `FormNote`, `FormProblem`, `AppFont.number`
  (Shared/), `RowColumns`, `HeadingAmount`, `SideTotal`, `CashRow`, `ValueRow`, `EmptyMessage`, `CapsLabel`,
  `NotCountedHeading`/`NotCountedRowLabel` (signed net with out/in beneath), `CashEntryView`'s amount and date fields,
  `DiscardingCancel`, `Money.precise/.total/.signedTotal`.

## Build

### Step 1 (first agent): the Accounts page

1. **Samples first**, so every state can be seen: DEBUG launch arguments that open Accounts at a month
   (`-openAccounts <yyyy-MM>`), and sample setups (made-up data only, sample resources marked `debug_only` in
   `scripts/release-resources.json`) for: all accounts known (typed balances on the accounts whose file has none),
   1 of 3 known, an account with a break, a month with Own transfers and a non-zero last line, a reconciliation
   failure.
2. **The page, as drafts 09/10/11/13:** chart; range line; "Accounts" with the total and its day ("on 2 December"),
   or the change since the start ("since April") when not every account is known; the month card; the account rows;
   the "Not included" footer.
   - Month card: Result; Savings & investing (sub-line with paid in and out only when both are non-zero); Own transfers
     (signed net, out and in beneath, only when non-zero); **"Counted differently" / "Anders gezählt"** (owner,
     2026-12-11): one line = `paybackAdjustmentCents + receiptAndCashEntriesCents + coveredCashCents +
     paypalFoldingTimingCents`, only when non-zero, with its non-zero parts beneath ("+€42 paid back, +€60 cash, …";
     cash = receipt-and-cash entries + covered cash together, as they cancel within a month); a divider;
     "On the accounts" = `bookedChangeCents`, with "From €X to €Y" beneath only when the month's opening and closing are
     both known. A `reconciliationMismatch` (or any failure) shows the unavailable state, never partial lines.
   - Account rows show each account **at the end of the picked month** (`months[key].rows`), under a heading with
     that day: "Accounts on 31 October", or "Accounts on 30 November, 1 of 3 known" (owner, 2026-12-11); the header
     keeps today's total. Row: name; source sub-line ("From the file, 30 October" for `bank` + `sourceDay`; "Counted
     on from what you typed" with the pen for `typed`; "Balance unknown" when nil: the contract has no reason, so
     the row can't say "its file has no balance"); the balance, or the "Type balance" button on every unknown row;
     **the month's change as a smaller grey mono amount under the balance or the button** (`changeCents`, A1, owner,
     2026-12-11). VoiceOver reads it with the month ("plus 524 euros in November").
   - The month can be changed on the page: a tap on a month in the chart, and VoiceOver's adjustable action; the card
     and the marker follow. Opening from Numbers keeps the month picked there.
   - Investments footer: only figures the engine gives (the months' Savings & investing out and in); "bought" or "sold"
     only with trade evidence, which the contract doesn't carry, so "paid in" / "paid out". If that doesn't read well,
     leave the footer out and say so.
3. **Chart gaps:** `SeriesChart` draws each `segment` as its own line; no line across a nil point or a left-out month.
   The absolute line only for months where every listed account is known, otherwise the change line (council item 9).
   Running month dashed, as in the drafts.
4. **Numbers' Accounts row** in the drafts' look; "—" stays for an unknown total.
5. Tests (pure functions, English, German cases with `language: .german`): an unknown balance or total never formats
   as €0; the last line and Own transfers appear only when non-zero; "From … to …" only when both ends are known; a
   failure gives the unavailable state; chart segments split at every nil and left-out month; the month change shows
   for unknown accounts.

### Step 2 (second agent, from step 1's commit and a short handoff): typed balances and Imports

1. **Typed-balance sheet** from "Type balance" and the pen: amount (euros, sign allowed), day (default today, editable,
   not after today, council item 10), Save, and Remove for an existing one; built like Add cash's sheet. A stale
   revision shows the store's refusal and reloads; never a silent overwrite.
2. **Imports wording in plain language** (the 426a lines are engineering wording): every line of `deletion()` and
   `merge()` and the two problem lines at the top of the list. Each says what happens to the person's payments, in
   one short sentence, with plurals; same meaning as now, nothing dropped. Examples of the tone: "2 payments stay in
   the numbers: another import has them too." / "1 payment leaves the numbers: only left-out imports still have it."
   The merge preview may become a sheet like the delete one if the alert can't hold its lines readably.
3. **Leave out / Take back in:** no confirmation window (taking it back in undoes it); the note line above the button
   says what happens, in the drafts' look; "Left out" in the list as a quiet tag.
4. **All imports left out:** Numbers' empty message gets a button to Imports when the phone has payments but none
   count.
5. **Unread bookings:** the 426e line in the import summary as its own line (not bold), in the warning tone.
6. Screenshots and showcase (below); `scripts/showcase.py Aresium` again for shots 01–02 if the Numbers row changed.

## Settled: do not re-open

- Unknown stays unknown: "change only, N of M known"; no balance is guessed or shown as €0 (council item 9).
- The last line is the engine's attributed parts, never a leftover; the app adds no money arithmetic beyond showing
  engine fields (and summing the four attributed parts into the one line the owner chose).
- A typed balance is today's booked balance by default, date editable (council item 10).
- No confirmation for leaving an import out (it is undone by taking it back in).
- No tour changes: the tour waits for the shorter tour's design (council record).
- Euros only in the total and the card; the contract carries no other currency.
- German: "Result" is the app's shipped "Summe" (not the drafts' "Ergebnis"); out and in under Own transfers and
  Savings & investing reuse Not counted's existing keys; the drafts' made-up German is a suggestion, the catalogs win.

## Out of scope

- The engine and the contract (aresium), store format, backup schema, the Not counted screens' data.
- Break reasons or ranges on screen (the contract passes none; a later package if wanted).

## API

None. Every figure comes from `Dashboard.accounts` (`AccountsProjection`), decoded in 426c. Anything missing:
`TODO(api)` in the report, never computed in the app.

## Done when

- `bash scripts/test-unit.sh Aresium` passes on your own simulator (after the quiet gate), with the new tests above.
- `scripts/strings.py check` says 0 problems; German written for every new key (`strings.py fill`, then read the
  `git diff` of other apps' catalogs and revert what isn't yours).
- Screenshots in `build/426d-*.png` of every state above: English and German, light and dark, and the largest text
  size (`accessibility-extra-extra-extra-large`); taken with `axe screenshot`. Every changed screen checked in German
  (a label that wraps gets a shorter word, never a smaller font). Each step's final message lists its screenshots.
- `scripts/offscreens/offscreens.sh` on the Accounts page while the chart marker moves: no shadow, mask or group passes.

## Final message

As in `AGENTS.md`: files changed, the exact build and test summary lines, the screenshots, and what is missing or
doubtful (each `TODO(api)`).
