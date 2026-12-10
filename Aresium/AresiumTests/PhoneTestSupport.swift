import Foundation
import Testing
@testable import Aresium

// Helpers for the phone-mode tests: a fake network answering by route, a signed-in session, a store in a temporary
// folder, the app's engine, the made-up bank files in Engine/. Everything here is made up.

/// Answers requests by "METHOD /path" from queued answers (the last one repeats); unknown routes get 404. `offline`
/// fails every request as without a connection.
@MainActor
final class RoutedTransport: HTTPTransport {
    var requests: [URLRequest] = []
    var routes: [String: [(Int, Data)]] = [:]
    var offline = false

    func answer(_ route: String, _ status: Int = 200, _ body: Any) {
        let data = body as? Data ?? (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        routes[route, default: []].append((status, data))
    }

    func requests(to route: String) -> [URLRequest] { requests.filter { Self.route($0) == route } }

    static func route(_ request: URLRequest) -> String { "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")" }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        if offline { throw URLError(.notConnectedToInternet) }
        let route = Self.route(request)
        var queue = routes[route] ?? []
        let answer = queue.first ?? (404, Data(#"{"error":"Not found"}"#.utf8))
        if queue.count > 1 { queue.removeFirst(); routes[route] = queue }
        return (answer.1, HTTPURLResponse(url: request.url!, statusCode: answer.0, httpVersion: nil, headerFields: nil)!)
    }
}

extension PhoneBackend {
    /// Direct-edit tests read the revision that a category editor would show first.
    func saveTags(id: String, categories: [String], dropCurrent: Bool) async throws -> SwitchResult {
        let revision = try #require(try await transactionDetail(id: id).ledgerRevision)
        return try await saveTags(id: id, categories: categories, dropCurrent: dropCurrent, expectedRevision: revision)
    }
}

@MainActor
enum PhoneTest {
    static func defaults() -> UserDefaults {
        let name = "aresium-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// A storage root of its own in the worktree's build folder (never the simulator's real Application Support).
    static func storage() -> PhoneStorage {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "build/22-test-stores/\(UUID().uuidString)", directoryHint: .isDirectory)
        return PhoneStorage(root: root)
    }

    static func engine() throws -> AresiumEngine { try AresiumEngine.bundled() }

    /// A phone backend on the storage's store (a new one of its own by default), with these categories ticked.
    static func backend(storage: PhoneStorage = storage(), chosen: [String] = []) async throws -> PhoneBackend {
        let ledger = try await Task.detached { try storage.open() }.value
        let backend = PhoneBackend(ledger: ledger, engine: try engine(), defaults: defaults())
        backend.today = { "2026-10-27" }
        try await backend.load()
        for id in chosen { try await ledger.choose(id) }
        try await backend.refresh()
        return backend
    }

    /// A made-up bank file from the tests' Engine/ folder.
    static func fixture(_ name: String) throws -> ImportFile {
        let bundle = Bundle(for: FixtureAnchor.self)
        let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
        let url = bundle.url(forResource: parts[0], withExtension: parts[1], subdirectory: "Engine")
            ?? bundle.url(forResource: parts[0], withExtension: parts[1])
        return ImportFile(name: name, data: try Data(contentsOf: #require(url, "Missing fixture \(name)")))
    }

    /// A VR Bank CSV (its known layout) with these made-up rows: (day, counterparty, text, amount in cents).
    static func vrBank(_ rows: [(String, String, String, Int)], name: String = "vr.csv") -> ImportFile {
        var lines = ["IBAN Auftragskonto;Buchungstag;Valutadatum;Name Zahlungsbeteiligter;Buchungstext;Verwendungszweck;Betrag;Währung;Soll/Haben;Saldo nach Buchung"]
        for (day, who, text, cents) in rows {
            let amount = String(format: "%d,%02d", abs(cents) / 100, abs(cents) % 100)
            lines.append(";\(day);\(day);\(who);Kartenzahlung;\(text);\(amount);EUR;\(cents < 0 ? "S" : "H");")
        }
        return ImportFile(name: name, data: Data((lines.joined(separator: "\n") + "\n").utf8))
    }

}

private final class FixtureAnchor: NSObject {}


/// Records the public work and can hold or fail the next call of a chosen kind.
@MainActor
final class PhoneWork {
    struct Failure: LocalizedError {
        var errorDescription: String? { "Fictional store failure" }
    }

    private(set) var calls: [PhoneBackend.Work] = []
    var intercept: [PhoneBackend.Work: () async throws -> Void] = [:]

    init(_ phone: PhoneBackend) {
        phone.beforeWork = { [weak self] work in
            guard let self else { return }
            self.calls.append(work)
            try await self.intercept.removeValue(forKey: work)?()
        }
    }

    func count(_ work: PhoneBackend.Work) -> Int { calls.filter { $0 == work }.count }
}

extension LedgerExport {
    /// Gives a fixture the fields available before import history, preserving earlier features for their own tests.
    func beforeImportHistory(schema: Int) -> LedgerExport {
        var old = self
        old.schema = schema
        old.imports = []
        old.deletionGaps = []
        for index in old.payments.indices {
            old.payments[index].importIDs = nil
            old.payments[index].keyImports = nil
            old.payments[index].primaryKey = nil
            old.payments[index].bankBalance = nil
            old.payments[index].balanceEvidence = nil
            old.payments[index].checkAgainst = nil
        }
        return old
    }
}


extension PhoneLedger {
    func payments() throws -> [LedgerPayment] { try allStoredPayments() }
    func payment(_ id: String) throws -> LedgerPayment? { try allStoredPayment(id) }
}

extension PhoneBackend {
    func payment(_ id: String) async throws -> LedgerPayment? { try await ledger.allStoredPayment(id) }
}
