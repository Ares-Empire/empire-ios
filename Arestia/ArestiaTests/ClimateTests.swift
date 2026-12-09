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
            device("ht:test_a", state: ["temp_c": 18.2, "online": true]),
            device("ht:test_b", state: ["temp_c": 18.5, "online": true]),
            device("ht:test_c", state: ["temp_c": 27, "online": false]),
            device("ht:test_d", state: ["temp_c": 28, "online": true, "movable": true]),
            device("ht:test_e", state: ["online": true]),
            device("ht:test_f", state: ["temp_c": NSNull(), "online": true]),
            device(Self.trv, kind: "trv", state: ["temp_c": 40, "online": true]),
        ])
        let mean = try #require(FlatTemperature(devices))
        #expect(mean.celsius == 18.4)
        #expect(mean.places == 2)
        #expect(FlatTemperature(Array(devices.dropFirst(2))) == nil)
        #expect(FlatTemperature([]) == nil)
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
