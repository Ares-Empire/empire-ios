import Foundation
import Testing
@testable import Arestia

@MainActor
struct ClimateWordsTests {
    @Test func temperaturesAndTileTextInBothLanguages() throws {
        let sensors = try Flat.devices([
            ["id": "ht:sample", "kind": "ht", "state": ["temp_c": 18.7, "online": true]],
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
            ["id": "ht:sample", "kind": "ht", "state": ["temp_c": 18.7, "online": false]],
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
}
