import Foundation
import os
import Testing
@testable import Arestia

@MainActor
struct ClimateTests {
    private static let trv = "trv:test_valve"
    private static let ht = "ht:test_probe"
    private var post: String { "POST /api/devices/" + Self.trv }
    private var patch: String { "PATCH /api/devices/" + Self.ht }

    private func device(_ id: String, kind: String = "ht", room: String? = nil,
                        state: [String: Any]) -> [String: Any] {
        ["id": id, "kind": kind, "label": "Test device", "room": room as Any? ?? NSNull(),
         "controls": kind == "trv" ? ["target_c"] : [], "state": state]
    }

    private func radiator(target: Double = 19, pending: Double? = nil, at second: Int = 10) -> [String: Any] {
        device(Self.trv, kind: "trv", state: ["online": true, "target_c": target, "current_c": 33.2,
            "valve_pct": 35, "pending_target_c": pending as Any? ?? NSNull(),
            "updated_at": "2026-03-16T08:30:\(second)Z"])
    }

    private func movable(room: String?, at second: Int = 10) -> [String: Any] {
        device(Self.ht, room: room, state: ["online": true, "room": room as Any? ?? NSNull(),
            "movable": true, "room_choices": ["kitchen", "study"], "temp_c": 18.7, "humidity_pct": 53,
            "room_since": "2026-03-16T08:30:\(second).125000Z", "room_note": "On a shelf",
            "updated_at": "2026-03-16T08:30:\(second)Z"])
    }

    @Test func climateDevicesDecodeAndHaveTheirOwnSections() throws {
        let (store, _, _, _) = Flat.store()
        defer { store.retire() }
        let devices = try Flat.devices([
            movable(room: "study"), radiator(pending: 20.3),
            device("contact:test_window", kind: "contact", state: ["online": true, "open": true,
                   "leaf": "tilted", "tilt_deg": 17.2, "illuminance_lux": 82]),
            device("plug:test_switch", kind: "plug", state: [:]),
        ])
        store.apply(.snapshot(devices: devices, modes: nil))
        let sensor = try #require(store.climateSensors.first)
        #expect(sensor.controls.isEmpty)
        #expect(sensor.state.isMovable)
        #expect(sensor.state.temperatureC == 18.7)
        #expect(sensor.state.humidityPercent == 53)
        #expect(sensor.placedRoom == "study")
        #expect(sensor.state.roomChoices == ["kitchen", "study"])
        #expect(sensor.state.roomSince == FlatdDate.parse("2026-03-16T08:30:10.125Z"))
        #expect(sensor.state.roomNote == "On a shelf")
        let trv = try #require(store.thermostats.first)
        #expect(trv.controls == ["target_c"])
        #expect(trv.state.targetC == 19)
        #expect(trv.state.pendingTargetC == 20.3)
        #expect(trv.state.radiatorC == 33.2)
        #expect(trv.state.valvePercent == 35)
        let contact = try #require(store.contacts.first)
        #expect(contact.controls.isEmpty)
        #expect(contact.state.isOpen == true)
        #expect(contact.state.leaf == .tilted)
        #expect(contact.state.tiltDegrees == 17.2)
        #expect(contact.state.illuminanceLux == 82)
        #expect(store.others.map(\.id) == ["plug:test_switch"])
    }

    @Test func placementStateOverridesTheDeviceRoom() throws {
        let devices = try Flat.devices([
            device(Self.ht, room: "study", state: ["room": NSNull(), "movable": true]),
            device(Self.ht, room: "study", state: [:]),
            device(Self.ht, room: "study", state: ["room": "kitchen"]),
        ])
        #expect(devices.map(\.placedRoom) == [nil, "study", "kitchen"])
        #expect(devices.map(\.isUnplaced) == [true, false, false])
    }

    @Test func humidityAndDoorFallbacks() {
        for value in [-1.0, 100.1] {
            #expect(DeviceState(fields: ["humidity_pct": .number(value)]).humidityPercent == nil)
        }
        for value in [0.0, 100] {
            #expect(DeviceState(fields: ["humidity_pct": .number(value)]).humidityPercent == Int(value))
        }
        #expect(DeviceState(fields: ["leaf": .string("ajar"), "open": .bool(true)]).leaf == .open)
        #expect(DeviceState(fields: ["open": .bool(false)]).leaf == .closed)
        #expect(DeviceState(fields: ["leaf": .null, "open": .null]).leaf == nil)
    }

    @Test func meanUsesOnlyOnlineFixedSensorsWithReadings() throws {
        let devices = try Flat.devices([
            device("ht:test_a", state: ["temp_c": 18.2, "online": true, "movable": false]),
            device("ht:test_b", state: ["temp_c": 18.5, "online": true, "movable": false]),
            device("ht:test_c", state: ["temp_c": 27, "online": false, "movable": false]),
            device("ht:test_d", state: ["temp_c": 28, "online": true, "movable": true]),
            device("ht:test_e", state: ["online": true, "movable": false]),
            device("ht:test_f", state: ["temp_c": NSNull(), "online": true, "movable": false]),
            device(Self.trv, kind: "trv", state: ["temp_c": 40, "online": true, "movable": false]),
        ])
        let mean = try #require(FlatTemperature(devices))
        #expect(mean.celsius == 18.4)
        #expect(mean.places == 2)
        #expect(FlatTemperature(Array(devices.dropFirst(2))) == nil)
        #expect(FlatTemperature([]) == nil)
    }

    /// The contract's rule needs `online: true` and `movable: false` said: a partial state (a reading without
    /// `online`, or without `movable`) is not a current, fixed reading (Codex's review of PR40, finding 6).
    @Test func meanLeavesOutSensorsWithoutOnlineOrMovable() throws {
        let fixed = try Flat.devices([device("ht:test_a", state: ["temp_c": 20, "online": true, "movable": false])])
        let partial = try Flat.devices([
            device("ht:test_b", state: ["temp_c": 30, "movable": false]),
            device("ht:test_c", state: ["temp_c": 30, "online": true]),
            device("ht:test_d", state: ["temp_c": 30, "online": NSNull(), "movable": NSNull()]),
        ])
        #expect(FlatTemperature(fixed + partial) == FlatTemperature(fixed))
        #expect(FlatTemperature(fixed)?.celsius == 20)
        #expect(FlatTemperature(partial) == nil)
        #expect(partial.map(\.state.isReportedOnline) == [false, true, false])
        #expect(partial.map(\.state.isFixed) == [true, false, false])
        // Switches keep their own reading: no `online` there is online.
        #expect(DeviceState(fields: [:]).online)
        #expect(!DeviceState(fields: [:]).isReportedOnline)
    }

    /// Offline, the row shows only the target flatd confirmed: never a draft, a request on its way or a pending
    /// target (Codex's review of PR40, finding 1).
    @Test func offlineThermostatShowsOnlyTheConfirmedTarget() {
        let offline = DeviceState(fields: ["online": .bool(false), "target_c": .number(21),
                                           "pending_target_c": .number(25)])
        #expect(ThermostatTarget.shown(draft: 23, sending: 25, state: offline) == 21)
        #expect(ThermostatTarget.shown(draft: nil, sending: nil, state: offline) == 21)
        let unknown = DeviceState(fields: ["target_c": .number(21), "pending_target_c": .number(25)])
        #expect(ThermostatTarget.shown(draft: 23, sending: 25, state: unknown) == 21)
        let never = DeviceState(fields: ["online": .bool(false), "target_c": .null, "pending_target_c": .number(25)])
        #expect(ThermostatTarget.shown(draft: 23, sending: 25, state: never) == nil)

        let online = DeviceState(fields: ["online": .bool(true), "target_c": .number(21),
                                          "pending_target_c": .number(25)])
        #expect(ThermostatTarget.shown(draft: 23, sending: 24, state: online) == 23)
        #expect(ThermostatTarget.shown(draft: nil, sending: 24, state: online) == 24)
        #expect(ThermostatTarget.shown(draft: nil, sending: nil, state: online) == 25)
        let settled = DeviceState(fields: ["online": .bool(true), "target_c": .number(21)])
        #expect(ThermostatTarget.shown(draft: nil, sending: nil, state: settled) == 21)
    }

    /// − / + wait before sending; meanwhile someone else may set the same target. What is sent is compared with the
    /// thermostat as it is when sending, so the same target is not sent again (Codex's review of PR40, finding 3).
    @Test func aTargetAlreadyOnItsWayOrSetIsNotSentAgain() {
        let tapped = DeviceState(fields: ["online": .bool(true), "target_c": .number(21)])
        #expect(ThermostatTarget.needsSending(21.5, sending: nil, state: tapped))
        #expect(!ThermostatTarget.needsSending(21, sending: nil, state: tapped))
        let setElsewhere = DeviceState(fields: ["online": .bool(true), "target_c": .number(21.5)])
        #expect(!ThermostatTarget.needsSending(21.5, sending: nil, state: setElsewhere))
        let pendingElsewhere = DeviceState(fields: ["online": .bool(true), "target_c": .number(21),
                                                    "pending_target_c": .number(21.5)])
        #expect(!ThermostatTarget.needsSending(21.5, sending: nil, state: pendingElsewhere))
        #expect(ThermostatTarget.needsSending(21, sending: nil, state: pendingElsewhere))
        #expect(!ThermostatTarget.needsSending(21.5, sending: 21.5, state: tapped))
        #expect(ThermostatTarget.needsSending(21.5, sending: 22, state: setElsewhere))
        #expect(ThermostatTarget.needsSending(20, sending: nil, state: DeviceState(fields: [:])))
    }

    /// A thermostat state event with flatd's `updated_at` at `second` (08:30:<second>).
    private func trvEvent(_ fields: [String: JSONValue], at second: Int) -> FlatEvent {
        var fields = fields
        fields["updated_at"] = .string(String(format: "2026-03-16T08:30:%02dZ", second))
        return .state(id: Self.trv, state: DeviceState(fields: fields), source: "api")
    }

    /// This phone asks for a target; flatd answers with it pending (`updated_at` at `second`).
    private func ask(_ store: FlatStore, _ transport: FakeTransport, _ celsius: Double, from target: Double,
                     at second: Int) async throws {
        transport.answer(post, body: radiator(target: target, pending: celsius, at: second))
        store.setTarget(Self.trv, celsius: celsius)
        try #require(await eventually { store.sendingTarget[Self.trv] == nil })
        #expect(store.device(Self.trv)?.state.pendingTargetC == celsius)
    }

    /// flatd gives up on a target by clearing `pending_target_c` while `target_c` stays (the POST had answered 200):
    /// the store keeps that until the next change of the target (Codex's review of PR40, finding 5).
    @Test func aTargetFlatdGaveUpOnIsKeptUntilTheNextChange() async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        store.apply(.snapshot(devices: try Flat.devices([radiator(target: 19)]), modes: nil))

        try await ask(store, transport, 24, from: 19, at: 20)
        store.apply(trvEvent(["pending_target_c": .null], at: 21))
        #expect(store.targetNotTaken[Self.trv] == TargetNotTaken(asked: 24, still: 19))
        // A packet that changes nothing about the target keeps it; so does a snapshot that still shows it.
        store.apply(trvEvent(["current_c": .number(30), "valve_pct": .number(0)], at: 22))
        #expect(store.targetNotTaken[Self.trv] == TargetNotTaken(asked: 24, still: 19))
        store.apply(.snapshot(devices: try Flat.devices([radiator(target: 19, at: 23)]), modes: nil))
        #expect(store.targetNotTaken[Self.trv] == TargetNotTaken(asked: 24, still: 19))
        // The thermostat reports the target late: that is the next change.
        store.apply(trvEvent(["target_c": .number(24)], at: 24))
        #expect(store.targetNotTaken.isEmpty)

        // A confirmation is no give-up.
        try await ask(store, transport, 22, from: 24, at: 25)
        store.apply(trvEvent(["target_c": .number(22), "pending_target_c": .null], at: 26))
        #expect(store.targetNotTaken.isEmpty)

        // Given up again; a new target from the app clears it at once.
        try await ask(store, transport, 26, from: 22, at: 27)
        store.apply(trvEvent(["pending_target_c": .null], at: 28))
        #expect(store.targetNotTaken[Self.trv] == TargetNotTaken(asked: 26, still: 22))
        try await ask(store, transport, 23, from: 22, at: 29)
        #expect(store.targetNotTaken.isEmpty)

        // A new target from elsewhere clears it too, and a snapshot with another target.
        store.apply(trvEvent(["pending_target_c": .null], at: 30))
        #expect(store.targetNotTaken[Self.trv] == TargetNotTaken(asked: 23, still: 22))
        store.apply(trvEvent(["pending_target_c": .number(20)], at: 31))
        #expect(store.targetNotTaken.isEmpty)
        try await ask(store, transport, 21, from: 22, at: 32)
        store.apply(trvEvent(["pending_target_c": .null], at: 33))
        #expect(store.targetNotTaken[Self.trv] == TargetNotTaken(asked: 21, still: 22))
        store.apply(.snapshot(devices: try Flat.devices([radiator(target: 20, at: 34)]), modes: nil))
        #expect(store.targetNotTaken.isEmpty)
    }

    /// Only the newest target this phone asked for: a target someone else set that flatd gives up on is theirs, and a
    /// snapshot never finds a give-up (a pending target gone across a reconnect may be flatd's restart).
    @Test func onlyThisPhonesNewestTargetCanBeNotTaken() async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        store.apply(.snapshot(devices: try Flat.devices([radiator(target: 19, pending: 24)]), modes: nil))
        store.apply(trvEvent(["pending_target_c": .null], at: 20))
        #expect(store.targetNotTaken.isEmpty)

        try await ask(store, transport, 22, from: 19, at: 21)
        store.apply(.snapshot(devices: try Flat.devices([radiator(target: 19, at: 22)]), modes: nil))
        #expect(store.targetNotTaken.isEmpty)
        // Asked before the reconnect: a give-up after it is not this phone's to report.
        store.apply(trvEvent(["pending_target_c": .number(22)], at: 23))
        store.apply(trvEvent(["pending_target_c": .null], at: 24))
        #expect(store.targetNotTaken.isEmpty)

        // Someone else replaced this phone's target: their give-up is not said here either.
        try await ask(store, transport, 23, from: 19, at: 25)
        store.apply(trvEvent(["pending_target_c": .number(25)], at: 26))
        store.apply(trvEvent(["pending_target_c": .null], at: 27))
        #expect(store.targetNotTaken.isEmpty)
    }

    /// A replacement that can't reach the gateway (504) makes flatd clear the earlier pending target without knowing
    /// whether the thermostat took it: no "Didn't take" for it, whichever of the 504 and the clearing comes first
    /// (Codex's fix check of PR40, finding 1).
    @Test(arguments: [false, true])
    func aPendingTargetClearedByAFailedReplacementIsNotNotTaken(clearedFirst: Bool) async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        store.apply(.snapshot(devices: try Flat.devices([radiator(target: 21)]), modes: nil))
        try await ask(store, transport, 22, from: 21, at: 20)

        let reply = AsyncStream<Void>.makeStream()
        defer { reply.continuation.finish() }
        transport.answer(post, status: 504, body: ["error": "Gateway unavailable"]) {
            for await _ in reply.stream {}
        }
        store.setTarget(Self.trv, celsius: 23)
        try #require(await eventually { transport.bodies(for: post).count == 2 })
        if clearedFirst { store.apply(trvEvent(["pending_target_c": .null], at: 21)) }
        reply.continuation.finish()
        try #require(await eventually { !store.isWorking("target:" + Self.trv) })
        #expect(store.offer?.message == ClimateWords.targetNotSent())
        if !clearedFirst { store.apply(trvEvent(["pending_target_c": .null], at: 21)) }
        #expect(store.device(Self.trv)?.state.pendingTargetC == nil)
        #expect(store.targetNotTaken.isEmpty)
        // Nor later: the thermostat's next packet, or its report of 22 after all.
        store.apply(trvEvent(["valve_pct": .number(10)], at: 22))
        #expect(store.targetNotTaken.isEmpty)
    }

    /// A status read that crossed the command's answer on the way (older by flatd's `updated_at`, still without the
    /// pending target) is not flatd giving up (Codex's fix check of PR40, finding 3).
    @Test func anOlderEventAfterTheAnswerIsNoGiveUp() async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        store.apply(.snapshot(devices: try Flat.devices([radiator(target: 19)]), modes: nil))
        try await ask(store, transport, 24, from: 19, at: 30)
        store.apply(trvEvent(["target_c": .number(19), "pending_target_c": .null], at: 29))
        #expect(store.targetNotTaken.isEmpty)
        // The target is still awaited: flatd's own pending event, then its give-up, is said.
        store.apply(trvEvent(["target_c": .number(19), "pending_target_c": .number(24)], at: 30))
        store.apply(trvEvent(["pending_target_c": .null], at: 50))
        #expect(store.targetNotTaken[Self.trv] == TargetNotTaken(asked: 24, still: 19))
    }

    @Test func givingUpIsReadFromOneChangeOfTheState() {
        func state(target: Double?, pending: Double?, at second: Int = 10) -> DeviceState {
            DeviceState(fields: ["target_c": target.map(JSONValue.number) ?? .null,
                                 "pending_target_c": pending.map(JSONValue.number) ?? .null,
                                 "updated_at": .string(String(format: "2026-03-16T08:30:%02dZ", second))])
        }
        func gaveUp(asked: Double?, _ before: DeviceState, _ after: DeviceState) -> TargetNotTaken? {
            TargetNotTaken(asked: asked, before: before, patch: after, after: after)
        }
        let pending = state(target: 19, pending: 24)
        #expect(gaveUp(asked: 24, pending, state(target: 19, pending: nil, at: 20)) == TargetNotTaken(asked: 24, still: 19))
        #expect(gaveUp(asked: 24, pending, state(target: nil, pending: nil, at: 20)) == TargetNotTaken(asked: 24, still: nil))
        #expect(gaveUp(asked: 24, pending, state(target: 24, pending: nil, at: 20)) == nil)
        #expect(gaveUp(asked: 24, pending, state(target: 19, pending: 25, at: 20)) == nil)
        #expect(gaveUp(asked: 24, state(target: 19, pending: nil), state(target: 18, pending: nil, at: 20)) == nil)
        // Not this phone's newest target, or none asked: nothing to say.
        #expect(gaveUp(asked: 23, pending, state(target: 19, pending: nil, at: 20)) == nil)
        #expect(gaveUp(asked: nil, pending, state(target: 19, pending: nil, at: 20)) == nil)
        // Older than the state shown: a crossed status read. A change without `updated_at` counts as news.
        #expect(gaveUp(asked: 24, pending, state(target: 19, pending: nil, at: 5)) == nil)
        let undated = DeviceState(fields: ["target_c": .number(19), "pending_target_c": .null])
        #expect(TargetNotTaken(asked: 24, before: pending, patch: undated, after: pending.merging(undated))
                == TargetNotTaken(asked: 24, still: 19))

        let notTaken = TargetNotTaken(asked: 24, still: 19)
        #expect(notTaken.holds(in: state(target: 19, pending: nil)))
        #expect(!notTaken.holds(in: state(target: 19, pending: 24)))
        #expect(!notTaken.holds(in: state(target: 20, pending: nil)))
        #expect(TargetNotTaken(asked: 24, still: nil).holds(in: state(target: nil, pending: nil)))
        #expect(!TargetNotTaken(asked: 24, still: nil).holds(in: state(target: 19, pending: nil)))

        #expect(TargetNotTaken.stillAwaited(24, in: state(target: 19, pending: 24)))
        #expect(TargetNotTaken.stillAwaited(24, in: state(target: 19, pending: nil)))
        #expect(!TargetNotTaken.stillAwaited(24, in: state(target: 24, pending: nil)))
        #expect(!TargetNotTaken.stillAwaited(24, in: state(target: 19, pending: 25)))
    }

    @Test func thermostatRangeAndStepping() {
        for state in [DeviceState(fields: [:]), DeviceState(fields: ["target_min_c": .number(25),
                      "target_max_c": .number(20), "target_step_c": .number(0.05)])] {
            #expect(state.targetRange == 4...30)
            #expect(state.targetStep == 0.5)
        }
        let custom = DeviceState(fields: ["target_min_c": .number(6), "target_max_c": .number(26),
                                          "target_step_c": .number(0.1)])
        #expect(custom.targetRange == 6...26)
        #expect(custom.targetStep == 0.1)
        #expect(ThermostatTarget.stepped(21.3, up: true, step: 0.1, range: custom.targetRange) == 21.4)
        #expect(ThermostatTarget.stepped(21.3, up: false, step: 0.1, range: custom.targetRange) == 21.2)
        #expect(ThermostatTarget.stepped(21.0, up: true, step: 0.5, range: 4...30) == 21.5)
        #expect(ThermostatTarget.stepped(21.5, up: false, step: 0.5, range: 4...30) == 21)
        #expect(ThermostatTarget.stepped(21.3, up: true, step: 0.5, range: 4...30) == 21.5)
        #expect(ThermostatTarget.stepped(21.3, up: false, step: 0.5, range: 4...30) == 21)
        #expect(ThermostatTarget.stepped(4, up: false, step: 0.5, range: 4...30) == 4)
        #expect(ThermostatTarget.stepped(30, up: true, step: 0.5, range: 4...30) == 30)
        #expect(ThermostatTarget.body(21.3) == Data(#"{"target_c":21.3}"#.utf8))
    }

    @Test func targetClientSendsTenthsAndWaitsForTheGateway() async throws {
        let transport = FakeTransport()
        let client = FlatdClient(Flat.pairing(), transport: transport).gated(by: Flat.connection())
        transport.answer(post, body: radiator(pending: 21.3))
        #expect(try await client.setTarget(Self.trv, celsius: 21.3).state.pendingTargetC == 21.3)
        let request = try #require(transport.sent.first)
        #expect(request.timeoutInterval == 20)
        #expect(request.httpBody == Data(#"{"target_c":21.3}"#.utf8))
    }

    @Test(arguments: [false, true])
    func streamConfirmationWinsOverThePendingReply(confirmFirst: Bool) async throws {
        let (store, transport, events, _) = Flat.store()
        defer { store.retire() }
        let reply = AsyncStream<Void>.makeStream()
        defer { reply.continuation.finish() }
        transport.answer("GET /api/scenes", body: ["scenes": []])
        transport.answer(post, body: radiator(pending: 21.3, at: 20)) {
            for await _ in reply.stream {}
        }
        store.start()
        try #require(await eventually { events.isOpen })
        events.send(.snapshot(devices: try Flat.devices([radiator()]), modes: nil))
        try #require(await eventually { store.link == .live && store.device(Self.trv) != nil })

        store.setTarget(Self.trv, celsius: 21.3)
        #expect(store.sendingTarget[Self.trv] == 21.3)
        try #require(await eventually { transport.bodies(for: post).count == 1 })
        // Give the stream and HTTP reply the same timestamp so only the request's stamp distinguishes them.
        let confirm = FlatEvent.state(id: Self.trv, state: DeviceState(fields: [
            "target_c": .number(21.3), "pending_target_c": .null,
            "updated_at": .string("2026-03-16T08:30:20Z"),
        ]), source: "api")
        if confirmFirst {
            events.send(confirm)
            try #require(await eventually { store.device(Self.trv)?.state.targetC == 21.3 })
        }
        reply.continuation.finish()
        try #require(await eventually { store.sendingTarget[Self.trv] == nil })
        if !confirmFirst {
            #expect(store.device(Self.trv)?.state.targetC == 19)
            #expect(store.device(Self.trv)?.state.pendingTargetC == 21.3)
            events.send(confirm)
            try #require(await eventually { store.device(Self.trv)?.state.targetC == 21.3 })
        }
        #expect(store.device(Self.trv)?.state.targetC == 21.3)
        #expect(store.device(Self.trv)?.state.pendingTargetC == nil)
    }

    @Test func onlyTheNewestWaitingTargetIsSent() async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        store.apply(.snapshot(devices: try Flat.devices([radiator()]), modes: nil))
        let reply = AsyncStream<Void>.makeStream()
        defer { reply.continuation.finish() }
        transport.answer(post, body: radiator(pending: 20)) {
            for await _ in reply.stream {}
        }
        store.setTarget(Self.trv, celsius: 20)
        try #require(await eventually { transport.bodies(for: post).count == 1 })
        store.setTarget(Self.trv, celsius: 21)
        #expect(store.sendingTarget[Self.trv] == 21)
        store.setTarget(Self.trv, celsius: 22)
        #expect(store.sendingTarget[Self.trv] == 22)
        transport.answer(post, body: radiator(pending: 22))
        reply.continuation.finish()
        try #require(await eventually { store.sendingTarget[Self.trv] == nil })
        #expect(transport.bodies(for: post).compactMap { $0["target_c"] as? Double } == [20, 22])
        #expect(store.device(Self.trv)?.state.pendingTargetC == 22)
    }

    @Test func aGateway504ClearsSendingAndDoesNotRetry() async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        store.apply(.snapshot(devices: try Flat.devices([radiator()]), modes: nil))
        transport.answer(post, status: 504, body: ["error": "Gateway unavailable"])
        store.setTarget(Self.trv, celsius: 22)
        try #require(await eventually { !store.isWorking("target:" + Self.trv) })
        #expect(store.offer?.message == ClimateWords.targetNotSent())
        #expect(store.sendingTarget[Self.trv] == nil)
        #expect(store.device(Self.trv)?.state.targetC == 19)
        #expect(transport.bodies(for: post).count == 1)
    }

    @Test func retirementClearsSendingAndDropsTheLateTarget() async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        store.apply(.snapshot(devices: try Flat.devices([radiator()]), modes: nil))
        let reply = AsyncStream<Void>.makeStream()
        defer { reply.continuation.finish() }
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        transport.cancellationRequested = { request in
            if request.httpMethod == "POST" { cancelled.withLock { $0 = true } }
        }
        transport.answer(post, body: radiator(pending: 20)) {
            for await _ in reply.stream {}
        }
        store.setTarget(Self.trv, celsius: 20)
        try #require(await eventually { transport.bodies(for: post).count == 1 })
        store.setTarget(Self.trv, celsius: 22)
        store.retire()
        reply.continuation.finish()
        try #require(await eventually { cancelled.withLock { $0 } })
        #expect(store.sendingTarget.isEmpty)
        #expect(store.devices.isEmpty)
        #expect(store.offer == nil)
        #expect(transport.bodies(for: post).count == 1)
    }

    @Test(arguments: [false, true])
    func placementSendsOnlyAllowedRoomsAndClearsAfterReply(remove: Bool) async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        store.apply(.snapshot(devices: try Flat.devices([movable(room: "study")]), modes: nil))
        let room = remove ? nil : "kitchen"
        let reply = AsyncStream<Void>.makeStream()
        defer { reply.continuation.finish() }
        transport.answer(patch, body: movable(room: room, at: 20)) {
            for await _ in reply.stream {}
        }
        store.place(Self.ht, inRoom: "unknown")
        #expect(store.placing.isEmpty)
        #expect(transport.sent.isEmpty)

        store.place(Self.ht, inRoom: room)
        #expect(store.placing.keys.contains(Self.ht))
        try #require(await eventually { transport.bodies(for: patch).count == 1 })
        let body = try #require(transport.bodies(for: patch).first)
        #expect(body.keys.sorted() == ["room"])
        if let room { #expect(body["room"] as? String == room) }
        else { #expect(body["room"] is NSNull) }
        #expect(store.device(Self.ht)?.placedRoom == "study")
        reply.continuation.finish()
        try #require(await eventually { store.placing.isEmpty })
        #expect(store.device(Self.ht)?.placedRoom == room)
    }

    @Test func placementShowsTheServerSentenceOnFailure() async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        store.apply(.snapshot(devices: try Flat.devices([movable(room: "study")]), modes: nil))
        let sentence = "The placement timestamp is too old."
        transport.answer(patch, status: 400, body: ["error": sentence])
        store.place(Self.ht, inRoom: "kitchen")
        #expect(store.placing[Self.ht] == .some("kitchen"))
        try #require(await eventually { store.placing.isEmpty })
        #expect(store.offer?.message == sentence)
        #expect(store.device(Self.ht)?.placedRoom == "study")
    }
}
