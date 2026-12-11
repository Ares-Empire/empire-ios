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

    /// Review #5/#7: "All quiet" stays hidden while the last state heard was entry or alarm, also once the link drops.
    @Test func entryOrAlarmHidesAllQuietLiveOrNot() async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .off)
        for state in [FlatAlarm.State.off, .exiting, .armed, .unknown("maintenance"), .entry, .alarm] {
            flat.events.send(.alarm(FlatAlarm(state: state)))
            try #require(await eventually { flat.store.alarm?.state == state })
            #expect(flat.store.alarmHidesAllQuiet == (state == .entry || state == .alarm))
        }
        flat.store.stop()
        #expect(flat.store.link != .live)
        #expect(flat.store.alarm?.state == .alarm)
        #expect(flat.store.alarmHidesAllQuiet)
        flat.store.apply(.alarm(FlatAlarm(state: .entry)))
        #expect(flat.store.alarmHidesAllQuiet)
        flat.store.apply(.alarm(FlatAlarm(state: .armed)))
        #expect(!flat.store.alarmHidesAllQuiet)
    }

    @Test(arguments: [AlarmArmMode.leave, .away])
    func confirmingUnwatchedContactsResendsTheSameArmChoice(mode: AlarmArmMode) async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .off)
        flat.refuseArmForOpenDoor()
        flat.store.armAlarm(mode: mode)
        try #require(await eventually { flat.store.armConfirmation != nil })
        let confirmation = try #require(flat.store.armConfirmation)
        #expect(confirmation.items == [.init(id: "contact:door_1", label: "Side door", reason: "open")])
        #expect(confirmation.message == "Some alarm contacts are unwatched")
        #expect(confirmation.mode == mode)
        #expect(flat.store.alarm?.state == .off)
        #expect(flat.posts.map { $0.url?.path() } == ["/api/alarm/arm"])

        // flatd still names the same door: only then the yes goes, as one more arm with accept_unwatched.
        let transport = flat.transport
        flat.refuseArmForOpenDoor {
            transport.answer("POST /api/alarm/arm", body: ["state": mode == .away ? "armed" : "exiting"])
        }
        flat.store.armAnyway(confirmation)
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.store.armConfirmation == nil)
        #expect(flat.store.alarm?.state == (mode == .away ? .armed : .exiting))
        var first: [String: Any] = ["accept_unwatched": false]
        if mode == .away { first["mode"] = "away" }
        var accepted = first
        accepted["accept_unwatched"] = true
        #expect(flat.armBodies == [first as NSDictionary, first as NSDictionary, accepted as NSDictionary])
    }

    @Test(arguments: [AlarmAction.turnOn, .turnOnAway, .stayHome, .switchToAway, .cancel, .turnOff, .acknowledge])
    func onlyTheTappedCardActionSpinsAndSendsItsCommand(action: AlarmAction) async throws {
        let scenario: (FlatAlarm, HomeRoute, String, [String: Any]) = switch action {
        case .turnOn: (.init(state: .off), .home, "arm", ["accept_unwatched": false])
        case .turnOnAway: (.init(state: .off), .remote, "arm", ["mode": "away", "accept_unwatched": false])
        case .stayHome: (.init(state: .exiting), .home, "arm", ["mode": "home", "accept_unwatched": false])
        case .switchToAway: (.init(state: .armed, mode: .home, armedBy: .exitTimeout), .home, "arm",
                            ["mode": "away", "accept_unwatched": false])
        case .cancel: (.init(state: .exiting), .home, "disarm", ["from": "exiting"])
        case .turnOff: (.init(state: .armed, mode: .home, armedBy: .exitTimeout), .home, "disarm", [:])
        case .acknowledge: (.init(state: .alarm), .home, "disarm", [:])
        }
        let (alarm, route, command, expectedBody) = scenario
        let flat = try AlarmStoreFixture(route: route)
        let reply = AsyncStep()
        let prompt = AsyncStep()
        defer {
            reply.release()
            prompt.release()
            flat.store.retire()
        }
        try await flat.start(with: alarm)
        let owner = OwnerCheckStub(flat.store, result: .confirmed, prompt: prompt)
        let path = "/api/alarm/\(command)"
        flat.transport.answer("POST \(path)", body: ["state": "off"]) { await reply.wait() }
        try #require(flat.store.canPerformAlarmAction(action))
        #expect(flat.store.spinningAlarmAction == nil)

        flat.store.performAlarmAction(action)
        let needsOwner = action == .turnOff || action == .acknowledge
        if needsOwner {
            try #require(await eventually { prompt.entered })
            #expect(flat.store.spinningAlarmAction == action)
            #expect(flat.posts.isEmpty)
            prompt.release()
        }
        try #require(await eventually { reply.entered })
        #expect(flat.store.spinningAlarmAction == action)
        #expect(flat.store.alarmActions.filter { flat.store.canPerformAlarmAction($0) }.isEmpty)
        #expect(owner.reasons.count == (needsOwner ? 1 : 0))
        #expect(flat.posts.map { $0.url?.path() } == [path])
        let data = try #require(flat.posts.first?.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        // The entire payload must match, including the absence of the old `now` flag.
        #expect(body.isEqual(to: expectedBody))

        reply.release()
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.store.spinningAlarmAction == nil)
    }

    @Test(arguments: [HomeRoute.home, .remote])
    func stayingHomeAndSwitchingToAwayNeverAskForAuthentication(route: HomeRoute) async throws {
        let flat = try AlarmStoreFixture(route: route)
        defer { flat.store.retire() }
        try await flat.start(with: .exiting)
        let owner = OwnerCheckStub(flat.store, result: .cancelled)
        flat.transport.answer("POST /api/alarm/arm", body: ["state": "armed", "mode": "home"])
        flat.store.armAlarm(mode: .home)
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.store.alarm?.mode == .home)
        #expect(flat.armBodies == [["mode": "home", "accept_unwatched": false]])

        flat.refuseArmForOpenDoor()
        flat.store.armAlarm(mode: .away)
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        let confirmation = try #require(flat.store.armConfirmation)
        #expect(confirmation.mode == .away)
        #expect(flat.store.alarm?.mode == .home)
        let transport = flat.transport
        flat.refuseArmForOpenDoor {
            transport.answer("POST /api/alarm/arm", body: ["state": "armed", "mode": "away"])
        }
        flat.store.armAnyway(confirmation)
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.store.alarm?.mode == .away)
        #expect(flat.armBodies == [
            ["mode": "home", "accept_unwatched": false],
            ["mode": "away", "accept_unwatched": false],
            ["mode": "away", "accept_unwatched": false],
            ["mode": "away", "accept_unwatched": true]
        ])
        #expect(owner.reasons.isEmpty)
    }

}

@MainActor
struct AlarmDisarmTests {
    @Test(arguments: [OwnerCheck.cancelled, .unavailable, .notNow])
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
            let offer: String? = switch result {
            case .unavailable: "Set a passcode on your iPhone to turn the alarm off here."
            // Review #14: Face ID not available or not interactive is not about a passcode.
            case .notNow: "Face ID and the passcode aren't available right now. Try again."
            default: nil
            }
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

    /// Review #4: the link dropped while Face ID was up. The disarm waits for nothing and goes nowhere, not even home:
    /// the alarm may have changed unseen.
    @Test func aLinkThatDroppedDuringAuthenticationSendsNoDisarm() async throws {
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
            prompt.release()

            try #require(await eventually { !flat.store.isWorkingOnAlarm })
            #expect(owner.reasons == ["Switch the alarm off"])
            #expect(flat.posts.isEmpty)
            #expect(flat.store.offer?.message == "No connection to the flat service, so nothing was sent.")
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

    enum Change: CaseIterable { case sameStateAnew, otherState, switchedOff }

    /// Review #4: after Face ID or the passcode the disarm goes only for the alarm the person was asked about.
    @Test(arguments: Change.allCases)
    func aDisarmConfirmedForAnAlarmThatChangedMeanwhileSendsNothing(change: Change) async throws {
        try await AppLanguage.$scoped.withValue(.english) {
            let flat = try AlarmStoreFixture()
            let prompt = AsyncStep()
            defer {
                prompt.release()
                flat.store.retire()
            }
            try await flat.start(with: .off)
            let armedAt = Date(timeIntervalSince1970: 1_767_225_600)
            flat.events.send(.alarm(FlatAlarm(state: .armed, since: armedAt)))
            try #require(await eventually { flat.store.alarm?.since == armedAt })
            let owner = OwnerCheckStub(flat.store, result: .confirmed, prompt: prompt)
            flat.transport.answer("POST /api/alarm/disarm", body: ["state": "off"])

            flat.store.disarmAlarm()
            try #require(await eventually { prompt.entered })
            let later = armedAt.addingTimeInterval(30)
            let newer = switch change {
            case .sameStateAnew: FlatAlarm(state: .armed, since: later)     // disarmed and armed again elsewhere
            case .otherState: FlatAlarm(state: .entry, since: later)
            case .switchedOff: FlatAlarm(state: .off, since: later)
            }
            flat.events.send(.alarm(newer))
            try #require(await eventually { flat.store.alarm == newer })
            prompt.release()

            try #require(await eventually { !flat.store.isWorkingOnAlarm })
            #expect(owner.reasons == ["Switch the alarm off"])
            #expect(flat.posts.isEmpty)
            #expect(flat.store.alarm == newer)
            #expect(flat.store.offer?.message == "The alarm changed meanwhile, so nothing was sent.")
        }
    }

    /// Cancel while arming is limited to arming; when it lost the race flatd's 409 brings the alarm as it is now.
    @Test func aCancelThatCameTooLateShowsFlatdsAlarmAndSwitchesNothingOff() async throws {
        try await AppLanguage.$scoped.withValue(.english) {
            let flat = try AlarmStoreFixture()
            defer { flat.store.retire() }
            try await flat.start(with: .exiting)
            let owner = OwnerCheckStub(flat.store, result: .confirmed)
            flat.transport.answer("POST /api/alarm/disarm", status: 409, body: [
                "error": "The alarm is no longer arming",
                "alarm": ["state": "armed", "since": "2026-01-01T00:00:15Z"]
            ])

            flat.store.disarmAlarm()
            try #require(await eventually { !flat.store.isWorkingOnAlarm })
            #expect(owner.reasons.isEmpty)
            let body = try JSONDecoder().decode([String: String].self, from: #require(flat.posts.first?.httpBody))
            #expect(body == ["from": "exiting"])
            #expect(flat.store.alarm?.state == .armed)
            #expect(flat.store.alarm?.since == Date(timeIntervalSince1970: 1_767_225_615))
            #expect(flat.store.offer?.message == "Arming had already ended, so nothing was cancelled.")
        }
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

/// Review #1, #3, #12 and the late-409 defect: "Arm anyway?" holds only for what the person was shown, while nothing
/// newer of the alarm came, and for a minute at most; its yes goes only while flatd still names what it named.
@MainActor
struct AlarmArmAnywayTests {
    @Test func armAnywayAsksAgainWhenSomethingNewIsUnwatched() async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .off)
        flat.refuseArmForOpenDoor()
        flat.store.armAlarm()
        try #require(await eventually { flat.store.armConfirmation != nil })
        let asked = try #require(flat.store.armConfirmation)

        // Meanwhile the front door's sensor went offline: flatd names it too.
        let front = ["device": "contact:door_2", "label": "Front door", "why": "offline"]
        flat.refuseArmForOpenDoor(also: [front])
        flat.store.armAnyway(asked)
        try #require(await eventually { flat.store.armConfirmation != nil })
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.store.armConfirmation?.items == [.init(id: "contact:door_1", label: "Side door", reason: "open"),
                                                      .init(id: "contact:door_2", label: "Front door", reason: "offline")])
        #expect(flat.armBodies == [["accept_unwatched": false], ["accept_unwatched": false]])
        #expect(flat.store.alarm?.state == .off)
    }

    @Test func aHomeModeConfirmationDoesNotCarryOverToAChangedAlarm() async throws {
        let flat = try AlarmStoreFixture()
        let reply = AsyncStep()
        defer {
            reply.release()
            flat.store.retire()
        }
        try await flat.start(with: .armed, mode: .home)
        flat.refuseArmForOpenDoor()
        flat.store.armAlarm(mode: .away)
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        let asked = try #require(flat.store.armConfirmation)

        flat.refuseArmForOpenDoor { await reply.wait() }
        flat.store.armAnyway(asked)
        try #require(await eventually { reply.entered })
        flat.events.send(.alarm(FlatAlarm(state: .off)))
        try #require(await eventually { flat.store.alarm?.state == .off })
        reply.release()
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.armBodies == [
            ["mode": "away", "accept_unwatched": false],
            ["mode": "away", "accept_unwatched": false]
        ])
        #expect(flat.store.armConfirmation == nil)
    }

    @Test func armAnywayWhenNothingIsUnwatchedAnyMoreArmsWithoutAccepting() async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .off)
        flat.refuseArmForOpenDoor()
        flat.store.armAlarm()
        try #require(await eventually { flat.store.armConfirmation != nil })
        let asked = try #require(flat.store.armConfirmation)

        flat.transport.answer("POST /api/alarm/arm", body: ["state": "exiting"])
        flat.store.armAnyway(asked)
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.store.alarm?.state == .exiting)
        #expect(flat.store.armConfirmation == nil)
        #expect(flat.armBodies == [["accept_unwatched": false], ["accept_unwatched": false]])
    }

    enum Newer: CaseIterable { case alarmEvent, snapshot, droppedLink }

    @Test(arguments: Newer.allCases)
    func theQuestionClosesOnNewerNewsAndItsYesSendsNothing(newer: Newer) async throws {
        let flat = try AlarmStoreFixture()
        defer { flat.store.retire() }
        try await flat.start(with: .off)
        flat.refuseArmForOpenDoor()
        flat.store.armAlarm()
        try #require(await eventually { flat.store.armConfirmation != nil })
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        let asked = try #require(flat.store.armConfirmation)

        switch newer {
        case .alarmEvent:
            // Armed elsewhere and back to off: the state reads the same, but what is unwatched may not.
            flat.events.send(.alarm(FlatAlarm(state: .off, since: .now)))
        case .snapshot:
            flat.events.send(.snapshot(devices: [], modes: [], alarm: .present(FlatAlarm(state: .off))))
        case .droppedLink:
            flat.store.stop()
        }
        try #require(await eventually { flat.store.armConfirmation == nil })
        flat.store.armAnyway(asked)
        try await Task.sleep(for: .milliseconds(50))
        #expect(!flat.store.isWorkingOnAlarm)
        #expect(flat.armBodies == [["accept_unwatched": false]])
        #expect(flat.store.armConfirmation == nil)
    }

    @Test func theQuestionClosesByItselfAfterAMinute() async throws {
        let clock = RouteClock()
        let flat = try AlarmStoreFixture(loopClock: clock.clock)
        defer { flat.store.retire() }
        try await flat.start(with: .off)
        flat.refuseArmForOpenDoor()
        flat.store.armAlarm()
        try #require(await eventually { flat.store.armConfirmation != nil })
        let asked = try #require(flat.store.armConfirmation)
        try #require(await eventually { clock.sleepers(after: .seconds(60)) == 1 })

        clock.advance(by: .seconds(59))
        try await Task.sleep(for: .milliseconds(50))
        #expect(flat.store.armConfirmation == asked)
        clock.advance(by: .seconds(1))
        try #require(await eventually { flat.store.armConfirmation == nil })
        flat.store.armAnyway(asked)
        try await Task.sleep(for: .milliseconds(50))
        #expect(flat.armBodies == [["accept_unwatched": false]])
    }

    @Test func aRefusalHeardWhileNotLiveAsksNothing() async throws {
        let flat = try AlarmStoreFixture()
        let reply = AsyncStep()
        defer {
            reply.release()
            flat.store.retire()
        }
        try await flat.start(with: .off)
        flat.refuseArmForOpenDoor { await reply.wait() }
        flat.store.armAlarm()
        try #require(await eventually { reply.entered })
        flat.store.stop()
        reply.release()
        try #require(await eventually { !flat.store.isWorkingOnAlarm })
        #expect(flat.store.armConfirmation == nil)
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

    init(route: HomeRoute = .home, loopClock: Deadline.Clock = .continuous, pin: FlatdPin = Flat.pin,
         turnOffSigner: (any AlarmTurnOffKey)? = nil) throws {
        self.route = route
        let connection = Flat.connection(linked: false)
        var pairing = FlatdPairing(baseURL: Flat.base, token: Flat.key, pin: pin,
                                   id: turnOffSigner == nil ? Flat.id : UUID())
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
                          marker: RemoteMarker(read: { true }), loopClock: loopClock,
                          turnOffSigner: turnOffSigner, reloadControl: { _ in })
    }

    func start(with state: FlatAlarm.State, mode: FlatAlarm.Mode? = nil) async throws {
        try await start(with: FlatAlarm(state: state, mode: mode))
    }

    func start(with alarm: FlatAlarm) async throws {
        store.start()
        let host = route == .home ? home : away
        try #require(await eventually { events.sent.first?.url?.host() == host })
        events.send(.snapshot(devices: [], modes: [], alarm: .present(alarm)))
        try #require(await eventually { store.activeRoute == route && store.alarm == alarm })
    }

    func refuseArmForOpenDoor(also more: [[String: String]] = [], beforeReply: (@Sendable () async -> Void)? = nil) {
        transport.answer("POST /api/alarm/arm", status: 409, body: [
            "error": "Some alarm contacts are unwatched",
            "unwatched": [["device": "contact:door_1", "label": "Side door", "why": "open"]] + more
        ], beforeReply: beforeReply)
    }

    var posts: [URLRequest] { transport.sent.filter { $0.httpMethod == "POST" } }

    var armBodies: [NSDictionary] {
        posts.filter { $0.url?.path() == "/api/alarm/arm" }
            .compactMap { $0.httpBody.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? NSDictionary } }
    }
}
