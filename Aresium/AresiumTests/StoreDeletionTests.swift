import Foundation
import Testing
@testable import Aresium

@MainActor
struct StoreDeletionTests {
    private let file = PhoneTest.vrBank([("01.10.2026", "Fictional Kiosk", "Paper bag", -250)])
    private let nextFile = PhoneTest.vrBank([("02.10.2026", "Fictional Cafe", "Cup", -300)])
    private let receipt = ReceiptDraft(date: "2026-10-03", shop: "Fictional Bakery", total: 2, currency: "EUR",
                                       euroAmount: nil, method: .cash, category: nil, categorySource: .none,
                                       rows: ["FICTIONAL BAKERY"], from: "text")

    private func holder(_ storage: PhoneStorage, dashboard: DashboardStore = DashboardStore(),
                        defaults: UserDefaults = PhoneTest.defaults(), imports: ImportStore? = nil,
                        outbox: BankOutbox? = nil,
                        deleteStore: @escaping (PhoneStorage) throws -> Void = { try $0.delete() }) -> PhoneStoreHolder {
        PhoneStoreHolder(dashboard: dashboard, imports: imports, outbox: outbox, defaults: defaults, storage: storage,
                         deleteStore: deleteStore, makeEngine: { try PhoneTest.engine() })
    }

    private func assertEmptyAndImport(_ store: PhoneStoreHolder, _ storage: PhoneStorage) async throws {
        let opened = try #require(store.phone)
        #expect(try await opened.ledger.summary().isEmpty)
        let reopened = try await PhoneTest.backend(storage: storage)
        #expect(reopened.summary.isEmpty)
        #expect(try await opened.importFiles([nextFile]).first?.added == 1)
    }

    @Test(arguments: [PhoneBackend.Work.importFiles, .change, .restore, .saveReceipt])
    func deletionEndsWritesPausedBeforeTheSave(work: PhoneBackend.Work) async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let store = holder(storage)
        await store.start()
        let old = try #require(store.phone)
        var paymentID = ""
        var export = Data()
        if work == .change {
            try await old.choose("groceries")
            _ = try await old.importFiles([file])
            paymentID = try #require(try await old.ledger.payments().first?.id)
        } else if work == .restore {
            let source = PhoneTest.storage()
            defer { try? FileManager.default.removeItem(at: source.root) }
            let original = try await PhoneTest.backend(storage: source)
            _ = try await original.importFiles([file])
            export = try await original.export().encoded()
        }

        let entered = TestSignal(), release = TestSignal()
        let hook = PhoneWork(old)
        hook.intercept[work] = { entered.send(); await release.wait() }
        let writer = Task {
            switch work {
            case .importFiles: _ = try await old.importFiles([file])
            case .change: _ = try await old.switchCategory(id: paymentID, to: "Groceries")
            case .restore: try await old.restore(export)
            case .saveReceipt: _ = try await old.saveReceipt(receipt)
            default: Issue.record("Unexpected work")
            }
        }
        await entered.wait()
        let deletion = await Task { try await store.deleteLocalData() }.result
        release.send()
        try deletion.get()
        switch await writer.result {
        case .success: Issue.record("A writer from the old store finished after deletion")
        case .failure(let error):
            #expect(error as? LedgerError == .ended)
            #expect(error.ledgerFailureMessage == nil)
        }
        try await assertEmptyAndImport(store, storage)
    }

    @Test func deletionEndsALedgerStillBeingOpened() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let entered = TestSignal(), release = TestSignal(), cancelled = TestSignal()
        var openingLedger: PhoneLedger?
        var opens = 0
        let store = PhoneStoreHolder(dashboard: DashboardStore(), defaults: PhoneTest.defaults(), storage: storage,
                                     openStore: { storage in
            let ledger = try await Task.detached { try storage.open() }.value
            opens += 1
            if opens == 1 {
                openingLedger = ledger
                try await ledger.choose("groceries")
                entered.send()
                await withTaskCancellationHandler {
                    await release.wait()
                } onCancel: {
                    Task { await cancelled.send() }
                }
            }
            return ledger
        }, makeEngine: { try PhoneTest.engine() })
        let opening = Task { await store.start() }
        await entered.wait()
        let deletion = Task { try await store.deleteLocalData() }
        await cancelled.wait()
        release.send()
        try await deletion.value
        await opening.value
        let old = try #require(openingLedger)
        do {
            try await old.addReceipt(receipt.receipt())
            Issue.record("The superseded opening left a ledger that could save")
        } catch {
            #expect(error as? LedgerError == .ended)
        }
        #expect(opens == 2 && store.state == .open)
        try await assertEmptyAndImport(store, storage)
    }

    @Test func failedDeletionReopensCompleteDataAndImportsAgain() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let defaults = PhoneTest.defaults()
        let dashboard = DashboardStore(sums: PaymentSums(defaults: defaults))
        let imports = ImportStore(dashboard: dashboard, bannerScheduler: ImportTestTimer().schedule)
        let denied = CocoaError(.fileWriteNoPermission)
        let store = holder(storage, dashboard: dashboard, defaults: defaults, imports: imports, deleteStore: { _ in throw denied })
        await store.start()
        let old = try #require(store.phone)
        try await old.choose("groceries")
        _ = try await old.importFiles([file])
        _ = try await old.saveReceipt(receipt)
        let previous = try await old.export()
        dashboard.sums.setEverywhere(true)

        let entered = TestSignal(), release = TestSignal()
        let hook = PhoneWork(old)
        hook.intercept[.importFiles] = { entered.send(); await release.wait() }
        imports.debugImport([nextFile])
        let importing = Task { await imports.importAndWait() }
        await entered.wait()
        await #expect(throws: denied) { try await store.deleteLocalData() }
        release.send()
        await importing.value
        await store.retry()
        let reopened = try #require(store.phone)
        let actual = try await reopened.export()
        #expect(actual.accounts == previous.accounts && actual.payments == previous.payments)
        #expect(actual.categories == previous.categories && actual.learned == previous.learned && actual.receipts == previous.receipts)
        #expect(dashboard.sums.choices.everywhere)

        await imports.storeOpened()
        await imports.pendingImportsFinished()
        #expect(reopened.summary.payments == 2)
        #expect(!imports.isBusy && imports.waitingCount == 0)
    }

    @Test func anImportFinishingDuringMessageSchedulingCannotRestoreDefaults() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let defaults = PhoneTest.defaults()
        let center = FakeMessageCenter()
        let messages = AresiumMessages(defaults: defaults, center: center)
        let dashboard = DashboardStore()
        dashboard.messages = messages
        let imports = ImportStore(dashboard: dashboard, bannerScheduler: ImportTestTimer().schedule)
        let store = holder(storage, dashboard: dashboard, defaults: defaults, imports: imports)
        await store.start()
        await messages.idle()
        let old = try #require(store.phone)
        let entered = TestSignal(), release = TestSignal()
        let hook = PhoneWork(old)
        hook.intercept[.importFiles] = { entered.send(); await release.wait() }
        imports.debugImport([file])
        let importing = Task { await imports.importAndWait() }
        await entered.wait()

        let scheduling = TestSignal(), finishScheduling = TestSignal()
        await center.holdAuthorization {
            await scheduling.send()
            await finishScheduling.wait()
        }
        messages.setEnabled(true)
        await scheduling.wait()
        let deletion = Task { try await store.deleteLocalData() }
        await waitForState { store.phone == nil || !messages.preferences.enabled }
        release.send()
        await importing.value
        finishScheduling.send()
        try await deletion.value
        await messages.idle()

        let history = defaults.data(forKey: AresiumMessages.historyKey)
            .flatMap { try? JSONDecoder().decode(MessageHistory.self, from: $0) }
        #expect(history == nil)
        #expect(defaults.data(forKey: AresiumMessages.progressKey) == nil)
        #expect(await center.requests().isEmpty)
        #expect(imports.banner == nil)
        #expect(store.phone?.summary.isEmpty == true)
    }

    @Test func aSendingRoundStopsAndALateFirstSendCannotRecreateTheFile() async throws {
        let storage = PhoneTest.storage()
        defer { try? FileManager.default.removeItem(at: storage.root) }
        let transport = DeletionTransport()
        let outbox = BankOutbox(file: storage.bankOutboxURL, api: BankOutboxAPI(transport: transport))
        let store = holder(storage, outbox: outbox)
        await store.start()
        func submission(_ bank: String) throws -> BankSubmission {
            .request(try BankRequestSubmission(bank: bank, appVersion: "1.0", language: .english))
        }
        _ = await outbox.submit(try submission("Fictional First Bank"))
        _ = await outbox.submit(try submission("Fictional Second Bank"))
        #expect(outbox.waiting.count == 2)
        let roundGate = transport.holdNext()
        let round = Task { await outbox.sendWaiting() }
        await roundGate.entered.wait()
        let sendGate = transport.holdNext()
        let direct = try submission("Fictional Third Bank")
        let first = Task { await outbox.submit(direct) }
        await sendGate.entered.wait()

        let deletion = await Task { try await store.deleteLocalData() }.result
        roundGate.release.send()
        sendGate.release.send()
        try deletion.get()
        await round.value
        _ = await first.value
        #expect(transport.requests == 4)
        #expect(!FileManager.default.fileExists(atPath: storage.bankOutboxURL.path))
        #expect(outbox.waiting.isEmpty)
    }
}

@MainActor
private final class DeletionTransport: HTTPTransport {
    private(set) var requests = 0
    private var gate: (entered: TestSignal, release: TestSignal)?

    func holdNext() -> (entered: TestSignal, release: TestSignal) {
        let signals = (entered: TestSignal(), release: TestSignal())
        gate = signals
        return signals
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests += 1
        if let gate {
            self.gate = nil
            gate.entered.send()
            await gate.release.wait()
        }
        return (Data(), HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!)
    }
}
