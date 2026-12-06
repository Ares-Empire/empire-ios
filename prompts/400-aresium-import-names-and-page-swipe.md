# 400: Aresium, imports named by their date, and a swipe turns the pushed pages

Status: merged (PR35, 7 Dec)
Branch: `codex/400-import-names-page-swipe` · Worktree: `../empire-ios-400-import-names-page-swipe` · Model:
`gpt-6.2-sol`, effort `high` (two small, well-bounded changes; the swipe needs care with gestures that race, which high
effort buys cheaply; Astra's extra cost isn't needed for this size)
Review: one fresh Claude reviewer (normal app change; a miss shows in the owner's first use and is easy to undo)

## Goal

Two changes the owner asked for after trying 1.0 on his iPhone (2026-12-06):

1. Imports in Settings → Imports are named after the day they came in, not after their file. His words: "Id make the
   default name of imports numbered or dated in their title (of when it was imported) so prob just smth like 14. Nov
   2026 or Import 14.11.2026".
2. On the pages pushed from the start screen (Overview, and a month's page from the Income/Expenses cards), a sideways
   swipe turns between Expenses and Income. Today only a tap on the dots at the top does. His words: "if you go from
   there to the overview you cant swipe to get to income, you have to press the little circle up top. Id make it so a
   swipe moves it too."

## Read first

- `AGENTS.md` and `CLAUDE.md` (always; → The look: "The back swipe stays the system's own"; → Languages; → Building,
  testing: gestures are checked with real touches)
- `docs/apps/Aresium.md`: its decisions, then only the topic parts on the dashboard pages and the import list
- Part 1: `Model/ImportPresentation.swift` (`title`, `date`, `imported`), `Screens/ImportHistoryScreens.swift` (the
  list row, the import's page, the delete confirmation, the check after an import, which names a candidate's import),
  `prompts/396-aresium-import-list.md` and `prompts/396b-import-list-look.md` (how the list was built and styled)
- Part 2: `Screens/DashboardScreens.swift`: `DashboardPages` (`swipesPages` and its comment), `PagesScreen`, and the
  dashboard's `NavigationStack` with `.backSwipe(...)` and its comment (the back swipe works from the edge **and from
  anywhere** on a pushed page; that is why a pushed page's pages turn only with a tap today). Find `backSwipe`'s
  implementation. `PageDots`, `PageTurn`, `ThreeNumbersHead`, `GraphMotion`, `SeriesChart` (a graph reads after a
  hold). The start screen's pager (`TabView` page style) is the behaviour to match. `prompts/56*.md` for the race
  that made the pushed pages tap-only.

## Build

### 1. An import's name is its day

- `ImportPresentation.title` returns "Import 14 Nov 2026" (German "Import 14. Nov. 2026"): the word Import and the
  day it came in (`importedAt`), in the app's language, day, abbreviated month, year (the formatter `date` already
  uses, without the time). When two or more imports in the list came in on the same day, each of them carries its time
  as well: "Import 14 Nov 2026, 17:52". Whether a day is shared is decided over the whole list (pass what the
  function needs; keep it pure and tested). "Earlier imports" stays as it is.
- The file name, when there is one, moves to a quiet line under the title in the row and on the import's page (the
  396b look: the same quiet style as the row's other lines). The row's "Imported <date, time>" line now repeats the
  title: drop it from the row; the import's page keeps the full date and time.
- Everywhere else an import is named (the check after an import: "In Aresium · from <file>, <date>"; the delete
  confirmation's headline if it names one; anything else you find), it is named by the same title, so the owner sees
  one name per import.
- Tests: the title in English and German, a single import on a day, two on the same day (both with times), "Earlier
  imports"; update tests that pin the old wording. Strings: `scripts/strings.py sync`, German via `fill`, `check` = 0.

### 2. A swipe turns the pushed pages

- On a pushed page with two pages (Overview; a month's page), a sideways swipe in the pages area turns Expenses ↔
  Income, sliding as the start screen's pager does, with the dots and the three numbers' line following as they do
  there. A tap on the dots keeps working.
- The back swipe stays the system's and must never get lost (the reason it was turned off, brief 56). The rule: a
  swipe from the left edge always goes back. Anywhere else, a swipe to the right on the first page (the leftmost)
  goes back as today, and on the second page it turns to the first; a swipe to the left turns to the second page, or
  does nothing on the second page. This is how a pager inside a pushed page behaves in Apple's own apps.
- Vertical scrolling of the lists, a graph's hold-to-read, a row's tap, long press and context menu, and list
  selection (brief 82: the back swipe waits until Done) behave as before. While a list selects, the pages don't turn
  by swiping either.
- Reduce Motion: the pages change without the slide, as on the start screen.
- The day sheet (`DaySheet`) already pages with a swipe: leave it.
- How you build it is your choice (the existing `TabView` pager with the back swipe given priority where the rule
  says so, or a horizontal drag driving the existing side-by-side slide). Keep it one implementation shared by both
  pushed pages, and update the comments that explain the old tap-only reason.

## Done when

- `bash scripts/test-unit.sh Aresium` passes (983 tests, 0 failures before this brief), `scripts/strings.py check` = 0.
- Real touches with AXe on your own simulator (iPhone 17, iOS 27.0, German), in the sample (`scripts/showcase.py` for
  the launch arguments), each counted and in the report: from Overview and from a month's page (a tap on the Income or
  Expenses card), 20 swipes from the left edge, every one goes back; 10 swipes left and right in the middle of the
  pages on each page, each doing what the rule says; 10 vertical scrolls of the list, none turns a page; a graph's
  hold-to-read still reads. Count the screens a DEBUG launch pushes (`CLAUDE.md` → gestures).
- Screenshots `build/400-*.png`: the import list and an import's page (German and English, light and dark, largest
  text once), and the Overview's second page reached by a swipe.
- Report: what changed per file, the touch counts, test and strings results, and anything you left.

## Settled: do not re-open

- The title is the import day ("Import 14 Nov 2026"), with the time only where a day is shared. Not a running number:
  a number would change meaning when an import is deleted, a date doesn't.
- Both pushed pages swipe (not only Overview): they are one component, and the owner meets both from the start screen.

## Out of scope

- Anything about what an import stores, matches, counts or deletes (`PhoneImports`, `PhoneLedger`, `PhoneStore`,
  `ImportBookingMatch`), and the start screen's own pager.
- The Numbers start screen's look: brief 401 changes it in parallel (`Screens/NumbersScreen.swift` and what only it
  uses). Don't edit that file; if your change needs it, say so in the report.
- No `project.pbxproj` changes, no commits or pushes (`AGENTS.md`).

## Rules for this Mac

- One Xcode build or test at a time on this Mac (another session's and brief 401's agent run too): check
  `pgrep -fl xcodebuild` before you start one and wait while another runs. Your own named simulator, deleted at the
  end; derived data in `build/`.
- Made-up sample data only.
