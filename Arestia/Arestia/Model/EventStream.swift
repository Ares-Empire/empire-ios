import Foundation
import os

/// flatd's event stream (`/api/events`): a snapshot on connect, then one message per change. Behind a protocol, so the
/// store's tests feed it made-up events.
#if DEBUG
nonisolated protocol FlatEventPreparing: Sendable {
    /// The events until the connection ends: the stream finishes with `FlatdError.refused` on a 401 and
    /// `FlatdError.unreachable` on anything else (the store then tries again), a server without flatd's key included.
    func prepare(_ request: URLRequest, pin: FlatdPin) throws -> any PreparedEvents
}
typealias FlatEventSource = any FlatEventPreparing
#else
typealias FlatEventSource = WebSocketEvents
#endif

nonisolated protocol PreparedEvents: SuspendedRequest {
    var hasOpened: Bool { get }
    var wasHealthy: Bool { get }
    func stream(route: HomeRoute?) -> AsyncThrowingStream<FlatEvent, Error>
}

/// Records the socket's lifetime before any buffered events are consumed by the store.
nonisolated final class EventStreamHealth: Sendable {
    private struct State {
        var opened: ContinuousClock.Instant?
        var healthy = false
        var ended = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let clock: Deadline.Clock

    init(clock: Deadline.Clock = .continuous) { self.clock = clock }

    var hasOpened: Bool { state.withLock { $0.opened != nil } }
    var wasHealthy: Bool { state.withLock { $0.healthy } }

    func open() {
        state.withLock {
            if !$0.ended { $0.opened = clock.now() }
        }
    }

    func pong() {
        state.withLock {
            if !$0.ended, $0.opened != nil { $0.healthy = true }
        }
    }

    func end() {
        state.withLock {
            guard !$0.ended else { return }
            $0.ended = true
            if let opened = $0.opened, opened.duration(to: clock.now()) >= .seconds(10) { $0.healthy = true }
        }
    }
}

nonisolated extension FlatdClient {
    func openEvents(using source: FlatEventSource) async throws -> any PreparedEvents {
        guard let gate else { throw FlatdError.notPaired }
        return try await openEventStream(eventsRequest, pin: pin, admission: .gated(gate), route: route, source: source)
    }
}

private nonisolated func openEventStream(
    _ request: URLRequest, pin: FlatdPin, admission: FlatdAdmission, route: HomeRoute?, source: FlatEventSource
) async throws -> any PreparedEvents {
    let request = request.withLanguage()
    let cap = Deadline(after: .seconds(request.timeoutInterval))
    let outcome: Attempt<any PreparedEvents>.Outcome = await FlatdLaunch.run(
        admission: admission, rule: WriteRule(cap: cap),
        prepare: { _ in
            let prepared = try source.prepare(request, pin: pin)
            return .init(request: prepared, afterStart: { $0.end(.success(prepared)) })
        }, didResume: {
            #if DEBUG
            FlatdClient.logDispatch(request, route: route, deadline: nil)
            #endif
        })
    let prepared = try outcome.result.get()
    if Task.isCancelled {
        prepared.cancelAndScheduleCleanup()
        throw CancellationError()
    }
    return prepared
}

/// The real stream over a WebSocket. A sleeping Mac can leave a socket open without answering a ping.
nonisolated struct WebSocketEvents: Sendable {
    static func pingInterval(for route: HomeRoute?) -> Duration { route == .remote ? .seconds(10) : .seconds(20) }

    static func pongTimeout(for route: HomeRoute?) -> Duration {
        if route == .remote { return .seconds(5) }
        #if DEBUG && ARESTIA_GATE
        return FlatdRequestTimeout.duration
        #else
        return .seconds(8)
        #endif
    }

    /// flatd sends its snapshot at once; a stream without one this long is not flatd's (or flatd is stuck): it ends.
    #if DEBUG && ARESTIA_GATE
    static let snapshotWithin = FlatdRequestTimeout.duration
    #else
    static let snapshotWithin: Duration = .seconds(10)
    #endif
    fileprivate static let log = Logger(subsystem: "de.ares-empire.arestia", category: "events")

    static func keepAlive(route: HomeRoute?, clock: Deadline.Clock = .continuous,
                          ping: (Duration) async -> Bool) async {
        let interval = pingInterval(for: route)
        var next = clock.now() + interval
        while !Task.isCancelled {
            do { try await clock.sleepUntil(next) } catch { return }
            guard !Task.isCancelled, await ping(pongTimeout(for: route)) else { return }
            let now = clock.now()
            repeat { next += interval } while next < now
        }
    }

    static func snapshotTimedOut(clock: Deadline.Clock = .continuous, snapshotSeen: () -> Bool) async -> Bool {
        do { try await clock.sleepUntil(clock.now() + snapshotWithin) } catch { return false }
        return !Task.isCancelled && !snapshotSeen()
    }

    #if DEBUG
    func events(from request: URLRequest, pin: FlatdPin) async -> AsyncThrowingStream<FlatEvent, Error> {
        do {
            return try await openEventStream(request, pin: pin, admission: .open, route: nil, source: self)
                .stream(route: nil)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }
    }
    func prepare(_ request: URLRequest, pin: FlatdPin) throws -> any PreparedEvents {
        try prepareSocket(request, pin: pin)
    }
    #else
    fileprivate func prepare(_ request: URLRequest, pin: FlatdPin) throws -> any PreparedEvents {
        try prepareSocket(request, pin: pin)
    }
    #endif

    private func prepareSocket(_ request: URLRequest, pin: FlatdPin) throws -> any PreparedEvents {
        guard request.url?.scheme?.lowercased() == "wss" else { throw FlatdError.unreachable }
        let health = EventStreamHealth()
        let session = FlatdSession.events(pin: pin) { health.open() }
        return SocketEvents(session: session, task: session.webSocketTask(with: request), health: health)
    }
}

#if DEBUG
extension WebSocketEvents: FlatEventPreparing {}
#endif

private nonisolated struct SocketEvents: PreparedEvents {
    let session: URLSession
    let task: URLSessionWebSocketTask
    let health: EventStreamHealth

    var hasOpened: Bool { health.hasOpened }
    var wasHealthy: Bool { health.wasHealthy }

    func resume() { task.resume() }

    func cancel() { task.cancel() }

    func cleanupAfterCancellation() { session.invalidateAndCancel() }

    func stream(route: HomeRoute?) -> AsyncThrowingStream<FlatEvent, Error> {
        return AsyncThrowingStream { continuation in
            let snapshotSeen = OSAllocatedUnfairLock(initialState: false)
            let reader = Task {
                do {
                    while !Task.isCancelled {
                        let message = try await task.receive()
                        let data: Data? = switch message {
                        case let .data(data): data
                        case let .string(text): Data(text.utf8)
                        @unknown default: nil
                        }
                        if let data, let event = FlatEvent.decode(data) {
                            if case .snapshot = event { snapshotSeen.withLock { $0 = true } }
                            continuation.yield(event)
                        } else {
                            WebSocketEvents.log.error("an event did not decode (\(data?.count ?? 0, privacy: .public) bytes)")
                        }
                    }
                } catch {
                    health.end()
                    let status = (task.response as? HTTPURLResponse)?.statusCode
                    WebSocketEvents.log.notice("events ended (\(status ?? 0, privacy: .public))")
                    continuation.finish(throwing: status == 401 ? FlatdError.refused : FlatdError.unreachable)
                }
            }
            let deadline = Task {
                guard await WebSocketEvents.snapshotTimedOut(snapshotSeen: { snapshotSeen.withLock { $0 } }) else { return }
                health.end()
                WebSocketEvents.log.notice("no snapshot in time: the stream ends")
                task.cancel(with: .goingAway, reason: nil)
                continuation.finish(throwing: FlatdError.unreachable)
            }
            let pinger = Task {
                await WebSocketEvents.keepAlive(route: route) { timeout in
                    await Self.ping(task, timeout: timeout, pong: health.pong)
                }
                guard !Task.isCancelled else { return }
                health.end()
                WebSocketEvents.log.notice("no pong: the stream is gone")
                task.cancel(with: .goingAway, reason: nil)
                continuation.finish(throwing: FlatdError.unreachable)
            }
            continuation.onTermination = { _ in
                health.end()
                reader.cancel()
                deadline.cancel()
                pinger.cancel()
                task.cancel(with: .normalClosure, reason: nil)
                session.invalidateAndCancel()
            }
        }
    }

    private static func ping(_ task: URLSessionWebSocketTask, timeout: Duration, pong: @escaping @Sendable () -> Void) async -> Bool {
        let answered = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        return await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            let finish: @Sendable (Bool) -> Void = { value in
                let first = answered.withLock { state -> Bool in
                    guard state == nil else { return false }
                    state = value
                    return true
                }
                if first {
                    if value { pong() }
                    done.resume(returning: value)
                }
            }
            task.sendPing { error in finish(error == nil) }
            Task {
                try? await Task.sleep(for: timeout)
                finish(false)
            }
        }
    }
}
