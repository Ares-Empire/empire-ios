import Foundation
import Testing
@testable import Aresium

@MainActor
struct PhoneModeTests {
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
