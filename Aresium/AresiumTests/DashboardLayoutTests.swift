import Foundation
import SwiftUI
import Testing
@testable import Aresium

/// Brief 390: the layout of the dashboard, what each shows, and where links and a change of it lead. Made-up payments.
@MainActor
struct DashboardLayoutTests {
    // MARK: the choice

    @Test func everybodyStartsWithNumbers() {
        #expect(DashboardLayout.standard == .numbers && DashboardLayout.key == "aresium.layout")
        #expect(DashboardLayout.saved(in: PhoneTest.defaults()) == .numbers)
        #expect(LayoutChoice(defaults: PhoneTest.defaults()).layout == .numbers)
        // The old Graph switch is not carried over.
        let before = PhoneTest.defaults()
        before.set(true, forKey: "aresium.graph")
        #expect(DashboardLayout.saved(in: before) == .numbers)
    }

    @Test(arguments: DashboardLayout.allCases)
    func theChoiceIsKept(layout: DashboardLayout) {
        let defaults = PhoneTest.defaults()
        let choice = LayoutChoice(defaults: defaults)
        choice.use(layout)
        #expect(choice.layout == layout)
        #expect(LayoutChoice(defaults: defaults).layout == layout, "the next launch")
    }

    @Test func anUnknownValueReadsAsNumbers() {
        let defaults = PhoneTest.defaults()
        for value in ["accounts", "", "Graph"] {
            defaults.set(value, forKey: DashboardLayout.key)
            #expect(DashboardLayout.saved(in: defaults) == .numbers)
        }
        defaults.set(3, forKey: DashboardLayout.key)
        #expect(DashboardLayout.saved(in: defaults) == .numbers)
    }

    @Test func theLaunchArgumentStaysInMemory() {
        let defaults = PhoneTest.defaults()
        defaults.set("categories", forKey: DashboardLayout.key)
        let shown = LayoutChoice.forLaunch(arguments: ["-samplePhone", "-layout", "graph"], defaults: defaults)
        #expect(shown.layout == .graph)
        shown.use(.numbers)
        #expect(shown.layout == .numbers && defaults.string(forKey: DashboardLayout.key) == "categories")
        for arguments in [["-samplePhone"], ["-layout"], ["-layout", "unknown"]] {
            #expect(LayoutChoice.forLaunch(arguments: arguments, defaults: defaults).layout == .categories)
        }
    }

    /// The export carries the data, not how the dashboard looks.
    @Test func itIsNotInTheExport() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Aresium/Model/LedgerExport.swift"), encoding: .utf8)
        #expect(!source.contains("DashboardLayout") && !source.contains("LayoutChoice") && !source.contains(DashboardLayout.key))
    }

    @Test func theNamesInBothLanguages() {
        #expect(DashboardLayout.allCases.map { $0.name(.english) } == ["Numbers", "Categories", "Graph"])
        #expect(DashboardLayout.allCases.map { $0.name(.german) } == ["Zahlen", "Kategorien", "Diagramm"])
    }

    // MARK: what each shows (the brief's table, row by row)

    @Test func theStartScreen() {
        #expect(DashboardLayout.numbers.start == .numbers)
        #expect(DashboardLayout.categories.start == .pages && DashboardLayout.categories.head(.current) == .threeNumbers)
        #expect(DashboardLayout.graph.start == .pages && DashboardLayout.graph.head(.current) == .dots)
        #expect(!DashboardLayout.categories.showsGraph(.current) && DashboardLayout.graph.showsGraph(.current))
    }

    @Test func aMonthsPage() {
        let month = DashboardScope.month("2026-09")
        for layout in [DashboardLayout.numbers, .categories] {
            #expect(layout.head(month) == .threeNumbers && !layout.showsGraph(month))
        }
        #expect(DashboardLayout.graph.head(month) == .dots && DashboardLayout.graph.showsGraph(month))
    }

    @Test func overview() {
        #expect(DashboardLayout.numbers.overviewIsPage && DashboardLayout.numbers.showsGraph(.overview))
        #expect(DashboardLayout.numbers.head(.overview) == .dots)
        #expect(!DashboardLayout.categories.overviewIsPage && !DashboardLayout.categories.showsGraph(.overview))
        #expect(DashboardLayout.categories.head(.overview) == .threeNumbers)
        #expect(!DashboardLayout.graph.overviewIsPage && DashboardLayout.graph.showsGraph(.overview))
        #expect(DashboardLayout.graph.head(.overview) == .dots)
    }

    /// In Numbers the pages stand in for the start screen's, which offered the guide and the categories' card; a month's page
    /// in the other layouts never did.
    @Test func thePagesOfNumbersOfferWhatTheStartScreenDid() {
        #expect(DashboardLayout.allCases.map(\.pagesOfferTheStart) == [true, false, false])
    }

    @Test func theGraphOverMonthsAndItsMotion() {
        #expect(DashboardLayout.allCases.map(\.showsMonthsGraph) == [true, false, true])
        #expect(DashboardLayout.allCases.map(\.offersGraphMotion) == [false, false, true])
        for setting in [true, false] {
            #expect(DashboardLayout.numbers.graphMoves(setting: setting), "always moves")
            #expect(DashboardLayout.graph.graphMoves(setting: setting) == setting)
        }
    }

    /// The dots' pages lie as before; under the three numbers they lie as those are named, so the line under them goes the
    /// way the pages go.
    @Test func thePagesOrder() {
        #expect(DashboardLayout.Head.dots.sides == [.expenses, .income])
        #expect(DashboardLayout.Head.threeNumbers.sides == [.income, .expenses])
    }

    // MARK: where links, back and another layout lead

    private func store() async throws -> DashboardStore {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "salary"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.08.2026", "Fiktiv Werke GmbH", "Gehalt", 200_000),
                                                           ("05.08.2026", "REWE Markt GmbH", "REWE", -5_000),
                                                           ("05.09.2026", "REWE Markt GmbH", "REWE", -6_000),
                                                           ("05.10.2026", "REWE Markt GmbH", "REWE", -7_000)])])
        let store = DashboardStore(phone: phone)
        await store.reload()
        return store
    }

    /// A place deep in a layout: the pages each can have open, with a month picked, a day and a payment open.
    private func deep(_ layout: DashboardLayout, in store: DashboardStore) -> DashboardPlace {
        var place = DashboardPlace()
        place.side = .income
        store.showCurrent(month: "2026-08")
        if layout.overviewIsPage { place.open(.overview(.income)) } else { place.current = false }
        place.open(DashboardRoute(monthPage: "2026-09", side: .expenses))
        place.open(store.route(category: "Groceries", side: .expenses, scope: .month("2026-09")))
        place.payment = store.dashboard?.transactions.first
        place.day = DayRoute(date: "2026-09-05", side: .expenses)
        return place
    }

    @Test(arguments: DashboardLayout.allCases)
    func linksLeadToTheSamePagesFromEveryLayout(layout: DashboardLayout) async throws {
        let store = try await store(), cover = DashboardCover(layout: LayoutChoice(layout))

        var place = deep(layout, in: store)
        cover.follow(.start, place: &place, in: store)
        #expect(place.path.isEmpty && place.current && place.side == .expenses && place.day == nil)
        #expect(store.currentMonth?.key == "2026-10", "the newest month, as the widget shows it")

        place = deep(layout, in: store)
        cover.follow(.review("2026-09"), place: &place, in: store)
        #expect(place.path.isEmpty && place.current && place.side == .expenses && place.day == nil)
        #expect(store.currentMonth?.key == "2026-09", "the review's month")
        #expect(store.result(.current)?.value == -60)

        place = deep(layout, in: store)
        cover.follow(.category("Groceries"), place: &place, in: store)
        #expect(place.path.map(\.category) == ["Groceries"] && place.path.map(\.month) == ["2026-10"])
        place.back()
        #expect(place.path.isEmpty && place.current, "back to the start screen")

        place = deep(layout, in: store)
        cover.follow(.category("No such category"), place: &place, in: store)
        #expect(place.path.isEmpty)
    }

    /// Back from a page returns to the screen it was opened from, one by one.
    @Test func backReturnsToWhereAPageWasOpenedFrom() async throws {
        let store = try await store()
        var place = deep(.numbers, in: store)
        #expect(place.path.count == 3)
        place.back()
        #expect(place.path.last?.monthPage == "2026-09")
        place.back()
        #expect(place.path.last == .overview(.income))
        place.back()
        #expect(place.path.isEmpty && store.currentMonth?.key == "2026-08", "the month picked holds")
    }

    @Test(arguments: DashboardLayout.allCases)
    func anotherLayoutStartsAsItOpens(layout: DashboardLayout) async throws {
        let store = try await store()
        var place = deep(layout, in: store)
        place.showStart(in: store)
        #expect(place.path.isEmpty && place.current && place.side == .expenses)
        #expect(place.day == nil && place.payment == nil && place.selection == nil && place.quickSort == nil)
        #expect(store.currentChoice == nil && store.currentMonth?.key == "2026-10")
    }

    @Test func overviewsRouteIsNoOtherPage() {
        let route = DashboardRoute.overview(.income)
        #expect(route.overview && route.side == .income)
        #expect(route.monthPage == nil && route.month == nil && route.name == nil && !route.cash && !route.fixedCosts && !route.search)
        #expect(!route.isCategoryList && !route.isNamePage)
        #expect(route != .overview(.expenses) && route != DashboardRoute(category: "", side: .income))
    }

    /// The launch arguments' pages over Overview lie over its page where it is one, and are as before elsewhere.
    @Test func launchArgumentsShowTheSameInEveryLayout() {
        var asked = DashboardPlace(current: false, side: .income)
        asked.path = [.fixedCosts(.income)]
        var numbers = asked
        numbers.arrange(for: .numbers)
        #expect(numbers.path == [.overview(.income), .fixedCosts(.income)] && numbers.current)
        for layout in [DashboardLayout.categories, .graph] {
            var place = asked
            place.arrange(for: layout)
            #expect(place.path == asked.path && !place.current)
        }
        var current = DashboardPlace()
        current.arrange(for: .numbers)
        #expect(current.path.isEmpty && current.current)
    }
}
