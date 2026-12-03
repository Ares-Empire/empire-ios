import Foundation
import Observation
import os

/// Opens and holds the iPhone's store. Deleting the local data opens an empty store in its place.
@MainActor @Observable
final class PhoneStoreHolder {
    enum State: Equatable {
        case opening
        case failed(String)
        case open
    }

    private(set) var state: State = .opening
    private(set) var phone: PhoneBackend?
    let dashboard: DashboardStore
    @ObservationIgnored var onStoreDeleted: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var storage: PhoneStorage
    @ObservationIgnored private let makeEngine: () async throws -> AresiumEngine
    @ObservationIgnored private let deleteStore: (PhoneStorage) throws -> Void
    @ObservationIgnored private var engine: AresiumEngine?
    @ObservationIgnored private var opening: Task<PhoneBackend, Error>?
    @ObservationIgnored private var deletion: Task<Void, Error>?
    /// Results from before deletion must never change the new store's state, even on failure.
    @ObservationIgnored private var storeGeneration = 0
    @ObservationIgnored private var fixed = false
    private static let log = Logger(subsystem: "de.ares-empire.aresium", category: "storage")

    init(dashboard: DashboardStore, defaults: UserDefaults = .standard, storage: PhoneStorage = .standard,
         deleteStore: @escaping (PhoneStorage) throws -> Void = { try $0.delete() },
         makeEngine: @escaping () async throws -> AresiumEngine = { try await AresiumEngine.bundledForPhone() }) {
        self.dashboard = dashboard
        self.defaults = defaults
        self.storage = storage
        self.deleteStore = deleteStore
        self.makeEngine = makeEngine
    }

    func start() async {
        guard !fixed, state == .opening, deletion == nil else { return }
        await open()
    }

    var canRetry: Bool {
        guard case .failed = state else { return false }
        return !fixed
    }

    func retry() async {
        guard canRetry, deletion == nil else { return }
        state = .opening
        await open()
    }

    private func open() async {
        let generation = storeGeneration
        let task: Task<PhoneBackend, Error>
        if let opening {
            task = opening
        } else {
            let storage = storage
            task = Task {
                let engine: AresiumEngine
                if let existing = self.engine { engine = existing }
                else { engine = try await self.makeEngine() }
                try Task.checkCancellation()
                self.engine = engine
                let ledger = try await Task.detached { try storage.open() }.value
                try Task.checkCancellation()
                let backend = PhoneBackend(ledger: ledger, engine: engine, defaults: defaults)
                try await backend.load()
                return backend
            }
            opening = task
        }
        let result = await task.result
        guard generation == storeGeneration, state == .opening else { return }
        opening = nil
        switch result {
        case .success(let phone):
            self.phone = phone
            dashboard.use(phone)
            state = .open
            await dashboard.reload()
        case .failure(let error):
            reportFailure(error)
        }
    }

    private func reportFailure(_ error: Error) {
        Self.log.error("the phone's store did not open: \(String(describing: error), privacy: .public)")
        state = .failed(error.localizedDescription)
    }

    /// Used by Settings and by the lock's "Forgot the code?" action.
    func deleteLocalData() async throws {
        if let deletion { return try await deletion.value }
        let task = Task {
            await dashboard.messages?.deleteAll()
            dashboard.sums.deleteAll()
            storeGeneration += 1
            let oldOpening = opening
            opening = nil
            oldOpening?.cancel()
            phone = nil
            dashboard.use(nil)
            state = .opening
            // A detached storage open may still be touching the files. Let it finish before removing them.
            _ = await oldOpening?.result
            do { try deleteStore(storage) }
            catch {
                reportFailure(error)
                throw error
            }
            onStoreDeleted?()
            Self.log.notice("the phone's store was deleted")
            do { try dashboard.widgetPublisher.clear() }
            catch { Self.log.error("the widget snapshot was not deleted: \(String(describing: error), privacy: .public)") }
            await open()
        }
        deletion = task
        defer { deletion = nil }
        try await task.value
    }

    /// "Forgot the code?" keeps the lock if deleting the data fails.
    func deleteLocalDataAndReset(_ lock: AppLock) async throws {
        try await deleteLocalData()
        lock.reset()
    }

    #if DEBUG
    func debugShow(_ state: State) { self.state = state }

    /// Samples keep their own data and never open the live store.
    func holdForSample() { fixed = true }
    #endif

    func showFixed(_ phone: PhoneBackend, storage: PhoneStorage) async {
        fixed = true
        self.storage = storage
        self.phone = phone
        dashboard.use(phone)
        state = .open
        await dashboard.reload()
    }
}
