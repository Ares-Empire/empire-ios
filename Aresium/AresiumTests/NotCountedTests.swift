import Foundation
import Testing
@testable import Aresium

/// Brief 387, part 2: the payments in Own transfers and Savings & investing can be seen, found and corrected, and no
/// total has them. Made-up payments and accounts only; the engine's own reading, sorting and counting.
@MainActor
@Suite(.serialized)
struct NotCountedTests {
    private static let current = "DE02120300000000202051", deposit = "DE61120300000000202052"     // made-up test accounts
    private let savings = CategoryCatalog.savings, transfers = CategoryCatalog.ownTransfers

    private static func bank(_ rows: [(String, String, String, Int)], iban: String) -> ImportFile {
        let lines = String(decoding: PhoneTest.vrBank(rows).data, as: UTF8.self).split(separator: "\n").enumerated()
            .map { index, line in index == 0 ? String(line) : iban + line }
        return ImportFile(name: "fictional-\(iban.suffix(4)).csv", data: Data(lines.joined(separator: "\n").utf8))
    }

    /// Two months of ordinary life, and the same with money moved between one's own pockets in October.
    private static let ordinary = [("01.09.2026", "Fiktiv Werke GmbH", "Gehalt", 240_000), ("05.09.2026", "REWE Markt GmbH", "REWE", -8_000),
                                   ("12.09.2026", "Fiktiv Hausverwaltung", "Miete", -70_000),
                                   ("01.10.2026", "Fiktiv Werke GmbH", "Gehalt", 240_000), ("05.10.2026", "REWE Markt GmbH", "REWE", -9_000),
                                   ("12.10.2026", "Fiktiv Hausverwaltung", "Miete", -70_000)]
    private static let moved = [("02.10.2026", "Tagesgeld", "Umbuchung", -40_000),
                                ("16.10.2026", "Trade Republic Bank GmbH", "Sparplan Weltfonds", -20_000),
                                ("20.10.2026", "Trade Republic Bank GmbH", "Auszahlung Zinsen", 5_000)]
    private static let other = [("02.10.2026", "Girokonto", "Umbuchung", 40_000)]

    private func store(_ files: [ImportFile], chosen: [String] = ["groceries", "salary", "rent"]) async throws -> DashboardStore {
        let phone = try await PhoneCountingTests.backend(chosen: chosen)
        for file in files { _ = try await phone.importFiles([file]) }
        let store = DashboardStore(phone: phone)
        await store.reload()
        return store
    }

    private func both() async throws -> DashboardStore {
        try await store([Self.bank(Self.ordinary + Self.moved, iban: Self.current), Self.bank(Self.other, iban: Self.deposit)])
    }

    // MARK: the month's rows

    /// What the part rests on: the engine lists these payments, on neither side.
    @Test func theEngineListsThemOnNoSide() async throws {
        let dashboard = try #require(try await both().dashboard)
        #expect(dashboard.transferNames == ["Savings & investing", "Own transfers"])
        let rows = dashboard.transactions.filter { dashboard.transferNames.contains($0.categoryName) }
        #expect(rows.count == 4 && rows.allSatisfy { $0.categoriesIn.isEmpty && $0.incomeBuckets.isEmpty })
        #expect(rows.allSatisfy { $0.isNotCounted(dashboard.transferNames) })
        #expect(dashboard.transactions.filter(\.countsOnNoSide).count == 4)
        #expect(rows.first { $0.amount == 400 }?.accountName == "VR Bank ••2052")
        #expect(rows.first { $0.amount == -400 }?.accountName == "VR Bank ••2051")
    }

    @Test func aMonthSaysWhatWasPaidInAndWhatOnlyMoved() async throws {
        let store = try await both()
        let rows = store.notCounted(month: "2026-10")
        #expect(rows.map(\.category.name) == ["Savings & investing", "Own transfers"])
        #expect(rows.map(\.amount) == [150, 400], "paid in minus taken out; a transfer seen from both accounts once")
        #expect(rows.map(\.meaning) == [.paidIn, .between])
        #expect(rows.map { $0.caption(language: .english) } == ["Paid in, not spent", "Between your accounts"])
        #expect(rows.map { $0.caption(language: .german) } == ["Eingezahlt, nicht ausgegeben", "Zwischen deinen Konten"])
        #expect(store.notCounted(month: "2026-09").isEmpty && store.notCounted(month: "2020-01").isEmpty,
                "no rows, so no heading")
    }

    @Test func oneSideOfATransferCountsAndMoreTakenOutSaysSo() async throws {
        let alone = try await store([Self.bank([("02.10.2026", "PayPal Europe S.a.r.l. et Cie S.C.A", "Guthaben", -6_200),
                                                ("03.10.2026", "Trade Republic Bank GmbH", "Sparplan", -5_000),
                                                ("09.10.2026", "Trade Republic Bank GmbH", "Auszahlung", 12_525)], iban: Self.current)],
                                    chosen: ["groceries"])
        // Only the bank's side is there: the one the person moved by hand, as without PayPal's own file.
        let line = try #require(alone.dashboard?.transactions.first { $0.amount == -62 })
        _ = try await alone.phone?.switchCategory(id: line.id, to: "Own transfers")
        await alone.reload()
        let rows = alone.notCounted(month: "2026-10")
        #expect(rows.map(\.amount) == [75.25, 62] && rows.map(\.meaning) == [.takenOut, .between])
        #expect(rows[0].caption(language: .english) == "Taken out, not earned"
                && rows[0].caption(language: .german) == "Ausgezahlt, nicht verdient")
    }

    /// The larger of the two sums, whatever the months' edges or a missing statement leave out; cents never drift.
    @Test func theNumbersByThemselves() throws {
        let category = Category(name: "x", icon: "Tag", color: "#000000", kind: .transfer)
        func row(_ amounts: [Double], savings: Bool) -> NotCountedRow {
            NotCountedRow(category: category, isSavings: savings, payments: amounts.enumerated().map {
                Transaction(id: "\($0)", date: "2026-10-01", day: 1, month: "2026-10", amount: $1, categoryName: "x", tags: [],
                            place: "", city: "", categoriesIn: [], incomeBuckets: [])
            })
        }
        #expect(row([-400, 400, -62], savings: false).amount == 462)
        #expect(row([300, -100], savings: false).amount == 300 && row([300], savings: false).amount == 300)
        #expect(row([-0.1, -0.2, 0.1], savings: true).amount == 0.2)
        #expect(row([-50, 50], savings: true).amount == 0 && row([-50, 50], savings: true).meaning == .paidIn)
        #expect(row([-50, 80], savings: true).amount == 30 && row([-50, 80], savings: true).meaning == .takenOut)
    }

    /// Income, expenses, days, categories, averages, fixed costs and each name's numbers are those of the same months
    /// without the moved money.
    @Test func noTotalHasThem() async throws {
        // Five months, so the rent and the salary are fixed; the purchases and the transfers come as regularly.
        let months = (6...10).map { String(format: "%02d", $0) }
        let ordinary = months.flatMap { month in [("01.\(month).2026", "Fiktiv Werke GmbH", "Gehalt", 240_000),
                                                  ("05.\(month).2026", "REWE Markt GmbH", "REWE", -8_000),
                                                  ("12.\(month).2026", "Fiktiv Hausverwaltung", "Miete", -70_000)] }
        let moved = months.flatMap { month in [("02.\(month).2026", "Tagesgeld", "Umbuchung", -40_000),
                                               ("16.\(month).2026", "Trade Republic Bank GmbH", "Sparplan Weltfonds", -20_000)] }
        let with = try await store([Self.bank(ordinary + moved, iban: Self.current),
                                    Self.bank(months.map { ("02.\($0).2026", "Girokonto", "Umbuchung", 40_000) }, iban: Self.deposit)])
        let without = try await store([Self.bank(ordinary, iban: Self.current)])
        let a = try #require(with.dashboard), b = try #require(without.dashboard)
        #expect(with.notCounted(month: "2026-10").map(\.amount) == [200, 400])
        #expect(a.total.expense == b.total.expense && a.total.income == b.total.income && a.total.expense == 3_900)
        for month in months.map({ "2026-\($0)" }) {
            let x = try #require(a.byMonth[month]), y = try #require(b.byMonth[month])
            #expect(x.dayExpense == y.dayExpense && x.dayIncome == y.dayIncome)
            #expect(x.totals.categories.map(\.name) == y.totals.categories.map(\.name))
            #expect(x.totals.categories.map(\.total) == y.totals.categories.map(\.total))
            #expect(x.totals.incomeBuckets.map(\.total) == y.totals.incomeBuckets.map(\.total))
        }
        for side in DashboardSide.allCases {
            #expect(with.monthlyAverage(side: side) == without.monthlyAverage(side: side))
            let fixed = try #require(with.fixedCosts(side: side)), plain = try #require(without.fixedCosts(side: side))
            #expect(!fixed.running.isEmpty && fixed.running.map(\.cents) == plain.running.map(\.cents))
            #expect(fixed.monthlyCents == plain.monthlyCents && fixed.ended.isEmpty && fixed.takenOut.isEmpty)
        }
        let counted = try #require(a.nameGroups).filter { !$0.value.rows.isEmpty }
        let expected = try #require(b.nameGroups)
        #expect(Set(counted.keys) == Set(expected.keys))
        for (key, group) in counted {
            #expect(group.amounts == expected[key]?.amounts && group.months == expected[key]?.months)
            #expect(group.count == expected[key]?.count)
        }
    }

    // MARK: the list

    @Test func aRowOpensItsListWithBothDirections() async throws {
        let store = try await both()
        let row = try #require(store.notCounted(month: "2026-10").last)
        for side in DashboardSide.allCases {
            let route = store.notCountedRoute(row, month: "2026-10", side: side)
            #expect(route.isCategoryList && route.categoryID == transfers)
            let list = store.paymentList(route)
            #expect(list.rows.map(\.transaction.amount) == [-400, 400])
            #expect(store.category(route.category, side: side)?.kind == .transfer, "the header's icon, on either side")
            #expect(store.offersSelection(on: route))
            // The same category's ordinary list is another one, and has nothing.
            var ordinary = route
            ordinary.notCounted = false
            #expect(!route.isSameList(as: ordinary) && store.paymentList(ordinary).rows.isEmpty)
        }
        // A payment there opens its page, and Change category is offered on it.
        let payment = store.paymentList(store.notCountedRoute(row, month: "2026-10", side: .expenses)).rows[0].transaction
        #expect(store.page(for: payment) == .payment && store.rowActions(for: payment).contains(.changeCategory))
    }

    @Test func theListFollowsARenamedSavings() async throws {
        let store = try await both()
        let row = try #require(store.notCounted(month: "2026-10").first)
        var place = DashboardPlace(path: [store.notCountedRoute(row, month: "2026-10", side: .expenses)])
        try await store.phone?.rename(savings, to: "Made-up depot")
        await store.reload()
        place.followCategories(try #require(try await store.phone?.categories()))
        #expect(place.path.map(\.category) == ["Made-up depot"] && place.path[0].notCounted)
        #expect(store.paymentList(place.path[0]).rows.count == 2)
        #expect(store.notCounted(month: "2026-10").map(\.category.name) == ["Made-up depot", "Own transfers"])
        #expect(store.notCounted(month: "2026-10").first?.meaning == .paidIn)
    }

    // MARK: correcting

    /// A payment sorted there wrongly: out of Own transfers it counts, back it does not, and a later file changes neither.
    @Test func movedOutItCountsAndBackItDoesNot() async throws {
        let store = try await both()
        let phone = try #require(store.phone)
        let payment = try #require(store.dashboard?.transactions.first { $0.amount == -400 })
        _ = try await phone.switchCategory(id: payment.id, to: "Rent")
        await store.reload()
        #expect(store.dashboard?.total.expense == 1_970)
        #expect(store.notCounted(month: "2026-10").map(\.amount) == [150, 400], "the other account's side is still there")
        _ = try await phone.importFiles([Self.bank([("28.10.2026", "REWE Markt GmbH", "REWE", -1_000),
                                                    ("28.10.2026", "Tagesgeld", "Umbuchung", -10_000)], iban: Self.current)])
        await store.reload()
        #expect(try await phone.ledger.payment(payment.id)?.category == "rent" && store.dashboard?.total.expense == 2_080,
                "the new transfer has no other side yet, so it waits and counts")
        _ = try await phone.switchCategory(id: payment.id, to: "Own transfers")
        _ = try await phone.importFiles([Self.bank([("29.10.2026", "Girokonto", "Umbuchung", 10_000)], iban: Self.deposit)])
        await store.reload()
        #expect(try await phone.ledger.payment(payment.id)?.category == transfers)
        #expect(store.dashboard?.total.expense == 1_580 && store.dashboard?.total.income == 4_800)
        #expect(store.notCounted(month: "2026-10").map(\.amount) == [150, 500])
    }

    @Test func aSelectionChangesOneDirectionAtATime() async throws {
        let store = try await both()
        let row = try #require(store.notCounted(month: "2026-10").first)
        let route = store.notCountedRoute(row, month: "2026-10", side: .income)
        let rows = store.paymentList(route).rows.map(\.transaction)
        #expect(rows.map(\.amount) == [-200, 50])
        func bar(_ ids: Set<String>) -> SelectionBarState {
            SelectionBarState(summary: store.selectionSummary(ids), ownNames: store.ownNames, side: route.side, notCounted: true)
        }
        let both = bar(Set(rows.map(\.id)))
        #expect(!both.category && !both.name && !both.offersPayback)
        #expect(both.note == "Payments out and in can only be changed separately.")
        #expect(SelectionWording.bothDirections(language: .german) == "Abgänge und Eingänge lassen sich nur getrennt ändern.")
        await #expect(throws: BatchChangeError.invalidSelection) {
            _ = try await store.switchCategory(ids: Set(rows.map(\.id)), to: "Groceries")
        }
        for (index, side) in [(0, DashboardSide.expenses), (1, .income)] {
            let one = bar([rows[index].id])
            #expect(one.category && one.name && one.note == nil)
            let window = SelectionCategoryChange(ids: [rows[index].id], route: route, store: store) { _ in }
            #expect(window.side == side && window.heading?.currentColor == row.category.color)
            #expect(window.heading?.amount == rows[index].amount && !window.offersAdd)
            #expect(window.offered.contains { $0.name == (side == .income ? "Salary & side jobs" : "Groceries") })
        }
        #expect(bar([]).note == nil && !bar([]).category)
        // One moved: it counts, and Undo brings it back.
        let result = try await store.switchCategory(ids: [rows[0].id], to: "Groceries")
        #expect(store.dashboard?.total.expense == 1_770 && store.notCounted(month: "2026-10").first?.meaning == .takenOut)
        #expect(try await result.undo.perform() == .undone)
        #expect(store.dashboard?.total.expense == 1_570 && store.notCounted(month: "2026-10").first?.amount == 150)
    }

    // MARK: names

    @Test func theSearchFindsThemAndTheirNameOpens() async throws {
        let store = try await both()
        let hit = try #require(store.searchNames("trade republic").first)
        #expect(hit.notCounted && hit.count == 2 && hit.moneyOut == 200 && hit.moneyIn == 50)
        #expect(hit.categoryName == "Savings & investing" && hit.newestDate == "2026-10-20")
        let group = try #require(store.nameGroup(hit.key))
        #expect(group.rows.isEmpty && group.amounts == PaymentNameAmounts() && group.count == 0)
        #expect(group.months.values.allSatisfy { $0 == PaymentNameAmounts() })
        let line = SearchPage.Row(hit, group: group, language: .english)
        #expect(line.moneyOut == "−200.00" && line.moneyIn == "+50.00" && line.nothing == nil)
        #expect(line.spoken.hasSuffix("Not counted"))
        #expect(NameWording.summary(group, language: .english) == "2 payments · not counted")
        #expect(NameWording.summary(group, language: .german) == "2 Buchungen · nicht gezählt")

        let page = try #require(store.namePage(hit.key))
        #expect(page.count == 0 && page.months.isEmpty && page.range == "Oct 2026")
        #expect(page.notCounted.map(\.transaction.amount) == [50, -200], "newest first")
        #expect(page.notCounted[0].day(language: .english) == "20 Oct 2026"
                && page.notCounted[0].line(language: .english) == "Savings & investing · VR Bank ••2051")
        // Its rows lead there, as any name with more payments.
        let payment = try #require(store.dashboard?.transactions.first { $0.amount == -200 })
        #expect(store.nameRoute(for: payment)?.name?.key == hit.key)
        #expect(store.rowActions(for: payment) == [.changeCategory, .rename, .allFromName])
        #expect(store.latestNames(limit: 50).contains { $0.key == hit.key })
    }

    /// A name with payments of both kinds: its numbers are the counted ones', the others stand beside them.
    @Test func aNamesTotalsNeverIncludeThem() async throws {
        let store = try await both()
        let payment = try #require(store.dashboard?.transactions.first { $0.amount == -90 })
        let key = try #require(payment.nameKey)
        _ = try await store.phone?.switchCategory(id: payment.id, to: "Own transfers")
        await store.reload()
        let group = try #require(store.nameGroup(key))
        #expect(group.count == 1 && group.moneyOut == 80 && group.months["2026-10"]?.moneyOut == 0)
        #expect(group.notCounted.map(\.id) == [payment.id])
        #expect(NameWording.summary(group, language: .english) == "1 payment · €80.00 spent · 1 not counted")
        #expect(NameWording.summary(group, language: .german) == "1 Buchung · 80,00\u{a0}€ ausgegeben · 1 nicht gezählt")
        let hit = try #require(store.searchNames("rewe").first)
        #expect(!hit.notCounted && hit.count == 1 && hit.moneyOut == 80 && hit.newestDate == "2026-09-05")
        let page = try #require(store.namePage(key))
        #expect(page.months.map(\.month.key) == ["2026-09"] && page.notCounted.count == 1 && page.moneyOut == 80)
        // The last counted one goes too: the name's month page goes back, its page stays with the others.
        let last = try #require(store.dashboard?.transactions.first { $0.amount == -80 })
        _ = try await store.phone?.switchCategory(id: last.id, to: "Own transfers")
        await store.reload()
        let route = PaymentNameRoute(key: key, title: last.place)
        let step = NamePageStep(after: store.dashboard?.transactions.first { $0.id == last.id }, route: route,
                                month: "2026-09", groups: store.dashboard?.nameGroups)
        #expect(step == NamePageStep(follow: nil, back: true))
        #expect(store.namePage(key)?.notCounted.count == 2)
    }
}
