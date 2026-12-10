import Foundation
import Testing
@testable import Arestia

struct AlarmWordsTests {
    private let door = FlatAlarm.Item(id: "contact:door_1")
    private func names(_ id: String) -> String? { id == door.id ? "Side door" : nil }

    @Test func countdownRoundsUpAndStopsAtZero() {
        let now = Date(timeIntervalSince1970: 1_767_225_600)
        for (seconds, expected) in [(75.0, "1:15"), (9.2, "0:10"), (0.0, "0:00"), (-10.0, "0:00")] {
            #expect(AlarmWords.countdown(until: now.addingTimeInterval(seconds), now: now) == expected)
        }
    }

    @Test func titlesShowTheLiveStateAndFallbacksInBothLanguages() throws {
        // Make the times local to the simulator, just as the card displays them.
        let calendar = Calendar(identifier: .gregorian)
        let armedAt = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 14, minute: 2)))
        let openedAt = armedAt.addingTimeInterval(60)
        let deadline = openedAt.addingTimeInterval(75)
        let trigger = FlatAlarm.Item(id: "contact:door_1", label: "Side door", at: openedAt)
        let titles: [(FlatAlarm, String, String)] = [
            (.init(state: .off), "Alarm system off", "Alarmanlage aus"),
            (.init(state: .exiting), "Arming: close the front door", "Scharf schalten: Wohnungstür schließen"),
            (.init(state: .armed, since: armedAt), "Armed since 14:02", "Scharf seit 14:02"),
            (.init(state: .armed), "Armed", "Scharf"),
            (.init(state: .entry, deadline: deadline, cause: door),
             "Side door opened: turn off within 1:15", "Side door geöffnet: ausschalten in 1:15"),
            (.init(state: .entry, cause: door), "Side door opened: turn off now", "Side door geöffnet: jetzt ausschalten"),
            (.init(state: .entry, deadline: deadline),
             "A door opened: turn off within 1:15", "Eine Tür geöffnet: ausschalten in 1:15"),
            (.init(state: .alarm, since: armedAt, cause: trigger), "ALARM 14:03: Side door", "ALARM 14:03: Side door"),
            (.init(state: .alarm, since: openedAt), "ALARM 14:03: A door", "ALARM 14:03: Eine Tür"),
            (.init(state: .alarm, cause: door), "ALARM: Side door", "ALARM: Side door"),
            (.init(state: .unknown("maintenance")), "Alarm: unknown", "Alarm: unbekannt")
        ]
        for (alarm, english, german) in titles {
            #expect(AlarmWords.title(alarm, live: true, names: names, now: openedAt, language: .english) == english)
            #expect(AlarmWords.title(alarm, live: true, names: names, now: openedAt, language: .german) == german)
            #expect(AlarmWords.title(alarm, live: false, names: names, now: openedAt, language: .english)
                    == "Alarm: unknown (no connection)")
            #expect(AlarmWords.title(alarm, live: false, names: names, now: openedAt, language: .german)
                    == "Alarm: unbekannt (keine Verbindung)")
        }
    }

    @Test func armedDetailsShowMissingCoverageAndReportingInBothLanguages() {
        let details: [(FlatAlarm, String?, String?)] = [
            (.init(state: .armed, unwatched: [door]), "Not watched: Side door", "Nicht überwacht: Side door"),
            (.init(state: .armed, reportOK: false), "No remote alerts", "Keine Meldung aufs iPhone"),
            (.init(state: .armed, unwatched: [door], reportOK: false),
             "Not watched: Side door\nNo remote alerts", "Nicht überwacht: Side door\nKeine Meldung aufs iPhone"),
            (.init(state: .armed), nil, nil),
            (.init(state: .armed, reportOK: nil), nil, nil),
            (.init(state: .entry, unwatched: [door], reportOK: false), nil, nil)
        ]
        for (alarm, english, german) in details {
            #expect(AlarmWords.armedDetails(alarm, names: names, language: .english) == english)
            #expect(AlarmWords.armedDetails(alarm, names: names, language: .german) == german)
        }
    }

    @Test func troubleNamesOfflineContactsInBothLanguages() {
        let patio = FlatAlarm.Item(id: "contact:door_2", label: "Patio door")
        for language in [AppLanguage.english, .german] {
            let troubled = FlatAlarm(state: .armed, trouble: [door, patio])
            #expect(AlarmWords.trouble(troubled, names: names, language: language) == "Offline: Side door, Patio door")
            #expect(AlarmWords.trouble(.init(state: .armed), names: names, language: language) == nil)
            #expect(AlarmWords.trouble(.init(state: .off, trouble: [door]), names: names, language: language) == nil)
        }
    }

    @Test func armAnywayNamesFlatdsReasonOrUsesTheDeviceStateInBothLanguages() {
        let side = FlatAlarm.Item(id: "contact:door_1", reason: "open")
        let patio = FlatAlarm.Item(id: "contact:door_2", label: "Patio door")
        let confirmation = AlarmArmConfirmation(items: [side, patio], now: false, message: nil)
        // The state's "offline" is used for Patio door, but flatd's "open" takes precedence for Side door.
        let reasons: (String) -> String? = { _ in "offline" }
        #expect(AlarmWords.armAnywayMessage(confirmation, names: names, reasons: reasons, language: .english)
                == "Side door: open\nPatio door: offline\nNot watched while the alarm is on.")
        #expect(AlarmWords.armAnywayMessage(confirmation, names: names, reasons: reasons, language: .german)
                == "Side door: offen\nPatio door: offline\nNicht überwacht, solange der Alarm an ist.")
        #expect(AlarmWords.armAnywayTitle(language: .english) == "Arm anyway?")
        #expect(AlarmWords.armAnywayTitle(language: .german) == "Trotzdem scharf schalten?")
    }

    @Test func disarmPromptsInBothLanguages() {
        #expect(AlarmWords.offNeedsHome(language: .english) == "Turning off works on the home Wi-Fi")
        #expect(AlarmWords.offNeedsHome(language: .german) == "Ausschalten geht nur im WLAN zu Hause")
        #expect(AlarmWords.ownerCheckReason(language: .english) == "Switch the alarm off")
        #expect(AlarmWords.ownerCheckReason(language: .german) == "Alarm ausschalten")
        #expect(AlarmWords.ownerCheckUnavailable(language: .english)
                == "Set a passcode on your iPhone to turn the alarm off here.")
        #expect(AlarmWords.ownerCheckUnavailable(language: .german)
                == "Lege einen Code auf deinem iPhone fest, um den Alarm hier auszuschalten.")
    }
}
