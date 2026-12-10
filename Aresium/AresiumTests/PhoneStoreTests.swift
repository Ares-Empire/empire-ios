import Foundation
import SwiftData
import Testing
@testable import Aresium

/// The storage (`PhoneLedger`, `PhoneStorage`): one store per iPhone, an older per-account store moved over,
/// payments unique by (account, source, export id), categories, rules and layouts kept, export and restore.
@MainActor
struct PhoneStoreTests {
    @Test func thePhoneHasOneProtectedStoreThatOpensAgain() async throws {
        let storage = PhoneTest.storage()
        let first = try await PhoneTest.backend(storage: storage, chosen: ["groceries"])
        _ = try await first.importFiles([PhoneTest.fixture("dkb.csv")])
        #expect(first.summary.payments > 0)
        #expect(storage.directory.lastPathComponent == "local" && storage.hasStore)
        // Opened again later (a new launch, whoever is logged in), the data is there.
        let again = try await PhoneTest.backend(storage: storage)
        #expect(again.summary.payments == first.summary.payments)
        #expect(again.summary.chosen.map(\.id) == ["groceries"])
        let attributes = try FileManager.default.attributesOfItem(atPath: storage.directory.path)
        if let protection = attributes[.protectionKey] as? FileProtectionType { #expect(protection == .complete) }
        try storage.delete()
        #expect(!storage.hasStore && !FileManager.default.fileExists(atPath: storage.directory.path))
    }

    // MARK: moving an older per-account store over

    /// An older build's store for an account: `<root>/<account id>/ledger.store`, with these payments, changed `daysAgo`.
    private func oldStore(_ account: String, in storage: PhoneStorage, payments: Int, daysAgo: Double) async throws {
        let folder = storage.root.appending(path: account, directoryHint: .isDirectory)
        let old = PhoneStorage(root: folder.deletingLastPathComponent().appending(path: "build-\(account)",
                                                                                 directoryHint: .isDirectory))
        // Filled in a scope of its own, so its store is closed before it moves.
        func fill() async throws {
            let backend = try await PhoneTest.backend(storage: old, chosen: ["groceries"])
            let rows = (0..<payments).map { ("0\($0 + 1).10.2026", "REWE Markt GmbH", "REWE \(account) \($0)", -1000 - $0) }
            if !rows.isEmpty { _ = try await backend.importFiles([PhoneTest.vrBank(rows)]) }
        }
        try await fill()
        try FileManager.default.createDirectory(at: storage.root, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: old.directory, to: folder)
        try? FileManager.default.removeItem(at: old.root)
        let date = Date.now.addingTimeInterval(-daysAgo * 86_400)
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
    }

    /// An older build's store that is only counted and left behind, never opened: a store file of made-up bytes, changed
    /// `daysAgo`. Only the test writes it, so its date stays as set. (A store filled here keeps its SQLite connection
    /// until SwiftData lets it go, which the test cannot wait for, so its files may still change after they were dated.)
    private func storeLeftBehind(_ account: String, in storage: PhoneStorage, daysAgo: Double) throws -> Data {
        let folder = storage.root.appending(path: account, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: PhoneStorage.storeName)
        let bytes = Data("made-up store of \(account)".utf8)
        try bytes.write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-daysAgo * 86_400)],
                                              ofItemAtPath: file.path)
        return bytes
    }

    @Test func oneOldStoreBecomesThePhonesStoreByMoving() async throws {
        let storage = PhoneTest.storage()
        try await oldStore("fictionalAccountA", in: storage, payments: 2, daysAgo: 1)
        #expect(!storage.hasStore)
        let phone = try await PhoneTest.backend(storage: storage)        // opening moves it
        #expect(phone.summary.payments == 2 && phone.summary.chosen.map(\.id) == ["groceries"])
        #expect(storage.hasStore)
        #expect(!FileManager.default.fileExists(atPath: storage.root.appending(path: "fictionalAccountA").path))  // moved
        #expect(try storage.moveOldStore() == .nothing)
    }

    @Test func withSeveralTheMostRecentlyChangedMovesAndTheOthersStay() async throws {
        let storage = PhoneTest.storage()
        // Only the one that moves is a real store: with real stores for all three, an older one was at times the
        // newest on GitHub's Macs (twice in November 2026, never locally). A late write to B only makes it newer.
        let leftBehind = [
            "fictionalAccountA": try storeLeftBehind("fictionalAccountA", in: storage, daysAgo: 9),
            "fictionalAccountC": try storeLeftBehind("fictionalAccountC", in: storage, daysAgo: 30),
        ]
        try await oldStore("fictionalAccountB", in: storage, payments: 3, daysAgo: 1)
        let candidates = storage.oldStores().map { "\($0.folder.lastPathComponent) \($0.changed)" }
        #expect(try storage.moveOldStore() == .moved(from: "fictionalAccountB", leftBehind: 2), "\(candidates)")
        let phone = try await PhoneTest.backend(storage: storage)
        #expect(phone.summary.payments == 3)
        for (account, bytes) in leftBehind {      // untouched
            #expect(FileManager.default.contents(atPath: storage.root.appending(path: "\(account)/ledger.store").path) == bytes)
        }
        // The phone has its store now: nothing moves any more.
        #expect(try storage.moveOldStore() == .nothing && storage.oldStores().count == 2)
    }

    @Test func deletingTheDataAlsoRemovesOlderStoresLeftBehind() async throws {
        let storage = PhoneTest.storage()
        try await oldStore("fictionalAccountA", in: storage, payments: 1, daysAgo: 9)
        try await oldStore("fictionalAccountB", in: storage, payments: 3, daysAgo: 1)
        _ = try await PhoneTest.backend(storage: storage)                // opening moves B, A stays behind
        #expect(storage.hasStore && storage.oldStores().count == 1)
        try storage.delete()
        #expect(!storage.hasStore && storage.oldStores().isEmpty)
    }

    @Test func anExistingPhoneStoreIsNeverReplaced() async throws {
        let storage = PhoneTest.storage()
        let phone = try await PhoneTest.backend(storage: storage, chosen: ["rent"])
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "Fiktiv Laden", "Einkauf", -500)])])
        try await oldStore("fictionalAccountA", in: storage, payments: 4, daysAgo: 0)
        #expect(try storage.moveOldStore() == .nothing)
        let again = try await PhoneTest.backend(storage: storage)
        #expect(again.summary.payments == 1)
        #expect(FileManager.default.fileExists(atPath: storage.root.appending(path: "fictionalAccountA/ledger.store").path))
    }

    @Test func nothingToMoveOnAFreshInstall() throws {
        let storage = PhoneTest.storage()
        #expect(try storage.moveOldStore() == .nothing && storage.oldStores().isEmpty)
    }

    @Test func aPaymentIsStoredOnceByAccountSourceAndExportID() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries"])
        let file = try PhoneTest.fixture("dkb.csv")
        let first = try await phone.importFiles([file])
        let count = phone.summary.payments
        #expect(first.first?.added == count && first.first?.already == 0 && count > 0)
        // The same export again, and twice in one import: nothing new.
        let second = try await phone.importFiles([file, file])
        #expect(second.map(\.added) == [0, 0] && second.map(\.already) == [count, count])
        #expect(phone.summary.payments == count)
        // The same booking id on another account is another payment.
        let ledger = phone.ledger
        let payments = try await ledger.payments()
        let read = try await phone.engine.readBankFile(file.data, layouts: [])
        let added = try await ledger.add(read, account: LedgerAccount(id: "iban:DE00OTHER", name: "Other"), fileName: "other.csv")
        #expect(added.newIDs.count == count && payments.count == count)
        #expect(try await ledger.payments().count == count * 2)
    }

    @Test func storesWhatTheDetailAndSortingNeed() async throws {
        let phone = try await PhoneTest.backend(chosen: ["utilities", "rent"])
        _ = try await phone.importFiles([PhoneTest.fixture("dkb.csv")])
        let payments = try await phone.ledger.payments()
        let power = try #require(payments.first { $0.text == "Abschlag Strom Februar" })
        #expect(power.amount == "-36.40" && power.bookingDate == "2026-02-06" && power.source == "bank")
        #expect(power.counterpartyIban == "DE34701500000000246810")
        let accounts = try await phone.ledger.accounts()
        #expect(accounts.map(\.id) == ["iban:DE55120300000000556699"] && accounts.first?.iban == "DE55120300000000556699")
        let snapshot = try await phone.ledger.sortingSnapshot()
        #expect(snapshot.payments.allSatisfy { $0.accountIban == "DE55120300000000556699" && $0.raw != nil })
        let detail = try await phone.transactionDetail(id: power.id)
        #expect(detail.place == "Fiktiv Stadtwerke" && detail.amount == -36.4 && detail.account == accounts.first?.name)
        #expect(detail.originalRows?.contains { $0.label == "Verwendungszweck" && $0.value == "Abschlag Strom Februar" } == true)
        #expect(detail.category == "Utilities" && detail.categorySource == "starter")
    }

    @Test func savedLayoutsReplaceTheSameTable() async throws {
        let phone = try await PhoneTest.backend()
        let guess = try #require(try await phone.engine.readBankFile(PhoneTest.fixture("unknown-fiktivbank.csv").data,
                                                                    layouts: []).needsLayout)
        var layout = try #require(guess.layout)
        try await phone.saveLayout(layout)
        layout.numberFormat = "en"
        try await phone.saveLayout(layout)
        #expect(try await phone.ledger.layouts() == [layout])
    }

    // MARK: export and restore

    @Test func exportRoundTripsIntoAnEmptyStore() async throws {
        let phone = try await PhoneTest.backend(chosen: ["groceries", "rent", "utilities"])
        try await phone.addCustom(named: "Fictional hobby", side: .spend)
        _ = try await phone.importFiles([PhoneTest.fixture("dkb.csv")])
        let guess = try #require(try await phone.engine.readBankFile(PhoneTest.fixture("unknown-fiktivbank.csv").data,
                                                                    layouts: []).needsLayout)
        try await phone.saveLayout(try #require(guess.layout))
        try await phone.ledger.remember(["fiktiv laden": "groceries"])
        let export = try await phone.export()
        #expect(export.schema == LedgerExport.currentSchema && export.fileName.hasPrefix("Aresium-") && export.fileName.hasSuffix(".json"))
        let data = try export.encoded()

        let fresh = try await PhoneTest.backend()
        try await fresh.restore(data)
        let restored = try await fresh.export()
        #expect(restored == export)
        #expect(fresh.summary.payments == phone.summary.payments && fresh.summary.layouts == 1 && fresh.summary.learned == 1)
        // A restored store works as before: its dashboard is the same.
        let one = try await phone.dashboard()
        let two = try await fresh.dashboard()
        #expect(one.total.expense == two.total.expense && one.transactions.map(\.id) == two.transactions.map(\.id))
    }

    @Test func restoreGoesOnlyIntoAnEmptyStore() async throws {
        let phone = try await PhoneTest.backend(chosen: ["rent"])
        _ = try await phone.importFiles([PhoneTest.fixture("dkb.csv")])
        let data = try await phone.export().encoded()
        let before = try await phone.export()
        await #expect(throws: LedgerError.notEmpty) { try await phone.restore(data) }
        #expect(try await phone.export() == before)
    }

    @Test func aDamagedExportChangesNothing() async throws {
        let source = try await PhoneTest.backend(chosen: ["rent"])
        _ = try await source.importFiles([PhoneTest.fixture("dkb.csv")])
        var export = try await source.export()
        let target = try await PhoneTest.backend(chosen: ["groceries"])

        var orphan = export
        orphan.accounts = []                                               // payments without their account
        await #expect(throws: LedgerError.self) { try await target.restore(orphan.encoded()) }
        var unknown = export
        unknown.payments[0].category = "custom-not-on-the-list"
        unknown.payments[0].categorySource = .manual
        await #expect(throws: LedgerError.self) { try await target.restore(unknown.encoded()) }
        var badDate = export
        badDate.payments[0] = LedgerPayment(id: "x", account: export.payments[0].account, source: "bank", externalId: "x",
                                            bookingDate: "2026-02-30", amount: "1.00", currency: "EUR", text: "x",
                                            categorySource: .none, extraCategories: [], sequence: 1)
        await #expect(throws: LedgerError.self) { try await target.restore(badDate.encoded()) }
        export.schema = LedgerExport.currentSchema + 1                     // a version this app does not know
        await #expect(throws: LedgerError.self) { try await target.restore(export.encoded()) }
        await #expect(throws: LedgerError.self) { try await target.restore(Data(#"{"files":[]}"#.utf8)) }
        // Nothing was written: the store is as it was (its one chosen category, no data).
        #expect(target.summary.isEmpty && target.summary.chosen.map(\.id) == ["groceries"])
        #expect(try await target.ledger.payments().isEmpty)
    }

    @Test func exportChecksDaysAndAmounts() {
        #expect(LedgerExport.isDay("2026-02-28") && !LedgerExport.isDay("2026-02-29") && LedgerExport.isDay("2028-02-29"))
        #expect(!LedgerExport.isDay("27.10.2026") && !LedgerExport.isDay("2026-13-01"))
        #expect(LedgerExport.isAmount("-1080.00") && LedgerExport.isAmount("3.2") && !LedgerExport.isAmount("1,00"))
    }
}

extension PhoneStoreTests {
    @Test func v9MigrationPreservesValidMembershipAndQuarantinesUnreadableProvenance() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let importID = UUID()
        try await Task.detached {
            try FileManager.default.createDirectory(at: storage.directory, withIntermediateDirectories: true)
            let schema = Schema(versionedSchema: LedgerSchemaV9.self)
            let config = ModelConfiguration("Aresium", schema: schema, url: storage.storeURL, cloudKitDatabase: .none)
            let context = ModelContext(try ModelContainer(for: schema, configurations: config))
            context.insert(LedgerSchemaV9.Account(id: "fictional", name: "Fictional", iban: nil, bank: nil, currency: "EUR"))
            context.insert(LedgerSchemaV9.ImportRecord(LedgerImport(id: importID, account: "fictional", fileName: "fictional.csv",
                importedAt: .distantPast, earlier: false, newCount: 2, alreadyCount: 0, markedCount: 0)))
            for id in ["valid", "corrupt", "empty"] {
                let key = LedgerPayment.key(account: "fictional", source: "bank", externalId: id)
                let value = LedgerPayment(id: id, account: "fictional", source: "bank", externalId: id,
                    bookingDate: "2026-10-10", amount: "-13.29", currency: "EUR", text: "Fictional purchase",
                    balance: "83.46", categorySource: .none, extraCategories: [], sequence: 0,
                    keyImports: id == "empty" ? nil : [key: [importID]], bankBalance: "83.46")
                let row = LedgerSchemaV9.Payment(value)
                if id == "corrupt" { row.keyImportsData = Data("invalid".utf8) }
                context.insert(row)
            }
            try context.save()
        }.value
        let phone = try await PhoneTest.backend(storage: storage)
        let view = try await phone.ledger.countedPayments()
        #expect(view.ids == ["valid"] && view.malformedIDs == ["corrupt", "empty"])
        #expect(view.rows.first?.balanceEvidence == nil)
        #expect(try await phone.dashboard().total.expense == 13.29)
        #expect(try await phone.ledger.importRecords().map(\.id) == [importID])
        await #expect(throws: LedgerError.self) { try await phone.export() }
    }

    @Test func committedRestoreRecoversFromTransientRefreshFailureForEveryReadableVersion() async throws {
        let source = try await PhoneCountingTests.backend()
        _ = try await source.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Shop", "Books", -1234)])])
        let exported = try await source.export()
        for version in LedgerExport.readableSchemas {
            let target = try await PhoneCountingTests.backend(engine: source.engine)
            var file = version < 11 ? exported.beforeImportHistory(schema: version) : exported
            file.schema = version
            let work = PhoneWork(target)
            work.intercept[.restoreRefresh] = { throw PhoneWork.Failure() }
            try await target.restore(file.encoded())
            #expect(target.restoreRefreshProblem == nil)
            #expect(target.summary.payments == 1)
            #expect(try await target.dashboard().total.expense == 12.34)
            #expect(try await target.ledger.importRecords().first?.earlier == (version < 11))
        }
    }
}

extension PhoneStoreTests {
    @Test func typedClosingPointUsesExactCentsAndRoundTripsInSchemaTwelve() async throws {
        let source = try await PhoneCountingTests.backend()
        let files = try await source.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Store", "Book", -2025)])])
        let account = try #require(files.first?.accountID)
        let point = TypedBalance(day: "2026-10-04", cents: -12_345)
        #expect(ImportBalanceEvidence.exactCents("-123.450") == -12345)
        #expect(ImportBalanceEvidence.exactCents("123.451") == nil)
        let token = await source.ledger.batchObserver().token
        await #expect(throws: LedgerError.self) {
            try await source.ledger.setTypedBalance(TypedBalance(day: "2026-10-05", cents: 100), accountID: account,
                                                    today: "2026-10-04", matching: token)
        }
        #expect(throws: LedgerError.self) { try TypedBalance(day: "2026-02-29", cents: 100).validate() }
        try await source.ledger.setTypedBalance(point, accountID: account, today: "2026-10-04", matching: token)
        let exported = try await source.export()
        #expect(exported.schema == 12 && exported.accounts.first?.typedBalance == point)
        let restored = try await PhoneCountingTests.backend(engine: source.engine)
        try await restored.restore(exported.encoded())
        #expect(try await restored.export().accounts.first?.typedBalance == point)
    }
}

extension PhoneStoreTests {
    @Test func persistentRefreshFailureKeepsTheCommittedRestoreCount() async throws {
        let source = try await PhoneCountingTests.backend()
        _ = try await source.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Bakery", "Bread", -1234)])])
        let data = try await source.export().encoded()
        let target = try await PhoneCountingTests.backend(engine: source.engine)
        target.beforeWork = { work in
            if work == .restoreRefresh { throw PhoneWork.Failure() }
        }
        try await target.restore(data)
        #expect(target.restoreRefreshProblem != nil)
        #expect(target.restoredPaymentCountAwaitingRefresh == 1)
        await #expect(throws: LedgerError.notEmpty) { try await target.restore(data) }
        try await target.refresh()
        #expect(target.restoredPaymentCountAwaitingRefresh == nil && target.summary.payments == 1)
    }
}

extension PhoneStoreTests {
    @Test func interruptedV9AssignmentRecoversEarlierImports() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let row = LedgerPayment(id: "legacy", account: "fictional", source: "bank", externalId: "legacy",
            bookingDate: "2026-10-10", amount: "-13.29", currency: "EUR", text: "Fictional purchase",
            balance: "83.46", raw: .object(["Fictional balance": .string("83.46")]),
            categorySource: .none, extraCategories: [], sequence: 0)
        try await Self.writeV9(storage, payments: [row])
        let phone = try await PhoneTest.backend(storage: storage)
        let history = try await phone.ledger.importRecords()
        let earlier = try #require(history.first)
        #expect(history.count == 1 && earlier.earlier && earlier.newCount == 1 && !earlier.isLeftOut)
        let counted = try await phone.ledger.countedPayments()
        #expect(counted.ids == ["legacy"])
        #expect(counted.rows.first?.importIDs == [earlier.id])
        #expect(counted.rows.first?.balanceEvidence == [.init(cents: 8346, suppliers: [earlier.id], calculated: false)])
        #expect(try await phone.dashboard().total.expense == 13.29)
        #expect(try await phone.export().payments.count == 1)
    }

    @Test func unreadableV9MembershipDoesNotTriggerEarlierImportRecovery() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let row = LedgerPayment(id: "damaged", account: "fictional", source: "bank", externalId: "damaged",
            bookingDate: "2026-10-10", amount: "-13.29", currency: "EUR", text: "Fictional purchase",
            categorySource: .none, extraCategories: [], sequence: 0)
        try await Self.writeV9(storage, payments: [row], corruptMembership: row.id)
        let phone = try await PhoneTest.backend(storage: storage)
        #expect(try await phone.ledger.importRecords().isEmpty)
        #expect(try await phone.ledger.allStoredPayment(row.id)?.keyImports == nil)
        #expect(try await phone.ledger.countedPayments().malformedIDs == [row.id])
        #expect(try await phone.ledger.importHistory().malformedCount == 1)
    }

    @Test(arguments: [false, true])
    func legacyDeletionCannotTurnASurvivingCopyIntoABalanceSupplier(movedPrimary: Bool) async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let surviving = UUID(), deleted = UUID()
        let record = LedgerImport(id: surviving, account: "fictional", fileName: "copy.csv", importedAt: .distantPast,
                                  earlier: false, newCount: 0, alreadyCount: 1, markedCount: 0)
        let survivingKey = LedgerPayment.key(account: "fictional", source: "bank", externalId: movedPrimary ? "alias" : "canonical")
        let payment = LedgerPayment(id: "booking", account: "fictional", source: "bank", externalId: "canonical",
            bookingDate: "2026-10-10", amount: "-13.29", currency: "EUR", text: "Fictional purchase",
            balance: "83.46", raw: .object(["Fictional balance": .string("83.46")]),
            categorySource: .none, extraCategories: [], sequence: 0, importIDs: [surviving],
            keyImports: [survivingKey: [surviving]], primaryKey: movedPrimary ? survivingKey : nil, bankBalance: "83.46")
        try await Self.writeV9(storage, payments: [payment], imports: [record], deleted: deleted)
        let migrated = try await PhoneTest.backend(storage: storage)
        let backup = LedgerExport(schema: 11, exported: "2026-10-27", accounts: [LedgerAccount(id: "fictional", name: "Fictional")],
                                  payments: [payment], categories: [], learned: [], layouts: [], imports: [record])
        let restored = try await PhoneCountingTests.backend(engine: migrated.engine)
        try await restored.restore(backup.encoded())
        for phone in [migrated, restored] {
            let exported = try await phone.export()
            #expect(exported.payments.first?.id == "booking" && exported.payments.first?.balance == "83.46")
            #expect(exported.payments.first?.balanceEvidence == nil)
            let dashboard = try await phone.dashboard()
            #expect(dashboard.total.expense == 13.29)
            #expect(dashboard.accounts?.months["2026-10"]?.bookedChangeCents == -1329)
            #expect(dashboard.accounts?.latest.knownCount == 0)
        }
    }

    @Test(arguments: [false, true])
    func unreadableBalanceDataIsReportedAndBlocksExport(accountBlob: Bool) async throws {
        let phone = try await PhoneCountingTests.backend()
        let rows = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Store", "Book", -2025)])])
        let paymentID = try #require(rows.first?.newIDs.first)
        try await phone.ledger.damageBalanceBlob(for: paymentID, accountBlob: accountBlob)
        let history = try await phone.ledger.importHistory()
        #expect(history.malformedBalanceCount == 1 && history.malformedCount == 0)
        #expect(try await phone.dashboard().total.expense == 20.25)
        let failure = LedgerError.unreadableBackupBalances(1)
        await #expect(throws: failure) { try await phone.export() }
        #expect(failure.errorDescription == String(localized: "Backup blocked. Balance data could not be read for \(1) entries. See Imports."))
    }

    @Test func restoreInvalidatesVersionMarkersBeforeAnAttemptedLedgerSave() async throws {
        let defaults = PhoneTest.defaults()
        let target = try await PhoneCountingTests.backend(defaults: defaults)
        let source = try await PhoneCountingTests.backend(engine: target.engine)
        _ = try await source.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Store", "Book", -2025)])])
        let data = try await source.export().encoded()
        #expect(defaults.object(forKey: PhoneBackend.learnedVersionKey) != nil)
        #expect(defaults.object(forKey: PhoneBackend.sortingRevisionKey) != nil)
        await target.ledger.failNextSaveForTesting()
        await #expect(throws: CocoaError.self) { try await target.restore(data) }
        #expect(defaults.object(forKey: PhoneBackend.learnedVersionKey) == nil)
        #expect(defaults.object(forKey: PhoneBackend.sortingRevisionKey) == nil)
        #expect(try await target.ledger.summary().isEmpty)
    }

    nonisolated static func writeV9(_ storage: PhoneStorage, payments: [LedgerPayment],
                                    imports: [LedgerImport] = [], deleted: UUID? = nil,
                                    account: String = "fictional", corruptMembership: String? = nil) async throws {
        try await Task.detached {
            try FileManager.default.createDirectory(at: storage.directory, withIntermediateDirectories: true)
            let schema = Schema(versionedSchema: LedgerSchemaV9.self)
            let config = ModelConfiguration("Aresium", schema: schema, url: storage.storeURL, cloudKitDatabase: .none)
            let context = ModelContext(try ModelContainer(for: schema, configurations: config))
            context.insert(LedgerSchemaV9.Account(id: account, name: "Fictional", iban: nil, bank: nil, currency: "EUR"))
            for payment in payments {
                let stored = LedgerSchemaV9.Payment(payment)
                if payment.id == corruptMembership { stored.keyImportsData = Data("invalid".utf8) }
                context.insert(stored)
            }
            for record in imports { context.insert(LedgerSchemaV9.ImportRecord(record)) }
            if let deleted { context.insert(LedgerSchemaV9.DeletedImport(id: deleted)) }
            try context.save()
        }.value
    }
}

extension PhoneLedger {
    func damageBalanceBlob(for paymentID: String, accountBlob: Bool) throws {
        let payment = try #require(try storedPayment(paymentID))
        if accountBlob {
            let account = try #require(try fetch(FetchDescriptor<StoredAccount>()).first { $0.id == payment.account })
            account.typedBalanceData = Data("invalid".utf8)
        } else {
            payment.balanceEvidenceData = Data("invalid".utf8)
        }
        try saveChanges()
    }

    func storedBalanceBlob(for paymentID: String) throws -> Data? {
        try storedPayment(paymentID)?.balanceEvidenceData
    }
}
