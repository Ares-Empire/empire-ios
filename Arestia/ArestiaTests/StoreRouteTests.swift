import Foundation
import os
import Testing
@testable import Arestia

@MainActor
struct StoreRouteTests {
    private struct Fixture {
        let store: FlatStore
        let transport: FakeTransport
        let events: FakeEvents
        let paths: AsyncStream<FlatNetworkPath>.Continuation
        let home: String
        let away = "listener.home.example.net"

        init(wifi: Bool = true, enrolled: Bool = true, gate: Bool = false,
             marker: RemoteMarker = RemoteMarker(read: { true }),
             homeProbeInterval: Duration = .seconds(60), loopClock: Deadline.Clock = .continuous,
             events: FakeEvents = FakeEvents(), connection: FlatdConnection = Flat.connection(linked: false),
             transport: FakeTransport = FakeTransport(), reloadControls: @escaping @MainActor () -> Void = {}) throws {
            self.events = events
            self.transport = transport
            var pairing = Flat.pairing()
            home = try #require(pairing.baseURL.host())
            if enrolled {
                let pin = String(repeating: "cd", count: 32)
                let listener = try #require(RemoteListener.parse(url: "https://\(away):8443", pin: pin, homePin: pairing.pin))
                pairing.remote = listener
            }
            try connection.save(pairing)
            let (updates, continuation) = AsyncStream<FlatNetworkPath>.makeStream()
            paths = continuation
            paths.yield(FlatNetworkPath(wifi: wifi))
            store = FlatStore(pairing: pairing, connection: connection, transport: transport, eventSource: events,
                              rediscover: { [] }, paths: { updates }, marker: marker,
                              homeProbeInterval: homeProbeInterval, loopClock: loopClock,
                              allowsCellularHomeOnlyPairing: gate, reloadControls: reloadControls)
            transport.answer("GET /api/scenes", body: ["scenes": []])
            transport.answer("GET /api/remote", status: 404)
        }

        func snapshot(on route: HomeRoute, stream: Int) async throws {
            let host = route == .home ? home : away
            try #require(await eventually { events.sent.count == stream && events.sent.last?.url?.host() == host })
            events.send(try Flat.snapshot())
            try #require(await eventually { store.activeRoute == route })
        }
    }

    @Test(arguments: [false, true], [false, true])
    func remoteCommandDeniedAtDispatchChoosesHomeOnce(viewer: Bool, homeAnswers: Bool) async throws {
        let allowed = OSAllocatedUnfairLock(initialState: true)
        let flat = try Fixture(marker: RemoteMarker(read: { allowed.withLock { $0 } }))
        defer { flat.store.stop() }
        let homeHealth = "GET \(flat.home)/api/health"
        flat.transport.answer(homeHealth, fails: true)
        flat.store.start()
        try await flat.snapshot(on: .remote, stream: 1)

        allowed.withLock { $0 = false }
        flat.transport.answer(homeHealth, body: ["ok": true, "version": "1.7.0-test"], fails: !homeAnswers)
        let fan = "fan:fan_1"
        flat.transport.answer("POST /api/devices/\(fan)", body: Flat.fan(1, on: true))
        if viewer {
            let result = await flat.store.pageRequest(fan, body: Data(#"{"on":true}"#.utf8)).value
            if homeAnswers { #expect(result == nil) }
            else if case .awayNeedsUnlock = result {} else { Issue.record("Expected the unlock error") }
        } else {
            flat.store.setFan(fan, on: true)
            try #require(await eventually { !flat.store.isWorking("power:" + fan) })
            if !homeAnswers {
                let message = try #require(flat.store.offer?.message)
                #expect([false, true].map { FlatdError.awayNeedsUnlock(needsPasscode: $0).message() }.contains(message))
            }
        }
        #expect(flat.store.device(fan)?.state.on == homeAnswers)
        let writes = flat.transport.sent.filter { $0.httpMethod == "POST" }
        #expect(writes.compactMap { $0.url?.host() } == (homeAnswers ? [flat.home] : []))
        let probes = flat.transport.sent.filter { $0.url?.path() == "/api/health" }
        #expect(probes.compactMap { $0.url?.host() } == [flat.home, flat.away, flat.home])
        #expect(flat.store.activeRoute == .remote)
    }

    @Test func gateTimingPairingReachesHomeOverCellular() async throws {
        let flat = try Fixture(wifi: false, enrolled: false, gate: true)
        defer { flat.store.stop() }
        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1)
        #expect(try await flat.store.pageClient().route == .home)
        #expect(flat.transport.requests(to: flat.away).isEmpty)
    }

    @Test func wifiFlipReconnectsWithoutCountingAFailure() async throws {
        let flat = try Fixture()
        defer { flat.store.stop() }
        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1)

        let retried = AsyncStep()
        defer { retried.release() }
        let transport = flat.transport
        let scenes = "GET \(flat.away)/api/scenes"
        transport.answer(scenes, fails: true) {
            transport.answer(scenes, body: ["scenes": []]) { await retried.wait() }
        }

        flat.paths.yield(FlatNetworkPath(wifi: false))
        try #require(await eventually { retried.entered })
        // A subsequent real failure still gets the first retry, with the last snapshot marked Reconnecting.
        #expect(flat.store.isReconnecting)
        retried.release()
        try await flat.snapshot(on: .remote, stream: 2)

        flat.paths.yield(FlatNetworkPath(wifi: true))
        try await flat.snapshot(on: .home, stream: 3)
    }

    @Test func commandInFlightIsNeverSentAgainAfterRouteSwitch() async throws {
        let flat = try Fixture()
        let reply = AsyncStep()
        defer {
            reply.release()
            flat.store.stop()
        }
        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1)
        let command = "POST /api/devices/fan:fan_1"
        flat.transport.answer(command, fails: true) { await reply.wait() }
        flat.store.setFan("fan:fan_1", on: true)
        try #require(await eventually { reply.entered })

        flat.paths.yield(FlatNetworkPath(wifi: false))
        try await flat.snapshot(on: .remote, stream: 2)
        reply.release()
        try #require(await eventually { !flat.store.isWorking("power:fan:fan_1") })

        let writes = flat.transport.sent.filter { $0.httpMethod == "POST" }
        #expect(writes.map { $0.url?.host() } == [flat.home])
        #expect(flat.store.activeRoute == .remote)
    }

    @Test func finishingOldLoopCannotClearNewLiveBase() async throws {
        let flat = try Fixture()
        let oldSnapshot = AsyncStep()
        defer {
            oldSnapshot.release()
            flat.store.stop()
        }
        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1)

        let oldLoop = try #require(flat.store.followingTask)
        flat.store.beforeApplyingSnapshot = { await oldSnapshot.wait() }
        flat.events.send(try Flat.snapshot())
        try #require(await eventually { oldSnapshot.entered })
        flat.store.beforeApplyingSnapshot = nil
        flat.paths.yield(FlatNetworkPath(wifi: false))
        try await flat.snapshot(on: .remote, stream: 2)
        let newer = try #require(flat.store.liveBase)

        oldSnapshot.release()
        await oldLoop.value
        #expect(flat.store.liveBase == newer)
        let client = try await flat.store.pageClient()
        #expect(client.route == .remote && client.baseURL == newer.address)
    }

    @Test func firstUnreachableChoiceAfterStreamEndsIsOffline() async throws {
        let flat = try Fixture(wifi: false)
        let health = AsyncStep()
        defer {
            health.release()
            flat.store.stop()
        }
        flat.store.start()
        try await flat.snapshot(on: .remote, stream: 1)

        flat.transport.answer("GET \(flat.away)/api/health", fails: true) { await health.wait() }
        flat.events.end(FlatdError.unreachable)
        try #require(await eventually { health.entered })
        #expect(flat.store.isReconnecting)
        #expect(flat.store.liveBase == nil)
        health.release()
        try #require(await eventually { flat.store.link == .offline })
        #expect(flat.transport.requests(to: flat.away).filter { $0.url?.path() == "/api/health" }.count == 2)
        #expect(flat.store.hasSnapshot)
    }

    @Test(arguments: [false, true])
    func replacementEndingBeforeSnapshotChoosesAgainWithoutWaiting(timedOut: Bool) async throws {
        let clock = RouteClock()
        let events = FakeEvents(snapshotClock: timedOut ? clock.clock : nil)
        let flat = try Fixture(wifi: false, loopClock: clock.clock, events: events)
        defer { flat.store.stop() }
        flat.store.start()
        try await flat.snapshot(on: .remote, stream: 1)
        flat.events.end()
        try #require(await eventually { flat.events.sent.count == 2 })
        #expect(flat.store.isReconnecting)
        flat.transport.answer("GET \(flat.away)/api/health", fails: true)
        if timedOut {
            let within = WebSocketEvents.snapshotWithin
            try #require(await eventually { clock.sleepers(after: within) == 1 })
            clock.advance(by: within)
        } else {
            flat.events.end()
        }
        try #require(await eventually { flat.store.link == .offline })
        #expect(flat.store.hasSnapshot)
        #expect(flat.transport.requests(to: flat.away).filter { $0.url?.path() == "/api/health" }.count == 3)
        // The early end and the failed choice both count toward the next pause.
        #expect(await eventually { clock.sleepers(after: .seconds(2)) == 1 })
    }

    @Test func remoteReturnsToHomeWhenPeriodicProbeAnswersOnWifi() async throws {
        let flat = try Fixture(homeProbeInterval: .milliseconds(50))
        defer { flat.store.stop() }
        let homeHealth = "GET \(flat.home)/api/health"
        flat.transport.answer(homeHealth, fails: true)
        flat.store.start()
        try await flat.snapshot(on: .remote, stream: 1)

        flat.transport.answer(homeHealth, body: ["ok": true, "version": "1.7.0-test"])
        try await flat.snapshot(on: .home, stream: 2)
        #expect(flat.store.liveBase?.address == Flat.base)
    }

    @Test func homeSnapshotWithNullsClearsReadyStatus() async throws {
        let flat = try Fixture()
        defer { flat.store.stop() }
        #expect(flat.store.settingsConnection().awayAccess == .ready)
        flat.transport.answer("GET /api/remote", body: ["url": NSNull(), "spki_sha256": NSNull()])
        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1)
        #expect(await eventually { flat.store.settingsConnection().awayAccess == .notSetUp })
    }

    @Test(arguments: [false, true])
    func settingsPreservesEnrollmentWhenPairingIsUnreadable(enrolled: Bool) throws {
        let flat = try Fixture(enrolled: enrolled)
        let keys = try #require(flat.store.connection.keychain as? MemoryKeys)
        keys.failsToRead = true
        let first = flat.store.settingsConnection().awayAccess
        #expect(first == .unknown)
        #expect(FlatWords.awayAccess(first, language: .english) == "Unknown")
        #expect(FlatWords.awayAccess(first, language: .german) == "Unbekannt")

        keys.failsToRead = false
        let known = flat.store.settingsConnection().awayAccess
        #expect(known == (enrolled ? .ready : .notSetUp))
        keys.failsToRead = true
        #expect(flat.store.settingsConnection().awayAccess == known)
    }

    @Test func normalSessionStaysUnderThirtyRequestsInAnyTenSeconds() async throws {
        let clock = RouteClock()
        let http = OSAllocatedUnfairLock<[ContinuousClock.Instant]>(initialState: [])
        struct Ping: Equatable, Sendable {
            let at: ContinuousClock.Instant
            let route: HomeRoute?
            let timeout: Duration
        }
        let pings = OSAllocatedUnfairLock<[Ping]>(initialState: [])
        let events = FakeEvents(keepAliveClock: clock.clock) { route, timeout in
            pings.withLock { $0.append(Ping(at: clock.now, route: route, timeout: timeout)) }
        }
        let transport = FakeTransport()
        let connection = Flat.connection(linked: false)
        let controls = FlatActions(reach: FlatdReach(connection: connection, transport: transport,
                                                     rediscover: { [] }, path: { .localPossible },
                                                     marker: RemoteMarker(read: { true })))
        transport.answer("GET /api/modes", body: ["modes": [Flat.cooking]])
        transport.answer("GET /api/devices", body: ["devices": [Flat.fan(1), Flat.rollo(1)]])
        var refreshes: [Task<Void, Error>] = []
        let flat = try Fixture(loopClock: clock.clock, events: events, connection: connection, transport: transport) {
            ArestiaControlKind.reloadAll()
            // Drive the same reads as the three installed controls when iOS handles a reload.
            refreshes.append(Task {
                async let cooking = controls.cookingState()
                async let fans = controls.fansRunning()
                async let blind = controls.rolloControl(SavedDevice.id(for: "rollo:blind_1", of: Flat.id))
                let (_, _, state) = try await (cooking, fans, blind)
                if case .blind = state {} else { Issue.record("Expected the configured blind's state") }
            })
        }
        defer { flat.store.stop() }
        transport.afterResume = { _ in http.withLock { $0.append(clock.now) } }
        // The stream upgrade is HTTP. Subsequent WebSocket pings are recorded on their own.
        events.afterResume = { http.withLock { $0.append(clock.now) } }

        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1)
        try #require(await eventually { flat.transport.sent.contains { $0.url?.path() == "/api/remote" } })
        let command = "POST /api/devices/fan:fan_1"
        flat.transport.answer(command, body: Flat.fan(1, on: true))
        flat.store.setFan("fan:fan_1", on: true, minutes: 10)
        try #require(await eventually { !flat.store.isWorking("power:fan:fan_1") })
        #expect(flat.store.device("fan:fan_1")?.state.on == true)
        #expect(!refreshes.isEmpty)
        for refresh in refreshes { try await refresh.value }

        let homeStart = clock.now
        try #require(await eventually { clock.sleepers(after: .seconds(20)) == 1 })
        clock.advance(by: .seconds(20))
        try #require(await eventually { pings.withLock { $0.count } == 1 })
        #expect(pings.withLock { $0 } == [Ping(at: homeStart + .seconds(20), route: .home, timeout: .seconds(8))])

        let homeHealth = "GET \(flat.home)/api/health"
        flat.transport.answer(homeHealth, fails: true)
        flat.events.end()
        try await flat.snapshot(on: .remote, stream: 2)
        for refresh in refreshes { try await refresh.value }

        let remoteStart = clock.now
        let homeProbeCount = { flat.transport.requests(to: flat.home).filter { $0.url?.path() == "/api/health" }.count }
        try #require(await eventually { clock.sleepers(after: .seconds(60)) == 1 })

        for tick in 1...12 {
            // At 50 and 110 seconds both the next ping and the home probe are due in ten seconds.
            let due = tick.isMultiple(of: 6) ? 2 : 1
            try #require(await eventually { clock.sleepers(after: .seconds(10)) == due })
            let probesBefore = homeProbeCount()
            clock.advance(by: .seconds(10))
            try #require(await eventually { pings.withLock { $0.count } == tick + 1 })
            if tick.isMultiple(of: 6) {
                try #require(await eventually { homeProbeCount() == probesBefore + 1 })
                try #require(await eventually { clock.sleepers(after: .seconds(60)) == 1 })
                #expect(flat.store.activeRoute == .remote)
            }
            if tick == 6 {
                flat.transport.answer("GET /viewer", status: 304)
                let page = try await flat.store.pageClient()
                #expect(try await page.viewerPage(ifNoneMatch: "cached") == .unchanged)
                flat.transport.answer(command, body: Flat.fan(1))
                let before = refreshes.count
                let result = await flat.store.pageRequest("fan:fan_1", body: Data(#"{"on":false}"#.utf8)).value
                #expect(result == nil)
                #expect(refreshes.count > before)
                for refresh in refreshes.dropFirst(before) { try await refresh.value }
            }
        }

        let remotePings = (1...12).map { Ping(at: remoteStart + .seconds($0 * 10), route: .remote, timeout: .seconds(5)) }
        #expect(pings.withLock { Array($0.dropFirst()) } == remotePings)
        let requests = http.withLock { $0.sorted() }
        #expect(requests.count == flat.transport.sent.count + events.sent.count)
        let peak = requests.map { start in requests.filter { $0 >= start && $0 < start + .seconds(10) }.count }.max()
        #expect(try #require(peak) < 30)
    }

    @Test func websocketKeepaliveDependsOnRoute() {
        #expect(WebSocketEvents.pingInterval(for: .home) == .seconds(20))
        #expect(WebSocketEvents.pongTimeout(for: .home) == .seconds(8))
        #expect(WebSocketEvents.pingInterval(for: .remote) == .seconds(10))
        #expect(WebSocketEvents.pongTimeout(for: .remote) == .seconds(5))
    }
}

/// Logical time advances only when the test moves it. Track pending sleeps so the test can advance one tick at a time.
private nonisolated final class RouteClock: Sendable {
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
