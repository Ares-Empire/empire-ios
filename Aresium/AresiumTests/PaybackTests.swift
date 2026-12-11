import Foundation
import SwiftData
import Testing
@testable import Aresium

private extension PhoneLedger {
    func injectPaybackForTest(from: String, to: String, amount: String) throws {
        let payer = try #require(try storedPayment(from))
        payer.paysBack = [LedgerPayback(payment: to, amount: amount)]
        try saveChanges()
    }
}

@MainActor
@Suite(.serialized)
struct PaybackTests {

    private func payment(_ id: String, _ amount: String, day: String = "2026-10-10", name: String? = nil,
                         category: String? = "other", links: [LedgerPayback]? = nil,
                         currency: String = "EUR", text: String? = nil) -> LedgerPayment {
        LedgerPayment(id: id, account: "fictional-paybacks", source: "bank", externalId: "fictional-" + id,
                      bookingDate: day, amount: amount, currency: currency, text: text ?? "Fictional payment " + id,
                      counterparty: name ?? "Fictional " + id, category: category,
                      categorySource: category == nil ? .none : .manual, extraCategories: [], sequence: 0, paysBack: links)
    }

    private func setup(_ payments: [LedgerPayment], engine: AresiumEngine? = nil) async throws -> (PhoneBackend, DashboardStore) {
        let phone = try await PhoneCountingTests.backend(engine: engine)
        let chosen = ["other", "groceries", "savings-investing", "salary", "cash"].enumerated().map { ChosenCategory(id: $0.element, order: $0.offset) }
        try await phone.ledger.restore(LedgerExport(schema: 10, exported: "2026-10-30",
            accounts: [LedgerAccount(id: "fictional-paybacks", name: "Fictional Bank")], payments: payments,
            categories: chosen, learned: [], layouts: []), catalog: #require(phone.catalog))
        try await phone.refresh()
        let store = DashboardStore(phone: phone)
        await store.reload()
        #expect(store.error == nil)
        return (phone, store)
    }

    private func clean(_ phone: PhoneBackend) async throws {
        #expect(try await phone.dashboard().paybacksIgnored?.isEmpty != false)
    }

    private func storedLinksAreValid(_ phone: PhoneBackend) async throws {
        let backup = try await phone.export()
        try Paybacks.validateStored(payments: backup.payments, transferIDs: #require(phone.catalog).transferIDs)
    }

    private func totals(_ dashboard: Dashboard) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(dashboard.total)
    }

    private func paypalPurchase(day: String = "04.10.2026") -> ImportAttempt {
        ImportAttempt(file: ImportFile(name: "fictional-paypal.csv", data: Data("""
            Datum,Name,Typ,Währung,Brutto,Netto,Transaktionscode,Auswirkung auf Guthaben
            \(day),Fictional Books,Allgemeine Zahlung,EUR,"-40,00","-40,00",FICTIONAL-PURCHASE,Debit
            """.utf8)))
    }

    @Test func theSwitchCountsLinkedPaymentsAsBookedAndKeepsTheLinks() async throws {
        let (phone, store) = try await setup([payment("trip", "-1000.00", day: "2026-09-30", category: "groceries"),
                                              payment("in", "1000.00", day: "2026-10-01", category: "salary")])
        _ = try await store.setPayback(from: "in", to: "trip", amount: 400)
        #expect(store.dashboard?.total.expense == 600 && store.dashboard?.total.income == 600)
        #expect(store.paybackNote(side: .expenses, scope: .overview) == PaybackNote(linked: 400, subtracted: true))

        await store.setSubtractPaybacks(false)
        let booked = try #require(store.dashboard)
        #expect(booked.total.expense == 1000 && booked.total.income == 1000)
        #expect(booked.byMonth["2026-09"]?.expense == 1000 && booked.byMonth["2026-10"]?.income == 1000)
        #expect(booked.total.categories.first { $0.name == "Groceries" }?.total == 1000)
        let out = try #require(booked.transactions.first { $0.id == "trip" })
        #expect(out.counted == nil && out.countedAmount == -1000 && out.paidBack == 400)
        #expect(booked.transactions.first { $0.id == "in" }?.paysBack?.first?.amount == 400)
        #expect(store.paybackNote(side: .expenses, scope: .overview) == PaybackNote(linked: 400, subtracted: false))

        // What a payment has free comes from its links, so counting as booked never frees euros already linked.
        #expect(try await store.paybackState(for: "trip")?.rest == 600)
        #expect(try await store.paybackState(for: "in")?.rest == 600)
        await #expect(throws: PaybackError.payerLimit) { try await store.setPayback(from: "in", to: "trip", amount: 1000.01) }

        // Linking while off: the undo bar's line speaks of the link, since all of the payment counts as income.
        let (_, several) = try await setup([payment("a", "-100.00", day: "2026-09-01"), payment("b", "-100.00", day: "2026-09-02"),
                                            payment("c", "500.00", day: "2026-09-03", category: "salary")])
        await several.setSubtractPaybacks(false)
        let group = try #require(try await several.paybackGroup(ids: ["a", "b"]))
        let linked = try await several.setPaybacks(group: group, others: ["c"])
        #expect(linked.message.hasSuffix("€300.00 not linked."))

        await store.setSubtractPaybacks(true)
        #expect(store.dashboard?.total.expense == 600 && store.dashboard?.total.income == 600)
        try await clean(phone)
    }

    @Test func theSwitchIsRememberedAndOnByDefault() async throws {
        let defaults = PhoneTest.defaults()
        let (phone, _) = try await setup([payment("trip", "-10.00")])
        #expect(phone.subtractPaybacks)
        let first = PhoneBackend(ledger: phone.ledger, engine: phone.engine, defaults: defaults)
        #expect(first.subtractPaybacks)
        first.setSubtractPaybacks(false)
        #expect(!PhoneBackend(ledger: phone.ledger, engine: phone.engine, defaults: defaults).subtractPaybacks)
    }

    @Test func theNoteFollowsItsMonthSideAndCategory() async throws {
        let (_, store) = try await setup([payment("trip", "-120.00", day: "2026-09-30", category: "groceries"),
                                          payment("other", "-30.00", day: "2026-10-05", category: "other"),
                                          payment("in", "50.00", day: "2026-10-01", category: "salary")])
        #expect(store.paybackNote(side: .expenses, scope: .overview) == nil)
        _ = try await store.setPayback(from: "in", to: "trip", amount: 50)
        #expect(store.paybackNote(side: .expenses, scope: .month("2026-09"))?.linked == 50)
        #expect(store.paybackNote(side: .expenses, scope: .month("2026-10")) == nil)
        #expect(store.paybackNote(side: .income, scope: .month("2026-10"))?.linked == 50)
        #expect(store.paybackNote(side: .income, scope: .month("2026-09")) == nil)
        #expect(store.paybackNote(side: .expenses, scope: .overview, category: "Groceries")?.linked == 50)
        #expect(store.paybackNote(side: .expenses, scope: .overview, category: "Other") == nil)
    }

    @Test func theWordsSayHowTheLinkCounts() {
        #expect(PaybackNote(linked: 64, subtracted: true).text(language: .english) == "Excludes €64.00 paid back")
        #expect(PaybackNote(linked: 64, subtracted: false).text(language: .english) == "Includes €64.00 paid back")
        let euros = Money.precise(64, language: .german)
        #expect(PaybackNote(linked: 64, subtracted: true).text(language: .german) == "Ohne \(euros) Rückzahlungen")
        #expect(PaybackNote(linked: 64, subtracted: false).text(language: .german) == "Mit \(euros) Rückzahlungen")
        let rest = Money.precise(600, language: .german)
        #expect(PaybackGroupWording.income(600, subtracted: false, language: .english) == "€600.00 not linked.")
        #expect(PaybackGroupWording.income(600, subtracted: false, language: .german) == "\(rest) nicht verknüpft.")
        #expect(PaybackGroupWording.income(600, language: .english) == "€600.00 stays income.")
        #expect(PaybackWording.afterAmount(open: 0, income: 600, subtracted: false, language: .english) == "€600.00 not linked.")
        #expect(PaybackWording.summary(direction: .moneyOut, counted: -128, subtracted: false, language: .english)
            == "Counts in full as spent: money paid back isn't taken off.")
        #expect(PaybackWording.summary(direction: .moneyIn, counted: 64, subtracted: false, language: .german)
            == "Zählt voll als Einnahme: Rückzahlungen werden nicht abgezogen.")
    }

    @Test func countedNumbersAndDetailsAtBothEndsAndUndo() async throws {
        var expense = payment("trip", "-120.00", day: "2026-09-30", name: "Fictional Trip", category: "groceries")
        expense.extraCategories = ["other"]
        let (phone, store) = try await setup([expense, payment("in", "60.00", day: "2026-10-01", name: "Robin Example", category: "salary")])
        let revision = store.revision
        let undo = try await store.setPayback(from: "in", to: "trip", amount: 60)
        #expect(store.revision == revision + 1)
        let dashboard = try #require(store.dashboard)
        #expect(dashboard.total.expense == 60 && dashboard.total.income == 0)
        #expect(dashboard.byMonth["2026-09"]?.expense == 60 && dashboard.byMonth["2026-10"]?.income == 0)
        #expect(dashboard.total.categories.first { $0.name == "Groceries" }?.total == 60)
        #expect(dashboard.total.categories.first { $0.name == "Other" }?.total == 60)
        let out = try #require(dashboard.transactions.first { $0.id == "trip" })
        let incoming = try #require(dashboard.transactions.first { $0.id == "in" })
        #expect(out.amount == -120 && out.countedAmount == -60 && out.paidBack == 60)
        #expect(incoming.amount == 60 && incoming.countedAmount == 0 && !incoming.incomeBuckets.isEmpty)
        let group = try #require(out.nameKey.flatMap { dashboard.nameGroups?[$0] })
        #expect(group.moneyOut == 60 && group.months["2026-09"]?.moneyOut == 60)
        let hits = store.searchNames("Fictional Trip")
        #expect(hits.first?.moneyOut == 60)
        let rows = [TransactionRow(transaction: out, tagged: false), TransactionRow(transaction: out, tagged: false)]
        #expect(SummedPayments(key: "fictional", rows: rows).total == -120)
        #expect(store.day("2026-09-30").expenses.total == 60)
        #expect(store.day("2026-10-01").income.total == 0)
        #expect(store.selectionSummary(["trip"]).total == 60)
        #expect(store.selectionSummary(["in"]).total == 0 && store.selectionSummary(["in"]).side == .income)
        let detail = try await phone.transactionDetail(id: "trip")
        #expect(detail.amount == -120 && detail.countedAmount == -60 && detail.paidBack == 60)
        #expect(detail.paidBackBy == [PaybackDetailLink(payment: "in", place: "Robin Example", date: "2026-10-01", amount: 60, linkedAmount: 60)])
        let other = try await phone.transactionDetail(id: "in")
        #expect(other.paysBackTotal == 60 && other.countedAmount == 0)
        #expect(other.paysBack?.first?.payment == "trip" && other.paysBack?.first?.amount == -120)
        #expect(try await store.paybackState(for: "trip")?.rest == 60)
        #expect(try await store.paybackState(for: "in")?.rest == 0)
        try await clean(phone)
        #expect(try await undo.perform() == .undone)
        #expect(store.revision == revision + 2 && store.dashboard?.total.expense == 120 && store.dashboard?.total.income == 60)
        #expect(try await undo.perform() == .unavailable)
        try await clean(phone)
    }

    @Test func limitsCentsChangeRemoveAndStaleUndo() async throws {
        let (phone, store) = try await setup([payment("out", "-100.00"), payment("out2", "-60.00"),
                                            payment("in", "80.00"), payment("in2", "90.00")])
        _ = try await store.setPayback(from: "in", to: "out", amount: 60)
        await #expect(throws: PaybackError.payerLimit) { _ = try await store.setPayback(from: "in", to: "out2", amount: 20.01) }
        await #expect(throws: PaybackError.expenseLimit) { _ = try await store.setPayback(from: "in2", to: "out", amount: 40.01) }
        for value in [0, -1, 0.001, 20.005, Double.infinity, Double.nan] {
            await #expect(throws: PaybackError.invalidAmount) { _ = try await store.setPayback(from: "in", to: "out", amount: value) }
        }
        for (from, to) in [("out", "in"), ("in", "in2"), ("in", "in"), ("missing", "out")] {
            await #expect(throws: PaybackError.invalidPayment) { _ = try await store.setPayback(from: from, to: to, amount: 1) }
        }
        let change = try await store.setPayback(from: "in", to: "out", amount: 79.99)
        #expect(try await store.paybackState(for: "in")?.rest == 0.01)
        #expect(try await change.perform() == .undone)
        #expect(try await store.paybackState(for: "in")?.rest == 20)
        _ = try await store.setPayback(from: "in", to: "out2", amount: 20)
        _ = try await store.setPayback(from: "in2", to: "out", amount: 40)
        #expect(try await store.paybackState(for: "out")?.rest == 0)
        let removed = try await store.removePayback(from: "in", to: "out")
        #expect(try await store.paybackState(for: "out")?.rest == 60)
        #expect(try await removed.perform() == .undone)
        #expect(try await store.paybackState(for: "out")?.rest == 0)
        let stale = try await store.removePayback(from: "in", to: "out2")
        try await phone.ledger.setCategory("out2", category: "groceries", source: .manual)
        #expect(try await stale.perform() == .unavailable)
        try await clean(phone)
    }

    @Test func suggestionsFitsWindowExclusionsAndDeterministicDateTies() async throws {
        let (phone, store) = try await setup([
            payment("in", "60.00", day: "2026-10-11"), payment("half", "-120.00"),
            payment("whole", "-60.00", day: "2026-10-09"), payment("third", "-180.00", day: "2026-10-08"),
            payment("quarter", "-240.00", day: "2026-10-07"), payment("none", "-87.00", day: "2026-10-11"),
            payment("too-old", "-120.00", day: "2026-01-01"), payment("too-new", "-120.00", day: "2026-12-01"),
            payment("transfer", "-120.00", category: "savings-investing"),
            payment("withdrawal", "-120.00", name: "Geldautomat Fiktivbank", category: "cash"),
            payment("used", "-60.00"), payment("payer", "60.00", links: [LedgerPayback(payment: "used", amount: "60.00")])])
        let hits = try await store.paybackSuggestions(for: "in")
        #expect(hits.prefix(4).map(\.id) == ["half", "whole", "third", "quarter"])
        #expect(hits.prefix(4).map(\.fit) == [.half, .whole, .third, .quarter])
        #expect(hits.first?.amount == 60 && hits.first { $0.id == "none" }?.fit == nil)
        #expect(!hits.contains { ["used", "payer", "transfer", "withdrawal", "too-old", "too-new", "in"].contains($0.id) })
        #expect(try await store.paybackState(for: "transfer") == nil)
        #expect(try await store.paybackState(for: "withdrawal") == nil)
        #expect(try await store.paybackSuggestions(for: "half").first?.id == "in")
        try await clean(phone)

        let (_, ties) = try await setup([payment("in", "60.00", day: "2026-10-11"),
                                        payment("before", "-120.00", day: "2026-10-10"),
                                        payment("after", "-120.00", day: "2026-10-12")])
        #expect(try await ties.paybackSuggestions(for: "in").map(\.id) == ["after", "before"])
    }

    @Test func restFitOneCentAndSearchEveryMatchingPaymentOutsideWindow() async throws {
        let (phone, store) = try await setup([payment("out", "-100.00", day: "2025-01-01", name: "Fictional Course"),
            payment("old", "40.00", day: "2025-01-02", links: [LedgerPayback(payment: "out", amount: "40.00")]),
            payment("in", "60.00", day: "2026-10-10", name: "Robin Example"),
            payment("in2", "60.01", day: "2026-10-11", name: "Robin Example")])
        #expect(try await store.paybackSuggestions(for: "out").isEmpty)
        let search = try await store.paybackSearch("robin", for: "out")
        #expect(search.map(\.id) == ["in2", "in"] && search.allSatisfy { $0.fit == .rest && $0.amount == 60 })
        #expect(try await store.paybackSearch("fictional course", for: "in").first?.id == "out")
        #expect(try await store.paybackSearch("", for: "out").isEmpty)
        _ = try await phone.rename(id: "in", name: "Course instalment", scope: .payment)
        #expect(try await phone.paybackSearch("instalment", for: "out").map(\.id) == ["in"])
        phone.setOwnNames(false)
        #expect(try await phone.paybackSearch("instalment", for: "out").map(\.id) == ["in"])
        _ = try await phone.rename(id: "in", name: "Course repayments", scope: .shop)
        #expect(try await phone.paybackSearch("repayments", for: "out").map(\.id) == ["in2", "in"])
        try await clean(phone)
    }

    @Test func transferSwitchAtEitherEndBatchQuickSortAndCategoryRemovalUndoRestoreLinks() async throws {
        for id in ["in", "out"] {
            let (phone, store) = try await setup([payment("out", "-120.00"), payment("in", "60.00")])
            _ = try await store.setPayback(from: "in", to: "out", amount: 60)
            let before = try await phone.export()
            let result = try await phone.switchCategory(id: id, to: "Savings & investing")
            #expect(try await phone.ledger.payment("in")?.paysBack == nil)
            try await clean(phone)
            #expect(try await result.undo?.perform() == .undone)
            #expect(try await phone.export().payments == before.payments)
            try await clean(phone)
            let batch = try await store.switchCategory(ids: [id], to: "Savings & investing", span: .allMonths)
            #expect(try await phone.ledger.payment("in")?.paysBack == nil)
            #expect(try await batch.undo.perform() == .undone)
            try await clean(phone)
        }
        let (phone, store) = try await setup([payment("out", "-120.00"), payment("in", "60.00")])
        _ = try await store.setPayback(from: "in", to: "out", amount: 60)
        let undo = try await phone.unchoose("other", moveTo: "savings-investing")
        #expect(try await phone.ledger.payment("in")?.paysBack == nil)
        try await clean(phone)
        #expect(try await undo.perform() == .undone)
        #expect(try await phone.ledger.payment("in")?.paysBack == [LedgerPayback(payment: "out", amount: "60.00")])
        try await clean(phone)
    }

    @Test func quickSortUsesCountedAmountAndServerOffersNothing() async throws {
        let (_, store) = try await setup([payment("out", "-120.00", category: nil), payment("in", "60.00", category: nil)])
        _ = try await store.setPayback(from: "in", to: "out", amount: 60)
        #expect(store.quickSortGroups.first { $0.ids.contains("out") }?.total == 60)
        #expect(store.quickSortGroups.first { $0.ids.contains("in") }?.total == 0)
        let server = DashboardStore(sample: try! Dashboard.sample())
        await server.reload()
        #expect(try await server.paybackState(for: "any") == nil)
        #expect(try await server.paybackSuggestions(for: "any").isEmpty)
        #expect(try await server.paybackSearch("name", for: "any").isEmpty)
        await #expect(throws: BatchChangeError.unavailable) { _ = try await server.setPayback(from: "in", to: "out", amount: 1) }
    }

    @Test func exportSevenRoundTripSixWithoutLinksAndDuplicateImportKeepsThem() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["other"])
        let file = PhoneTest.vrBank([("10.10.2026", "Fictional Trip", "Trip", -12000),
                                     ("11.10.2026", "Robin Example", "Half of trip", 6000)])
        _ = try await phone.importFiles([file])
        let payments = try await phone.ledger.payments()
        let out = try #require(payments.first { $0.amountValue < 0 }), incoming = try #require(payments.first { $0.amountValue > 0 })
        _ = try await phone.setPayback(from: incoming.id, to: out.id, amount: 60)
        let before = try await phone.export()
        #expect(before.schema == LedgerExport.currentSchema)
        let decoded = try LedgerExport.decode(before.encoded())
        #expect(decoded == before && decoded.payments.first { $0.id == incoming.id }?.paysBack?.first?.amount == "60.00")
        let copy = try await PhoneCountingTests.backend()
        try await copy.restore(decoded.encoded())
        #expect(try await copy.export().payments == before.payments)
        try await clean(copy)
        _ = try await phone.importFiles([file])
        let repeated = try await phone.export()
        #expect(repeated.beforeImportHistory(schema: 10).payments == before.beforeImportHistory(schema: 10).payments)
        #expect(repeated.payments.allSatisfy { $0.importIDs?.count == 2 })
        try await clean(phone)
        var six = before.beforeImportHistory(schema: 6)
        for index in six.payments.indices { six.payments[index].paysBack = nil }
        let old = try LedgerExport.decode(six.encoded())
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(old.encoded())
        #expect(try await restored.export().payments.allSatisfy { $0.paysBack == nil })
        #expect(try await restored.dashboard().total.expense == 120)
    }

    @Test func setChangeRemoveAndUndoSaveAndRebuildOnceEach() async throws {
        let script = try String(contentsOf: #require(AresiumEngine.bundledScriptURL()), encoding: .utf8) + """
        ;(() => {
            const E = globalThis.AresiumEngine;
            let dashboards = 0;
            globalThis.AresiumEngine = { ...E,
                buildDashboard: (...args) => { dashboards++; return E.buildDashboard(...args); },
                get version() { return String(dashboards); }
            };
        })();
        """
        let engine = try await Task.detached { try AresiumEngine(script: script) }.value
        let (phone, store) = try await setup([payment("out", "-120.00"), payment("in", "60.00")], engine: engine)
        var builds = try await engine.version(), saves = await phone.ledger.paybackTestRevision()
        let undo = try await store.setPayback(from: "in", to: "out", amount: 30)
        #expect(try await engine.version() == String((Int(builds) ?? 0) + 1))
        #expect(await phone.ledger.paybackTestRevision() == saves + 1)
        builds = try await engine.version(); saves = await phone.ledger.paybackTestRevision()
        _ = try await phone.transactionDetail(id: "out")
        #expect(try await engine.version() == builds, "detail reuses the same engine result")
        #expect(try await undo.perform() == .undone)
        #expect(try await engine.version() == String((Int(builds) ?? 0) + 1))
        #expect(await phone.ledger.paybackTestRevision() == saves + 1)
        _ = try await store.setPayback(from: "in", to: "out", amount: 30)
        for amount: Double? in [40, nil] {
            builds = try await engine.version(); saves = await phone.ledger.paybackTestRevision()
            if let amount { _ = try await store.setPayback(from: "in", to: "out", amount: amount) }
            else { _ = try await store.removePayback(from: "in", to: "out") }
            #expect(try await engine.version() == String((Int(builds) ?? 0) + 1))
            #expect(await phone.ledger.paybackTestRevision() == saves + 1)
        }
    }

    @Test func pureRankingWindowBoundariesResultCapAndUncappedSearch() throws {
        func candidate(_ id: String, amount: Double, day: String, rest: Double? = nil) -> PaybackCandidate {
            let transaction = Transaction(id: id, date: day, day: Int(day.suffix(2))!, month: String(day.prefix(7)),
                amount: amount, categoryName: "Other", tags: [], place: "Fictional Course", city: "",
                categoriesIn: amount < 0 ? ["Other"] : [], incomeBuckets: amount > 0 ? ["Other"] : [])
            return PaybackCandidate(transaction: transaction, state: PaybackState(direction: amount > 0 ? .moneyIn : .moneyOut,
                rest: rest ?? abs(amount)), names: ["Fictional Course", "Former bank line"])
        }
        let expense = candidate("out", amount: -120, day: "2026-05-01")
        let boundaries = [candidate("before", amount: 60, day: "2026-04-01"),
                          candidate("after", amount: 60, day: "2026-08-29"),
                          candidate("early", amount: 60, day: "2026-03-31"),
                          candidate("late", amount: 60, day: "2026-08-30")]
        #expect(Set(Paybacks.suggestions(for: expense, in: boundaries).map(\.id)) == ["before", "after"])
        #expect(Paybacks.search("former bank", for: expense, in: boundaries).count == 4)
        #expect(Paybacks.suggestions(for: boundaries[0], in: [expense]).first?.id == "out")
        let many = (0..<60).map { candidate("in-\($0)", amount: 60, day: "2026-05-02") }
        #expect(Paybacks.suggestions(for: expense, in: many).count == 8)
        #expect(Paybacks.search("fictional", for: expense, in: many).count == 60)
        #expect(Paybacks.suggestion(candidate("cent", amount: 59.99, day: "2026-05-02"), for: expense)?.fit == .half)
        #expect(Paybacks.suggestion(candidate("fraction", amount: 33.33, day: "2026-05-02"),
                                    for: candidate("third", amount: -100, day: "2026-05-01"))?.fit == .third)
    }

    @Test func versionSixStoreMigratesAndSevenPersistsLinksWhenReopened() async throws {
        let storage = PhoneTest.storage()
        try FileManager.default.createDirectory(at: storage.directory, withIntermediateDirectories: true)
        var oldPayment = payment("out", "-120.00")
        oldPayment.raw = .null
        try await Task.detached { [oldPayment] in
            let schema = Schema(versionedSchema: LedgerSchemaV6.self)
            let config = ModelConfiguration("Aresium", schema: schema, url: storage.storeURL, cloudKitDatabase: .none)
            let container = try ModelContainer(for: schema, configurations: config)
            let context = ModelContext(container)
            context.insert(LedgerSchemaV6.Account(id: "fictional-paybacks", name: "Fictional Bank", iban: nil, bank: nil, currency: "EUR"))
            context.insert(LedgerSchemaV6.Payment(oldPayment))
            context.insert(LedgerSchemaV6.Chosen(id: "other", customName: nil, order: 0))
            try context.save()
        }.value
        let ledger = try await Task.detached { try storage.open() }.value
        let opened = try await ledger.export()
        #expect(opened.beforeImportHistory(schema: 6).payments == [oldPayment])
        let earlier = try #require(opened.imports.first)
        #expect(earlier.earlier && !earlier.isLeftOut)
        #expect(opened.payments.first?.importIDs == [earlier.id])
        let phone = PhoneBackend(ledger: ledger, engine: try await AresiumEngine.bundledForPhone(), defaults: PhoneTest.defaults())
        try await phone.load()
        _ = try await phone.importFiles([PhoneTest.vrBank([("11.10.2026", "Robin Example", "Half of trip", 6000)])])
        let incoming = try #require(try await ledger.payments().first { $0.amountValue > 0 })
        _ = try await phone.setPayback(from: incoming.id, to: "out", amount: 60)
        let reopened = try await Task.detached { try storage.open() }.value
        #expect(try await reopened.payment(incoming.id)?.paysBack == [LedgerPayback(payment: "out", amount: "60.00")])
        #expect(try await reopened.export().schema == LedgerExport.currentSchema)
        try await clean(phone)
    }

    @Test func ignoredWithdrawalSurvivesRestoreAndDoesNotBlockLaterEdits() async throws {
        let (phone, _) = try await setup([
            payment("withdrawal", "-120.00", day: "2026-10-02", name: "Geldautomat Fiktivbank", category: "cash",
                    text: "PayPal Europe Bargeldauszahlung"),
            payment("payer", "60.00", day: "2026-10-03"), payment("out", "-40.00")
        ])
        let paypal = paypalPurchase()
        _ = try await phone.importFiles(attempts: [paypal])
        var backup = try await phone.export()
        let payer = try #require(backup.payments.firstIndex { $0.id == "payer" })
        backup.payments[payer].paysBack = [LedgerPayback(payment: "withdrawal", amount: "20.00")]
        let restored = try await PhoneCountingTests.backend(engine: phone.engine)
        try await restored.restore(backup.encoded())
        let live = try await restored.dashboard()
        #expect(live.paybacksIgnored?.first?.reason == "target-withdrawal")
        #expect(live.total.income == 60)
        #expect(live.transactions.first { $0.id == "payer" }?.paysBack == nil)
        await #expect(throws: PaybackError.invalidPayment) {
            try await restored.setPayback(from: "payer", to: "withdrawal", amount: 21)
        }

        try await restored.deleteImport(paypal.id, plan: restored.deletionPlan(paypal.id))
        _ = try await restored.setPayback(from: "payer", to: "out", amount: 5)
        _ = try await restored.setPayback(from: "payer", to: "out", amount: 10)
        _ = try await restored.setPayback(from: "payer", to: "withdrawal", amount: 15)
        let again = try await PhoneCountingTests.backend(engine: phone.engine)
        try await again.restore(try await restored.export().encoded())
        #expect(try await again.dashboard().paybacksIgnored?.first?.reason == "target-withdrawal")
        #expect(try await again.dashboard().transactions.first { $0.id == "payer" }?.paysBack?.first?.amount == 10)
        _ = try await again.removePayback(from: "payer", to: "withdrawal")
        _ = try await again.removePayback(from: "payer", to: "out")
        try await clean(again)
        try await storedLinksAreValid(again)
    }

    @Test func restoreRejectsEveryStructurallyInvalidLink() async throws {
        let (phone, _) = try await setup([payment("out", "-50.00"), payment("in", "60.00")])
        let baseline = try await phone.export()
        let empty = try await PhoneCountingTests.backend(engine: phone.engine)
        func link(_ to: String = "out", _ amount: String = "20.00") -> LedgerPayback {
            LedgerPayback(payment: to, amount: amount)
        }
        let cases: [[LedgerPayment]] = [
            [payment("out", "-50.00"), payment("in", "60.00", links: [link("missing")])],
            [payment("out", "-50.00"), payment("in", "60.00", links: [link(), link()])],
            [payment("out", "-50.00"), payment("in", "60.00", links: [link("out", "0.001")])],
            [payment("out", "-100.00"), payment("in", "60.00", links: [link("out", "60.01")])],
            [payment("out", "-30.00"), payment("in", "60.00", links: [link()]),
             payment("other-payer", "60.00", links: [link()])],
            [payment("out", "-50.00"), payment("in", "-60.00", links: [link()])],
            [payment("out", "50.00"), payment("in", "60.00", links: [link()])],
            [payment("out", "-50.00", currency: "USD"), payment("in", "60.00", links: [link()])],
            [payment("out", "-50.00", category: CategoryCatalog.savings), payment("in", "60.00", links: [link()])],
            [payment("out", "-50.00"), payment("in", "60.00", links: [link("in")])]
        ]
        for rows in cases {
            // Schema 10 gives each booking an Earlier import on restore.
            let file = LedgerExport(schema: 10, exported: baseline.exported, accounts: baseline.accounts,
                                    payments: rows, categories: baseline.categories, learned: [], layouts: [])
            await #expect(throws: LedgerError.self) { try await empty.restore(file.encoded()) }
            #expect(try await empty.ledger.summary().isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func aLinkedPaypalDebitRestoresWithTheFutureOrLeftOutImport(leftOut: Bool) async throws {
        var debit = payment("debit", "-40.00", day: "2026-10-02", name: "PayPal Europe",
                            category: "groceries")
        debit.categorySource = .learned
        let (phone, _) = try await setup([
            debit, payment("payer", "50.00", day: "2026-10-03"),
            payment("other-expense", "-30.00", day: "2026-10-02"),
            payment("other-payer", "30.00", day: "2026-10-03")
        ])
        phone.today = { "2026-10-03" }
        _ = try await phone.setPayback(from: "payer", to: "debit", amount: 20)
        let paypal = paypalPurchase()
        let imported = try #require(try await phone.importFiles(attempts: [paypal]).first)
        #expect(imported.added == 1)
        if leftOut { try await phone.setImportLeftOut(paypal.id, to: true) }
        let today = leftOut ? "2026-10-04" : "2026-10-03"
        phone.today = { today }
        let original = try await phone.dashboard()
        let backup = try await phone.export()
        let restored = try await PhoneCountingTests.backend(engine: phone.engine)
        restored.today = { today }
        try await restored.restore(backup.encoded())
        let dashboard = try await restored.dashboard()
        #expect(dashboard.suspendedPaybacks == [] && dashboard.paybacksIgnored?.isEmpty != false)
        #expect(try totals(dashboard) == totals(original))
        #expect(try await restored.export().payments.first { $0.id == "payer" }?.paysBack ==
                [LedgerPayback(payment: "debit", amount: "20.00")])
        _ = try await restored.setPayback(from: "other-payer", to: "other-expense", amount: 10)
        #expect(try await restored.dashboard().transactions.first { $0.id == "other-payer" }?.paysBack?.first?.amount == 10)
    }

    @Test func restoreDoesNotConsultEnginePaybackDiagnostics() async throws {
        let (phone, _) = try await setup([
            payment("expense", "-40.00"),
            payment("payer", "50.00", links: [LedgerPayback(payment: "expense", amount: "20.00")])
        ])
        let bundle = try String(contentsOf: #require(AresiumEngine.bundledScriptURL()), encoding: .utf8)
        let broken = try AresiumEngine(script: bundle + """

            globalThis.AresiumEngine = {
              ...globalThis.AresiumEngine,
              validatePaybackLinks() { throw new Error("Fictional validation failure"); }
            };
            """)
        let empty = try await PhoneCountingTests.backend(engine: broken)
        let backup = try await phone.export().encoded()
        try await empty.restore(backup)
        #expect(try await empty.dashboard().transactions.first { $0.id == "payer" }?.paysBack?.first?.amount == 20)
    }

    @Test func aFutureEndpointRestoresSuspendedThenCountsOnItsBookingDay() async throws {
        let (source, _) = try await setup([
            payment("expense", "-40.00", day: "2026-10-04"),
            payment("payer", "50.00", day: "2026-10-03", links: [LedgerPayback(payment: "expense", amount: "20.00")])
        ])
        let phone = try await PhoneCountingTests.backend(engine: source.engine)
        phone.today = { "2026-10-03" }
        try await phone.restore(try await source.export().encoded())
        let before = try await phone.dashboard()
        #expect(before.suspendedPaybacks == [SuspendedPayback(from: "payer", to: "expense")])
        #expect(before.total.expense == 0 && before.total.income == 50)
        await #expect(throws: PaybackError.invalidPayment) {
            try await phone.setPayback(from: "payer", to: "expense", amount: 21)
        }
        _ = try await phone.setPayback(from: "payer", to: "expense", amount: 15)
        phone.today = { "2026-10-04" }
        let active = try await phone.dashboard()
        #expect(active.suspendedPaybacks == [])
        #expect(active.total.expense == 25 && active.total.income == 35)
        _ = try await phone.setPayback(from: "payer", to: "expense", amount: 22)
        #expect(try await phone.dashboard().total.expense == 18)
    }

    @Test func laterPaypalImportCanFoldOutALinkedEuroConversionWithoutBlockingWritesOrRestore() async throws {
        let (phone, _) = try await setup([payment("payer", "50.00"), payment("other-expense", "-40.00")])
        let header = "Datum,Name,Typ,Status,Währung,Brutto,Netto,Transaktionscode,Zugehöriger Transaktionscode,Auswirkung auf Guthaben"
        let leg = ImportFile(name: "leg.csv", data: Data("""
            \(header)
            03.10.2026,,Allgemeine Währungsumrechnung,Abgeschlossen,EUR,"-9,20","-9,20",FICT-CONV-EUR,FICT-USD,Soll
            """.utf8))
        let imported = try #require(try await phone.importFiles([leg]).first)
        let conversion = try #require(imported.newIDs.first)
        _ = try await phone.switchCategory(id: conversion, to: "Groceries")
        _ = try await phone.setPayback(from: "payer", to: conversion, amount: 4)
        let purchase = ImportFile(name: "purchase.csv", data: Data("""
            \(header)
            03.10.2026,Fictional US Shop,Website-Zahlung,Abgeschlossen,USD,"-10,00","-10,00",FICT-USD,,Soll
            03.10.2026,,Allgemeine Währungsumrechnung,Abgeschlossen,USD,"10,00","10,00",FICT-CONV-USD,FICT-USD,Haben
            """.utf8))
        _ = try await phone.importFiles([purchase])
        let folded = try await phone.dashboard()
        #expect(folded.paybacksIgnored == [PaybackIgnored(from: "payer", to: conversion, reason: "target-not-counted", amount: nil)])
        #expect(folded.total.expense == 49.20 && folded.total.income == 50)
        #expect(try await phone.ledger.countedPayment(conversion)?.category == "groceries")
        _ = try await phone.setPayback(from: "payer", to: "other-expense", amount: 10)
        let restored = try await PhoneCountingTests.backend(engine: phone.engine)
        try await restored.restore(try await phone.export().encoded())
        let dashboard = try await restored.dashboard()
        #expect(dashboard.paybacksIgnored == folded.paybacksIgnored)
        #expect(dashboard.total.expense == 39.20 && dashboard.total.income == 40)
        try await storedLinksAreValid(restored)
    }

    @Test func deferredRestoreSortKeepsTheSameTotalsAndValidStoredLinks() async throws {
        var debit = payment("debit", "-40.00", day: "2026-10-02", name: "PayPal Europe", category: "groceries")
        debit.categorySource = .learned
        let (source, _) = try await setup([debit, payment("payer", "50.00", day: "2026-10-03"),
                                          payment("other-payer", "30.00", day: "2026-10-03")])
        source.today = { "2026-10-03" }
        _ = try await source.setPayback(from: "payer", to: "debit", amount: 20)
        _ = try await source.importFiles(attempts: [paypalPurchase()])
        source.today = { "2026-10-04" }
        let live = try await source.dashboard()
        #expect(live.suspendedPaybacks == [SuspendedPayback(from: "payer", to: "debit")])
        await #expect(throws: PaybackError.invalidPayment) {
            try await source.setPayback(from: "other-payer", to: "debit", amount: 5)
        }

        let backup = try await source.export().encoded()
        let normal = try await PhoneCountingTests.backend(engine: source.engine)
        let deferred = try await PhoneCountingTests.backend(engine: source.engine)
        normal.today = { "2026-10-04" }
        deferred.today = { "2026-10-04" }
        deferred.beforeSort = { throw CocoaError(.fileReadUnknown) }
        try await normal.restore(backup)
        try await deferred.restore(backup)
        #expect(try await normal.dashboard().suspendedPaybacks == [])
        #expect(try await deferred.dashboard().suspendedPaybacks == live.suspendedPaybacks)
        #expect(try totals(await normal.dashboard()) == totals(live))
        #expect(try totals(await deferred.dashboard()) == totals(live))
        try await storedLinksAreValid(normal)
        try await storedLinksAreValid(deferred)
        deferred.beforeSort = nil
        try await deferred.load()
        #expect(try await deferred.dashboard().suspendedPaybacks == [])
        #expect(try totals(await deferred.dashboard()) == totals(live))
        #expect(try await deferred.export().payments.first { $0.id == "payer" }?.paysBack == nil)
        try await storedLinksAreValid(deferred)
    }

    @Test func aBadStoredLinkBlocksOnlyWritesTouchingItsEndsAndCanBeUnlinked() async throws {
        let (phone, _) = try await setup([
            payment("bad-payer", "40.00"), payment("bad-target", "-40.00"),
            payment("payer", "50.00"), payment("target", "-30.00")
        ])
        try await phone.ledger.injectPaybackForTest(from: "bad-payer", to: "bad-target", amount: "0.001")
        _ = try await phone.setPayback(from: "payer", to: "target", amount: 8)
        for (from, to) in [("bad-payer", "target"), ("payer", "bad-target")] {
            await #expect(throws: PaybackError.unreadableLink) {
                try await phone.setPayback(from: from, to: to, amount: 5)
            }
        }
        let group = try #require(try await phone.paybackGroup(ids: ["target"]))
        await #expect(throws: PaybackError.unreadableLink) {
            try await phone.setPaybacks(group: group, others: ["bad-payer"])
        }
        _ = try await phone.setPaybacks(group: group, others: ["payer"])
        _ = try await phone.removePayback(from: "bad-payer", to: "bad-target")
        try await storedLinksAreValid(phone)
        try await clean(phone)
    }

    @Test func storedRuleHoldsThroughImportAdmissionTransfersSortAndUndo() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries"])
        let expense = ImportAttempt(file: PhoneTest.vrBank([("02.10.2026", "Fictional Shop", "Order", -4000)]))
        let payer = ImportAttempt(file: PhoneTest.vrBank([("03.10.2026", "Fictional Refund", "Repayment", 5000)]))
        let imported = try await phone.importFiles(attempts: [expense, payer])
        let out = try #require(imported[0].newIDs.first), incoming = try #require(imported[1].newIDs.first)
        try await storedLinksAreValid(phone)
        let linked = try await phone.setPayback(from: incoming, to: out, amount: 20)
        try await storedLinksAreValid(phone)
        #expect(try await linked.perform() == .undone)
        try await storedLinksAreValid(phone)
        _ = try await phone.setPayback(from: incoming, to: out, amount: 20)
        try await phone.setImportLeftOut(expense.id, to: true)
        try await storedLinksAreValid(phone)
        await #expect(throws: PaybackError.invalidPayment) {
            try await phone.setPayback(from: incoming, to: out, amount: 21)
        }
        try await phone.setImportLeftOut(expense.id, to: false)
        try await storedLinksAreValid(phone)
        let single = try await phone.switchCategory(id: out, to: "Own transfers")
        try await storedLinksAreValid(phone)
        let undoSingle = try #require(single.undo)
        #expect(try await undoSingle.perform() == .undone)
        try await storedLinksAreValid(phone)
        let batch = try await phone.switchCategory(ids: [incoming], to: "Savings & investing")
        try await storedLinksAreValid(phone)
        #expect(try await batch.undo.perform() == .undone)
        try await storedLinksAreValid(phone)
        try await phone.sort()
        try await storedLinksAreValid(phone)
        try await phone.deleteImport(expense.id, plan: phone.deletionPlan(expense.id))
        try await storedLinksAreValid(phone)
        #expect(try await phone.export().payments.first?.paysBack == nil)
    }

    @Test func theTransferRuleUsesTheCatalogEvenForAnUnlistedTransfer() async throws {
        let phone = try await PhoneCountingTests.backend()
        let base = try #require(phone.catalog)
        #expect(base.transferIDs == CategoryCatalog.alwaysThere)
        let extra = EngineCategory(id: "fictional-transfer", name: .init(en: "Fictional transfer", de: "Fictional transfer"),
                                   group: "Money", kind: "transfer")
        let catalog = CategoryCatalog(defaults: base.defaults + [extra], builtIns: base.builtIns,
                                      looks: base.looks, custom: base.custom)
        let picker = PhoneCategoryList(catalog: catalog, chosen: [])
        #expect(catalog.transferIDs.contains(extra.id) && !picker.sortingIDs.contains(extra.id))
        await phone.ledger.configurePaybacks(catalog: catalog)
        #expect(await phone.ledger.transferCategoryIDs == catalog.transferIDs)
    }

    @Test func receiptCashRowsAndForeignCurrencyCannotParticipate() async throws {
        let (phone, store) = try await setup([payment("out", "-120.00"), payment("in", "60.00")])
        _ = try await phone.saveReceipt(ReceiptDraft(date: "2026-10-10", shop: "Fictional Receipt", total: 20,
            currency: "EUR", method: .cash, category: "other", categorySource: .manual, rows: [], from: "text"))
        let receipt = try #require(try await phone.ledger.receipts().first)
        let cash = try await phone.addCashEntry(CashEntryDraft(direction: .in, amount: 60, date: "2026-10-11", what: "Fictional gift"))
        await store.reloadAfterTransactionChange()
        #expect(try await store.paybackState(for: receipt.id) == nil)
        #expect(try await store.paybackState(for: cash.id) == nil)
        await #expect(throws: PaybackError.invalidPayment) { _ = try await store.setPayback(from: cash.id, to: "out", amount: 1) }
        await #expect(throws: PaybackError.invalidPayment) { _ = try await store.setPayback(from: "in", to: receipt.id, amount: 1) }
        var foreign = payment("foreign", "-120.00")
        // Currency is immutable on ledger values, just as on a bank payment; use a separate fixture.
        foreign = LedgerPayment(id: "foreign", account: foreign.account, source: "bank", externalId: "fictional-foreign",
            bookingDate: foreign.bookingDate, amount: foreign.amount, currency: "USD", text: foreign.text,
            category: "other", categorySource: .manual, extraCategories: [], sequence: 0)
        let (_, foreignStore) = try await setup([foreign, payment("in", "60.00")])
        #expect(try await foreignStore.paybackState(for: "foreign") == nil)
        try await clean(phone)
    }

    @Test func widgetAndMonthlyReviewReadTheEngineNumbers() async throws {
        let (phone, store) = try await setup([payment("out", "-120.00", category: "groceries"), payment("in", "60.00")])
        _ = try await store.setPayback(from: "in", to: "out", amount: 60)
        let dashboard = try #require(store.dashboard)
        let widget = try #require(WidgetSnapshot(dashboard: dashboard))
        #expect(widget.expense == 60 && widget.dayExpenseRunning.last == 60)
        #expect(widget.categories.first { $0.name == "Groceries" }?.total == 60)
        var preferences = MessagePreferences()
        preferences.enabled = true
        preferences.importReminder = false
        var history = MessageHistory()
        history.accountImports["fictional-paybacks"] = try #require(ReceiptDay.date("2026-11-01"))
        let plan = MessagePlan.requests(preferences: preferences, history: history, context: MessageContext(storeOpen: true, language: .english),
            dashboard: dashboard, accountsByMonth: ["2026-10": ["fictional-paybacks"]],
            now: try #require(ReceiptDay.date("2026-11-02")), calendar: ReceiptDay.calendar)
        #expect(plan.count == 1 && plan[0].body == "October: 60 € spent, 0 € in. Most on Groceries: 60 €.")
        try await clean(phone)
    }

    @Test func sampleTripIsLinkedAndNextDayAndIgnoredAlwaysEmpty() async throws {
        let world = try await TourWorld.make(in: PhoneTest.storage().root, now: #require(ReceiptDay.date("2026-11-02")))
        let dashboard = try #require(world.dashboard.dashboard)
        let trip = try #require(dashboard.transactions.first { $0.place == TourData.paybackTripName })
        let payer = try #require(dashboard.transactions.first { $0.place == TourData.paybackPersonName })
        #expect(trip.amount == -128 && trip.countedAmount == -64 && payer.countedAmount == 0)
        let tripDate = try #require(ReceiptDay.date(trip.date)), payerDate = try #require(ReceiptDay.date(payer.date))
        #expect(ReceiptDay.calendar.dateComponents([.day], from: tripDate, to: payerDate).day == 1)
        #expect(dashboard.paybacksIgnored == nil)
    }
}

extension PhoneLedger {
    func paybackTestRevision() -> UInt64 { batchObserver().value }
}

extension PaybackTests {
    @Test func aDormantLinkReservesBothEndsAndRemainsVisibleForUnlinking() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["other"])
        let expense = ImportAttempt(file: PhoneTest.vrBank([("02.10.2026", "Fictional Classes", "Course", -10000)],
                                                           name: "expense.csv"))
        let payer = ImportAttempt(file: PhoneTest.vrBank([("03.10.2026", "Fictional Friend", "Reimbursement", 7000)],
                                                         name: "payer.csv"))
        let rows = try await phone.importFiles(attempts: [expense, payer])
        let out = try #require(rows[0].newIDs.first), incoming = try #require(rows[1].newIDs.first)
        _ = try await phone.setPayback(from: incoming, to: out, amount: 40)
        #expect(try await phone.dashboard().total.expense == 60)
        #expect(try await phone.dashboard().total.income == 30)
        try await phone.setImportLeftOut(expense.id, to: true)
        #expect(try await phone.paybackState(for: incoming)?.rest == 30)
        #expect(try await phone.dashboard().total.income == 70)
        #expect(try await phone.transactionDetail(id: incoming).paysBack?.first?.dormant == true)
        try await phone.setImportLeftOut(expense.id, to: false)
        try await phone.setImportLeftOut(payer.id, to: true)
        #expect(try await phone.paybackState(for: out)?.rest == 60)
        #expect(try await phone.dashboard().total.expense == 100)
        #expect(try await phone.transactionDetail(id: out).paidBackBy?.first?.payment == incoming)
        try await phone.setImportLeftOut(payer.id, to: false)
        #expect(try await phone.dashboard().total.expense == 60)
        #expect(try await phone.dashboard().total.income == 30)
    }
}
