import Foundation
import Testing
@testable import Arestia

@MainActor
struct ClimateWordsTests {
    @Test func temperaturesAndTileTextInBothLanguages() throws {
        let sensors = try Flat.devices([
            ["id": "ht:sample", "kind": "ht", "state": ["temp_c": 18.7, "online": true, "movable": false]],
        ])
        let flat = try #require(FlatTemperature(sensors))
        #expect(ClimateWords.target(4, language: .english) == "Off")
        #expect(ClimateWords.target(4, language: .german) == "Aus")
        #expect(ClimateWords.temperatureTileTitle(language: .english) == "Temperature")
        #expect(ClimateWords.temperatureTileTitle(language: .german) == "Temperatur")
        #expect(ClimateWords.temperatureTileShortTitle(language: .english) == "Temp.")
        #expect(ClimateWords.temperatureTileShortTitle(language: .german) == "Temp.")
        #expect(ClimateWords.number(flat.celsius, language: .english) == "18.7")
        #expect(ClimateWords.number(flat.celsius, language: .german) == "18,7")
        #expect(ClimateWords.temperatureTileLabel(flat, language: .english) == "Temperature, 18.7\u{202F}°C")
        #expect(ClimateWords.temperatureTileLabel(flat, language: .german) == "Temperatur, 18,7\u{202F}°C")
    }

    /// Sensors but none reporting: VoiceOver still says what the tile is (the visible title is replaced by the label).
    @Test func temperatureTileLabelWithoutAReadingNamesTheTile() throws {
        let sensors = try Flat.devices([
            ["id": "ht:sample", "kind": "ht", "state": ["temp_c": 18.7, "online": false, "movable": false]],
        ])
        #expect(FlatTemperature(sensors) == nil)
        #expect(ClimateWords.temperatureTileLabel(FlatTemperature(sensors), language: .english)
                == "Temperature, no place reporting")
        #expect(ClimateWords.temperatureTileLabel(nil, language: .german) == "Temperatur, kein Ort meldet sich")
    }

    @Test func placeLinesAndOpenCountInBothLanguages() throws {
        let seen = try #require(FlatdDate.parse("2026-03-16T08:30:10Z"))
        let sensor = try Flat.decode(Device.self, ["id": "ht:sample", "kind": "ht", "state": [
            "online": false, "room": NSNull(), "movable": true, "last_seen": "2026-03-16T08:30:10Z",
        ]])
        let englishTime = FlatWords.moment(seen, now: seen, language: .english)
        let germanTime = FlatWords.moment(seen, now: seen, language: .german)
        #expect(ClimateWords.placeLine(sensor, now: seen, language: .english) ==
                "Not placed · Offline · last seen " + englishTime)
        #expect(ClimateWords.placeLine(sensor, now: seen, language: .german) ==
                "Nicht platziert · Offline · zuletzt gesehen " + germanTime)

        let contacts = try Flat.devices([
            ["id": "contact:test_a", "kind": "contact", "state": ["online": true, "open": true]],
            ["id": "contact:test_b", "kind": "contact", "state": ["online": true, "open": true]],
            ["id": "contact:test_c", "kind": "contact", "state": ["online": false, "open": true]],
            ["id": "contact:test_d", "kind": "contact", "state": ["online": true, "open": false]],
        ])
        #expect(ClimateWords.openCount(contacts, language: .english) == "2 open")
        #expect(ClimateWords.openCount(contacts, language: .german) == "2 offen")
        #expect(ClimateWords.openCount(Array(contacts.suffix(2)), language: .english) == nil)
    }

    @Test func thermostatStatusPrioritizesOfflineSendingPendingAndOff() {
        let now = Date()
        let cases: [([String: JSONValue], Double?, String, String)] = [
            (["online": .bool(false), "pending_target_c": .number(22)], 21, "Offline", "Offline"),
            (["online": .bool(true), "pending_target_c": .number(22)], 21.3,
             "Sending 21.3\u{202F}°C…", "Sende 21,3\u{202F}°C…"),
            (["online": .bool(true), "pending_target_c": .number(22), "target_c": .number(4)], nil,
             "Setting to 22.0\u{202F}°C…", "Stelle auf 22,0\u{202F}°C…"),
            (["online": .bool(true), "target_c": .number(4), "valve_pct": .number(25)], nil,
             "Off · frost protection", "Aus · Frostschutz"),
            (["online": .bool(true), "target_c": .number(21), "valve_pct": .number(0)], nil,
             "Valve closed", "Ventil zu"),
        ]
        for (fields, sending, english, german) in cases {
            let state = DeviceState(fields: fields)
            #expect(ClimateWords.thermostatStatus(state, sending: sending, now: now, language: .english) == english)
            #expect(ClimateWords.thermostatStatus(state, sending: sending, now: now, language: .german) == german)
        }
    }

    @Test func anOfflineDoorWithALastReadingSaysOfflineInBothLanguages() {
        for leaf in ["closed", "tilted", "open"] {
            let offline = DeviceState(fields: ["online": .bool(false), "leaf": .string(leaf)])
            #expect(ClimateWords.leaf(offline, language: .english) == "Offline")
            #expect(ClimateWords.leaf(offline, language: .german) == "Offline")
        }
    }

    /// The climate kinds without flatd's `online` are not shown as live (Codex's review of PR40, finding 6).
    @Test func climateDevicesWithoutOnlineAreNotLive() throws {
        let now = Date()
        let partial = DeviceState(fields: ["pending_target_c": .number(22), "valve_pct": .number(40),
                                           "open": .bool(true), "leaf": .string("open")])
        #expect(ClimateWords.thermostatStatus(partial, sending: 21, now: now, language: .english) == "Offline")
        #expect(!ClimateWords.thermostatIsActive(partial, sending: 21))
        #expect(ClimateWords.leaf(partial, language: .english) == "Offline")
        #expect(ClimateWords.leaf(partial, language: .german) == "Offline")
        let contacts = try Flat.devices([
            ["id": "contact:test_a", "kind": "contact", "state": ["open": true, "leaf": "open"]],
            ["id": "contact:test_b", "kind": "contact", "state": ["online": true, "open": true]],
        ])
        #expect(ClimateWords.openCount(contacts, language: .english) == "1 open")
        let sensor = try Flat.decode(Device.self, ["id": "ht:sample", "kind": "ht", "state": ["temp_c": 20.1]])
        #expect(ClimateWords.placeLine(sensor, now: now, language: .english) == "Offline · never seen")
        #expect(ClimateWords.placeLine(sensor, now: now, language: .german) == "Offline · nie gesehen")
    }

    /// The row's line after flatd gave up on a target (Codex's review of PR40, finding 5).
    @Test func targetNotTakenInBothLanguages() {
        let cases: [(TargetNotTaken, String, String)] = [
            (TargetNotTaken(asked: 24, still: 19), "Didn't take 24.0\u{202F}°C · still 19.0\u{202F}°C",
             "24,0\u{202F}°C nicht übernommen · noch 19,0\u{202F}°C"),
            (TargetNotTaken(asked: 24, still: nil), "Didn't take 24.0\u{202F}°C",
             "24,0\u{202F}°C nicht übernommen"),
            (TargetNotTaken(asked: 4, still: 19), "Didn't turn off · still 19.0\u{202F}°C",
             "Nicht ausgeschaltet · noch 19,0\u{202F}°C"),
            (TargetNotTaken(asked: 4, still: nil), "Didn't turn off", "Nicht ausgeschaltet"),
            (TargetNotTaken(asked: 21, still: 4), "Didn't take 21.0\u{202F}°C · still off",
             "21,0\u{202F}°C nicht übernommen · noch aus"),
        ]
        for (notTaken, english, german) in cases {
            #expect(ClimateWords.targetNotTaken(notTaken, language: .english) == english)
            #expect(ClimateWords.targetNotTaken(notTaken, language: .german) == german)
        }
    }

    @Test func flatRuleNamesTheCommonRoomOrCountsThePlaces() throws {
        let sensors = try Flat.devices([
            ["id": "ht:test_a", "kind": "ht", "room": "living",
             "state": ["temp_c": 20, "online": true, "counts_for_flat": true]],
            ["id": "ht:test_b", "kind": "ht", "room": "hall",
             "state": ["temp_c": 21, "online": true, "counts_for_flat": true]],
        ])
        let living = FlatTemperature(Array(sensors.prefix(1)))
        #expect(ClimateWords.flatRule(living, language: .english) == "Mean of the living-room sensors")
        #expect(ClimateWords.flatRule(living, language: .german) == "Mittelwert der Wohnzimmer-Sensoren")
        let hall = FlatTemperature(Array(sensors.suffix(1)))
        #expect(ClimateWords.flatRule(hall, language: .english) == "Mean of sensors in Hall")
        #expect(ClimateWords.flatRule(hall, language: .german) == "Mittelwert der Sensoren (Flur)")
        #expect(ClimateWords.flatRule(FlatTemperature(sensors), language: .english) == "Mean of 2 places")
        #expect(ClimateWords.flatRule(nil, language: .english) == "No place reporting")
        #expect(ClimateWords.placeGroup(nil, language: .english) == "Not placed")
        #expect(ClimateWords.placeGroup("hall", language: .german) == "Flur")
    }

    /// VoiceOver hears what Home's flat temperature row shows (Codex's review of PR40, finding 7).
    @Test func flatTemperatureValueCarriesTheReadingOfflineAndBattery() throws {
        let sensors = try Flat.devices([
            ["id": "ht:test_a", "kind": "ht", "state": ["temp_c": 20, "online": true, "movable": false]],
            ["id": "ht:test_b", "kind": "ht", "state": ["temp_c": 20.2, "online": true, "movable": false]],
        ])
        let flat = FlatTemperature(sensors)
        #expect(ClimateWords.flatTemperatureValue(flat, offline: 1, lowBattery: ["Bed"], language: .english)
                == "20.1\u{202F}°C, Mean of 2 places · 1 offline, Battery low: Bed")
        #expect(ClimateWords.flatTemperatureValue(flat, offline: 1, lowBattery: ["Bed"], language: .german)
                == "20,1\u{202F}°C, Mittel aus 2 Orten · 1 offline, Batterie schwach: Bed")
        #expect(ClimateWords.flatTemperatureValue(nil, offline: 0, lowBattery: [], language: .english)
                == "No place reporting")
    }
}
