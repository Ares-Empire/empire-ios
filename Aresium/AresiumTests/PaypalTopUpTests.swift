import Foundation
import Testing
@testable import Aresium

/// Brief 435: a shop paid through PayPal, with both the bank's file and PayPal's imported. The PayPal purchase is the
/// counted expense; the bank's line that moved the money into PayPal is an own transfer, and on the shop's page under
/// "Not counted" it says what it is. Made-up shops, amounts and files only; the engine's own reading and rules
/// (`paypalTopUps`, aresium's PayPal rule).
@MainActor
@Suite(.serialized)
struct PaypalTopUpTests {
    @Test func leavingOutPaypalUpdatesTheDetailAndCategoryEditor() async throws {
        let store = try await store()
        let phone = try #require(store.phone)
        let topUp = try #require(store.dashboard?.transactions.first { $0.paypalTopUp == true })
        let paypal = try #require(try await phone.export().imports.first { $0.fileName == Self.paypalFile.name })
        try await phone.setImportLeftOut(paypal.id, to: true)

        let dashboard = try #require(store.dashboard)
        #expect(dashboard.categoryChangedPaymentIds?.contains(topUp.id) == true)
        let row = try #require(dashboard.transactions.first { $0.id == topUp.id })
        let detail = store.transactionDetailStore(for: row)
        await detail.load()
        #expect(detail.detail?.categorized == false)
        detail.beginRecategorisation(mode: .add)
        #expect(detail.mode == .add && detail.currentCategory == CategoryName.uncategorised)
        detail.select("Groceries")
        await detail.save()
        #expect(detail.saveError == nil && detail.detail?.category == "Groceries")
        #expect(try await phone.transactionDetail(id: topUp.id).category == "Groceries")
    }

    @Test func batchAddPromotesAnEffectivelyUncategorisedPaypalDebit() async throws {
        let store = try await store()
        let phone = try #require(store.phone)
        let topUp = try #require(store.dashboard?.transactions.first { $0.paypalTopUp == true })
        let paypal = try #require(try await phone.export().imports.first { $0.fileName == Self.paypalFile.name })
        try await phone.setImportLeftOut(paypal.id, to: true)
        let row = try #require(store.dashboard?.transactions.first { $0.id == topUp.id })
        #expect(row.categoryName == CategoryName.uncategorised)
        #expect(try await phone.ledger.countedPayment(row.id)?.category == CategoryCatalog.ownTransfers)

        let request = try store.prepareAddCategories(ids: [row.id], names: ["Groceries"],
                                                     currentCategory: CategoryName.uncategorised)
        #expect(request.question == nil)
        _ = try await request.save()
        let saved = try #require(try await phone.ledger.countedPayment(row.id))
        #expect(saved.category == "groceries" && saved.extraCategories.isEmpty)
        #expect(store.dashboard?.transactions.first { $0.id == row.id }?.categoryName == "Groceries")
    }

    @Test(arguments: [RecategorisationMode.switchCategory, .add])
    func categorySaveRefusesTheRevisionThatChangedWhileEditing(mode: RecategorisationMode) async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["selling-things", "groceries"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("02.10.2026", "Fictional books", "Order", -1234)])])
        let store = DashboardStore(phone: phone)
        await store.reload()
        let row = try #require(store.dashboard?.transactions.first)
        let editor = store.transactionDetailStore(for: row)
        await editor.load()
        editor.beginRecategorisation(mode: mode)
        try #require(editor.otherSideChoices.contains { $0.name == "Selling things" })
        editor.pickFromOtherSide("Selling things")
        #expect(editor.canSave)
        let shownCategory = editor.currentCategory

        _ = try await phone.switchCategory(id: row.id, to: "Groceries")
        await editor.refresh()
        #expect(editor.currentCategory == shownCategory)
        let observer = await phone.ledger.batchObserver()
        let revision = observer.token
        let before = try await phone.export()
        await editor.save()
        #expect(editor.saveError == BatchChangeError.changed.errorDescription)
        #expect(editor.showsRecategorisation && observer.token == revision)
        #expect(try await phone.export() == before)
        #expect(try await phone.categories().hasOtherSide("selling-things") == false)

        await editor.retrySave()
        #expect(editor.currentCategory == "Groceries" && editor.target == nil && editor.extras.isEmpty)
    }

    // MARK: the shop's page

    /// Three months of a made-up streaming subscription paid through PayPal, each topped up from the giro account, and
    /// money PayPal sent back to the giro account.
    private static let paypalFile = ImportFile(name: "fictional-paypal.csv", data: Data("""
    Datum,Name,Typ,Währung,Brutto,Netto,Transaktionscode,Auswirkung auf Guthaben
    01.08.2026,Fiktiv Stream,Allgemeine Zahlung,EUR,"-9,99","-9,99",FICTIONAL-SUB-8,Debit
    01.08.2026,Fiktiv Stream,Bankgutschrift auf PayPal-Konto,EUR,"9,99","9,99",FICTIONAL-FUND-8,Credit
    01.09.2026,Fiktiv Stream,Allgemeine Zahlung,EUR,"-9,99","-9,99",FICTIONAL-SUB-9,Debit
    01.09.2026,Fiktiv Stream,Bankgutschrift auf PayPal-Konto,EUR,"9,99","9,99",FICTIONAL-FUND-9,Credit
    01.10.2026,Fiktiv Stream,Allgemeine Zahlung,EUR,"-9,99","-9,99",FICTIONAL-SUB-10,Debit
    01.10.2026,Fiktiv Stream,Bankgutschrift auf PayPal-Konto,EUR,"9,99","9,99",FICTIONAL-FUND-10,Credit
    """.utf8))

    private static let bankFile = PhoneTest.vrBank([
        ("02.08.2026", "PayPal Europe S.a.r.l. et Cie S.C.A", "PP.1001.PP . Ihr Einkauf bei Fiktiv Stream", -999),
        ("02.09.2026", "PayPal Europe S.a.r.l. et Cie S.C.A", "PP.1002.PP . Ihr Einkauf bei Fiktiv Stream", -999),
        ("02.10.2026", "PayPal Europe S.a.r.l. et Cie S.C.A", "PP.1003.PP . Ihr Einkauf bei Fiktiv Stream", -999),
        ("03.10.2026", "PayPal Europe S.a.r.l. et Cie S.C.A", "PayPal Auszahlung", 2_500),
        ("06.10.2026", "REWE Markt GmbH", "REWE", -1_240),
    ])

    private func store() async throws -> DashboardStore {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries"])
        _ = try await phone.importFiles([Self.paypalFile, Self.bankFile])
        let store = DashboardStore(phone: phone)
        await store.reload()
        return store
    }

    @Test func theShopsPageCountsThePurchaseAndSaysWhatItsTopUpsAre() async throws {
        let store = try await store()
        let dashboard = try #require(store.dashboard)
        let purchase = try #require(dashboard.transactions.first { $0.date == "2026-10-01" && $0.amount == -9.99 })
        let key = try #require(purchase.nameKey)
        let page = try #require(store.namePage(key))
        // The subscription counts once a month, as an expense: PayPal's rows.
        #expect(page.count == 3 && page.moneyOut == 29.97 && page.moneyIn == 0)
        #expect(page.months.map(\.month.key) == ["2026-08", "2026-09", "2026-10"])
        // Its top-ups stand under Not counted, newest first, and say what they are.
        #expect(page.notCounted.map(\.transaction.date) == ["2026-10-02", "2026-09-02", "2026-08-02"])
        #expect(page.notCounted.allSatisfy { $0.transaction.paypalTopUp == true })
        #expect(page.notCounted.allSatisfy { $0.line(language: .english) == "PayPal top-up · the purchase counts" })
        #expect(page.notCounted.allSatisfy { $0.line(language: .german) == "PayPal-Aufladung · der Einkauf zählt" })
        #expect(page.notCounted[0].day(language: .english) == "2 Oct 2026", "the day stays as it was")
        // PayPal's own funding rows never reach the page: the dashboard leaves them out.
        #expect(!dashboard.transactions.contains { $0.amount == 9.99 })
    }

    /// Money back from PayPal, the funding rows' bank side the other way, and every other payment keep their line.
    @Test func everyOtherRowKeepsItsLine() async throws {
        let store = try await store()
        let dashboard = try #require(store.dashboard)
        let payout = try #require(dashboard.transactions.first { $0.amount == 25 })
        #expect(payout.categoryName == "Own transfers" && payout.paypalTopUp == nil && payout.accountName == "VR Bank")
        let key = try #require(payout.nameKey)
        let group = try #require(store.nameGroup(key))
        let row = try #require(store.namePage(key)?.notCounted.first { $0.id == payout.id })
        #expect(group.notCounted.contains { $0.id == payout.id })
        #expect(row.line(language: .english) == "Own transfers · " + (payout.accountName ?? ""))
        // The category's name is the dashboard's own (built in the app's language), as before brief 435.
        #expect(row.line(language: .german)
                == CategoryName.shown(row.category.name, language: .german) + " · " + (payout.accountName ?? ""))
        #expect(dashboard.transactions.filter { $0.paypalTopUp == true }.count == 3)
        #expect(dashboard.transactions.first { $0.amount == -12.40 }?.paypalTopUp == nil)
        // A month's Not counted rows are the categories' sums, as before.
        #expect(store.notCounted(month: "2026-10").map(\.meaning) == [.between])
        #expect(store.notCounted(month: "2026-10").first?.caption(language: .english) == "Between your accounts")
    }

    /// A top-up moved out of Own transfers by hand counts where it went and leaves Not counted; moved back it says
    /// again what it is.
    @Test func aTopUpMovedByHandFollowsItsCategory() async throws {
        let store = try await store()
        let phone = try #require(store.phone)
        let topUp = try #require(store.dashboard?.transactions.first { $0.date == "2026-10-02" && $0.amount == -9.99 })
        let key = try #require(topUp.nameKey)
        _ = try await phone.switchCategory(id: topUp.id, to: "Groceries")
        await store.reload()
        #expect(store.namePage(key)?.notCounted.count == 2)
        _ = try await phone.switchCategory(id: topUp.id, to: "Own transfers")
        await store.reload()
        let back = try #require(store.namePage(key)?.notCounted.first { $0.id == topUp.id })
        #expect(back.line(language: .english) == "PayPal top-up · the purchase counts")
    }
}
