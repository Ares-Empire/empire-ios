import Foundation
import Testing
@testable import Aresium

@MainActor
struct UpdateInPlaceTests {
    private static let formerAccount = "fictional0000001"

    @Test(arguments: [false, true])
    func opensTheSameDataWithTheOldModePreference(legacyDirectory: Bool) async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let defaults = PhoneTest.defaults()
        let oldPreference = "aresium.mode.fictional0000001"
        defaults.set("server", forKey: oldPreference)
        let sums = PaymentSums(defaults: defaults)
        sums.setEverywhere(true)
        sums.setName("merchant:fiktiv", sums: false)
        let expected = try await populate(storage)
        let former = storage.root.appending(path: Self.formerAccount, directoryHint: .isDirectory)
        if legacyDirectory {
            try FileManager.default.moveItem(at: storage.directory, to: former)
            #expect(!storage.hasStore && FileManager.default.fileExists(atPath: former.path))
        }

        let dashboard = DashboardStore(sums: PaymentSums(defaults: defaults))
        let holder = PhoneStoreHolder(dashboard: dashboard, defaults: defaults, storage: storage,
                                      makeEngine: { try PhoneTest.engine() })
        await holder.start()

        let phone = try #require(holder.phone)
        let actual = try await phone.export()
        #expect(holder.state == .open && dashboard.phone === phone)
        #expect(storage.hasStore && !FileManager.default.fileExists(atPath: former.path))
        #expect(defaults.string(forKey: oldPreference) == "server")
        #expect(actual.accounts == expected.accounts && actual.payments == expected.payments)
        #expect(actual.categories == expected.categories && actual.learned == expected.learned)
        #expect(actual.receipts == expected.receipts)
        #expect(dashboard.sums.choices == sums.choices)
        #expect(dashboard.dashboard?.total.expense == 28.5)
    }

    private func populate(_ storage: PhoneStorage) async throws -> LedgerExport {
        let phone = try await PhoneTest.backend(storage: storage, chosen: ["groceries"])
        let category = try await phone.addCustom(named: "Fictional errands", side: .spend)
        _ = try await phone.importFiles([PhoneTest.vrBank([
            ("01.10.2026", "REWE Markt GmbH", "Fictional purchase", -2000),
            ("02.10.2026", "REWE Markt GmbH", "Second purchase", -500)
        ])])
        let first = try #require(try await phone.ledger.payments().first)
        let moved = try await phone.switchCategory(id: first.id, to: "Fictional errands")
        try await moved.followUp?.apply()
        _ = try await phone.rename(id: first.id, name: "Renamed payment", scope: .payment)
        let receipt = ReceiptDraft(date: "2026-10-03", shop: "Fictional Bakery", total: 2, currency: "EUR",
                                   euroAmount: nil, method: .cash, category: category, categorySource: .manual,
                                   rows: ["FICTIONAL BAKERY", "SUMME EUR 2"], from: "text")
        _ = try await phone.saveReceipt(receipt)
        _ = try await phone.addCashEntry(CashEntryDraft(direction: .out, amount: 1.5, date: "2026-10-04",
                                                       what: "Fictional cash", category: category))
        let export = try await phone.export()
        #expect(export.payments.count == 2 && export.categories.contains { $0.id == category })
        #expect(!export.learned.isEmpty && export.receipts.count == 2)
        return export
    }

    @Test(arguments: [false, true])
    func deletionSupersedesAnOpeningThatMayFail(oldOpeningFails: Bool) async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        _ = try await populate(storage)
        let entered = TestSignal()
        let finish = TestSignal()
        let cancelled = TestSignal()
        var openings = 0
        var deletions = 0
        let dashboard = DashboardStore()
        dashboard.sums.setEverywhere(true)
        let holder = PhoneStoreHolder(dashboard: dashboard, defaults: PhoneTest.defaults(), storage: storage, makeEngine: {
            openings += 1
            if openings == 1 {
                entered.send()
                await withTaskCancellationHandler {
                    await finish.wait()
                } onCancel: {
                    Task { await cancelled.send() }
                }
                if oldOpeningFails { throw CocoaError(.fileReadCorruptFile) }
            }
            return try PhoneTest.engine()
        })
        holder.onStoreDeleted = { deletions += 1 }
        let launch = Task { await holder.start() }
        await entered.wait()
        let delete = Task { try await holder.deleteLocalData() }
        await cancelled.wait()
        #expect(dashboard.sums.choices.everywhere)
        await holder.retry()
        #expect(openings == 1)
        finish.send()
        try await delete.value
        await launch.value

        #expect(openings == 2 && deletions == 1)
        #expect(dashboard.sums.choices == SumChoices())
        #expect(holder.state == .open && holder.phone?.summary.payments == 0)
        #expect(holder.phone?.summary.receipts == 0 && dashboard.dashboard?.transactions.isEmpty == true)
        #expect(storage.hasStore)
    }

    @Test func failedOpenCanBeRetried() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let error = CocoaError(.fileReadNoPermission)
        var attempts = 0
        let holder = PhoneStoreHolder(dashboard: DashboardStore(), defaults: PhoneTest.defaults(), storage: storage, makeEngine: {
            attempts += 1
            if attempts == 1 { throw error }
            return try PhoneTest.engine()
        })

        await holder.start()
        #expect(holder.state == .failed(error.localizedDescription))
        #expect(holder.phone == nil && holder.canRetry)
        await holder.retry()
        #expect(attempts == 2 && holder.state == .open)
        #expect(holder.dashboard.dashboard != nil && !holder.canRetry)
    }

    @Test func foregroundRetryReadsFilesWaitingAfterFailedOpen() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let dashboard = DashboardStore()
        let imports = ImportStore(dashboard: dashboard, bannerScheduler: ImportTestTimer().schedule)
        var attempts = 0
        let holder = PhoneStoreHolder(dashboard: dashboard, defaults: PhoneTest.defaults(), storage: storage, makeEngine: {
            attempts += 1
            if attempts == 1 { throw CocoaError(.fileReadNoPermission) }
            return try PhoneTest.engine()
        })

        await holder.start()
        await holder.start()
        #expect(attempts == 1 && holder.canRetry)
        try FileManager.default.createDirectory(at: storage.root, withIntermediateDirectories: true)
        let file = storage.root.appending(path: "bank.csv")
        await imports.receive([file])
        #expect(imports.isBusy && imports.banner == nil)
        // The file is still unread when the app returns. Its contents only become available now.
        try PhoneTest.vrBank([("01.10.2026", "Fictional Kiosk", "Purchase", -250)]).data.write(to: file)
        dashboard.appReturned()
        await holder.retry()
        await imports.storeOpened()
        await imports.pendingImportsFinished()
        #expect(attempts == 2 && holder.state == .open)
        #expect(imports.banner?.results.first?.added == 1 && !imports.isBusy)
        #expect(dashboard.dashboard?.transactions.count == 1)
    }

    @Test func failedDeletionKeepsTheLockAndTryAgainReopensTheStore() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let error = CocoaError(.fileWriteNoPermission)
        let holder = PhoneStoreHolder(dashboard: DashboardStore(), defaults: PhoneTest.defaults(), storage: storage,
                                      deleteStore: { _ in throw error }, makeEngine: { try PhoneTest.engine() })
        var deletionReported = false
        holder.onStoreDeleted = { deletionReported = true }
        let savedLock = LockState(code: LockCodeHash.make("123456", rounds: 1_000))
        let lockStorage = MemoryLockStorage(savedLock)
        let lock = AppLock(storage: lockStorage, marker: nil, authenticator: SampleAuthenticator(),
                           widget: nil, rounds: 1_000)
        await holder.start()
        let phone = try #require(holder.phone)
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Kiosk", "Purchase", -250)])])

        await #expect(throws: error) { try await holder.deleteLocalDataAndReset(lock) }
        #expect(lock.isLocked && lock.hasCode && lockStorage.state == savedLock)
        #expect(holder.state == .failed(error.localizedDescription) && holder.canRetry)
        #expect(holder.phone == nil && storage.hasStore && !deletionReported)

        await holder.retry()
        #expect(holder.state == .open && holder.dashboard.dashboard?.transactions.count == 1)
        #expect(lock.isLocked && lockStorage.state == savedLock)
    }

    @Test func failedPhoneSampleCannotRetryIntoTheLiveStore() async {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        var attempts = 0
        let holder = PhoneStoreHolder(dashboard: DashboardStore(), defaults: PhoneTest.defaults(), storage: storage, makeEngine: {
            attempts += 1
            return try PhoneTest.engine()
        })
        holder.holdForSample()
        holder.debugShow(.failed("Sample store failed"))

        #expect(!holder.canRetry)
        await holder.retry()
        #expect(attempts == 0 && !storage.hasStore)
        #expect(holder.state == .failed("Sample store failed") && holder.phone == nil)
    }

    @Test func widgetKeepsTheBuild27SnapshotAndDiscardsOtherSnapshots() throws {
        let directory = PhoneTest.storage().root
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appending(path: "widget-snapshot.json")
        let store = WidgetSnapshotStore(directory: directory)
        let phone = Data(#"{"monthKey":"2026-10","monthLabel":"October","daysInMonth":31,"dayExpenseRunning":[12.5],"expense":12.5,"newestTransactionDate":"2026-10-01","categories":[],"phone":true}"#.utf8)
        let other = [
            Data(#"{"monthKey":"2026-10","monthLabel":"October","daysInMonth":31,"dayExpenseRunning":[8],"expense":8,"categories":[],"account":"fictional0000001","phone":false}"#.utf8),
            Data(#"{"monthKey":"2026-10","monthLabel":"October","daysInMonth":31,"dayExpenseRunning":[8],"expense":8,"categories":[],"account":"fictional0000001"}"#.utf8)
        ]
        try phone.write(to: path)
        #expect(store.readShown().snapshot?.expense == 12.5)
        #expect(FileManager.default.fileExists(atPath: path.path))
        for snapshot in other {
            try snapshot.write(to: path)
            #expect(store.readShown().snapshot == nil)
            #expect(!FileManager.default.fileExists(atPath: path.path))
        }

        let publisher = WidgetSnapshotPublisher(store: store, reloadTimelines: {})
        try publisher.publish(Dashboard.sample())
        let written = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        #expect(written["phone"] as? Bool == true)
        #expect(written["account"] == nil)
    }

    @Test func preservesTheLockIdentityAndInstallMarker() {
        let keychain = LockKeychain()
        #expect(keychain.service == "de.ares-empire.aresium.lock")
        #expect(keychain.account == "lock")
        #expect(keychain.accessGroup.hasSuffix("de.ares-empire.aresium"))
        #expect(LockInstallMarker.standard.url.path.hasSuffix("/Application Support/Aresium/lock-in-use"))
        #expect(Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") is String)
    }
}
