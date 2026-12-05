import Foundation
import Observation
import os

// The tour: the real dashboard on a made-up store of its own, in the layout in use when it starts (brief 390). Each step
// points at one real control with one short sentence and goes on when the person does the thing or taps Next. One walk
// through what Aresium does (brief 59 (owner, 2026-10-31): "explains everything and is coherent"): the start screen, its
// average and fixed costs, its graph and its search, a category, a payment and what can be done with it, selecting several
// payments, a list's swipe and adding up, then Settings' places in their real order, the import button, going through what an
// import left Not sorted, done. Only the steps up to the category depend on the layout; where they lead is asked of
// `DashboardLayout`, as on the screens.
// Everything the tour shows and changes is in `TourWorld`, a store in a temporary folder that is deleted when the tour ends:
// the person's own store, categories, learned shops, names and choices of adding up are never opened by it. Its Settings also
// point at Own names, Messages, the Lock, the Dashboard's rows and Contact & support, which in the tour only go on: no lock
// is set, no message planned, no layout chosen and nothing is sent. The look is `Screens/TourScreens.swift`.

/// Every step, in the order of all layouts. The raw value names a step (DEBUG `-tour <n>`); the card counts the steps a tour
/// shows (`steps(in:)`).
nonisolated enum TourStep: Int, CaseIterable, Sendable {
    case welcome = 1, income, month, overview, fixedCosts, graph, search, cards, category, payment, rename, switchCategory,
         payback, select, addUp, sumIcon, allFrom, categories, messages, lock, dashboardSettings, contact, importFiles,
         quickSort, done

    /// The steps a tour in this layout shows: those whose control is on its screens.
    static func steps(in layout: DashboardLayout) -> [TourStep] {
        allCases.filter { step in
            switch step {
            case .income: layout.start == .pages
            case .month, .cards: layout.start == .numbers
            case .graph: layout.showsGraph(.overview)
            default: true
            }
        }
    }

    /// The card's sentence. It promises only what the layout's screens do.
    func text(_ language: AppLanguage = .current, in layout: DashboardLayout) -> String {
        switch self {
        case .welcome: language.string("This is Aresium with made-up sample data.")
        case .income:
            layout.head(.current) == .dots ? language.string("Swipe sideways: your income.")
                                           : language.string("Swipe sideways or tap Income: your income by category.")
        case .month: language.string("Tap a month: its numbers show above.")
        case .overview: language.string("Overview shows all months.")
        case .fixedCosts:
            language.string("Your average month and its fixed costs. Tap to see rent, subscriptions and insurance, and when each is due.")
        case .graph:
            // A month's page shows its days only where it has a graph.
            layout.showsGraph(.current)
                ? language.string("Hold the graph and slide to read each month. A tap opens the month, or the day where it shows days.")
                : language.string("Hold the graph and slide to read each month. A tap opens the month.")
        case .search: language.string("Search a name, your own or the bank's. A tap shows all its payments.")
        case .cards: language.string("Tap Expenses: the month by category.")
        case .category: language.string("Tap a category: the month's payments.")
        case .payment: language.string("Every payment in detail.")
        case .rename: language.string("Tap the name to rename it, for this payment or all from this shop.")
        case .switchCategory: language.string("Sorted wrong? Tap the category. If asked, choose whether Aresium remembers the shop.")
        // Brief 203: optional, said once here and nowhere else.
        case .payback:
            language.string("Paid back by someone? If you like, link the payment here: then only your share counts.")
        // Brief 206: the selection's bar links money paid back too.
        case .select: language.string("Tap to select several payments and move, rename or link them at once.")
        case .addUp: language.string("Swipe a payment left: Add up makes one row of its name.")
        case .sumIcon: language.string("Here you add up every name in this list.")
        case .allFrom: language.string("Swipe the row again: All shows every payment of the name. Hold a row for more.")
        case .categories: language.string("Choose categories and add your own. Hold a category to rename or delete it.")
        case .messages: language.string("Reminders to import and a review of each month, made on this iPhone.")
        case .lock: language.string("Protect Aresium with Face ID or a code of your own.")
        case .dashboardSettings:
            language.string("Choose the layout here, or hold an empty spot on the start screen. You can also add up same names in every list.")
        case .contact: language.string("Questions, ideas, problems? Write to us here.")
        case .importFiles: language.string("Files from your bank, receipts and cash come in here.")
        case .quickSort:
            language.string("What an import leaves Not sorted, you go through here name by name. One tap sorts all of a name's payments.")
        case .done: language.string("Done. Now with your own data.")
        }
    }

    /// While a control is pointed at, the rest takes no taps; the swipe to income needs the whole page.
    var holdsTheRest: Bool { self != .income }

    /// The steps that show a row's swipe: its swipe and long press work on the row the ring is on (the back swipe stays
    /// off, as the header's arrow takes no taps).
    var swipesRows: Bool { self == .addUp || self == .allFrom }
}

/// The real controls the tour points at; each marks itself with `.tourAnchor(_:)`.
nonisolated enum TourTarget: Hashable, Sendable {
    case graph, importButton, settings
    /// What turns the start screen's pages: the Expenses/Income dots, or the three numbers.
    case sides
    /// The way to Overview: the start screen's switch, or its link.
    case overview
    /// A month's row on the start screen of Numbers, by its key, and its card Expenses (brief 390).
    case month(String), expensesCard
    /// The start screen's search, the magnifying glass in its header (brief 77).
    case search
    /// Overview's line under the total: the average month and the fixed part (brief 229).
    case averageLine
    /// A category's row on the pages of categories, by the name the dashboard shows.
    case category(String)
    /// A payment's row in a month's list, by its id.
    case payment(String)
    /// A name's payments added up in a category's list (brief 53), by the name's key.
    case summed(String)
    /// The name on a payment's page and its pen (brief 47).
    case paymentName
    /// The category's chip and its pen on a payment's page.
    case change
    /// Money paid back on a payment's page (brief 203): its links, what still counts, the quiet action.
    case payback
    /// The icon of adding up in a category's list's header (brief 53).
    case sumIcon
    /// The select icon in a category's list's header (brief 82).
    case selectIcon
    /// The card at the top of Not sorted's month list that opens the quick sort (brief 99).
    case quickSortCard
    /// The tour's Settings: Your data on this iPhone (Categories and Own names), Messages, the Lock section, the
    /// Dashboard's switches and Contact & support.
    case dataRows, messagesRow, lockRow, dashboardRows, contactRow
}

/// The tour's state, one model that tests drive step by step: the step, where its dashboard is (`DashboardPlace`), which
/// of its sheets are open, and the made-up world under it.
@MainActor @Observable
final class TourModel {
    enum Phase: Equatable {
        /// The made-up store is being filled.
        case preparing
        case running
        /// The made-up store could not be made.
        case failed(String)
        /// Ended: the made-up store is deleted.
        case ended
    }

    private(set) var phase = Phase.preparing
    private(set) var step = TourStep.welcome
    /// The layout of the tour's dashboard: the one in use when it starts, which its screens and its steps follow.
    let layout: DashboardLayout
    /// "Graph moves away when scrolling" (`GraphMotionSetting`), as it was when the tour started.
    let graphMoves: Bool
    /// The steps this tour shows, in order (`TourStep.steps(in:)`).
    let steps: [TourStep]
    /// Where the tour's dashboard is: its pushed screens, Current or Overview, the page, the open payment.
    private(set) var place = DashboardPlace()
    /// The tour's Settings (its categories, and the rows to point at), and its category picker pushed there.
    private(set) var showsSettings = false
    private(set) var showsCategories = false
    /// "How do I get my file?" from the import step.
    var showsGuide = false
    /// The name the person added up at the Add up step (its key), so the next swipe step points at the same row.
    private(set) var addedUpName: String?
    private(set) var world: TourWorld?
    @ObservationIgnored private let makeWorld: () async throws -> TourWorld
    private static let log = Logger(subsystem: "de.ares-empire.aresium", category: "tour")

    init(layout: DashboardLayout, graphMoves: Bool = GraphMotionSetting.moves(),
         makeWorld: @escaping () async throws -> TourWorld = { try await TourWorld.make() }) {
        self.layout = layout
        self.graphMoves = graphMoves
        self.steps = TourStep.steps(in: layout)
        self.makeWorld = makeWorld
    }

    /// How many steps this tour shows, and the current one's place among them (the card's "Tour · 3 of 18").
    var count: Int { steps.count }
    var number: Int { (steps.firstIndex(of: step) ?? 0) + 1 }

    /// The current card's sentence.
    var text: String { step.text(in: layout) }

    /// The step after the current one; nil at the last.
    var nextStep: TourStep? {
        guard let index = steps.firstIndex(of: step), steps.indices.contains(index + 1) else { return nil }
        return steps[index + 1]
    }

    /// Fills the made-up store, then shows `first` (the welcome; DEBUG screenshots start at any step; a step this tour
    /// leaves out starts at the one after it).
    func start(at first: TourStep = .welcome) async {
        guard phase == .preparing, world == nil else { return }
        do {
            let world = try await makeWorld()
            guard phase == .preparing else {
                world.delete()                      // ended while it was being made
                return
            }
            self.world = world
            world.dashboard.onRecategorised = { [weak self] in self?.paymentRecategorised() }
            world.dashboard.onRenamed = { [weak self] in self?.paymentRenamed() }
            world.dashboard.sums.onChange = { [weak self] in self?.sumsChanged() }
            world.dashboard.onMonthPicked = { [weak self] in self?.monthPicked() }
            phase = .running
            go(to: steps.first { $0.rawValue >= first.rawValue } ?? .welcome)
        } catch {
            Self.log.error("the tour's store was not made: \(String(describing: error), privacy: .public)")
            phase = .failed(error.localizedDescription)
        }
    }

    /// End tour (on the card at every step, the one button at the last): the made-up store is deleted; the app is as it
    /// was before.
    func end() {
        guard phase != .ended else { return }
        phase = .ended
        // Its sheets close with it.
        place.payment = nil
        closeSheets()
        world?.delete()
        world = nil
    }

    /// "Next": the following step (the last ends the tour).
    func next() {
        guard phase == .running else { return }
        if let next = nextStep { go(to: next) } else { end() }
    }

    // MARK: what the person does

    /// The tour's dashboard moved (a swipe, Overview, a month, a category, a payment or a name's page opened, Back).
    /// Doing what the step asks moves on. The graph's step asks nothing (a tap on a month may open its page there, on a
    /// day a day's), nor the search's (the search and the names it opens are free to try there): Next goes on.
    func update(_ new: DashboardPlace) {
        let old = place
        place = new
        guard phase == .running else { return }
        let done: Bool
        switch step {
        case .income: done = new.side == .income && old.side != .income
        case .overview: done = scope(of: new) == .overview && scope(of: old) != .overview
        case .cards: done = new.path.count > old.path.count && new.path.last?.monthPage != nil
        case .category: done = new.path.count > old.path.count && new.path.last?.month != nil
        case .payment: done = new.payment != nil && old.payment == nil
        case .allFrom: done = new.path.count > old.path.count && new.path.last?.isNamePage == true
        // Brief 99: the quick sort opened from Not sorted's card and closed again (Done, or a swipe down).
        case .quickSort: done = old.quickSort != nil && new.quickSort == nil
        default: done = false
        }
        if done { next() }
    }

    /// A month was chosen for the start screen (a row of Numbers' months).
    func monthPicked() {
        if phase == .running && step == .month { next() }
    }

    /// The gear: the tour's Settings.
    func openSettings() { showsSettings = true }

    func closeSettings() {
        showsSettings = false
        showsCategories = false
    }

    /// Settings → Categories, pushed or popped.
    func setCategoriesShown(_ shown: Bool) { showsCategories = shown }

    /// The import button: in the tour it only answers the import step (no file is picked into the made-up store).
    func importTapped() {
        if phase == .running && step == .importFiles { next() }
    }

    /// A row of the tour's Settings (Own names, Messages, the Lock, the Dashboard's switches, Contact & support): in the
    /// tour it only answers the step that points at it. No lock is set, no message planned, no form opens, nothing is
    /// sent, no setting changes.
    func settingsRowTapped(_ row: TourTarget) {
        if phase == .running && target == row { next() }
    }

    /// A payment's category change finished (its sheet closed, the shop question answered).
    func paymentRecategorised() {
        if phase == .running && step == .switchCategory { next() }
    }

    /// A payment's name was saved (on its page, the shop's other payments asked about).
    func paymentRenamed() {
        if phase == .running && step == .rename { next() }
    }

    /// The tour's choices of adding up changed (in memory, its own): the Add up step goes on once a name is added up
    /// in the list (the swipe's or the long press's Add up), the icon's step with its tap.
    func sumsChanged() {
        guard phase == .running else { return }
        switch step {
        case .addUp:
            guard let list = shownList?.list, let sum = list.firstSummed else { return }
            addedUpName = sum.key
            next()
        case .sumIcon:
            next()
        default:
            break
        }
    }

    // MARK: where the tour points

    /// The control the current step points at, nil when none (the first and last step; while the person works in a
    /// sheet the step leads to, or looks at a page the step does not point into).
    var target: TourTarget? {
        guard phase == .running else { return nil }
        switch step {
        case .welcome, .done: return nil
        case .income: return .sides
        case .month: return monthRow.map { .month($0) }
        case .overview: return .overview
        // On the fixed costs page and the names it opens, nothing: free to try until Next, as at Search.
        case .fixedCosts: return scope(of: place) == .overview && side == .expenses ? .averageLine : nil
        // Overview's graph, and that of a month it opens; a month's page without one, nothing: free to try until Next.
        case .graph: return scope(of: place).map(layout.showsGraph) == true ? .graph : nil
        // The magnifying glass on the start screen; on the search's page and the names it opens, nothing: free to try.
        case .search: return place.path.isEmpty ? .search : nil
        case .cards: return place.path.isEmpty ? .expensesCard : nil
        case .category: return firstCategory.map { .category($0) }
        case .payment: return firstPayment.map { .payment($0.id) }
        case .rename: return place.payment != nil ? .paymentName : firstPayment.map { .payment($0.id) }
        case .switchCategory: return place.payment != nil ? .change : firstPayment.map { .payment($0.id) }
        // The sample's trip on its page (and the payment it opens from its link, on the same sheet); closed, nothing.
        case .payback: return place.payment != nil ? .payback : nil
        // The list's select icon; while the person tries selecting, nothing: the list, its bar and its windows are free.
        case .select: return place.payment == nil && place.selection == nil && offersSelection ? .selectIcon : nil
        case .addUp: return place.payment == nil ? addUpRow.map { .payment($0.id) } : nil
        case .sumIcon: return place.payment == nil && shownList?.list.canSum == true ? .sumIcon : nil
        case .allFrom: return place.payment == nil ? allFromRow : nil
        case .categories: return showsCategories ? nil : showsSettings ? .dataRows : .settings
        case .messages: return showsSettings ? .messagesRow : .settings
        case .lock: return showsSettings ? .lockRow : .settings
        case .dashboardSettings: return showsSettings ? .dashboardRows : .settings
        case .contact: return showsSettings ? .contactRow : .settings
        case .importFiles: return .importButton
        // Not sorted's card; while the quick sort is open, nothing: its cards are free to sort on the tour's store.
        case .quickSort: return place.quickSort == nil && notSortedShown ? .quickSortCard : nil
        }
    }

    /// The tour points at a control and keeps taps off the rest of the screen, the header's back arrow included. The
    /// back swipe is off meanwhile too, since it does only what the arrow does (brief 38); a swipe the tour lets through
    /// reaches `update` through the dashboard's path, as the arrow does. So are a payment row's long press and swipe
    /// (brief 41) except at the swipe steps (`rowShortcuts`): at the payment step the row the ring is on opens the
    /// payment's page, and a menu there would skip the page the card points at. While the tour points at nothing (the
    /// first and last step), they work as everywhere, on the made-up store.
    var holdsTheScreen: Bool { target != nil && step.holdsTheRest }

    /// The rows' swipe and long press: wherever the tour does not hold the screen, and at the steps that show the swipe
    /// (`TourStep.swipesRows`) on the row the ring is on (the veil keeps the other rows' touches off).
    var rowShortcuts: Bool { !holdsTheScreen || step.swipesRows }

    /// What the pages of categories on top of a place count: the start screen's, a month's page or Overview's; nil on every
    /// other screen, the start screen of Numbers included.
    private func scope(of place: DashboardPlace) -> DashboardScope? {
        guard let page = place.path.last else {
            return layout.start == .pages ? DashboardScope(current: place.current) : nil
        }
        if let month = page.monthPage { return .month(month) }
        return page.overview ? .overview : nil
    }

    /// The side those pages show: the start screen's, or the one a page opened on (it turns only where the tour points at
    /// nothing).
    private var side: DashboardSide { place.path.last?.side ?? place.side }

    /// The month step's row: the newest month that is over and isn't the one shown above already.
    private var monthRow: String? {
        guard place.path.isEmpty, let dashboard = world?.dashboard, let months = dashboard.resultMonths else { return nil }
        let rows = months.years.flatMap(\.rows).filter { $0.month != dashboard.currentMonth?.key }
        return (rows.first { !$0.running } ?? rows.first)?.month
    }

    /// The category row the category step points at: the tour's first category when the page shows it, else the
    /// page's first row.
    private var firstCategory: String? {
        guard let dashboard = world?.dashboard, let scope = scope(of: place) else { return nil }
        let rows = dashboard.rows(side: side, scope: scope)
        if let preferred = world?.firstCategory, rows.contains(where: { $0.category.name == preferred }) { return preferred }
        return rows.first?.category.name
    }

    /// The category's month list on top of the tour's dashboard, as its rows show (names added up as chosen), if one is.
    private var shownList: (route: DashboardRoute, list: PaymentList)? {
        guard let dashboard = world?.dashboard, let route = place.path.last, route.isCategoryList else { return nil }
        return (route, dashboard.paymentList(route))
    }

    /// Not sorted's month list is on top and shows its quick sort card (brief 99).
    private var notSortedShown: Bool {
        guard let dashboard = world?.dashboard, let route = shownList?.route else { return false }
        return dashboard.offersQuickSort(on: route)
    }

    /// The month list on screen can select (the select step's icon shows).
    private var offersSelection: Bool {
        guard let dashboard = world?.dashboard, let route = shownList?.route else { return false }
        return dashboard.offersSelection(on: route)
    }

    /// The first payment of the month list on screen, if one is (a single row: nothing is added up before the Add up
    /// step).
    private var firstPayment: Transaction? {
        guard let dashboard = world?.dashboard, let route = place.path.last, route.isCategoryList else { return nil }
        return dashboard.paymentList(route).rows.first?.transaction
    }

    /// The Add up step's row: the list's first single row whose name has more payments there (its swipe offers Add up).
    private var addUpRow: Transaction? {
        guard let list = shownList?.list else { return nil }
        for case let .payment(row, addsUp) in list.entries where addsUp { return row.transaction }
        return nil
    }

    /// The All step's row: the name added up at the Add up step (its summed row, or its first row when separated
    /// again), else the list's first name with more payments there.
    private var allFromRow: TourTarget? {
        guard let list = shownList?.list else { return nil }
        if let key = addedUpName, list.sumKeys.contains(key) {
            if list.summed(key) != nil { return .summed(key) }
            if let row = list.rows.first(where: { PaymentList.nameKey($0.transaction) == key }) {
                return .payment(row.transaction.id)
            }
        }
        for entry in list.entries {
            switch entry {
            case let .summed(sum): return .summed(sum.key)
            case let .payment(row, addsUp) where addsUp: return .payment(row.transaction.id)
            default: continue
            }
        }
        return nil
    }

    // MARK: getting each step's screen ready

    private func go(to step: TourStep) {
        self.step = step
        prepare(step)
    }

    /// What a step needs on screen, without undoing what the person just did: the step before's action stays (the
    /// income page stays after the swipe, Overview for the graph after it was tapped, the name's page the swipe's All
    /// opened while the gear is pointed at).
    private func prepare(_ step: TourStep) {
        // Selecting (brief 82) ends with its step: the next step points at a row, the gear or another page.
        place.selection = nil
        switch step {
        case .welcome, .month, .search, .cards, .importFiles, .done: toStart()
        // This month's expenses, also when the person looked at Overview or at income before.
        case .income, .category: showPages(.current)
        case .overview:
            toStart()
            place.current = true
        // Overview's line and its months: the ones a hold on the graph reads and a tap opens.
        case .fixedCosts, .graph: showPages(.overview)
        case .payment:
            closeSheets()
            showList()
        case .rename, .switchCategory:
            closeSheets()
            showList()
            if place.payment == nil { place.payment = firstPayment }
        case .payback:
            // The made-up trip half paid back (brief 202's sample), its page over the list as the payment's was.
            closeSheets()
            showList()
            place.payment = world?.paybackTrip.flatMap { world?.dashboard.bankPayment($0) } ?? place.payment
        case .select, .addUp, .sumIcon, .allFrom:
            // The list under the payment's page, which closes.
            closeSheets()
            place.payment = nil
            showList()
        case .categories:
            // The gear is in every screen's header: the page stays, the payment closes.
            closeSheets()
            place.payment = nil
        case .quickSort:
            // This month's Not sorted list, with the card at its top.
            showMonthList(CategoryName.uncategorised)
        case .messages, .lock, .dashboardSettings, .contact:
            // The tour's Settings, open on its rows (the category picker closes).
            showsGuide = false
            showsCategories = false
            place.payment = nil
            showsSettings = true
        }
    }

    private func toStart() {
        closeSheets()
        place.payment = nil
        place.path = []
    }

    private func closeSheets() {
        showsSettings = false
        showsCategories = false
        showsGuide = false
        place.day = nil
        place.quickSort = nil
    }

    /// The expenses by category of the month shown or of Overview: on the start screen, or on the page that its card or its
    /// link opens, where it has none itself.
    private func showPages(_ scope: DashboardScope) {
        toStart()
        place.side = .expenses
        switch layout.start {
        case .pages:
            place.current = scope.isMonth
        case .numbers:
            guard scope.isMonth else { return place.path = [.overview()] }
            guard let month = world?.dashboard.currentMonth?.key else { return }
            place.path = [DashboardRoute(monthPage: month, side: .expenses)]
        }
    }

    /// A category's payments in the month shown, over the page whose row opens them.
    private func showMonthList(_ category: String?) {
        showPages(.current)
        guard let dashboard = world?.dashboard, let category = category ?? firstCategory else { return }
        place.path.append(dashboard.route(category: category, side: .expenses, scope: .current))
    }

    /// A category's month list on top of the stack: the one shown, or the one a page shown was opened from (back to
    /// it), else the month's of the tour's first category.
    private func showList() {
        guard let index = place.path.lastIndex(where: \.isCategoryList) else { return showMonthList(nil) }
        if index < place.path.count - 1 { place.path.removeSubrange((index + 1)...) }
    }
}

extension DashboardRoute {
    /// A category's payments in one month (not a name's, the Cash page's or a month's page).
    var isCategoryList: Bool { month != nil && !cash && name == nil && monthPage == nil }
    /// A name's page with its months (not one of its month's pages).
    var isNamePage: Bool { name != nil && month == nil }
}

extension PaymentList {
    /// The first name added up in the list, if any.
    var firstSummed: SummedPayments? {
        for case let .summed(sum) in entries { return sum }
        return nil
    }
}

/// The tour's made-up world: a phone store in a temporary folder of its own, filled through the real import with
/// `TourData`, and the dashboard, imports and widget numbers that go with it (the widget numbers in that folder too, never
/// the App Group). `delete()` removes the folder; nothing here ever opens `PhoneStorage.standard`.
@MainActor
final class TourWorld {
    /// The folder's name starts with this; a folder left by a tour that never ended (the app was closed) is removed at
    /// the next launch (`removeLeftovers`).
    static let folderPrefix = "aresium-tour-"

    let root: URL
    let phone: PhoneBackend
    let dashboard: DashboardStore
    let imports: ImportStore
    /// The name the dashboard shows for the tour's first category (Groceries in the app's language).
    let firstCategory: String?
    /// The made-up trip half paid back (brief 202), whose page the paid back step shows (brief 203).
    let paybackTrip: String?
    private static let log = Logger(subsystem: "de.ares-empire.aresium", category: "tour")

    private init(root: URL, phone: PhoneBackend, dashboard: DashboardStore, imports: ImportStore, firstCategory: String?,
                 paybackTrip: String?) {
        self.root = root
        self.phone = phone
        self.dashboard = dashboard
        self.imports = imports
        self.firstCategory = firstCategory
        self.paybackTrip = paybackTrip
    }

    /// Makes and fills the store in a new folder inside `parent` (the app's temporary folder; tests give their own).
    static func make(in parent: URL = FileManager.default.temporaryDirectory, now: Date = .now,
                     makeEngine: () async throws -> AresiumEngine = { try await AresiumEngine.bundledForPhone() }) async throws -> TourWorld {
        let root = parent.appending(path: folderPrefix + UUID().uuidString, directoryHint: .isDirectory)
        do {
            let storage = PhoneStorage(root: root)
            let ledger = try await Task.detached { try storage.open() }.value
            let phone = PhoneBackend(ledger: ledger, engine: try await makeEngine(),
                                     defaults: UserDefaults(suiteName: "aresium.phone.tour")!)
            phone.today = { LedgerExport.day(now) }
            try await phone.load()
            for id in TourData.chosen { try await ledger.choose(id) }
            try await phone.addCustom(named: TourData.customName(), side: .spend)
            _ = try await phone.importFiles([TourData.bankFile(now: now)])
            let trip = try await TourData.linkSamplePayback(in: phone)
            let widgetFolder = root.appending(path: "widget", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: widgetFolder, withIntermediateDirectories: true)
            let widget = WidgetSnapshotPublisher(store: WidgetSnapshotStore(directory: widgetFolder), reloadTimelines: {})
            // Its own choices of adding up (brief 53), empty and in memory (never the person's `aresium.sums`): the
            // swipe's Add up, the list's icon and the name's page's switch work on them (brief 59). Nothing is added
            // up before the tour's Add up step, so the rows the earlier steps point at are single.
            let dashboard = DashboardStore(phone: phone, widgetPublisher: widget,
                                           sums: PaymentSums())
            await dashboard.reload()
            if let error = dashboard.error { throw TourError.dashboard(error) }
            let first = try await phone.categories().name(of: TourData.firstCategory)
            return TourWorld(root: root, phone: phone, dashboard: dashboard, imports: ImportStore(dashboard: dashboard),
                             firstCategory: first, paybackTrip: trip)
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    /// Deletes the made-up store's folder (only ever a tour's own).
    func delete() {
        guard root.lastPathComponent.hasPrefix(Self.folderPrefix) else { return }
        do { try FileManager.default.removeItem(at: root) }
        catch { Self.log.error("the tour's folder was not deleted: \(String(describing: error), privacy: .public)") }
    }

    /// Removes tours' folders left in `parent` (a tour the app was closed in); call at launch, before any tour runs.
    static func removeLeftovers(in parent: URL = FileManager.default.temporaryDirectory) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent.hasPrefix(folderPrefix) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    enum TourError: LocalizedError {
        case dashboard(String)
        var errorDescription: String? {
            switch self { case .dashboard(let message): message }
        }
    }
}
