import Foundation
import Testing
@testable import Arestia

@MainActor
struct StoreRouteTests {
    private struct Fixture {
        let store: FlatStore
        let transport = FakeTransport()
        let events = FakeEvents()
        let paths: AsyncStream<FlatNetworkPath>.Continuation
        let home: String
        let away = "listener.home.example.net"

        init(wifi: Bool = true, homeProbeInterval: Duration = .seconds(60)) throws {
            let connection = Flat.connection(linked: false)
            var pairing = Flat.pairing()
            home = try #require(pairing.baseURL.host())
            let pin = String(repeating: "cd", count: 32)
            let listener = RemoteListener.parse(url: "https://\(away):8443", pin: pin, homePin: pairing.pin)
            pairing.remote = try #require(listener)
            try connection.save(pairing)
            let (updates, continuation) = AsyncStream<FlatNetworkPath>.makeStream()
            paths = continuation
            paths.yield(FlatNetworkPath(wifi: wifi))
            store = FlatStore(pairing: pairing, connection: connection, transport: transport, eventSource: events,
                              rediscover: { [] }, paths: { updates }, marker: RemoteMarker(read: { true }),
                              homeProbeInterval: homeProbeInterval, reloadControls: {})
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
        #expect(flat.store.settingsPairing?.remote != nil)
        flat.transport.answer("GET /api/remote", body: ["url": NSNull(), "spki_sha256": NSNull()])
        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1)
        #expect(await eventually { flat.store.settingsPairing?.remote == nil })
    }

    @Test func normalSessionStaysUnderThirtyRequestsInAnyTenSeconds() async throws {
        let flat = try Fixture()
        defer { flat.store.stop() }
        flat.store.start()
        try await flat.snapshot(on: .home, stream: 1)
        try #require(await eventually { flat.transport.sent.contains { $0.url?.path() == "/api/remote" } })

        let command = "POST /api/devices/fan:fan_1"
        flat.transport.answer(command, body: Flat.fan(1, on: true))
        flat.store.setFan("fan:fan_1", on: true, minutes: 10)
        try #require(await eventually { !flat.store.isWorking("power:fan:fan_1") })
        #expect(flat.store.device("fan:fan_1")?.state.on == true)

        flat.paths.yield(FlatNetworkPath(wifi: false))
        try await flat.snapshot(on: .remote, stream: 2)
        flat.transport.answer("GET /viewer", status: 304)
        let page = try await flat.store.pageClient()
        #expect(try await page.viewerPage(ifNoneMatch: "cached") == .unchanged)
        flat.transport.answer(command, body: Flat.fan(1))
        let result = await flat.store.pageRequest("fan:fan_1", body: Data(#"{"on":false}"#.utf8)).value
        #expect(result == nil)

        flat.paths.yield(FlatNetworkPath(wifi: true))
        try await flat.snapshot(on: .home, stream: 3)
        try #require(await eventually { flat.transport.sent.filter { $0.url?.path() == "/api/remote" }.count == 2 })
        // Counting the whole session, including every upgrade, also bounds every ten-second window.
        #expect(flat.transport.sent.count + flat.events.sent.count < 30)
    }

    @Test func websocketKeepaliveDependsOnRoute() {
        #expect(WebSocketEvents.pingInterval(for: .home) == .seconds(20))
        #expect(WebSocketEvents.pongTimeout(for: .home) == .seconds(8))
        #expect(WebSocketEvents.pingInterval(for: .remote) == .seconds(10))
        #expect(WebSocketEvents.pongTimeout(for: .remote) == .seconds(5))
    }
}
