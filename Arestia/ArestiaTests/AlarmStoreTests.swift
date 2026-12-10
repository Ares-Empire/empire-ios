import Foundation
import Testing
@testable import Arestia

@MainActor
struct AlarmStoreTests {
    @Test func aSnapshotShowsTheAlarmAndAnAbsentAlarmDismissesTheConfirmation() async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .off)
        #expect(flat.store.alarm?.state == .off)

        flat.refuseArmForOpenDoor()
        flat.store.armAlarm()
        try #require(await eventually { flat.store.armConfirmation != nil })

        flat.events.send(.snapshot(devices: [], modes: []))
        try #require(await eventually { flat.store.alarm == nil })
        #expect(flat.store.armConfirmation == nil)
    }

    @Test func alarmEventsUpdateTheCardAndReachListeners() async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .armed)
        var heard: [FlatEvent] = []
        let token = try #require(flat.store.listen { heard.append($0) })
        defer { flat.store.unlisten(token) }

        let alarm = FlatAlarm(state: .entry, cause: .init(id: "contact:door_1"))
        flat.events.send(.alarm(alarm))
        try #require(await eventually { flat.store.alarm == alarm })
        #expect(heard == [.alarm(alarm)])
    }

    @Test(arguments: [false, true])
    func aLateCommandAnswerDoesNotReplaceANewerAlarmEvent(disarming: Bool) async throws {
        let flat = try AlarmStoreFixture()
        let reply = AsyncStep()
        defer {
            reply.release()
            flat.store.retire()
        }
        try await flat.start(with: disarming ? .armed : .off)
        flat.store.confirmOwner = { _ in .confirmed }
        let action = disarming ? "disarm" : "arm"
        flat.transport.answer("POST /api/alarm/\(action)", body: ["state": disarming ? "off" : "exiting"]) {
            await reply.wait()
        }
        if disarming { flat.store.disarmAlarm() } else { flat.store.armAlarm() }
        try #require(await eventually { reply.entered })

        var heard: [FlatEvent] = []
        let token = try #require(flat.store.listen { heard.append($0) })
        defer { flat.store.unlisten(token) }
        let newer = FlatAlarm(state: .alarm, cause: .init(id: "contact:door_1"))
        flat.events.send(.alarm(newer))
        try #require(await eventually { flat.store.alarm == newer })
        reply.release()

        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.store.alarm == newer)
        #expect(heard == [.alarm(newer)])
        #expect(flat.store.offer == nil)
    }

    @Test func onlyLiveEntryAndAlarmAreUrgent() async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .off)
        for state in [FlatAlarm.State.off, .exiting, .armed, .unknown("maintenance"), .entry, .alarm] {
            flat.events.send(.alarm(FlatAlarm(state: state)))
            try #require(await eventually { flat.store.alarm?.state == state })
            #expect(flat.store.alarmIsUrgent == (state == .entry || state == .alarm))
        }
        flat.store.stop()
        #expect(flat.store.alarm?.state == .alarm)
        #expect(!flat.store.alarmIsUrgent)
        flat.store.apply(.alarm(FlatAlarm(state: .entry)))
        #expect(!flat.store.alarmIsUrgent)
    }

    @Test(arguments: [false, true])
    func confirmingUnwatchedContactsResendsTheSameArmChoice(now: Bool) async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .off)
        flat.refuseArmForOpenDoor()
        flat.store.armAlarm(now: now)
        try #require(await eventually { flat.store.armConfirmation != nil })
        let confirmation = try #require(flat.store.armConfirmation)
        #expect(confirmation.items == [.init(id: "contact:door_1", label: "Side door", reason: "open")])
        #expect(confirmation.message == "Some alarm contacts are unwatched")
        #expect(confirmation.now == now)
        #expect(flat.store.alarm?.state == .off)
        #expect(flat.posts.map { $0.url?.path() } == ["/api/alarm/arm"])

        flat.transport.answer("POST /api/alarm/arm", body: ["state": now ? "armed" : "exiting"])
        flat.store.armAlarm(now: confirmation.now, acceptUnwatched: true)
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.store.armConfirmation == nil)
        #expect(flat.store.alarm?.state == (now ? .armed : .exiting))
        #expect(flat.posts.map { $0.url?.path() } == ["/api/alarm/arm", "/api/alarm/arm"])
        let bodies = try flat.posts.map {
            try JSONDecoder().decode([String: Bool].self, from: #require($0.httpBody))
        }
        #expect(bodies == [["now": now, "accept_unwatched": false], ["now": now, "accept_unwatched": true]])
    }
}

@MainActor
struct AlarmDisarmTests {
    @Test(arguments: [OwnerCheck.cancelled, .unavailable])
    func decliningOrUnavailableAuthenticationSendsNothing(result: OwnerCheck) async throws {
        try await AppLanguage.$scoped.withValue(.english) {
            let flat = try AlarmStoreFixture()
            defer { flat.store.retire() }
            try await flat.start(with: .armed)
            let owner = OwnerCheckStub(flat.store, result: result)

            flat.store.disarmAlarm()
            try #require(await eventually { !flat.store.isWorkingOnAlarm })
            #expect(owner.reasons == ["Switch the alarm off"])
            #expect(flat.posts.isEmpty)
            #expect(flat.store.alarm?.state == .armed)
            let offer = result == .unavailable ? "Set a passcode on your iPhone to turn the alarm off here." : nil
            #expect(flat.store.offer?.message == offer)
        }
    }

    @Test(arguments: [FlatAlarm.State.armed, .entry, .alarm, .unknown("maintenance")])
    func disarmWaitsForFreshAuthenticationAndIgnoresAnotherTap(state: FlatAlarm.State) async throws {
        try await AppLanguage.$scoped.withValue(.english) {
            let flat = try AlarmStoreFixture()
            let prompt = AsyncStep()
            let reply = AsyncStep()
            defer {
                prompt.release()
                reply.release()
                flat.store.retire()
            }
            try await flat.start(with: state)
            let owner = OwnerCheckStub(flat.store, result: .confirmed, prompt: prompt)
            flat.transport.answer("POST /api/alarm/disarm", body: ["state": "off"]) { await reply.wait() }

            flat.store.disarmAlarm()
            try #require(await eventually { prompt.entered })
            flat.store.disarmAlarm()
            #expect(owner.reasons == ["Switch the alarm off"])
            #expect(flat.posts.isEmpty)
            #expect(flat.store.alarm?.state == state)

            prompt.release()
            try #require(await eventually { reply.entered })
            #expect(flat.store.alarm?.state == state)
            reply.release()
            try #require(await eventually { !flat.store.isWorkingOnAlarm })
            #expect(owner.reasons == ["Switch the alarm off"])
            #expect(flat.posts.map { $0.url?.path() } == ["/api/alarm/disarm"])
            #expect(flat.store.alarm?.state == .off)
        }
    }

    @Test func cancellingArmingDoesNotAskForAuthentication() async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .exiting)
        let owner = OwnerCheckStub(flat.store, result: .cancelled)
        flat.transport.answer("POST /api/alarm/disarm", body: ["state": "off"])

        flat.store.disarmAlarm()
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(owner.reasons.isEmpty)
        #expect(flat.posts.map { $0.url?.path() } == ["/api/alarm/disarm"])
        #expect(flat.store.alarm?.state == .off)
    }

    @Test func remoteDisarmIsDisabledButRemoteArmStillReachesFlatd() async throws {
        try await AppLanguage.$scoped.withValue(.english) {
            let flat = try AlarmStoreFixture(route: .remote)
            defer { flat.store.retire() }
            try await flat.start(with: .armed)
            let owner = OwnerCheckStub(flat.store, result: .confirmed)
            #expect(flat.store.alarmOffNeedsHome)
            flat.store.disarmAlarm()
            #expect(flat.store.offer?.message == "Turning off works on the home Wi-Fi")
            #expect(!flat.store.isWorkingOnAlarm)
            #expect(flat.posts.isEmpty)

            flat.events.send(.alarm(FlatAlarm(state: .off)))
            try #require(await eventually { flat.store.alarm?.state == .off })
            flat.transport.answer("POST /api/alarm/arm", body: ["state": "exiting"])
            flat.store.armAlarm()
            try #require(await eventually { !flat.store.isWorkingOnAlarm })
            #expect(flat.store.alarm?.state == .exiting)
            #expect(owner.reasons.isEmpty)
            #expect(flat.posts.map { $0.url?.path() } == ["/api/alarm/arm"])
            #expect(flat.posts.map { $0.url?.host() } == [flat.away])
        }
    }

    @Test func aRemoteRouteChosenAfterAuthenticationSendsNoDisarm() async throws {
        try await AppLanguage.$scoped.withValue(.english) {
            let flat = try AlarmStoreFixture()
            let prompt = AsyncStep()
            defer {
                prompt.release()
                flat.store.retire()
            }
            try await flat.start(with: .armed)
            let owner = OwnerCheckStub(flat.store, result: .confirmed, prompt: prompt)

            flat.store.disarmAlarm()
            try #require(await eventually { prompt.entered })
            flat.transport.answer("GET \(flat.home)/api/health", fails: true)
            flat.events.pong()
            flat.events.end()
            // The replacement remote stream has opened but has not sent a snapshot. The command has to
            // choose a route for itself.
            try #require(await eventually { flat.events.sent.count == 2 && flat.events.sent.last?.url?.host() == flat.away })
            #expect(flat.store.activeRoute == nil)
            let probes = flat.remoteHealthChecks
            prompt.release()

            try #require(await eventually { !flat.store.isWorkingOnAlarm })
            #expect(flat.remoteHealthChecks > probes)
            #expect(owner.reasons == ["Switch the alarm off"])
            #expect(flat.posts.isEmpty)
            #expect(flat.store.offer?.message == "Turning off works on the home Wi-Fi")
        }
    }

    @Test func aForbiddenDisarmShowsFlatdsOwnSentence() async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .armed)
        flat.store.confirmOwner = { _ in .confirmed }
        let sentence = "Switching the alarm off works only on the home network"
        flat.transport.answer("POST /api/alarm/disarm", status: 403, body: ["error": sentence])

        flat.store.disarmAlarm()
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.posts.map { $0.url?.path() } == ["/api/alarm/disarm"])
        #expect(flat.store.offer?.message == sentence)
        #expect(flat.store.alarm?.state == .armed)
    }

    @Test func aStaleAlarmCannotBeDisarmed() async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .armed)
        let owner = OwnerCheckStub(flat.store, result: .confirmed)
        flat.store.stop()
        #expect(flat.store.alarm?.state == .armed)
        #expect(flat.store.link != .live)

        flat.store.disarmAlarm()
        #expect(!flat.store.isWorkingOnAlarm)
        #expect(owner.reasons.isEmpty)
        #expect(flat.posts.isEmpty)
        #expect(flat.store.offer == nil)
    }
}

@MainActor
final class OwnerCheckStub {
    private(set) var reasons: [String] = []

    init(_ store: FlatStore, result: OwnerCheck, prompt: AsyncStep? = nil) {
        store.confirmOwner = { reason in
            self.reasons.append(reason)
            await prompt?.wait()
            return result
        }
    }
}

@MainActor
struct AlarmStoreFixture {
    let store: FlatStore
    let transport = FakeTransport()
    let events = FakeEvents()
    let away = "listener.home.example.net"
    let home: String
    private let route: HomeRoute

    init(route: HomeRoute = .home) throws {
        self.route = route
        let connection = Flat.connection(linked: false)
        var pairing = Flat.pairing()
        home = try #require(pairing.baseURL.host())
        let listener = try #require(RemoteListener.parse(url: "https://\(away):8443",
                                                         pin: String(repeating: "cd", count: 32), homePin: pairing.pin))
        pairing.remote = listener
        try connection.save(pairing)
        if route == .remote { transport.answer("GET \(home)/api/health", fails: true) }
        transport.answer("GET /api/scenes", body: ["scenes": []])
        transport.answer("GET /api/remote", status: 404)
        store = FlatStore(pairing: pairing, connection: connection, transport: transport, eventSource: events,
                          rediscover: { [] }, paths: { AsyncStream { $0.yield(FlatNetworkPath(wifi: route == .home)) } },
                          marker: RemoteMarker(read: { true }), reloadControl: { _ in })
    }

    func start(with state: FlatAlarm.State) async throws {
        store.start()
        let host = route == .home ? home : away
        try #require(await eventually { events.sent.first?.url?.host() == host })
        events.send(.snapshot(devices: [], modes: [], alarm: .present(FlatAlarm(state: state))))
        try #require(await eventually { store.activeRoute == route && store.alarm?.state == state })
    }

    func refuseArmForOpenDoor(beforeReply: (@Sendable () async -> Void)? = nil) {
        transport.answer("POST /api/alarm/arm", status: 409, body: [
            "error": "Some alarm contacts are unwatched",
            "unwatched": [["device": "contact:door_1", "label": "Side door", "why": "open"]]
        ], beforeReply: beforeReply)
    }

    var posts: [URLRequest] { transport.sent.filter { $0.httpMethod == "POST" } }

    var remoteHealthChecks: Int {
        transport.requests(to: away).filter { $0.url?.path() == "/api/health" }.count
    }
}
