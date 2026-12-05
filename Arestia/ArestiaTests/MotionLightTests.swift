import Foundation
import Testing
@testable import Arestia

@MainActor
struct MotionLightTests {
    private let lightID = "light:sample"
    private let motionID = "sample"
    private let evening = MotionLight.Phase(name: "Evening", from: "17:00", to: "21:00", motion: true,
                                            brightness: 10, stayOn: 30, onlyWhenDark: true)
    private let night = MotionLight.Phase(name: "Night", from: "21:00", to: "06:00", motion: true,
                                          brightness: 1, stayOn: 15, onlyWhenDark: false)

    private func device(on: Bool = false) -> [String: Any] {
        ["id": lightID, "kind": "light", "label": "Sample light", "controls": ["on", "brightness", "fade_s", "for_s"],
         "state": ["on": on, "brightness": on ? 10 as Any : NSNull(), "online": true]]
    }

    private func motion(schedule: MotionLight.Schedule? = nil, heldBy: String? = nil,
                        active: Bool = true, enabled: Bool = true, revision: Int = 4) throws -> [String: Any] {
        let schedule = schedule ?? .init(mode: .everyDay, plans: ["every_day": [evening, night]])
        return ["id": motionID, "label": "Sample", "sensor": "motion:sample", "light": lightID,
                "timezone": "Europe/Berlin", "enabled": enabled, "manual_brightness": 60,
                "schedule": try JSONSerialization.jsonObject(with: JSONEncoder().encode(schedule)),
                "revision": revision, "updated_at": "2026-12-01T18:43:00Z",
                "now": ["plan": active ? "every_day" as Any : NSNull(), "phase": active ? 0 as Any : NSNull(),
                        "until": active ? "2026-12-01T21:00:00Z" : "2026-12-01T17:00:00Z"],
                "held_by": heldBy as Any? ?? NSNull(), "error": NSNull()]
    }

    @Test func dimmerReadsTargetsFadeAndTimer() throws {
        var object = device(on: true)
        object["state"] = ["on": true, "brightness": 12, "off_at": "2026-12-01T19:00:00Z",
                           "fade": ["on": true, "brightness": 12, "ends_at": "2026-12-01T18:45:00.500000Z"]]
        let dimmer = try Flat.decode(Device.self, object)
        #expect(dimmer.isDimmable)
        #expect(dimmer.state.brightness == 12)
        #expect(dimmer.state.offAt == FlatdDate.parse("2026-12-01T19:00:00Z"))
        #expect(dimmer.state.fade?.on == true)
        #expect(dimmer.state.fade?.brightness == 12)
        #expect(dimmer.state.fade?.endsAt == FlatdDate.parse("2026-12-01T18:45:00.500Z"))
        let off = try Flat.decode(Device.self, device())
        #expect(off.state.brightness == nil)
        #expect(off.state.fade == nil)
    }

    @Test func sensorReadingsUseTheContractAndSurvivePartialEvents() throws {
        let state = try Flat.decode(DeviceState.self, [
            "motion": true, "light_level": "twilight", "battery": 19.5, "rssi": -63,
            "last_seen": "2026-12-01T18:43:00.125000Z", "updated_at": "2026-12-01T18:44:00Z",
            "errors": [], "online": true,
        ])
        #expect(state.sensorLightLevel == .twilight)
        #expect(state.battery == 19.5)
        #expect(state.hasLowBattery)
        #expect(state.rssi == -63)
        #expect(state.sensorLastSeen == FlatdDate.parse("2026-12-01T18:43:00.125Z"))
        #expect(state.sensorLastSeen != state.updatedAt)
        #expect(state.online)
        #expect(state.merging(.init(fields: ["motion": .bool(false)])).sensorLastSeen == state.sensorLastSeen)
        #expect(!state.merging(.init(fields: ["battery": .number(20)])).hasLowBattery)
        #expect(state.merging(.init(fields: ["battery": .number(0)])).hasLowBattery)
        for battery in [JSONValue.null, .number(-1), .number(101), .string("18")] {
            let unknown = state.merging(.init(fields: ["battery": battery, "rssi": .null,
                                                       "light_level": .string("future"), "last_seen": .null]))
            #expect(unknown.battery == nil)
            #expect(!unknown.hasLowBattery)
            #expect(unknown.rssi == nil)
            #expect(unknown.sensorLightLevel == nil)
            #expect(unknown.sensorLastSeen == nil)
        }
    }

    @Test func sensorReadingsUseTheAppsLanguage() {
        #expect(MotionWords.sensorLightName(.dark, language: .english) == "Dark")
        #expect(MotionWords.sensorLightName(.twilight, language: .english) == "Twilight")
        #expect(MotionWords.sensorLightName(.bright, language: .english) == "Bright")
        #expect(MotionWords.sensorLightName(.dark, language: .german) == "Dunkel")
        #expect(MotionWords.sensorLightName(.twilight, language: .german) == "Dämmerung")
        #expect(MotionWords.sensorLightName(.bright, language: .german) == "Hell")
        #expect(MotionWords.sensorLightName(nil, language: .english) == "Unknown")
        #expect(MotionWords.batteryReading(19.5, language: .english) == "19.5\u{202F}%")
        #expect(MotionWords.batteryReading(19.5, language: .german) == "19,5\u{202F}%")
        #expect(MotionWords.signalReading(-63, language: .english) == "-63 dBm")
        #expect(MotionWords.signalReading(nil, language: .english) == "Unknown")
    }

    @Test func offlineAndMissingSensorsHaveTheSameStatus() throws {
        let online = try Flat.decode(DeviceState.self, ["online": true, "battery": 18])
        let offline = online.merging(.init(fields: ["online": .bool(false)]))
        #expect(MotionWords.sensorStatus(online, language: .english) == nil)
        #expect(MotionWords.sensorStatus(online, language: .german) == nil)
        for state in [offline, nil] {
            #expect(MotionWords.sensorStatus(state, language: .english) == "Offline")
            #expect(MotionWords.sensorStatus(state, language: .german) == "Offline")
        }
    }

    @Test func schedulesDecodeInEveryModeAndKeepUnknownSettings() throws {
        for mode in MotionLight.Schedule.Mode.allCases {
            let schedule = MotionLight.Schedule(mode: mode,
                plans: Dictionary(uniqueKeysWithValues: mode.planKeys.map { ($0, [evening]) }))
            let decoded = try Flat.decode(MotionLight.self, motion(schedule: schedule))
            #expect(decoded.schedule == schedule)
            #expect(decoded.schedule.isEditable)
            #expect(decoded.manualBrightness == 60)
            #expect(decoded.revision == 4)
        }
        let phases = try JSONSerialization.jsonObject(with: JSONEncoder().encode([night]))
        for (mode, key) in [("seasonal", "winter"), ("every_day", "future_day")] {
            var object = try motion(heldBy: "future_holder")
            let raw: [String: Any] = ["mode": mode, "plans": [key: phases], "future": true]
            object["schedule"] = raw
            let decoded = try Flat.decode(MotionLight.self, object)
            #expect(!decoded.schedule.isEditable)
            #expect(decoded.schedule.plans[key] == [night])
            #expect(decoded.heldBy == .unknown)
            #expect(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(decoded.schedule))
                    == Flat.decode(JSONValue.self, raw))
        }
        let mixedPlans: [String: Any] = ["mode": "every_day", "plans": ["every_day": phases, "future": ["periods": []]]]
        let mixed = try Flat.decode(MotionLight.Schedule.self, mixedPlans)
        #expect(!mixed.isEditable)
        #expect(mixed.plans["every_day"] == [night])

        var needsRepair = try motion()
        needsRepair["schedule"] = NSNull()
        needsRepair["error"] = "Could not read the schedule"
        #expect(try Flat.decode(MotionLight.self, needsRepair).schedule.isEditable)
    }

    @Test func snapshotsAndEventsUpdateTheStore() throws {
        let (store, _, _, _) = Flat.store()
        defer { store.retire() }
        func event(_ object: [String: Any]) throws -> FlatEvent {
            try #require(try FlatEvent.decode(JSONSerialization.data(withJSONObject: object)))
        }

        let sensor: [String: Any] = ["id": "motion:sample", "kind": "motion", "controls": []]
        let plug: [String: Any] = ["id": "plug:sample", "kind": "plug", "controls": ["on"]]
        let snapshot: [String: Any] = ["type": "snapshot", "devices": [device(), sensor, plug]]
        let legacy = try event(snapshot)
        guard case let .snapshot(_, _, missing) = legacy else { Issue.record("Expected snapshot"); return }
        #expect(missing == nil)
        var withMotion = snapshot
        withMotion["motion_lights"] = [try motion()]
        store.apply(try event(withMotion))
        #expect(store.motionLight(forLight: lightID)?.id == motionID)
        #expect(store.device("motion:sample") != nil)
        #expect(store.others.map(\.id) == ["plug:sample"])
        store.apply(try event(["type": "motion_light", "motion_light": motion(heldBy: "motion"), "source": "motion"]))
        #expect(store.motionLight(motionID)?.heldBy == .motion)
        store.apply(legacy)
        #expect(store.motionLights.isEmpty)
        #expect(store.others.map(\.id) == ["motion:sample", "plug:sample"])
    }

    @Test func clientReadsAndPatchesMotionLights() async throws {
        let transport = FakeTransport()
        let client = FlatdClient(Flat.pairing(), transport: transport).gated(by: Flat.connection())
        let list = "GET /api/motion-lights"
        let route = "PATCH /api/motion-lights/" + motionID
        let object = try motion()
        let light = try Flat.decode(MotionLight.self, object)
        transport.answer(list, status: 404)
        #expect(try await client.motionLights().isEmpty)
        transport.answer(list, body: ["motion_lights": [object]])
        #expect(try await client.motionLights() == [light])
        let patch = MotionLight.Patch(schedule: light.schedule, revision: 3)
        transport.answer(route, body: object)
        #expect(try await client.updateMotionLight(motionID, patch) == .saved(light))
        transport.answer(route, status: 400, body: ["error": "Invalid", "problems": [["kind": "overlap", "phase": 0]]])
        #expect(try await client.updateMotionLight(motionID, patch) == .problems([.init(kind: "overlap", phase: 0)]))
        transport.answer(route, status: 409, body: ["error": "Changed elsewhere", "motion_light": object])
        #expect(try await client.updateMotionLight(motionID, patch) == .changedElsewhere(light))
        let body = try #require(transport.bodies(for: route).first)
        #expect(body["revision"] as? Int == 3)
        #expect((body["schedule"] as? [String: Any])?["mode"] as? String == "every_day")
        transport.answer(route, status: 400, body: ["error": "Expected a schedule"])
        await #expect(throws: FlatdError.failed(status: 400, message: "Expected a schedule")) {
            try await client.updateMotionLight(motionID, patch)
        }
        let unsupported = try Flat.decode(MotionLight.Schedule.self, ["mode": "future", "plans": [:]])
        let before = transport.sent.count
        await #expect(throws: FlatdError.notPossible) {
            try await client.updateMotionLight(motionID, .init(schedule: unsupported, revision: 3))
        }
        #expect(transport.sent.count == before)
    }

    @Test func lightCommandsSendOnlyTheirContractFields() async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        let route = "POST /api/devices/" + lightID
        store.apply(.snapshot(devices: [try Flat.decode(Device.self, device())], modes: nil))

        transport.answer(route, body: device(on: true))
        store.setLight(lightID, on: true)
        #expect(store.isWorkingOnLight(lightID))
        try #require(await eventually { !store.isWorkingOnLight(lightID) })
        store.previewBrightness(lightID, 8)
        #expect(transport.bodies(for: route).count == 1)

        transport.answer(route, body: device())
        store.setLight(lightID, on: false)
        try #require(await eventually { !store.isWorkingOnLight(lightID) })

        transport.answer(route, body: device(on: true))
        store.previewBrightness(lightID, 8)
        try #require(await eventually { !store.isWorkingOnLight(lightID) })

        store.setBrightness(lightID, 37)
        try #require(await eventually { !store.isWorkingOnLight(lightID) })

        let bodies = try transport.bodies(for: route).map { try Flat.decode([String: JSONValue].self, $0) }
        #expect(bodies == [
            ["on": .bool(true), "fade_s": .number(1)],
            ["on": .bool(false), "fade_s": .number(1)],
            ["on": .bool(true), "brightness": .number(8), "fade_s": .number(0.5), "for_s": .number(20)],
            ["on": .bool(true), "brightness": .number(37), "fade_s": .number(0.5)],
        ])
    }

    @Test(arguments: [false, true])
    func settingsConflictKeepsTheDraftForTheNextSave(addingPhase: Bool) async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        let route = "PATCH /api/motion-lights/" + motionID
        let initial = try Flat.decode(MotionLight.self, motion())
        store.apply(.snapshot(devices: [], modes: nil, motionLights: [initial]))
        var editor = PhaseEditor(light: initial, plan: "every_day", index: addingPhase ? nil : 1, revision: 4)
        let storedStayOn = editor.storedStayOn
        if addingPhase {
            editor.phase.name = "Day"
            editor.phase.from = "08:00"
            editor.phase.to = "10:00"
        }
        editor.phase.brightness = 5
        editor.phase.stayOn = 60
        let draft = editor.phase

        var updatedEvening = evening
        updatedEvening.name = "Late afternoon"
        let morning = MotionLight.Phase(name: "Morning", from: "06:00", to: "08:00", motion: true,
                                        brightness: 20, stayOn: 30, onlyWhenDark: true)
        let changed = MotionLight.Schedule(mode: .everyDay, plans: ["every_day": [morning, updatedEvening, night]])
        let latest = try motion(schedule: changed, revision: 5)
        transport.answer(route, status: 409, body: ["error": "Changed elsewhere", "motion_light": latest])
        let first = try #require(editor.scheduleForSave(deleting: false))
        #expect(await store.saveSchedule(motionID, first, revision: editor.revision) == .changedElsewhere)
        #expect(store.motionLight(motionID)?.schedule == changed)
        editor.reload(store.motionLight(motionID))
        #expect(editor.canEdit)
        #expect(editor.index == (addingPhase ? nil : 2))
        #expect(editor.phase == draft)
        #expect(editor.storedStayOn == storedStayOn)
        #expect(editor.revision == 5)

        let retried = try #require(editor.scheduleForSave(deleting: false))
        let phases = addingPhase ? [morning, updatedEvening, night, draft] : [morning, updatedEvening, draft]
        let expected = MotionLight.Schedule(mode: .everyDay, plans: ["every_day": phases])
        transport.answer(route, body: try motion(schedule: expected, revision: 6))
        #expect(await store.saveSchedule(motionID, retried, revision: editor.revision) == .saved)
        let bodies = transport.bodies(for: route)
        try #require(bodies.count == 2)
        #expect(bodies.compactMap { $0["revision"] as? Int } == [4, 5])
        let sent = try #require(bodies[1]["schedule"])
        #expect(try Flat.decode(MotionLight.Schedule.self, sent) == expected)
    }

    @Test func reloadDisablesEditingWhenTheOriginalPhaseIsGoneOrAmbiguous() throws {
        let initial = try Flat.decode(MotionLight.self, motion())
        for phases in [[evening], [evening, night, night]] {
            var editor = PhaseEditor(light: initial, plan: "every_day", index: 1, revision: 4)
            editor.phase.brightness = 5
            let changed = MotionLight.Schedule(mode: .everyDay, plans: ["every_day": phases])
            editor.reload(try Flat.decode(MotionLight.self, motion(schedule: changed, revision: 5)))
            #expect(!editor.canEdit)
            #expect(editor.phase.brightness == 5)
            #expect(editor.scheduleForSave(deleting: false) == nil)
        }
    }

    @Test func settingsFailureReleasesTheControl() async throws {
        let (store, transport, _, _) = Flat.store()
        defer { store.retire() }
        let route = "PATCH /api/motion-lights/" + motionID
        let initial = try Flat.decode(MotionLight.self, motion())
        store.apply(.snapshot(devices: [], modes: nil, motionLights: [initial]))
        transport.answer(route, status: 504, body: ["error": "No answer"])
        #expect(await store.setMotionEnabled(motionID, false) == .failed)
        #expect(store.offer != nil)
        #expect(!store.isWorkingOnMotion(motionID))
        #expect(transport.bodies(for: route).last?["enabled"] as? Bool == false)
    }

    @Test func sensorStateDuringAnEnabledWriteDoesNotDropItsAnswer() async throws {
        let (store, transport, _, _) = Flat.store()
        let reply = AsyncStep()
        defer {
            reply.release()
            store.retire()
        }
        let initial = try Flat.decode(MotionLight.self, motion())
        let sensorID = "motion:" + motionID
        let sensor = try Flat.decode(Device.self, ["id": sensorID, "kind": "motion", "controls": []])
        store.apply(.snapshot(devices: [sensor], modes: nil, motionLights: [initial]))
        transport.answer("PATCH /api/motion-lights/" + motionID, body: try motion(enabled: false)) {
            await reply.wait()
        }
        let pending = Task { await store.setMotionEnabled(motionID, false) }
        try #require(await eventually { reply.entered })
        #expect(store.isWorkingOnMotion(motionID))
        store.apply(.state(id: sensorID, state: .init(fields: ["motion": .bool(true)]), source: "device"))
        reply.release()
        #expect(await pending.value == .saved)
        #expect(store.motionLight(motionID)?.enabled == false)
        #expect(store.motionLight(motionID)?.revision == initial.revision)
    }

    @Test(arguments: [4, 6])
    func scheduleReplyAndStreamEventKeepTheNewerRevision(eventRevision: Int) async throws {
        let (store, transport, _, _) = Flat.store()
        let reply = AsyncStep()
        defer {
            reply.release()
            store.retire()
        }
        let initial = try Flat.decode(MotionLight.self, motion())
        let schedule = MotionLight.Schedule(mode: .everyDay, plans: ["every_day": [evening]])
        let saved = try motion(schedule: schedule, revision: 5)
        let eventSchedule = eventRevision == 4 ? initial.schedule
            : MotionLight.Schedule(mode: .everyDay, plans: ["every_day": [night]])
        let event = try Flat.decode(MotionLight.self, motion(schedule: eventSchedule, active: false, revision: eventRevision))
        store.apply(.snapshot(devices: [], modes: nil, motionLights: [initial]))
        transport.answer("PATCH /api/motion-lights/" + motionID, body: saved) {
            await reply.wait()
        }
        let pending = Task { await store.saveSchedule(motionID, schedule, revision: 4) }
        try #require(await eventually { reply.entered })
        store.apply(.motionLight(event, source: "motion"))
        #expect(store.motionLight(motionID) == event)
        reply.release()
        #expect(await pending.value == .saved)
        let savedLight = try Flat.decode(MotionLight.self, saved)
        let expected = eventRevision == 4 ? savedLight : event
        #expect(store.motionLight(motionID) == expected)
    }

    @Test func allSixConversionsKeepTheSettledSourcePlans() throws {
        let daily = MotionLight.Schedule(mode: .everyDay, plans: ["every_day": [evening]])
        let split = MotionLight.Schedule(mode: .weekdaysWeekend, plans: ["weekdays": [evening], "weekend": [night]])
        let days = MotionLight.Schedule.days
        let weekly = MotionLight.Schedule(mode: .eachDay, plans: [
            "mon": [evening], "tue": [night], "wed": [evening], "thu": [], "fri": [evening],
            "sat": [night], "sun": [evening],
        ])
        let cases: [(MotionLight.Schedule, MotionLight.Schedule.Mode, [String: [MotionLight.Phase]], [String])] = [
            (daily, .weekdaysWeekend, ["weekdays": [evening], "weekend": [evening]], []),
            (daily, .eachDay, Dictionary(uniqueKeysWithValues: days.map { ($0, [evening]) }), []),
            (split, .eachDay, Dictionary(uniqueKeysWithValues: days.enumerated().map { ($1, [$0 < 5 ? evening : night]) }), []),
            (split, .everyDay, daily.plans, ["sat", "sun"]),
            (weekly, .weekdaysWeekend, split.plans, ["tue", "thu", "sun"]),
            (weekly, .everyDay, daily.plans, ["tue", "thu", "sat"]),
        ]
        for (source, mode, plans, dropped) in cases {
            let converted = try #require(MotionWords.convert(source, to: mode))
            #expect(converted.schedule.mode == mode)
            #expect(converted.schedule.plans == plans)
            #expect(converted.droppedDays == dropped)
        }
    }

    @Test func scheduleProblemsHaveEnglishAndGermanSentences() {
        let schedule = MotionLight.Schedule(mode: .eachDay, plans: ["mon": [evening], "sun": [night]])
        let cases = [
            ("overlap", "Evening: Overlaps Night (Sunday).", "Evening: Überschneidet sich mit Night (Sonntag)."),
            ("same_times", "Evening: Start and end are the same.", "Evening: Anfang und Ende sind gleich."),
            ("time", "Evening: Use a time from 00:00 to 23:59.", "Evening: Wähle eine Uhrzeit von 00:00 bis 23:59."),
            ("name", "Evening: Use a name with 1 to 40 characters.", "Evening: Gib einen Namen mit 1 bis 40 Zeichen ein."),
            ("brightness", "Evening: Brightness must be 1 to 100 percent.", "Evening: Die Helligkeit muss zwischen 1 und 100 Prozent liegen."),
            ("stay_on", "Evening: Stay-on time must be 0 to 3600 seconds.", "Evening: Die Nachlaufzeit muss zwischen 0 und 3600 Sekunden liegen."),
            ("too_many", "Monday: Use at most 8 phases.", "Montag: Wähle höchstens 8 Phasen."),
            ("mode", "Choose a schedule mode.", "Wähle einen Zeitplanmodus."),
            ("field", "Evening: A field is missing or invalid.", "Evening: Ein Feld fehlt oder ist ungültig."),
        ]
        for (kind, english, german) in cases {
            let problem = MotionLight.Problem(kind: kind, plan: "mon", phase: 0, other: .init(plan: "sun", phase: 0))
            #expect(MotionWords.problem(problem, in: schedule, language: .english) == english)
            #expect(MotionWords.problem(problem, in: schedule, language: .german) == german)
        }
    }

    @Test func statusAndNowLinesFollowTheServerPhaseAndHolder() throws {
        let on = try Flat.decode(Device.self, device(on: true)).state
        let off = try Flat.decode(Device.self, device()).state
        let date = try #require(FlatdDate.parse("2026-12-01T16:30:00Z"))
        let active = try Flat.decode(MotionLight.self, motion())
        let between = try Flat.decode(MotionLight.self, motion(active: false))
        func status(_ state: DeviceState, _ light: MotionLight, _ language: AppLanguage = .english) -> String {
            MotionWords.lightStatus(state, motion: light, now: date, timeZone: .gmt, language: language)
        }
        #expect(try status(on, Flat.decode(MotionLight.self, motion(heldBy: "motion"))) == "On · motion")
        let timed = on.merging(.init(fields: ["off_at": .string("2026-12-01T19:00:00Z")]))
        #expect(try status(timed, Flat.decode(MotionLight.self, motion(heldBy: "motion"))) == "On · motion")
        #expect(try status(timed, Flat.decode(MotionLight.self, motion(heldBy: "motion")), .german) == "An · Bewegung")
        #expect(try status(timed, Flat.decode(MotionLight.self, motion(heldBy: "manual"))) == "On · off at 19:00")
        #expect(try status(on, Flat.decode(MotionLight.self, motion(heldBy: "manual"))) == "On · until you switch it off")
        #expect(status(on, active) == "On")
        #expect(status(off, active) == "Off · motion until 21:00")
        #expect(status(off, between) == "Off · motion from 17:00")
        #expect(try status(off, Flat.decode(MotionLight.self, motion(enabled: false))) == "Off · motion off")
        #expect(status(off, active, .german) == "Aus · Bewegung bis 21:00")
        #expect(MotionWords.nowLine(active, timeZone: .gmt, language: .english) == "Evening · 17:00–21:00 · 10\u{202F}% · stays on for 30 s")
        #expect(MotionWords.nowLine(between, timeZone: .gmt, language: .english) == "Between phases: motion does nothing until 17:00")
        #expect(MotionWords.nowLine(between, timeZone: .gmt, language: .german) == "Zwischen Phasen: Bewegung schaltet erst ab 17:00")
        #expect(MotionWords.visibleOffTime(date.addingTimeInterval(43199), now: date, timeZone: .gmt) == "04:29")
        #expect(MotionWords.visibleOffTime(date.addingTimeInterval(43200), now: date, timeZone: .gmt) == nil)
        #expect(MotionWords.visibleOffTime(date, now: date) == nil)
    }

    @Test func everyWholePercentRoundTripsAndNightLevelsHaveOneThirdOfTheSlider() {
        #expect(MotionWords.brightness(at: 0) == 1)
        #expect(MotionWords.brightness(at: 1.0 / 3) == 10)
        #expect(MotionWords.brightness(at: 1) == 100)
        for percent in 1...100 {
            #expect(MotionWords.brightness(at: MotionWords.position(for: percent)) == percent)
        }
    }

    @Test func stayOnChoicesAndBarRetainStoredTimes() {
        #expect(MotionWords.stayOnChoices(including: 30) == [0, 15, 30, 60, 120, 300, 600])
        #expect(MotionWords.stayOnChoices(including: 45) == [0, 15, 30, 45, 60, 120, 300, 600])
        #expect(MotionWords.stayOnName(180, language: .english) == "180 s")
        // A phase crossing midnight runs to 24, and its morning part starts the bar as a piece of its own.
        #expect(MotionWords.segments([evening, night]) == [
            .init(phase: 0, start: 1020, end: 1260),
            .init(phase: 1, start: 1260, end: 1440),
            .init(phase: 1, start: 0, end: 360, carriesOver: true),
        ])
        // Ending at midnight has no morning part; a broken or empty phase has no piece, and the others keep their index.
        var late = night
        late.to = "00:00"
        var broken = evening
        broken.from = "25:00"
        var empty = evening
        empty.to = empty.from
        #expect(MotionWords.segments([broken, late, empty, evening]) == [
            .init(phase: 1, start: 1260, end: 1440),
            .init(phase: 3, start: 1020, end: 1260),
        ])
        let pieces = MotionWords.segments([evening, night])
        #expect(Set(pieces.map(\.id)).count == pieces.count)
    }

    @Test func todayPlanAndTheMinuteOfTheDayFollowThePhonesCalendar() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        // 2026-12-07 is a Monday; 2026-12-13 a Sunday.
        let monday = try #require(FlatdDate.parse("2026-12-07T02:30:00Z"))
        let saturday = try #require(FlatdDate.parse("2026-12-12T23:59:00Z"))
        let sunday = try #require(FlatdDate.parse("2026-12-13T12:00:00Z"))
        #expect(MotionWords.todayPlan(.eachDay, now: monday, calendar: calendar) == "mon")
        #expect(MotionWords.todayPlan(.eachDay, now: saturday, calendar: calendar) == "sat")
        #expect(MotionWords.todayPlan(.eachDay, now: sunday, calendar: calendar) == "sun")
        #expect(MotionWords.todayPlan(.weekdaysWeekend, now: monday, calendar: calendar) == "weekdays")
        #expect(MotionWords.todayPlan(.weekdaysWeekend, now: sunday, calendar: calendar) == "weekend")
        #expect(MotionWords.todayPlan(.everyDay, now: sunday, calendar: calendar) == "every_day")
        #expect(MotionWords.minuteOfDay(monday, calendar: calendar) == 150)
        #expect(MotionWords.minuteOfDay(saturday, calendar: calendar) == 1439)
    }

    @Test func nowIsMarkedOnThePlanThatHoldsTheCurrentPhase() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let saturdayNight = try #require(FlatdDate.parse("2026-12-12T00:40:00Z"))
        let days = MotionLight.Schedule.Mode.eachDay.planKeys
        let schedule = MotionLight.Schedule(mode: .eachDay, plans: Dictionary(uniqueKeysWithValues: days.map { ($0, [night]) }))
        // Friday's night still runs at 00:40 on Saturday: the mark goes on Friday's bar, in its morning part.
        var fridaysNight = try motion(schedule: schedule)
        fridaysNight["now"] = ["plan": "fri", "phase": 0, "until": "2026-12-12T06:00:00Z"]
        let held = try Flat.decode(MotionLight.self, fridaysNight)
        #expect(MotionWords.nowPlan(held, keys: days, mode: .eachDay, now: saturdayNight, calendar: calendar) == "fri")
        // Between phases: today's plan.
        let between = try Flat.decode(MotionLight.self, motion(schedule: schedule, active: false))
        #expect(MotionWords.nowPlan(between, keys: days, mode: .eachDay, now: saturdayNight, calendar: calendar) == "sat")
        // A plan flatd names that the shown schedule doesn't have (a mode change being asked): today's in the new mode.
        let everyDay = try Flat.decode(MotionLight.self, motion())
        #expect(MotionWords.nowPlan(everyDay, keys: ["weekdays", "weekend"], mode: .weekdaysWeekend, now: saturdayNight,
                                    calendar: calendar) == "weekend")
        #expect(MotionWords.nowPlan(everyDay, keys: [], mode: nil, now: saturdayNight, calendar: calendar) == nil)
    }

    @Test func homesMotionLinkSaysWhatTheMotionLightDoesNow() throws {
        func link(_ object: [String: Any], _ language: AppLanguage = .english) throws -> String? {
            MotionWords.linkValue(try Flat.decode(MotionLight.self, object), timeZone: .gmt, language: language)
        }
        #expect(try link(motion()) == "Evening until 21:00")
        #expect(try link(motion(), .german) == "Evening bis 21:00")
        #expect(try link(motion(active: false)) == "Off until 17:00")
        #expect(try link(motion(active: false), .german) == "Aus bis 17:00")
        #expect(try link(motion(enabled: false)) == "Off")
        #expect(try link(motion(enabled: false), .german) == "Aus")
        var quiet = evening
        quiet.motion = false
        let withoutMotion = MotionLight.Schedule(mode: .everyDay, plans: ["every_day": [quiet, night]])
        #expect(try link(motion(schedule: withoutMotion)) == "Off until 21:00")
        #expect(try link(motion(schedule: withoutMotion), .german) == "Aus bis 21:00")
        var broken = try motion()
        broken["error"] = "The stored schedule could not be read"
        #expect(try link(broken) == "Problem")
        var unknown = try motion()
        unknown["now"] = ["plan": "every_day", "phase": 5, "until": "2026-12-01T21:00:00Z"]
        #expect(try link(unknown) == nil)
    }

    @Test func nowCardsTitleWaitAndPhaseSummary() throws {
        let active = try Flat.decode(MotionLight.self, motion())
        let between = try Flat.decode(MotionLight.self, motion(active: false))
        #expect(MotionWords.nowTitle(active, language: .english) == "Evening")
        #expect(MotionWords.nowWait(active, timeZone: .gmt, language: .english) == nil)
        #expect(MotionWords.nowTitle(between, language: .english) == "Between phases")
        #expect(MotionWords.nowTitle(between, language: .german) == "Zwischen Phasen")
        #expect(MotionWords.nowWait(between, timeZone: .gmt, language: .english) == "Motion does nothing until 17:00")
        #expect(MotionWords.nowWait(between, timeZone: .gmt, language: .german) == "Bewegung schaltet erst ab 17:00")
        var quiet = night
        quiet.motion = false
        #expect(MotionWords.phaseSummary(evening, language: .english) == "Evening · 17:00–21:00 · 10\u{202F}% · stays on for 30 s")
        #expect(MotionWords.phaseSummary(quiet, language: .english) == "Night · 21:00–06:00 · Motion off")
        #expect(MotionWords.phaseSummary(quiet, language: .german) == "Night · 21:00–06:00 · Bewegung aus")
    }

    @Test func aPastMomentShowsItsDateOnlyBeforeToday() throws {
        let now = try #require(FlatdDate.parse("2026-12-05T12:00:00Z"))
        let earlier = now.addingTimeInterval(-3600)
        let today = FlatWords.moment(earlier, now: now, language: .english)
        #expect(!today.isEmpty)
        #expect(FlatWords.lastSeen(earlier, now: now, language: .english) == "Last seen " + today)
        let days = FlatWords.moment(now.addingTimeInterval(-3 * 86400), now: now, language: .english)
        #expect(days.count > today.count)
    }
}
