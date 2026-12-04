import Foundation
import Testing
@testable import Aresium

@MainActor
@Suite(.serialized)
struct CategoryRestoreTests {
    enum Route: CaseIterable { case one, selection, sorting }

    @Test(arguments: Route.allCases)
    func categoryWindowsWriteFilesThatRestore(route: Route) async throws {
        let seed = try await PhoneCountingTests.backend()
        let catalog = try #require(seed.catalog)
        for category in catalog.defaults where category.id != CategoryCatalog.savings {
            try await seed.choose(category.id, sorting: false)
        }
        _ = try await seed.addCustom(named: "Fictional category", side: .spend)
        let imported = try await seed.importFiles([PhoneTest.vrBank([
            ("06.10.2026", "Fiktivmoos", "Order", -1400),
            ("07.10.2026", "Nebelzirkel", "Order", -1900),
            ("08.10.2026", "Karminsegel", "Transfer", 8300)
        ])])
        let bankIDs = Set(try #require(imported.first?.newIDs))
        try #require(bankIDs.count == 3)
        _ = try await seed.saveReceipt(ReceiptDraft(date: "2026-10-07", shop: "Nebelzirkel",
            total: 19, currency: "EUR", method: .card, category: nil, categorySource: .none, rows: [], from: "text"))
        _ = try await seed.saveReceipt(ReceiptDraft(date: "2026-10-08", shop: "Wolkenlot",
            total: 22, currency: "EUR", method: .card, category: nil, categorySource: .none, rows: [], from: "text"))
        _ = try await seed.addCashEntry(CashEntryDraft(direction: .out, amount: 8, date: "2026-10-09",
                                                     what: "Zapfenmarkt", category: nil))
        _ = try await seed.addCashEntry(CashEntryDraft(direction: .in, amount: 55, date: "2026-10-05",
                                                     what: "Mohnkiste", category: nil))
        let original = try await seed.export()
        try #require(original.receipts.count == 4 && original.receipts.filter { $0.paymentID != nil }.count == 1)
        let sample = DashboardStore(phone: seed)
        await sample.reload()
        for side in CategorySide.allCases {
            let rows = try #require(sample.dashboard).transactions.filter {
                CategorySide(amount: $0.amount) == side && (route != .one || bankIDs.contains($0.id))
            }
            try #require(rows.count == (route == .one ? (side == .spend ? 2 : 1) : (side == .spend ? 4 : 2)))
            let ids = Set(rows.map(\.id))
            let choices = try await names(route: route, rows: rows, ids: ids, side: side, store: sample)
            try #require(choices.contains("Own transfers") && choices.contains("Savings & investing"))
            for name in choices {
                let source = try await PhoneCountingTests.backend(engine: seed.engine)
                try await source.restore(original.encoded())
                let store = DashboardStore(phone: source)
                await store.reload()
                let currentRows = try #require(store.dashboard).transactions.filter { ids.contains($0.id) }
                try #require(currentRows.count == rows.count)
                switch route {
                case .one:
                    for row in currentRows {
                        let window = store.transactionDetailStore(for: row)
                        await window.load()
                        window.beginRecategorisation()
                        pick(name, in: window)
                        await window.save()
                        if window.followUp != nil { await window.answerFollowUp(.onlySelected) }
                        #expect(window.saveError == nil && window.detail?.category == name)
                    }
                case .selection:
                    let window = selection(ids: ids, side: side, store: store)
                    pick(name, in: window)
                    await window.save()
                    window.answer(.onlySelected)
                    #expect(window.saveError == nil)
                case .sorting:
                    let flow = QuickSortFlow(store: store, groups: store.quickSortGroups.filter { $0.side == side })
                    await flow.prepare()
                    var sorted = Set<String>()
                    while let card = flow.card {
                        let position = flow.position
                        if card.choices.contains(where: { $0.name == name }) { await card.sort(name) }
                        else { await card.sortFromOtherSide(name) }
                        try #require(card.saveError == nil && flow.position > position)
                        sorted.formUnion(card.ids)
                    }
                    #expect(sorted == ids)
                }
                let list = try await source.categories()
                let id = try #require(list.id(named: name))
                let file = try await source.export()
                let categorised = file.payments.filter { $0.category == id }.map(\.id)
                    + file.receipts.filter { $0.category == id }.map(\.id)
                #expect(ids.isSubset(of: categorised), "\(route) · \(side) · \(name)")
                try await roundTrip(file, engine: seed.engine, context: "\(route) · \(side) · \(name)")
            }
        }
        if route == .one { try await checkReceiptMenus(seed) }
    }

    @Test func aReceiptWithItsShopsLearnedTransferRestores() async throws {
        let phone = try await PhoneCountingTests.backend()
        let shop = "Fictional Glass Studio"
        _ = try await phone.importFiles([PhoneTest.vrBank([("06.10.2026", shop, "Order", -1400)])])
        let payment = try #require(try await phone.ledger.payments().first)
        _ = try await phone.switchCategory(id: payment.id, to: "Own transfers")
        let learned = try await phone.learnedCategory(forShop: shop)
        try #require(learned == CategoryCatalog.ownTransfers)
        _ = try await phone.saveReceipt(ReceiptDraft(date: "2026-10-18", shop: shop, total: 8, currency: "EUR",
            method: .card, category: learned, categorySource: .learned, rows: [], from: "text"))
        try await roundTrip(try await phone.export(), engine: phone.engine, context: "learned transfer")
    }

    private func selection(ids: Set<String>, side: CategorySide, store: DashboardStore) -> SelectionCategoryChange {
        let route = DashboardRoute(category: CategoryName.uncategorised, side: side == .spend ? .expenses : .income,
                                   month: "2026-10")
        return SelectionCategoryChange(ids: ids, route: route, store: store) { _ in }
    }

    private func names(route: Route, rows: [Transaction], ids: Set<String>, side: CategorySide,
                       store: DashboardStore) async throws -> [String] {
        let window: any CategoryWindow
        switch route {
        case .one:
            let detail = store.transactionDetailStore(for: try #require(rows.first))
            await detail.load()
            window = detail
        case .selection:
            window = selection(ids: ids, side: side, store: store)
        case .sorting:
            let flow = QuickSortFlow(store: store, groups: store.quickSortGroups.filter { $0.side == side })
            await flow.prepare()
            window = try #require(flow.card)
        }
        return (window.choices + window.otherSideChoices).map(\.name)
    }

    private func pick(_ name: String, in window: any CategoryWindow) {
        if window.choices.contains(where: { $0.name == name }) { window.select(name) }
        else { window.pickFromOtherSide(name) }
    }

    private func checkReceiptMenus(_ phone: PhoneBackend) async throws {
        for receipt in try await phone.receipts() {
            let page = ReceiptPageModel(id: receipt.id, phone: phone) {}
            await page.load()
            if let payment = page.payment {
                // This window changes the receipt itself. The bank line also has its own Switch, tested above.
                _ = try await phone.switchCategory(id: payment.id, to: "Groceries")
                await page.beginEdit()
                guard case let .checking(check) = page.editing?.phase else {
                    Issue.record("The joined receipt's Edit did not open")
                    continue
                }
                for choice in check.choices {
                    await page.beginEdit()
                    guard case let .checking(edit) = page.editing?.phase else {
                        Issue.record("The joined receipt's Edit did not reopen")
                        break
                    }
                    edit.category = choice.id
                    await page.saveEdit(edit)
                    #expect(edit.problem == nil && page.receipt?.category == choice.id)
                    try await roundTrip(try await phone.export(), engine: phone.engine, context: "joined · \(choice.name)")
                }
            } else {
                for choice in page.choices {
                    await page.setCategory(choice.id)
                    #expect(page.problem == nil && page.receipt?.category == choice.id)
                    try await roundTrip(try await phone.export(), engine: phone.engine, context: "\(receipt.kind) · \(choice.name)")
                }
            }
        }
    }

    private func roundTrip(_ file: LedgerExport, engine: AresiumEngine, context: String) async throws {
        let restored = try await PhoneCountingTests.backend(engine: engine)
        let encoded = try file.encoded()
        do {
            try await restored.restore(encoded)
        } catch {
            Issue.record("\(context) · \(error)")
            return
        }
        var after = try await restored.export()
        after.exported = file.exported
        #expect(after == (try LedgerExport.decode(encoded)), "\(context)")
    }
}
