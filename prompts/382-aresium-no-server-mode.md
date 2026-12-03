# 382: Aresium without server mode and without the shared Ares login

Status: merged 2026-12-04 (PR13, `8546a63`); the `ares-empire` docs lines below are still to do before the release
Branch: `codex/382-aresium-no-server-mode` · Worktree: `../empire-ios-382-aresium-no-server-mode` · Model: `gpt-6.2-sol`, effort `high` (a tight brief over many files; Astra's extra price buys little here)
Review: full (the update in place must not lose data): finders of both families, findings checked by the other

## Goal

Aresium has one way to work: the data on this iPhone. It has no Ares account, no session and no request with a token,
so its first App Store version holds no dormant feature (App Review Guideline 2.5.19). An update over build 27 keeps
everything a person has.

## Read first

- `AGENTS.md`, `CLAUDE.md`, `docs/apps/Aresium.md`, `docs/apps/aresium/storage-and-engine.md`,
  `docs/apps/aresium/lock-widget-messages.md`, `docs/SHARED.md` (Accounts, Contact & support, Settings)
- Line numbers are those of `main` at `ecd9473`. Build 27 is `9007fab`.

## Never change (the update in place hangs on these)

- **The lock.** `LockKeychain` (`Aresium/Aresium/Model/AppLock.swift:157-173`): service `de.ares-empire.aresium.lock`,
  account `lock`, group = Info.plist's `AppIdentifierPrefix` + `de.ares-empire.aresium`. **The Info.plist key
  `AppIdentifierPrefix` (`Aresium/Aresium/Info.plist:71-73`) stays**, though its comment calls it the shared login's:
  without it the group is wrong on a real iPhone, the item can't be read, the app stays locked (`isLocked = isOn ||
  unreadable`, `AppLock.swift:379`), and the only way out deletes the data. Change only the comment. The marker file
  `Application Support/Aresium/lock-in-use` (`:214-231`) keeps its path: a lock without it is deleted.
- **The store.** `PhoneStorage` (`PhoneStore.swift:1622-1729`) whole, with `moveOldStore()`, `oldStores()` and their
  folders named after account ids. It reads like account code; it moves people's data.
- **The app's defaults:** no key renamed or cleared. `aresium.mode.<account id>` is no longer read and stays where it is.
- **The widget's file** in `group.de.ares-empire.aresium`: same name, and it keeps saying `"phone": true`.
- Contact & support without a login, sending a bank's format, asking for a bank: same requests, no token.

## Build

Work in this order. After each step the six apps build and the tests of the apps it touched pass. Save the step's diff
as `build/382-step-<n>.patch` so it can be reviewed on its own.

### 1. Shared: an app without an account passes no session

- `SettingsScreen` (`Shared/Design/SettingsScreen.swift`): `session` becomes optional. Login apps keep their
  initializers. A new one, without `session` and `logOut`, takes the app's `EmpireAppIdentity`. No session: no account
  section and no account pages.
- `SupportForm` / `SupportSheet`: what sends is `enum Sender { case login(EmpireSession), contact(EmpireAppIdentity) }`.
  `sendsWithoutLogin` follows from it. `SupportSheet(session:…)` stays for the login apps; Settings without a session
  uses `.contact`. Same request and footer as today; the email field starts empty.
- Arestia drops its dummy session (`Arestia/Arestia/ContentView.swift:18-19, 104`). Aresium's Settings
  (`Aresium/Aresium/ContentView.swift:360-392`) uses the new initializer; `logOut` (`:994-1000`) goes.

### 2. Aresium: the tests that stay run on the phone's store (server code still there)

`PhoneBackend` gets one DEBUG hook, `beforeWork: ((Work) async throws -> Void)?` with `Work` = `dashboard, detail,
change, importFiles`. It is called once at the start of the matching public call, not by calls these make to each other.
Tests pause or fail the store's work with it, as they did with the fake server. Port these from
`AresiumTests.swift`, with the same expectations minus status codes, tokens and request counts (count `Work` instead):

`failedReloadPreservesStaleDashboard` :211 · `successfulChange…` :400 · `failedChange…` :435 · `savingDisables…` :451 ·
`successfulSaveSupersedes…` :471 · `importFailureShows…` :596 · `successfulImportReloads…` :630 · `filesReceivedBefore…`
:649 (before the store is open) · `importRefreshSupersedes…` :677 · `incomingURLs…` :698 · `anAlreadyStarted…` :737 ·
`bannerTimeIs…` :762 · `foregroundRefreshUses…` :910 (five minutes only) · `foregroundRefreshDeduplicates…` :927 ·
`importCompletingDuring…` :960 · `failedBatchRetries…` :1055 (without the logout) · `partialImport…` :1103 ·
`backgroundExpiration…` :1154; in `WidgetTests.swift` `sampleReload…` :169 and `liveReload…` :213 (`clear()` in place of
the logout).

### 3. Aresium: server mode and the login go

**Delete:** `API/APIClient.swift`, `API/APIClient+Transactions.swift`, and in `API/APIClient+Import.swift` everything but
`ImportFile`, which moves to `Model/ImportFileReader.swift` without `Codable` and `content`. From
`Model/AresiumBackend.swift`: `AresiumMode`, `BackendAuth`, `ImportPlan`, `ImportFileResult`, the protocol and
`ServerBackend`; `SwitchResult` and `MerchantFollowUp` move to `Model/PhoneBackend.swift`.

**Simplify:**

- `Model/ModeStore.swift` → `Model/PhoneStoreHolder.swift`, type `PhoneStoreHolder` (in ContentView `holder`). States
  `opening`, `failed(String)`, `open`. It keeps: opening the store once, `start`, `retry`, `deleteLocalData` in today's
  order, `showFixed`, `debugShow`, `holdForSample()`. It has no session, client, defaults marker or remembered mode
  (its `defaults` only go to `PhoneBackend`). `storeGeneration` is the one counter: after the store opened **or failed
  to**, a result from before a deletion changes nothing (today `switchID` stops a `CancellationError` from showing
  "could not open your data").
- `PhoneBackend`: the same calls without `auth:`. `importFiles` and `recount` use `[PhoneImportResult]`, which takes
  over `failed`, `layoutGuess` and `bankFormat`. `mode`, `isReady`, `importPlan`, `importExtensions`, `setTags` go
  (`saveTags` is the one).
- `DashboardStore`: no `session`, `generation` or server initializer; `phone: PhoneBackend?` replaces `backend`, and
  `use(_:)` takes it. `refreshOnForeground` (`:312-327`) loses the 12-hour login renewal, keeps the 5 minutes and
  `messages?.refresh()`. `averageEngine` stays for the sample.
- `TransactionDetailStore`, `ImportStore`: no token, generation-of-login or `as? PhoneBackend`. One `importFiles` call,
  no request size. `sessionChanged()` becomes `storeOpened()`; files that come before the store is open still wait
  unread (`ImportStore.swift:65-69, 200-236`). The initializer with a client goes.
- `ContentView`: no session, `SampleAccount`, `PushCenter` or marker (`:71-113`); no `.waitingForLogin`,
  `restoreFeedback`, `followMarker`, or `onChange` on the session (`:262-264, 305-334, 689-701, 836-850`).
  `onEmpireForeground` becomes part of the app's own `scenePhase` handler: on `.active` first `store.appReturned()`,
  then `refreshOnForeground()`, then `outbox.sendWaiting()`. `importTypes` is always `PhoneImportTypes.all`.
- "Forgot the code?" (`:705-714`, `LockScreen.swift:115-146, 306-357`): `deleteLocalData()`, then `lock.reset()`, as
  today; `forgotLogsOut` and its text go. A failed deletion still leaves the lock on.
- Messages: `MessageContext.phone` and `setPhoneMode(_:ledger:)` become `storeOpen` and `setStore(_ ledger:)`
  (open = not nil). When they are called, and what they schedule, stays.
- `MainScreen.choose` (no `waitsForServerLogin`; `hasMode` → `storeShown`), `FileDrop.targetOn`, `ImportButton`
  (`ImportControls.swift:50-82`: without choices only the sample's "Not available" button, no file picker),
  `ImportFileReader` (one list of extensions, the phone's; `noExports` goes), `DebugLaunch.testingSession`,
  `TourModel.swift:552-553, 595-600` (the tour keeps its real `PhoneBackend`).
- Widget: `WidgetSnapshot` loses `account`; `phone` is always written as `true`. `readShown()` takes no defaults: a file
  without `phone: true` (a server's numbers) is deleted and never shown.

**Entitlements:** `Aresium.entitlements` and `AresiumWidget.entitlements` lose `group.de.ares-empire.shared`. In
`Aresium.entitlements` the Keychain group `…de.ares-empire.shared` is **replaced** by
`$(AppIdentifierPrefix)de.ares-empire.aresium`, the group the lock already names. Evidence: the lock has named its own
group since its first commit (`dba637d`); the only item in the shared Keychain group is the login
(`Shared/Auth/TokenKeychain.swift`); the shared App Group holds `empire.hasLaunched`, `empire.login.account`,
`empire.push.devices` and Aresus's widget data; everything of Aresium is in its own group (`AresiumShared/AppGroup.swift`),
its container or its own defaults. If `LockTests/theKeychainItemIsAresiumsOwnOnTheSimulator` fails, stop and say so.

**Tests whose subject goes:** in `AresiumTests.swift` :96, :108, :128, :201, :241, :338, :375, :523, :570, :578, :615,
:825, :894, :945, :990, :1018, :1038, :1084, :1124, :1138, :1230; in `PhoneModeTests.swift` all but
`launchWithoutALogin…`, `filesWait…`, `theSettingsRow…`, `exportWrites…`; `widgetReadsOnlyTheMarkersAccount…`,
`signedInAresium…`, and the server lines in `FirstScreenTests`, `FileDropTests`, `ImportThenCategoriesTests` :69.

**Tests that move:** these cover the login the other apps use and exist only here. Move them to
`Empire/EmpireTests/LoginTests.swift` with the identity `.empire`: :138, :154, :168, :178, :191, :228, :853 (403 and
503, without the widget), :884, :1211, :1225, :1295, :1305, :1316. The read half of `SharedLoginProbe` (:1498) moves to
`ArestemisTests`; switch `scripts/check-shared-login.sh` and `scripts/test-unit.sh:152` to Arestemis and run the script.

**Stays:** `server-dashboard.sample.json` / `.expected.json` with `ServerSampleMatchesWebsiteTests` and
`choicesUseServerPickOrder…`: they pin the list logic the phone uses. `-sampleData` stays, as the bundled sample without
a store (screenshots, about 15 test files, the widget's placeholder). `DashboardStore(sample:)` takes a `Dashboard?`, so
these tests hand in the fixture.

### 4. Shared: what only Aresium's optional account used

Delete `Shared/Design/SignInSheet.swift`, `SettingsAccountSection`, `SettingsApp.offersSignIn` and `signInNote`,
`-openSignIn` (`Shared/AppRoot.swift:291`), `EmpireAppIdentity.accountOptional`, `supportWithoutLogin` and `hasAccount`
(`EmpireSession.swift:9-30, 118-119, 317, 424`), the `accountOptional` branches in `AccountScreens.swift` (:130-260) and
`SettingsScreen.swift` (:282, :323), and `keepsData` in `LogOutQuestion.swift`. With them go
`leavingAnAppThatNeedsNoAccount…` (`AccountTests.swift:487`), `theAresAccountSection…` (`FirstRunTests.swift:333`),
`onlyAresiumSends…`, and the `keepsData: true` cases; `LogOutQuestionTests` moves to EmpireTests.
**In the login apps every branch that remains is the one they take today.** `EmpireAppIdentity.aresium` and its place in
`all` stay: the Empire app names the account's services with them. `SampleAccount`'s `.signedIn` stays (Aresus's share
sheet uses it).

### 5. Values only the server filled, texts, docs, privacy

- The payment page: `city`, `country`, `trip`, `tripKind`, `placeType`, `recurring` in `TransactionDetail`, their rows
  and words, and the reasons `rule` and `llm` (`PaymentPage.swift:48-55, 73-76, 131-196`). The phone always sends nil
  (`PhoneBackend.swift:545`). Their tests go too; the sample detail gets `"categorySource": "starter"`. A dashboard
  row's `city` is something else and stays.
- "%@ is too large (max 25 MB before JSON encoding)" becomes "%@ is too large (max 25 MB)", German "%@ ist zu groß
  (max. 25 MB)". Then `scripts/strings.py sync` and `check` (0 problems). No other new text.
- Comments and docs say what is true now, without "server mode" or "both modes": `docs/apps/Aresium.md` and its topic
  files (the decision becomes "one mode, no account, no shared login or groups", B382), `docs/SHARED.md`,
  `docs/ARESTIA-APP.md:35-37`, `docs/apps/Arestia.md:85`, `CLAUDE.md:35`, `scripts/smoke-ios/README.md`,
  `scripts/release-resources.json:58`, `Shared/EmpireShared.swift:3`. Note in `storage-and-engine.md` that `Shared/`'s
  login code is still compiled into Aresium, as into Arestia, and nothing there creates it.
- `Aresium/Aresium/PrivacyInfo.xcprivacy`: **User ID goes.** Email Address, Name (optional) and Customer Support stay,
  linked: the contact form. **Other User Content is added, not linked**, App Functionality: the bank's name and file
  layout a person chooses to send. They are kept up to 12 months, so Apple counts them as collected, and the optional
  exception doesn't fit. Required reasons stay (`CA92.1`, `1C8F.1` for its own App Group, `C617.1`); their comments lose
  the mode, marker and push record. The widget's manifest changes only its comments.
- `docs/APP-STORE.md`: the same in both tables (:20, :46) and under "Why these" (:63-66, :73-77), with the exception to
  "linked: Yes" (:39-40); no account in the Test Information summary (:108-126), :155-156 and Missing item 1. Review notes
  also name the red look (a tap on the ARESIUM band at a screen's end), since the app explains it nowhere.

### 6. New tests: the update keeps everything (`AresiumTests/UpdateInPlaceTests.swift`)

- `aresium.mode.fictional0000001` = `server` in the defaults, and a filled store: in `local/`, and again only in an old
  `<root>/fictional0000001/`. The holder opens it, with the same payments, hand-made category, learned rule, receipt,
  cash entry and sums.
- A deletion while the store is still opening ends on an empty open store, never on `failed`.
- The widget's file as literal JSON: build 27's (`"phone":true`) is shown; a server's (`"account":"…"`, with `phone`
  false or missing) is deleted; what the app writes now contains `"phone":true`.
- The lock's service, account, group ending and marker path as literals, and that the app's Info.plist has the key
  `AppIdentifierPrefix`.

## Settled: do not re-open

- The protocol goes: its only conformers are the server's and the phone's. The sample has no backend, the tour uses a
  real `PhoneBackend`, no test has a fake one.
- No session object in Aresium, not even a dummy, so a token is impossible by type.
- `PhoneBackend`, `PhoneLedger`, `PhoneStorage` and `-samplePhone` keep their names.

## Out of scope

- The other apps' login, server calls and entitlements. Splitting `Shared/`.
- The build number, uploads, App Store Connect.
- `~/aresium`: older builds still ask `/api/mode`. For later, once none is in use: the route (`src/web/server.ts:161-164`),
  `empireMode` and `APP_SERVER_MODE_USERS` (`src/web/empire-auth.ts:13-29, 122`), their tests, `docs/API-DATA.md:218,
  231-247`. Bearer tokens stay there (the hub's `/api/pulse`).
- `ares-empire` (the lead, at release): `docs/PRIVACY.md:176-188, 360-366`, `docs/ARESIUM-FOR-OTHERS.md:49-57, 308`.

## API

None new. Aresium's only requests are `POST https://auth.ares-empire.de/api/collections/{contact,bank_formats,bank_requests}/records`,
without `Authorization`, each after the person's tap on Send (a bank's format or name that could not go is sent again later).

## Done when

- `bash scripts/test-unit.sh --all` passes. The final message lists every removed test with its reason: subject gone,
  moved to, or ported as.
- These print nothing:
  `git grep -nE "EmpireSession|EmpireShared|LoginMarker|TokenKeychain|SampleAccount|Bearer|aresium\.de/api|AresiumMode|ServerBackend|BackendAuth" -- Aresium/Aresium Aresium/AresiumShared Aresium/AresiumWidget`
  and `git grep -niE "server mode|accountOptional|offersSignIn|supportWithoutLogin|hasAccount|SignInSheet" -- Aresium Shared Arestia Empire docs/apps docs/SHARED.md docs/APP-STORE.md docs/ARESTIA-APP.md CLAUDE.md`
- **The update, rehearsed on `codex-382`.** Build `9007fab` from a copy inside `build/` (`git archive`), signed as
  `scripts/test-unit.sh` signs (never `CODE_SIGNING_ALLOWED=NO`: that drops the Keychain groups).
  1. In the old app, without launch arguments: import a made-up bank file through Files, choose categories, move a
     payment by hand with its shop, add cash, rename a payment; German, dark, graph off, adding up on; lock with a code
     and Face ID.
  2. Quit it and **don't open it again** (it would ask the real account server). Set the remembered mode `server` and
     the login marker, and write a made-up token with the Empire half of `SharedLoginProbe`.
  3. Install the new app over it. It asks for the code and takes it; everything from 1 is there; the row counts of
     `local/ledger.store` are the same as before; the made-up token is still in the shared Keychain (the Arestemis half).
     Screenshots `build/382-update-*.png`.
- `codesign -d --entitlements - --xml` on the built app and widget shows only Aresium's own groups.
- The sample tap-through of all five apps in both languages and looks (`scripts/smoke-ios/README.md`), Arestia's
  Settings and contact form by hand. Screenshots of Aresium's and Arestia's Settings, ending with About.

**For the reviewer, where harm would stay silent:** (1) the lock: the Info.plist prefix and the Keychain group can be
wrong on a real iPhone while the simulator is green; (2) `moveOldStore` and `deleteLocalData` in the renamed holder;
(3) the widget's `phone` flag; (4) step 4 in the login apps. **Before the upload** the lead checks the signed build's
entitlements; the owner's first update is done after he saved an export, with the lock on.

## Final message

As in `AGENTS.md`: files changed per step, the exact build and test summary lines, the list of removed tests, the
rehearsal's observations, what is missing or doubtful.
