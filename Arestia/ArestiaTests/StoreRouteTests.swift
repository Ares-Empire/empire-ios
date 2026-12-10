import Foundation
import Observation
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
             choiceClock: Deadline.Clock = .continuous,
             events: FakeEvents = FakeEvents(), connection: FlatdConnection = Flat.connection(linked: false),
             transport: FakeTransport = FakeTransport(), reloadControl: @escaping @MainActor (String) -> Void = { _ in }) throws {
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
                              homeProbeInterval: homeProbeInterval, loopClock: loopClock, choiceClock: choiceClock,
                              allowsCellularHomeOnlyPairing: gate, reloadControl: reloadControl)
            transport.answer("GET /api/scenes", body: ["scenes": []])
            transport.answer("GET /api/remote", status: 404)
        }

        func snapshot(on route: HomeRoute, stream: Int, event: FlatEvent? = nil) async throws {
            let host = route == .home ? home : away
            let opened = await eventually { events.sent.count == stream && events.sent.last?.url?.host() == host }
            #if ARESTIA_UNIT_TESTS
            if !opened, let trace = RouteChoiceTrace.current {
                let streams = events.sent.compactMap { $0.url?.host() }
                let lines = trace.lines
                Issue.record(Comment(rawValue: "Waiting for stream \(stream) on \(host). Streams: \(streams), link: \(store.link). "
                                     + lines.prefix(1).joined() + " | " + lines.suffix(3).joined(separator: " | ")
                                     + "\nRoute trace: " + lines.joined(separator: " | ")
                                     + "\nHTTP requests: " + requestSummary(transport.sent)))
            }
            #endif
            try #require(opened)
            events.send(try event ?? Flat.snapshot())
            try #require(await eventually { store.activeRoute == route })
        }
    }

    @Test func remoteOnlyStoreGoesLiveAfterSixSecondHealth() async throws {
        let clock = RouteClock()
        let flat = try Fixture(wifi: false, choiceClock: clock.clock)
        defer { flat.store.stop() }
        flat.transport.answer("GET \(flat.away)/api/health", body: ["ok": true, "version": "1.7.0-test"]) {
            clock.advance(by: .seconds(6))
        }

        flat.store.start()
        try await flat.snapshot(on: .remote, stream: 1)

        let health = flat.transport.sent.filter { $0.url?.path() == "/api/health" }
        #expect(health.map { $0.url?.host() } == [flat.away])
        #expect(health.first?.timeoutInterval == 8)
        #expect(flat.store.link == .live)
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

    @Test func alarmActionsAndAvailabilityFollowTheLiveRoute() async throws {
        let flat = try Fixture()
        let store = flat.store
        defer { store.stop() }
        let off = FlatAlarm(state: .off)
        let leaving = FlatAlarm(state: .exiting)
        let manualHome = FlatAlarm(state: .armed, mode: .home, armedBy: .manual)
        let expiredHome = FlatAlarm(state: .armed, mode: .home, armedBy: .exitTimeout)
        store.start()
        try await flat.snapshot(on: .home, stream: 1, event: .snapshot(devices: [], modes: [], alarm: .present(off)))
        #expect(store.alarmActions == [.turnOn])
        #expect(store.canPerformAlarmAction(.turnOn))

        flat.paths.yield(FlatNetworkPath(wifi: false))
        try await flat.snapshot(on: .remote, stream: 2, event: .snapshot(devices: [], modes: [], alarm: .present(off)))
        #expect(store.alarmActions == [.turnOnAway])
        #expect(store.canPerformAlarmAction(.turnOnAway))
        #expect(!store.canPerformAlarmAction(.turnOn))

        store.apply(.alarm(leaving))
        #expect(store.alarmActions == [.stayHome, .cancel])
        #expect(store.canPerformAlarmAction(.stayHome))
        #expect(!store.canPerformAlarmAction(.cancel))
        store.performAlarmAction(.cancel)

        for alarm in [manualHome, expiredHome] {
            store.apply(.alarm(alarm))
            #expect(store.alarmActions == [.switchToAway, .turnOff])
            #expect(store.canPerformAlarmAction(.switchToAway))
            #expect(!store.canPerformAlarmAction(.turnOff))
            store.performAlarmAction(.turnOff)
        }
        #expect(flat.transport.sent.allSatisfy { $0.httpMethod != "POST" })
        #expect(store.alarmOffNeedsHome)

        flat.paths.yield(FlatNetworkPath(wifi: true))
        try await flat.snapshot(on: .home, stream: 3, event: .snapshot(devices: [], modes: [], alarm: .present(expiredHome)))
        #expect(store.alarmActions == [.switchToAway, .turnOff])
        #expect(store.canPerformAlarmAction(.switchToAway))
        #expect(store.canPerformAlarmAction(.turnOff))
        #expect(!store.alarmOffNeedsHome)
        store.apply(.alarm(manualHome))
        #expect(store.alarmActions == [.turnOff])
        store.apply(.alarm(leaving))
        #expect(store.alarmActions == [.stayHome, .cancel])
        #expect(store.canPerformAlarmAction(.cancel))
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

    @Test(arguments: [false, true])
    func firstUnreachableChoiceAfterHealthyStreamEndsIsOffline(pong: Bool) async throws {
        #if ARESTIA_UNIT_TESTS
        try await RouteChoiceTrace.$current.withValue(RouteChoiceTrace()) {
            try await checkFirstUnreachableChoice(pong: pong)
        }
        #else
        try await checkFirstUnreachableChoice(pong: pong)
        #endif
    }

    private func checkFirstUnreachableChoice(pong: Bool) async throws {
        let clock = RouteClock()
        let choiceClock = RouteClock()
        let flat = try Fixture(wifi: false, loopClock: clock.clock, choiceClock: choiceClock.clock,
                               events: FakeEvents(clock: clock.clock))
        // The first choice can run before the path watcher applies the buffered update. Home is out of reach
        // on this path even if the store has not yet learned that the phone is away.
        flat.transport.answer("GET \(flat.home)/api/health", fails: true)
        let health = AsyncStep()
        defer {
            health.release()
            flat.store.stop()
        }
        flat.store.start()
        try await flat.snapshot(on: .remote, stream: 1)
        if pong { flat.events.pong() } else { clock.advance(by: .seconds(10)) }

        flat.transport.answer("GET \(flat.away)/api/health", fails: true) { await health.wait() }
        flat.events.end(FlatdError.unreachable)
        try #require(await eventually { health.entered })
        #expect(flat.store.isReconnecting)
        #expect(flat.store.liveBase == nil)
        // If a choice had to start on an unknown path, finish its 300 ms discovery delay before the reply.
        choiceClock.advance(by: .milliseconds(300))
        health.release()
        try #require(await eventually { flat.store.link == .offline })
        #expect(flat.transport.requests(to: flat.away).filter { $0.url?.path() == "/api/health" }.count == 2)
        #expect(flat.store.hasSnapshot)
    }

    @Test(arguments: [false, true])
    func replacementEndingBeforeSnapshotWaitsBeforeChoosingAgain(timedOut: Bool) async throws {
        let clock = RouteClock()
        let events = FakeEvents(snapshotClock: timedOut ? clock.clock : nil, clock: clock.clock)
        let flat = try Fixture(wifi: false, loopClock: clock.clock, events: events)
        defer { flat.store.stop() }
        flat.store.start()
        try await flat.snapshot(on: .remote, stream: 1)
        clock.advance(by: .seconds(10))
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
        try #require(await eventually { clock.sleepers(after: .seconds(1)) == 1 })
        #expect(flat.store.isReconnecting)
        #expect(flat.transport.requests(to: flat.away).filter { $0.url?.path() == "/api/health" }.count == 2)
        clock.advance(by: .seconds(1))
        try #require(await eventually { flat.store.link == .offline })
        #expect(flat.store.hasSnapshot)
        #expect(flat.transport.requests(to: flat.away).filter { $0.url?.path() == "/api/health" }.count == 3)
        // The early end and the failed choice both count toward the next pause.
        #expect(await eventually { clock.sleepers(after: .seconds(2)) == 1 })
    }

    @Test func repeatedEarlyClosesBoundChoicesInTheFirstMinute() async throws {
        let clock = RouteClock()
        let flat = try Fixture(wifi: false, loopClock: clock.clock)
        defer { flat.store.stop() }
        flat.store.start()

        try #require(await eventually { flat.events.sent.count == 1 })
        flat.events.end()
        // Health and scenes stay healthy. Every socket closes before its first snapshot.
        for (index, seconds) in [2, 4, 8, 15, 30, 30].enumerated() {
            let attempts = index + 2
            try #require(await eventually { flat.events.sent.count == attempts })
            flat.events.end()
            let pause = Duration.seconds(seconds)
            try #require(await eventually { clock.sleepers(after: pause) == 1 })
            #expect(flat.events.sent.count == attempts)
            clock.advance(by: index == 5 ? .seconds(1) : pause)
        }
        #expect(!flat.store.hasSnapshot)
        #expect(flat.events.sent.count == 7)
        let paths = flat.transport.requests(to: flat.away).compactMap { $0.url?.path() }
        let requests = Comment(rawValue: "Away request paths: \(paths)")
        #expect(paths.filter { $0 == "/api/health" }.count == 7, requests)
        #expect(paths.filter { $0 == "/api/scenes" }.count == 7, requests)
    }

    @Test func repeatedClosesJustAfterSnapshotBackOffInTheFirstMinute() async throws {
        let clock = RouteClock()
        let flat = try Fixture(wifi: false, loopClock: clock.clock, events: FakeEvents(clock: clock.clock))
        defer { flat.store.stop() }
        flat.store.start()

        for (index, seconds) in [1, 2, 4, 8, 15, 30].enumerated() {
            let attempts = index + 1
            try #require(await eventually { flat.events.sent.count == attempts })
            flat.events.send(try Flat.snapshot())
            flat.events.end()
            let pause = Duration.seconds(seconds)
            try #require(await eventually { clock.sleepers(after: pause) == 1 })
            #expect(flat.store.hasSnapshot)
            #expect(flat.events.sent.count == attempts)
            clock.advance(by: index == 5 ? .seconds(29) : pause)
        }
        #expect(flat.events.sent.count == 6)
        let paths = flat.transport.requests(to: flat.away).compactMap { $0.url?.path() }
        #expect(paths.filter { $0 == "/api/health" }.count == 6)
        #expect(paths.filter { $0 == "/api/scenes" }.count == 6)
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

    @Test func slowHomeProbeKeepsSixtySecondGrid() async throws {
        let clock = RouteClock()
        let flat = try Fixture(loopClock: clock.clock)
        let first = AsyncStep()
        let second = AsyncStep()
        defer {
            first.release()
            second.release()
            flat.store.stop()
        }
        let health = "GET \(flat.home)/api/health"
        flat.transport.answer(health, fails: true)
        flat.store.start()
        try await flat.snapshot(on: .remote, stream: 1)
        let start = clock.now
        let probes = OSAllocatedUnfairLock<[ContinuousClock.Instant]>(initialState: [])
        let home = flat.home
        flat.transport.afterResume = { request in
            if request.url?.host() == home && request.url?.path() == "/api/health" {
                probes.withLock { $0.append(clock.now) }
            }
        }
        flat.transport.answer(health, fails: true) { await first.wait() }
        try #require(await eventually { clock.sleepers(after: .seconds(60)) == 1 })
        clock.advance(by: .seconds(60))
        try #require(await eventually { first.entered && probes.withLock { $0.count } == 1 })
        clock.advance(by: .seconds(7))
        flat.transport.answer(health, fails: true) { await second.wait() }
        first.release()
        try #require(await eventually { clock.sleepers(after: .seconds(53)) == 1 })
        clock.advance(by: .seconds(53))
        try #require(await eventually { second.entered && probes.withLock { $0.count } == 2 })
        #expect(probes.withLock { $0 } == [start + .seconds(60), start + .seconds(120)])
    }

    @Test func homeSnapshotWithNullsClearsReadyStatus() async throws {
        let flat = try Fixture()
        defer { flat.store.stop() }
        let updated = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            #expect(flat.store.settingsConnection().awayAccess == .ready)
        } onChange: {
            updated.withLock { $0 = true }
        }
        flat.transport.answer("GET /api/remote", body: ["url": NSNull(), "spki_sha256": NSNull()])
        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1)
        try #require(await eventually { updated.withLock { $0 } })
        let keys = try #require(flat.store.connection.keychain as? MemoryKeys)
        keys.failsToRead = true
        defer { keys.failsToRead = false }
        #expect(flat.store.settingsConnection().awayAccess == .notSetUp)
    }

    @Test(arguments: [false, true])
    func settingsPreservesEnrollmentWhenPairingIsUnreadable(enrolled: Bool) throws {
        let flat = try Fixture(enrolled: enrolled)
        let (session, _, _, _) = Flat.session(connection: flat.store.connection)
        defer { session.end() }
        let store = try #require(session.store)
        let keys = try #require(session.connection.keychain as? MemoryKeys)
        keys.failsToRead = true
        let first = store.settingsConnection().awayAccess
        #expect(first == (enrolled ? .ready : .notSetUp))
        #expect(FlatWords.awayAccess(first, language: .english) == (enrolled ? "Ready" : "Not set up\nConnect once at home"))
        #expect(FlatWords.awayAccess(first, language: .german) == (enrolled ? "Bereit" : "Nicht eingerichtet\nEinmal zu Hause verbinden"))

        keys.failsToRead = false
        let known = store.settingsConnection().awayAccess
        #expect(known == (enrolled ? .ready : .notSetUp))
        keys.failsToRead = true
        #expect(store.settingsConnection().awayAccess == known)
    }

    @Test func settingsLearnsEnrollmentBeforeAnUnreadableReadOnRemote() async throws {
        let flat = try Fixture(enrolled: false)
        defer { flat.store.stop() }
        #expect(flat.store.settingsConnection().awayAccess == .notSetUp)
        let pin = String(repeating: "cd", count: 32)
        flat.transport.answer("GET /api/remote", body: ["url": "https://\(flat.away):8443", "spki_sha256": pin])
        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1)
        try #require(await eventually { flat.store.connection.pairing?.remote != nil })

        flat.paths.yield(FlatNetworkPath(wifi: false))
        try await flat.snapshot(on: .remote, stream: 2)
        let keys = try #require(flat.store.connection.keychain as? MemoryKeys)
        keys.failsToRead = true
        let state = flat.store.settingsConnection()
        keys.failsToRead = false
        #expect(state.pairing == nil)
        #expect(state.awayAccess == .ready)
        #expect(FlatWords.awayAccess(state.awayAccess, language: .english) == "Ready")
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
                                                     rediscover: { [] }, path: { .remoteOnly },
                                                     marker: RemoteMarker(read: { true })))
        let blinds = (1...5).map { Flat.rollo($0) }
        let snapshot = FlatEvent.snapshot(devices: try Flat.devices([Flat.fan(1)] + blinds),
                                          modes: [try Flat.decode(FlatMode.self, Flat.cooking)])
        transport.answer("GET /api/modes", body: ["modes": [Flat.cooking]])
        transport.answer("GET /api/devices", body: ["devices": [Flat.fan(1)] + blinds])
        var refreshes: [Task<Void, Error>] = []
        var reloads: [(kind: String, at: ContinuousClock.Instant)] = []
        let flat = try Fixture(loopClock: clock.clock, events: events, connection: connection, transport: transport) { kind in
            reloads.append((kind, clock.now))
            // Model iOS servicing each reload with one Cooking, one Fans and five configured Blind controls.
            refreshes.append(Task {
                switch kind {
                case ArestiaControlKind.cooking:
                    _ = try await controls.cookingState()
                case ArestiaControlKind.fans:
                    _ = try await controls.fansRunning()
                case ArestiaControlKind.rollo:
                    for number in 1...5 {
                        let saved = SavedDevice.id(for: "rollo:blind_\(number)", of: Flat.id)
                        guard case .blind = try await controls.rolloControl(saved) else {
                            Issue.record("Expected the configured blind's state")
                            return
                        }
                    }
                default:
                    Issue.record("Unexpected control kind: \(kind)")
                }
            })
        }
        defer { flat.store.stop() }
        transport.afterResume = { _ in http.withLock { $0.append(clock.now) } }
        // The stream upgrade is HTTP. Subsequent WebSocket pings are recorded on their own.
        events.afterResume = { http.withLock { $0.append(clock.now) } }

        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1, event: snapshot)
        try #require(await eventually { flat.transport.sent.contains { $0.url?.path() == "/api/remote" } })
        let fan = "fan:fan_1"
        let command = "POST /api/devices/\(fan)"
        flat.transport.answer(command, body: Flat.fan(1, on: true))
        flat.store.setFan(fan, on: true, minutes: 10)
        try #require(await eventually { !flat.store.isWorking("power:" + fan) })
        #expect(flat.store.device(fan)?.state.on == true)
        #expect(reloads.map(\.kind) == [ArestiaControlKind.rollo, ArestiaControlKind.fans])
        for refresh in refreshes { try await refresh.value }

        let homeStart = clock.now
        try #require(await eventually { clock.sleepers(after: .seconds(20)) == 1 })
        clock.advance(by: .seconds(20))
        try #require(await eventually { pings.withLock { $0.count } == 1 })
        #expect(pings.withLock { $0 } == [Ping(at: homeStart + .seconds(20), route: .home, timeout: .seconds(8))])

        let homeHealth = "GET \(flat.home)/api/health"
        flat.transport.answer(homeHealth, fails: true)
        flat.events.end()
        try await flat.snapshot(on: .remote, stream: 2, event: snapshot)
        for refresh in refreshes { try await refresh.value }

        let remoteStart = clock.now
        let homeProbeCount = { flat.transport.requests(to: flat.home).filter { $0.url?.path() == "/api/health" }.count }
        try #require(await eventually { clock.sleepers(after: .seconds(60)) == 1 })

        for tick in 1...12 {
            // At 50 and 110 seconds the next ping and the next home probe share a deadline.
            let due = tick.isMultiple(of: 6) ? 2 : 1
            let untilTick = clock.now.duration(to: remoteStart + .seconds(tick * 10))
            try #require(await eventually { clock.sleepers(after: untilTick) == due })
            let probesBefore = homeProbeCount()
            clock.advance(by: untilTick)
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

                let burstStart = clock.now
                let before = refreshes.count
                let writesBefore = flat.transport.sent.filter { $0.httpMethod == "POST" }.count
                for (index, on) in [true, false, true].enumerated() {
                    if index > 0 { clock.advance(by: .seconds(1)) }
                    #expect(flat.store.device(fan)?.state.on == !on)
                    flat.transport.answer(command, body: Flat.fan(1, on: on))
                    flat.transport.answer("GET /api/devices", body: ["devices": [Flat.fan(1, on: on)] + blinds])
                    if index == 1 {
                        let result = await flat.store.pageRequest(fan, body: Data(#"{"on":false}"#.utf8)).value
                        #expect(result == nil)
                    } else {
                        flat.store.setFan(fan, on: on)
                        try #require(await eventually { !flat.store.isWorking("power:" + fan) })
                    }
                    #expect(flat.store.device(fan)?.state.on == on)
                    try #require(refreshes.count == before + 1)
                    try await refreshes[before].value
                }
                let burstWrites = flat.transport.sent.filter { $0.httpMethod == "POST" }.dropFirst(writesBefore)
                #expect(burstWrites.compactMap { $0.url?.host() } == [flat.away, flat.away, flat.away])
                try #require(await eventually { clock.sleepers(after: .seconds(3)) == 1 })
                clock.advance(by: .seconds(3))
                try #require(await eventually { refreshes.count == before + 2 })
                try await refreshes[before + 1].value
                let burst = reloads.dropFirst(before)
                #expect(burst.map(\.kind) == [ArestiaControlKind.fans, ArestiaControlKind.fans])
                #expect(burst.map(\.at) == [burstStart, burstStart + .seconds(5)])
            }
        }

        let remotePings = (1...12).map { Ping(at: remoteStart + .seconds($0 * 10), route: .remote, timeout: .seconds(5)) }
        #expect(pings.withLock { Array($0.dropFirst()) } == remotePings)
        for kind in ArestiaControlKind.all {
            let times = reloads.filter { $0.kind == kind }.map(\.at)
            for (first, second) in zip(times, times.dropFirst()) {
                #expect(first.duration(to: second) >= .seconds(5))
            }
        }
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

    @Test(arguments: [false, true])
    func websocketKeepaliveStaysOnGridAfterLatePong(remote: Bool) async throws {
        let route: HomeRoute = remote ? .remote : .home
        let clock = RouteClock()
        let start = clock.now
        let interval = Duration.seconds(remote ? 10 : 20)
        let late = Duration.seconds(4)
        let sent = OSAllocatedUnfairLock<[ContinuousClock.Instant]>(initialState: [])
        let pinger = Task {
            await WebSocketEvents.keepAlive(route: route, clock: clock.clock) { timeout in
                #expect(timeout == .seconds(remote ? 5 : 8))
                sent.withLock { $0.append(clock.now) }
                try? await clock.clock.sleepUntil(clock.now + late)
                return true
            }
        }
        defer { pinger.cancel() }
        try #require(await eventually { clock.sleepers(after: interval) == 1 })
        clock.advance(by: interval)
        try #require(await eventually { clock.sleepers(after: late) == 1 })
        clock.advance(by: late)
        try #require(await eventually { clock.sleepers(after: interval - late) == 1 })
        clock.advance(by: interval - late)
        try #require(await eventually { sent.withLock { $0.count } == 2 })
        #expect(sent.withLock { $0 } == [start + interval, start + interval + interval])
    }
}
