import Foundation
import Testing
@testable import Arestia

struct AlarmDecodingTests {
    @Test func stateWordsAndMissingOptionalFields() throws {
        let cases: [(String, FlatAlarm.State)] = [
            ("off", .off), ("exiting", .exiting), ("armed", .armed), ("entry", .entry),
            ("alarm", .alarm), ("maintenance", .unknown("maintenance"))
        ]
        for (word, state) in cases {
            let alarm = try Flat.decode(FlatAlarm.self, ["state": word])
            #expect(alarm.state == state)
            #expect(alarm.since == nil)
            #expect(alarm.deadline == nil)
            #expect(alarm.cause == nil)
            #expect(alarm.report.ok == nil)
        }
    }

    @Test func pythonTimestampsAndCauseInFlatdsShape() throws {
        let alarm = try Flat.decode(FlatAlarm.self, [
            "state": "entry",
            "since": "2026-01-01T00:00:00.123456+00:00",
            "deadline": "2026-01-01T00:01:30.654321+00:00",
            "cause": ["device": "contact:door_1", "label": "Side door", "at": "2026-01-01T00:00:00.123456+00:00"],
            "report": ["ok": false]
        ])
        let midnight = Date(timeIntervalSince1970: 1_767_225_600)
        #expect(abs(try #require(alarm.since).timeIntervalSince(midnight) - 0.123456) < 0.001)
        #expect(abs(try #require(alarm.deadline).timeIntervalSince(midnight) - 90.654321) < 0.001)
        let cause = try #require(alarm.cause)
        #expect(cause.id == "contact:door_1")
        #expect(cause.label == "Side door")
        #expect(cause.at == alarm.since)
        #expect(alarm.report.ok == false)
    }

    @Test func causeAsAnIDOrAnObjectWithAlternateKeys() throws {
        let byID = try Flat.decode(FlatAlarm.self, ["state": "entry", "cause": "contact:door_1"])
        #expect(byID.cause == .init(id: "contact:door_1"))

        let byObject = try Flat.decode(FlatAlarm.self, [
            "state": "alarm",
            "cause": ["id": "contact:door_2", "name": "Patio door", "time": "2026-01-01T00:00:05Z"]
        ])
        #expect(byObject.cause == .init(id: "contact:door_2", label: "Patio door",
                                        at: Date(timeIntervalSince1970: 1_767_225_605)))
    }

    @Test func unreadableItemsDoNotHideTheRestOfEitherList() throws {
        let alarm = try Flat.decode(FlatAlarm.self, [
            "state": "armed",
            "unwatched": ["contact:door_1", 42, ["device": "contact:door_2", "why": "open"]],
            "trouble": [["device": "contact:door_3", "label": "Side door", "since": "2026-01-01T00:00:00Z"],
                        NSNull(), "contact:door_4"] as [Any]
        ])
        #expect(alarm.unwatched == [.init(id: "contact:door_1"), .init(id: "contact:door_2", reason: "open")])
        #expect(alarm.trouble == [
            .init(id: "contact:door_3", label: "Side door", at: Date(timeIntervalSince1970: 1_767_225_600)),
            .init(id: "contact:door_4")
        ])
    }

    @Test func snapshotsDistinguishAbsentAlarmFromUnknownState() {
        let missing = FlatEvent.decode(Data(#"{"type":"snapshot","devices":[]}"#.utf8))
        let disabled = FlatEvent.decode(Data(#"{"type":"snapshot","devices":[],"alarm":null}"#.utf8))
        let unreadable = FlatEvent.decode(Data(#"{"type":"snapshot","devices":[],"alarm":{}}"#.utf8))
        #expect(missing == .snapshot(devices: [], modes: nil, alarm: .absent))
        #expect(disabled == .snapshot(devices: [], modes: nil, alarm: .absent))
        guard case let .snapshot(_, _, _, .present(alarm)) = unreadable,
              case .unknown = alarm.state else {
            Issue.record("An unreadable alarm in a snapshot should show an unknown state.")
            return
        }
    }

    @Test func alarmEventsReadBothShapes() {
        let expected = FlatEvent.alarm(FlatAlarm(state: .entry, cause: .init(id: "contact:door_1"), reportOK: nil))
        #expect(FlatEvent.decode(Data(#"{"type":"alarm","alarm":{"state":"entry","cause":"contact:door_1"}}"#.utf8)) == expected)
        #expect(FlatEvent.decode(Data(#"{"type":"alarm","state":"entry","cause":"contact:door_1"}"#.utf8)) == expected)
    }

    @Test func alarmEventWithoutStateIsIgnored() {
        #expect(FlatEvent.decode(Data(#"{"type":"alarm","cause":"contact:door_1"}"#.utf8)) == .other)
        #expect(FlatEvent.decode(Data(#"{"type":"alarm","alarm":{"cause":"contact:door_1"}}"#.utf8)) == .other)
        #expect(FlatEvent.decode(Data(#"{"type":"alarm","alarm":{"state":7}}"#.utf8)) == .other)
        // A state word this app does not know is still news: shown as unknown.
        #expect(FlatEvent.decode(Data(#"{"type":"alarm","alarm":{"state":"maintenance"}}"#.utf8))
                == .alarm(FlatAlarm(state: .unknown("maintenance"), reportOK: nil)))
    }

    /// Review #9: flatd marks a cause from a gap in the door's packets with `note: "missed packets"`.
    @Test func aPacketGapCauseIsReadLeniently() throws {
        let alarm = try Flat.decode(FlatAlarm.self, [
            "state": "entry",
            "cause": ["device": "contact:door_1", "label": "Side door", "at": "2026-01-01T00:00:00Z",
                      "note": "missed packets"]
        ])
        let cause = try #require(alarm.cause)
        #expect(cause.note == "missed packets")
        #expect(cause.isPacketGap)
        #expect(FlatAlarm.Item(id: "contact:door_1", reason: "Missed packets").isPacketGap)
        #expect(FlatAlarm.Item(id: "contact:door_1", note: "packet gap").isPacketGap)
        #expect(!FlatAlarm.Item(id: "contact:door_1", note: "tamper").isPacketGap)
        #expect(!FlatAlarm.Item(id: "contact:door_1").isPacketGap)
        let odd = try Flat.decode(FlatAlarm.self, ["state": "alarm", "cause": ["device": "contact:door_1", "note": 3]])
        #expect(odd.cause == .init(id: "contact:door_1"))
    }
}
