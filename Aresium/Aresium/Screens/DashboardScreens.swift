import SwiftUI

struct DashboardRoute: Hashable {
    var category: String
    let side: DashboardSide
    var month: String? = nil
    /// The Cash page (brief 33): a month's (with `month`) or its months (Overview); `category` is unused.
    var cash = false
    /// A name's page (brief 44): every payment of one name; `category` is unused (`init(name:)`). With `month`, that
    /// month's payments of the name (brief 55, `init(name:month:)`).
    var name: PaymentNameRoute? = nil
    /// A month's page (brief 56): that month (`YYYY-MM`) as Current shows this month, opened from Overview's graph;
    /// `side` is the page it opens on, `category` is unused (`init(monthPage:side:)`).
    var monthPage: String? = nil
    var accountsMonth: String? = nil
    /// The search (brief 77): its field and the names it finds; `category` and `side` are unused (`.search`).
    var search = false
    /// The fixed costs page of `side` (brief 209: Regular income on the income side); `category` is unused
    /// (`.fixedCosts(_:)`).
    var fixedCosts = false
    /// Phone category pages follow personal names by their stable id.
    var categoryID: String? = nil
    /// Overview as a page of its own (brief 390), where the start screen has no switch to it (`DashboardLayout`); it opens on
    /// `side`, `category` is unused (`.overview(_:)`).
    var overview = false
    /// A month's list of Own transfers or Savings & investing (brief 387, `notCountedRoute`): its payments out and in
    /// together, as they count on neither side; `side` only keeps the wall of the page it was opened from.
    var notCounted = false
    /// A month's list of the payments not in euros (brief 425, `foreignCurrencyRoute`): out and in together, whatever
    /// their category; `category` is unused, `side` only keeps the wall of the page it was opened from.
    var foreignCurrency = false
}

extension DashboardRoute {
    /// A month's page (brief 56), opening on `side` (the page Overview showed).
    init(monthPage key: String, side: DashboardSide) {
        self.init(category: "", side: side, monthPage: key)
    }

    static func accounts(month: String) -> DashboardRoute {
        DashboardRoute(category: "", side: .expenses, accountsMonth: month)
    }

    /// Overview's page, opening on `side`.
    static func overview(_ side: DashboardSide = .expenses) -> DashboardRoute {
        DashboardRoute(category: "", side: side, overview: true)
    }

    /// The search (brief 77), from the magnifying glass in the start screen's header.
    static let search = DashboardRoute(category: "", side: .expenses, search: true)
}

/// Where a dashboard is: the screens pushed, Current or Overview, the expenses or income page, the payment open. The
/// person's dashboard keeps it in `ContentView`, the tour's in `TourModel` (so the tour can move it). What its pages show is
/// no part of it: that is the layout (`DashboardLayout`, brief 390).
struct DashboardPlace {
    var path: [DashboardRoute] = [] {
        didSet { followSelection() }
    }
    var current = true
    var side = DashboardSide.expenses
    /// The payment whose detail is open.
    var payment: Transaction?
    /// The day whose page is open (brief 77): a sheet over the dashboard, from a tap on a day of a day graph.
    var day: DayRoute?
    /// The payments ticked in the category's month list on top of the stack, while it selects (brief 82).
    var selection: PaymentSelection?
    /// The quick sort while it is open (brief 99): a sheet over the dashboard, from the card on Not sorted's list or the
    /// offer after an import.
    var quickSort: QuickSortFlow?
    /// The category list over the dashboard (brief 215): opened by the card shown while no category is chosen; the
    /// owner presents it (ContentView, as the one after an import).
    var choosesCategories = false

    /// Selecting belongs to the list on top: it follows that list (a category renamed meanwhile) and ends when another
    /// page is on top.
    private mutating func followSelection() {
        guard let selection else { return }
        if let top = path.last, top.isSameList(as: selection.route) {
            if top != selection.route { self.selection?.route = top }
        } else {
            self.selection = nil
        }
    }

    /// Shows a page: pushed on the stack, or, for a name's page already on it, back to that page (brief 55: All on a
    /// name's month's rows goes back to the name's page below rather than stacking a second copy of it).
    mutating func open(_ route: DashboardRoute) {
        if let name = route.name, route.month == nil,
           let index = path.lastIndex(where: { $0.name?.key == name.key && $0.month == nil }) {
            path.removeSubrange((index + 1)...)
        } else {
            path.append(route)
        }
    }

    /// A name renamed from one of its pages (`NamePageStep.follow`): every page of the name on the stack (the name's
    /// page and its month's) shows the new name in its place.
    mutating func follow(_ old: PaymentNameRoute, to new: PaymentNameRoute) {
        for index in path.indices where path[index].name?.key == old.key {
            path[index] = path[index].month.map { DashboardRoute(name: new, month: $0) } ?? DashboardRoute(name: new)
        }
    }

    /// Keep the open category pages on rename, and return calmly if their category was removed.
    mutating func followCategories(_ list: PhoneCategoryList) {
        for index in path.indices {
            guard let id = path[index].categoryID ?? list.id(named: path[index].category) else { continue }
            guard list.sortingIDs.contains(id), let name = list.name(of: id) else {
                path.removeSubrange(index...)
                return
            }
            path[index].categoryID = id
            path[index].category = name
        }
    }

    /// The start screen as it opens: Current on its own month, expenses, nothing over it. So it shows when another layout is
    /// put in use, which may have none of the pages open before.
    mutating func showStart(in store: DashboardStore) {
        self = DashboardPlace()
        store.showReview(month: nil)
    }

    /// Where a widget's link or a message's tap leads, whatever the layout and the pages open: the start screen on the link's
    /// month (the widgets show the newest), or a category's payments of that month over it. The import is the owner's. Only
    /// `DashboardCover.follow` calls it, once nothing lies over the dashboard any more.
    mutating func follow(_ link: AresiumURL, in store: DashboardStore) {
        current = true
        side = .expenses
        switch link {
        case .start:
            store.showNewestMonth()
            path = []
        case .review(let month):
            store.showReview(month: month)
            path = []
        case .category(let name):
            store.showNewestMonth()
            path = store.widgetCategoryRoute(name).map { [$0] } ?? []
        case .importData: return
        }
        payment = nil                                           // a list opened now would show it again, as its start screen the day
        day = nil
    }

    /// One page back, as the header's arrow.
    mutating func back() {
        if !path.isEmpty { path.removeLast() }
    }

    #if DEBUG
    /// The launch arguments' place in a layout: where Overview is a page, what was asked for over it lies over that page.
    mutating func arrange(for layout: DashboardLayout) {
        guard layout.overviewIsPage, !current else { return }
        current = true
        path.insert(.overview(side), at: 0)
    }
    #endif
}

/// The dashboard's navigation: the start screen (or what the owner shows in its place), a category's months and a month's
/// payments, each under the owner's header. The person's dashboard and the tour's are this same view on their own stores.
struct DashboardStack<Top: View, Root: View>: View {
    let store: DashboardStore
    let palette: Palette
    @Binding var place: DashboardPlace
    /// What the pushed pages show (`DashboardLayout`, brief 390); the start screen is the owner's.
    let layout: DashboardLayout
    /// The setting "Graph moves away when scrolling" (`GraphMotionSetting`, brief 56), for the layout that follows it.
    let graphMoves: Bool
    let band: AresiumBand
    /// The shortcuts: the back swipe on a pushed screen (`.backSwipe`, brief 38), which does what the header's back arrow
    /// does, and the payment rows' long press (brief 41), which does what a payment's or receipt's page does. They are on
    /// wherever those take taps; the tour turns them off while it holds the screen (`TourModel.holdsTheScreen`).
    var shortcuts = true
    /// The rows' long press and swipe on their own (nil: as `shortcuts`): the tour lets them work at its swipe steps,
    /// on the row its ring is on, while the back swipe stays off (`TourModel.rowShortcuts`, brief 59).
    var rowShortcuts: Bool? = nil
    private var rows: Bool { rowShortcuts ?? shortcuts }
    /// Holding an empty spot of the start screen: the chooser of the layouts (brief 390); nil where there is none.
    var chooseLayout: (() -> Void)? = nil
    /// "How do I get my file?" on the pages that stand in for the start screen's (`DashboardLayout.pagesOfferTheStart`); nil:
    /// not offered.
    var openGuide: (() -> Void)? = nil
    /// The header (and any line under it) of the start screen (nil) or a pushed screen.
    @ViewBuilder let top: (DashboardRoute?) -> Top
    /// The start screen.
    @ViewBuilder let root: () -> Root
    /// A name's page asked for in the day's sheet (a row's All, a payment's "All from"): pushed once the sheet has
    /// gone, so it is one on the dashboard's stack with the arrow and the back swipe.
    @State private var afterDay: DashboardRoute?
    /// The typed-balance sheet of an account on the Accounts page (brief 426d), from its "Type balance" or its pen.
    @State private var typedBalance: TypedBalanceModel?
    @Environment(\.dashboardCover) private var cover

    var body: some View {
        NavigationStack(path: $place.path) {
            VStack(spacing: 0) {
                top(nil)
                root()
            }
            .background { Wall(palette: palette) }
            .gesture(EmptySpotHold(held: chooseLayout))
            .toolbar(.hidden, for: .navigationBar)
            .tourSpotlight()
            .navigationDestination(for: DashboardRoute.self) { route in
                VStack(spacing: 0) {
                    // Brief 82: while its list selects, the header has All, the count and Done in place of the arrow,
                    // the title and the buttons (brief 200: in place, fading, at the page header's height).
                    PageHeader(selection: $place.selection, route: route, store: store, palette: palette) { top(route) }
                    if route.search {
                        SearchScreen(store: store, palette: palette, band: band, pick: open)
                    } else if route.fixedCosts {
                        FixedCostsScreen(side: route.side, store: store, palette: palette, band: band,
                                         shortcuts: rows, pick: open)
                    } else if let month = route.accountsMonth {
                        AccountsMonthScreen(store: store, month: month, palette: palette, band: band,
                                            typeBalance: typeBalance)
                    } else if let month = route.monthPage {
                        pages(.month(month), opensOn: route.side)
                    } else if route.overview {
                        pages(.overview, opensOn: route.side)
                    } else if let name = route.name, let month = route.month {
                        NameMonthScreen(route: name, month: month, store: store, palette: palette, band: band,
                                        shortcuts: rows, pick: open, follow: follow, back: back)
                    } else if let name = route.name {
                        NameScreen(route: name, store: store, palette: palette, band: band,
                                   showsGraph: layout.showsMonthsGraph, shortcuts: rows, pick: open, follow: follow)
                    } else if route.cash, let month = route.month {
                        CashScreen(month: month, store: store, palette: palette, band: band, shortcuts: rows,
                                   pick: open)
                    } else if route.cash {
                        CashMonthsScreen(store: store, palette: palette, band: band, pick: open)
                    } else if route.month != nil {
                        TransactionsScreen(route: route, store: store, palette: palette, band: band,
                                           selection: $place.payment, selecting: $place.selection, rowMenus: rows,
                                           pick: open, quickSort: { place.quickSort = QuickSortFlow(store: store) },
                                           openCategories: { place.choosesCategories = true })
                    } else {
                        CategoryScreen(route: route, store: store, palette: palette, graph: layout.showsMonthsGraph,
                                       graphMoves: layout.graphMoves(setting: graphMoves), band: band, pick: open)
                    }
                }
                .background { Wall(palette: palette) }
                .toolbar(.hidden, for: .navigationBar)
                // The hidden bar needs this mark for UIKit's own back gestures. On Overview and a month's page,
                // the pager yields to the edge gesture and the content gesture waits for the pager's direction
                // decision. While a list selects (brief 82), the back swipe and the page pan wait until Done.
                .backSwipe(shortcuts && place.selection == nil)
                .tourSpotlight()
            }
        }
        .task { if store.dashboard == nil { await store.reload() } }
        .onChange(of: store.revision) {
            if let phone = store.phone, let catalog = phone.catalog {
                place.followCategories(PhoneCategoryList(catalog: catalog, chosen: phone.summary.chosen))
            }
        }
        .onChange(of: store.phone?.importEdit) { _, edit in
            if let edit { place.selection?.ids.subtract(edit.removed) }
        }
        // A day's page (brief 77): a sheet, so a sideways swipe turns its sides and a swipe down closes it. It opens at
        // medium height: a day has a few rows, and the graph that was tapped stays in view above it.
        .sheet(item: $place.day, onDismiss: dayClosed) { day in
            DaySheet(day: day, store: store, palette: palette, shortcuts: rows) { route in
                afterDay = route
                place.day = nil
            }
            .presentationDetents([.medium, .large])
        }
        // The quick sort (brief 99): at full height, its cards one at a time; Done or a swipe down ends it.
        .sheet(item: $place.quickSort) { flow in
            QuickSortSheet(flow: flow, palette: palette)
        }
        // The typed-balance sheet (brief 426d): it saves through the store, which reloads the page it lies over.
        .sheet(item: $typedBalance) { model in
            TypedBalanceSheet(model: model)
        }
        .asksForWindow { [place.day?.id, place.quickSort?.id, typedBalance?.id] }
    }

    /// "Type balance" or the pen on an account of the Accounts page: its sheet, named as the page names the account.
    private func typeBalance(_ accountID: String) {
        guard cover?.link == nil else { return }
        let name = store.dashboard?.accountNames[accountID] ?? String(localized: "Account")
        typedBalance = TypedBalanceModel(accountID: accountID, name: name, store: store)
    }

    /// A month's page or Overview's.
    private func pages(_ scope: DashboardScope, opensOn side: DashboardSide) -> some View {
        let offers = layout.pagesOfferTheStart
        return PagesScreen(scope: scope, opensOn: side, store: store, palette: palette, layout: layout, graphMoves: graphMoves,
                           band: band, swipes: shortcuts && place.selection == nil,
                           openGuide: offers ? openGuide : nil, openDay: openDay,
                           openCategories: offers ? { place.choosesCategories = true } : nil, pick: open)
    }

    /// A page pushed (`DashboardPlace.open`), but not by a window that closes as a link waits: what came from outside wins.
    private func open(_ route: DashboardRoute) {
        if cover?.link == nil { place.open(route) }
    }

    /// A day's page opened (a tap on a day of a month's page; the start screen's owner opens its own the same way).
    private func openDay(_ day: DayRoute) { place.day = day }

    /// The day's sheet closed: the name's page asked for in it, if any.
    private func dayClosed() {
        guard let route = afterDay else { return }
        afterDay = nil
        open(route)
    }

    /// A name's pages following a rename (`DashboardPlace.follow`), in place, without the push animation.
    private func follow(_ old: PaymentNameRoute, to new: PaymentNameRoute) {
        var quiet = SwiftUI.Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) { place.follow(old, to: new) }
    }

    /// One page back (a name's month page whose month has no payments of the name left).
    private func back() { place.back() }
}

/// A pushed page's header, or while its list selects the selection's (brief 82) in its place. Brief 200: the two fade
/// into each other in place over selecting's motion (`SelectionMotion`), and the selection's keeps the page header's
/// height, so nothing under it moves. The selection is read here, through its binding, so the outgoing header fades in
/// the motion of whoever starts or ends selecting; the incoming one fades in by itself (`fadesIn`), as it took no
/// animation coming in (measured: it came in one frame, also with a transition's own animation).
private struct PageHeader<Top: View>: View {
    @Binding var selection: PaymentSelection?
    let route: DashboardRoute
    let store: DashboardStore
    let palette: Palette
    @ViewBuilder let top: () -> Top
    /// The page header's height, kept while the selection's stands in its place.
    @State private var height: CGFloat = 0
    /// This page has selected: its header fades back in at Done (and not as the page is first pushed).
    @State private var hasSelected = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let selecting = selection?.belongs(to: route) == true
        let motion = SelectionMotion.animation(reduceMotion: reduceMotion)
        ZStack {
            if selecting {
                SelectionHeader(selection: $selection, store: store, palette: palette)
                    .frame(minHeight: height)
                    .fadesIn(motion)
                    .transition(.opacity)
            } else {
                top()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    .fadesIn(hasSelected ? motion : nil)
                    .transition(.opacity)
            }
        }
        .onChange(of: selecting) { _, now in if now { hasSelected = true } }
    }
}

/// The start screen of the layout in use (`DashboardLayout.start`): the month in numbers, or the range picker on its own row
/// under the header (brief 56; the import button moved up beside the gear) and the pages of the range chosen.
struct StartScreen: View {
    let store: DashboardStore
    let palette: Palette
    @Binding var current: Bool
    @Binding var side: DashboardSide
    let layout: DashboardLayout
    /// The setting "Graph moves away when scrolling" (`GraphMotionSetting`), for the layout that follows it.
    let graphMoves: Bool
    let band: AresiumBand
    /// Current on the month it opens on, whatever month was chosen since (`DashboardScope.opening`).
    var asItOpens = false
    /// Where its lists rest (`StartScroll`); the chooser's cards are pictures of it.
    var rest = StartRest.unkept
    /// "How do I get my file?" under an empty page (nil: not offered).
    var openGuide: (() -> Void)? = nil
    /// A tap on a day of Current's graph: that day's page (brief 77; nil: the days open nothing).
    var openDay: ((DayRoute) -> Void)? = nil
    /// The category list over the dashboard, from the card shown while no category is chosen (brief 215).
    var openCategories: (() -> Void)? = nil
    /// Settings → Imports, from Numbers' empty message while no payment counts (brief 426d; nil: not offered).
    var openImports: (() -> Void)? = nil
    let pick: (DashboardRoute) -> Void

    var body: some View {
        let scope = DashboardScope(current: current || layout.start == .numbers)
        let shown = asItOpens && scope == .current ? .opening : scope
        switch layout.start {
        case .numbers:
            NumbersScreen(store: store, palette: palette, scope: shown, band: band, openGuide: openGuide,
                          openCategories: openCategories, openImports: openImports, rest: rest, pick: pick)
        case .pages:
            VStack(spacing: 0) {
                Picker("Range", selection: $current) {
                    Text("Current").tag(true)
                    Text("Overview").tag(false)
                }
                .pickerStyle(.segmented).frame(maxWidth: 260)
                .tourAnchor(.overview)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14).padding(.bottom, 2)
                DashboardStatus(store: store, palette: palette)
                DashboardPages(store: store, palette: palette, scope: shown, side: $side,
                               layout: layout, graphMoves: graphMoves, band: band, openGuide: openGuide, openDay: openDay,
                               openCategories: openCategories, rest: rest, pick: pick)
            }
            .id(layout)                 // another layout starts at the top of its lists
        }
    }
}

/// A scope's two pages on a screen of their own, pushed on the dashboard's stack: a month's page (brief 56, as the
/// website's), that month as Current shows this month, with its categories (each opens that month's payments) and its Cash
/// row; or Overview, where the start screen has no switch to it (brief 390). The start screen's pages over that scope; it
/// opens on the side it was opened from. What it offers is said by whoever opens it, so nothing is left out by default.
struct PagesScreen: View {
    let scope: DashboardScope
    let store: DashboardStore
    let palette: Palette
    let layout: DashboardLayout
    let graphMoves: Bool
    let band: AresiumBand
    let swipes: Bool
    /// "How do I get my file?" under an empty page (nil: not offered).
    let openGuide: (() -> Void)?
    /// A tap on a day of its graph: that day's page (brief 77).
    let openDay: (DayRoute) -> Void
    /// The category list, from the card shown while no category is chosen (nil: no card).
    let openCategories: (() -> Void)?
    let pick: (DashboardRoute) -> Void
    @State private var side: DashboardSide

    init(scope: DashboardScope, opensOn side: DashboardSide, store: DashboardStore, palette: Palette,
         layout: DashboardLayout, graphMoves: Bool, band: AresiumBand, swipes: Bool, openGuide: (() -> Void)?,
         openDay: @escaping (DayRoute) -> Void, openCategories: (() -> Void)?, pick: @escaping (DashboardRoute) -> Void) {
        self.scope = scope
        self.store = store
        self.palette = palette
        self.layout = layout
        self.graphMoves = graphMoves
        self.band = band
        self.swipes = swipes
        self.openGuide = openGuide
        self.openDay = openDay
        self.openCategories = openCategories
        self.pick = pick
        _side = State(initialValue: side)
    }

    var body: some View {
        VStack(spacing: 0) {
            DashboardStatus(store: store, palette: palette)
            DashboardPages(store: store, palette: palette, scope: scope, side: $side, layout: layout,
                           graphMoves: graphMoves, band: band, openGuide: openGuide, pushedSwipeEnabled: swipes, openDay: openDay,
                           openCategories: openCategories, pick: pick)
        }
    }
}

/// The pages of a scope (the start screen's Current or Overview, a month's page): their head, then the two pages side by
/// side, each with its categories and, where the layout shows it, its graph. The head is the Expenses/Income dots, each page
/// then heading itself with its side and total, or the month and its three numbers (`DashboardLayout.head`). It stays above
/// the pages, so it is always in reach, also while the graph is away (brief 56); only at the accessibility sizes the three
/// numbers scroll with the list, which they would leave no room. A swipe sideways moves a whole page, graph and all.
struct DashboardPages: View {
    let store: DashboardStore
    let palette: Palette
    let scope: DashboardScope
    @Binding var side: DashboardSide
    let layout: DashboardLayout
    let graphMoves: Bool
    let band: AresiumBand
    var openGuide: (() -> Void)? = nil
    /// A pushed screen's pages (Overview, a month's page): whether a sideways swipe turns them now (not while a list
    /// selects); they use a pan that leaves the back swipes theirs (`PushedPageRecognizer`). Nil: the start screen's pager.
    var pushedSwipeEnabled: Bool? = nil
    /// A tap on a day of a day graph (Current, a month's page): that day's page (brief 77; nil: the days open nothing).
    var openDay: ((DayRoute) -> Void)? = nil
    /// The category list, from the card shown while no category is chosen (brief 215; nil: no card).
    var openCategories: (() -> Void)? = nil
    var rest = StartRest.unkept
    /// The width and live drag offset of the pushed pages.
    @State private var width: CGFloat = 0
    @State private var drag: CGFloat = 0
    let pick: (DashboardRoute) -> Void
    /// How far the graph has gone up on the page shown, as its scroll last came to rest (0 at rest up to the graph's
    /// height): the other page takes the same place while it is out of sight, so switching pages never makes the graph
    /// jump (`GraphMotion`).
    @State private var graphAway: CGFloat = 0
    /// Where the pages stand while a finger or a tap moves them, for the line under the three numbers: read from the
    /// start screen's pager, set by the pushed pages' pan.
    @State private var turn = PageTurn()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var head: DashboardLayout.Head { layout.head(scope) }
    /// The three numbers are the first part of each page's list.
    private var headScrolls: Bool { head == .threeNumbers && typeSize.isAccessibilitySize }

    var body: some View {
        if let swipes = pushedSwipes {
            // A pushed screen's pages: the head is part of the swipe area, so a sideways swipe on the dots or the three
            // numbers turns the pages as one on the pages does (a tap on them still picks a side).
            column.contentShape(Rectangle()).gesture(pagePan(swipes: swipes))
        } else {
            column
        }
    }

    /// The pushed screens' pan (Overview, a month's page), whether it may turn the pages now; nil on the start screen and
    /// a chooser's picture.
    private var pushedSwipes: Bool? { rest.isPicture ? nil : pushedSwipeEnabled }

    private var column: some View {
        VStack(spacing: 0) {
            switch head {
            case .dots:
                // The area of the dots reaching over the pages below lies above them (`zIndex`).
                PageDots(side: $side, palette: palette).tourAnchor(.sides).padding(.vertical, 2).zIndex(1)
            case .threeNumbers:
                if !headScrolls { threeNumbers(shown: true).zIndex(1) }
            }
            if case let .picture(_, chooser) = rest {
                // A card of the chooser: the page shown alone, cut off above the home indicator as the pager cuts it.
                page(side).modifier(PagerCut(chooser: chooser))
            } else if pushedSwipes != nil {
                pushedPages
            } else {
                TabView(selection: $side) {
                    ForEach(head.sides, id: \.self) { page in
                        self.page(page).tag(page)
                            .onGeometryChange(for: CGFloat?.self) { [sides = head.sides] proxy in
                                PageTurn.position(of: page, in: sides, proxy: proxy)
                            } action: { _, position in
                                if let position { turn.position = position }
                            }
                    }
                }.tabViewStyle(.page(indexDisplayMode: .never))
                .coordinateSpace(.named(GraphMotion.pages))
            }
        }
    }

    /// The pages side by side as the pager lays them, the one shown in place; the pan (`pagePan`) and a tap on the head
    /// slide them.
    private var pushedPages: some View {
        let shown = head.sides.firstIndex(of: side) ?? 0
        return ZStack {
            ForEach(Array(head.sides.enumerated()), id: \.element) { index, page in
                self.page(page)
                    .offset(x: CGFloat(index - shown) * width + drag)
                    .allowsHitTesting(page == side)
                    .accessibilityHidden(page != side)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .clipShape(SidesOnly())
        .coordinateSpace(.named(GraphMotion.pages))
    }

    /// The sideways pan of the pushed pages, coordinated with the two back swipes (`PushedPageRecognizer`). The line under
    /// the three numbers is set here, not read from where the pages lie: their slide is an animation, whose end alone
    /// the pages' geometry reports. It follows the finger, and after the release it slides back under the side shown
    /// (`turn.position` nil) in the pages' own animation, as it does after a tap on the head.
    private func pagePan(swipes: Bool) -> PushedPagePan {
        let sides = head.sides
        let shown = sides.firstIndex(of: side) ?? 0
        let second = shown == 1
        return PushedPagePan(enabled: swipes && sides.count == 2 && width > 0, second: second) { translation in
            guard !reduceMotion else { return }
            drag = PushedPageSwipe.offset(translation, width: width, second: second)
            turn.position = PushedPageSwipe.position(shown: shown, drag: drag, width: width)
        } ended: { translation, velocity in
            withAnimation(reduceMotion ? nil : .default) {
                drag = 0
                turn.position = nil
                if let translation, PushedPageSwipe.turns(translation, velocity: velocity, width: width, second: second) {
                    side = sides[1 - shown]
                }
            }
        }
    }

    private func threeNumbers(shown: Bool) -> some View {
        ThreeNumbersHead(store: store, palette: palette, scope: scope, side: $side,
                         turn: rest.isPicture ? nil : turn, shown: shown)
    }

    /// One side's page, knowing whether it is the one shown.
    private func page(_ page: DashboardSide) -> some View {
        StartPage(store: store, palette: palette, side: page, scope: scope, shown: page == side,
                  graph: layout.showsGraph(scope), graphMoves: layout.graphMoves(setting: graphMoves), graphAway: $graphAway,
                  band: band, openGuide: openGuide, openDay: openDay, openCategories: openCategories, rest: rest, pick: pick,
                  namesItself: head == .dots) {
            if headScrolls { threeNumbers(shown: page == side) }
        }
    }
}

/// Cuts off what lies beside a page, and nothing below it: the list goes on under the home indicator to the screen's edge.
private struct SidesOnly: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 200))
    }
}

/// The Expenses/Income dots over a page pair (the start screen, a month's page, a day's page): the side shown in full
/// ink, the other muted; a tap turns to its side (sliding, not with Reduce Motion). Each takes taps over 44 × 44 pt
/// (brief 41) while the row keeps its height in the layout (24 pt); VoiceOver reads "Expenses" and "Income".
struct PageDots: View {
    @Binding var side: DashboardSide
    let palette: Palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(DashboardSide.allCases, id: \.self) { page in
                Button { withAnimation(reduceMotion ? nil : .default) { side = page } } label: {
                    Circle().fill(page == side ? palette.ink : palette.muted.opacity(0.5))
                        .frame(width: page == side ? 8 : 7, height: page == side ? 8 : 7)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(page.title)
                    .accessibilityAddTraits(page == side ? .isSelected : [])
            }
        }.padding(.vertical, -10)
    }
}

/// A page's side and total, as the start screen heads its pages: "Expenses" in its colour, the amount in the numbers'
/// font and "spent" (or "Income", "received"). The start screen writes whole euros, a day's page the cents.
struct SideTotal: View {
    let side: DashboardSide
    /// The amount written out; nil while there is none (the dashboard is loading).
    let total: String?
    let palette: Palette
    /// The word after the amount; nil: "spent" or "received" (the fixed costs page: "a month", brief 209).
    var caption: String? = nil

    var body: some View {
        HeadingAmount(title: side.title, color: side == .income ? palette.incomeText : palette.expenseText, amount: total,
                      caption: caption ?? side.caption, palette: palette)
    }
}

/// The top of a category's page (the owner, 2026-12-12): the month Current shows with the category's total in it, beside
/// its average month, as the three numbers stand (small capitals over each amount, a hairline before the second); one
/// under the other where they don't fit side by side. The month's amount in ink, the average in the second ink.
struct CategorySummaryView: View {
    let summary: CategorySummary
    let palette: Palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if let average = summary.average {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 14) { month; stat(CategorySummary.averageTitle(), average, palette.secondary) }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 0) {
                            month.frame(maxWidth: .infinity, alignment: .leading)
                            stat(CategorySummary.averageTitle(), average, palette.secondary)
                                .padding(.leading, 16).frame(maxWidth: .infinity, alignment: .leading)
                                .overlay(alignment: .leading) { Rectangle().fill(palette.line).frame(width: 1) }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        VStack(alignment: .leading, spacing: 14) { month; stat(CategorySummary.averageTitle(), average, palette.secondary) }
                    }
                }
            } else {
                month
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: summary.spoken))
        .accessibilityAddTraits(.isHeader)
    }

    private var month: some View { stat(summary.month, summary.total, palette.ink) }

    private func stat(_ title: String, _ amount: String, _ ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            CapsLabel(text: title, color: palette.muted)
            WholeWords(amount).font(AppFont.amount(28, weight: .bold)).tracking(-0.5).foregroundStyle(ink)
        }
    }
}

/// One page: the graph (at the top of the list while it moves away, else fixed above it), the range line and the side's
/// total where the page names itself, the categories, and the Cash row.
private struct StartPage<Head: View>: View {
    let store: DashboardStore
    let palette: Palette
    let side: DashboardSide
    let scope: DashboardScope
    /// The page in view (the other waits beside it).
    let shown: Bool
    let graph: Bool
    let graphMoves: Bool
    @Binding var graphAway: CGFloat
    let band: AresiumBand
    var openGuide: (() -> Void)?
    var openDay: ((DayRoute) -> Void)?
    var openCategories: (() -> Void)?
    let rest: StartRest
    let pick: (DashboardRoute) -> Void
    /// The page starts with its range and its side's total; under the three numbers they would say the same twice.
    let namesItself: Bool
    /// What scrolls with the list at its top (the three numbers at the accessibility sizes).
    @ViewBuilder let head: Head
    @State private var position = ScrollPosition(edge: .top)
    /// Where this page's list last came to rest (how far it is scrolled).
    @State private var restingAt: CGFloat = 0
    /// The list's visible height: with the graph moving, a short list still scrolls far enough to take it away.
    @State private var visibleHeight: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    private var rows: [DisplayRow] { store.rows(side: side, scope: scope) }
    private var moves: Bool { graph && graphMoves }

    var body: some View {
        VStack(spacing: 0) {
            if graph && !graphMoves { chart }
            ScrollViewReader { proxy in
                WordmarkScrollView {
                    VStack(spacing: 0) {
                        head
                        if moves { chart }
                        list
                    }
                    // The graph's height more than the screen, so even two rows can scroll it away as on the other page.
                    .frame(minHeight: moves ? GraphMotion.leastContent(visible: visibleHeight) : nil, alignment: .top)
                } band: { _ in band }
                .refreshable { await store.reload() }.scrollBounceBehavior(.always)
                .scrollPosition($position)
                .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, height in
                    visibleHeight = height
                }
                // Only when the scroll comes to rest, never per frame: the graph is part of the list and moves with it.
                .onScrollPhaseChange { _, phase, context in
                    guard phase == .idle else { return }
                    restingAt = GraphMotion.offset(context.geometry)
                    if shown && moves { graphAway = GraphMotion.away(restingAt) }
                }
                .onChange(of: graphAway) { _, away in follow(away) }
                .rests(rest, on: side, position: $position)
                .tourScrollsToTarget()
                // A page out of sight may not take a scroll (the pages lay out only what shows): it lines up again as
                // its first sliver comes into view. Only when that changes, not per frame of the swipe.
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.frame(in: .named(GraphMotion.pages)).minX.magnitude < proxy.size.width - 0.5
                } action: { _, inView in
                    if inView { follow(graphAway) }
                }
                #if DEBUG
                .task(id: store.dashboard == nil) {
                    guard store.dashboard != nil, shown, !rest.isPicture else { return }
                    // Screenshots: `-scrollToEnd` shows the band; `-scrollGraph <points>` scrolls the list that far
                    // (the graph halfway or wholly away).
                    try? await Task.sleep(for: .milliseconds(300))
                    if LaunchArguments.current.contains("-scrollToEnd") { proxy.scrollToWordmark() }
                    if let points = LaunchArguments.value("-scrollGraph").flatMap(Double.init) {
                        position.scrollTo(y: points)
                    }
                }
                #endif
            }
        }
    }

    /// The other page's list came to rest with the graph `away`: this page, out of sight, takes the same place.
    private func follow(_ away: CGFloat) {
        guard !shown, moves, let target = GraphMotion.follow(restingAt: restingAt, away: away) else { return }
        position.scrollTo(y: target)
        restingAt = target
    }

    /// The graph: the days of the scope's month, or Overview's months; a tap on a month opens its page, on a day that
    /// day's page (brief 77), on this page's side.
    private var chart: some View {
        SeriesChart(points: store.startChart(side: side, scope: scope),
                    color: side == .income ? palette.income : palette.expense, palette: palette,
                    xTitle: scope.isMonth ? String(localized: "Day") : String(localized: "Month"),
                    onPick: pickPoint)
        .frame(height: SeriesChart.dashboardHeight)
        .tourAnchor(shown ? .graph : nil)
    }

    /// What a short tap on the graph's point opens: a month's page on Overview, a day's page on a month's days.
    private var pickPoint: ((Int) -> Void)? {
        guard scope.isMonth else {
            return { index in if let route = store.monthPage(atChartIndex: index, side: side) { pick(route) } }
        }
        guard let openDay else { return nil }
        return { index in if let day = store.dayRoute(atChartIndex: index, side: side, scope: scope) { openDay(day) } }
    }

    private var list: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                if namesItself {
                    RangeLine(store: store, palette: palette, scope: scope)
                    let total = store.totals(scope).map { Money.total(side == .income ? $0.income : $0.expense) }
                    SideTotal(side: side, total: total, palette: palette)
                    // Brief 387: a month's result, from both sides' totals.
                    if let result = store.monthResult(scope) { MonthResultLine(result: result, side: side, palette: palette) }
                }
                if let note = store.paybackNote(side: side, scope: scope) { PaybackNoteLine(note: note, palette: palette) }
                // Brief 209: Overview's average month and what of it is fixed, which opens the fixed costs.
                if scope == .overview, let line = AverageLine(average: store.monthlyAverage(side: side),
                                          fixedCosts: store.fixedCosts(side: side), side: side, scope: scope) {
                    AverageLineView(line: line, palette: palette) { pick(.fixedCosts(side)) }
                        .tourAnchor(shown ? .averageLine : nil)
                }
            }.padding(.horizontal, 18).padding(.top, namesItself ? 6 : 10).padding(.bottom, namesItself ? 8 : 4)
            LazyVStack(spacing: 0) {
                // Brief 215: while no category is chosen, the way to them comes first.
                if let openCategories, store.waitsForCategories {
                    CategoriesCard(palette: palette, open: openCategories).padding(.bottom, 8)
                }
                let rows = rows
                let amountWidth = ValueRow.amountWidth(rows.map(\.total), at: typeSize)
                ForEach(rows) { row in
                    // A month (Current, a month's page): that month's payments of the category at once; Overview: its
                    // months.
                    Button { pick(store.route(category: row.category.name, side: side, scope: scope)) } label: {
                        ValueRow(title: row.category.shownName, category: row.category, total: row.total,
                                 maximum: rows.map(\.total).max() ?? 0, palette: palette, amountWidth: amountWidth)
                    }.buttonStyle(.plain)
                        .tourAnchor(shown ? .category(row.category.name) : nil)
                }
                if rows.isEmpty && !store.isLoading {
                    EmptyMessage(text: side == .income ? String(localized: "No income recorded.")
                                                               : String(localized: "No spending recorded."),
                                 palette: palette)
                    if let openGuide { GuideLink(tint: palette.secondary, action: openGuide).padding(.top, -14) }
                }
                // The Cash page (brief 33): below the categories, only when there is any cash movement. It
                // counts in no total, so a hairline sets it apart from the categories above.
                if store.hasCash {
                    Rectangle().fill(palette.grid).frame(height: 1).padding(.horizontal, 12).padding(.vertical, 6)
                    Button { pick(store.cashRoute(scope)) } label: {
                        CashRow(store: store, palette: palette, scope: scope)
                    }
                    .buttonStyle(.plain)
                }
                // Brief 387: the month's payments between one's own pockets, on both sides; brief 425: then those not in
                // euros.
                if scope.isMonth, let month = store.monthKey(scope) {
                    NotCountedSection(rows: store.notCounted(month: month), foreign: store.foreignCurrency(month: month),
                                      palette: palette) {
                        pick(store.notCountedRoute($0, month: month, side: side))
                    } openForeign: {
                        pick(store.foreignCurrencyRoute(month: month, side: side))
                    }
                }
            }.padding(.horizontal, 12).padding(.top, 8)
        }
    }
}

/// The graph moving away (brief 56): it stands at the top of its list and scrolls up with it, so nothing happens per
/// frame; these numbers only line the two pages up when a scroll comes to rest (pure, so tests pin them).
enum GraphMotion {
    /// The pages' own space: a page beside the one shown stands a page's width away in it.
    nonisolated static let pages = "dashboard-pages"

    /// How far a list is scrolled, from its scroll geometry (never below its top while it is pulled to refresh).
    static func offset(_ geometry: ScrollGeometry) -> CGFloat {
        max(0, geometry.contentOffset.y + geometry.contentInsets.top)
    }

    /// How far the graph is away at that place: up to its height, after which the rows go on alone.
    static func away(_ offset: CGFloat, graph height: CGFloat = SeriesChart.dashboardHeight) -> CGFloat {
        min(max(0, offset), height)
    }

    /// Where a page out of sight scrolls when the page shown came to rest with the graph `away`: to the same place while
    /// the graph is partly there; with it wholly away, at least to where its own graph is gone (a page further down
    /// stays). nil when it already shows the graph as far away.
    static func follow(restingAt offset: CGFloat, away: CGFloat,
                       graph height: CGFloat = SeriesChart.dashboardHeight) -> CGFloat? {
        guard abs(Self.away(offset, graph: height) - away) > 0.5 else { return nil }
        return away >= height ? max(offset, height) : away
    }

    /// The least height of a page's content while the graph moves: the screen and the graph's height, so a short list
    /// can still take the graph away (only empty wall shows below its rows then, before the band).
    static func leastContent(visible: CGFloat, graph height: CGFloat = SeriesChart.dashboardHeight) -> CGFloat {
        visible + height
    }
}

struct CategoryScreen: View {
    let route: DashboardRoute
    let store: DashboardStore
    let palette: Palette
    /// The graph above the months (`DashboardLayout.showsMonthsGraph`).
    let graph: Bool
    /// Whether it moves away while the months scroll (brief 56, `GraphMotionSetting`): it is then the list's first part.
    let graphMoves: Bool
    let band: AresiumBand
    let pick: (DashboardRoute) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    private var category: Category? { store.category(route.category, side: route.side) }
    private var months: [MonthRow] { store.months(category: route.category, side: route.side) }

    var body: some View {
        let category = category
        let months = months
        let showsChart = graph && category != nil && !months.isEmpty
        // The top and the graph stand together: above the list while the graph stays, at the list's top while it moves.
        let headStays = showsChart && !graphMoves
        let summary = months.isEmpty ? nil : store.categorySummary(route.category, side: route.side)
        VStack(spacing: 0) {
            DashboardStatus(store: store, palette: palette)
            if headStays { head(summary, chart: true) }
            WordmarkScrollView {
                if category != nil {
                    VStack(spacing: 0) {
                        if !headStays { head(summary, chart: showsChart) }
                        if let note = store.paybackNote(side: route.side, scope: .overview, category: route.category) {
                            PaybackNoteLine(note: note, palette: palette).padding(.horizontal, 18).padding(.top, 8)
                        }
                        LazyVStack(spacing: 0) {
                            // Newest first, as Numbers' months, so the latest stand right under the top.
                            let maximum = months.map(\.total).max() ?? 0
                            let amountWidth = ValueRow.amountWidth(months.map(\.total), at: typeSize)
                            ForEach(months.reversed()) { row in
                                Button { open(row.month.key) } label: {
                                    ValueRow(title: row.month.title(), category: nil, total: row.total, maximum: maximum,
                                             palette: palette, quiet: row.month.partial, amountWidth: amountWidth)
                                }.buttonStyle(.plain)
                            }
                            if months.isEmpty {
                                EmptyMessage(text: store.emptyNumbersMessage, palette: palette)
                            }
                        }.padding(.horizontal, 12).padding(.top, 8)
                    }
                } else { EmptyMessage(text: String(localized: "This category is no longer available."), palette: palette) }
            } band: { _ in band }
            .refreshable { await store.reload() }.scrollBounceBehavior(.always)
        }
    }

    /// The page's top (the owner, 2026-12-12: more than a coloured graph): the month Current shows with this category's
    /// total, its average month, then the graph.
    @ViewBuilder private func head(_ summary: CategorySummary?, chart shows: Bool) -> some View {
        if let summary {
            CategorySummaryView(summary: summary, palette: palette).padding(.horizontal, 18).padding(.top, 14)
                .padding(.bottom, shows ? 0 : 6)
        }
        if shows { chart(marking: summary == nil ? nil : store.monthKey(.current)) }
    }

    /// Above the months, as on the start screen and at its height, its one line in the category's colour (v3, the owner,
    /// 2026-12-12; the steel-blue accent stays for selection): about eight months show below it on an iPhone 17. Calmer than the start screen's: no "Month" under it (its months name themselves, as on
    /// the Accounts page) and the top's month marked. A tap on a month's point opens that month, as its row does;
    /// VoiceOver reads the rows.
    private func chart(marking month: String?) -> some View {
        SeriesChart(points: store.categoryChart(route.category, side: route.side),
                    color: palette.categoryLine(category?.color), palette: palette,
                    xTitle: String(localized: "Month"),
                    onPick: { index in if let month = store.monthKey(atChartIndex: index) { open(month) } },
                    marked: month.flatMap(store.chartIndex(ofMonth:)), showsXTitle: false)
        .frame(height: SeriesChart.dashboardHeight)
    }

    /// A month of this category: its payments.
    private func open(_ month: String) {
        pick(DashboardRoute(category: route.category, side: route.side, month: month, categoryID: route.categoryID))
    }
}

struct TransactionsScreen: View {
    let route: DashboardRoute
    let store: DashboardStore
    let palette: Palette
    let band: AresiumBand
    /// The payment whose detail is open (the dashboard's place).
    @Binding var selection: Transaction?
    /// The payments ticked while a list selects (brief 82, the dashboard's place): this list's when its route is this.
    @Binding var selecting: PaymentSelection?
    /// The rows' long press (brief 41) and swipe (brief 44); off while the tour holds the screen
    /// (`DashboardStack.shortcuts`).
    var rowMenus = true
    /// Shows a name's page on the dashboard's stack (the rows' swipe and long press, a payment page's line).
    var pick: (DashboardRoute) -> Void = { _ in }
    /// Opens the quick sort over the dashboard (brief 99): the card at the top of Not sorted's list.
    var quickSort: (() -> Void)? = nil
    /// Opens the category list over the dashboard (brief 215): the card in the quick sort card's place while no
    /// category is chosen.
    var openCategories: (() -> Void)? = nil
    /// The rows' windows, the row swiped open and the summed rows shown open (`PaymentList.swift`).
    @State private var menu = PaymentRowMenu()
    /// The selection's Category window and its Name (brief 82), while open.
    @State private var changing: SelectionCategoryChange?
    @State private var renaming: SelectionRename?
    /// Money paid back for the ticked payments (brief 206): whether they have a group that can be linked (read as the
    /// ticks change; the bar's item is off without), the group being read as the item was tapped, and the window.
    @State private var paybackReady = false
    @State private var openingPayback = false
    @State private var paybackWindow: PaybackWindow?
    /// What an action on the selection did, with Undo (`UndoBar`); or a line saying why it could not.
    @State private var undo: UndoOffer?
    /// Selecting by sliding a finger over the rows (brief 200): the rows' frames, the finger, the edges' scrolling.
    @State private var slide = SlideTracker()
    /// The list's scroll position, which the slide moves near the edges.
    @State private var scroll = ScrollPosition()
    /// Counts the rows a slide changed: a light haptic each.
    @State private var slideSteps = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if DEBUG
    /// The launch arguments below act once: `.task` runs again whenever the list shows again (back from a pushed name's
    /// page), which reopened the page each time (brief 47 measured the back swipe against it).
    @State private var launchActionsDone = false
    #endif

    var body: some View {
        VStack(spacing: 0) {
            DashboardStatus(store: store, palette: palette)
            WordmarkScrollView {
                // Built once per change of the dashboard or the choices (brief 53), not here.
                let list = store.paymentList(route)
                #if DEBUG
                let swiped = list.debugSwipe()
                #else
                let swiped: (id: String, points: CGFloat)? = nil
                #endif
                // While selecting (brief 82) a row's tap ticks it; its long press and swipe wait until Done.
                let ticking = listSelection
                let shortcuts = rowMenus && ticking == nil
                LazyVStack(spacing: 0) {
                    // Brief 99: Not sorted's list starts with the way through it, name by name. While selecting it stays
                    // where it is, faded and not taking taps (brief 200: gone, it moved every row up by its height).
                    if let quickSort, store.offersQuickSort(on: route) {
                        QuickSortListCard(tally: store.quickSortTally, palette: palette, open: quickSort)
                            .opacity(ticking == nil ? 1 : SelectionLook.unavailable)
                            .allowsHitTesting(ticking == nil)
                            .accessibilityHidden(ticking != nil)
                            .padding(.bottom, 8)
                            .transition(.opacity)
                    } else if let openCategories, store.offersCategoriesCard(on: route) {
                        // Brief 215: before any category is chosen, the way to them stands where the quick sort's will.
                        CategoriesCard(palette: palette, open: openCategories)
                            .opacity(ticking == nil ? 1 : SelectionLook.unavailable)
                            .allowsHitTesting(ticking == nil)
                            .accessibilityHidden(ticking != nil)
                            .padding(.bottom, 8)
                            .transition(.opacity)
                    }
                    ForEach(list.entries) { entry in
                        let mark = ticking.map { SelectionMark(ticked: $0.isTicked(entry, in: store), palette: palette) }
                        switch entry {
                        case let .payment(row, addsUp):
                            PaymentRow(row: row, store: store, palette: palette, menu: menu, shortcuts: shortcuts,
                                       allFrom: pick, addUp: addsUp && store.offersSums ? { addUp(row) } : nil,
                                       shownAt: swiped?.id == row.id ? swiped?.points : nil, selection: mark) {
                                if ticking != nil { tick(entry) } else { selection = $0 }
                            }
                            .slideRow(entry.id, in: slide)
                            .transition(.opacity)
                        case let .summed(sum):
                            SummedPaymentGroup(sum: sum, store: store, palette: palette, menu: menu, shortcuts: shortcuts,
                                               separate: { separate(sum) }, allFrom: pick,
                                               shownAt: swiped?.id == sum.id ? swiped?.points : nil,
                                               selection: mark, select: { tick(entry) }) {
                                selection = $0
                            }
                            .slideRow(entry.id, in: slide)
                            .transition(.opacity)
                        }
                    }
                    if list.rows.isEmpty {
                        EmptyMessage(text: String(localized: "No transactions this month."), palette: palette)
                    }
                }
                .padding(.horizontal, 12).padding(.top, 8)
                // Brief 200: while selecting, a finger sliding over the rows ticks them (`SlideSelect.swift`).
                .slideSelects(slide, enabled: ticking != nil)
            } band: { _ in band }
            .slideViewport(slide, position: $scroll)
            .refreshable { await store.reload() }.scrollBounceBehavior(.always)
            .closesRowSwipe($menu.openRow)
            .tourScrollsToTarget()
        }
        .sensoryFeedback(.selection, trigger: slideSteps)
        // What an action did (with Undo), or why it could not: above the selection's bar while it shows.
        .undoBar($undo, accent: nil)
        .onChange(of: store.phone?.importEdit) { undo = nil }
        // Brief 82: the bar at the bottom while selecting, as Mail's toolbar, coming and going with it (brief 200: fading
        // in place; it had come in one frame and sunk out over half a second). It stays at the bottom while the name's
        // alert has the keyboard up.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let ticking = listSelection {
                SelectionBar(state: SelectionBarState(summary: store.selectionSummary(ticking.live(in: store)),
                                                      ownNames: store.ownNames, side: route.side,
                                                      payback: paybackReady, notCounted: route.notCounted),
                             naming: renaming?.isWorking == true, linking: openingPayback, palette: palette,
                             category: openCategory, name: openName, payback: openPayback)
                    // As the header's: the inset's content took no animation coming in, so it fades in by itself.
                    .fadesIn(SelectionMotion.animation(reduceMotion: reduceMotion))
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea(.keyboard)
        .paymentListSheets(menu, store: store, palette: palette, selection: $selection, pick: pick)
        .sheet(item: $changing) { change in RecategoriseSheet(window: change, palette: palette) }
        // Brief 206: money paid back for the selection, brief 203's window with the selection's group.
        .sheet(item: $paybackWindow) { window in PaybackSheet(window: window, store: store, palette: palette) }
        .selectionRenameAlerts($renaming, palette: palette)
        // Whether the ticked payments can be linked: read off the main thread a moment after the ticks stop (a slide
        // ticks many in a row). The item keeps its last state meanwhile, so it does not flicker with every tick.
        .task(id: paybackKey) {
            guard let key = paybackKey, !key.ids.isEmpty, store.phone != nil else {
                paybackReady = false
                return
            }
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            let group = try? await store.paybackGroup(ids: key.ids)
            guard !Task.isCancelled else { return }
            paybackReady = group != nil
        }
        // Selecting starts: a row swiped open closes and summed rows close, each standing for its payments.
        .onChange(of: listSelection != nil) { _, selecting in
            guard selecting else { return }
            menu.openRow = nil
            withAnimation(SelectionMotion.animation(reduceMotion: reduceMotion)) { menu.openSums = [] }
        }
        .onAppear(perform: connectSlide)
        .task {
            #if DEBUG
            guard !launchActionsDone else { return }
            launchActionsDone = true
            await debugSelection()
            let arguments = LaunchArguments.current
            if store.isSample, let index = arguments.firstIndex(of: "-sampleTransaction"),
               arguments.indices.contains(index + 1) {
                for _ in 0..<40 where store.dashboard == nil { try? await Task.sleep(for: .milliseconds(100)) }
                selection = store.dashboard?.transactions.first { $0.id == arguments[index + 1] }
            }
            // Phone sample (ids are made on import): the first payment of this list whose place contains the text.
            if !store.isSample, let index = arguments.firstIndex(of: "-samplePhoneTransaction"),
               arguments.indices.contains(index + 1) {
                for _ in 0..<40 where store.dashboard == nil { try? await Task.sleep(for: .milliseconds(100)) }
                selection = store.paymentList(route).rows
                    .first { $0.transaction.place.localizedCaseInsensitiveContains(arguments[index + 1]) }?.transaction
            }
            // Phone sample: `-openName <text>` shows the name's page of the first payment here whose name contains it;
            // with `-openNameMonth <YYYY-MM>` that month's page of the name over it (brief 55).
            if !store.isSample, let text = LaunchArguments.value("-openName") {
                for _ in 0..<40 where store.dashboard == nil { try? await Task.sleep(for: .milliseconds(100)) }
                if let row = store.paymentList(route).rows
                    .first(where: { $0.transaction.place.localizedCaseInsensitiveContains(text) }),
                   let name = store.nameRoute(for: row.transaction) {
                    pick(name)
                    if let month = LaunchArguments.value("-openNameMonth"), let page = name.name {
                        pick(DashboardRoute(name: page, month: month))
                    }
                }
            }
            // Phone sample: `-sampleSumOpen <text>` opens the summed row whose name contains the text (brief 53), after
            // `-sumsDelay <seconds>` (default at once; a delay shows the motion).
            if !store.isSample, let text = LaunchArguments.value("-sampleSumOpen") {
                for _ in 0..<40 where store.dashboard == nil { try? await Task.sleep(for: .milliseconds(100)) }
                if let delay = LaunchArguments.value("-sumsDelay").flatMap(Double.init) {
                    try? await Task.sleep(for: .seconds(delay))
                }
                let list = store.paymentList(route)
                for case let .summed(sum) in list.entries where sum.title.localizedCaseInsensitiveContains(text) {
                    withAnimation(SumMotion.animation(reduceMotion: reduceMotion)) { _ = menu.openSums.insert(sum.key) }
                    break
                }
            }
            #endif
        }
    }

    // MARK: selecting (brief 82)

    /// This list's selection while it selects.
    private var listSelection: PaymentSelection? { selecting?.belongs(to: route) == true ? selecting : nil }

    /// A tap on a row while selecting: its payments ticked or unticked (a summed row's all at once).
    private func tick(_ entry: PaymentListEntry) {
        guard selecting?.belongs(to: route) == true else { return }
        selecting?.toggle(entry, in: store)
    }

    /// The slide (brief 200) reads this list's rows and selection and ticks through them; it scrolls this list.
    private func connectSlide() {
        let store = store, route = route, selecting = $selecting, steps = $slideSteps, scroll = $scroll
        slide.shownRows = {
            store.paymentList(route).entries
                .map { ($0.id, store.selectionIDs(for: $0)) }
        }
        slide.ticked = {
            guard let selection = selecting.wrappedValue, selection.belongs(to: route) else { return nil }
            return selection.ids
        }
        slide.tick = { ids in
            guard selecting.wrappedValue?.belongs(to: route) == true else { return }
            selecting.wrappedValue?.ids = ids
            steps.wrappedValue += 1
        }
        slide.scrollTo = { y in scroll.wrappedValue.scrollTo(y: y) }
    }

    /// The bar's Category: the change window for what is ticked.
    private func openCategory() {
        guard let ticking = listSelection else { return }
        changing = SelectionCategoryChange(ids: ticking.live(in: store), route: route, store: store) { outcome in
            changing = nil
            ended(outcome)
        }
    }

    /// The bar's Name: Apple's alert with the name's field.
    private func openName() {
        guard let ticking = listSelection else { return }
        renaming = SelectionRename(ids: ticking.live(in: store), store: store) { outcome in
            renaming = nil
            ended(outcome)
        }
    }

    /// What the bar's Paid back depends on: the ticked payments as they are now, in the dashboard as it is now.
    private var paybackKey: PaybackOfferKey? {
        listSelection.map { PaybackOfferKey(ids: $0.live(in: store), revision: store.revision) }
    }

    /// The bar's Paid back (brief 206): the ticked payments' group, read again now (the dashboard may have changed since
    /// the bar's state), then the window. Linking ends selecting and the undo bar says it, as the bar's other actions.
    private func openPayback() {
        guard let ticking = listSelection, !openingPayback else { return }
        let ids = ticking.live(in: store)
        openingPayback = true
        Task {
            defer { openingPayback = false }
            do {
                guard let group = try await store.paybackGroup(ids: ids) else {
                    paybackReady = false
                    return
                }
                paybackWindow = PaybackWindow(store: store, group: group) { message, batch in
                    paybackWindow = nil
                    ended(.done(message: message, undo: batch))
                }
            } catch {
                if let message = error.ledgerFailureMessage { undo = UndoOffer(message: message) }
            }
        }
    }

    /// An action is done: selecting ends, the list shows the store as it is now, and the undo bar says what happened.
    /// Its Undo puts it back, or says it cannot (the data changed since). Not done: a line says why, still selecting.
    private func ended(_ outcome: SelectionOutcome) {
        switch outcome {
        case let .failed(problem):
            undo = UndoOffer(message: problem)
        case let .done(message, batchUndo):
            withAnimation(SelectionMotion.animation(reduceMotion: reduceMotion)) { selecting = nil }
            undo = UndoOffer(message: message) {
                do {
                    let outcome = try await batchUndo.perform()
                    if outcome == .unavailable { undo = UndoOffer(message: outcome.message) }
                } catch {
                    if let message = error.ledgerFailureMessage { undo = UndoOffer(message: message) }
                }
            }
        }
    }

    #if DEBUG
    /// Screenshots (brief 82, with `-samplePhone -sampleCategory <name> -sampleMonth <YYYY-MM>`): `-selectPayments <n|all>`
    /// starts selecting and ticks the first n rows (a summed row is one); `-selectionWindow` opens Category for them
    /// (`-selectionMode add`, `-samplePick <name,name>` picks tiles, `-selectionSave` saves, `-selectionAnswer
    /// remove|keep|all|only` answers what Save asks: the undo bar follows); `-selectionName` opens Name
    /// (`-selectionNameText <text>` typed, `-selectionRename` renames, `-selectionRenameAnswer all|only`);
    /// `-sampleUndoRefused` shows the line of an undo the data no longer allows. Brief 206: `-selectPayments <i,j>` (or
    /// `-selectRows <i,j>`) ticks those rows, counted from 1; `-selectionPayback` taps Paid back (in its window
    /// `-paybackPick <text,text>` ticks, `-paybackLink` links).
    private func debugSelection() async {
        guard !store.isSample, let count = LaunchArguments.value("-selectPayments") else {
            if LaunchArguments.current.contains("-sampleUndoRefused") {
                undo = UndoOffer(message: BatchUndoOutcome.unavailable.message)
            }
            return
        }
        for _ in 0..<40 where store.dashboard == nil { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(500))
        withAnimation(SelectionMotion.animation(reduceMotion: reduceMotion)) { selecting = PaymentSelection(route: route) }
        try? await Task.sleep(for: .milliseconds(600))
        let list = store.paymentList(route)
        let selectable = list.entries.filter { !store.selectionIDs(for: $0).isEmpty }
        if count == "all" { selecting?.toggleAll(in: store) }
        else if count.contains(",") || LaunchArguments.value("-selectRows") != nil {
            // `-selectPayments <i,j,…>` (or `-selectRows`): those rows, counted from 1.
            let rows = (LaunchArguments.value("-selectRows") ?? count).split(separator: ",").compactMap { Int($0) }
            for row in rows where selectable.indices.contains(row - 1) { tick(selectable[row - 1]) }
        } else {
            for entry in selectable.prefix(Int(count) ?? 0) { tick(entry) }
        }
        if LaunchArguments.current.contains("-sampleUndoRefused") {
            undo = UndoOffer(message: BatchUndoOutcome.unavailable.message)
        }
        let arguments = LaunchArguments.current
        // Brief 206: `-selectionPayback` taps the bar's Paid back (the window's own `-paybackPick`, `-paybackLink` act in
        // it).
        if arguments.contains("-selectionPayback") {
            for _ in 0..<40 where !paybackReady { try? await Task.sleep(for: .milliseconds(100)) }
            try? await Task.sleep(for: .milliseconds(400))
            openPayback()
        }
        if arguments.contains("-selectionWindow") {
            try? await Task.sleep(for: .milliseconds(400))
            openCategory()
            guard let window = changing else { return }
            if LaunchArguments.value("-selectionMode") == "add" { window.mode = .add }
            try? await Task.sleep(for: .milliseconds(900))
            for name in (LaunchArguments.value("-samplePick") ?? "").split(separator: ",") {
                window.select(String(name))
            }
            guard arguments.contains("-selectionSave") else { return }
            try? await Task.sleep(for: .milliseconds(600))
            await window.save()
            guard let answer = LaunchArguments.value("-selectionAnswer") else { return }
            try? await Task.sleep(for: .milliseconds(1200))
            switch answer {
            case "remove", "keep": await window.answerRemoveCurrent(remove: answer == "remove")
            default: window.answer(answer == "all" ? .all : .onlySelected)
            }
            if case .merchant = window.question, let next = LaunchArguments.value("-selectionAnswerNext") {
                try? await Task.sleep(for: .milliseconds(1200))
                window.answer(next == "all" ? .all : .onlySelected)
            }
        }
        if arguments.contains("-selectionName") {
            try? await Task.sleep(for: .milliseconds(400))
            openName()
            guard let model = renaming else { return }
            if let text = LaunchArguments.value("-selectionNameText") { model.text = text }
            guard arguments.contains("-selectionRename") else { return }
            try? await Task.sleep(for: .milliseconds(900))
            model.isAsking = false
            await model.rename()
            guard let answer = LaunchArguments.value("-selectionRenameAnswer") else { return }
            try? await Task.sleep(for: .milliseconds(1200))
            await model.answer(all: answer == "all")
        }
    }
    #endif

    /// Add up (the swipe, the long press): this name's payments in this category as one row, every month.
    private func addUp(_ row: TransactionRow) {
        guard let name = PaymentList.nameKey(row.transaction) else { return }
        let category = store.sumCategoryKey(route.category)
        withAnimation(SumMotion.animation(reduceMotion: reduceMotion)) {
            store.sums.setName(name, in: category, sums: true)
        }
    }

    /// Separate: the summed row's payments single again in this category, every month.
    private func separate(_ sum: SummedPayments) {
        let category = store.sumCategoryKey(route.category)
        withAnimation(SumMotion.animation(reduceMotion: reduceMotion)) {
            menu.openSums.remove(sum.key)
            store.sums.setName(sum.key, in: category, sums: false)
        }
    }
}

// MARK: - Settings → Dashboard

/// Settings → Dashboard: the layout (brief 390) and, in the layout that offers it, whether the graph moves away while its
/// list scrolls (brief 56; `GraphMotionSetting`), in the Lock section's look (Settings pieces; the switches' on colour is
/// Settings' own, `EmpireSwitchStyle`). It changes the dashboard under the sheet at once.
/// In phone mode also Add up same names (brief 53, `sums`): every name with several payments in a month's list of a
/// category as one row, unless a category, a name or a name in a category is chosen otherwise.
struct DashboardSettingsSection: View {
    let layout: DashboardLayout
    /// The Layout row: the chooser over Settings.
    let chooseLayout: () -> Void
    /// The person's choices of adding up; nil in the bundled sample.
    var sums: PaymentSums? = nil
    @AppStorage(GraphMotionSetting.key) private var graphMoves = GraphMotionSetting.movesByDefault

    var body: some View {
        SettingsSection(String(localized: "Dashboard")) {
            DashboardSettingsRows(layout: layout, chooseLayout: chooseLayout, graphMoves: $graphMoves,
                                  sumsEverywhere: sums.map { sums in
                                      Binding(get: { sums.choices.everywhere }, set: { sums.setEverywhere($0) })
                                  })
        }
    }
}

/// Settings → Dashboard's rows (one place for their words and look): Layout, Graph moves away (under it, in the layout that
/// offers it) and Add up same names. The person's Settings binds them to the saved settings; the tour's
/// Settings shows them as a picture of its own state (constant values, `TourSettingsSheet`).
struct DashboardSettingsRows: View {
    let layout: DashboardLayout
    let chooseLayout: () -> Void
    @Binding var graphMoves: Bool
    /// Add up same names everywhere; nil: unavailable in the bundled sample.
    var sumsEverywhere: Binding<Bool>? = nil

    var body: some View {
        Button(action: chooseLayout) { SettingsRow(title: String(localized: "Layout"), value: layout.name()) }
            .buttonStyle(SettingsRowStyle())
            .accessibilityIdentifier("layout")
        // Brief 56: under the graph's layout, and only there.
        if layout.offersGraphMotion {
            SettingsDivider()
            Toggle(isOn: $graphMoves) {
                // One line that says what it does (the brief's words).
                Text("Graph moves away when scrolling").font(AppFont.text(15, weight: .medium))
                    .foregroundStyle(Ink.primary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 58)
            .accessibilityIdentifier("graphMoves")
        }
        if let sumsEverywhere {
            SettingsDivider()
            Toggle(isOn: sumsEverywhere) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add up same names").font(AppFont.text(15, weight: .medium)).foregroundStyle(Ink.primary)
                    Text("One row with the sum per name and month").font(AppFont.text(12))
                        .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 58)
            .accessibilityIdentifier("sumEverywhere")
        }
    }
}
