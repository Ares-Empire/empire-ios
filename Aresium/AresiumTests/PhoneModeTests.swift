import Foundation
import Testing
@testable import Aresium

@MainActor
struct PhoneModeTests {
    private struct SortFailed: Error {}

    private struct Setup {
        let dashboard: DashboardStore
        let holder: PhoneStoreHolder
        let storage: PhoneStorage
    }

    private func setup() -> Setup {
        let storage = PhoneTest.storage()
        let dashboard = DashboardStore()
        let holder = PhoneStoreHolder(dashboard: dashboard, defaults: PhoneTest.defaults(), storage: storage,
                                      makeEngine: { try PhoneTest.engine() })
        return Setup(dashboard: dashboard, holder: holder, storage: storage)
    }

    private func holder(for phone: PhoneBackend) -> PhoneStoreHolder {
        PhoneStoreHolder(dashboard: DashboardStore(), defaults: PhoneTest.defaults(), storage: PhoneTest.storage(),
                         openStore: { _ in phone.ledger }, makeEngine: { phone.engine })
    }

    /// Phone mode with two payments imported.
    private func phoneWithData(_ s: Setup) async throws -> PhoneBackend {
        await s.holder.start()
        let phone = try #require(s.holder.phone)
        try await phone.choose("groceries")
        _ = try await phone.importFiles([PhoneTest.vrBank([("01.10.2026", "REWE Markt GmbH", "REWE", -2000),
                                                            ("02.10.2026", "Fiktiv Laden", "Einkauf", -500)])])
        await s.dashboard.reload()
        return phone
    }

    @Test func launchWithoutALoginOpensThePhonesOwnStore() async throws {
        let s = setup()
        await s.holder.start()
        #expect(s.holder.state == .open && s.dashboard.phone === s.holder.phone && s.holder.phone != nil)
        #expect(s.storage.hasStore && s.storage.directory.lastPathComponent == "local")
        #expect(s.dashboard.dashboard != nil)
    }

    @Test func aFailedSortStillOpensTheStore() async throws {
        let original = try await PhoneCountingTests.backend()
        _ = try await original.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Kiosk", "Purchase", -1000)])])
        let holder = holder(for: original)
        holder.configureOpeningBackend = { phone in
            phone.beforeSort = { throw SortFailed() }
        }

        await holder.start()
        #expect(holder.state == .open && holder.phone?.summary.payments == 1)
        #expect(holder.dashboard.phone === holder.phone && holder.dashboard.dashboard?.transactions.count == 1)
    }

    enum StopDuringSort: CaseIterable {
        case endBackend, cancelTask, cancelTaskWithoutError, endedError, cancellationError
    }

    @Test(arguments: StopDuringSort.allCases)
    func aStoppedSortCannotOpenTheStore(stop: StopDuringSort) async throws {
        let holder = holder(for: try await PhoneCountingTests.backend())
        holder.configureOpeningBackend = { phone in
            phone.beforeSort = { [weak phone] in
                switch stop {
                case .endBackend:
                    phone?.end()
                    throw SortFailed()
                case .cancelTask:
                    withUnsafeCurrentTask { $0?.cancel() }
                    throw SortFailed()
                case .cancelTaskWithoutError:
                    withUnsafeCurrentTask { $0?.cancel() }
                case .endedError:
                    throw LedgerError.ended
                case .cancellationError:
                    throw CancellationError()
                }
            }
        }

        await holder.start()
        let error: any Error = switch stop {
        case .endBackend, .endedError: LedgerError.ended
        case .cancelTask, .cancelTaskWithoutError, .cancellationError: CancellationError()
        }
        #expect(holder.state == .failed(error.localizedDescription))
        #expect(holder.phone == nil && holder.dashboard.phone == nil)
    }

    @Test func settingsReportsTheRestoreAndReloadsEvenWhenSortingFails() async throws {
        let source = try await PhoneCountingTests.backend()
        _ = try await source.importFiles([PhoneTest.vrBank([("01.10.2026", "Fictional Kiosk", "Purchase", -1000)])])
        let export = try await source.export()
        let holder = holder(for: try await PhoneCountingTests.backend(engine: source.engine))
        await holder.start()
        let phone = try #require(holder.phone)
        phone.beforeSort = { throw SortFailed() }
        let directory = PhoneTest.storage().root
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: export.fileName)
        try export.encoded().write(to: file)
        let data = PhoneDataModel(holder: holder)

        await AppLanguage.$scoped.withValue(.english) { await data.restore(from: file) }
        #expect(data.message == "Restored: 1 payment.")
        #expect(data.problem == "Restored. Sorting will be retried.")
        #expect(try await phone.ledger.payments() == export.payments)
        #expect(holder.dashboard.dashboard?.transactions.count == 1)
    }

    @Test func filesWaitForThePhonesStore() async throws {
        let s = setup()
        let imports = ImportStore(dashboard: s.dashboard, background: PhoneActivity())
        imports.debugImport([PhoneTest.vrBank([("01.10.2026", "REWE Markt GmbH", "REWE", -2000)])])
        await imports.importAndWait()
        #expect(imports.waitingCount == 1)
        await s.holder.start()
        await imports.storeOpened()
        #expect(imports.waitingCount == 0 && s.holder.phone?.summary.payments == 1)
    }

    @Test func theSettingsRowDeletesAndStartsEmpty() async throws {
        let s = setup()
        _ = try await phoneWithData(s)
        let data = PhoneDataModel(holder: s.holder)
        #expect(!data.canRestore)
        await data.deleteAll()
        #expect(data.problem == nil && s.holder.state == .open)
        #expect(s.holder.phone?.summary.payments == 0 && s.holder.phone?.summary.chosen.isEmpty == true)
        #expect(data.canRestore)
        #expect(s.dashboard.widgetPublisher.store.load() == nil)
        #expect(s.dashboard.dashboard?.transactions.isEmpty == true)
    }

    @Test func exportWritesOneFileForTheShareSheetAndCleansUp() async throws {
        let s = setup()
        _ = try await phoneWithData(s)
        let directory = PhoneTest.storage().root
        let data = PhoneDataModel(holder: s.holder, directory: directory)
        await data.export()
        let file = try #require(data.exportFile)
        #expect(file.url.lastPathComponent.hasPrefix("Aresium-") && file.url.pathExtension == "json")
        let export = try LedgerExport.decode(Data(contentsOf: file.url))
        #expect(export.payments.count == 2 && export.accounts.count == 1)
        data.exportClosed()
        #expect(data.exportFile == nil && !FileManager.default.fileExists(atPath: file.url.path))
    }
}
