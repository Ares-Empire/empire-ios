# Aresium (iPhone)

Aresium keeps its data on this iPhone. The engine is aresium's TypeScript (`aresium/src/engine`), bundled by
`scripts/aresium-engine.sh`. Plan and decisions for other people: `ares-empire/docs/ARESIUM-FOR-OTHERS.md`. Rules for every app: `CLAUDE.md`. Owner decisions are tagged "(owner, date)"; when one changes, change its line (git keeps the old one).

Read this page, then only the topic file for your task.

## Topics

| Topic | File | Covers |
|---|---|---|
| Storage and the engine | `docs/apps/aresium/storage-and-engine.md` | the store and its schema versions, moving over, the bundled engine and local places, Settings' and the picker's timings, targets and Info.plist, Fonts & licences, the sample launch arguments |
| Names, shops and search | `docs/apps/aresium/names-and-search.md` | payment names and own names, shop identities, one bank name per shop, renaming and a name's page, "All from <name>", name search, a day's page |
| Categories and sorting | `docs/apps/aresium/categories-and-sorting.md` | counting as it happened, category names/rename/removal, Savings & investing always there, category sides, Save in Add asks, quick sort, New category where a category is chosen |
| Selecting several payments | `docs/apps/aresium/selecting-several.md` | the selection data API, selecting on screen, renaming several, selecting by sliding |
| Money paid back | `docs/apps/aresium/money-paid-back.md` | linking a payment in to the expense it pays back, the amounts, the lists, several at once, whether it comes off the totals |
| Monthly average and fixed costs | `docs/apps/aresium/average-and-fixed-costs.md` | the average line under Overview's total, fixed and regular payments, Not fixed |
| Dashboard, lists and the graph | `docs/apps/aresium/dashboard-and-graph.md` | the three layouts and their chooser, adding up names in a list, which month Current shows, the payment page, comfort on the dashboard, the graph and the header, reading a graph, the graph moving away, Not counted |
| Lock, widget and messages | `docs/apps/aresium/lock-widget-messages.md` | the widget snapshot, the lock, local messages and their settings, notification taps |
| First run, import, bank guide, tour, files from outside | `docs/apps/aresium/first-run-and-import.md` | the first screen, Start tour, an unknown bank's file, My bank is missing, How do I get my file?, the tour, files from outside and dropped files |
| Receipts and cash | `docs/apps/aresium/receipts-and-cash.md` | receipts read from a photo, correcting receipts, cash entries, comfort in the windows |

## Decisions and rules in force

- B382: one mode, no account, no shared login or groups (owner, 2026-12-03). Imports, categories and payment data
  stay on this iPhone.
- Delete Aresium data and the lock's "Forgot the code?" remove the local store, sums, message settings and history
  and the bank outbox.
- It never registers a push device: messages are local only (`UNUserNotificationCenter`, alert and sound, no badge).
- A SwiftData model change adds the next schema version once an uploaded build has saved that schema. Every older
  export keeps restoring.
- The bank's original fields stay as they came: sorting, learning and receipt matching use them, and stored learning
  and rename rules stay keyed by merchant (display grouping may use a shop identity or an own name).
- The engine bundle is never edited by hand and its patterns are never copied into Swift; a new engine layout field
  needs a Swift twin, or saving drops it.
- Counting as it happened: every payment counts once, in the direction it went; no netting, no Refunds row; the only
  exceptions are cash covered by receipts and money paid back (owner, 2026-11-01).
- Savings & investing and Own transfers are always there and count on neither side (B387).
- A category's side decides only where it is offered, never where its money counts; menus stay short (owner,
  2026-11-01).
- Money paid back is linked only by hand, nothing is matched automatically; it stays optional and quiet: no prompts
  after an import, no badges, no offers anywhere else (owner, 2026-11-02). Euros only for now. Taking it off the
  totals is on by default (owner, 2026-11-18).
- Renaming opens with a single tap; the row swipe goes left only, with no direction setting; rows get no double tap,
  which would delay every tap (owner, 2026-10-30).
- The quick sort never changes an already sorted payment and never asks the shop question; its cards are "names",
  never "payees" or "Absender".
- Adding up names changes only how a list shows: totals, the export and the engine never change, and the choice is
  kept outside the export.
- B390: three layouts of the dashboard: Numbers, Categories and Graph (Zahlen, Kategorien, Diagramm). Everybody starts with
  Numbers, also who had the app before; a graph switched off then is not carried over. The layout is picked as an iPhone
  wallpaper is (hold, swipe, use), or in Settings (owner, 2026-12-04). It is kept outside the export.
- One type answers what each layout shows (`DashboardLayout`); no view compares layouts, and no view adds up a number.
- Since 1.0's release (2026-12-09) new builds go only to the internal group "Builder" (the owner) for testing; the
  external TestFlight group "Tester" gets no more builds: its people use the App Store version (owner, 2026-12-09).
- The tour is never offered by itself; it runs in the layout in use and explains everything coherently, so it is updated
  when a feature changes what the app does (owner, 2026-10-31); its veil stays light (owner, 2026-10-27). Its made-up
  data never shows outside it, and it never opens the person's store, changes settings, sets a lock, schedules a message, asks iOS anything or sends anything.
- Import opens the file picker at once; the category picker is offered after an import adds payments,
  only while no categories have been chosen (owner, 2026-10-27).
- Import texts use plain words, never "CSV" or format names, and the bank guide names no sources (owner, 2026-10-27);
  the fallback column picker shows the file's own headers, and the guide may quote the bank's own labels.
- Info.plist document types exclude `.txt`, so Aresium isn't offered for every text file; ZIP, XLSX and XLS are
  declared since the engine reads them (build 25).
- A receipt's total and card-or-cash choice are never learned; cash entries never join bank payments and never teach
  a category. A receipt image is never written and is released after reading; only the read rows and confirmed
  values are kept.
- Bundled data's memory budget (Claude's decision, 2026-11-01): under 25 MB may stay loaded for the app's lifetime;
  25–60 MB must unload after sorting and keep at most 5 MB; above 60 MB is not allowed.
- Security: the store uses complete file protection. The lock code is a salted PBKDF2-SHA256 hash (310,000 rounds) in
  Aresium's own Keychain group, named explicitly, `AfterFirstUnlockThisDeviceOnly`; wrong codes cause growing waits
  that survive a restart, and a clock set back never shortens one; a Keychain lock left from a deleted install is
  removed; the lock is optional and off by default; when on, it takes effect at launch and after more than 10 seconds in the
  background; "Forgot the code?" deletes the data.
- While the lock is on: widgets show only "Locked" and no numbers are kept; while the app is locked, shared files wait unread; messages hide
  amounts and day counts; turning the lock on clears delivered messages. Message progress stores no amounts.
- Sharing a bank's format is offered only for a confirmed layout that passes `shareableLayout`. Any header
  must have recognisable labels on the mapped date and money columns. Bank formats and requests go without a
  token. They carry the bank name, the layout for a format, the app version and language. The server checks again
  and discards the app version and language before saving the submission or emailing the owner.
- Copies of shared files are removed once read; leftovers are cleared at the next launch.

## Open

- Money paid back in currencies other than the euro.

## Bundled local places

The [local places file](https://aresium.de/osm/local-places-de.places.bin.gz) is hosted and returned HTTP 200
with `application/gzip` on 2026-12-04.
