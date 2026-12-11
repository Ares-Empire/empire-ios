import Foundation
import Testing
@testable import Aresium

@MainActor
struct AccountsIntegrationTests {
    private func statement(checked: Bool) -> ImportFile {
        let closing = checked ? """
            <Bal><Tp><CdOrPrtry><Cd>CLBD</Cd></CdOrPrtry></Tp><Amt Ccy="EUR">107.67</Amt><CdtDbtInd>CRDT</CdtDbtInd></Bal>
            """ : ""
        return ImportFile(name: checked ? "checked.xml" : "unchecked.xml", data: Data("""
            <Document><BkToCstmrStmt><Stmt>
              <Acct><Id><IBAN>DE55120300000000556699</IBAN></Id><Ccy>EUR</Ccy></Acct>
              <Bal><Tp><CdOrPrtry><Cd>OPBD</Cd></CdOrPrtry></Tp><Amt Ccy="EUR">100.00</Amt><CdtDbtInd>CRDT</CdtDbtInd></Bal>
              \(closing)
              <Ntry><Amt Ccy="EUR">12.34</Amt><CdtDbtInd>DBIT</CdtDbtInd><BookgDt><Dt>2026-10-02</Dt></BookgDt>
                <AcctSvcrRef>FICT-OUT</AcctSvcrRef><AddtlNtryInf>Fictional books</AddtlNtryInf></Ntry>
              <Ntry><Amt Ccy="EUR">20.01</Amt><CdtDbtInd>CRDT</CdtDbtInd><BookgDt><Dt>2026-10-03</Dt></BookgDt>
                <AcctSvcrRef>FICT-IN</AcctSvcrRef><AddtlNtryInf>Fictional refund</AddtlNtryInf></Ntry>
            </Stmt></BkToCstmrStmt></Document>
            """.utf8))
    }

    @Test func checkedStatementSuppliesAnAnchorForExistingBookings() async throws {
        let phone = try await PhoneCountingTests.backend()
        let unchecked = try #require(try await phone.importFiles([statement(checked: false)]).first)
        #expect(unchecked.added == 2)
        let before = try #require(try await phone.dashboard().accounts)
        #expect(before.latest.knownCount == 0 && before.latest.totalCents == nil)
        #expect(try await phone.export().payments.allSatisfy { $0.balance == nil && ($0.balanceEvidence ?? []).isEmpty })

        let checked = try #require(try await phone.importFiles([statement(checked: true)]).first)
        #expect(checked.added == 0 && checked.already == 2)
        let dashboard = try await phone.dashboard()
        let accounts = try #require(dashboard.accounts)
        #expect(accounts.error == nil && accounts.latest.knownCount == 1)
        #expect(accounts.latest.totalCents == 10_767)
        #expect(accounts.latest.rows.first?.source == "bank")
        #expect(accounts.latest.rows.first?.sourceDay == "2026-10-03")
        let month = try #require(accounts.months["2026-10"])
        #expect(month.bookedChangeCents == 767 && month.resultCents == 767)
        let backup = try await phone.export()
        #expect(backup.payments.allSatisfy { $0.balance == nil && $0.balanceEvidence?.first?.calculated == true })
        let checkedImport = try #require(backup.imports.first { $0.fileName == checked.name })
        try await phone.setImportLeftOut(checkedImport.id, to: true)
        let excluded = try #require(try await phone.dashboard().accounts)
        #expect(excluded.latest.totalCents == nil && excluded.months["2026-10"]?.bookedChangeCents == 767)

        let restored = try await PhoneCountingTests.backend(engine: phone.engine)
        try await restored.restore(backup.encoded())
        #expect(try await restored.dashboard().accounts == accounts)
    }

    private func camt(_ body: String, name: String = "statement.xml") -> ImportFile {
        ImportFile(name: name, data: Data("""
            <Document><BkToCstmrStmt><Stmt>
              <Acct><Id><IBAN>DE55120300000000556699</IBAN></Id><Ccy>EUR</Ccy></Acct>
              \(body)
            </Stmt></BkToCstmrStmt></Document>
            """.utf8))
    }

    private func balance(_ code: String, _ amount: String) -> String {
        """
        <Bal><Tp><CdOrPrtry><Cd>\(code)</Cd></CdOrPrtry></Tp>
          <Amt Ccy="EUR">\(amount)</Amt><CdtDbtInd>CRDT</CdtDbtInd></Bal>
        """
    }

    private func entry(_ day: String, amount: String, ref: String) -> String {
        """
        <Ntry><Amt Ccy="EUR">\(amount)</Amt><CdtDbtInd>DBIT</CdtDbtInd>
          <BookgDt><Dt>\(day)</Dt></BookgDt><AcctSvcrRef>\(ref)</AcctSvcrRef></Ntry>
        """
    }

    enum MiddleStatement: CaseIterable {
        case skippedFirstDay, skippedLastDay, mismatch, missingClosing
    }

    @Test(arguments: MiddleStatement.allCases)
    func unreliableStatementsBreakAccountsAcrossTheWholePeriod(kind: MiddleStatement) async throws {
        let phone = try await PhoneCountingTests.backend()
        let period = "<FrToDt><FrDtTm>2026-10-06T00:00:00</FrDtTm><ToDtTm>2026-10-09T23:59:59</ToDtTm></FrToDt>"
        var body = period + balance("OPBD", "107.67") + entry("2026-10-07", amount: "1.00", ref: "FICT-MIDDLE")
        switch kind {
        case .skippedFirstDay: body += entry("2026-10-06", amount: "unreadable", ref: "FICT-SKIPPED")
        case .skippedLastDay: body += entry("2026-10-09", amount: "unreadable", ref: "FICT-SKIPPED")
        case .mismatch: body += balance("CLBD", "106.66")
        case .missingClosing: break
        }
        let middle = ImportAttempt(file: camt(body, name: "middle.xml"))
        let later = camt(balance("OPBD", "106.67") + balance("CLBD", "105.67")
                         + entry("2026-10-12", amount: "1.00", ref: "FICT-LATER"))
        let results = try await phone.importFiles(attempts: [
            ImportAttempt(file: statement(checked: true)), middle, ImportAttempt(file: later)
        ])
        #expect(results.map(\.added) == [2, 1, 1])
        let skipped = kind == .skippedFirstDay || kind == .skippedLastDay ? 1 : 0
        #expect(results[1].skippedBookedCount == skipped)
        let dashboard = try await phone.dashboard()
        let days = try #require(dashboard.byMonth["2026-10"]?.dayBalance)
        #expect(days[4] == 107.67 && days[11] == 105.67)
        let record = try #require(try await phone.export().imports.first { $0.id == middle.id })
        if kind == .missingClosing {
            #expect(Array(days[5...8]) == [107.67, 106.67, 106.67, 106.67])
            #expect(record.balanceBreakFirstDay == nil && record.balanceBreakLastDay == nil)
        } else {
            #expect(days[5...8].allSatisfy { $0 == nil })
            #expect(record.balanceBreakFirstDay == "2026-10-06" && record.balanceBreakLastDay == "2026-10-09")
            try await phone.setImportLeftOut(middle.id, to: true)
            #expect(try await phone.dashboard().byMonth["2026-10"]?.dayBalance[5...8].allSatisfy { $0 == nil } == true)
            let copy = try #require(try await phone.importFiles([middle.file]).first)
            #expect(copy.added == 0 && copy.already == 1)
            let repeated = try await phone.export().imports.filter { $0.fileName == middle.file.name }
            #expect(repeated.count == 2 && repeated.allSatisfy {
                $0.balanceBreakFirstDay == "2026-10-06" && $0.balanceBreakLastDay == "2026-10-09"
            })
            #expect(try await phone.dashboard().byMonth["2026-10"]?.dayBalance[5...8].allSatisfy { $0 == nil } == true)
        }
    }

    @Test(arguments: [false, true])
    func allSkippedRecordsTheImportWithOpenEnds(hasHistory: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        if hasHistory { _ = try await phone.importFiles([statement(checked: true)]) }
        let file = camt("<Ntry><Amt Ccy=\"EUR\">unreadable</Amt></Ntry>")
        let attempt = ImportAttempt(file: file)
        let result = try #require(try await phone.importFiles(attempts: [attempt]).first)
        #expect(result.added == 0 && result.skippedBookedCount == 1 && result.accountID != nil)
        let record = try #require(try await phone.export().imports.first { $0.id == attempt.id })
        let nextDay = try #require(ReceiptDay.calendar.date(byAdding: .day, value: 1, to: record.importedAt))
        #expect(record.balanceBreakFirstDay == "1900-01-01")
        #expect(record.balanceBreakLastDay == LedgerExport.day(nextDay))
        let replay = try #require(try await phone.importFiles(attempts: [attempt]).first)
        #expect(replay.replayedAttempt && replay.skippedBookedCount == 1)
        #expect(try await phone.export().imports.filter { $0.id == attempt.id }.count == 1)
        if hasHistory, LedgerExport.day(nextDay) >= "2026-10-03" {
            #expect(try await phone.dashboard().accounts?.latest.totalCents == nil)
        }
    }

    @Test(arguments: [false, true])
    func deletingAMarkedImportKeepsItsWholeBreak(hasReadableBooking: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        let period = "<FrToDt><FrDt>2026-10-06</FrDt><ToDt>2026-10-09</ToDt></FrToDt>"
        let skipped = entry("2026-10-06", amount: "unreadable", ref: "FICT-SKIPPED")
        let readable = hasReadableBooking ? entry("2026-10-08", amount: "1.00", ref: "FICT-READABLE") : ""
        let middle = ImportAttempt(file: camt(period + skipped + readable, name: "middle.xml"))
        let later = camt(balance("OPBD", "106.67") + balance("CLBD", "105.67")
                         + entry("2026-10-12", amount: "1.00", ref: "FICT-LATER"))
        let results = try await phone.importFiles(attempts: [
            ImportAttempt(file: statement(checked: true)), middle, ImportAttempt(file: later)
        ])
        #expect(results[1].added == (hasReadableBooking ? 1 : 0))
        let account = try #require(results[1].accountID)
        let plan = try await phone.deletionPlan(middle.id)
        try await phone.deleteImport(middle.id, plan: plan)

        let backup = try await phone.export()
        #expect(!backup.imports.contains { $0.id == middle.id })
        #expect(backup.deletionGaps.contains(DeletionGap(account: account, currency: "EUR",
                                                         firstDay: "2026-10-06", lastDay: "2026-10-09")))
        let restored = try await PhoneCountingTests.backend(engine: phone.engine)
        try await restored.restore(backup.encoded())
        #expect(try await restored.export().deletionGaps == backup.deletionGaps)
        for backend in [phone, restored] {
            let days = try #require(try await backend.dashboard().byMonth["2026-10"]?.dayBalance)
            #expect(days[4] == 107.67 && days[11] == 105.67)
            #expect(days[5...8].allSatisfy { $0 == nil })
        }
    }

    // design row 22
    @Test func undatedStatementUsesGregorianDaysAndRestores() async throws {
        let phone = try await PhoneCountingTests.backend()
        _ = try await phone.importFiles([statement(checked: true)])
        let date = try #require(ReceiptDay.date("2026-10-10"))
        var hebrew = Calendar(identifier: .hebrew)
        hebrew.locale = Locale(identifier: "he_IL")
        hebrew.timeZone = .current
        #expect(hebrew.component(.year, from: date) != 2026)
        #expect(LedgerExport.day(date, calendar: hebrew) == "2026-10-10")

        let file = camt(entry("2026-10-07", amount: "1.00", ref: "FICT-READABLE") + "<Ntry/>")
        let read = try await phone.engine.readBankFile(file.data, layouts: [])
        let id = UUID()
        _ = try await phone.ledger.add(read, account: AccountKey.account(for: read), fileName: file.name,
                                       attemptID: id, at: date)
        let backup = try await phone.export()
        let marked = try #require(backup.imports.first { $0.id == id })
        #expect(LedgerExport.isDay(LedgerExport.openBreakStart))
        #expect(marked.balanceBreakFirstDay == "1900-01-01")
        #expect(marked.balanceBreakLastDay == "2026-10-11")
        let restored = try await PhoneCountingTests.backend(engine: phone.engine)
        try await restored.restore(backup.encoded())
        let restoredRecord = try #require(try await restored.export().imports.first { $0.id == id })
        #expect(restoredRecord.balanceBreakFirstDay == marked.balanceBreakFirstDay)
        #expect(restoredRecord.balanceBreakLastDay == marked.balanceBreakLastDay)
    }

    private func mt940(_ body: String, name: String = "statement.sta") -> ImportFile {
        ImportFile(name: name, data: Data("""
            :20:FICT
            :25:DE55120300000000556699
            \(body)
            -

            """.utf8))
    }

    private var septemberFinalPage: ImportFile {
        mt940("""
            :60M:C260930EUR100,00
            :61:260999D5,00NMSCNONREF
            :61:260920D10,00NMSCNONREF
            :62F:C260930EUR90,00
            """)
    }

    private func importAtSeptemberEnd(_ file: ImportFile) async throws -> LedgerImport {
        let phone = try await PhoneCountingTests.backend()
        let read = try await phone.engine.readBankFile(file.data, layouts: [])
        let date = try #require(ReceiptDay.date("2026-09-30"))
        _ = try await phone.ledger.add(read, account: AccountKey.account(for: read), fileName: file.name, at: date)
        return try #require(try await phone.export().imports.first)
    }

    // design row 2
    @Test func standaloneFinalPageStoresAnOpenStart() async throws {
        let record = try await importAtSeptemberEnd(septemberFinalPage)
        #expect(record.balanceBreakFirstDay == "1900-01-01")
        #expect(record.balanceBreakLastDay == "2026-09-30")
    }

    // design row 3
    @Test func standaloneFirstPageStoresTheDayAfterImportAsItsEnd() async throws {
        let file = mt940("""
            :60F:C260901EUR100,00
            :61:260999D5,00NMSCNONREF
            :62M:C260930EUR100,00
            """)
        let record = try await importAtSeptemberEnd(file)
        #expect(record.balanceBreakFirstDay == "2026-09-01")
        #expect(record.balanceBreakLastDay == "2026-10-01")
    }

    // design row 4
    @Test func standaloneMiddlePageStoresTwoOpenEnds() async throws {
        let file = mt940("""
            :60M:C260915EUR100,00
            :61:260920D10,00NMSCNONREF
            :62M:C260930EUR89,00
            """)
        let record = try await importAtSeptemberEnd(file)
        #expect(record.balanceBreakFirstDay == "1900-01-01")
        #expect(record.balanceBreakLastDay == "2026-10-01")
    }

    // Lead addition to design row 4: a booking dated after the day after import extends the open end to it.
    @Test func openEndReachesALaterBookingInTheFile() async throws {
        let file = mt940("""
            :60M:C260915EUR100,00
            :61:261005D10,00NMSCNONREF
            :62M:C260930EUR89,00
            """)
        let record = try await importAtSeptemberEnd(file)
        #expect(record.balanceBreakFirstDay == "1900-01-01")
        #expect(record.balanceBreakLastDay == "2026-10-05")
    }

    // design row 18
    @Test func zipWithAnOpenMemberStoresAnOpenStart() async throws {
        // The archive contains two made-up MT940 members for the same account. closed.sta mismatches between
        // September 1 and 15, and open.sta is the final page above. Packed with the engine's fflate library.
        let data = try #require(Data(base64Encoded: """
            UEsDBBQAAAAIACYoi10upPzrUQAAAGsAAAAKAAAAY2xvc2VkLnN0YS2KQQqAMAwE732LwiaaQHKt
            LXiwQtX/f8UUuredGWd4PfObnMWPIkKMDXMiqmbJFdUzKwxUvk7AAgQlH4xwSPx2PbndrZcahmdP
            Er3tI1/TD1BLAwQUAAAACAAmKItdFrTk7VgAAACGAAAACAAAAG9wZW4uc3RhVYxLCoAwDET3PYvC
            NJJAsu0HXLRC1ftfxVZEdHYzb3hGsLyGwxmxxcTsCQueMIuoOhMUCyTQBelsHpiAvnobm2rk3mvZ
            Q91qS/klhOjH9Ycof1R6m2Z3AVBLAQIUABQAAAAIACYoi10upPzrUQAAAGsAAAAKAAAAAAAAAAAA
            AAAAAAAAAABjbG9zZWQuc3RhUEsBAhQAFAAAAAgAJiiLXRa05O1YAAAAhgAAAAgAAAAAAAAAAAAA
            AAAAeQAAAG9wZW4uc3RhUEsFBgAAAAACAAIAbgAAAPcAAAAAAA==
            """, options: .ignoreUnknownCharacters))
        let phone = try await PhoneCountingTests.backend()
        let read = try await phone.engine.readBankFile(data, layouts: [])
        let problems = try #require(read.statementProblems)
        #expect(problems.count == 2)
        #expect(problems.contains { $0.firstDay == "2026-09-01" && $0.lastDay == "2026-09-15" })
        #expect(problems.contains { $0.firstDay == nil && $0.lastDay == "2026-09-30" })
        _ = try await phone.importFiles([ImportFile(name: "september.zip", data: data)])
        let record = try #require(try await phone.export().imports.first)
        #expect(record.balanceBreakFirstDay == "1900-01-01")
        #expect(record.balanceBreakLastDay == "2026-09-30")
    }

    private func importAugustAnchor(into phone: PhoneBackend, account: String) async throws {
        let august = camt(balance("OPBD", "101.00") + balance("CLBD", "100.00")
                          + entry("2026-08-31", amount: "1.00", ref: "FICT-AUGUST"))
        _ = try await phone.importFiles([august])
        let booking = try #require(try await phone.export().payments.first { $0.bookingDate == "2026-08-31" })
        #expect(booking.account == account && booking.balanceEvidence?.first?.calculated == true)
    }

    // design row 19
    @Test func anOpenStartCoversAnOlderStatementImportedLater() async throws {
        let phone = try await PhoneCountingTests.backend()
        let result = try #require(try await phone.importFiles([septemberFinalPage]).first)
        let account = try #require(result.accountID)
        try await importAugustAnchor(into: phone, account: account)
        let days = try #require(try await phone.dashboard().byMonth["2026-09"]?.dayBalance)
        #expect(days.count == 30 && days.allSatisfy { $0 == nil })
    }

    // design row 20
    @Test func reimportSuppliesTwoBreaksForTwoRecords() async throws {
        let phone = try await PhoneCountingTests.backend()
        let first = ImportAttempt(file: septemberFinalPage), second = ImportAttempt(file: septemberFinalPage)
        let results = try await phone.importFiles(attempts: [first, second])
        #expect(results.map(\.added) == [1, 0] && results.map(\.already) == [0, 1])
        let backup = try await phone.export()
        #expect(Set(backup.imports.map(\.id)) == [first.id, second.id])
        let counted = try await phone.ledger.countedPayments()
        let context = try await phone.ledger.enginePhoneLedger(counted: counted, stored: backup.payments,
            accounts: backup.accounts, admission: PaymentAdmission(backup.imports))
        let breaks = context.balanceBreaks.filter { $0.reason == .unreliableStatement }
        #expect(breaks.count == 2 && breaks.allSatisfy {
            $0.firstDay == "1900-01-01" && $0.lastDay == "2026-09-30"
        })
    }

    // design row 21
    @Test func deletingAnOpenStartKeepsItsGapThroughBackup() async throws {
        let phone = try await PhoneCountingTests.backend()
        let attempt = ImportAttempt(file: septemberFinalPage)
        let result = try #require(try await phone.importFiles(attempts: [attempt]).first)
        let account = try #require(result.accountID)
        try await importAugustAnchor(into: phone, account: account)
        let plan = try await phone.deletionPlan(attempt.id)
        try await phone.deleteImport(attempt.id, plan: plan)

        let backup = try await phone.export()
        #expect(backup.deletionGaps.contains(DeletionGap(account: account, currency: "EUR",
                                                         firstDay: "1900-01-01", lastDay: "2026-09-30")))
        let restored = try await PhoneCountingTests.backend(engine: phone.engine)
        try await restored.restore(backup.encoded())
        #expect(try await restored.export().deletionGaps == backup.deletionGaps)
        for backend in [phone, restored] {
            let accounts = try #require(try await backend.dashboard().accounts)
            let september = try #require(accounts.months["2026-09"])
            #expect(september.knownCount == 0 && september.totalCents == nil)
            let points = accounts.absolutePoints.filter { $0.asOf.hasPrefix("2026-09") }
            #expect(!points.isEmpty && points.allSatisfy { $0.totalCents == nil })
        }
    }

    // design row 24
    @Test func cleanCamtAndChainedMt940StoreNoBreak() async throws {
        let phone = try await PhoneCountingTests.backend()
        let first = mt940(":60F:C260901EUR100,00\n:62M:C260930EUR100,00")
        let final = mt940(":60M:C260930EUR100,00\n:61:260920D10,00NMSCNONREF\n:62F:C260930EUR90,00")
        let chain = ImportFile(name: "september.sta", data: first.data + final.data)
        let results = try await phone.importFiles([chain, statement(checked: true)])
        #expect(results.map(\.added) == [1, 2])
        let records = try await phone.export().imports
        #expect(records.count == 2 && records.allSatisfy { $0.balanceBreakFirstDay == nil && $0.balanceBreakLastDay == nil })
    }

    @Test(arguments: [false, true])
    func importBreakEndsStayOrderedThroughDeletion(hasOpenEnd: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        let account = LedgerAccount(id: "fictional", name: "Fictional bank", currency: "EUR")
        let id = UUID()
        let importedAt = try #require(ReceiptDay.date("2026-09-30"))
        let suppliedEnd = hasOpenEnd ? nil : "2026-09-30"
        let file = BankFile(format: "mt940", transactions: [], statementProblems: [
            StatementProblem(reason: "skippedBooked", firstDay: "2026-10-05", lastDay: suppliedEnd)
        ])
        _ = try await phone.ledger.add(file, account: account, fileName: "fictional.sta", attemptID: id, at: importedAt)

        let first = suppliedEnd ?? "2026-10-05"
        let last = "2026-10-05"
        let record = try #require(try await phone.export().imports.first { $0.id == id })
        #expect(record.balanceBreakFirstDay == first && record.balanceBreakLastDay == last)

        let plan = try await phone.deletionPlan(id)
        try await phone.deleteImport(id, plan: plan)
        let backup = try await phone.export()
        #expect(backup.imports.isEmpty)
        #expect(backup.deletionGaps == [DeletionGap(account: account.id, currency: "EUR", firstDay: first, lastDay: last)])
    }

    @Test(arguments: [11, 12], [false, true])
    func statementBreakBackupRestoresCompatibleSchemas(schema: Int, includesMarker: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        _ = try await phone.importFiles([camt(entry("2026-10-02", amount: "unreadable", ref: "FICT-SKIPPED"))])
        let exported = try await phone.export()
        var record = try #require(exported.imports.first)
        if !includesMarker {
            record.balanceBreakFirstDay = nil
            record.balanceBreakLastDay = nil
        }
        let backup = LedgerExport(schema: schema, exported: exported.exported, accounts: exported.accounts,
                                  payments: [], categories: [], learned: [], layouts: [], imports: [record])
        let restored = try await PhoneCountingTests.backend(engine: phone.engine)
        try await restored.restore(backup.encoded())
        let restoredRecord = try #require(try await restored.export().imports.first)
        let expected = schema == 12 && includesMarker ? "2026-10-02" : nil
        #expect(restoredRecord.balanceBreakFirstDay == expected && restoredRecord.balanceBreakLastDay == expected)
    }

    enum BadBreak: CaseIterable { case halfSet, reversed, malformed }

    @Test(arguments: BadBreak.allCases)
    func restoreRefusesInvalidStatementBreaks(kind: BadBreak) async throws {
        let phone = try await PhoneCountingTests.backend()
        let account = LedgerAccount(id: "fictional", name: "Fictional bank", currency: "EUR")
        var record = LedgerImport(id: UUID(), account: account.id, fileName: "fictional.xml", importedAt: .now,
                                  earlier: false, newCount: 0, alreadyCount: 0, markedCount: 0,
                                  balanceBreakFirstDay: "2026-10-02", balanceBreakLastDay: "2026-10-06")
        switch kind {
        case .halfSet: record.balanceBreakFirstDay = nil
        case .reversed: record.balanceBreakFirstDay = "2026-10-07"
        case .malformed: record.balanceBreakLastDay = "2026-02-30"
        }
        let backup = LedgerExport(schema: 12, exported: "2026-10-30", accounts: [account], payments: [],
                                  categories: [], learned: [], layouts: [], imports: [record])
        await #expect(throws: LedgerError.invalidExport("statement balance break")) {
            try await phone.restore(backup.encoded())
        }
        #expect(try await phone.ledger.importRecords().isEmpty)
    }

    @Test(arguments: [0, 1, 3])
    func importSummaryUsesTheBookedSkipCount(count: Int) {
        let results = [PhoneImportResult(name: "statement.xml", skippedBookedCount: count)]
        // Brief 426d: the unread bookings are a line of their own, apart from the summary.
        #expect(ImportWording.summary(results, language: .english) == "0 new · 0 already there · 0 sorted · 0 not sorted")
        let expected: String? = switch count {
        case 0: nil
        case 1: "1 booking couldn't be read."
        default: "3 bookings couldn't be read."
        }
        #expect(ImportWording.unread(results, language: .english) == expected)
        #expect(ImportBanner(success: true, results: results).unread(language: .english) == expected)
    }

    @Test func aCheckedStatementCannotAnchorARedatedBookingWithTheSameReference() async throws {
        let phone = try await PhoneCountingTests.backend()
        _ = try await phone.importFiles([statement(checked: false)])
        let checked = ImportFile(name: "redated.xml", data: Data("""
            <Document><BkToCstmrStmt><Stmt>
              <Acct><Id><IBAN>DE55120300000000556699</IBAN></Id><Ccy>EUR</Ccy></Acct>
              <Bal><Tp><CdOrPrtry><Cd>OPBD</Cd></CdOrPrtry></Tp><Amt Ccy="EUR">120.01</Amt><CdtDbtInd>CRDT</CdtDbtInd></Bal>
              <Bal><Tp><CdOrPrtry><Cd>CLBD</Cd></CdOrPrtry></Tp><Amt Ccy="EUR">107.67</Amt><CdtDbtInd>CRDT</CdtDbtInd></Bal>
              <Ntry><Amt Ccy="EUR">12.34</Amt><CdtDbtInd>DBIT</CdtDbtInd><BookgDt><Dt>2026-10-05</Dt></BookgDt>
                <AcctSvcrRef>FICT-OUT</AcctSvcrRef><AddtlNtryInf>Fictional books</AddtlNtryInf></Ntry>
            </Stmt></BkToCstmrStmt></Document>
            """.utf8))
        let parsed = try await phone.engine.readBankFile(checked.data, layouts: [])
        #expect(parsed.transactions.first?.balanceChecked == true)
        let result = try #require(try await phone.importFiles([checked]).first)
        #expect(result.added == 0 && result.already == 1)
        let accounts = try #require(try await phone.dashboard().accounts)
        #expect(accounts.latest.knownCount == 0 && accounts.latest.totalCents == nil)
        #expect(accounts.months["2026-10"]?.bookedChangeCents == 767)
    }

    @Test func typedClosingEditsUseDisplayedRevisionAndRebuildAccounts() async throws {
        let phone = try await PhoneCountingTests.backend()
        let imported = try #require(try await phone.importFiles([statement(checked: false)]).first)
        let accountID = try #require(imported.accountID)
        let store = DashboardStore(phone: phone)
        await store.reload()
        let initial = try #require(store.currentLedgerRevision)
        let date = "2026-10-02"
        let closing = TypedBalance(day: date, cents: -4_111)

        await #expect(throws: LedgerError.self) {
            try await store.setTypedBalance(.init(day: "2026-10-31", cents: 100), accountID: accountID, matching: initial)
        }
        try await store.setTypedBalance(closing, accountID: accountID, matching: initial)
        let typed = try #require(store.currentLedgerRevision)
        #expect(typed != initial)
        #expect(store.dashboard?.accounts?.latest.totalCents == -2_110)
        #expect(store.dashboard?.accounts?.latest.rows.first?.sourceDay == date)
        #expect(store.dashboard?.accounts?.latest.rows.first?.source == "typed")

        await #expect(throws: BatchChangeError.changed) {
            try await store.setTypedBalance(nil, accountID: accountID, matching: initial)
        }
        await #expect(throws: BatchChangeError.changed) {
            _ = try await phone.setTypedBalance(nil, accountID: accountID, matching: initial)
        }
        try await store.setTypedBalance(closing, accountID: accountID, matching: typed)
        #expect(store.currentLedgerRevision == typed)
        try await store.setTypedBalance(nil, accountID: accountID, matching: typed)
        #expect(store.currentLedgerRevision != typed && store.dashboard?.accounts?.latest.totalCents == nil)
        #expect(try await phone.export().accounts.first?.typedBalance == nil)
    }

    @Test func barMonthsKeepTheirAmountsWhenAnotherMonthIsLeftOut() async throws {
        let phone = try await PhoneCountingTests.backend()
        _ = try await phone.importFiles([
            PhoneTest.vrBank([("02.06.2026", "Fictional books", "Books", -1234)], name: "june.csv"),
            PhoneTest.vrBank([("03.07.2026", "Fictional books", "Books", -3210)], name: "july.csv"),
            PhoneTest.vrBank([("03.09.2026", "Fictional books", "Books", -5678)], name: "september.csv"),
            PhoneTest.vrBank([("03.10.2026", "Fictional books", "Books", -8000)], name: "october.csv"),
        ])
        let store = DashboardStore(phone: phone)
        await store.reload()
        store.showCurrent(month: "2026-10")
        for file in try await phone.export().imports where ["july.csv", "october.csv"].contains(file.fileName ?? "") {
            try await phone.setImportLeftOut(file.id, to: true)
        }

        let dashboard = try #require(store.dashboard)
        #expect(dashboard.months.map(\.coverage) == [.normal, .leftOut, .normal, .normal, .leftOut])
        #expect(dashboard.overview.barMonthKeys == ["2026-06", "2026-09"])
        #expect(store.currentMonth?.key == "2026-09" && store.result(.current)?.value == -56.78)
        #expect(store.result(.month("2026-10")) == nil)
        #expect(store.rangeLabel(.overview) == "\(store.monthTitle("2026-06")) – \(store.monthTitle("2026-09"))")
        let points = store.startChart(side: .expenses, scope: .overview)
        #expect(points.map(\.value) == [12.34, 56.78])
        #expect(points.map { store.monthKey(atChartIndex: $0.index) } == ["2026-06", "2026-09"])
        let shop = try #require(dashboard.transactions.first?.nameKey)
        #expect(store.namePage(shop)?.chart.map(\.value) == [12.34, 56.78])
        let category = try #require(dashboard.transactions.first?.categoryName)
        let categoryMonths = store.months(category: category, side: .expenses)
        #expect(categoryMonths.map(\.month.key) == ["2026-06", "2026-09"])
        #expect(categoryMonths.map(\.total) == [12.34, 56.78])
        let leftOut = try #require(store.resultMonths?.years.first?.rows.filter(\.leftOut))
        #expect(leftOut.map(\.month) == ["2026-10", "2026-07"])
        #expect(leftOut.allSatisfy { !$0.canSelect })
        #expect(store.monthlyAverage(side: .expenses)?.count == 2)
        #expect(store.monthlyAverage(side: .expenses)?.cents == 3456)
        let snapshot = try #require(WidgetSnapshot(dashboard: dashboard))
        #expect(snapshot.monthKey == "2026-09" && snapshot.expense == 56.78)

        _ = try await phone.addCashEntry(CashEntryDraft(direction: .out, amount: 4.03,
                                                       date: "2026-07-04", what: "Fictional books"))
        _ = try await phone.saveReceipt(ReceiptDraft(date: "2026-07-05", shop: "Fictional bookshop",
            total: 2, currency: "EUR", method: .card, category: nil, categorySource: .none, rows: [], from: "text"))
        await store.reload()
        let july = try #require(store.resultMonths?.years.first?.rows.first { $0.month == "2026-07" })
        #expect(july.leftOut && july.canSelect && july.result.value == -6.03)
        #expect(store.currentMonth?.key == "2026-09")
        store.showReview(month: "2026-07")
        #expect(store.currentMonth?.key == "2026-09")
        store.showCurrent(month: "2026-07")
        #expect(store.currentMonth?.key == "2026-07" && store.result(.current)?.value == -6.03)
        #expect(store.monthResult(.month("2026-07"))?.expense == 6.03)
        #expect(store.startChart(side: .expenses, scope: .month("2026-07")).map(\.value).reduce(0, +) == 6.03)
        #expect(store.months(category: category, side: .expenses).map(\.month.key) == ["2026-06", "2026-09"])
        #expect(store.dashboard?.accounts?.months["2026-07"]?.receiptAndCashEntriesCents == 603)
        #expect(store.monthlyAverage(side: .expenses)?.cents == 3456)
    }

    /// Review of 426d (#5): every import left out, then a cash entry. "Open Imports" stays offered whatever cash entries
    /// there are: the phone has imported payments and none of them counts.
    @Test(arguments: ["2026-09-04", "2026-10-04"])
    func everyImportLeftOutStillOffersImportsWithACashEntry(cashDay: String) async throws {
        let phone = try await PhoneCountingTests.backend()
        _ = try await phone.importFiles([
            PhoneTest.vrBank([("03.09.2026", "Fictional books", "Books", -1234)], name: "september.csv")
        ])
        let store = DashboardStore(phone: phone)
        await store.reload()
        #expect(!store.everyImportLeftOut)
        for file in try await phone.export().imports { try await phone.setImportLeftOut(file.id, to: true) }
        await store.reload()
        #expect(store.currentMonth == nil && store.dashboard?.transactions.isEmpty == true)
        #expect(store.everyImportLeftOut && store.emptyNumbersMessage == "No payments in the numbers.")

        // September is left out with its import; October has no import at all.
        _ = try await phone.addCashEntry(CashEntryDraft(direction: .out, amount: 4.03, date: cashDay,
                                                       what: "Fictional books"))
        await store.reload()
        let dashboard = try #require(store.dashboard)
        #expect(dashboard.transactions.map(\.date) == [cashDay])
        #expect(dashboard.transactions.allSatisfy { $0.receiptId != nil })
        // In left-out September Numbers has no month (the empty message, "No payments recorded." before the fix); in
        // October the cash entry makes a month (the card under it).
        #expect(store.currentMonth?.key == (cashDay.hasPrefix("2026-09") ? nil : "2026-10"))
        #expect(store.everyImportLeftOut && store.emptyNumbersMessage == "No payments in the numbers.")
    }

    /// Fix round 2 of 426d (#2): the card says every import with bank payments is left out, so that is what it reads,
    /// not whether a bank row shows. An included import whose only booking is after today has no row yet: no card.
    @Test func anIncludedImportWithOnlyALaterBookingOffersNoImportsCard() async throws {
        let phone = try await PhoneCountingTests.backend()   // today 2026-10-30
        _ = try await phone.importFiles([
            PhoneTest.vrBank([("05.11.2026", "Fictional books", "Books", -1234)], name: "november.csv")
        ])
        _ = try await phone.addCashEntry(CashEntryDraft(direction: .out, amount: 4.03, date: "2026-10-04",
                                                       what: "Fictional books"))
        let store = DashboardStore(phone: phone)
        await store.reload()
        let dashboard = try #require(store.dashboard)
        #expect(phone.summary.payments == 1)
        #expect(dashboard.transactions.allSatisfy { $0.receiptId != nil })   // the booking after today has no row
        #expect(store.currentMonth?.key == "2026-10")
        #expect(!store.everyImportLeftOut && store.emptyNumbersMessage == "No payments recorded.")

        // Left out, the same import gives the card.
        for file in try await phone.export().imports { try await phone.setImportLeftOut(file.id, to: true) }
        await store.reload()
        #expect(store.everyImportLeftOut)
    }

    /// Fix round 2 of 426d (#1), through the bundled engine: a typed balance the bank's file disagrees with on its day
    /// breaks the graph there, while the month's end still counts on the file. The row shows the file's figure with the
    /// pen, which opens that typed balance, so it can be changed or removed.
    @Test func aTypedBalanceTheFileDisagreesWithStaysReachableFromItsRow() async throws {
        let phone = try await PhoneCountingTests.backend()
        let imported = try #require(try await phone.importFiles([statement(checked: true)]).first)
        let accountID = try #require(imported.accountID)
        let store = DashboardStore(phone: phone)
        await store.reload()
        func row() -> AccountsPage.Row? {
            store.accountsPage(language: .english)?.accountsAt("2026-10")?.rows.first { $0.id == accountID }
        }
        let before = try #require(row())
        #expect(before.source == .file(day: "2026-10-03") && !before.editsTypedBalance)

        // The file has €87.66 after 2 October's booking; the person typed €5.00 more for that day.
        let typed = TypedBalance(day: "2026-10-02", cents: 9_266)
        try await store.setTypedBalance(typed, accountID: accountID, matching: try #require(store.currentLedgerRevision))
        let accounts = try #require(store.dashboard?.accounts)
        #expect(accounts.absolutePoints.contains { $0.asOf == "2026-10-02" && $0.totalCents == nil })
        let shown = try #require(row())
        #expect(shown.source == .file(day: "2026-10-03") && shown.balance == "€107.67")
        #expect(shown.editsTypedBalance)

        // The pen opens the sheet on that typed balance.
        let sheet = TypedBalanceModel(accountID: shown.id, name: shown.name, store: store, language: .english)
        await sheet.load()
        #expect(sheet.existing == typed && sheet.amountText == "92.66" && sheet.day == "2026-10-02")
        #expect(await sheet.remove())
        #expect(row()?.editsTypedBalance == false)
    }

    @Test func accountsErrorKeepsTheMonthResultAvailable() async throws {
        let engine = try PhoneTest.engine()
        let input = DashboardSourceInput(transactions: [
            SourcePayment(id: "fictional", externalId: "fictional", date: "2026-10-02", amount: -12.34,
                          currency: "EUR", description: "Fictional books", tags: [])
        ], categories: [], today: "2026-10-30",
            phoneLedger: EnginePhoneLedger(importSpans: [], excludedPaymentIds: [], transferContext: [],
                                          accounts: [], balanceObservations: [], balanceBreaks: []))
        let dashboard = try await engine.dashboard(input)
        let accounts = try #require(dashboard.accounts)
        #expect(accounts.error?.code == "missingAccountId" && accounts.error?.paymentId == "fictional")
        #expect(accounts.months.isEmpty && accounts.latest.totalCents == nil)
        let store = DashboardStore(sample: dashboard)
        await store.reload()
        #expect(store.currentMonth?.key == "2026-10" && store.result(.current)?.value == -12.34)
    }

    /// Review of 426d (#1), through the bundled engine: a month's ends come from balance anchors, its booked change from
    /// the bookings. Anchors that disagree set the two apart without an error; the Accounts card then shows the booked
    /// change without "From … to …".
    @Test func theEnginesEndsAndBookedChangeCanDisagreeAndTheCardThenShowsNoEnds() async throws {
        let engine = try PhoneTest.engine()
        /// One made-up account: (day, euros, the bank's balance after it).
        func october(today: String, _ rows: [(String, Double, Int?)]) async throws -> (AccountsProjection.Month?, String?) {
            let payments = rows.enumerated().map { index, row in
                SourcePayment(id: "p\(index)", externalId: "p\(index)", accountId: "fictional", date: row.0, amount: row.1,
                              currency: "EUR", description: "Fictional shop", tags: [])
            }
            let observations = rows.enumerated().compactMap { index, row in
                row.2.map { EnginePhoneLedger.Observation(accountId: "fictional", paymentId: "p\(index)", day: row.0, cents: $0) }
            }
            let input = DashboardSourceInput(transactions: payments, categories: [], today: today,
                phoneLedger: EnginePhoneLedger(importSpans: [], excludedPaymentIds: [], transferContext: [],
                                              accounts: [.init(id: "fictional", typedBalance: nil)],
                                              balanceObservations: observations, balanceBreaks: []))
            let dashboard = try await engine.dashboard(input)
            let accounts = try #require(dashboard.accounts)
            #expect(accounts.error == nil)
            let page = AccountsPage(accounts, names: [:], months: dashboard.months, savings: "Savings & investing",
                                    ownTransfers: "Own transfers", language: .english)
            return (accounts.months["2026-10"], page?.card("2026-10")?.onAccounts.detail)
        }

        // The bank said €100 after 30 September and €50 after a −€10 booking on 15 October.
        let (conflicting, conflictingEnds) = try await october(today: "2026-11-15",
            [("2026-09-30", 1, 10_000), ("2026-10-15", -10, 5_000)])
        #expect(conflicting?.openingCents == 10_000 && conflicting?.totalCents == 5_000)
        #expect(conflicting?.bookedChangeCents == -1_000)
        #expect(conflictingEnds == nil)

        // The control: €90 after the −€10 booking.
        let (consistent, consistentEnds) = try await october(today: "2026-11-15",
            [("2026-09-30", 1, 10_000), ("2026-10-15", -10, 9_000)])
        #expect(consistent?.openingCents == 10_000 && consistent?.totalCents == 9_000)
        #expect(consistentEnds == "From €100.00 to €90.00")

        // October still running on the 20th, with a −€5 booking dated the 25th: the engine leaves a booking after today
        // out of the booked change as out of the end (`admitted`, bookings up to today), so the two agree and the ends
        // show. Were they ever apart, the card would drop them (`AccountsPageTests`, the running month).
        let (running, runningEnds) = try await october(today: "2026-10-20",
            [("2026-09-30", 1, 10_000), ("2026-10-15", -10, 9_000), ("2026-10-25", -5, nil)])
        #expect(running?.asOf == "2026-10-20" && running?.openingCents == 10_000 && running?.totalCents == 9_000)
        #expect(running?.bookedChangeCents == -1_000)
        #expect(runningEnds == "From €100.00 to €90.00")
    }

    @Test func crossMonthPaybackAndTransferAreAttributedInExactCents() async throws {
        let phone = try await PhoneCountingTests.backend(chosen: ["groceries"])
        let refund = ImportAttempt(file: PhoneTest.vrBank([
            ("01.10.2026", "Fictional refund", "Refund", 789)
        ], name: "refund.csv"))
        let rows = try await phone.importFiles(attempts: [
            ImportAttempt(file: PhoneTest.vrBank([
                ("10.09.2026", "Fictional books", "Books", -1234),
                ("11.09.2026", "Fictional deposit", "Savings", -456)
            ])),
            refund
        ])
        #expect(rows.map(\.added) == [2, 1])
        let payments = try await phone.export().payments
        let purchase = try #require(payments.first { $0.amount == "-12.34" })
        let transfer = try #require(payments.first { $0.amount == "-4.56" })
        let payer = try #require(payments.first { $0.amount == "7.89" })
        _ = try await phone.switchCategory(id: transfer.id, to: "Savings & investing")
        _ = try await phone.setPayback(from: payer.id, to: purchase.id, amount: 3.21)
        let accounts = try #require(try await phone.dashboard().accounts)
        let september = try #require(accounts.months["2026-09"])
        let october = try #require(accounts.months["2026-10"])
        #expect(september.resultCents == -913 && september.savingsAndInvestingCents == -456)
        #expect(september.paybackAdjustmentCents == -321 && september.bookedChangeCents == -1690)
        #expect(october.resultCents == 468 && october.paybackAdjustmentCents == 321 && october.bookedChangeCents == 789)
        for month in accounts.months.values {
            #expect(month.resultCents + month.savingsAndInvestingCents + month.ownTransfersCents
                    + month.paybackAdjustmentCents + month.receiptAndCashEntriesCents
                    + month.coveredCashCents + month.paypalFoldingTimingCents == month.bookedChangeCents)
        }

        try await phone.setImportLeftOut(refund.id, to: true)
        let dormant = try await phone.dashboard()
        #expect(dormant.suspendedPaybacks == [SuspendedPayback(from: payer.id, to: purchase.id)])
        #expect(dormant.paybacksIgnored?.isEmpty != false)
        #expect(dormant.accounts?.months["2026-09"]?.resultCents == -1234)
        let restored = try await PhoneCountingTests.backend(engine: phone.engine)
        try await restored.restore(try await phone.export().encoded())
        #expect(try await restored.dashboard().suspendedPaybacks == dormant.suspendedPaybacks)
        try await restored.setImportLeftOut(refund.id, to: false)
        #expect(try await restored.dashboard().accounts == accounts)
    }
}
