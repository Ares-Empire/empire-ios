import Foundation
import os
@testable import Arestia

// Made-up flat for the tests: generic devices only ("Fan 1", "Blind 1"), never the real flat's.

/// flatd's answers to requests, by method and path; records what was asked.
nonisolated final class FakeTransport: PreparingTransport, @unchecked Sendable {
    struct Answer: @unchecked Sendable {
        var status = 200
        var body: Any = [String: Any]()
        var fails: URLError.Code?    // no answer: .cannotConnectToHost (flatd out of reach), .timedOut (too slow)
        var delay: Duration?         // a slow answer
        var beforeReply: (@Sendable () async -> Void)?
    }

    private let lock = NSLock()
    /// flatd's health answers unless a test says otherwise.
    private var answers: [String: Answer] = ["GET /api/health": Answer(body: ["ok": true, "version": "1.1.0-test"])]
    private(set) var requests: [URLRequest] = []

    /// `"POST /api/devices/fan:fan_1"` → answer.
    func answer(_ route: String, status: Int = 200, body: Any = [String: Any](), fails: Bool = false,
                failure: URLError.Code = .cannotConnectToHost, delay: Duration? = nil,
                beforeReply: (@Sendable () async -> Void)? = nil) {
        lock.withLock {
            answers[route] = Answer(status: status, body: body, fails: fails ? failure : nil, delay: delay,
                                    beforeReply: beforeReply)
        }
    }

    /// Every answer for this host: as if another device held the address (`host` "192.0.2.10").
    func requests(to host: String) -> [URLRequest] { sent.filter { $0.url?.host() == host } }

    var onPrepare: (@Sendable (URLRequest) -> Void)?
    var afterResume: (@Sendable (URLRequest) -> Void)?
    var cancellationRequested: (@Sendable (URLRequest) -> Void)?
    var cancelled: (@Sendable (URLRequest) -> Void)?

    func prepare(_ request: URLRequest, reply: Attempt<HTTPReply>) throws -> any SuspendedRequest {
        prepare(request, reply: reply, transform: { $0 })
    }

    func prepare(_ request: URLRequest, reply: Attempt<HTTPReply>,
                 transform: @escaping @Sendable (HTTPReply) async throws -> HTTPReply) -> any SuspendedRequest {
        onPrepare?(request)
        let work = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)
        return FakeRequest(onResume: {
            let answer = self.start(request)
            let task = Task {
                do {
                    guard let answer else { throw URLError(.cannotConnectToHost) }
                    if let delay = answer.delay { try await Task.sleep(for: delay) }
                    guard !Task.isCancelled else { return }
                    await answer.beforeReply?()
                    if let failure = answer.fails { throw URLError(failure) }
                    let data: Data
                    let headers: [String: String]?
                    if let text = answer.body as? String {
                        data = Data(text.utf8)
                        headers = ["Content-Type": "text/plain"]
                    } else {
                        data = try JSONSerialization.data(withJSONObject: answer.body)
                        headers = nil
                    }
                    let response = HTTPURLResponse(url: request.url!, statusCode: answer.status,
                                                   httpVersion: nil, headerFields: headers)!
                    reply.end(.success(try await transform((data, response))))
                } catch {
                    reply.end(.failure(error))
                }
            }
            work.withLock { $0 = task }
        }, onCancel: {
            self.cancellationRequested?(request)
        }, after: { self.afterResume?(request) }, cleanup: {
            work.withLock { $0 }?.cancel()
            self.cancelled?(request)
        })
    }

    private func start(_ request: URLRequest) -> Answer? {
        let method = request.httpMethod ?? "GET", path = request.url?.path(percentEncoded: true) ?? ""
        let host = request.url?.host() ?? ""
        return lock.withLock {
            requests.append(request)
            return answers["\(method) \(host)\(path)"] ?? answers["\(method) \(path)"]
        }
    }

    var sent: [URLRequest] { lock.withLock { requests } }

    func bodies(for route: String) -> [[String: Any]] {
        sent.filter { ($0.httpMethod ?? "GET") + " " + ($0.url?.path(percentEncoded: true) ?? "") == route }
            .compactMap { $0.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }
    }
}

nonisolated struct FakeRequest: SuspendedRequest {
    let onResume: @Sendable () -> Void
    let onCancel: @Sendable () -> Void
    var after: @Sendable () -> Void = {}
    var cleanup: @Sendable () -> Void = {}

    func resume() { onResume() }
    func cancel() { onCancel() }
    func cleanupAfterCancellation() { cleanup() }
    func afterResume() { after() }
}

/// The event stream, fed by the test.
nonisolated final class FakeEvents: FlatEventPreparing, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<FlatEvent, Error>.Continuation?
    private var snapshotSeen: OSAllocatedUnfairLock<Bool>?
    private var health: EventStreamHealth?
    private(set) var requests: [URLRequest] = []

    private(set) var pins: [FlatdPin] = []

    var onPrepare: (@Sendable () -> Void)?
    var afterResume: (@Sendable () -> Void)?
    var cancelled: (@Sendable () -> Void)?

    let keepAliveClock: Deadline.Clock?
    let snapshotClock: Deadline.Clock?
    let clock: Deadline.Clock
    let onPing: @Sendable (HomeRoute?, Duration) -> Void

    init(keepAliveClock: Deadline.Clock? = nil, snapshotClock: Deadline.Clock? = nil, clock: Deadline.Clock? = nil,
         onPing: @escaping @Sendable (HomeRoute?, Duration) -> Void = { _, _ in }) {
        self.keepAliveClock = keepAliveClock
        self.snapshotClock = snapshotClock
        self.clock = clock ?? keepAliveClock ?? snapshotClock ?? .continuous
        self.onPing = onPing
    }

    func prepare(_ request: URLRequest, pin: FlatdPin) throws -> any PreparedEvents {
        onPrepare?()
        let (events, continuation) = AsyncThrowingStream<FlatEvent, Error>.makeStream()
        let snapshotSeen = OSAllocatedUnfairLock(initialState: false)
        let health = EventStreamHealth(clock: clock)
        return Events(events: events, continuation: continuation, keepAliveClock: keepAliveClock,
                      snapshotClock: snapshotClock, snapshotSeen: snapshotSeen, onPing: onPing, health: health,
                      request: FakeRequest(onResume: {
            health.open()
            self.lock.withLock {
                self.requests.append(request)
                self.pins.append(pin)
                self.continuation = continuation
                self.snapshotSeen = snapshotSeen
                self.health = health
            }
        }, onCancel: {
            continuation.finish()
        }, after: { self.afterResume?() }, cleanup: {
            self.cancelled?()
        }))
    }

    private struct Events: PreparedEvents {
        let events: AsyncThrowingStream<FlatEvent, Error>
        let continuation: AsyncThrowingStream<FlatEvent, Error>.Continuation
        let keepAliveClock: Deadline.Clock?
        let snapshotClock: Deadline.Clock?
        let snapshotSeen: OSAllocatedUnfairLock<Bool>
        let onPing: @Sendable (HomeRoute?, Duration) -> Void
        let health: EventStreamHealth
        let request: FakeRequest
        var hasOpened: Bool { health.hasOpened }
        var wasHealthy: Bool { health.wasHealthy }

        func resume() { request.resume() }
        func cancel() { request.cancel() }
        func cleanupAfterCancellation() { request.cleanupAfterCancellation() }
        func afterResume() { request.afterResume() }
        func stream(route: HomeRoute?) -> AsyncThrowingStream<FlatEvent, Error> {
            let pinger = keepAliveClock.map { clock in
                Task {
                    await WebSocketEvents.keepAlive(route: route, clock: clock) { timeout in
                        onPing(route, timeout)
                        health.pong()
                        return true
                    }
                }
            }
            let deadline = snapshotClock.map { clock in
                Task {
                    if await WebSocketEvents.snapshotTimedOut(clock: clock, snapshotSeen: { snapshotSeen.withLock { $0 } }) {
                        health.end()
                        continuation.finish(throwing: FlatdError.unreachable)
                    }
                }
            }
            continuation.onTermination = { _ in
                health.end()
                pinger?.cancel()
                deadline?.cancel()
            }
            return events
        }
    }

    var sent: [URLRequest] { lock.withLock { requests } }

    var isOpen: Bool { lock.withLock { continuation != nil } }

    func pong() { lock.withLock { health?.pong() } }

    func send(_ event: FlatEvent) {
        let continuation = lock.withLock {
            if case .snapshot = event { snapshotSeen?.withLock { $0 = true } }
            return self.continuation
        }
        continuation?.yield(event)
    }

    func end(_ error: Error? = nil) {
        let continuation = lock.withLock { () -> AsyncThrowingStream<FlatEvent, Error>.Continuation? in
            health?.end()
            defer { self.continuation = nil }
            return self.continuation
        }
        continuation?.finish(throwing: error)
    }
}

/// The pairing in memory, with the Keychain's label rules.
final class MemoryKeys: FlatdKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var item: (value: String, label: String)?
    var failsToDelete = false
    var beforeDelete: (@Sendable () -> Void)?
    var failsToRead = false
    var beforeRead: (@Sendable () throws -> Void)?
    /// Runs after each read: another process changing the pairing between two readings of one caller.
    var afterRead: (@Sendable () -> Void)?
    func read() throws -> String? {
        try beforeRead?()
        if failsToRead { throw FlatdKeychainError(status: -1) }
        let value = lock.withLock { item?.value }
        afterRead?()
        return value
    }
    func save(_ value: String, label: String) throws { lock.withLock { item = (value, label) } }
    func add(_ value: String, label: String) throws -> Bool {
        lock.withLock {
            guard item == nil else { return false }
            item = (value, label)
            return true
        }
    }
    var beforeUpdate: (@Sendable () -> Void)?
    var rejectUpdate: (@Sendable () -> Bool)?
    func update(_ value: String, ifLabel label: String, newLabel: String) -> Bool {
        beforeUpdate?()
        if rejectUpdate?() == true { return false }
        return lock.withLock {
            guard item?.label == label else { return false }
            item = (value, newLabel)
            return true
        }
    }
    /// The saved item's label (its version), for the tests.
    var label: String? { lock.withLock { item?.label } }
    func delete() throws {
        beforeDelete?()
        if failsToDelete { throw FlatdKeychainError(status: -1) }
        lock.withLock { item = nil }
    }
}

enum Flat {
    static let base = URL(string: "https://192.0.2.10:8788")!
    /// A made-up identity (the fake transport checks no certificate; `TrustTests` do, with made-up certificates).
    static let pin = FlatdPin(String(repeating: "ab", count: 32))!

    /// The test pairing's identity (`FlatdPairing.id`), the same in every test's connection.
    static let id = UUID(uuidString: "00000000-0000-4000-8000-00000000a1a1")!

    static func pairing(at url: URL = base, token: String = key, id: UUID = id) -> FlatdPairing {
        FlatdPairing(baseURL: url, token: token, pin: pin, id: id)
    }
    static let key = "test-key-0123456789abcdef"
    /// Other made-up keys, built from `key` (a literal would look like a real key to the secret scanner).
    static let renewedKey = "renewed-" + key
    static let otherKey = "other-" + key

    /// A names file of its own (`DeviceNameFile`), in a new folder of the temporary directory.
    static func nameFile() -> DeviceNameFile {
        let folder = FileManager.default.temporaryDirectory.appending(path: "arestia-tests-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return DeviceNameFile(url: folder.appending(path: "device-names.json"))
    }

    /// A connection in a defaults suite and a names file of its own, and an in-memory key.
    static func connection(linked: Bool = true) -> FlatdConnection {
        let defaults = UserDefaults(suiteName: "arestia-tests-" + UUID().uuidString)!
        let connection = FlatdConnection(defaults: defaults, names: nameFile(), keychain: MemoryKeys(), lock: .processOnly)
        if linked { try? connection.save(pairing()) }
        return connection
    }

    static func fan(_ number: Int, on: Bool = false, offAt: String? = nil, online: Bool = true) -> [String: Any] {
        ["id": "fan:fan_\(number)", "kind": "fan", "label": "Fan \(number)", "room": "living",
         "controls": ["on", "for_s"],
         "state": ["on": on, "off_at": offAt as Any? ?? NSNull(), "online": online, "power_w": on ? 38.0 : 0.0]]
    }

    static func rollo(_ number: Int, position: Int = 0, moving: String? = nil, target: Int? = nil,
                      favourite: Int? = nil) -> [String: Any] {
        ["id": "rollo:blind_\(number)", "kind": "rollo", "label": "Blind \(number)", "controls": ["command", "position"],
         "state": ["position": position, "moving": moving as Any? ?? NSNull(), "target": target as Any? ?? NSNull(),
                   "favourite": favourite as Any? ?? NSNull(), "online": true]]
    }

    static let cooking: [String: Any] = ["id": "cooking", "label": "Cooking", "active": false, "since": NSNull(),
                                         "devices": ["fan:fan_1", "fan:fan_2", "rollo:blind_1"]]

    static func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
    }

    static func devices(_ objects: [[String: Any]]) throws -> [Device] { try decode([Device].self, objects) }

    static func snapshot(fans: Int = 2, rollos: Bool = true, cookingActive: Bool = false) throws -> FlatEvent {
        var objects = (1...max(1, fans)).map { fan($0) }
        if rollos { objects += [rollo(1, position: 60, favourite: 60), rollo(2)] }
        var mode = cooking
        mode["active"] = cookingActive
        return .snapshot(devices: try devices(objects), modes: [try decode(FlatMode.self, mode)])
    }

    /// A store on the fakes for the saved pairing (or none), with its controls' reloads counted.
    @MainActor
    static func store(transport: FakeTransport = FakeTransport(), events: FakeEvents = FakeEvents(),
                      connection: FlatdConnection = connection(),
                      loopClock: Deadline.Clock = .continuous,
                      rediscover: @escaping @Sendable () async -> [URL] = { [] }) -> (FlatStore, FakeTransport, FakeEvents, Counter) {
        let reloads = Counter()
        let store = FlatStore(pairing: connection.pairing, connection: connection, transport: transport,
                              eventSource: events, rediscover: rediscover, paths: { AsyncStream { _ in } },
                              loopClock: loopClock, reloadControl: { _ in reloads.count += 1 })
        return (store, transport, events, reloads)
    }

    /// The app's session on the fakes: every store it makes uses them.
    @MainActor
    static func session(transport: FakeTransport = FakeTransport(), events: FakeEvents = FakeEvents(),
                        connection: FlatdConnection = connection()) -> (FlatSession, FakeTransport, FakeEvents, Counter) {
        let reloads = Counter()
        let session = FlatSession(connection: connection, reloadControls: { reloads.count += 1 }) { pairing, changed in
            FlatStore(pairing: pairing, connection: connection, transport: transport, eventSource: events,
                      rediscover: { [] }, paths: { AsyncStream { _ in } }, reloadControl: { _ in reloads.count += 1 }, pairingChanged: changed)
        }
        session.activate()
        return (session, transport, events, reloads)
    }
}

@MainActor
final class Counter {
    var count = 0
}

/// A one-way gate for tests that deliberately block a synchronous worker.
nonisolated final class BlockingStep: @unchecked Sendable {
    private let condition = NSCondition()
    private let timeout: TimeInterval?
    private var open = false
    private var waiters = 0
    private var didEnter = false

    init(timeout: TimeInterval? = 9) { self.timeout = timeout }

    var entered: Bool { condition.withLock { didEnter } }
    var exited: Bool { condition.withLock { didEnter && waiters == 0 } }

    func wait() {
        condition.lock()
        defer { condition.unlock() }
        didEnter = true
        waiters += 1
        defer {
            waiters -= 1
            condition.broadcast()
        }
        if let timeout {
            let deadline = Date(timeIntervalSinceNow: timeout)
            while !open && condition.wait(until: deadline) {}
        } else {
            while !open { condition.wait() }
        }
    }

    /// Wake every current waiter and let any late caller through, including a retry of the same hook.
    func release() {
        condition.lock()
        defer { condition.unlock() }
        open = true
        condition.broadcast()
        while waiters > 0 { condition.wait() }
    }
}

/// Allows multiple fake replies to wait for the same test step, even through cancellation.
nonisolated final class AsyncStep: Sendable {
    private struct State: Sendable {
        var open = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    var entered: Bool { state.withLock { !$0.waiters.isEmpty } }

    func wait() async {
        await withCheckedContinuation { waiter in
            let open = state.withLock { state in
                if !state.open { state.waiters.append(waiter) }
                return state.open
            }
            if open { waiter.resume() }
        }
    }

    func release() {
        let waiting = state.withLock { state in
            state.open = true
            defer { state.waiters.removeAll() }
            return state.waiters
        }
        for waiter in waiting { waiter.resume() }
    }
}

/// Waits until a condition holds: the store's work runs in tasks and on background workers. A passing check returns as
/// soon as the condition holds; the limit only bounds a failing one, and is generous for slow CI runners.
@MainActor
func eventually(_ condition: () -> Bool, timeout: Duration = .seconds(10)) async -> Bool {
    let clock = ContinuousClock(), end = clock.now + timeout
    while clock.now < end {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

nonisolated func requestSummary(_ requests: [URLRequest]) -> String {
    requests.map { request in
        let token = request.value(forHTTPHeaderField: "Authorization") != nil
        return "\(request.httpMethod ?? "?") \(request.url?.host() ?? "?")\(request.url?.path() ?? "") token=\(token)"
    }.joined(separator: ", ")
}


// Raw requests used by the TLS fixture tests. These still use the production launch and pin validation.
nonisolated extension FlatdTransport {
    func send(_ request: URLRequest) async throws -> HTTPReply {
        let transport = capturingFixturesAndTiming(for: request)
        let outcome = await FlatdLaunch.run(admission: .open,
                                            rule: WriteRule(cap: Deadline(after: .seconds(request.timeoutInterval))),
                                            prepare: { .init(request: try transport.prepare(request, reply: $0)) })
        return try outcome.result.get()
    }
}

nonisolated extension FlatdConnection {
    func renew(_ saved: FlatdPairing, with renewed: FlatdPairing) async throws -> Bool {
        try await Deadline(after: .seconds(6)).blocking { try renew(saved, with: renewed, hold: $0) }
    }

    func move(_ pairing: FlatdPairing, to client: FlatdClient) async throws {
        _ = try await Deadline(after: .seconds(6)).blocking { try move(pairing, to: client, hold: $0) }
    }

    func remember(_ devices: [Device], for pairing: UUID) async {
        await Deadline(after: .seconds(6)).bestEffort(within: .seconds(6), default: ()) {
            remember(devices, for: pairing, hold: $0)
        }
    }

    @discardableResult
    func remember(_ devices: [Device], for pairing: UUID, readSince version: UUID?) async -> Bool {
        await Deadline(after: .seconds(6)).bestEffort(within: .seconds(6), default: false) {
            remember(devices, for: pairing, readSince: version, hold: $0)
        }
    }

    @discardableResult
    func remember(_ devices: [Device], from client: FlatdClient, readSince version: UUID?) async -> Bool {
        await Deadline(after: .seconds(6)).bestEffort(within: .seconds(6), default: false) {
            remember(devices, from: client, readSince: version, hold: $0)
        }
    }

    func rememberName(of device: Device, for pairing: UUID) async {
        await Deadline(after: .seconds(6)).bestEffort(within: .seconds(6), default: ()) {
            rememberName(of: device, for: pairing, hold: $0)
        }
    }

    func note(_ trouble: ModeTrouble) async throws {
        try await Deadline(after: .seconds(6)).blocking { try note(trouble, hold: $0) }
    }

    func clearTrouble(mode: String, pairing: UUID, now active: Bool) async throws {
        _ = try await Deadline(after: .seconds(6)).blocking {
            try clearTrouble(mode: mode, pairing: pairing, now: active, hold: $0)
        }
    }
}

/// Logical time advances only when the test moves it. Track pending sleeps so the test can advance one tick at a time.
nonisolated final class RouteClock: Sendable {
    private struct State {
        var now = ContinuousClock.now
        var waits: [UUID: ContinuousClock.Instant] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var now: ContinuousClock.Instant { state.withLock { $0.now } }
    var clock: Deadline.Clock {
        .init(now: { self.now }, sleepUntil: { instant in
            let id = UUID()
            self.state.withLock { $0.waits[id] = instant }
            defer { self.state.withLock { $0.waits[id] = nil } }
            while self.now < instant { try await Task.sleep(for: .milliseconds(1)) }
            try Task.checkCancellation()
        })
    }

    func advance(by duration: Duration) { state.withLock { $0.now += duration } }

    func sleepers(after duration: Duration) -> Int {
        state.withLock { state in state.waits.values.count { $0 == state.now + duration } }
    }
}
