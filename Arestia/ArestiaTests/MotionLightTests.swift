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
        guard case let .snapshot(_, _, missing, _) = legacy else { Issue.record("Expected snapshot"); return }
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
        #expect(MotionWords.nowLine(active, timeZone: .gmt, language: .english)
                == "Evening · 17:00–21:00 · 10\u{202F}% · stays on for 30 s · only when dark")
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
        // Every day: a phase crossing midnight runs to 24, and its morning part starts the same bar as a piece of its
        // own (the day before has the same plan), so no end label.
        let daily = MotionLight.Schedule(mode: .everyDay, plans: ["every_day": [evening, night]])
        #expect(MotionWords.segments(daily, plan: "every_day") == [
            .init(plan: "every_day", phase: 1, start: 0, end: 360, carriesOver: true),
            .init(plan: "every_day", phase: 0, start: 1020, end: 1260),
            .init(plan: "every_day", phase: 1, start: 1260, end: 1440),
        ])
        // Ending at midnight has no morning part; a broken or empty phase has no piece, and the others keep their index.
        var late = night
        late.to = "00:00"
        var broken = evening
        broken.from = "25:00"
        var empty = evening
        empty.to = empty.from
        let odd = MotionLight.Schedule(mode: .everyDay, plans: ["every_day": [broken, late, empty, evening]])
        #expect(MotionWords.segments(odd, plan: "every_day") == [
            .init(plan: "every_day", phase: 3, start: 1020, end: 1260),
            .init(plan: "every_day", phase: 1, start: 1260, end: 1440),
        ])
        let pieces = MotionWords.segments(daily, plan: "every_day")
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

    @Test func nowIsMarkedOnTodaysBarInTheMorningPartOfTheNightBefore() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let saturdayNight = try #require(FlatdDate.parse("2026-12-12T00:40:00Z"))
        let days = MotionLight.Schedule.Mode.eachDay.planKeys
        let schedule = MotionLight.Schedule(mode: .eachDay, plans: Dictionary(uniqueKeysWithValues: days.map { ($0, [night]) }))
        // Friday's night still runs at 00:40 on Saturday (flatd: plan fri, phase 0): the screen opens on Saturday, and
        // the mark sits in Saturday's morning part, which is Friday's night, as on the Now card.
        #expect(MotionWords.shownPlan(chosen: nil, keys: days, mode: .eachDay, now: saturdayNight, calendar: calendar) == "sat")
        let minute = try #require(MotionWords.nowMinute(on: "sat", mode: .eachDay, now: saturdayNight, calendar: calendar))
        #expect(minute == 40)
        let marked = MotionWords.segments(schedule, plan: "sat").filter { $0.start <= minute && minute < $0.end }
        #expect(marked == [.init(plan: "fri", phase: 0, start: 0, end: 360, carriesOver: true)])
        #expect(MotionWords.nowMinute(on: "fri", mode: .eachDay, now: saturdayNight, calendar: calendar) == nil)
        // Every day: the same bar, in its morning part.
        #expect(MotionWords.nowMinute(on: "every_day", mode: .everyDay, now: saturdayNight, calendar: calendar) == 40)
        // A day the shown schedule doesn't have (a mode change being asked): today's in the new mode.
        #expect(MotionWords.shownPlan(chosen: "fri", keys: ["weekdays", "weekend"], mode: .weekdaysWeekend,
                                      now: saturdayNight, calendar: calendar) == "weekend")
        // A read-only schedule in a mode the app doesn't know: its first plan, and no mark.
        #expect(MotionWords.shownPlan(chosen: nil, keys: ["a", "b"], mode: nil, now: saturdayNight, calendar: calendar) == "a")
        #expect(MotionWords.nowMinute(on: "a", mode: nil, now: saturdayNight, calendar: calendar) == nil)
        #expect(MotionWords.shownPlan(chosen: nil, keys: [], mode: nil, now: saturdayNight, calendar: calendar) == nil)
    }

    @Test func theDayShownAndTheMarkOfNowMoveTogetherAtMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        // 2026-12-07 is a Monday; 2026-12-11 a Friday.
        let mondayLate = try #require(FlatdDate.parse("2026-12-07T23:59:00Z"))
        let tuesday = try #require(FlatdDate.parse("2026-12-08T00:00:00Z"))
        let days = MotionLight.Schedule.Mode.eachDay.planKeys
        func shown(_ chosen: String?, _ now: Date) -> String? {
            MotionWords.shownPlan(chosen: chosen, keys: days, mode: .eachDay, now: now, calendar: calendar)
        }
        func mark(_ plan: String, _ now: Date, _ mode: MotionLight.Schedule.Mode = .eachDay) -> Int? {
            MotionWords.nowMinute(on: plan, mode: mode, now: now, calendar: calendar)
        }
        #expect(shown(nil, mondayLate) == "mon")
        #expect(mark("mon", mondayLate) == 1439)
        // One tick later, by the clock alone: Tuesday's bar, at its start.
        #expect(shown(nil, tuesday) == "tue")
        #expect(mark("tue", tuesday) == 0)
        #expect(mark("mon", tuesday) == nil)
        // A day picked stays picked; its bar has no mark once it is no longer today.
        #expect(shown("mon", tuesday) == "mon")
        // Weekdays & weekend: Friday night to Saturday.
        let fridayLate = try #require(FlatdDate.parse("2026-12-11T23:59:00Z"))
        let saturday = try #require(FlatdDate.parse("2026-12-12T00:00:00Z"))
        #expect(mark("weekdays", fridayLate, .weekdaysWeekend) == 1439)
        #expect(mark("weekdays", saturday, .weekdaysWeekend) == nil)
        #expect(mark("weekend", saturday, .weekdaysWeekend) == 0)
        // Every day: the same bar, back to its start.
        #expect(mark("every_day", mondayLate, .everyDay) == 1439)
        #expect(mark("every_day", tuesday, .everyDay) == 0)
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
        // "Only when dark" is said, as the moon shows it.
        #expect(MotionWords.phaseSummary(evening, language: .english)
                == "Evening · 17:00–21:00 · 10\u{202F}% · stays on for 30 s · only when dark")
        #expect(MotionWords.phaseSummary(evening, language: .german)
                == "Evening · 17:00–21:00 · 10\u{202F}% · leuchtet 30 s nach · nur bei Dunkelheit")
        #expect(MotionWords.phaseSummary(night, language: .english) == "Night · 21:00–06:00 · 1\u{202F}% · stays on for 15 s")
        #expect(MotionWords.phaseSummary(quiet, language: .english) == "Night · 21:00–06:00 · Motion off")
        #expect(MotionWords.phaseSummary(quiet, language: .german) == "Night · 21:00–06:00 · Bewegung aus")
    }

    // MARK: the 24-hour bar's morning, taps and summary (379d2)

    /// Sunday 22:00–01:00; Monday 01:00–03:00 and 22:00–06:00 (flatd accepts it: Monday is checked against Sunday's
    /// night, Tuesday against Monday's).
    private func sundayAndMonday() -> (MotionLight.Schedule, sundayNight: MotionLight.Phase) {
        let sundayNight = MotionLight.Phase(name: "Late", from: "22:00", to: "01:00", motion: true,
                                            brightness: 5, stayOn: 30, onlyWhenDark: false)
        let early = MotionLight.Phase(name: "Early", from: "01:00", to: "03:00", motion: true,
                                      brightness: 3, stayOn: 15, onlyWhenDark: false)
        var mondayNight = night
        mondayNight.from = "22:00"
        var plans = Dictionary(uniqueKeysWithValues: MotionLight.Schedule.days.map { ($0, [MotionLight.Phase]()) })
        plans["sun"] = [sundayNight]
        plans["mon"] = [early, mondayNight]
        return (MotionLight.Schedule(mode: .eachDay, plans: plans), sundayNight)
    }

    @Test func eachDaysBarTakesItsMorningFromTheDayBefore() throws {
        let (schedule, sundayNight) = sundayAndMonday()
        // Monday's bar: Sunday's tail, then Monday's own phases; Monday's night says where it ends, as Tuesday's
        // morning holds the rest.
        let monday = MotionWords.segments(schedule, plan: "mon")
        #expect(monday == [
            .init(plan: "sun", phase: 0, start: 0, end: 60, carriesOver: true),
            .init(plan: "mon", phase: 0, start: 60, end: 180),
            .init(plan: "mon", phase: 1, start: 1320, end: 1440, endsNextDay: "06:00"),
        ])
        #expect(MotionWords.segments(schedule, plan: "tue") == [
            .init(plan: "mon", phase: 1, start: 0, end: 360, carriesOver: true),
        ])
        // Sunday's morning would be Saturday's night (none here); its own night ends at 01:00 on Monday.
        #expect(MotionWords.segments(schedule, plan: "sun") == [
            .init(plan: "sun", phase: 0, start: 1320, end: 1440, endsNextDay: "01:00"),
        ])
        // The tail opens Sunday's phase, in Sunday's plan.
        let tail = try #require(monday.first)
        let light = try Flat.decode(MotionLight.self, motion(schedule: schedule, active: false))
        let editor = PhaseEditor(light: light, plan: tail.plan, index: tail.phase, revision: 4)
        #expect(editor.plan == "sun")
        #expect(editor.index == 0)
        #expect(editor.phase == sundayNight)
        // A morning part never lies over a phase of the day's own (flatd checks each day against the night before).
        for day in MotionLight.Schedule.days {
            let pieces = MotionWords.segments(schedule, plan: day)
            for morning in pieces where morning.carriesOver {
                for own in pieces where !own.carriesOver {
                    #expect(morning.end <= own.start || own.end <= morning.start, "\(day): \(morning.id) over \(own.id)")
                }
            }
        }
    }

    @Test func weekdaysAndWeekendHaveNoMorningPartButAnEndLabel() {
        let late = MotionLight.Phase(name: "Late", from: "23:00", to: "02:00", motion: false,
                                     brightness: 1, stayOn: 0, onlyWhenDark: false)
        let schedule = MotionLight.Schedule(mode: .weekdaysWeekend, plans: ["weekdays": [evening, night], "weekend": [late]])
        // Monday follows the weekend and Friday's night runs into Saturday: a bar for several days has no one morning.
        #expect(MotionWords.segments(schedule, plan: "weekdays") == [
            .init(plan: "weekdays", phase: 0, start: 1020, end: 1260),
            .init(plan: "weekdays", phase: 1, start: 1260, end: 1440, endsNextDay: "06:00"),
        ])
        #expect(MotionWords.segments(schedule, plan: "weekend") == [
            .init(plan: "weekend", phase: 0, start: 1380, end: 1440, endsNextDay: "02:00"),
        ])
        #expect(MotionWords.morningPlan(before: "weekend", mode: .weekdaysWeekend) == nil)
        #expect(MotionWords.morningPlan(before: "mon", mode: .eachDay) == "sun")
        #expect(MotionWords.morningPlan(before: "sun", mode: .eachDay) == "sat")
        #expect(MotionWords.morningPlan(before: "every_day", mode: .everyDay) == "every_day")
        #expect(MotionWords.morningPlan(before: "every_day", mode: nil) == nil)
    }

    @Test func eachSegmentsTapAreaStaysClearOfItsNeighbours() {
        let width: CGFloat = 333
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.001 }
        func tapped(_ x: CGFloat, _ hits: [PhaseBarLayout.Span]) -> Int? {
            hits.firstIndex { $0.lower <= x && x < $0.upper }
        }
        // Two 20-minute phases side by side (the review's case): each opens itself, split at the midpoint between them,
        // and each still widens into the free space on its far side.
        let pair = [PhaseBarLayout.visible(start: 600, end: 620, width: width),
                    PhaseBarLayout.visible(start: 620, end: 640, width: width)]
        let pairHits = PhaseBarLayout.hitSpans(pair, width: width)
        #expect(near(pairHits[0].upper, pairHits[1].lower))
        #expect(near(pairHits[0].upper, (pair[0].upper + pair[1].lower) / 2))
        #expect(near(pairHits[0].lower, pair[0].center - 22))
        #expect(near(pairHits[1].upper, pair[1].center + 22))
        for index in pair.indices {
            #expect(tapped(pair[index].center, pairHits) == index)
            #expect(pairHits[index].lower <= pair[index].lower && pair[index].upper <= pairHits[index].upper)
        }
        // A short phase alone gets 44 pt around its middle; at the bar's start it stops at the edge.
        let lone = PhaseBarLayout.visible(start: 720, end: 740, width: width)
        let loneHit = PhaseBarLayout.hitSpans([lone], width: width)[0]
        #expect(near(loneHit.width, 44))
        #expect(near(loneHit.center, lone.center))
        let first = PhaseBarLayout.visible(start: 0, end: 20, width: width)
        let firstHit = PhaseBarLayout.hitSpans([first], width: width)[0]
        #expect(firstHit.lower == 0)
        #expect(near(firstHit.upper, first.center + 22))
        let last = PhaseBarLayout.visible(start: 1420, end: 1440, width: width)
        #expect(PhaseBarLayout.hitSpans([last], width: width)[0].upper == width)
        // A long phase answers on its own span only; a short neighbour widens up to the midpoint and no further.
        let long = PhaseBarLayout.visible(start: 1020, end: 1260, width: width)
        let short = PhaseBarLayout.visible(start: 1260, end: 1275, width: width)
        let hits = PhaseBarLayout.hitSpans([long, short], width: width)
        #expect(near(hits[0].lower, long.lower) && near(hits[0].upper, long.upper))
        #expect(near(hits[1].lower, (long.upper + short.lower) / 2))
        #expect(near(hits[1].upper, short.center + 22))
        #expect(tapped(long.upper - 1, hits) == 0)
        #expect(tapped(short.center, hits) == 1)
        // Every phase in a crowded bar opens itself where it is drawn, and no two tap areas overlap.
        let crowded = [(0, 60), (60, 70), (70, 80), (80, 200), (1320, 1330), (1330, 1440)]
            .map { PhaseBarLayout.visible(start: $0.0, end: $0.1, width: width) }
        let crowdedHits = PhaseBarLayout.hitSpans(crowded, width: width)
        for index in crowded.indices {
            #expect(tapped(crowded[index].center, crowdedHits) == index)
            if index > 0 { #expect(crowdedHits[index - 1].upper <= crowdedHits[index].lower + 0.001) }
        }
        // Pieces of a minute (the fix check's case: Sunday 22:00–00:01 shown as Monday's morning part, then Monday
        // 00:01–00:02): widened to stay visible they would overlap. Drawn apart and inside the bar, and every tap area
        // holds its own drawn span, so what is drawn under the finger is what opens.
        for pieces in [[(0, 1), (1, 2)], [(0, 1), (1, 2), (2, 3), (1439, 1440)], [(600, 601), (601, 602), (602, 900)]] {
            let drawn = PhaseBarLayout.drawn(pieces.map { (start: $0.0, end: $0.1) }, width: width)
            let drawnHits = PhaseBarLayout.hitSpans(drawn, width: width)
            for index in drawn.indices {
                #expect(drawn[index].lower >= 0 && drawn[index].upper <= width)
                #expect(drawn[index].lower <= drawn[index].upper)
                if index > 0 { #expect(drawn[index - 1].upper <= drawn[index].lower) }
                #expect(drawnHits[index].lower <= drawn[index].lower && drawn[index].upper <= drawnHits[index].upper)
                if drawn[index].width > 0 { #expect(tapped(drawn[index].center, drawnHits) == index) }
            }
        }
        // Longer pieces are drawn exactly as `visible` draws them.
        let ordinary = [(0, 60), (80, 200), (1320, 1440)]
        #expect(PhaseBarLayout.drawn(ordinary.map { (start: $0.0, end: $0.1) }, width: width)
                == ordinary.map { PhaseBarLayout.visible(start: $0.0, end: $0.1, width: width) })
        // Overlapping spans (a refused schedule shown during a mode change) never give a negative width.
        let overlapping = [PhaseBarLayout.visible(start: 0, end: 360, width: width),
                           PhaseBarLayout.visible(start: 60, end: 180, width: width)]
        #expect(PhaseBarLayout.hitSpans(overlapping, width: width).allSatisfy { $0.width >= 0 })
    }

    @Test func theBarIsSpokenAsOneSummary() {
        let (schedule, _) = sundayAndMonday()
        let monday = MotionWords.segments(schedule, plan: "mon")
        #expect(MotionWords.barSummary(monday, in: schedule, nowMinute: 30, language: .english)
                == "Now: Late, until 01:00, from the night before. Early, 01:00–03:00. Night, 22:00–06:00")
        #expect(MotionWords.barSummary(monday, in: schedule, nowMinute: 120, language: .english)
                == "Late, until 01:00, from the night before. Now: Early, 01:00–03:00. Night, 22:00–06:00")
        #expect(MotionWords.barSummary(monday, in: schedule, nowMinute: nil, language: .german)
                == "Late, bis 01:00, vom Vortag. Early, 01:00–03:00. Night, 22:00–06:00")
        #expect(MotionWords.barSummary(monday, in: schedule, nowMinute: 30, language: .german)
                == "Jetzt: Late, bis 01:00, vom Vortag. Early, 01:00–03:00. Night, 22:00–06:00")
        #expect(MotionWords.barSummary([], in: schedule, nowMinute: nil, language: .english) == "No phases")
        #expect(MotionWords.barSummary([], in: schedule, nowMinute: nil, language: .german) == "Keine Phasen")
    }

    // MARK: no line promises motion that won't come (379d2)

    /// The motion light between phases (or in phase `phase`), until `until`.
    private func motionLight(_ schedule: MotionLight.Schedule, phase: (String, Int)? = nil, until: String,
                       enabled: Bool = true) throws -> MotionLight {
        var object = try motion(schedule: schedule, enabled: enabled)
        object["now"] = ["plan": phase?.0 as Any? ?? NSNull(), "phase": phase?.1 as Any? ?? NSNull(), "until": until]
        return try Flat.decode(MotionLight.self, object)
    }

    @Test func untilIsSaidOnlyWhenAPhaseWithMotionStartsThen() throws {
        let off = try Flat.decode(Device.self, device()).state
        let date = try #require(FlatdDate.parse("2026-12-01T16:30:00Z"))
        func lines(_ light: MotionLight, _ language: AppLanguage) -> [String?] {
            [MotionWords.linkValue(light, timeZone: .gmt, language: language),
             MotionWords.nowWait(light, timeZone: .gmt, language: language),
             MotionWords.lightStatus(off, motion: light, now: date, timeZone: .gmt, language: language),
             MotionWords.nowLine(light, timeZone: .gmt, language: language)]
        }
        var quietEvening = evening
        quietEvening.motion = false
        let lateNight = MotionLight.Phase(name: "Late", from: "22:00", to: "06:00", motion: true,
                                          brightness: 1, stayOn: 15, onlyWhenDark: false)

        // Between phases, and the phase at 17:00 has motion: until 17:00.
        let comes = try motionLight(.init(mode: .everyDay, plans: ["every_day": [evening, night]]), until: "2026-12-01T17:00:00Z")
        #expect(lines(comes, .english) == ["Off until 17:00", "Motion does nothing until 17:00", "Off · motion from 17:00",
                                           "Between phases: motion does nothing until 17:00"])
        #expect(lines(comes, .german) == ["Aus bis 17:00", "Bewegung schaltet erst ab 17:00", "Aus · Bewegung ab 17:00",
                                          "Zwischen Phasen: Bewegung schaltet erst ab 17:00"])
        // Between phases, and the phase at 17:00 has motion off: only "Off", no wait line.
        let quiet = try motionLight(.init(mode: .everyDay, plans: ["every_day": [quietEvening, night]]),
                              until: "2026-12-01T17:00:00Z")
        #expect(lines(quiet, .english) == ["Off", nil, "Off", "Between phases"])
        #expect(lines(quiet, .german) == ["Aus", nil, "Aus", "Zwischen Phasen"])
        // In a phase without motion, followed at 21:00 by one with motion: until 21:00.
        let resumes = try motionLight(.init(mode: .everyDay, plans: ["every_day": [quietEvening, night]]),
                                phase: ("every_day", 0), until: "2026-12-01T21:00:00Z")
        #expect(MotionWords.linkValue(resumes, timeZone: .gmt, language: .english) == "Off until 21:00")
        #expect(MotionWords.linkValue(resumes, timeZone: .gmt, language: .german) == "Aus bis 21:00")
        // ... followed by nothing at 21:00 (the next phase starts at 22:00): "Off".
        let gap = try motionLight(.init(mode: .everyDay, plans: ["every_day": [quietEvening, lateNight]]),
                            phase: ("every_day", 0), until: "2026-12-01T21:00:00Z")
        #expect(MotionWords.linkValue(gap, timeZone: .gmt, language: .english) == "Off")
        #expect(MotionWords.linkValue(gap, timeZone: .gmt, language: .german) == "Aus")
        #expect(MotionWords.lightStatus(off, motion: gap, now: date, timeZone: .gmt, language: .english) == "Off · motion off")
        // Motion switched off: never a wait line.
        let disabled = try motionLight(.init(mode: .everyDay, plans: ["every_day": [evening, night]]),
                                 until: "2026-12-01T17:00:00Z", enabled: false)
        #expect(lines(disabled, .english) == ["Off", nil, "Off · motion off", "Between phases"])
        #expect(lines(disabled, .german) == ["Aus", nil, "Aus · Bewegung aus", "Zwischen Phasen"])
    }

    @Test func pastMidnightThePhaseThatStartsIsTomorrows() throws {
        // Monday 2026-12-07 at 23:00, between phases until 01:00 on Tuesday: Tuesday's plan says what starts then.
        let withMotion = MotionLight.Phase(name: "Early", from: "01:00", to: "03:00", motion: true,
                                           brightness: 3, stayOn: 15, onlyWhenDark: false)
        var withoutMotion = withMotion
        withoutMotion.motion = false
        func schedule(monday: MotionLight.Phase, tuesday: MotionLight.Phase) -> MotionLight.Schedule {
            var plans = Dictionary(uniqueKeysWithValues: MotionLight.Schedule.days.map { ($0, [MotionLight.Phase]()) })
            plans["mon"] = [monday]
            plans["tue"] = [tuesday]
            return MotionLight.Schedule(mode: .eachDay, plans: plans)
        }
        let until = "2026-12-08T01:00:00Z"
        let comes = try motionLight(schedule(monday: withoutMotion, tuesday: withMotion), until: until)
        #expect(MotionWords.linkValue(comes, timeZone: .gmt, language: .english) == "Off until 01:00")
        #expect(MotionWords.nowWait(comes, timeZone: .gmt, language: .german) == "Bewegung schaltet erst ab 01:00")
        let quiet = try motionLight(schedule(monday: withMotion, tuesday: withoutMotion), until: until)
        #expect(MotionWords.linkValue(quiet, timeZone: .gmt, language: .english) == "Off")
        #expect(MotionWords.nowWait(quiet, timeZone: .gmt, language: .english) == nil)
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
