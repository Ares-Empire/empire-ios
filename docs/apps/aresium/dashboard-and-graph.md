# Aresium: Dashboard, lists and the graph

Part of Aresium's notes; start at `docs/apps/Aresium.md` (its decisions in force). Covers the layouts and their chooser, adding up names in a list, which month Current shows, the payment page, comfort on the dashboard, the graph and the header, reading a graph, the graph moving away, Not counted, the month's result, text colours in light mode, larger text.

## Layouts

**Three layouts** (brief 390, owner, 2026-12-04), one in use at a time:

| | Numbers / Zahlen | Categories / Kategorien | Graph / Diagramm |
|---|---|---|---|
| Start screen | one month's result, Income and Expenses as cards, every month with its result | Current and Overview: three numbers above one list | Current and Overview: the graph above the categories, the dots |
| A month's page | three numbers, no graph | three numbers, no graph | the graph, the dots |
| Overview | a page behind the start screen's link, with its graph and the dots | the switch, no graph | the switch, with its graph |
| Graph on a category's months and a name's page | yes | no | yes |
| Guide on an empty side, card while no category is chosen | start screen, a month's page, Overview | start screen | start screen |

- **`Model/DashboardLayout.swift` answers what each layout shows** (`start`, `overviewIsPage`, `head(_:)`, `showsGraph(_:)`,
  `showsMonthsGraph`, `pagesOfferTheStart`, `graphMoves(setting:)`, `offersGraphMotion`); the tour's steps ask it too. No
  view compares layouts: a new difference is a new answer there.
- **`LayoutChoice`** holds the one in use: `aresium.layout` in the app's defaults, not in the export; none or an unknown
  value is Numbers.
- **Numbers** (`Screens/NumbersScreen.swift`, `Model/ResultMonths.swift`): a tap on a month shows it above (`showCurrent(month:)`,
  until the app goes to the background), a card opens the month's page on its side. The running month is quiet and has no
  bar. All bars share one scale and one line, gains to the right, losses to the left.
- **The three numbers** (`Screens/ThreeNumbers.swift`): Income and Expenses turn the list below, Result is only a number. On
  a month's page a tap or a swipe turns it. In Categories the month's name on Current is a menu
  of all months, as no graph leads to an older one.
- Every number is `DashboardStore.result(_:)` or `totals(_:)`; no view adds up.

**The chooser**: a finger held for half a second on an empty spot of the start screen (`EmptySpotHold`: no control, not the
graph), or Settings → Dashboard → Layout / Ansicht. Not on pushed pages, on the first screen or in the tour. The start
screens stand beside each other as cards; a swipe turns the row, and the card used grows into the screen. Then the start
screen shows Current and expenses, without a page or a chosen month. Cancel keeps everything.
- The cards are the real start screens at full size, only moved, shrunk and cropped as they are drawn, so they can't differ
  from what is used and a frame of a motion lays nothing out. `LayoutChooser` holds the row's place and how near it is looked
  at, `CardRow` (pure) where each card stands. The card in use stands as the start screen does, also as far scrolled
  (`StartScroll`).
- **The row is the system's scrolling** (brief 392, owner, 2026-12-05): a horizontal `ScrollView` with
  `.viewAligned(limitBehavior: .alwaysByOne)`, one card a swipe however hard the flick, as the lock screen's wallpapers; it
  follows the finger, rests and bounces as UIKit does, and nothing of ours sets a speed, threshold or spring. It spans the
  screen, so the cards at the sides take swipes and taps too (`.paging` on a scroll view one card wide did not). A card's tap
  is a tap gesture in it, which a swipe cancels; a tap on a side card scrolls it to the middle. The dots, words, button and
  VoiceOver follow the scroll position (`LayoutChooser.position`); scrolling evaluates no card's body. Opening and leaving
  scale the whole row (`CardRow.lift`); leaving, the row drifts to the card it leaves for in the same motion, from where its
  scroll view comes to rest: a glide isn't stopped (taken elsewhere mid-glide, the scroll view went back to the card it came
  from). Each card is drawn back by what its frame loses to whole pixels, so the screen that takes over doesn't shift.
  `CADisableMinimumFrameDurationOnPhone` in Info.plist lets the app's own motions use a 120 Hz display.
- **It has a window of its own** (`Screens/LayoutChooserWindow.swift`), above the start screen and Settings, below the app
  switcher's cover and the lock: it is there and gone within a frame, with nothing sliding, and Settings closes unseen under
  it. As a cover over Settings it went first and left Settings standing there for two seconds.
- Reduce Motion: fades.

**Something from outside** (`Model/DashboardCover.swift`): a widget's link, a message's tap or an import link waits in one slot,
the newest wins, and nothing on the dashboard changes before it is followed.
- The chooser always goes, after the layout just taken in it was put in use. An open window closes by itself only if it is the
  only one and marked `makesWay`, "I hold nothing": Settings' first page, a day's page, a payment's page that isn't being
  changed, a receipt's page, the quick sort while no name waits and nothing is being saved. Every other window is the person's
  to close, so a new window stays unless it gets the mark.
- The link is followed once the way is clear (`ContentView.takeTurn`): no window open or closing, the app unlocked, the store
  open, the dashboard built, no tour. UIKit is asked each time whether a window is open, and who opens one whether it was asked
  for and isn't there yet (`AppWindows`, `asksForWindow`): the app itself, and the pages that show a day's page, a payment's page
  or the quick sort. That counts for a second: UIKit refuses a window while another comes, and its value stays set.
  What a window opens as it closes ("All from") gives way to a link that waits.
- The slot is emptied when a tour starts, the store closes, the data is deleted or the app goes to the background.
- The windows the app opens by itself (an import's file check, the categories, a receipt's question) take their turn the same
  way, after the slot and one at a time. One that is open stays until it is answered. One that UIKit refused, or the import's
  file picker, is asked for again once the window that came in its place has gone. The refused sheet needs another id then:
  SwiftUI never shows it under the old one, nor any other sheet until then.
- A shared file makes way the same way and is then received at once.

DEBUG: `-layout numbers|categories|graph` (in memory; the other launch arguments show the same page in each layout),
`-sampleLoss` (with `-samplePhone`: a month that ends below zero), `-sampleLarge` (one with six-digit amounts),
`-openLayouts start|settings` (the chooser), `-layoutsAt <0…2>` (the row standing there) and `-layoutsZoom <0…1>` (0: the
card fills the screen, 1: the row), both standing still, `-chooserSlow <times>` (the motions that much slower). Tests:
`DashboardLayoutTests`, `ResultMonthsTests`, `LayoutChooserTests`, `DashboardCoverTests`, and `CoverSheetTests` on the app's whole
screen with its real windows, used as with VoiceOver (`ShownApp`). Screenshots: `build/390-*.png`.

## Not counted

**Not counted** (brief 387): at the end of a month (Current and a month's page, both sides; never Overview), below the
categories and Cash, the payments in Savings & investing and Own transfers, each row only with payments in that month,
no heading without rows. The engine lists them in `transactions` with `categoriesIn` and `incomeBuckets` empty, so no
total, graph, average or fixed cost has them. `Model/NotCounted.swift` takes a month: `DashboardStore.notCounted(month:)`
(all months built once per dashboard) gives `NotCountedRow`s; `NotCountedSection` draws them (`NotCountedScreens.swift`).
- **The numbers** are positive, in integer cents and in the second ink. Savings: paid in minus taken out ("Paid in, not
  spent"), or the difference with "Taken out, not earned". Own transfers: the larger of the two sums, so a transfer
  seen from both accounts counts once and one seen from a single account still shows ("Between your accounts").
- **The list** (`DashboardRoute.notCounted`, `notCountedRoute`): the month's payments of the category out and in together,
  signed and in ink, the account's name in the second line (`Transaction.accountName`, set with the purpose). Its
  `PaymentListKey.side` is nil; `paymentList(_ route:)` reads either kind. Pages, the long press, adding up and selecting
  work as in any month's list. The payment's page and its change window write the amount in ink too.
- **Correcting:** the window there only switches (`CategoryWindow.offersAdd`): an extra category on a payment that counts
  nowhere would show nothing. A selection changes one direction at a time, so with payments out and in both ticked
  Category and Name are off and the bar says why (`SelectionBarState.note`); it has no item for money paid back.
- Tests: `NotCountedTests`. DEBUG: `-samplePhone -sampleNotCounted` (seven months of a made-up fund and transfers to a
  second made-up account; last month but two more is taken out), `-sampleCategory "Own transfers" -sampleMonth <YYYY-MM>
  -sampleNotCountedList` opens a list.

**Foreign currency** (brief 425): payments not in euros, whatever their category, have a third row after those two, only
in months with such payments. The engine (since aresium PR 6) keeps them in `transactions` on no side with their own
amount and `uncountedCurrency` (the code as the bank gave it; missing means euros), and never converts them: bank exports
carry no rate. The app reads the field leniently (`CurrencyMark`: any text is kept; a value that is no text still means
not in euros, under the code "?") and keeps it when the dashboard goes back to the engine, whose fixed costs and
average leave such payments out. `Transaction.isNotCounted` leaves them out too, so no euro number has them:
not Own transfers' or Savings' row, a name's sums or the search, the quick sort's cards, a selection (the list offers
none) or the widget. The row (`ForeignCurrencyRow`, `Model/ForeignCurrency.swift`) shows each currency's sum in that
currency, one under the other ("CHF 120.50", "USD 15.00"; a "+" where more came in), added as decimals so no amount
traps and every minor digit stays (`ForeignMoney.decimal`), with "Not in euros, so in no total"; its list
(`DashboardRoute.foreignCurrency`, `foreignCurrencyList`) has the month's payments with category and account in the
second line, no adding up and no selecting. Wherever one payment's amount stands (lists, its page, the
receipt's question and page, the import list) it is in its own currency with the ISO code where the language puts it
(`ForeignMoney.payment`: "−CHF 120.50", "−120,50 CHF"), never "€". Its category can be switched (the window only
switches); it still counts nowhere. Not yet: the search does not find such a payment by name, and the page's "Balance
after" is still in euros (balances are a later brief). Tests: `ForeignCurrencyTests`. DEBUG: `-samplePhone
-sampleForeign` adds made-up payments in francs and dollars to the month before the one Current opens on, where
`-sampleNotCounted` has its rows too (`-openMonthPage <YYYY-MM>` shows all three); `-sampleForeignList -sampleMonth
<YYYY-MM>` opens its list.

## The month's result

**The result line** (brief 387; `Model/MonthResult.swift`, `Screens/MonthResultLine.swift`): in Graph, under a
month's heading on Current and a month's page, never on Overview: "€2,664 received · Result +€897" on Expenses, "€1,767
spent · Result +€897" on Income (the other layouts show the result as a number of its own). The other side's total, then
income minus expenses from the engine's exact totals, so Not counted is in neither. A month still running says "Result so far" / "Summe bisher" (`Month.partial`). The second ink, no red or
green, no arrow and no tap: it is a sum, not a judgement, and it leads nowhere.
- The result is rounded by itself (`Money.signedTotal`: "+€897", "−€230", "€0"), so it can be a euro off the two
  rounded totals. Rounding it from them would instead be wrong by up to a euro against the month.
- No line in a month with neither income nor expenses. The line about money paid back stays below it.
- On one line while it fits, otherwise two, both at the right edge under the amount.
- Tests: `MonthResultTests`.

## Colours of text in light mode

**Readable in light mode** (brief 387; `AresiumShared/Theme.swift`): the bright colours are for lines, bars, icons and
fills. As text on the light wall they were hard to read: the income green 1.4 to 1, a category's name on its own tint 1.2
to 3.4 to 1.
- `Palette.incomeText` for the word Income and amounts received: #0F7046 in light mode (v3; it was #12784A, 4.6 to 1
  at its lowest), the bright green in dark and red. The graph keeps `Palette.income`.
- A category's name on its tile or chip is ink in every mode (it was `Palette.categoryText(_:)`, the category's colour in
  dark and red; the calmer look below).
- Overview's average line takes the second ink in every mode, like the month's result, which stands in its place one swipe
  away.
- Quiet grey for side notes and the expenses' red stay. Tests: `ReadableTextTests` (at least 4.5 to 1 for each, computed
  from the palette with every category's colour; it prints the table).

## Calmer colours (draft)

**A professional, clean finance tracker with a little Ares style** (the owner, 2026-12-11/12; draft v3 of 2026-12-12,
branch `claude/calm-colors`, build 37 for the owner's phone, after v2 was "too little colour, dark mode too monotone,
the glow still there"). Red and green for money out and in, errors red, sums in ink, one accent for what is chosen,
and each category's colour on its symbol only. `AresiumShared/Theme.swift` names the pieces:
- **A plain wall** in light and dark (no light at the top or in the corner); red mode keeps its own wall. Settings'
  and Support's wall too (`AppAccent.lightsWall = false` in `Palette.appAccent`; the other apps keep their light).
- **The accent** (the owner, 2026-12-12): steel blue, `0x345D92` light / `0x8FAADD` dark (`Palette.accent`,
  `Palette.appAccent` for the shared pieces; red mode's ink in red mode). A placeholder until Aresium's icon picks its
  own colour, so it is set in that one place. Settings' switches (`EmpireSwitchStyle(accent:)`), the picked tile, the
  Accounts page's graph, and a name's graph when its payments are in several categories.
- **Category colours, only on the symbol** (v3): a category's symbol in its colour inside a small square tinted faintly
  with it (`CategoryTile`, the change window's and the quick sort's `TileWell`, Settings' category list; the header of a
  category's page and the categories widget draw the symbol alone in it; Apple's Other category… menu too,
  `CategoryMenuIcon`). Tiles, rows, chips and bars stay neutral: `categoryTile` (the change window's tiles, chips),
  `categoryBar` (the share bars, the second ink); picked: `pickedTile` (a tint of the accent over the tile) with an accent edge and
  tick, the square keeping its category's colour. New category and Other category… have no fill and no square, and a
  dashed edge (`actionTileEdge`). Red mode keeps its own look: symbols in its quiet ink on `categoryWell`.
- **The harmonised set** (`AresiumShared/CategoryHue.swift`): 13 hues and slate, each a light/dark pair of about the
  same contrast to the wall (light about 3.7 to 1, so the symbol reads at 3 to 1 on its square; dark about 7.8 to 1, a
  little stronger, as colour on near-black looks paler), toned down from the engine's neon. The colours stay in the
  data (`Category.color`, `CategoryLook.color`, the export, `OwnCategoryLook.colors`); the screens draw a stored
  `#RRGGBB` in the set's hue nearest to it on the OKLCH wheel (`CategoryHue.of`), greys (OKLCH chroma below 0.09: Not
  sorted, Other, Own transfers, Fees, Work, Electronics) and anything unreadable as slate. `Palette.categoryMark(_:)`,
  `categorySquare(_:)`, `categoryLine(_:)` take the stored colour.
- **A category's graph in its colour** (its page; a name's page when every payment of the name is in one category,
  `NamePage.inOneCategory`).
- **Income and Expenses in their colours** (the owner's idea, 2026-12-12): on Numbers' cards and in the three numbers
  above Categories' lists and on a month's and Overview's pages (`ThreeNumbers`), so the same word has the same colour
  on every screen; the amounts in ink, "Result" in the second ink. The line under the side shown in its colour, and a
  soft light behind its sum (`SumLight`, `incomeLight` / `expenseLight`): an elliptical gradient on a rectangle, never a
  shadow, blur or material; it fades from one sum to the other with the pages, also with Reduce Motion. Expenses' text
  red is a deeper one in light mode (`expenseText` `0xBA0D27`, 5.7 to 1 on the wall) than the graph's `0xE11030` (4.2),
  and a lighter one in dark mode (`0xFF5269`) than the graph's `0xFF2D4B`, so "Income" and "Expenses" read at 4.5 to 1
  also on their sum's light. The Accounts page has no side: its heading and sum stay ink, no light.
- **Numbers' months:** a month that kept money has its bar in the set's green (`gainBar`), one that lost money in the
  expense red; the amounts in ink.
- **Amounts in Space Grotesk with even-width figures** (`AppFont.amount`, `AresiumShared/AmountFont.swift`; BRAND.md's
  first point: monospace amounts read as "a developer made this"), the app and its widgets; the lock's keys too. JetBrains
  Mono stays where something is shown as the bank or a file wrote it (an IBAN, the bank's own row, a file's columns, a
  receipt's read lines). `LongestWord.amounts` measures a column of them. The big number raises a leading euro to the
  figures' height (0.70 of the size, Space Grotesk's cap height). The other Empire apps keep `AppFont.number`.
- **Dark mode surfaces:** the cards are solid steps above the near-black wall (`card` `0x13151A`, `card2` `0x1B1D23`,
  the side cards `0x16181D`), so they stand apart by their surface; the dark `muted` is a step lighter (`0x7A8291`, 4.7
  to 1 on a card).
- A list's amounts (a page's categories, a category's months) stand in one column as wide as the widest
  (`ValueRow.amountWidth`), so every bar ends at one line.
- Money in is green wherever it stood blue (the payment's page, the change window's heading, the quick sort's card,
  money paid back's heading). An import's and a sent bank format's tick are ink.
- Tests: `ReadableTextTests` (`categoryColoursRead`: every hue's symbol at 3 to 1 on its square on a row, a tile and a
  picked tile, its graph line on the wall; `theCategoryHuesAreHarmonised`; `theAccentAndTheSumsLightRead`: the side
  names at 4.5 to 1 on the wall, their light and their card), `CategoryHueTests` (the engine's and own categories'
  hues, greys and nonsense as slate, the OKLCH maths).

**A category's page** (the owner, 2026-12-12, unsure that colouring the graph alone is enough; `CategorySummary`,
`CategorySummaryView`): at the top, as a finance app heads a category, the month Current shows with the category's
total in it ("NOVEMBER 2026 €422", running "DECEMBER SO FAR") beside "AVERAGE €371" / "DURCHSCHNITT" in the second ink
after a hairline, as the three numbers stand; one under the other at the accessibility sizes. The average counts the
months the side's average counts (`MonthlyAverage.over`: the engine picked them, finished months without a late first
month; a month without payments counts as €0); none below two finished months. Then the graph, calmer: its one line
in the category's colour (v3), no "Month" under it, the top's month marked (`SeriesChart.marked`). The months are
listed newest first, as Numbers' months, without the category's tile on every row (`ValueRow(category: nil)`); a month
still running stands in the second ink. A name's page shares the graph and the month list; its "Spent" and "Received" are ink, as their
amounts. Tests: `CategorySummaryTests`.

## Larger text

**Names and amounts stay whole as the text grows** (brief 387; `Screens/LargerText.swift`, `Screens/TileGrid.swift`). At
the standard size and below these pieces change nothing.
- **`WholeWords`:** text that wraps between its words and never inside one. Where the longest word doesn't fit, all of it
  is drawn at the largest size at which it does, never below the standard one. An amount is one word. For headings, the
  payment's and the sorting's names and amounts, category names and the names in lists.
- **`HeadingAmount`** (the start screen's heading, a day's, the fixed costs' and a name's page): heading and total below each
  other where they don't fit side by side, the total still at the right edge, above the result and the notes. The
  range line and Current's other month do the same.
- **`RowColumns`:** a row's amount beside its words, at the accessibility sizes below them. Names in lists take two lines
  above the standard size (`DynamicTypeSize.lines`), as many as they need at the accessibility sizes. Category names
  wrap at every size, in the header too.
- **The graph** keeps its height, so its words grow up to the first accessibility size. `ChartAxis.ticks` leaves out labels
  that would touch: every second one, then every third, the last always there.
- **Tiles** (`TileGrid`): two a row, every row as high as its higher tile, and one a row once a name's longest word wouldn't
  fit half the width. A wider symbol is drawn smaller in its column instead of reaching into the name. The header, the
  bottom bar and the tiles stop growing before their words no longer fit (`.accessibility1`, the tiles `.accessibility3`).
- Tests: `LargerTextTests`. Screenshots: `xcrun simctl ui <id> content_size extra-extra-extra-large` (the largest normal size)
  and `accessibility-extra-extra-extra-large`.

## Adding up names in a category's list

**Adding up names in a category's list** (brief 53, the owner's D after build 4: "10 Vinted purchases in Clothes in
October" as one row; `Model/PaymentSums.swift`, `Screens/SummedRows.swift`; payments with names): only how a month's list of a category shows (Current and Overview); totals, the category's numbers, the export
and the engine never change. **Choices** (`SumChoices`, the more specific wins): everywhere (Settings → Dashboard →
"Add up same names" / "Gleiche Namen summieren", off by default), a category (the icon), a name (the name's page's
switch "Add up in every category" / "In jeder Kategorie summieren", on a card under the totals), a name in a category
(the swipe and the long press); every level but everywhere on, off or not set, and **a choice equal to what the levels
above give is not set** (fix 58, the owner 2026-10-31: in Oct 2026 Kleidung the icon did nothing after Vinted was added up
and separated by hand), so Separate after Add up, or a switch turned back, leaves nothing that outvotes a later choice.

## The icon shows what the list shows

**The icon shows what the list shows** (on while every name with two or more payments there is one row,
`PaymentList.allSummed`), not the category's own choice; its tap (`toggleCategory(_:names:)` with the list's
`sumKeys`) gives the category the opposite, clears the name-in-this-category choices there and gives the tap's choice
to any name there whose own (name page) choice says otherwise, so it always means all or none in that list; the name
page's switch sets the name and clears its per-category choices. Keyed by the category's stable id (`DashboardStore.sumCategoryKey`: "id:groceries"
for Groceries and Lebensmittel, "id:custom-…" for one's own; the dashboard's own entries such as Refunds by name) and
the opaque `nameKey`. Kept in Aresium's defaults (`aresium.sums`, JSON, `PaymentSums(defaults:)`), not in the export,
deleted with Delete data and "Forgot the code?" (`PhoneStoreHolder.deleteLocalData`); tests and samples have an empty set in
memory (`DashboardStore(sums:)` defaults to it), the tour too, whose lists offer adding up on its own choices since
brief 59 (its addUp, sumIcon and allFrom steps; nothing is added up before them, so the rows earlier steps point at
stay single).
A choice keyed by a name key that later changes (a shop renamed gets an `own:` key) no longer applies. **The list** (`PaymentList`, built once per change of the dashboard or
the choices: `DashboardStore.paymentList(category:month:side:)` caches by `DashboardStore.revision`, which counts every
new dashboard, and `PaymentSums.revision`; the header's icon and the list read the same one): a name with two or more
payments there that adds up is one row where its newest payment would be (covered rows and rows without a name key
stay single). **The summed row:** the day's tile with a second tile peeking above it (`StackTile`, a stack, as SF
`square.stack`) and the count ("5×"), the name as the newest payment shows it, the days ("4–28 Oct" / "4.–28. Okt.",
Foundation's interval style), the net sum in cents with the list's sign and colour. A tap opens it in place: a card
(`palette.card`, the line, radius 12) holds the summed row, a hairline and its payments, each the usual `PaymentRow`
(tap, long press, swipe All); a tap closes it. Opening, closing, Add up, Separate and the icon animate with a spring
without bounce (0.38 s, `SumMotion`; Reduce Motion none): the card grows and clips its payments to its height, the rows
below glide. **The swipe** (`RowSwipeRule` with `count`): a single row whose name has more payments in the list shows
**Add up** / **Summieren** (`rectangle.compress.vertical`) and All; a summed row **Separate** / **Auflösen**
(`rectangle.expand.vertical`) and All; members of an open sum All only. The inner action is a raised tile (`Ink.card2`,
the edge, the first ink), All keeps its grey fill. Each action 84 pt (drawn 78, 6 pt gaps): one opens at 84, two at
168; the full swipe (the last, All) at max(open + 84, 55 % of the row): 168 for one (as before), 252 for two on an
iPhone 17's 378 pt row; past it All takes the whole room (`RowSwipeRule.widths`). VoiceOver actions by the same names.
The actions' words grow only up to the largest standard text size (fixed tiles; "Summieren" was cut at the largest
accessibility size), and a row's day shrinks into its tile there instead of turning into "…" (`DayTile` for every
tile since brief 55).

## The long press

**The long press** (`DashboardStore.rowActions(for: PaymentListEntry)`): a single row with a group in the list adds Add
up before "All with this name"; a summed row offers Separate and "All with this name". **The icon** (`SumCategoryButton`
in `ScreenHeader`, after red mode's X and before the gear): `square.stack` on the wall (brief 56: no box; on in full ink
with `square.stack.fill` at 24 % under it, its front tile lit, off the outline in muted ink; the filled symbol alone
reads as a jar); only on a category's month list while some name has
two or more payments there (not the Cash page, a name's page or a covered list); VoiceOver "Add up same names", a
toggle, On/Off. DEBUG (with `-samplePhone`): `-sampleSums on` (everywhere on, in memory), `-sampleSumOpen <text>` (opens
that summed row; `-sumsDelay <s>` first), `-sumsSlow <s>` (the motion stretched, for screenshots halfway),
`-sampleSwipe <pt> -swipeRow <text>` also on a summed row. Tests: `PaymentSumsTests` (`SumChoicesTests`,
`PaymentSumsStoreTests`, `PaymentListTests`, `RowSwipeTwoActionsTests`, `PaymentSumsStoreFlowTests`: the levels, the
clearing, a language switch, Delete data, the tour, the grouping, the menus). Screenshots: `build/53-*.png`.

## Which month Current shows

**Which month Current shows** (brief 215, the first-run review's finding 2: on 2 November a fresh import of three
months showed "Rent" and a two-point graph after "74 new"): one rule, `Model/CurrentMonth.swift`, read with the day the
person opened the app (`DashboardStore.openedOn`: at launch and on coming back from the background, never while the
app is open, so the start screen never changes its month under anyone): in a month's first seven days, while the
data's newest month is that running month and the month before it is in the data, Current opens on the month before
(the month review's month, a full month for the first look); otherwise on the newest month, as before. A month chosen
wins until the app goes to the background (`DashboardStore.CurrentChoice`, which holds what `reviewMonth` held): a
review message's, the range line's other month or one of its menu (Categories), a row of Numbers' months, or the newest
from a widget's link (`showNewestMonth`: the widget shows the newest). **The range line's other month**
(`OtherMonthLink` in `RangeLine`, Current only, in Categories and Graph): on the right of
"OCT 2026", in the line's small capitals a little stronger, "NOVEMBER SO FAR ›" / "NOVEMBER BISHER ›" (the running
month, `Month.partial`) or "‹ OCTOBER" / "‹ OKTOBER" back (`CurrentMonth.other`, `CurrentMonthWording`): one tap
either way, kept until the app goes to the background. An older month always has it, on any day (the one opened on in the
first days, a review's, one from the menu), and it leads to the newest; the newest month has it only in those first days,
back to the month before. Only the app's own dashboard has a clock (`DashboardStore(clock:)`): tests, the tour and previews
show the newest month whatever the day. DEBUG `-openedOn <YYYY-MM-DD>` pins the day (screenshots, the real-touch check).
Tests: `FirstRunTests`.

## The payment page

**The payment page** (brief 28, the owner 2026-10-27;
`Screens/TransactionDetailSheet.swift`, its words in `Model/PaymentPage.swift`): "Payment" /
"Buchung"; the shop, the amount, the booking date written out ("Sunday, 4 October 2026" / "Sonntag, 4. Oktober 2026");
the category's chip with a pen (brief 47: both open the change window), the sentence on why it is there moved into that
window's top (`PaymentWording.categoryReason`; phone `structural` "A transfer
between your own accounts.", `learned` "Aresium learned this from a change you made.", `starter` "Sorted by Aresium's
built-in list.", `manual` "You chose this category."; nothing for `none`, a payment not sorted, or a value it does not know); then Account (name,
IBAN in groups of four, "From your PayPal file" only when a PayPal payment's account is not called PayPal), To / From
(An / Von) by the direction, Payment text (Verwendungszweck; not when it repeats the title), Balance after, Value date
only when it is another day. No Source, Booking date or External ID rows. The bank's own row comes last, closed ("As in your bank's
file", or PayPal's). The labels form one column as wide as the longest (a `Grid`), above their values at the
accessibility text sizes. Its Edit and Unjoin are Apple's regular-size bordered buttons (brief 41; drawn 32 pt
tall, they take taps about 5 pt beyond their edges by themselves, measured on iOS 27.0; neither a tap area in the label
nor a content shape on the button widens that).

## Comfort on the dashboard

**Comfort on the dashboard** (brief 41, the owner's approved list of 2026-10-30,
`docs/reviews/2026-10-30-swipe-and-comfort.md`): **a long press on a payment row** (a month's list) is
Apple's context menu with what the row's page offers (`Model/PaymentRows.swift`: `DashboardStore.page(for:)` decides
what a row's tap opens and `rowActions(for:)` its menu, so the two never differ): a payment Change category (only when
its page shows Change), opening the same change sheet at once (`TransactionDetailStore.beginRecategorisationFromRow`:
it fills as the payment loads, or says why it could not, with Retry) with the same flow after it (the shop question,
learning, the tour's `paymentRecategorised`); a receipt or cash entry row Edit (the window its page's Edit opens,
`ReceiptEditSheet`; if it cannot open, the row's page opens); a withdrawal's covered row nothing (its long hold
opens its list, as a tap). The Cash page's movement rows have the same tap, long press and swipe since brief 47
(`DashboardStore.cashRows`: each movement's dashboard row; one the dashboard lists nowhere only opens its page). The back swipe and
this menu are the dashboard's shortcuts (`DashboardStack.shortcuts`): the tour turns both off while it holds the
screen (at the payment step the ringed row must open the page the card speaks of), except the rows' swipe and long
press at its swipe steps (`rowShortcuts`, brief 59). **The import result goes with a
swipe down** (`ImportStore.closesBySwipe`: where Close or the send card's Not now would, never while Retry and
Discard are offered or the format is sending, nor while the result scrolls; VoiceOver's escape does the same); a
success still goes by itself after 4.5 s. DEBUG `-sampleBannerDrag <points>` shows it moved as halfway through the
swipe (with `-sampleImportResult` or `-sampleFormat`). **Tap areas of 44 pt** (`minimumTapArea()` in `Screens/Components.swift`:
the area grows around a control drawn smaller, layout unchanged): the result's Close (brief 215: "Close" /
"Schließen", a key of its own; it was "Dismiss", which Aresium's catalog shared with Arestemis's "Entfernen", read as
removing the payments just imported), Retry, Discard, "What is
sent?" and Not now, the header's 42 pt buttons (`IconButton`, `headerButtonFace`) and the import button; the
Expenses/Income dots are 44 × 44 pt each. Tests: `DashboardComfortTests` (`PaymentRowMenuTests`,
`ImportBannerSwipeTests`, `LogOutQuestionTests`). Screenshots: `build/41-*.png`.

## The graph and the header

**The graph and the header** (brief 56, the owner's fifth round of 2026-10-31, items 5–7 in
`docs/reviews/2026-10-30-aresium-phone-test.md`). **The running month** (brief 215, the first-run review's finding
12: Overview's line fell at the unfinished month and read as "spent less"): every month graph (Overview's, a
category's months, a name's months) draws the stretch to a month still running (`ChartPoint.running`, the engine's
`Month.partial`) dashed, over a fainter area (`ChartStretches`: two series, no legend).
On day and month graphs the horizontal labels align with their points. Plot padding keeps the end labels inside the chart.

## Reading a graph

**Reading a graph** (every `SeriesChart`: the start screen's day and
month graphs, a month's page, a category's months, a name's months): a finger held still for 0.25 s on the graph
(`ChartHold`, UIKit's long press, `ChartReading.holdDuration`, 10 pt of wander) and then followed shows a dashed guide
line (`Palette.guide`, the website's `--guide`), a dot on the line ringed in the wall's colour and a one-line chip just
above the plot, over the axis's "EUR" (the website's `.chart-tip`: the day written out "Wed 14 Oct" / "Mi. 14. Okt."
or the month "Sep 2026", a dot in the line's colour, the amount to the cent; `ChartReading.chip`, `ChartPoint.title`,
the nearest point `ChartReading.nearest`), a selection haptic per point; letting go hides it. A drag that moves before
the hold is up stays the scroll's, the pages' or the back swipe's; once the hold has begun they give way until the
finger lifts. A short tap opens a month where one opens (`onPick`): Overview's graph that month's page, a category's
that month's payments, a name's its month (brief 55); a day graph's that day's page (brief 77; days show only in Graph). VoiceOver reads the points as
before (the finger's layer is hidden). DEBUG `-readGraph <index>` shows the chip on that point (every graph shown);
the debug log category `graph` records each point read (the real-touch check reads it). **A month's page**
(`DashboardRoute(monthPage:side:)`, `MonthScreen`, pushed on the dashboard's stack; the header shows the month and
"Expenses and income" / "Ausgaben und Einnahmen"): that month's pages of categories
(`DashboardPages`, headed as the layout says) over `DashboardScope.month(key)`. `DashboardStore` serves every scope (`.current`, which is the review
month while one is shown, `.overview`, `.month`): `totals(_:)`, `rows(side:scope:)`, `startChart(side:scope:)`,
`rangeLabel(_:)`, `route(category:side:scope:)`, `cashRoute(_:)`, `cashUnaccounted(_:)`, `monthPage(atChartIndex:side:)`;
the older `current:` forms call them. Its categories open that month's payments, its Cash row that month's Cash page.
Overview and a month's page share the same pager (brief 400). The left-edge swipe goes back on either side. Away
from the edge a right swipe on the first page goes back, and a swipe toward the other page turns to it, on the pages
and on their head (the dots, the three numbers) alike. The page pan yields at the left edge (20 pt), and UIKit's
content pop waits for the page pan's direction decision. The header's dots and three numbers still turn the pages with a
tap, and selection suspends both the pop and the page pan until Done. The line under the three numbers is set by the
pan, not read from the pages' geometry (which reports only where an animated slide ends): it follows the finger and
slides with the pages after a release or a tap.
DEBUG `-openMonthPage <YYYY-MM>` (with `-samplePhone`) opens it at launch.

## The Accounts page

**The Accounts page** (brief 426d; `Screens/AccountsMonthScreen.swift`, `Model/AccountsPage.swift`; route
`.accounts(month:)` from Numbers' Accounts row). Everything on it is a field of the engine's `AccountsProjection`
written out: the one sum in the app is "Counted differently" (payback + receipt-and-cash + covered cash + PayPal
timing). An unknown balance or total has no amount (never €0): Numbers' row shows "—" with "1 of 3 known", the header
shows the change since the first month instead of the total, a row shows "Balance unknown" and "Type balance". Any
engine failure (`error`, such as `reconciliationMismatch`) shows only "Accounts unavailable". The graph is the total
while today's total is known, else the change since the first month (signed axis); each `ChartPoint.segment` is a line
of its own, so a month left out, a month without a total and an unknown total between two month ends part the line.
A tap on a month, or VoiceOver's adjustable action on the graph, picks the month the card and the rows show; the
page opens on Numbers' month. The card: Result, Savings & investing ("paid in, paid out" beneath only when both moved),
Own transfers and Counted differently only when not zero, then On the accounts with "From … to …" only when both ends
are known and lie exactly the booked change apart (the ends come from balance anchors, the booked change from the
bookings, and anchors that disagree would contradict the line; the engine leaves bookings after today out of both).
The accounts are listed at the picked month's end, each with its month's change, known or not. The card's
lines and the rows show cents (`Money.precise`), so the shown lines add up to the shown total; the header's big number,
the graph's axis and Numbers' Accounts row stay in whole euros. The graph has no "Month" title under it (other graphs
keep theirs); for VoiceOver the graph is one slider, "Month", whose value is the picked month and its point
(`AccountsPage.spoken(_:)`), swiped up and down month by month (AXe shows a slider's number, the month's index, not
that text).

**Typing a balance** (`Screens/TypedBalanceSheet.swift`, `Model/TypedBalanceEntry.swift`): "Type balance" on a row
whose balance is unknown, or the pen on the row of any account that has a typed balance (also when the row's figure
comes from the bank: a typed balance that disagrees with a later bank file's closing for its day breaks the graph there,
and the pen is the way to fix or remove it; `Dashboard.typedBalanceAccounts` → `AccountsPage.Row.editsTypedBalance`),
opens a sheet built like Add cash's: the account's name, the
booked balance at the end of the day, in euros (a minus for an account in the red; "1.234,56", "1,234.56" and
"1 234,56" read, a space only between groups of three and "€" only at the start or the end, anything else is refused:
`TypedBalanceAmount`), the day (today by default, never after today, `TypedBalance.validate`), Save, and "Remove
balance" (with a confirmation) only when one is saved. While Save or Remove runs, the amount and the day take no
edits. Cancel asks before discarding a typed change (`DiscardingCancel`). The sheet keeps the ledger
revision it opened on and writes through `DashboardStore.setTypedBalance(_:accountID:matching:)`; when the data changed
meanwhile the store refuses, the sheet says "nothing was saved", the page loads again and the sheet takes the new
revision, keeping what was typed: never a silent overwrite.
DEBUG: `-openAccounts <YYYY-MM>` opens it at launch; `-samplePhone -sampleAccounts known|partial|break|failure`
(`Model/AccountsSample.swift`, made-up files on the tour's months) shows every account known (typed balances), 1 of 3
known, an account with a break (2 of 3 known), and the engine's failure; two months back has Own transfers, money paid
back and cash, four months back a fund sold. `-openTypeBalance <part of an account's name>` opens the sheet for that
row at launch, `-typedBalanceAmount <text>` types into it and `-typedBalanceStale` makes its revision stale, so Save
shows the refusal; with `-holdWork` a tapped Save or Remove waits a minute before it writes.

## The graph moves away

**The graph moves away** (Settings → Dashboard, under Layout and only in Graph: "Graph moves away when
scrolling" / "Diagramm weicht beim Scrollen aus", one line; `aresium.graphMoves`, `GraphMotionSetting` in
`Model/DashboardLayout.swift`, on by default, not in the export; the tour takes it when it starts,
`TourModel.graphMoves`; in Numbers the graph always moves): the graph is the first part of its list (each start page and
month's page, a category's months; the name's page always had it so), so it scrolls up with the rows and nothing of
its own runs per frame (no view body, no state; the pages line up only when a scroll rests); off, it stays above the
list as before. Measured on the simulator (Time Profiler, the same eight finger-held 400 pt drags each way): no hang
either way; 2.8 s of main-thread time with it on against 2.0 s off over the run, mostly SwiftUI's own updates of the
larger moving content (the graph and the rows it uncovers); Aresium's code under 4 % of it (the graph's axis labels,
which Swift Charts asks for again while the graph moves, and the pages lining up at rest). Instruments' Hitches do not
run on the simulator, so frame drops are for the phone to judge. In Categories and Graph the range picker has its own row
under the header; the Expenses/Income dots stand under it (on Overview's page in Numbers under the header), above the
pages, so they are always in reach; a sideways swipe moves a whole page with its graph and heading. When a
page's list comes to rest, the page beside it lines up (`GraphMotion.follow`: the same place while the graph is partly
there, at least the graph's height while it is wholly away), and again as its first sliver comes into view (a page
out of sight may not take a scroll); while the graph moves, a page's content is at least the screen plus the graph,
so two rows can take it away as well. DEBUG `-scrollGraph <points>` scrolls the shown page that far. **The header**
(`ScreenHeader`, every screen alike): each button on the wall without card or outline (`HeaderButtonLook`: a 19 pt
symbol in the second ink, drawn 42 pt, taps over 44 pt, 44 pt apart): red mode's X first (the others keep their
places when it comes), then the page's own (the start screen's search, brief 77, and import button, beside the gear
since brief 56, with its menu and spinner, the tray with the arrow in, `tray.and.arrow.down`, as the drop overlay's
since brief 215: the arrow out read as share or export; a category's select icon, brief 82, and icon of adding up), then the gear; the title stays in the middle of the screen while it
fits (`HeaderLayout`). The tour's `.search`, `.importButton` and `.settings` rings follow them there. Tests:
`GraphAndHeaderTests` (`ChartReadingTests`, `MonthPageTests`, `MonthRouteTests`, `GraphMotionSettingTests`).
Screenshots: `build/56-*.png`.
