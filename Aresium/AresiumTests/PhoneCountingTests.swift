import Foundation
import SwiftData
import Testing
@testable import Aresium

/// Counting paths use the real bank readers, sorting and dashboard over an isolated in-memory store.
@MainActor
struct PhoneCountingTests {
    private let iban = "DE02120300000000202051" // Made-up test account.

    static func backend(chosen: [String] = [], engine: AresiumEngine? = nil,
                        defaults: UserDefaults? = nil, version: String = "counting-test") async throws -> PhoneBackend {
        let schema = Schema(versionedSchema: LedgerSchemaCurrent.self)
        let ledger = try await Task.detached {
            let container = try ModelContainer(for: schema,
                configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
            return PhoneLedger(modelContainer: container)
        }.value
        let resolvedEngine: AresiumEngine
        if let engine { resolvedEngine = engine }
        else { resolvedEngine = try await AresiumEngine.bundledForPhone() }
        let phone = PhoneBackend(ledger: ledger, engine: resolvedEngine,
                                 defaults: defaults ?? PhoneTest.defaults(), engineVersion: { version })
        phone.today = { "2026-10-30" }
        try await phone.load()
        for id in chosen { try await phone.choose(id) }
        return phone
    }

    private func totals(_ phone: PhoneBackend, spending: Double, income: Double = 0, waiting: Int = 0) async throws {
        let dashboard = try await phone.dashboard()
        #expect(abs(dashboard.total.expense - spending) < 0.000001)
        #expect(abs(dashboard.total.income - income) < 0.000001)
        #expect(phone.summary.unsorted == waiting)
        #expect(dashboard.transactions.filter { $0.categoryName == CategoryName.uncategorised }.count == waiting)
    }

    @Test func theSameFileTwice() async throws {
        let phone = try await Self.backend(chosen: ["groceries", "salary"])
        let file = PhoneTest.vrBank([("01.10.2026", "REWE", "REWE", -2000),
                                     ("02.10.2026", "Fictional Works", "Gehalt", 100000)])
        _ = try await phone.importFiles([file])
        let again = try await phone.importFiles([file])
        #expect(again.first?.added == 0 && again.first?.already == 2 && phone.summary.payments == 2)
        try await totals(phone, spending: 20, income: 1000)
    }

    @Test func overlappingBankMonths() async throws {
        let phone = try await Self.backend(chosen: ["groceries", "salary"])
        let overlap = ("01.10.2026", "REWE", "REWE", -2000)
        let first = PhoneTest.vrBank([("30.09.2026", "REWE", "REWE", -1000), overlap], name: "sep-oct.csv")
        let second = PhoneTest.vrBank([overlap, ("02.10.2026", "Fictional Works", "Gehalt", 100000)], name: "oct.csv")
        _ = try await phone.importFiles([first])
        let result = try await phone.importFiles([second])
        #expect(result.first?.added == 1 && result.first?.already == 1 && phone.summary.payments == 3)
        try await totals(phone, spending: 30, income: 1000)
    }

    @Test(arguments: [true, false])
    func csvAndCamtOfTheSameAccountCountOnce(camtFirst: Bool) async throws {
        let phone = try await Self.backend(chosen: ["groceries", "salary"])
        let file = bankWithIBAN([("01.10.2026", "REWE", "REWE", -2000),
                                 ("02.10.2026", "Fictional Works", "Gehalt", 100000)], iban: iban)
        let xml = camt(iban: iban, entries: """
        <Ntry><Amt Ccy="EUR">20.00</Amt><CdtDbtInd>DBIT</CdtDbtInd>
        <BookgDt><Dt>2026-10-01</Dt></BookgDt><ValDt><Dt>2026-10-01</Dt></ValDt>
        <NtryDtls><TxDtls><RltdPties><Cdtr><Nm>REWE</Nm></Cdtr></RltdPties>
        <RmtInf><Ustrd>REWE</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>
        <Ntry><Amt Ccy="EUR">1000.00</Amt><CdtDbtInd>CRDT</CdtDbtInd>
        <BookgDt><Dt>2026-10-02</Dt></BookgDt><ValDt><Dt>2026-10-02</Dt></ValDt>
        <NtryDtls><TxDtls><RltdPties><Dbtr><Nm>Fictional Works</Nm></Dbtr></RltdPties>
        <RmtInf><Ustrd>Gehalt</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>
        """)
        let csvIDs = try await phone.engine.readBankFile(file.data, layouts: []).transactions.map(\.externalId)
        let camtIDs = try await phone.engine.readBankFile(xml.data, layouts: []).transactions.map(\.externalId)
        #expect(Set(csvIDs).isDisjoint(with: camtIDs))
        let results = try await phone.importFiles(camtFirst ? [xml, file] : [file, xml])
        #expect(results.count == 2 && results.allSatisfy { $0.error == nil })
        #expect(results.first?.added == 2 && results.first?.already == 0)
        #expect(results.last?.added == 0 && results.last?.already == 2 && results.last?.newIDs.isEmpty == true)
        #expect(results.last?.sorted == 0 && results.last?.waiting == 0)
        #expect(phone.summary.accounts == 1 && phone.summary.payments == 2)
        try await totals(phone, spending: 20, income: 1000)
    }

    @Test(arguments: [true, false])
    func csvAndMt940OfTheSameAccountCountOnce(mt940First: Bool) async throws {
        let phone = try await Self.backend(chosen: ["groceries", "salary"])
        let csv = bankWithIBAN([("01.10.2026", "REWE", "REWE", -2000),
                                ("02.10.2026", "Fictional Works", "Gehalt", 100000)], iban: iban)
        let mt940 = ImportFile(name: "fictional-bank.sta", data: Data("""
        :20:FICTIONAL
        :25:\(iban)
        :28C:1/1
        :60F:C260930EUR0,00
        :61:2610011001D20,00NTRFNONREF
        :86:105?00Kartenzahlung?20REWE?32REWE
        :61:2610021002C1000,00NTRFNONREF
        :86:105?00Gutschrift?20Gehalt?32Fictional Works
        :62F:C261002EUR980,00
        -
        """.utf8))
        let results = try await phone.importFiles(mt940First ? [mt940, csv] : [csv, mt940])
        #expect(results.count == 2 && results.allSatisfy { $0.error == nil })
        #expect(results.first?.added == 2 && results.first?.already == 0)
        #expect(results.last?.added == 0 && results.last?.already == 2)
        #expect(phone.summary.accounts == 1 && phone.summary.payments == 2)
        try await totals(phone, spending: 20, income: 1000)
    }

    @Test(arguments: [1, 2, 3])
    func sameDayAndAmountMatchOneToOne(incomingCount: Int) async throws {
        let phone = try await Self.backend(chosen: ["groceries"])
        let csv = bankWithIBAN([("01.10.2026", "REWE North", "First purchase", -2000),
                                ("01.10.2026", "REWE South", "Second purchase", -2000)], iban: iban)
        _ = try await phone.importFiles([csv])
        let storedIDs = Set(try await phone.ledger.payments().map(\.id))
        let xml = camt(iban: iban, entries: (1...incomingCount).map {
            camtEntry(day: "2026-10-01", amount: "20.00", name: $0 == 1 ? "REWE North" : $0 == 2 ? "REWE South" : "REWE West", text: $0 == 1 ? "First purchase at the shop" : $0 == 2 ? "Second purchase at the shop" : "Purchase 3 in another format")
        }.joined())
        let result = try #require(try await phone.importFiles([xml]).first)
        #expect(result.error == nil && result.already == min(2, incomingCount))
        #expect(result.added == max(0, incomingCount - 2))
        let payments = try await phone.ledger.payments()
        #expect(payments.count == max(2, incomingCount))
        #expect(storedIDs.isSubset(of: Set(payments.map(\.id))))
        if incomingCount == 3 {
            #expect(payments.last?.text == "Purchase 3 in another format")
        }
        try await totals(phone, spending: Double(max(2, incomingCount) * 20))
    }

    @Test func csvWithMoreDaysOnlyMatchesTheSharedDays() async throws {
        let phone = try await Self.backend(chosen: ["groceries"])
        let xml = camt(iban: iban, entries: camtEntry(day: "2026-10-02", amount: "20.00", text: "Shared purchase"))
        _ = try await phone.importFiles([xml])
        let csv = bankWithIBAN([("01.10.2026", "REWE", "Before", -2000),
                                ("02.10.2026", "REWE", "Shared", -2000),
                                ("03.10.2026", "REWE", "After", -2000)], iban: iban)
        let result = try #require(try await phone.importFiles([csv]).first)
        #expect(result.error == nil && result.added == 2 && result.already == 1)
        #expect(phone.summary.payments == 3)
        try await totals(phone, spending: 60)
        let again = try #require(try await phone.importFiles([csv]).first)
        #expect(again.error == nil && again.added == 0 && again.already == 3)
        try await totals(phone, spending: 60)
    }

    @Test func sameDayAndAmountNeverMatchAcrossAccounts() async throws {
        let phone = try await Self.backend(chosen: ["groceries"])
        let csv = bankWithIBAN([("01.10.2026", "REWE", "REWE", -2000)], iban: iban)
        let xml = camt(iban: "DE61120300000000202052", entries: camtEntry(day: "2026-10-01", amount: "20.00"))
        let results = try await phone.importFiles([csv, xml])
        #expect(results.count == 2 && results.allSatisfy { $0.error == nil && $0.added == 1 && $0.already == 0 })
        #expect(phone.summary.accounts == 2 && phone.summary.payments == 2)
        try await totals(phone, spending: 40)
    }

    @Test(arguments: [true, false])
    func keyMatchesCannotAlsoAnswerANewRow(keyMatchFirst: Bool) async throws {
        let phone = try await Self.backend(chosen: ["groceries"])
        let existing = ("01.10.2026", "REWE", "Existing purchase", -2000)
        let new = ("01.10.2026", "REWE", "New purchase", -2000)
        _ = try await phone.importFiles([bankWithIBAN([existing], iban: iban)])
        let overlap = bankWithIBAN(keyMatchFirst ? [existing, new] : [new, existing], iban: iban)
        let result = try #require(try await phone.importFiles([overlap]).first)
        #expect(result.error == nil && result.added == 1 && result.already == 1)
        #expect(phone.summary.payments == 2)
        try await totals(phone, spending: 40)
    }

    @Test func differentCentsCurrenciesAndSignsAreNew() async throws {
        let phone = try await Self.backend(chosen: ["groceries"])
        let csv = bankWithIBAN([("01.10.2026", "REWE", "Weekly groceries", -2000)], iban: iban)
        _ = try await phone.importFiles([csv])
        let entries = camtEntry(day: "2026-10-01", amount: "20.01")
            + camtEntry(day: "2026-10-01", amount: "20.00", currency: "GBP")
            + camtEntry(day: "2026-10-01", amount: "20.00", direction: "CRDT")
            + camtEntry(day: "2026-10-01", amount: "20.00", text: "Weekly groceries")
        let result = try #require(try await phone.importFiles([camt(iban: iban, entries: entries)]).first)
        #expect(result.error == nil && result.added == 3 && result.already == 1)
        let payments = try await phone.ledger.payments()
        #expect(payments.count == 4)
        #expect(payments.filter { $0.amountValue == -20 && $0.currency == "EUR" }.count == 1)
        #expect(payments.contains { $0.amountValue == -20.01 && $0.currency == "EUR" })
        #expect(payments.contains { $0.amountValue == -20 && $0.currency == "GBP" })
        #expect(payments.contains { $0.amountValue == 20 && $0.currency == "EUR" })
    }

    @Test func overlappingPaypalExports() async throws {
        let phone = try await Self.backend(chosen: ["groceries"])
        let file = paypal()
        _ = try await phone.importFiles([file])
        let overlap = paypal(extra: "03.10.2026,REWE,Allgemeine Zahlung,EUR,\"-20,00\",\"-20,00\",FICTIONAL-SECOND,Debit")
        let result = try await phone.importFiles([overlap])
        #expect(result.first?.added == 1 && result.first?.already == 2)
        try await totals(phone, spending: 127.69, waiting: 1)
    }

    @Test(arguments: [true, false])
    func paypalAndBankInEitherOrder(paypalFirst: Bool) async throws {
        let phone = try await Self.backend(chosen: ["groceries"])
        let bank = paypalBank()
        for file in paypalFirst ? [paypal(), bank] : [bank, paypal()] {
            _ = try await phone.importFiles([file])
        }
        #expect(try await phone.ledger.payments().filter { $0.categorySource == .structural }.count == 2)
        try await totals(phone, spending: 107.69, waiting: 1)
    }

    @Test func aLaterPayPalFileCountsALinkedPurchaseOnce() async throws {
        let phone = try await Self.backend(chosen: ["groceries"])
        _ = try await phone.importFiles([PhoneTest.vrBank([
            ("02.10.2026", "PayPal Europe S.a.r.l. et Cie S.C.A", "Ihr Einkauf bei Fictional Pizzeria", -5000),
            ("03.10.2026", "Fictional Friend", "Half", 2500)
        ])])
        let payments = try await phone.ledger.payments()
        let bank = try #require(payments.first { $0.amountValue == -50 })
        let payer = try #require(payments.first { $0.amountValue == 25 })
        _ = try await phone.setPayback(from: payer.id, to: bank.id, amount: 25)
        #expect(try await phone.dashboard().total.expense == 25)

        _ = try await phone.importFiles([paypal(amount: "50,00")])
        let moved = try await phone.payment(bank.id)
        #expect(moved?.category == CategoryCatalog.ownTransfers && moved?.categorySource == .structural)
        #expect(try await phone.payment(payer.id)?.paysBack == nil)
        let total = try await phone.dashboard().total
        #expect(total.expense == 50 && total.income == 25)
    }

    @Test func switchAndFollowUpNeverMoveStructuralTransfers() async throws {
        let phone = try await Self.backend(chosen: ["hobbies", "groceries"])
        _ = try await phone.importFiles([paypal(), paypalBank(), PhoneTest.vrBank([
            ("10.10.2026", "Fictional Pizzeria", "Dinner", -1000),
        ])])
        let payments = try await phone.ledger.payments()
        let purchase = try #require(payments.first { $0.source == "paypal" && $0.amountValue < 0 })
        let transfers = payments.filter { $0.categorySource == .structural }
        let result = try await phone.switchCategory(id: purchase.id, to: "Hobbies")
        let followUp = try #require(result.followUp)
        #expect(followUp.count == 1) // The ordinary second purchase only, neither funding leg.
        try await followUp.apply()
        try await totals(phone, spending: 117.69)
        // Also protect against a stale follow-up captured before these rows became structural.
        try await phone.ledger.move(transfers.map(\.id), to: "hobbies", source: .learned)
        for transfer in transfers {
            #expect(try await phone.ledger.payment(transfer.id)?.category == "own-transfers")
        }
        try await totals(phone, spending: 117.69)
        // Explicit Switch on one transfer remains available.
        let direct = try await phone.switchCategory(id: transfers[0].id, to: "Groceries")
        #expect(direct.detail.category == "Groceries" && direct.detail.categorySource == "single")
        #expect(direct.followUp != nil, "Ask before changing the shop rule taught by the earlier switch")
    }

    @Test func paypalTripleAloneStillCountsOnceAfterSwitch() async throws {
        let phone = try await Self.backend(chosen: ["hobbies"])
        _ = try await phone.importFiles([paypal(), paypalBank()])
        let purchase = try #require(try await phone.ledger.payments().first { $0.source == "paypal" && $0.amountValue < 0 })
        let result = try await phone.switchCategory(id: purchase.id, to: "Hobbies")
        #expect(result.followUp == nil)
        #expect(try await phone.ledger.payments().filter { $0.category == "own-transfers" && $0.categorySource == .structural }.count == 2)
        try await totals(phone, spending: 107.69)
    }

    @Test func extraCategoryCountsOnce() async throws {
        let phone = try await Self.backend(chosen: ["groceries", "hobbies"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "REWE", "REWE", -2000)])])
        let id = try #require(try await phone.ledger.payments().first?.id)
        _ = try await phone.saveTags(id: id, categories: ["Hobbies"], dropCurrent: false)
        try await totals(phone, spending: 20)
    }

    @Test(arguments: [true, false])
    func cardReceiptJoinedToBank(receiptFirst: Bool) async throws {
        let phone = try await Self.backend(chosen: ["groceries"])
        let bank = PhoneTest.vrBank([("02.10.2026", "Fictional Pizzeria", "Dinner", -2000)])
        if !receiptFirst { _ = try await phone.importFiles([bank]) }
        let saved = try await phone.saveReceipt(receipt(method: .card))
        if receiptFirst {
            #expect(saved == .waiting)
            try await totals(phone, spending: 20)
            _ = try await phone.importFiles([bank])
        }
        #expect(try await phone.receipts().first?.paymentID != nil)
        try await totals(phone, spending: 20)
    }

    @Test func cashReceiptCoveredByWithdrawal() async throws {
        let phone = try await Self.backend(chosen: ["groceries", "cash"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional ATM", "Bargeldauszahlung", -10000)])])
        #expect(try await phone.saveReceipt(receipt(method: .cash)) == .cash)
        try await totals(phone, spending: 100)
        let cash = try #require(try await phone.cash())
        #expect(cash.months["2026-10"]?.spent == 20)
    }

    @Test func handCashEntryCountsAtSpendingAndIncomeOnce() async throws {
        let phone = try await Self.backend(chosen: ["groceries", "parents-family"])
        let gift = try await phone.addCashEntry(CashEntryDraft(direction: .in, amount: 50, date: "2026-10-01",
            what: "Fictional gift", category: "parents-family", paidFrom: nil))
        _ = try await phone.addCashEntry(CashEntryDraft(direction: .out, amount: 20, date: "2026-10-02",
            what: "Fictional market", category: "groceries", paidFrom: gift.id))
        try await totals(phone, spending: 20, income: 50)
    }

    @Test func untickingMovesPaymentsWithoutCountingTwice() async throws {
        let phone = try await Self.backend(chosen: ["groceries", "household"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "REWE", "REWE", -2000)])])
        let picker = CategoryPickerModel(phone: phone) {}
        await picker.load()
        await picker.toggle("groceries")
        #expect(picker.untick?.count == 1)
        await picker.resolveUntick(moveTo: "household")
        #expect(await picker.flush())
        #expect(try await phone.ledger.payments().first?.category == "household")
        try await totals(phone, spending: 20)
    }

    @Test func transferBetweenTwoImportedOwnAccounts() async throws {
        let phone = try await Self.backend()
        let out = bankWithIBAN([("01.10.2026", "Fictional Savings", "Umbuchung", -50000)], iban: iban)
        let incoming = bankWithIBAN([("02.10.2026", "Fictional Current", "Umbuchung", 50000)], iban: "DE61120300000000202052")
        _ = try await phone.importFiles([out])
        _ = try await phone.importFiles([incoming])
        #expect(phone.summary.accounts == 2)
        #expect(try await phone.ledger.payments().allSatisfy { $0.categorySource == .structural })
        try await totals(phone, spending: 0)
    }

    private func receipt(method: ReceiptMethod) -> ReceiptDraft {
        ReceiptDraft(date: "2026-10-02", shop: "Fictional Pizzeria", total: 20, currency: "EUR", method: method,
                     category: "groceries", categorySource: .manual, rows: [], from: "text")
    }

    private func paypal(extra: String = "", amount: String = "107,69") -> ImportFile {
        ImportFile(name: "fictional-paypal.csv", data: Data("""
        Datum,Name,Typ,Währung,Brutto,Netto,Transaktionscode,Auswirkung auf Guthaben
        01.10.2026,Fictional Pizzeria,Allgemeine Zahlung,EUR,"-\(amount)","-\(amount)",FICTIONAL-PURCHASE,Debit
        01.10.2026,Fictional Pizzeria,Bankgutschrift auf PayPal-Konto,EUR,"\(amount)","\(amount)",FICTIONAL-FUNDING,Credit
        \(extra)
        """.utf8))
    }

    private func paypalBank() -> ImportFile {
        PhoneTest.vrBank([("02.10.2026", "PayPal Europe S.a.r.l. et Cie S.C.A", "Ihr Einkauf bei Fictional Pizzeria", -10769)])
    }

    private func bankWithIBAN(_ rows: [(String, String, String, Int)], iban: String) -> ImportFile {
        let file = PhoneTest.vrBank(rows)
        let lines = String(decoding: file.data, as: UTF8.self).split(separator: "\n").enumerated().map { index, line in
            index == 0 ? String(line) : iban + line
        }
        return ImportFile(name: "fictional-bank.csv", data: Data(lines.joined(separator: "\n").utf8))
    }

    private func camtEntry(day: String, amount: String, currency: String = "EUR", direction: String = "DBIT",
                           name: String = "REWE", text: String = "REWE") -> String {
        """
        <Ntry><Amt Ccy="\(currency)">\(amount)</Amt><CdtDbtInd>\(direction)</CdtDbtInd>
        <BookgDt><Dt>\(day)</Dt></BookgDt><ValDt><Dt>\(day)</Dt></ValDt>
        <NtryDtls><TxDtls><RltdPties><Cdtr><Nm>\(name)</Nm></Cdtr></RltdPties>
        <RmtInf><Ustrd>\(text)</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>
        """
    }

    private func camt(iban: String, entries: String) -> ImportFile {
        ImportFile(name: "fictional-bank.xml", data: Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.02"><BkToCstmrStmt><Stmt>
        <Id>FICTIONAL</Id><Acct><Id><IBAN>\(iban)</IBAN></Id><Ccy>EUR</Ccy></Acct>
        \(entries)</Stmt></BkToCstmrStmt></Document>
        """.utf8))
    }
}

extension PhoneCountingTests {
    @Test func countedDashboardKeepsOnlyIncludedPaymentsAndRetainsStoredIDs() async throws {
        let phone = try await Self.backend()
        let first = try #require(try await phone.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "Fictional Bakery", "Bread", -1234)
        ], name: "bread.csv")]).first?.newIDs.first)
        let second = try #require(try await phone.importFiles([PhoneTest.vrBank([
            ("02.10.2026", "Fictional Books", "Book", -3200)
        ], name: "books.csv")]).first?.newIDs.first)
        let record = try #require(try await phone.ledger.importRecords().first { $0.fileName == "bread.csv" })
        let before = try await phone.dashboard()
        #expect(before.total.expense == 44.34)
        #expect(Set(before.transactions.map(\.id)) == [first, second])
        try await phone.setImportLeftOut(record.id, to: true)
        let after = try await phone.dashboard()
        #expect(after.total.expense == 32)
        #expect(after.transactions.map(\.id) == [second])
        #expect(phone.summary.payments == 2)
        await #expect(throws: LedgerError.notFound) { try await phone.transactionDetail(id: first) }
        try await phone.setImportLeftOut(record.id, to: false)
        let back = try await phone.dashboard()
        #expect(back.total.expense == before.total.expense)
        #expect(Set(back.transactions.map(\.id)) == [first, second])
    }
}

extension PhoneCountingTests {
    @Test func phoneBridgeSendsSeparateSpansRawBookingsAndKnownGaps() async throws {
        let phone = try await Self.backend(chosen: ["other"])
        let account = LedgerAccount(id: "fictional-paypal", name: "Fictional PayPal")
        let first = UUID(), second = UUID(), duplicate = UUID(), deleted = UUID()
        func file(_ id: String, _ date: String) -> BankFile {
            BankFile(format: "paypal", transactions: [
                BankTxn(externalId: id, bookingDate: date, amount: "-62.00", currency: "EUR", description: "Fictional purchase")
            ])
        }
        let january = file("jan", "2026-01-10"), march = file("mar", "2026-03-10")
        _ = try await phone.ledger.add(january, account: account, fileName: "jan.csv", attemptID: first)
        _ = try await phone.ledger.add(march, account: account, fileName: "mar.csv", attemptID: second)
        _ = try await phone.ledger.add(january, account: account, fileName: "copy.csv", attemptID: duplicate)
        let doomed = file("feb", "2026-02-10")
        _ = try await phone.ledger.add(doomed, account: account, fileName: "feb.csv", attemptID: deleted)
        try await phone.deleteImport(deleted, plan: phone.deletionPlan(deleted))
        try await phone.setImportLeftOut(first, to: true)
        try await phone.setImportLeftOut(second, to: true)
        let counted = try await phone.ledger.countedPayments()
        let context = try await phone.ledger.enginePhoneLedger(counted: counted, stored: phone.ledger.allStoredPayments(),
            accounts: phone.ledger.accounts(), admission: PaymentAdmission(phone.ledger.importRecords()))
        let input = PhoneDashboard.input(payments: counted.rows, list: try await phone.categories(), today: "2026-10-30",
                                         phoneLedger: context)
        let answer = try JSONEncoder().encode(await phone.dashboard())
        let fixture = String(decoding: answer, as: UTF8.self)
        let script = """
        globalThis.AresiumEngine = {
          validatePaybackLinks: () => [],
          buildDashboardSource(input) {
            const ledger = input.phoneLedger;
            const spans = ledger.importSpans;
            const january = spans.filter(s => s.firstDay === "2026-01-10");
            if (input.today !== "2026-10-30" || input.transactions.length !== 1 ||
                input.transactions[0].accountId !== "fictional-paypal" || input.transactions[0].amount !== -62 ||
                input.transactions[0].currency !== "EUR" || !input.transactions[0].categorySource ||
                input.transactions[0].statementOrder !== undefined || !input.categories.some(c => c.id === "other") ||
                spans.length !== 3 || january.length !== 2 || january.filter(s => s.isIncluded).length !== 1 ||
                !spans.some(s => s.firstDay === "2026-03-10" && !s.isIncluded) ||
                ledger.transferContext.length !== 2 || ledger.transferContext.some(p => !p.id) ||
                ledger.excludedPaymentIds.length !== 1 ||
                !ledger.balanceBreaks.some(g => g.firstDay === "2026-02-10" && g.reason === "deletedBooking")) {
              throw new Error("Unexpected phone ledger payload");
            }
            return input;
          },
          sortPayments(payments, options) {
            if (payments.length !== 2 || options.phoneCoverage.today !== "2026-10-30" ||
                options.phoneCoverage.importSpans.length !== 3 ||
                options.phoneCoverage.importSpans.filter(s => s.isIncluded).length !== 1) {
              throw new Error("Expected all sorting rows and individual included spans");
            }
            return payments.map(() => ({ categoryId: null, source: null }));
          },
          buildDashboard: () => {
            const point = { asOf: "2026-01-31", knownCount: 0, accountCount: 1, totalCents: null,
                            rows: [{ accountId: "fictional-paypal", balanceCents: null, changeCents: -6200,
                                     source: null, sourceDay: null }] };
            return { ...\(fixture), categoryChangedPaymentIds: ["fictional"],
                     suspendedPaybacks: [{ from: "payer", to: "expense" }],
                     accounts: { latest: point, months: { "2026-01": { ...point, openingCents: null,
                       changeSinceStartCents: -6200, bookedChangeCents: -6200, resultCents: -6200,
                       savingsAndInvestingCents: 0, ownTransfersCents: 0, paybackAdjustmentCents: 0,
                       receiptAndCashEntriesCents: 0, coveredCashCents: 0, paypalFoldingTimingCents: 0,
                       savingsAndInvestingOutCents: 0, savingsAndInvestingInCents: 0, ownTransfersOutCents: 0,
                       ownTransfersInCents: 0, notCountedGrossCents: 0 } },
                       absolutePoints: [{ asOf: point.asOf, totalCents: null }],
                       changePoints: [{ asOf: point.asOf, changeSinceStartCents: -6200 }],
                       transfersByMonth: {} } };
          }
        };
        """
        let stub = try AresiumEngine(script: script)
        let projected = try await stub.dashboard(input)
        #expect(projected.categoryChangedPaymentIds == ["fictional"])
        #expect(projected.suspendedPaybacks == [SuspendedPayback(from: "payer", to: "expense")])
        #expect(projected.accounts?.latest.rows.first?.changeCents == -6200)
        #expect(projected.accounts?.months["2026-01"]?.bookedChangeCents == -6200)
        #expect(projected.accounts?.absolutePoints.first?.totalCents == nil)
        let sort = try await phone.ledger.sortingSnapshot(today: input.today)
        let results = try await stub.sortPayments(sort.payments, categories: sort.chosen, learned: sort.learned,
                                                  phoneCoverage: sort.phoneCoverage)
        #expect(results.count == 2)
    }

    @Test func rawStoredReadsStayInLedgerMaintenance() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Aresium")
        let allowed: Set<String> = ["BatchLedger.swift", "CountedPayments.swift", "MessageScheduler.swift",
            "PaybackLedger.swift", "PaymentNames.swift", "PhoneImports.swift", "PhoneLedger.swift",
            "PhonePickerWork.swift", "PhoneReceipts.swift", "PhoneSample.swift", "PhoneStore.swift", "ShopIdentities.swift"]
        let files = try #require(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        let rawRead = /FetchDescriptor\s*<\s*StoredPayment\s*>|\b(?:storedPayment|storedPayments|allStoredPayment|allStoredPayments)\s*\(/
        for case let file as URL in files where file.pathExtension == "swift" && !allowed.contains(file.lastPathComponent) {
            let source = try String(contentsOf: file, encoding: .utf8)
            #expect(source.firstMatch(of: rawRead) == nil, "Raw payment read in \(file.lastPathComponent)")
        }
    }
}

extension PhoneCountingTests {
    @Test func transferContextSendsOmittedPayersLinksAndRawOnlyForOmittedBookings() async throws {
        let phone = try await Self.backend()
        let record = ImportAttempt(file: PhoneTest.vrBank([("02.10.2026", "Fictional friend", "Refund", 1500)]))
        let expenses = ImportAttempt(file: PhoneTest.vrBank([("01.10.2026", "Fictional shop", "Books", -2000)]))
        let results = try await phone.importFiles(attempts: [record, expenses])
        let payer = try #require(results[0].newIDs.first), expense = try #require(results[1].newIDs.first)
        _ = try await phone.setPayback(from: payer, to: expense, amount: 10)
        try await phone.setImportLeftOut(record.id, to: true)
        let raw: JSONValue = .object(["Type": .string("General Currency Conversion")])
        let conversion = BankTxn(externalId: "fx", bookingDate: "2026-10-03", amount: "-4.50", currency: "USD",
                                 description: "Fictional PayPal conversion", raw: raw)
        let paypal = try await phone.ledger.add(BankFile(format: "paypal", transactions: [conversion]),
                                               account: LedgerAccount(id: "fictional-paypal", name: "Fictional PayPal"),
                                               fileName: "paypal.csv")
        let counted = try await phone.ledger.countedPayments()
        let input = try await phone.ledger.enginePhoneLedger(counted: counted, stored: phone.ledger.allStoredPayments(),
            accounts: phone.ledger.accounts(), admission: PaymentAdmission(phone.ledger.importRecords()))
        let encoded = try JSONEncoder().encode(input)
        let bridge = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let rows = try #require(bridge["transferContext"] as? [[String: Any]])
        let omitted = try #require(rows.first { $0["id"] as? String == payer })
        let links = try #require(omitted["paysBack"] as? [[String: Any]])
        #expect(links.count == 1 && links.first?["payment"] as? String == expense && links.first?["amount"] as? Double == 10)
        #expect(!counted.ids.contains(payer) && input.excludedPaymentIds.contains(payer))
        let catalog = try #require(phone.catalog)
        let source = PhoneDashboard.input(payments: counted.rows, list: PhoneCategoryList(catalog: catalog, chosen: []),
                                          today: "2026-10-30", phoneLedger: input)
        let storedPayer = try #require(try await phone.ledger.allStoredPayment(payer))
        #expect(storedPayer.raw != nil && input.transferContext.first { $0.id == payer }?.raw == storedPayer.raw)
        #expect(source.transactions.first { $0.id == expense }?.raw != nil)
        #expect(source.transactions.first { $0.id == paypal.newIDs.first }?.raw == raw)
        #expect(input.transferContext.filter { counted.ids.contains($0.id ?? "") }.allSatisfy { $0.raw == nil })
    }

    @Test func legacyPaybackValidationGetsTheEarlierImportCoverageItWillRestore() async throws {
        let bundle = try String(contentsOf: #require(AresiumEngine.bundledScriptURL()), encoding: .utf8)
        let stub = try AresiumEngine(script: bundle + """

        globalThis.AresiumEngine = {
          ...globalThis.AresiumEngine,
          validatePaybackLinks(input) {
            const spans = input.phoneLedger.importSpans;
            if (spans.length !== 2 || !spans.every(s => s.isIncluded) ||
                !spans.some(s => s.accountId === "fictional-paypal" && s.source === "paypal" &&
                    s.firstDay === "2026-10-03" && s.lastDay === "2026-10-05")) {
              throw new Error("Missing Earlier imports coverage");
            }
            return [];
          }
        };
        """)
        func row(_ id: String, account: String = "fictional-bank", source: String = "bank",
                 day: String, amount: String, links: [LedgerPayback]? = nil) -> LedgerPayment {
            LedgerPayment(id: id, account: account, source: source, externalId: id, bookingDate: day,
                          amount: amount, currency: "EUR", text: "Fictional purchase", categorySource: .none,
                          extraCategories: [], sequence: 0, paysBack: links)
        }
        let file = LedgerExport(schema: 10, exported: "2026-10-15",
            accounts: [LedgerAccount(id: "fictional-bank", name: "Fictional Bank"), LedgerAccount(id: "fictional-paypal", name: "Fictional PayPal")],
            payments: [row("expense", day: "2026-10-02", amount: "-50"),
                       row("payer", day: "2026-10-06", amount: "30", links: [LedgerPayback(payment: "expense", amount: "20")]),
                       row("paypal-first", account: "fictional-paypal", source: "paypal", day: "2026-10-03", amount: "-10"),
                       row("paypal-last", account: "fictional-paypal", source: "paypal", day: "2026-10-05", amount: "-12")],
            categories: [], learned: [], layouts: [])
        let phone = try await Self.backend(engine: stub)
        try await phone.restore(file.encoded())
        #expect(try await phone.ledger.importRecords().filter(\.earlier).count == 2)
        #expect(try await phone.ledger.countedPayments().rows.count == 4)
    }

    @Test(arguments: ["missingAccountId", "reconciliationMismatch", "newEngineCode"])
    func accountsFailureSurvivesDashboardDecodingAndEncoding(code: String) async throws {
        let phone = try await Self.backend()
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional shop", "Books", -2000)])])
        let original = try await phone.dashboard()
        var fixture = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        var failure: [String: String] = ["code": code]
        if code == "missingAccountId" { failure["paymentId"] = "fictional" }
        if code == "reconciliationMismatch" { failure["monthKey"] = "2026-10" }
        fixture["accounts"] = [
            "error": failure, "latest": ["asOf": "2026-10-30", "knownCount": 0, "accountCount": 0,
                                         "totalCents": NSNull(), "rows": []],
            "months": [:], "absolutePoints": [], "changePoints": [], "transfersByMonth": [:]
        ]
        let decoded = try Dashboard.decode(JSONSerialization.data(withJSONObject: fixture))
        #expect(decoded.total.expense == 20)
        #expect(decoded.accounts?.error?.code == code)
        #expect(decoded.accounts?.error?.paymentId == failure["paymentId"])
        #expect(decoded.accounts?.error?.monthKey == failure["monthKey"])
        #expect(try Dashboard.decode(JSONEncoder().encode(decoded)).accounts?.error == decoded.accounts?.error)
    }

    @Test(arguments: [false, true])
    func accountsFailureAllowsMissingOrNullProjectionFields(useNull: Bool) async throws {
        let phone = try await Self.backend()
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional shop", "Books", -2000)])])
        let original = try await phone.dashboard()
        var fixture = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        var accounts: [String: Any] = ["error": ["code": "missingAccountId", "paymentId": "fictional"]]
        if useNull {
            for key in ["latest", "months", "absolutePoints", "changePoints", "transfersByMonth"] { accounts[key] = NSNull() }
        }
        fixture["accounts"] = accounts
        let decoded = try Dashboard.decode(JSONSerialization.data(withJSONObject: fixture))
        #expect(decoded.total.expense == original.total.expense)
        let projection = try #require(decoded.accounts)
        #expect(projection.error?.code == "missingAccountId" && projection.error?.paymentId == "fictional")
        #expect(projection.latest.totalCents == nil && projection.latest.rows.isEmpty && projection.latest.knownCount == 0)
        #expect(projection.months.isEmpty && projection.absolutePoints.isEmpty && projection.changePoints.isEmpty
            && projection.transfersByMonth.isEmpty)
    }

    @Test(arguments: ["camt", "mt940"], [false, true])
    func onlyCheckedStatementBalancesReachAccountsAndNeverVetoMatching(format: String, checked: Bool) async throws {
        let phone = try await Self.backend()
        let account = LedgerAccount(id: "fictional-statements", name: "Fictional Bank")
        let raw: JSONValue = format == "camt" ? .object(["Amt": .string("20"), "BookgDt": .string("2026-10-01")])
            : .object([":61:": .string("Fictional statement row")])
        let statementID = UUID()
        let statement = BankTxn(externalId: "statement", bookingDate: "2026-10-01", amount: "-20.00", balance: "800.00",
                                currency: "EUR", description: "Fictional purchase", counterparty: "Fictional Bakery",
                                raw: raw, balanceChecked: checked ? true : nil)
        let imported = try await phone.ledger.add(BankFile(format: format, transactions: [statement]), account: account,
                                                 fileName: "statement", attemptID: statementID)
        let id = try #require(imported.newIDs.first)
        let first = try await phone.ledger.enginePhoneLedger(counted: phone.ledger.countedPayments(), stored: phone.ledger.allStoredPayments(),
            accounts: phone.ledger.accounts(), admission: PaymentAdmission(phone.ledger.importRecords()))
        #expect(first.balanceObservations.map(\.cents) == (checked ? [80000] : []))
        let export = try await phone.export()
        let decoded = try LedgerExport.decode(export.encoded())
        #expect(decoded.payments.first?.balanceEvidence == (checked ? [.init(cents: 80000, suppliers: [statementID], calculated: true)] : nil))

        let table = BankTxn(externalId: "table", bookingDate: "2026-10-01", amount: "-20.00", balance: "780.00",
                            currency: "EUR", description: "Fictional purchase", counterparty: "Fictional Bakery")
        let overlap = try await phone.ledger.add(BankFile(format: "csv", transactions: [table]), account: account, fileName: "table.csv")
        #expect(overlap.already == 1 && overlap.marked == 0)
        let both = try await phone.ledger.enginePhoneLedger(counted: phone.ledger.countedPayments(), stored: phone.ledger.allStoredPayments(),
            accounts: phone.ledger.accounts(), admission: PaymentAdmission(phone.ledger.importRecords()))
        // Distinct observations on one booking reach the engine, which treats the closing as unknown.
        #expect(both.balanceObservations.allSatisfy { $0.paymentId == id })
        #expect(Set(both.balanceObservations.map(\.cents)) == (checked ? [78000, 80000] : [78000]))
    }
}
