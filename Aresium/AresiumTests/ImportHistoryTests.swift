import Foundation
import SwiftData
import Testing
@testable import Aresium

@MainActor
struct ImportHistoryTests {
    private let account = LedgerAccount(id: "fictional-bank", name: "Fictional Bank")
    private let day = "2026-10-01"
    private let iban = "DE02120300000000202051"

    // MARK: names (brief 400)

    private static let berlin = TimeZone(identifier: "Europe/Berlin")!

    private func imported(_ instant: String, earlier: Bool = false, id: UUID = UUID()) throws -> LedgerImport {
        let date = try #require(ISO8601DateFormatter().date(from: instant))
        return LedgerImport(id: id, account: account.id, fileName: "fictional.csv", importedAt: date,
                            earlier: earlier, newCount: 1, alreadyCount: 0, markedCount: 0)
    }

    private func titles(_ records: [LedgerImport], in history: [LedgerImport]? = nil,
                        _ language: AppLanguage = .english) -> [String] {
        let names = ImportNames(history ?? records, timeZone: Self.berlin)
        return records.map { names.title($0, language: language) }
    }

    @Test func importTitlesUseTheLocalDayAndTimesWhenItIsShared() throws {
        let first = try imported("2026-11-13T23:15:00Z")
        let second = try imported("2026-11-14T16:52:00Z")
        let tomorrow = try imported("2026-11-14T23:30:00Z")
        let earlier = try imported("2026-11-14T16:52:00Z", earlier: true)
        let all = [first, second, tomorrow, earlier]

        #expect(titles([second], in: [second, tomorrow, earlier]) == ["Import 14 Nov 2026"])
        #expect(titles([second], in: [second, tomorrow, earlier], .german) == ["Import 14. Nov. 2026"])
        #expect(titles([first, second], in: all) == ["Import 14 Nov 2026, 00:15", "Import 14 Nov 2026, 17:52"])
        #expect(titles([second], in: all, .german) == ["Import 14. Nov. 2026, 17:52"])
        #expect(titles([tomorrow], in: all) == ["Import 15 Nov 2026"], "alone on its day in Berlin")
        #expect(titles([earlier], in: all) == ["Earlier imports"])
        #expect(titles([earlier], in: all, .german) == ["Frühere Importe"])
    }

    @Test func importsInTheSameMinuteAreNumberedInTheOrderTheyCameIn() throws {
        // Four files shared at once (brief 204), seconds apart; the history lists the newest first.
        let shared = try ["22:08:01", "22:08:07", "22:08:13", "22:08:19"].map { try imported("2026-12-06T\($0)+01:00") }
        let later = try imported("2026-12-06T22:09:02+01:00")
        let history = [later] + shared.reversed()

        #expect(titles(shared, in: history) == ["Import 6 Dec 2026, 22:08", "Import 6 Dec 2026, 22:08 (2)",
                                                "Import 6 Dec 2026, 22:08 (3)", "Import 6 Dec 2026, 22:08 (4)"])
        #expect(titles(shared, in: history, .german) == ["Import 6. Dez. 2026, 22:08", "Import 6. Dez. 2026, 22:08 (2)",
                                                         "Import 6. Dez. 2026, 22:08 (3)", "Import 6. Dez. 2026, 22:08 (4)"])
        #expect(titles([later], in: history) == ["Import 6 Dec 2026, 22:09"], "the next minute has a name of its own")
        #expect(Set(titles(history, in: history)).count == history.count, "every import has its own name")

        // Three at once; once the first is deleted, the other two are named as a pair.
        let three = Array(shared.prefix(3))
        #expect(titles(three) == ["Import 6 Dec 2026, 22:08", "Import 6 Dec 2026, 22:08 (2)", "Import 6 Dec 2026, 22:08 (3)"])
        #expect(titles(Array(three.dropFirst())) == ["Import 6 Dec 2026, 22:08", "Import 6 Dec 2026, 22:08 (2)"])

        // Two at the very same instant: in the order of their ids, whatever order the history lists them in.
        let a = try imported("2026-12-06T22:08:01+01:00", id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!)
        let b = try imported("2026-12-06T22:08:01+01:00", id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!)
        #expect(titles([a, b], in: [b, a]) == ["Import 6 Dec 2026, 22:08", "Import 6 Dec 2026, 22:08 (2)"])
        #expect(titles([a, b], in: [a, b]) == ["Import 6 Dec 2026, 22:08", "Import 6 Dec 2026, 22:08 (2)"])
    }

    @Test func aCollisionIsTheSameLocalMinuteAcrossMidnight() throws {
        // 23:59 and 00:00 in Berlin: two days there, though one day in UTC.
        let before = try imported("2026-12-06T22:59:50Z")
        let first = try imported("2026-12-06T23:00:10Z")
        let second = try imported("2026-12-06T23:00:40Z")
        #expect(titles([before, first, second]) == ["Import 6 Dec 2026", "Import 7 Dec 2026, 00:00",
                                                    "Import 7 Dec 2026, 00:00 (2)"])
        // Two neighbouring minutes on one Berlin day are no collision.
        let late = try imported("2026-12-06T22:30:00Z")
        let later = try imported("2026-12-06T22:31:00Z")
        #expect(titles([late, later]) == ["Import 6 Dec 2026, 23:30", "Import 6 Dec 2026, 23:31"])
        // The hour that repeats when the clocks go back (Berlin, 25 Oct 2026): 02:30 twice is one name, told apart.
        let summer = try imported("2026-10-25T00:30:00Z")
        let winter = try imported("2026-10-25T01:30:00Z")
        #expect(titles([summer, winter]) == ["Import 25 Oct 2026, 02:30", "Import 25 Oct 2026, 02:30 (2)"])
    }

    @Test func theCheckNamesAPaymentsImportByItsName() throws {
        let single = try imported("2026-11-14T16:52:00Z")
        let earlier = try imported("2026-11-14T16:52:00Z", earlier: true)
        var names = ImportNames([single, earlier], timeZone: Self.berlin)
        #expect(ImportPresentation.source(single, names: names, language: .english) == "From Import 14 Nov 2026")
        #expect(ImportPresentation.source(single, names: names, language: .german) == "Aus Import 14. Nov. 2026")
        #expect(ImportPresentation.source(earlier, names: names, language: .english) == "From earlier imports")
        #expect(ImportPresentation.source(earlier, names: names, language: .german) == "Aus früheren Importen")
        #expect(ImportPresentation.source(nil, names: names, language: .english) == nil)

        let twin = try imported("2026-11-14T16:52:30Z")
        names = ImportNames([twin, single, earlier], timeZone: Self.berlin)
        #expect(ImportPresentation.source(single, names: names, language: .english) == "From Import 14 Nov 2026, 17:52")
        #expect(ImportPresentation.source(twin, names: names, language: .english) == "From Import 14 Nov 2026, 17:52 (2)")
        #expect(ImportPresentation.source(twin, names: names, language: .german) == "Aus Import 14. Nov. 2026, 17:52 (2)")
    }

    private func payment(_ id: String, account: String? = nil, amount: String = "-20.00",
                         imports: [UUID]? = nil, sequence: Int = 1) -> LedgerPayment {
        let accountID = account ?? self.account.id
        let ownKey = LedgerPayment.key(account: accountID, source: "bank", externalId: id)
        return LedgerPayment(id: id, account: accountID, source: "bank", externalId: id,
                      bookingDate: day, amount: amount, currency: "EUR", text: "Fictional purchase",
                      categorySource: .none, extraCategories: [], sequence: sequence, importIDs: imports,
                      keyImports: imports.map { [ownKey: $0] })
    }

    private func record(_ id: UUID, account: String? = nil, count: Int) -> LedgerImport {
        LedgerImport(id: id, account: account ?? self.account.id, fileName: "fictional.csv",
                     importedAt: Date(timeIntervalSinceReferenceDate: 12345.12345), earlier: false,
                     newCount: count, alreadyCount: 0, markedCount: 0)
    }

    private func bank(_ rows: [(String, String, Int)], name: String = "fictional.csv") -> ImportFile {
        PhoneTest.vrBank(rows.map { ("01.10.2026", $0.0, $0.1, $0.2) }, name: name)
    }

    private func read(_ rows: [BankTxn], format: String = "csv") -> BankFile { BankFile(format: format, transactions: rows) }

    private func row(_ key: String, name: String? = nil, text: String = "Fictional purchase",
                     iban: String? = nil, balance: String? = nil) -> BankTxn {
        BankTxn(externalId: key, bookingDate: day, amount: "-20.00", balance: balance, currency: "EUR",
                description: text, counterparty: name, counterpartyIban: iban)
    }

    private func key(_ externalID: String) -> String {
        LedgerPayment.key(account: account.id, source: "bank", externalId: externalID)
    }

    @Test func opensPopulatedV8AndMakesOneEarlierImportPerAccount() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let payments = [payment("one"), payment("two", sequence: 2), payment("three", account: "another")]
        try await Task.detached {
            try FileManager.default.createDirectory(at: storage.directory, withIntermediateDirectories: true)
            let schema = Schema(versionedSchema: LedgerSchemaV8.self)
            let configuration = ModelConfiguration("Aresium", schema: schema, url: storage.storeURL, cloudKitDatabase: .none)
            let context = ModelContext(try ModelContainer(for: schema, configurations: configuration))
            for id in ["fictional-bank", "another"] {
                context.insert(LedgerSchemaV8.Account(id: id, name: id, iban: nil, bank: nil, currency: "EUR"))
            }
            for payment in payments { context.insert(LedgerSchemaV8.Payment(payment)) }
            try context.save()
        }.value
        let phone = try await PhoneTest.backend(storage: storage)
        let exported = try await phone.export()
        #expect(exported.imports.count == 2 && exported.imports.allSatisfy(\.earlier))
        #expect(Set(exported.payments.map(\.id)) == Set(payments.map(\.id)))
        for payment in exported.payments {
            let ids = try #require(payment.importIDs)
            #expect(ids == exported.imports.filter { $0.account == payment.account }.map(\.id))
            #expect(payment.keyImports == [payment.key: ids] && payment.checkAgainst == [])
        }
        try await phone.load()
        #expect(try await phone.export() == exported)
    }

    @Test func cafeAndBooksStaySeparateAfterAnswerAndDeletion() async throws {
        let phone = try await PhoneCountingTests.backend()
        let cafe = ImportAttempt(file: bank([("Cloud Café", "Cloud Café card", -2000)], name: "cafe.csv"))
        let books = ImportAttempt(file: bank([("Moon Books", "Moon Books card", -2000)], name: "books.csv"))
        let results = try await phone.importFiles(attempts: [cafe, books])
        #expect(results.last?.added == 1 && results.last?.already == 0 && results.last?.marked == 1)
        let mark = try #require(try await phone.ledger.importMarks().first)
        #expect(mark.payment.counterparty == "Moon Books" && mark.candidates.map(\.payment.counterparty) == ["Cloud Café"])
        #expect(phone.summary.paymentsToCheck == 1)
        try await phone.answerImportMark(mark.id, keeping: nil)
        #expect(phone.summary.paymentsToCheck == 0)
        #expect(try await phone.ledger.importRecords().first { $0.id == books.id }?.markedCount == 1)
        try await phone.deleteImport(cafe.id, plan: phone.deletionPlan(cafe.id))
        #expect(try await phone.ledger.payments().map(\.id) == [mark.id])
    }

    @Test(arguments: [false, true])
    func realVRAndCamtReadersAgreeOnCardsAndReferences(camtFirst: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        let csv = ImportFile(name: "cards.csv", data: Data("""
        IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung
        \(iban);01.10.2026;01.10.2026;;Kartenzahlung;Kartenzahlung ohne Namen EREF: FICTIONAL-001 MREF: ABC;-20,00;EUR;S;980,00
        \(iban);01.10.2026;01.10.2026;;Kartenzahlung;Wolkencafé am Bahnhof EREF: NOTPROVIDED BIC: ABC;-20,00;EUR;S;960,00
        \(iban);01.10.2026;01.10.2026;;Kartenzahlung;Sternmarkt in der Altstadt;-20,00;EUR;S;940,00
        """.utf8))
        let xml = ImportFile(name: "cards.xml", data: Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <Document xmlns="urn:iso:std:iso:20022:tech:xsd:camt.053.001.02"><BkToCstmrStmt><Stmt>
        <Id>FICTIONAL</Id><Acct><Id><IBAN>\(iban)</IBAN></Id><Ccy>EUR</Ccy></Acct>
        <Bal><Tp><CdOrPrtry><Cd>OPBD</Cd></CdOrPrtry></Tp><Amt Ccy="EUR">1300.00</Amt><CdtDbtInd>CRDT</CdtDbtInd></Bal>
        <Ntry><Amt Ccy="EUR">20.00</Amt><CdtDbtInd>DBIT</CdtDbtInd><BookgDt><Dt>2026-10-01</Dt></BookgDt>
        <NtryDtls><TxDtls><RltdPties><Cdtr><Nm>Cloud Café</Nm></Cdtr></RltdPties>
        <RmtInf><Ustrd>Wolkencafe am Bahnhof</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>
        <Ntry><Amt Ccy="EUR">20.00</Amt><CdtDbtInd>DBIT</CdtDbtInd><BookgDt><Dt>2026-10-01</Dt></BookgDt>
        <NtryDtls><TxDtls><Refs><EndToEndId>FICTIONAL-001</EndToEndId></Refs>
        <RltdPties><Cdtr><Nm>Moon Books</Nm></Cdtr></RltdPties><RmtInf><Ustrd>Books</Ustrd></RmtInf>
        </TxDtls></NtryDtls></Ntry>
        <Ntry><Amt Ccy="EUR">20.00</Amt><CdtDbtInd>DBIT</CdtDbtInd><BookgDt><Dt>2026-10-01</Dt></BookgDt>
        <NtryDtls><TxDtls><RmtInf><Ustrd>Sternmarkt in der Altstadt</Ustrd></RmtInf></TxDtls></NtryDtls></Ntry>
        </Stmt></BkToCstmrStmt></Document>
        """.utf8))
        let results = try await phone.importFiles(camtFirst ? [xml, csv] : [csv, xml])
        #expect(results.first?.added == 3 && results.last?.added == 0 && results.last?.already == 3)
        #expect(results.allSatisfy { $0.marked == 0 })
        let payments = try await phone.ledger.payments()
        #expect(payments.count == 3)
        #expect(payments.allSatisfy { $0.importIDs?.count == 2 && $0.keyImports?.count == 2 })
        #expect(payments.allSatisfy { ($0.balance == nil) == camtFirst }, "CAMT has no closing")
        #expect(payments.allSatisfy { !ImportBookingEvidence($0).shownBalances.isEmpty })
        #expect(payments.allSatisfy { ($0.bankBalance == nil) == camtFirst })
    }

    @Test func groupUsesEvidenceBeforeMarkingAndNameAndIBANCanVeto() async throws {
        let phone = try await PhoneCountingTests.backend()
        _ = try await phone.ledger.add(read([row("cafe", name: "Cloud Café", balance: "800.00")]), account: account, fileName: "fictional.csv")
        let result = try await phone.ledger.add(read([row("books", name: "Moon Books", balance: "800.0"),
                                                     row("camt-cafe", name: "Cloud Cafe at the station")]), account: account, fileName: "fictional.csv")
        #expect(result.already == 1 && result.added == 1 && result.marked == 0)
        let payments = try await phone.ledger.payments()
        #expect(payments.first { $0.externalId == "cafe" }?.keyImports?.count == 2)
        // When the real Café row is absent, the conflicting name vetoes an otherwise strong balance match.
        let veto = try await phone.ledger.add(read([row("bakery", name: "Star Bakery", balance: "800.0")]), account: account, fileName: "fictional.csv")
        #expect(veto.already == 0 && veto.marked == 1)
        let evidence = ImportBookingEvidence(text: "Same purchase", name: "Cloud Café", iban: "DE123", bankBalance: "3.00", raw: nil)
        let differentIBAN = ImportBookingEvidence(text: "Same purchase", name: "Cloud Cafe", iban: "DE456", bankBalance: "3.0", raw: nil)
        #expect(evidence.strength(with: differentIBAN) == nil)
    }

    @Test func differentReferencesVetoSharedPayPalIBANAtImportAndReview() async throws {
        let phone = try await PhoneCountingTests.backend()
        let paypal = "PayPal Europe"
        let one = row("debit-one", name: paypal, text: "Card debit EREF: FICTIONAL-001", iban: iban)
        let two = row("debit-two", name: paypal, text: "Card debit EREF: FICTIONAL-002", iban: iban)
        let first = try await phone.ledger.add(read([one]), account: account, fileName: "one.csv")
        let second = try await phone.ledger.add(read([two]), account: account, fileName: "two.csv")
        #expect(second.added == 1 && second.already == 0 && second.marked == 1)
        let mark = try #require(try await phone.ledger.importMarks().first)
        let match = try #require(mark.candidates.first)
        #expect(match.id == first.newIDs.first && match.conflicts == [.reference] && match.differences == [.reference])
        #expect(mark.record?.fileName == "two.csv" && match.record?.fileName == "one.csv")
        #expect(ImportPresentation.differences(match.differences, language: .german) == "Andere Referenz")
        #expect(ImportPresentation.fields(mark.payment, comparing: match.differences, language: .english)
            .first { $0.id == .reference }?.value == "FICTIONAL-002")
        let before = try await phone.export()
        await #expect(throws: LedgerError.importMatchConflict([.reference])) {
            try await phone.answerImportMark(mark.id, keeping: match.id)
        }
        #expect(try await phone.export() == before)
    }

    @Test(arguments: [("A", "Amazon"), ("Rewe", "Rewetest")])
    func namesRequireWholeWords(names: (String, String)) async throws {
        let phone = try await PhoneCountingTests.backend()
        let one = row("one", name: names.0, text: "Card payment")
        let two = row("two", name: names.1, text: "Card payment EREF: NOTPROVIDED")
        _ = try await phone.ledger.add(read([one]), account: account, fileName: "one.csv")
        let result = try await phone.ledger.add(read([two]), account: account, fileName: "two.csv")
        #expect(result.added == 1 && result.already == 0 && result.marked == 1)
        #expect(try await phone.ledger.importMarks().first?.candidates.first?.conflicts == [.counterparty])
    }

    @Test(arguments: [false, true])
    func differingBalanceVetoesOnlyWhenBothWereSuppliedByTheBank(computed: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        let one = row("one", text: "Card payment EREF: FICTIONAL-123", balance: "800.00")
        let two = row("two", text: "Card payment EREF: FICTIONAL-123", balance: "999.00")
        _ = try await phone.ledger.add(read([one]), account: account, fileName: "one.csv")
        let result = try await phone.ledger.add(read([two], format: computed ? "camt" : "csv"),
                                                account: account, fileName: "two")
        if computed {
            #expect(result.already == 1 && result.marked == 0 && result.added == 0)
        } else {
            #expect(result.already == 0 && result.marked == 1 && result.added == 1)
            let mark = try #require(try await phone.ledger.importMarks().first)
            let candidate = try #require(mark.candidates.first)
            await #expect(throws: LedgerError.importMatchConflict([.balance])) {
                try await phone.answerImportMark(mark.id, keeping: candidate.id)
            }
        }
    }

    @Test(arguments: [false, true])
    func twoRowTiesLeaveBothCandidates(weak: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        let text = weak ? "Fictional purchase" : "Fictional purchase EREF: FICTIONAL-SHARED"
        let first = try await phone.ledger.add(read([row("one", text: text), row("two", text: text)]),
                                               account: account, fileName: "one.csv")
        let second = try await phone.ledger.add(read([row("three", text: text), row("four", text: text)]),
                                                account: account, fileName: "two.csv")
        #expect(second.already == 0 && second.added == 2 && second.marked == 2)
        let marks = try await phone.ledger.importMarks()
        #expect(marks.count == 2 && marks.allSatisfy { Set($0.candidates.map(\.id)) == Set(first.newIDs) })
    }

    @Test(arguments: [false, true])
    func canonicalAndAliasCollisionKeepsBothRowsThroughRestoreAndReimport(canonicalFirst: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        let first = UUID(), copyAttempt = UUID(), both = UUID()
        let original = row("original", text: "River card payment")
        let alias = row("alias", text: "Novel order")
        let source = try await phone.ledger.add(read([original]), account: account, fileName: "one.csv", attemptID: first)
        let sourceID = try #require(source.newIDs.first)
        let copy = try await phone.ledger.add(read([alias]), account: account, fileName: "two.csv", attemptID: copyAttempt)
        let copyID = try #require(copy.newIDs.first)
        try await phone.answerImportMark(copyID, keeping: sourceID)
        let rows = canonicalFirst ? [original, alias] : [alias, original]
        let result = try await phone.ledger.add(read(rows), account: account, fileName: "both.csv", attemptID: both)
        let repaired = try #require(result.newIDs.first)
        #expect(result.already == 1 && result.added == 1 && result.marked == 0)
        #expect(try await phone.payment(sourceID)?.keyImports == [key("original"): [first, both]])
        #expect(try await phone.payment(repaired)?.keyImports == [key("alias"): [copyAttempt, both]])
        let exported = try await phone.export()
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(exported.encoded())
        try await restored.deleteImport(both, plan: restored.deletionPlan(both))
        #expect(try await restored.payment(sourceID)?.importIDs == [first])
        #expect(try await restored.payment(repaired)?.importIDs == [copyAttempt])
        try await restored.deleteImport(copyAttempt, plan: restored.deletionPlan(copyAttempt))
        #expect(try await restored.ledger.payments().map(\.id) == [sourceID])
        let again = try await restored.ledger.add(read([alias]), account: account, fileName: "two.csv")
        #expect(again.already == 0 && again.added == 1 && again.marked == 1)
        try await restored.export().validate(catalog: #require(restored.catalog))
    }

    @Test func collisionUsesFreeCandidatesInTheRepairedRowsBookingGroup() async throws {
        let phone = try await PhoneCountingTests.backend()
        let original = row("one", text: "River card payment")
        let alias = row("two", text: "Novel order")
        let first = try await phone.ledger.add(read([original]), account: account, fileName: "one.csv")
        let second = try await phone.ledger.add(read([alias]), account: account, fileName: "two.csv")
        let kept = try #require(first.newIDs.first)
        try await phone.answerImportMark(#require(second.newIDs.first), keeping: kept)
        let corrected = BankTxn(externalId: "two", bookingDate: "2026-10-02", amount: "-25.00", currency: "EUR",
                                description: "Novel order")
        let others = ["tea", "train"].map {
            BankTxn(externalId: $0, bookingDate: corrected.bookingDate, amount: corrected.amount, currency: "EUR",
                    description: "Other purchase: \($0)")
        }
        let free = try await phone.ledger.add(read(others), account: account, fileName: "other-day.csv")
        let both = UUID()
        let result = try await phone.ledger.add(read([corrected, original]), account: account, fileName: "both.csv", attemptID: both)
        #expect(result.added == 1 && result.already == 1 && result.marked == 1)
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(try await phone.export().encoded())
        let mark = try #require(try await restored.ledger.importMarks(in: both).first)
        #expect(mark.payment.key == key("two") && mark.candidates.map(\.id) == free.newIDs)
    }

    @Test func collisionCannotMatchAnotherRowFromAnImportItInherits() async throws {
        let phone = try await PhoneCountingTests.backend()
        let earlier = UUID(), both = UUID()
        let original = row("primary", text: "River card payment")
        let alias = row("alias", text: "Novel order EREF: FICTIONAL-SHARED")
        let distinct = row("distinct", text: "Separate order EREF: FICTIONAL-SHARED")
        let initial = try await phone.ledger.add(read([original]), account: account, fileName: "first.csv")
        let second = try await phone.ledger.add(read([alias, distinct]), account: account, fileName: "second.csv", attemptID: earlier)
        try await phone.answerImportMark(second.newIDs[0], keeping: #require(initial.newIDs.first))

        let result = try await phone.ledger.add(read([original, alias]), account: account, fileName: "both.csv", attemptID: both)
        #expect(result.already == 1 && result.added == 1 && result.marked == 0)
        let repaired = try #require(result.newIDs.first)
        #expect(try await phone.payment(repaired)?.importIDs == [earlier, both])
        #expect(try await phone.payment(second.newIDs[1])?.importIDs == [earlier])
    }

    @Test func membershipsFollowKeysThroughMixedImportsAndRestore() async throws {
        let phone = try await PhoneCountingTests.backend()
        let first = UUID(), quiet = UUID(), copy = UUID(), other = UUID(), both = UUID()
        let original = row("one", text: "River card payment")
        let support = row("support", text: "River card payment downtown")
        let alias = row("alias", text: "Novel order")
        let matching = row("match", text: "Town purchase EREF: FICTIONAL-SHARED")
        let correctedAlias = row("alias", text: "New purchase EREF: FICTIONAL-SHARED")
        let initial = try await phone.ledger.add(read([original]), account: account, fileName: "first.csv", attemptID: first)
        let kept = try #require(initial.newIDs.first)
        let matched = try await phone.ledger.add(read([support]), account: account, fileName: "same.csv", attemptID: quiet)
        #expect(matched.added == 0 && matched.already == 1)
        let marked = try await phone.ledger.add(read([alias]), account: account, fileName: "copy.csv", attemptID: copy)
        #expect(marked.marked == 1)
        try await phone.answerImportMark(#require(marked.newIDs.first), keeping: kept)
        let candidate = try await phone.ledger.add(read([matching]), account: account, fileName: "other.csv", attemptID: other)
        let target = try #require(candidate.newIDs.first)
        #expect(candidate.marked == 1)
        try await phone.answerImportMark(target, keeping: nil)
        #expect(try await phone.payment(target)?.keyImports == [key("match"): [other]])

        let collision = try await phone.ledger.add(read([original, correctedAlias]), account: account, fileName: "both.csv", attemptID: both)
        #expect(collision.added == 0 && collision.already == 2 && collision.marked == 0)
        let afterCollision = try await phone.export()
        #expect(afterCollision.payments.first { $0.id == kept }?.keyImports == [key("one"): [first, both], key("support"): [quiet]])
        #expect(afterCollision.payments.first { $0.id == target }?.keyImports == [key("match"): [other], key("alias"): [copy, both]])
        try await phone.deleteImport(both, plan: phone.deletionPlan(both))
        try await phone.deleteImport(first, plan: phone.deletionPlan(first))
        let backup = try await phone.export()
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(backup.encoded())
        let reopened = try await restored.export()
        for export in [afterCollision, backup, reopened] {
            #expect(export.payments.count == 2)
            for payment in export.payments {
                let keys = try #require(payment.keyImports)
                #expect(keys[payment.key]?.isEmpty == false)
                #expect(Set(payment.importIDs ?? []) == Set(keys.values.joined()))
            }
        }
        let survivor = try #require(reopened.payments.first { $0.id == kept })
        #expect(survivor.key == key("support") && survivor.externalId == original.externalId)
        #expect(survivor.keyImports == [key("support"): [quiet]])
        #expect(reopened.payments.first { $0.id == target }?.keyImports == [key("match"): [other], key("alias"): [copy]])

        let newFile = try await restored.ledger.add(read([original, support]), account: account, fileName: "returns.csv")
        #expect(newFile.added == 1 && newFile.already == 1)
        let newID = try #require(newFile.newIDs.first)
        #expect(try await restored.payment(newID)?.key == key("one"))
        try await restored.export().validate(catalog: #require(restored.catalog))
    }

    @Test func deletingAMergedCopysImportsExpiresEachAliasIndependently() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let phone = try await PhoneTest.backend(storage: storage)
        let firstImport = UUID(), copy = UUID(), repeated = UUID(), alternate = UUID()
        let original = row("one", text: "Card at river")
        let alias = row("two", text: "Moon Books order")
        let otherKey = row("two-alternate", text: "Moon Books order by card")
        let first = try await phone.ledger.add(read([original]), account: account, fileName: "one.csv", attemptID: firstImport)
        let merged = try await phone.ledger.add(read([alias]), account: account, fileName: "two.csv", attemptID: copy)
        let recognized = try await phone.ledger.add(read([otherKey]), account: account, fileName: "alt.csv", attemptID: alternate)
        #expect(recognized.already == 1)
        let kept = try #require(first.newIDs.first)
        try await phone.answerImportMark(#require(merged.newIDs.first), keeping: kept)
        _ = try await phone.ledger.add(read([alias]), account: account, fileName: "repeat.csv", attemptID: repeated)
        await phone.ledger.end()

        let reopened = try await PhoneTest.backend(storage: storage)
        #expect(try await reopened.payment(kept)?.keyImports
                == [key("one"): [firstImport], key("two"): [copy, repeated], key("two-alternate"): [alternate]])
        try await reopened.deleteImport(copy, plan: reopened.deletionPlan(copy))
        #expect(try await reopened.payment(kept)?.keyImports?[key("two")] == [repeated])
        try await reopened.deleteImport(repeated, plan: reopened.deletionPlan(repeated))
        let survivor = try #require(try await reopened.payment(kept))
        #expect(survivor.keyImports == [key("one"): [firstImport], key("two-alternate"): [alternate]])
        #expect(Set(survivor.importIDs ?? []) == [firstImport, alternate])
        let again = try await reopened.ledger.add(read([alias]), account: account, fileName: "two.csv")
        #expect(again.added == 1 && again.already == 0 && again.marked == 1)
    }

    @Test func mergeMovesAliasesAndMembershipsAndRetargetsChecks() async throws {
        let phone = try await PhoneCountingTests.backend()
        let original = UUID(), copy = UUID(), alias = UUID(), third = UUID()
        let first = try await phone.ledger.add(read([row("original", text: "River card payment")]), account: account, fileName: "fictional.csv", attemptID: original)
        let second = try await phone.ledger.add(read([
            row("copy", name: "Moon Books", text: "Novel order"), row("same-file", name: "Star Bakery", text: "Bread order")
        ]), account: account, fileName: "fictional.csv", attemptID: copy)
        let aliased = try await phone.ledger.add(read([row("copy-alias", name: "Moon Books branch")]), account: account, fileName: "fictional.csv", attemptID: alias)
        #expect(second.marked == 2 && aliased.already == 1 && aliased.added == 0)
        let other = try await phone.ledger.add(read([row("third", name: "Sea Shop")]), account: account, fileName: "fictional.csv", attemptID: third)
        let oldID = try #require(first.newIDs.first)
        let copyID = try #require(second.newIDs.first)
        let otherID = try #require(other.newIDs.first)
        let before = try #require(try await phone.ledger.payment(otherID))
        #expect(before.checkAgainst?.contains(copyID) == true)
        let stale = try await phone.mergePlan(copyID, keeping: oldID)
        try await phone.setImportLeftOut(alias, to: true)
        try await phone.setImportLeftOut(alias, to: false)
        await #expect(throws: BatchChangeError.changed) {
            _ = try await phone.ledger.answerImportMark(copyID, keeping: oldID, plan: stale)
        }
        let current = try await phone.mergePlan(copyID, keeping: oldID)
        let removed = try await phone.ledger.answerImportMark(copyID, keeping: oldID, plan: current)
        #expect(removed == [copyID])
        let kept = try #require(try await phone.ledger.payment(oldID))
        #expect(Set(kept.importIDs ?? []) == [original, copy, alias])
        #expect(kept.keyImports == [key("original"): [original], key("copy"): [copy], key("copy-alias"): [alias]])
        #expect(try await phone.ledger.payment(second.newIDs[1])?.checkAgainst == [])
        let checks = try #require(try await phone.ledger.payment(otherID)?.checkAgainst)
        #expect(checks.contains(oldID) && !checks.contains(copyID) && Set(checks).count == checks.count)
        let repeated = try await phone.ledger.add(read([row("copy", name: "Moon Books", text: "Novel order"), row("same-file", name: "Star Bakery", text: "Bread order")]),
                                                  account: account, fileName: "fictional.csv")
        #expect(repeated.already == 2 && repeated.added == 0 && repeated.marked == 0)
        let exported = try await phone.export()
        #expect(exported.schema == 12)
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(exported.encoded())
        #expect(try await restored.export() == exported)
    }

    @Test func refusesMergeIfBothWereSeparateRowsOfAnImport() async throws {
        let phone = try await PhoneCountingTests.backend()
        let first = try await phone.ledger.add(read([row("cafe", name: "Cloud Café", text: "Card at river")]), account: account, fileName: "fictional.csv")
        let second = try await phone.ledger.add(read([row("books", text: "Novel order")]), account: account, fileName: "fictional.csv")
        let cafe = try #require(first.newIDs.first)
        let books = try #require(second.newIDs.first)
        _ = try await phone.ledger.add(read([row("books"), row("cafe")]), account: account, fileName: "fictional.csv")
        let before = try await phone.export()
        await #expect(throws: LedgerError.importsSharePayment) {
            _ = try await phone.ledger.answerImportMark(books, keeping: cafe)
        }
        #expect(try await phone.export() == before)
    }

    @Test func retriesAndFailedSavesDoNotChangeHistoryOrLeaveWritesStaged() async throws {
        let phone = try await PhoneCountingTests.backend()
        let file = ImportAttempt(file: bank([("Cloud Café", "Coffee", -2000)], name: "one.csv"))
        let first = try #require(try await phone.importFiles(attempts: [file]).first)
        let observed = await phone.ledger.batchObserver()
        let token = observed.token
        let retry = try #require(try await phone.importFiles(attempts: [file]).first)
        #expect(retry.added == first.added && retry.already == first.already && retry.marked == first.marked)
        #expect(observed.token == token)

        let before = try await phone.export()
        let books = ImportAttempt(file: bank([("", "Books", -2000)], name: "two.csv"))
        await phone.ledger.failNextSaveForTesting()
        await #expect(throws: CocoaError.self) { _ = try await phone.importFiles(attempts: [books]) }
        #expect(try await phone.export() == before)
        #expect(try await phone.ledger.pendingImportWork().isEmpty)
        _ = try await phone.importFiles(attempts: [books])
        let mark = try #require(try await phone.ledger.importMarks().first)
        let withMark = try await phone.export()
        await phone.ledger.failNextSaveForTesting()
        await #expect(throws: CocoaError.self) { try await phone.answerImportMark(mark.id, keeping: mark.candidates.first?.id) }
        #expect(try await phone.export() == withMark)
        let plan = try await phone.deletionPlan(file.id)
        await phone.ledger.failNextSaveForTesting()
        await #expect(throws: CocoaError.self) { try await phone.deleteImport(file.id, plan: plan) }
        #expect(try await phone.export() == withMark)
        try await phone.deleteImport(file.id, plan: plan)
        let staleRetry = try #require(try await phone.importFiles(attempts: [file]).first)
        #expect(staleRetry.deleted && staleRetry.failed)
        #expect(try await phone.ledger.payments().map(\.id) == [mark.id])
        _ = try await phone.importFiles([file.file])
        #expect(try await phone.ledger.payments().count == 2)
    }

    @Test func unreadableRowsMakeNoRecordAndAnAllDuplicateFileDoes() async throws {
        let phone = try await PhoneCountingTests.backend()
        let empty = try await phone.ledger.add(read([]), account: account, fileName: "empty.csv")
        #expect(empty.added == 0 && empty.already == 0)
        #expect(try await phone.export().imports.isEmpty && phone.summary.accounts == 0)
        let file = bank([("Moon Books", "Book", -2000)])
        let first = ImportAttempt(file: file), repeatSelection = ImportAttempt(file: file)
        let results = try await phone.importFiles(attempts: [first, repeatSelection])
        #expect(results.last?.added == 0 && results.last?.already == 1)
        let plan = try await phone.deletionPlan(repeatSelection.id)
        #expect(plan.deleted.isEmpty && plan.shared == 1)
        try await phone.deleteImport(repeatSelection.id, plan: plan)
        #expect(phone.summary.payments == 1 && phone.summary.imports == 1)
    }

    @Test(arguments: [false, true])
    func eitherOverlappingImportRetainsSharedPayments(secondFirst: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        let shared = ("Moon Books", "Book", -2000)
        let first = ImportAttempt(file: bank([shared, ("Cloud Café", "Coffee", -600)], name: "one.csv"))
        let second = ImportAttempt(file: bank([shared, ("Sea Shop", "Gift", -800)], name: "two.csv"))
        _ = try await phone.importFiles(attempts: [first, second])
        let order = secondFirst ? [second, first] : [first, second]
        let plan = try await phone.deletionPlan(order[0].id)
        #expect(plan.shared == 1 && plan.deleted.count == 1)
        try await phone.deleteImport(order[0].id, plan: plan)
        #expect(try await phone.ledger.payments().count == 2)
        let last = try await phone.deletionPlan(order[1].id)
        #expect(last.shared == 0 && last.deleted.count == 2)
        try await phone.deleteImport(order[1].id, plan: last)
        #expect(phone.summary.payments == 0 && phone.summary.accounts == 0 && phone.summary.imports == 0)
    }

    @Test func planNamesAndDeletionCleansReferencesWhileKeepingIndependentCashAndRules() async throws {
        let phone = try await PhoneCountingTests.backend()
        let removed = UUID(), kept = UUID()
        var expense = payment("expense", imports: [removed])
        expense.category = "groceries"
        expense.categorySource = .manual
        expense.ownName = "Fictional label"
        var income = payment("income", amount: "20.00", imports: [removed])
        income.paysBack = [LedgerPayback(payment: "kept-out", amount: "5.00")]
        var remainingIncome = payment("kept-in", amount: "20.00", imports: [kept])
        remainingIncome.paysBack = [LedgerPayback(payment: "expense", amount: "7.00")]
        let withdrawal = payment("withdrawal", amount: "-40.00", imports: [removed])
        let remainingExpense = payment("kept-out", imports: [kept])
        var receipt = card("card", shop: "Fictional shop")
        receipt.paymentID = expense.id
        receipt.category = "groceries"
        receipt.categorySource = .manual
        receipt.declined = [withdrawal.id, remainingExpense.id]
        let cashIn = cash(.in, source: nil).receipt(id: "cash-in")
        let paidFromBank = cash(.out, source: withdrawal.id).receipt(id: "spent-bank")
        let paidFromCash = cash(.out, source: cashIn.id).receipt(id: "spent-cash")
        let fixed = FixedCostMark(key: "bank:expense", side: .expenses, cadence: .monthly, anchor: expense.id)
        let export = LedgerExport(exported: day, accounts: [account],
            payments: [expense, income, withdrawal, remainingExpense, remainingIncome],
            categories: [ChosenCategory(id: "groceries", order: 0)], learned: [LearnedRule(merchant: "fictional", category: "groceries")],
            layouts: [], receipts: [receipt, cashIn, paidFromBank, paidFromCash], fixedCostMarks: [fixed],
            imports: [record(removed, count: 3), record(kept, count: 2)])
        let catalog = try #require(phone.catalog)
        try await phone.ledger.restore(export, catalog: catalog)
        let plan = try await phone.deletionPlan(removed)
        #expect(plan.deleted == ["expense", "income", "withdrawal"] && plan.shared == 0)
        #expect(plan.categories == 1 && plan.names == 1 && plan.joinedReceipts == 1 && plan.declinedPayments == 1)
        #expect(plan.paidFromReferences == 1 && plan.paybacks == 2 && plan.fixedCostMarks == 1)
        try await phone.deleteImport(removed, plan: plan)
        let cleaned = try await phone.export()
        #expect(cleaned.fixedCostMarks.isEmpty && cleaned.payments.allSatisfy { $0.paysBack == nil })
        #expect(cleaned.learned == export.learned)
        let cleanedCard = try #require(cleaned.receipts.first { $0.id == receipt.id })
        #expect(cleanedCard.state == .waiting && cleanedCard.category == receipt.category)
        #expect(cleanedCard.declined == ["kept-out"])
        #expect(cleaned.receipts.first { $0.id == paidFromBank.id }?.paidFrom == nil)
        #expect(cleaned.receipts.first { $0.id == paidFromCash.id }?.paidFrom == cashIn.id)
        try cleaned.validate(catalog: catalog)
        try await PhoneCountingTests.backend().restore(cleaned.encoded())
        await #expect(throws: LedgerError.notFound) { _ = try await phone.addCashEntry(cash(.out, source: withdrawal.id)) }
        await #expect(throws: LedgerError.notFound) { _ = try await phone.updateCashEntry(paidFromCash.id, with: cash(.out, source: withdrawal.id)) }
        await #expect(throws: LedgerError.notFound) { try await phone.setPaidFrom(paidFromBank.id, to: withdrawal.id) }
        #expect(try await phone.addCashEntry(cash(.out, source: cashIn.id)).paidFrom == cashIn.id)
        _ = try await phone.ledger.applyReceiptChoice(cleanedCard, paymentID: nil, declining: [withdrawal.id])
        #expect(try await phone.receipt(receipt.id)?.declined == ["kept-out"])
    }

    /// Review of 426d (#7): one "None of these" answer turns down every payment it was offered, so the plan counts the
    /// payments turned down, not the answers; the line says payments.
    @Test func oneNoneOfTheseAnswerCountsEachPaymentItTurnedDown() async throws {
        let phone = try await PhoneCountingTests.backend()
        let removed = UUID()
        let first = payment("first", imports: [removed]), second = payment("second", imports: [removed])
        var receipt = card("card", shop: "Fictional shop")
        receipt.declined = [first.id, second.id]   // what one answer stores (`answer(_:with: nil)` declines every option)
        let export = LedgerExport(exported: day, accounts: [account], payments: [first, second], categories: [],
                                  learned: [], layouts: [], receipts: [receipt], fixedCostMarks: [],
                                  imports: [record(removed, count: 2)])
        try await phone.ledger.restore(export, catalog: try #require(phone.catalog))
        let plan = try await phone.deletionPlan(removed)
        #expect(plan.declinedPayments == 2)
        let lines = ImportPresentation.deletion(plan, earlier: false, language: .english).items
        #expect(lines.contains("2 payments you turned down with “None of these” are forgotten."))
        #expect(!lines.contains { $0.contains("answers") })
    }

    /// Fix round 2 of 426d (#3): one payment two receipts turned down is one payment forgotten, not two.
    @Test func aPaymentTwoReceiptsTurnedDownCountsOnce() async throws {
        let phone = try await PhoneCountingTests.backend()
        let removed = UUID()
        let declined = payment("declined", imports: [removed])
        var first = card("card-1", shop: "Fictional shop")
        var second = card("card-2", shop: "Fictional kiosk")
        first.declined = [declined.id]
        second.declined = [declined.id]
        let export = LedgerExport(exported: day, accounts: [account], payments: [declined], categories: [],
                                  learned: [], layouts: [], receipts: [first, second], fixedCostMarks: [],
                                  imports: [record(removed, count: 1)])
        try await phone.ledger.restore(export, catalog: try #require(phone.catalog))
        let plan = try await phone.deletionPlan(removed)
        #expect(plan.declinedPayments == 1)
        let lines = ImportPresentation.deletion(plan, earlier: false, language: .english).items
        #expect(lines.contains("1 payment you turned down with “None of these” is forgotten."))
        #expect(!lines.contains { $0.contains("2 payments you turned down") })
    }

    @Test func deletionPlanNamesPaybacksLostWhenAnOwnTransferPairsAgain() async throws {
        let phone = try await PhoneCountingTests.backend()
        let removed = UUID(), kept = UUID(), incomingImport = UUID()
        let other = LedgerAccount(id: "fictional-savings", name: "Fictional Savings")
        var first = payment("first-out", imports: [removed], sequence: 1)
        first.counterparty = "Own account"
        first.category = CategoryCatalog.ownTransfers
        first.categorySource = .structural
        var second = payment("second-out", imports: [kept], sequence: 2)
        second.counterparty = "Own account"
        var inward = payment("transfer-in", account: other.id, amount: "20.00", imports: [incomingImport], sequence: 3)
        inward.counterparty = "Own account"
        inward.category = CategoryCatalog.ownTransfers
        inward.categorySource = .structural
        var repayment = payment("payback-in", amount: "4.00", imports: [kept], sequence: 4)
        repayment.paysBack = [LedgerPayback(payment: second.id, amount: "4.00")]
        let export = LedgerExport(exported: day, accounts: [account, other], payments: [first, second, inward, repayment],
                                 categories: [], learned: [], layouts: [],
                                 imports: [record(removed, count: 1), record(kept, count: 2),
                                           record(incomingImport, account: other.id, count: 1)])
        try await phone.ledger.restore(export, catalog: #require(phone.catalog))
        let plan = try await phone.deletionPlan(removed)
        #expect(plan.resorted == 1 && plan.paybacks == 0)
        #expect(plan.resortedPaybacks == [ImportPaybackRemoval(payer: repayment.id, expense: second.id)])
        #expect(ImportPresentation.deletion(plan, earlier: false, language: .english).items
            .contains("Sorting the remaining payments removes 1 payback link."))
        try await phone.deleteImport(removed, plan: plan)
        #expect(try await phone.payment(second.id)?.category == CategoryCatalog.ownTransfers)
        #expect(try await phone.payment(repayment.id)?.paysBack == nil)
    }

    @Test func stalePlansAndSortResultsAreRefused() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries"])
        let file = ImportAttempt(file: bank([("Cloud Café", "Coffee", -2000)]))
        _ = try await phone.importFiles(attempts: [file])
        let beforeImport = try await phone.deletionPlan(file.id)
        _ = try await phone.importFiles([bank([("Moon Books", "Books", -3000)])])
        await #expect(throws: BatchChangeError.changed) { try await phone.deleteImport(file.id, plan: beforeImport) }

        let beforeSort = try await phone.deletionPlan(file.id)
        let snapshot = try await phone.ledger.sortingSnapshot()
        let results = snapshot.ids.map { _ in SortResult(categoryId: "groceries", source: "starter") }
        try await phone.ledger.applySort(ids: snapshot.ids, results: results, fresh: Set(snapshot.ids), token: snapshot.token)
        await #expect(throws: BatchChangeError.changed) { try await phone.deleteImport(file.id, plan: beforeSort) }

        let beforeBatch = try await phone.deletionPlan(file.id)
        let dashboard = DashboardStore(phone: phone)
        await dashboard.reload()
        let changing = try #require(beforeBatch.deleted.first)
        _ = try await dashboard.rename(ids: [changing], to: "Another fictional name", scope: .payments)
        await #expect(throws: BatchChangeError.changed) { try await phone.deleteImport(file.id, plan: beforeBatch) }
        let oldSort = try await phone.ledger.sortingSnapshot()
        try await phone.deleteImport(file.id, plan: phone.deletionPlan(file.id))
        await #expect(throws: BatchChangeError.changed) {
            try await phone.ledger.applySort(ids: oldSort.ids, results: results, fresh: [], token: oldSort.token)
        }
        await #expect(throws: BatchChangeError.changed) {
            _ = try await dashboard.rename(ids: [changing], to: "Gone", scope: .payments)
        }
    }

    @Test func deletionResortsPayPalLinesInTheSaveWithoutMatchingOldReceipts() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let phone = try await PhoneTest.backend(storage: storage, chosen: ["groceries"])
        let bankShop = "PayPal Europe S.a.r.l. et Cie S.C.A"
        let paypal = ImportAttempt(file: ImportFile(name: "paypal.csv", data: Data("""
        Datum,Name,Typ,Währung,Brutto,Netto,Transaktionscode,Auswirkung auf Guthaben
        01.10.2026,Fiktivladen,Allgemeine Zahlung,EUR,"-18,90","-18,90",FICTIONAL-PAY,Debit
        01.10.2026,Fiktivladen,Bankgutschrift auf PayPal-Konto,EUR,"18,90","18,90",FICTIONAL-FUND,Credit
        """.utf8)))
        _ = try await phone.importFiles(attempts: [ImportAttempt(file: bank([(bankShop, "Ihr Einkauf bei Fiktivladen", -1890)])), paypal])
        let payments = try await phone.ledger.payments()
        let bank = try #require(payments.first { $0.source == "bank" })
        let purchase = try #require(payments.first { $0.source == "paypal" && $0.amountValue < 0 })
        #expect(bank.category == CategoryCatalog.ownTransfers)
        let waiting = card("receipt", shop: bankShop, amount: "18.90")
        try await phone.ledger.addReceipt(waiting)
        _ = try await phone.ledger.applyReceiptChoice(waiting, paymentID: purchase.id)
        let plan = try await phone.deletionPlan(paypal.id)
        #expect(plan.resorted == 1 && plan.joinedReceipts == 1)
        _ = try await phone.ledger.deleteImport(paypal.id, plan: plan)
        #expect(try await phone.payment(bank.id)?.category != CategoryCatalog.ownTransfers)
        #expect(try await phone.ledger.pendingImportWork().isEmpty)
        await phone.ledger.end()
        let reopened = try await PhoneTest.backend(storage: storage)
        #expect(try await reopened.ledger.pendingImportWork().isEmpty)
        #expect(try await reopened.payment(bank.id)?.category != CategoryCatalog.ownTransfers)
        #expect(try await reopened.receipt(waiting.id)?.state == .waiting)
        #expect(reopened.receiptQuestions.isEmpty)
    }

    @Test func olderDashboardCannotPublishAfterDeletion() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries"])
        let file = ImportAttempt(file: bank([("Cloud Café", "REWE", -2000)]))
        _ = try await phone.importFiles(attempts: [file])
        let entered = TestSignal(), resume = TestSignal()
        let publisher = WidgetSnapshotPublisher.temporary()
        var published: [WidgetSnapshot?] = []
        let widget = WidgetSnapshotPublisher(store: publisher.store, reloadTimelines: { published.append(publisher.store.load()) })
        let dashboard = DashboardStore(phone: phone, widgetPublisher: widget)
        dashboard.beforePublish = { candidate in
            if !candidate.transactions.isEmpty {
                entered.send()
                await resume.wait()
            }
        }
        let loading = Task { await dashboard.reload() }
        await entered.wait()
        try await phone.deleteImport(file.id, plan: phone.deletionPlan(file.id))
        resume.send()
        await loading.value
        #expect(dashboard.dashboard?.transactions.isEmpty == true)
        #expect(!published.isEmpty && published.allSatisfy { $0 == nil })
    }

    @Test func schema10GetsEarlierRecordsAndSchema11RejectsBadMemberships() async throws {
        let phone = try await PhoneCountingTests.backend()
        let other = LedgerAccount(id: "another", name: "Another Fictional Bank")
        let old = LedgerExport(schema: 10, exported: day, accounts: [account, other],
                               payments: [payment("one"), payment("two", account: other.id, sequence: 2)], categories: [], learned: [], layouts: [])
        try await phone.restore(old.encoded())
        let restored = try await phone.export()
        #expect(restored.schema == 12 && restored.imports.count == 2 && restored.imports.allSatisfy(\.earlier))
        #expect(restored.payments.allSatisfy { $0.keyImports == [$0.key: $0.importIDs ?? []] })
        let decoded = try LedgerExport.decode(restored.encoded())
        #expect(decoded.imports == restored.imports)
        let roundTrip = try await PhoneCountingTests.backend()
        try await roundTrip.restore(decoded.encoded())
        let backedUp = try await roundTrip.export()
        #expect(backedUp.payments == restored.payments)
        #expect(backedUp.imports.sorted { $0.id.uuidString < $1.id.uuidString }
                == restored.imports.sorted { $0.id.uuidString < $1.id.uuidString })
        let member = try #require(restored.payments[0].importIDs?.first)
        let otherMember = try #require(restored.payments[1].importIDs?.first)
        for malformed: [UUID] in [[], [UUID()], [member, member], [otherMember]] {
            var bad = restored
            bad.payments[0].importIDs = malformed
            #expect(throws: LedgerError.self) { _ = try LedgerExport.decode(bad.encoded()) }
        }
        let firstKey = restored.payments[0].key
        let otherKey = restored.payments[1].key
        var bad = restored
        bad.payments[0].keyImports = [key("alternate"): [member]]
        #expect(throws: LedgerError.self) { _ = try LedgerExport.decode(bad.encoded()) }
        for provenance: [UUID] in [[], [UUID()], [member, member], [otherMember]] {
            bad = restored
            bad.payments[0].keyImports = [firstKey: provenance]
            #expect(throws: LedgerError.self) { _ = try LedgerExport.decode(bad.encoded()) }
        }
        bad = restored
        bad.payments[0].keyImports?[firstKey + "-alternate"] = [member]
        #expect(throws: LedgerError.self) { _ = try LedgerExport.decode(bad.encoded()) }
        bad = restored
        bad.payments[0].keyImports?[otherKey] = [member]
        #expect(throws: LedgerError.self) { _ = try LedgerExport.decode(bad.encoded()) }
        bad = restored
        let unrecordedMembership = UUID()
        bad.imports.append(record(unrecordedMembership, account: restored.payments[0].account, count: 0))
        bad.payments[0].importIDs?.append(unrecordedMembership)
        #expect(throws: LedgerError.self) { _ = try LedgerExport.decode(bad.encoded()) }
        bad = restored
        bad.payments[0].checkAgainst = [bad.payments[1].id]
        #expect(throws: LedgerError.self) { _ = try LedgerExport.decode(bad.encoded()) }
        bad = restored
        bad.imports.append(bad.imports[0])
        #expect(throws: LedgerError.self) { _ = try LedgerExport.decode(bad.encoded()) }
    }

    private func cash(_ direction: ReceiptDirection, source: String?) -> CashEntryDraft {
        CashEntryDraft(direction: direction, amount: direction == .in ? 30 : 10,
                       date: day, what: "Fictional cash", category: nil, paidFrom: source)
    }

    private func card(_ id: String, shop: String, amount: String = "20.00") -> LedgerReceipt {
        LedgerReceipt(id: id, date: day, time: nil, shop: shop, total: amount, currency: "EUR", euroAmount: nil,
                      method: .card, category: nil, categorySource: .none, rows: [], from: "text", paymentID: nil,
                      created: Date(timeIntervalSinceReferenceDate: 123))
    }
}

extension ImportHistoryTests {
    @Test func chosenInclusionSurvivesRetryAndDuplicateOnlyImportReactivatesTheSameBooking() async throws {
        let phone = try await PhoneCountingTests.backend()
        let attempt = UUID(), copyAttempt = UUID()
        let file = read([row("shared", balance: "83.46")])
        let first = try await phone.ledger.add(file, account: account, fileName: "first.csv", attemptID: attempt)
        let id = try #require(first.newIDs.first)
        try await phone.setImportLeftOut(attempt, to: true)
        #expect(try await phone.ledger.countedPayments().ids.isEmpty)
        let retry = try await phone.ledger.add(file, account: account, fileName: "first.csv", attemptID: attempt)
        #expect(retry.added == 1)
        #expect(try await phone.ledger.countedPayments().ids.isEmpty)
        let copy = try await phone.ledger.add(read([row("shared")]), account: account, fileName: "copy.csv", attemptID: copyAttempt)
        #expect(copy.added == 0 && copy.already == 1)
        let included = try await phone.ledger.countedPayments()
        #expect(included.ids == [id])
        let context = try await phone.ledger.enginePhoneLedger(counted: included, stored: phone.ledger.allStoredPayments(),
            accounts: phone.ledger.accounts(), admission: PaymentAdmission(phone.ledger.importRecords()))
        #expect(context.balanceObservations.isEmpty)
        #expect(context.balanceBreaks.map(\.reason) == [.leftOutBalance])
        #expect(context.importSpans.count == 2)
        try await phone.setImportLeftOut(attempt, to: false)
        let takenBack = try await phone.ledger.countedPayments()
        let reopened = try await phone.ledger.enginePhoneLedger(counted: takenBack, stored: phone.ledger.allStoredPayments(),
            accounts: phone.ledger.accounts(), admission: PaymentAdmission(phone.ledger.importRecords()))
        #expect(reopened.balanceObservations.map(\.cents) == [8346])
        #expect(reopened.balanceBreaks.isEmpty)
    }

    @Test func deletePlansShowAllThreeOutcomesAndPreserveDetachedGaps() async throws {
        let phone = try await PhoneCountingTests.backend()
        let main = UUID(), active = UUID(), inactive = UUID()
        let seed = try await phone.ledger.add(read([row("sole"), row("live"), row("dormant")]),
            account: account, fileName: "main.csv", attemptID: main)
        _ = try await phone.ledger.add(read([row("live")]), account: account, fileName: "live.csv", attemptID: active)
        _ = try await phone.ledger.add(read([row("dormant")]), account: account, fileName: "dormant.csv", attemptID: inactive)
        try await phone.setImportLeftOut(inactive, to: true)
        let plan = try await phone.deletionPlan(main)
        #expect(plan.deleted == [seed.newIDs[0]])
        #expect(plan.retainedCounted == [seed.newIDs[1]])
        #expect(plan.retainedLeftOut == [seed.newIDs[2]])
        #expect(plan.newlyLeftOut == plan.retainedLeftOut)
        try await phone.setImportLeftOut(inactive, to: false)
        await #expect(throws: BatchChangeError.changed) { try await phone.deleteImport(main, plan: plan) }
        for id in [main, active, inactive] {
            try await phone.deleteImport(id, plan: phone.deletionPlan(id))
        }
        let export = try await phone.export()
        #expect(export.accounts.isEmpty && export.deletionGaps.count == 3)
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(export.encoded())
        _ = try await restored.ledger.add(read([row("sole")]), account: account, fileName: "later.csv")
        #expect(try await restored.export().deletionGaps == export.deletionGaps)
    }

    @Test func failedToggleAndFullyLeftOutRestore() async throws {
        let phone = try await PhoneCountingTests.backend()
        let id = UUID()
        _ = try await phone.ledger.add(read([row("one")]), account: account, fileName: "one.csv", attemptID: id)
        await phone.ledger.failNextSaveForTesting()
        await #expect(throws: CocoaError.self) { try await phone.setImportLeftOut(id, to: true) }
        #expect(try await phone.ledger.countedPayments().rows.count == 1)
        try await phone.setImportLeftOut(id, to: true)
        let backup = try await phone.export().encoded()
        await #expect(throws: LedgerError.notEmpty) { try await phone.restore(backup) }
        let restored = try await PhoneCountingTests.backend()
        try await restored.restore(backup)
        #expect(try await restored.ledger.importRecords().first?.isLeftOut == true)
        #expect(try await restored.ledger.countedPayments().ids.isEmpty)
        #expect(restored.summary.payments == 1)
        var object = try #require(JSONSerialization.jsonObject(with: backup) as? [String: Any])
        var imports = try #require(object["imports"] as? [[String: Any]])
        imports[0].removeValue(forKey: "isLeftOut")
        object["imports"] = imports
        #expect(throws: LedgerError.self) { try LedgerExport.decode(JSONSerialization.data(withJSONObject: object)) }
        object["schema"] = 11
        let legacy = try LedgerExport.decode(JSONSerialization.data(withJSONObject: object))
        #expect(legacy.imports.first?.isLeftOut == false)
    }
}

extension ImportHistoryTests {
    @Test func anOverlapBalancePreventsPairingADifferentPurchase() async throws {
        let phone = try await PhoneCountingTests.backend()
        let first = try await phone.ledger.add(read([row("first", name: "Fictional Bakery")]), account: account,
                                               fileName: "no-balance.csv")
        let overlap = try await phone.ledger.add(read([row("overlap", name: "Fictional Bakery", balance: "800.00")]),
                                                 account: account, fileName: "overlap.csv")
        #expect(overlap.already == 1 && overlap.added == 0)
        let id = try #require(first.newIDs.first)
        let observed = try #require(try await phone.ledger.allStoredPayment(id))
        #expect(observed.bankBalance == nil && observed.balanceEvidence?.map(\.cents) == [80000])
        let third = try await phone.ledger.add(read([row("different", name: "Fictional Bakery", balance: "780.00")]),
                                               account: account, fileName: "different.csv")
        #expect(third.already == 0 && third.added == 1 && third.marked == 1)
        let mark = try #require(try await phone.ledger.importMarks().first)
        #expect(mark.candidates.first?.conflicts.contains(.balance) == true)
        #expect(try await phone.dashboard().total.expense == 40)
    }

    @Test func deletionGapsStopOnEitherSideOfARetainedBooking() async throws {
        let phone = try await PhoneCountingTests.backend()
        let main = UUID()
        func booking(_ day: String) -> BankTxn {
            BankTxn(externalId: day, bookingDate: day, amount: "-20.00", currency: "EUR", description: "Fictional purchase")
        }
        let days = ["2026-10-01", "2026-10-02", "2026-10-03", "2026-10-04", "2026-10-05"]
        _ = try await phone.ledger.add(read(days.map(booking)), account: account, fileName: "main.csv", attemptID: main)
        _ = try await phone.ledger.add(read([booking(days[2])]), account: account, fileName: "overlap.csv")
        try await phone.deleteImport(main, plan: phone.deletionPlan(main))
        let gaps = try await phone.ledger.deletionGaps()
        #expect(gaps == [
            DeletionGap(account: account.id, currency: "EUR", firstDay: days[0], lastDay: days[1]),
            DeletionGap(account: account.id, currency: "EUR", firstDay: days[3], lastDay: days[4])
        ])
        #expect(try await phone.ledger.countedPayments().rows.map(\.bookingDate) == [days[2]])
    }

    @Test func mergePreviewShowsTheRetainedBookingAndItsLinksReturning() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["other"])
        let omitted = UUID()
        let first = try await phone.ledger.add(read([row("kept", text: "River card payment")]),
                                               account: account, fileName: "kept.csv", attemptID: omitted)
        let kept = try #require(first.newIDs.first)
        try await phone.ledger.setCategory(kept, category: "other", source: .manual)
        let incoming = BankTxn(externalId: "payer", bookingDate: "2026-10-02", amount: "15.00",
                               currency: "EUR", description: "Fictional friend")
        let paid = try await phone.ledger.add(read([incoming]), account: account, fileName: "payer.csv")
        let payer = try #require(paid.newIDs.first)
        _ = try await phone.setPayback(from: payer, to: kept, amount: 10)
        let receipt = card("retained-receipt", shop: "Fictional shop")
        try await phone.ledger.addReceipt(receipt)
        guard case .joined = try await phone.ledger.applyReceiptChoice(receipt, paymentID: kept) else {
            Issue.record("Expected the fixture receipt to join the retained booking")
            return
        }
        let possibleCopy = try await phone.ledger.add(read([row("copy", name: "Moon Books", text: "Novel order")]),
                                                      account: account, fileName: "copy.csv")
        let copy = try #require(possibleCopy.newIDs.first)
        try await phone.setImportLeftOut(omitted, to: true)
        let plan = try await phone.mergePlan(copy, keeping: kept)
        #expect(plan.reactivation?.payment.id == kept && plan.reactivation?.payment.category == "other")
        #expect(plan.reactivation?.joinedReceipt?.id == receipt.id)
        #expect(plan.reactivation?.paybacks == [ImportPaybackRemoval(payer: payer, expense: kept)])
        try await phone.answerImportMark(copy, keeping: kept, plan: plan)
        #expect(try await phone.ledger.countedPayments().ids == [payer, kept])
        #expect(try await phone.receipt(receipt.id)?.paymentID == kept)
    }

    enum BalanceHistory: CaseIterable { case migratedV9, restoredSchema11, deletedSupplier }

    @Test(arguments: BalanceHistory.allCases, ["780.00", "800.00"])
    func unattributedTableBalanceRaisesDoubtButAllowsMerge(history: BalanceHistory, amount: String) async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let original = UUID()
        var stored = payment("original", imports: [original])
        stored.counterparty = "Fictional Bakery"
        stored.balance = "800.00"
        stored.bankBalance = "800.00"
        let phone: PhoneBackend
        let kept: String
        switch history {
        case .migratedV9:
            try await PhoneStoreTests.writeV9(storage, payments: [stored], imports: [record(original, count: 1)], account: account.id)
            phone = try await PhoneTest.backend(storage: storage)
            let migrated = try #require(try await phone.ledger.importRecords().first)
            #expect(migrated.id == original && migrated.balanceBreakFirstDay == nil && migrated.balanceBreakLastDay == nil)
            kept = stored.id
        case .restoredSchema11:
            phone = try await PhoneCountingTests.backend()
            let backup = LedgerExport(schema: 11, exported: day, accounts: [account], payments: [stored], categories: [],
                                      learned: [], layouts: [], imports: [record(original, count: 1)])
            try await phone.restore(backup.encoded())
            kept = stored.id
        case .deletedSupplier:
            phone = try await PhoneCountingTests.backend()
            let first = try await phone.ledger.add(read([row("original", name: "Fictional Bakery", balance: "800.00")]),
                                                   account: account, fileName: "original.csv", attemptID: original)
            kept = try #require(first.newIDs.first)
            let copy = try await phone.ledger.add(read([row("survivor", name: "Fictional Bakery")]),
                                                  account: account, fileName: "survivor.csv")
            #expect(copy.already == 1)
            try await phone.deleteImport(original, plan: phone.deletionPlan(original))
        }
        let previous = try #require(try await phone.ledger.allStoredPayment(kept))
        #expect(previous.balanceEvidence == nil && ImportBookingEvidence(previous).shownBalances == [800])
        let next = try await phone.ledger.add(read([row("next", name: "Fictional Bakery", balance: amount)]),
                                              account: account, fileName: "next.csv")
        if amount == "800.00" {
            #expect(next.already == 1 && next.added == 0 && next.marked == 0)
        } else {
            #expect(next.already == 0 && next.added == 1 && next.marked == 1)
            let mark = try #require(try await phone.ledger.importMarks().first)
            #expect(mark.candidates.first?.differences.contains(.balance) == true)
            #expect(mark.candidates.first?.conflicts == [])
            try await phone.answerImportMark(mark.id, keeping: kept, plan: phone.mergePlan(mark.id, keeping: kept))
            let merged = try #require(try await phone.ledger.allStoredPayment(kept))
            #expect(merged.bankBalance == "800.00" && merged.balanceEvidence?.map(\.cents) == [78000])
            let later = try await phone.ledger.add(read([row("later", name: "Fictional Bakery", balance: "780.00")]),
                                                   account: account, fileName: "later.csv")
            #expect(later.already == 1 && later.marked == 0)
        }
    }

    @Test(arguments: [false, true])
    func attributedTableBalanceBlocksAMerge(earlier: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        let kept: String
        if earlier {
            var stored = payment("legacy")
            stored.balance = "800.00"
            stored.raw = .object(["Fictional balance": .string("800.00")])
            stored.counterparty = "Fictional Bakery"
            let backup = LedgerExport(schema: 10, exported: day, accounts: [account], payments: [stored], categories: [],
                                      learned: [], layouts: [])
            try await phone.ledger.restore(backup, catalog: #require(phone.catalog))
            kept = stored.id
        } else {
            let first = try await phone.ledger.add(read([row("first", name: "Fictional Bakery", balance: "800.00")]),
                                                   account: account, fileName: "original.csv")
            kept = try #require(first.newIDs.first)
        }
        let next = try await phone.ledger.add(read([row("next", name: "Fictional Bakery", balance: "780.00")]),
                                              account: account, fileName: "next.csv")
        #expect(next.already == 0 && next.marked == 1)
        let mark = try #require(try await phone.ledger.importMarks().first)
        #expect(mark.candidates.first?.conflicts == [.balance])
        await #expect(throws: LedgerError.importMatchConflict([.balance])) {
            try await phone.mergePlan(mark.id, keeping: kept)
        }
    }

    @Test func noMarkWhenTheOnlyConflictingCandidateWasPairedToAnotherRow() async throws {
        let phone = try await PhoneCountingTests.backend()
        _ = try await phone.ledger.add(read([row("original", name: "Fictional Bakery", balance: "800.00")]),
                                      account: account, fileName: "original.csv")
        let next = try await phone.ledger.add(read([row("equal", name: "Fictional Bakery", balance: "800.00"),
                                                    row("conflict", name: "Fictional Bakery", balance: "780.00")]),
                                              account: account, fileName: "next.csv")
        #expect(next.already == 1 && next.added == 1 && next.marked == 0)
        #expect(try await phone.ledger.importMarks().isEmpty)
    }

    @Test func reviewShowsEveryTableBalanceInOrder() throws {
        var stored = payment("multiple", imports: [])
        stored.balanceEvidence = [.init(cents: 81000, suppliers: [UUID()]), .init(cents: 80000, suppliers: [UUID()])]
        let balance = try #require(ImportPresentation.fields(stored, comparing: [.balance], language: .english).first { $0.id == .balance })
        #expect(balance.value == "€800.00 · €810.00")
    }

    @Test func laterImportMergeAndDeletionKeepUnreadableEvidenceOnTheRetainedBooking() async throws {
        let phone = try await PhoneCountingTests.backend()
        let first = try await phone.ledger.add(read([row("first", name: "Fictional Bakery", balance: "800.00")]),
                                               account: account, fileName: "first.csv")
        let kept = try #require(first.newIDs.first)
        try await phone.ledger.damageBalanceBlob(for: kept, accountBlob: false)
        let original = try #require(try await phone.ledger.storedBalanceBlob(for: kept))
        let overlap = try await phone.ledger.add(read([row("overlap", name: "Fictional Bakery", balance: "800.00")]),
                                                 account: account, fileName: "overlap.csv")
        #expect(overlap.already == 1)
        #expect(try await phone.ledger.storedBalanceBlob(for: kept) == original)
        let mergedFile = UUID()
        let next = try await phone.ledger.add(read([row("next", name: "Fictional Bakery", balance: "780.00")]),
                                              account: account, fileName: "next.csv", attemptID: mergedFile)
        let copy = try #require(next.newIDs.first)
        try await phone.answerImportMark(copy, keeping: kept, plan: phone.mergePlan(copy, keeping: kept))
        #expect(try await phone.ledger.storedBalanceBlob(for: kept) == original)
        try await phone.deleteImport(mergedFile, plan: phone.deletionPlan(mergedFile))
        #expect(try await phone.ledger.storedBalanceBlob(for: kept) == original)
        #expect(try await phone.ledger.importHistory().malformedBalanceCount == 1)
        await #expect(throws: LedgerError.unreadableBackupBalances(1)) { try await phone.export() }
    }

    @Test func mergePreviewShowsReturningCashSourcesAndFixedCostMarks() async throws {
        let phone = try await PhoneCountingTests.backend()
        let omitted = UUID(), included = UUID()
        let kept = payment("withdrawal", imports: [omitted])
        var copy = payment("copy", imports: [included])
        copy.checkAgainst = [kept.id]
        var leftOut = record(omitted, count: 1)
        leftOut.isLeftOut = true
        let receipt = cash(.out, source: kept.id).receipt(id: "spent-cash")
        let fixed = FixedCostMark(key: "bank:withdrawal", side: .expenses, cadence: .monthly, anchor: kept.id)
        let backup = LedgerExport(exported: day, accounts: [account], payments: [kept, copy], categories: [], learned: [],
                                  layouts: [], receipts: [receipt], fixedCostMarks: [fixed], imports: [leftOut, record(included, count: 1)])
        try await phone.ledger.restore(backup, catalog: #require(phone.catalog))
        let plan = try await phone.mergePlan(copy.id, keeping: kept.id)
        #expect(plan.reactivation?.paidFromReceipts.map(\.id) == [receipt.id])
        #expect(plan.reactivation?.fixedCostMarks == [fixed])
        try await phone.answerImportMark(copy.id, keeping: kept.id, plan: plan)
        #expect(try await phone.ledger.countedPayments().ids == [kept.id])
        #expect(try await phone.ledger.receipt(receipt.id)?.paidFrom == kept.id)
        #expect(try await phone.ledger.fixedCostMarks() == [fixed])
    }
}
