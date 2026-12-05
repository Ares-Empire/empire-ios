# 390: Aresium, three layouts and their chooser

Status: merged 2026-12-05 (PR 22; 936 Aresium tests; known limits in the PR; the order of the app's windows and the receipt joins get their own work)
Branch: `claude/390-aresium-layouts` · Worktree: `../empire-ios-390-layouts` · Model: Claude agents on Opus (it is about the look), a fresh one per step
Review: one fresh Codex reviewer (a normal app change: the sums are the engine's, and a revert takes it all back)

## Goal

Aresium opens on a very simple screen: one result, income, expenses, the past months. Whoever wants more picks another
layout the way iPhone wallpapers are picked: hold, swipe, use.

## Read first

- `AGENTS.md`, `CLAUDE.md`, `docs/apps/Aresium.md`; in `docs/apps/aresium/`: `dashboard-and-graph.md`, and for step 3
  `first-run-and-import.md` (the tour)
- The drafts in `~/empire-ios/drafts/aresium-app-store/aresium-layouts/` (local only): `NOTES.md` and `screens/`. This brief
  wins where they differ. Take content and order from them and build with the app's own pieces.
- `Screens/DashboardScreens.swift`, `Model/GraphSetting.swift`, `Model/MonthResult.swift`, `Model/CurrentMonth.swift`,
  `Model/TourModel.swift`, `ContentView.swift`

## Settled: do not re-open (owner, 2026-12-04)

- Three layouts: **Numbers** (the default for everybody), **Categories**, **Graph** (today's screen). German: Zahlen,
  Kategorien, Diagramm.
- Numbers is the top of draft `03-simple-B-strip` with the month list of `01-simple-A-light`.
- The switch is the chooser of drafts 20 to 24, also in Settings.
- No accounts yet: no Accounts row, and the result is no button and has no chevron. Leave a place where both can come later.
- Nobody's old graph choice is carried over. `GraphSetting` and its key go; the layout takes their place.

## Build

### Step 1: the layouts

**The setting:** `DashboardLayout` (`numbers`, `categories`, `graph`), key `aresium.layout` in the app's defaults, not in the
export, an unknown value reads as Numbers. One type answers what each layout shows; no view compares layouts by itself:

| | Numbers | Categories | Graph |
|---|---|---|---|
| Start screen | the new screen | Current/Overview, three numbers, one list | today's |
| A month's page | three numbers, no graph | three numbers, no graph | today's |
| Overview | its own page, with its graph | the switch, no graph | the switch, with its graph |
| Graph on a category's months and a name's page | yes | no | yes |
| "Graph moves away when scrolling" | always moves | no graph | the setting |

**Numbers**, from top to bottom:
- The month in small capitals in the middle ("NOVEMBER 2026"; while it runs "DECEMBER SO FAR"), the result as the big number,
  "Result" under it. While the month runs the number is in the second ink and the line says "Result until 11 December": the
  day of its newest bank payment; without one "Result so far".
- **Income** and **Expenses** as two cards beside each other. A tap opens that month's page on that side.
- While no category is chosen: the card that opens the categories, as on the other start pages. `DashboardStatus` too.
- **MONTHS**, with **OVERVIEW ›** at the right: opens Overview as a pushed page. Its graph, categories over all months and the
  average line are today's (expenses and income with the dots, as on a month's page).
- Every month the dashboard has, newest first: name, bar, result. The running month first, quiet, "December so far", without
  a bar. A small heading where a new year begins. One scale for all bars, gains to the right of one line, losses to the
  left in the expenses' red; the line stands where the largest gain and the largest loss both fit.
- A tap on a month shows its numbers above, in place (`showCurrent(month:)`), and the row is marked. It holds until the app
  goes to the background, as today. Which month opens is `CurrentMonth`'s rule. If the numbers are out of sight, the
  screen scrolls up to them.
- The band at the end, as on every start screen.

**Categories** (draft 19): the Current/Overview switch, the month with the other month's link, then Income, Expenses and Result
beside each other. A tap on Income or Expenses shows its list below, as does a sideways swipe; the line under the one shown
moves along. Result is only a number. No dots and no second heading or result line, as they would say the same twice. On
Overview the three are the sums over all months, with the average line of the side shown below them. The same head stands on
the month's page in Numbers and Categories; there only a tap turns the side, because a swipe right goes back.
- **The month's name on Current is a menu of all months** ("NOV 2026" with a small arrow down), newest first, the one shown
  ticked: without a graph there is no other way to an older month's summary. It shows the month in place, as in Numbers.
- What stands around the categories today stays: the note about money paid back, the Cash row, "Not counted", the empty
  page's way to the guide, the card while no category is chosen.

**All of it:**
- Results come from `MonthResult`, totals from `store.totals`. No new sum is written in a view. Today `MonthResult` is nil for
  a month without income and expenses and for Overview: the new screens show €0 there and the result over all months by the
  same calculation, while Graph's result line keeps appearing only where it does today.
- Widget links, a review message's month, the tap on a notification, search and "Not counted" work from every layout.
  Back from a page returns to the screen it was opened from.
- **Larger text:** the big number is never cut and has a size limit; the cards go below each other, the three numbers
  become rows, and on the months the bar goes and the amount moves under the name. Fixed heads never take so much room that
  the list can't be used. Six-digit amounts fit on an iPhone 17e.
- **VoiceOver:** "October, result plus 513 euros", with the selected trait and what a tap does; the cards read name and
  amount; the three numbers are a choice of two and a text.
- DEBUG: `-layout numbers|categories|graph`, in memory only. The existing launch arguments (`-sampleOverview`,
  `-sampleIncome`, `-openMonthPage`, `-openFixedCosts`, …) show the same content in the layout they run in.

### Step 2: the chooser

- **Opens** with a hold of half a second on an empty spot of the start screen: anything that is not a control and not the
  graph. A light haptic. Not on pushed pages, the first screen or in the tour. Also from Settings → Dashboard → **Layout**
  ("Numbers ›"), which takes the Graph switch's place; "Graph moves away when scrolling" shows only in Graph.
- **The chooser** (drafts 21 to 23): Cancel, "Layout", the three start screens drawn small with the person's own data, in the
  order Numbers, Categories, Graph, opening on the one in use; dots, name, one line, and **Use this layout** or "✓ In use".
  One line each: "The month in three numbers, then the months", "Three numbers above one list", "The graph above your
  categories". A tap on a card at the side brings it to the middle; a tap on the middle one uses it.
- **The cards are the real views**, scaled, without touches and hidden from VoiceOver, so they can't differ from the screens.
  They follow light, dark and red mode.
- **Motion:** opening, the screen shrinks into its card; using one, the card grows into the screen. Reduce Motion: a fade.
- Using a layout shows the start screen on Current, expenses, with all pages closed and without a month chosen before
  (`currentChoice`: a picked month, a review's, a widget's newest); from Settings, Settings closes too. Cancel keeps it all.
- VoiceOver: a card is adjustable or a list of three, with name, line and "in use"; the hold is also an action on the header's
  title.
- The cover in the app switcher and the lock work over it like over every other sheet. A widget link or a notification closes it,
  and Settings too when it was opened from there: otherwise the page it leads to stays covered.

### Step 3: the tour, samples and docs

- **The tour runs in the layout in use** when it starts. Its first steps depend on it, the rest stay as they are:
  - Numbers: welcome; a month ("Tap a month: its numbers show above."); Overview (its link); fixed costs; Overview's graph;
    search; the cards ("Tap Expenses: the month by category."); a category on the month's page; on as today.
    Its steps run over pushed pages (Overview, the month's page), where today's `target`, `prepare` and `update` expect an empty
    stack and the range switch: give them their own routes and their own "done".
  - Categories: as today without the graph, the income step points at the three numbers.
  - Graph: as today.
  - The Dashboard card says that the layout is chosen there, or by holding an empty spot on the start screen.
  The graph's card promises a day's page only where one opens. Every step still ends by doing the thing or with Next.
- `scripts/smoke-ios`: the Aresium journey passes in the default layout, and also takes a month and switches the layout
  through Settings. `scripts/showcase.py`: Numbers in dark and light come first; run it for Aresium and look at the images.
- Docs: a section "Layouts" in `dashboard-and-graph.md`, the tour's in `first-run-and-import.md`, the decisions in
  `Aresium.md`. Change what is no longer true instead of adding to it.

## Out of scope

The accounts page, import undo, the wider search, the icon, the widgets, the engine. No change to what counts where.

## Tests

- The layout: default, saved, unknown value, not in the export; the table above, row by row.
- The months: order, years, the running month with and without a bank payment, one month only, only losses, only gains, a
  month with transfers only; the bars' scale and line.
- The same totals in all three layouts for every month of the sample; with money paid back; the result over all months.
- Where links, review months, back and a switch of the layout lead, from each layout, with a page open.
- The tour in all three layouts: every step's target exists, Next gets every screen ready, the person's defaults stay.
- With real touches (AXe or a temporary UI test, 3 of 3): the hold opens the chooser on the wall and never on a card, row or
  the graph; scrolling, the sideways swipe, reading the graph and pull to refresh work as before; the chooser's swipe and use.
- `scripts/offscreens/offscreens.sh` on Numbers and in the chooser at rest: no shadow, mask or group pass.

## Done when

- `bash scripts/test-unit.sh Aresium` passes, and `--all` once at the end of step 3.
- **Machine rule:** only one Xcode build or test run at a time on this Mac. Look at `uptime` and for running `xcodebuild`
  first, and wait if one runs. Own simulator, named after this brief, deleted at the end.
- Screenshots `build/390-*.png` of each new screen in German and English, light, dark and red, on the iPhone 17 and 17e, and
  at the largest normal and the largest accessibility size.
- `scripts/strings.py check` shows 0 problems.

Each step ends with commits on the branch (made-up data only, no push) and a short handoff to the next: what exists, names of
the new types, what is left or doubtful.

## Final message

As in `AGENTS.md`, plus where you left the drafts or this brief, and why.
