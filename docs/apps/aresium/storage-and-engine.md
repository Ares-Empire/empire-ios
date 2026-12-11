# Aresium: Storage and the engine

Part of Aresium's notes; start at `docs/apps/Aresium.md` (its decisions in force). Covers the store and its schema versions, moving over, the bundled engine and local places, Settings' and the picker's timings, targets and Info.plist, Fonts & licences, the sample launch arguments.

## Opening the store

Aresium opens its store on this iPhone (`PhoneStoreHolder.start`). If it fails, returning to the app or tapping
Try again retries the open. Links wait for the dashboard (`dashboard-and-graph.md` → Layouts, Something from outside). The login code in `Shared/` is compiled into
Aresium and Arestia, and neither app creates a session. The old `aresium.mode.<id>` defaults are left in place.
`PhoneBackend` reads statements, sorts payments and builds the dashboard with the bundled TypeScript engine
(`AresiumEngine`, JavaScriptCore). The store holder supplies the backend to the dashboard, payment and import models.
**Storage:** SwiftData, one store per iPhone in `Application
Support/Aresium/local/ledger.store`, file protection complete (`PhoneLedger`, `PhoneStorage`): accounts, payments
(unique active keys built from account, source and external ID; who set the category), chosen categories, learned merchants, the CSV
layouts the person confirmed, receipts (schema version 2, brief 31), the receipts' direction, kind, `paidFrom` and the
shop as read plus the corrected shop names (schema version 3, brief 33), one's own categories' icon and colour (schema
version 4, brief 36), bank payments’ own names and merchant name rules (schema
version 5, brief 43), category sides and other-side offers (schema
version 6, brief 69), money paid back (version 7), fixed-cost marks (version 8), and import history, pending work,
key provenance and bank-provided balances (version 9). Version 10 adds import inclusion, balance provenance,
typed account balances, and deletion gaps. Brief 426e amended V10 with statement balance breaks.
`LedgerSchemaCurrent` names the version the app and tests open. `LedgerMigrationPlan` moves older stores through
each migration stage in order. A model change adds the next version once an uploaded build has saved that schema.
`ReceiptBookTests` opens a version 1 store, `ReceiptCorrectionTests` a version 2 one, and `OwnCategoryLookTests` a version 3
one. **Own categories' looks** (brief 36, `Model/OwnCategoryLook.swift`): an icon from a word of the name (English and
German, matched on word beginnings), else the next unused of a spare set, and a colour no default category has; stored
with the category when it is made, never two alike while icons are left. **Counting** (briefs 35, 37): own transfers
never move with a shop's other payments. Import matching uses keys, aliases and the booking evidence below. The counting paths have tests
(`PhoneCountingTests`, `PhoneConversionTests`). **The picker** sorts once the taps stop (`CategoryPickerModel.settle`,
half a second) or when it closes, and rebuilds the dashboard only when it closes (brief 39). **Off the main thread**
(brief 39, measured: a settled burst held the main thread 404 ms at 5,000 payments, now 0.2 ms): SwiftData ran the
`@ModelActor` ledger's jobs on the main thread even when made elsewhere, so `PhoneLedger` has its own serial queue
(`PhoneLedgerExecutor`, the context made and used only there); the sort, the counts and the dashboard's input are built
inside the ledger (`PhonePickerWork.swift`), so the big arrays live and die there too; the engine's `JSContext` is made
off the main thread (`AresiumEngine.bundledForPhone`), since JavaScriptCore runs its clean-up timers on the run loop it
was made on; values are set only when they changed, and the picker's rows are equatable. Signposts: subsystem
`de.ares-empire.aresium`, category `picker` (`PickerTiming`; Instruments on the phone shows them); the timing run:
`TEST_RUNNER_PICKER_TIMINGS=1` with `-only-testing:AresiumTests/PickerTimingTests`.

## Settings (brief 57)

**Settings (brief 57):** `AppLock` caches biometric availability; its `LAContext` checks run off main on launch,
foreground and opening Settings. The dashboard observes only cached reminder eligibility, so refreshing Messages
or changing its other choices does not invalidate it. A category picker model lives for one opening (it was made anew on every
redraw). The app's own work in Settings measured at most 1.4 ms (1,250 payments) and 4.6 ms (5,000) per step on the
simulator; the longer main-thread turns that remain are iOS drawing the sheet and its pages (and the test driver).
Measure on `codex-57`: build Aresium, then `python3 scripts/57-settings-timing.py after 1250 --prepare` (also 5000;
use a fresh phase name for each run, `--app <saved app>` for a baseline). DEBUG `-sampleSize` fills an exact-size fictional store over a year;
`-settingsTimings` uses real authentication availability and the fake notification center with live scheduling paths.
Signposts: `settings.mainTurn` in category `settings`, plus `PickerTiming`'s work spans. Raw wall/CPU main-run-loop
turns, work spans, UI logs and summaries go to `build/57-*`. The driver resolves coordinates and checks state outside
measured windows, since accessibility snapshots add overhead; whole busy turns still include UIKit/SwiftUI rendering.
Learned merchants are rebuilt from corrections when the bundled engine changes
(`PhoneBackend.sortIfNeeded`); `PhoneBackend.sortingRevision` sorts the store once after an update that changes the
app's own sorting (`categories-and-sorting.md`). If sorting or rebuilding the rules fails, opening and restoring
continue with the stored payment categories. The sort stays due for the next launch.
**Moving over** (builds before 22 kept one store per account in `Aresium/<account
id>/`): when there is no `local/` store, the most recently changed older store (its newest file) is moved (never
copied) to `local/` at the first open; with several, the others stay untouched where they are (logged, category
`storage`). **Lifecycle:** Settings → Delete Aresium data on this iPhone and the lock's "Forgot the code?" delete
the store. Settings → Your data on this iPhone offers Categories, Receipts, Imports, Export (one JSON file,
schema 12 with import history, inclusion flags and account balance evidence, the single category source, receipts, cash entries, corrected shop names, payment names, category sides, default personal names,
links of money paid back (brief 202) and fixed-cost marks (brief 208), `Aresium-<date>.json`, through the share sheet), Restore
from an export (only into an empty store, all or nothing; chosen categories and corrected shop names are replaced;
schema 1–11 files still restore). Schema 10 (brief 387): payments can be in Savings & investing without it being chosen.
A file from a newer version says so and asks for the update (`LedgerError.newerExport`, since schema 10; older builds
call such a file damaged). Nothing is restored either way.

Deletion first takes the phone out of use and invalidates outstanding work. The ledger ends on its own executor,
rolls back unsaved changes and refuses further reads and saves. The holder also waits for a store still opening and drains
the notification scheduler. It then removes the store files, the bank outbox, message defaults and notifications,
sum choices and the widget snapshot, and opens an empty store. If removing the store fails, reopening retries any
interrupted import against the retained store. The live store and its workers survive in-app language changes.

## Import history (brief 396)

Settings → Your data on this iPhone → Imports lists each readable file and one Earlier imports entry per account for
payments that predate V9. A payment remains while any import contains it. The confirmation shows which payments and
linked data will be removed and which surviving payments change category. Deletion unjoins receipts and removes
references to deleted payments in the same save. It keeps the file's attempt id so Retry cannot recreate a deleted import.

An import is named by the day it came in, "Import 14 Nov 2026" (brief 400); on a day with more than one import each
name adds its time. Imports in the same minute get " (2)", " (3)", … in the order of their import time (then their
id), the first keeping the plain name (the lead's default, the owner may change it); a clock set back within a minute
can change that order. Days and minutes are the iPhone's own. `ImportNames` makes
the names from the whole history, so the list, an import's page and the check's "From Import …" line agree.

Primary keys reserve their payments before aliases. When the same file has two distinct keys for one stored
payment, the colliding alias and the imports that used it move with its row. The row goes through normal matching
against free candidates in its own booking group. A candidate already seen separately in one of those imports
cannot take the row. Same-day bank rows are compared within the account,
rounded cents and currency. References and bank-provided balances take precedence. IBAN and whole-word matches need
exactly one partner on each side. Conflicting references, bank-provided balances, IBANs or counterparty names veto a
match, including a manual merge. Tied and uncertain rows are added and shown for review with the details that differ.
Import counts record what happened at the time, and open checks are counted live.

Each key records the imports that supplied it. A payment's memberships are the union of those imports. Deleting
an import drops unsupported keys. If the primary key expires and another key survives, a surviving key becomes the
primary key and the payment keeps its ID and original row. Schema 12 exports include the memberships and the
required inclusion flag for every import. The V8 migration and pre-11 restore assign Earlier imports. The V9
upgrade also assigns them when there are no import records and every payment has absent or empty membership.
Malformed memberships appear in Imports and the affected payments stay outside the numbers. Unreadable balances
also appear in Imports. Export checks both before writing a backup.

Leaving out a file preserves the file, payment edits, receipts and links. A booking counts once while any valid
membership belongs to an included import. Automatic sorting and matching can use all stored bookings. Manual
financial choices use the counted ledger. A duplicate-only import can bring a booking back into the numbers.

The Imports screens say each count in plain words (brief 426d, `ImportPresentation`): the line above Leave out / Take
back in says what the button does to the numbers ("Leaving it out takes 23 of its 25 payments out of the numbers.
Other imports keep the rest in."), with no confirmation; a left-out import carries a quiet "Left out" tag in the list
and on its page; the deletion's and the merge's lines each say what happens to payments, one short sentence with its
plural. When every import that brought payments is left out (read from the imports' own state, not from the counted
rows: a booking after today, a malformed payment or PayPal's bank funding has no row while its import still counts),
Numbers offers Imports (Settings → Imports) whatever cash entries there are: "Open Imports" under the empty message, or,
when cash entries or receipts still give a month, a card "No bank payment counts" under it
(`PaymentAdmission.everyImportLeftOut` → `Dashboard.everyImportLeftOut` → `DashboardStore.everyImportLeftOut`). An import's
summary shows its unread bookings on a line of their own in the warning tone. DEBUG: `-sampleLeftOut <part of a file
name>|all` leaves imports out in the phone sample, `-openImport <part of a file name>` opens that import's page in
Imports (with `-openSheet settings -openImports`), `-openDeleteImport` then opens its deletion, `-sampleImportResult -sampleUnread <n>` shows a summary with
unread bookings.

Each bank balance observation keeps the import that supplied it. Upgrading a legacy balance requires an Earlier
import that owns the original booking key. The dashboard receives individual import spans, the original admitted
bookings and balance evidence. Deletion saves the inclusive day range of each consecutive run of removed bookings
in the account, separately by currency. Those gaps can outlive an account record and travel with a backup. Imports
deleted before V10 and periods never imported leave no gap record. Final statement boundaries close each end of an
unreliable statement's range independently, and readable booking dates widen any closed end. If all booked entries
have readable dates and the problem is a skipped booking, those dates can close both ends. A statement whose final
start is after its final end proves neither, so both ends stay open. CAMT takes the earliest final opening and the
latest final closing day. MT940 pages of one account whose interim closing and next interim opening differ stay one
chain, and the page after the gap reports a mismatch over the whole chain. An open start is stored as `1900-01-01`;
the end is the latest of every problem start and end and readable booking day, plus the Gregorian day after import
when an end is open, so a stored range never ends before it starts. The range applies even when all bookings were
skipped or the import is left out. Deleting the import saves its range as a deletion gap. Schema 12 backups keep
both kinds of break, and V9 stores migrate without them.

A file's initial save records pending sorting and receipt matching. Retry preserves its inclusion flag and
resumes due work. Deletion and merge apply the sort and link effects shown in the confirmation in one save.

## Known limits

- A bank submission already handed to the network when deletion starts can still reach the server. Deletion stops later sends and retries from that work.
- Removing several files is not atomic. A filesystem error partway through removal can leave a partly removed store or outbox, and Try again can only open the files that remain.
- If Aresium publishes a new widget snapshot between the widget's read and removal of an obsolete one, the cleanup can remove the replacement. The widget can stay blank until Aresium publishes again.

## Engine, Fonts & licences, sample launch arguments

Settings →
About → Fonts & licences also lists the shop list's name-suggestion-index notice (BSD-3-Clause,
`BundledLicence.shopList`, Aresium only). **Engine:** `bash scripts/aresium-engine.sh` runs `npm run engine` in
aresium and copies the bundle (its commit in `Engine/engine-version.txt`), the engine's test files and the licence
notice (`Engine/name-suggestion-index-licence.txt`); the bundle is never edited by hand. A confirmed layout keeps every field the engine gives it: `CsvLayout.idStyle` ("vrbank", aresium brief 85) carries the id formula that keeps a VR Bank file's ids when a spreadsheet re-saved it (`LayoutIdStyleTests`); a new engine layout field needs its Swift twin, or saving drops it. Launch arguments (DEBUG):
`-samplePhone` (a made-up store in a temporary folder, filled through the real import; `-sampleTourOnly` only the tour's
nine months, without the fixed-date February files: the App Store screenshots, brief 397), `-samplePhoneEmpty` (the
first screen; `-importData` taps Import data at launch: the file picker; `-sampleImport` imports the tour's made-up
bank file as if picked, so on the empty store the category picker opens after it as after a real import),
`-sampleOverview` (Overview, not Current), `-layout numbers|categories|graph` and the chooser's
(`dashboard-and-graph.md` → Layouts; with only one month of data each graph is one point, drawn as a stem with a dot,
`ChartAxis.singlePointDomain`, `OneMonthTests`), `-openSheet settings`, in the picker
`-sampleTick <id,id,…>` (ticks those), `-sampleUntick <category id>`, `-scrollToCategory <id>` and
`-samplePickerDone` (then Done: the dashboard with the result line counted again), `-sampleLayout` (an unknown bank's
CSV: "Does this look right?"; `-sampleReading 2` the second reading, `-sampleReading columns` the column check),
`-sampleFormat` (that file confirmed and imported: the result with the send card; `-formatBank <name>`,
`-formatPhase sending|sent|kept|refused|badName`, `-formatMessage <the server's sentence>`, `-openFormatDetails`
"What is sent?", `-formatFocus` the keyboard on the name), in the guide (`-openGuide list -guideSearch <a name no bank
matches>`) `-bankRequest` (the name and Send open) and `-bankRequestPhase sending|sent|kept|refused|personal`
(`-bankRequestMessage <the server's sentence>`), `-sampleCategory <name> -sampleMonth <YYYY-MM>
-samplePhoneTransaction <text>` (a payment's detail; `-samplePhoneSwitch <category>` switches it, then the merchant
question; `-openOriginal` opens the bank's own row and shows the page's end; an own transfer:
`-sampleNotCountedList -sampleCategory "Own transfers" -sampleMonth 2026-02 -samplePhoneTransaction PayPal`, the
sample's made-up PayPal bank line), `-sampleImportResult` (the result line); `-sampleOwn <names>` (own categories in the sample), `-openCategories` (Settings → Categories),
`-sampleRecategorise` (the change sheet; `-samplePick <category>` picks one); the lock in memory: `-sampleLock faceID|code|both` (the code is 123456), `-sampleUnlocked` (open at launch),
`-sampleWrongCodes <n>`, `-openCode` (Settings → Lock → Own code), `-openCodeEntry set|change|remove`. Tests:
`PhoneModeTests`, `PhoneBackendTests`, `PhoneStoreTests` (with the moving over), `PhoneEngineTests`,
`PhoneLookTests`, `LockTests`, `SupportContactTests`, `CategoryRouteTests`, `FileCheckTests`, `BankFormatTests`,
`BankRequestTests`, `FirstScreenTests`, `ImportThenCategoriesTests`, `CategoryCountsTests`, `PaymentPageTests`,
`OneMonthTests`, `ReceiptCaptureTests`, `ReceiptBookTests`.
Screenshots of every screen in both looks and languages, and at the largest text size: `build/18-*.png`
(2026-10-27); without an account and the lock: `build/22-*.png`, contact sheet `build/22-sheet.png`; the unknown
file's window and sending: `build/23-*.png`, contact sheet `build/23-sheet.png`; the first screen, the lighter tour
with the lock and contact, the guide's no-match and sent states: `build/25-*.png`, contact sheet `build/25-sheet.png`;
Import data's file picker, the category picker after an import with its numbers, the dashboard after ticking (both
languages and looks, the largest text size): `build/27-*.png`, contact sheet `build/27-sheet.png`; the payment page
(phone, own transfer, bundled sample, the tour's payment steps): `build/28-*.png`, contact sheet `build/28-sheet.png`.

## Targets

Targets: `Aresium` (app), `AresiumWidgetExtension` (widgets, folder `Aresium/AresiumWidget/`, embedded in the
app), `AresiumTests`. `Aresium/AresiumShared/` is compiled into both app and widget (theme, `AppTheme`, `AppGroup`,
widget snapshot); everything else belongs to one target. App Group `group.de.ares-empire.aresium` in both
entitlements files (on the simulator Xcode embeds them as "simulated" entitlements; on the phone it needs
the paid team).

## Info.plist

`Aresium/Aresium/Info.plist` holds only what build settings cannot (document types: the share sheet offers
"Aresium" for `.csv`/`.xml` exports and MT940 `.sta`/`.mt940`, an imported type `de.ares-empire.aresium.mt940`; not
`.txt`, which iOS knows only as plain text, so Aresium would be offered for every text file; `.txt` statements are
picked inside the app; not `.zip` (brief 204): the engine reads no ZIP, it only answers "Unzip the file first", so
Aresium would be offered for every zip on the phone just to refuse it; the picker and a drop still take a `.zip` to
say so); it is merged with the generated plist and excluded from the folder's resources in the project file.

Since build 25 (aresium brief 240) the engine reads ZIP and Excel files, and the Info.plist also declares `.zip`,
`.xlsx` and `.xls`; the `.zip` sentence above is from brief 204.

## Local places memory gate (briefs 95 and 98, 2026-11-01)

Adopted: the packed OpenStreetMap places list (`Engine/de.places.bin.gz`) stays loaded for the app's lifetime, about 13 MB above baseline (12.40–13.68 MB, about 94 ms once at the first phone engine's start). The budget for bundled data is under "Decisions" in `docs/apps/Aresium.md`. Both measurement reports: `docs/reviews/2026-11-01-local-places-memory-gates.md`.
