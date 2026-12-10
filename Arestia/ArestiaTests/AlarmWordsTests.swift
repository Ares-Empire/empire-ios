import Foundation
import LocalAuthentication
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

    @Test func cardCopyAndActionsCoverBothRoutesAndLanguages() throws {
        let clock = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1,
                                                                            hour: 14, minute: 2)))
        let cases: [(FlatAlarm, String, String, String?, String?, [AlarmAction], [AlarmAction])] = [
            (.init(state: .off), "Alarm system off", "Alarmanlage aus", nil, nil, [.turnOn], [.turnOnAway]),
            (.init(state: .exiting, deadline: clock, next: .home),
             "Leaving: open and close the front door", "Verlassen: Wohnungstür öffnen und schließen",
             "Home mode at 14:02 if it stays shut", "Zuhause-Modus um 14:02, wenn sie zu bleibt",
             [.stayHome, .cancel], [.stayHome, .cancel]),
            (.init(state: .exiting, reportsNext: true), "Leaving: close the front door", "Verlassen: Wohnungstür schließen",
             nil, nil, [.stayHome, .cancel], [.stayHome, .cancel]),
            (.init(state: .exiting, deadline: clock, next: .away),
             "Leaving: armed away at 14:02", "Verlassen: um 14:02 scharf (unterwegs)", nil, nil,
             [.stayHome, .cancel], [.stayHome, .cancel]),
            (.init(state: .armed, since: clock, mode: .away), "Armed since 14:02", "Scharf seit 14:02",
             nil, nil, [.turnOff], [.turnOff]),
            (.init(state: .armed, since: clock, mode: .home, armedBy: .manual),
             "Home mode since 14:02", "Zuhause-Modus seit 14:02",
             "Entry doors watched. Other alarm doors only logged.", "Eingangstüren überwacht. Andere Alarmtüren nur protokolliert.",
             [.turnOff], [.switchToAway, .turnOff]),
            (.init(state: .armed, since: clock, mode: .home, armedBy: .exitTimeout),
             "Home mode since 14:02: the front door didn't open",
             "Zuhause-Modus seit 14:02: Die Wohnungstür ging nicht auf", nil, nil,
             [.switchToAway, .turnOff], [.switchToAway, .turnOff]),
            (.init(state: .entry, cause: door, mode: .home),
             "Side door opened: turn off now", "Side door geöffnet: jetzt ausschalten", nil, nil,
             [.acknowledge], [.acknowledge]),
            (.init(state: .alarm, since: clock, cause: door, mode: .away), "ALARM 14:02: Side door",
             "ALARM 14:02: Side door", nil, nil, [.acknowledge], [.acknowledge]),
            (.init(state: .unknown("maintenance")), "Alarm: unknown", "Alarm: unbekannt",
             nil, nil, [.turnOff], [.turnOff])
        ]
        for (alarm, english, german, detailEN, detailDE, home, remote) in cases {
            for (route, expected) in [(HomeRoute.home, home), (.remote, remote)] {
                let actions = AlarmWords.actions(alarm, route: route)
                // Pin the complete list so adding an obsolete action changes this assertion.
                #expect(actions == expected)
                for (language, title, detail) in [(AppLanguage.english, english, detailEN), (.german, german, detailDE)] {
                    #expect(AlarmWords.title(alarm, live: true, names: names, now: clock, language: language) == title)
                    #expect(AlarmWords.modeDetails(alarm, language: language) == detail)
                }
                #expect(actions.filter(\.needsHome) == expected.filter { [.turnOff, .cancel, .acknowledge].contains($0) })
            }
        }
        let buttons: [(AlarmAction, String, String, AlarmArmMode?)] = [
            (.turnOn, "Turn on", "Einschalten", .leave),
            (.turnOnAway, "Turn on (away)", "Einschalten (unterwegs)", .away),
            (.stayHome, "Staying home", "Ich bleibe", .home),
            (.switchToAway, "Switch to away", "Auf unterwegs", .away),
            (.cancel, "Cancel", "Abbrechen", nil),
            (.turnOff, "Turn off", "Ausschalten", nil),
            (.acknowledge, "It was me: turn off", "Ich war’s: ausschalten", nil)
        ]
        for (action, english, german, armMode) in buttons {
            #expect(action.title(language: .english) == english)
            #expect(action.title(language: .german) == german)
            #expect(action.armMode == armMode)
        }
    }

    @Test func coverageDetailsShowMissingCoverageAndReportingInBothLanguages() {
        let details: [(FlatAlarm, String?, String?)] = [
            (.init(state: .armed, unwatched: [door]), "Not watched: Side door", "Nicht überwacht: Side door"),
            (.init(state: .armed, reportOK: false), "No remote alerts", "Keine Meldung aufs iPhone"),
            (.init(state: .armed, unwatched: [door], reportOK: false),
             "Not watched: Side door\nNo remote alerts", "Nicht überwacht: Side door\nKeine Meldung aufs iPhone"),
            (.init(state: .armed), nil, nil),
            (.init(state: .armed, reportOK: nil), nil, nil),
            (.init(state: .entry, unwatched: [door], reportOK: false), nil, nil),
            // Review #8: while arming too, so the person learns it before leaving (decision 3). flatd's list of what
            // isn't watched changes while the front door opens and closes on the way out, so it waits for armed.
            (.init(state: .exiting, reportOK: false), "No remote alerts", "Keine Meldung aufs iPhone"),
            (.init(state: .exiting, unwatched: [door], reportOK: false), "No remote alerts", "Keine Meldung aufs iPhone"),
            (.init(state: .exiting, unwatched: [door]), nil, nil),
            (.init(state: .off, reportOK: false), nil, nil)
        ]
        for (alarm, english, german) in details {
            #expect(AlarmWords.coverageDetails(alarm, names: names, language: .english) == english)
            #expect(AlarmWords.coverageDetails(alarm, names: names, language: .german) == german)
        }
    }

    /// flatd heard of the opening late (its frame came after arming; flatd alarm API after B423a round 2): a real
    /// opening, with the time the door opened (`cause.at`), not when flatd heard of it.
    @Test func aLateReportReadsAsAnOpeningWithItsOwnTimeInBothLanguages() throws {
        let calendar = Calendar(identifier: .gregorian)
        let opened = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 22, minute: 46)))
        let heard = opened.addingTimeInterval(90)
        let late = FlatAlarm.Item(id: "contact:door_1", at: opened, note: "late report")
        let deadline = heard.addingTimeInterval(75)
        let titles: [(FlatAlarm, String, String)] = [
            (.init(state: .entry, since: heard, deadline: deadline, cause: late),
             "Side door opened 22:46 (reported late): turn off within 1:15",
             "Side door um 22:46 geöffnet (spät gemeldet): ausschalten in 1:15"),
            (.init(state: .entry, since: heard, cause: late),
             "Side door opened 22:46 (reported late): turn off now",
             "Side door um 22:46 geöffnet (spät gemeldet): jetzt ausschalten"),
            (.init(state: .alarm, since: deadline, cause: late),
             "ALARM 22:46: Side door (reported late)",
             "ALARM 22:46: Side door (spät gemeldet)"),
            // Read leniently: any note that says "late"; without the opening's time, no time is made up for it.
            (.init(state: .entry, since: heard, deadline: deadline, cause: .init(id: "contact:door_1", note: "Late")),
             "Side door opened (reported late): turn off within 1:15",
             "Side door geöffnet (spät gemeldet): ausschalten in 1:15"),
            (.init(state: .entry, cause: .init(id: "contact:door_1", note: "late report")),
             "Side door opened (reported late): turn off now",
             "Side door geöffnet (spät gemeldet): jetzt ausschalten"),
            (.init(state: .alarm, cause: .init(id: "contact:door_1", note: "late report")),
             "ALARM: Side door (reported late)",
             "ALARM: Side door (spät gemeldet)"),
            // A note this app does not know is an ordinary opening.
            (.init(state: .entry, deadline: deadline, cause: .init(id: "contact:door_1", note: "tamper")),
             "Side door opened: turn off within 1:15", "Side door geöffnet: ausschalten in 1:15"),
            (.init(state: .alarm, cause: .init(id: "contact:door_1", at: opened, note: "tamper")),
             "ALARM 22:46: Side door", "ALARM 22:46: Side door")
        ]
        for (alarm, english, german) in titles {
            #expect(AlarmWords.title(alarm, live: true, names: names, now: heard, language: .english) == english)
            #expect(AlarmWords.title(alarm, live: true, names: names, now: heard, language: .german) == german)
            #expect(AlarmWords.title(alarm, live: false, names: names, now: heard, language: .english)
                    == "Alarm: unknown (no connection)")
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
        let confirmation = AlarmArmConfirmation(items: [side, patio], mode: .leave, message: nil)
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
        #expect(AlarmWords.ownerCheckNotNow(language: .english)
                == "Face ID and the passcode aren't available right now. Try again.")
        #expect(AlarmWords.ownerCheckNotNow(language: .german)
                == "Face ID und der Code sind gerade nicht verfügbar. Versuch es noch mal.")
        #expect(AlarmWords.disarmHeld(.changed, language: .english)
                == "The alarm changed meanwhile, so nothing was sent.")
        #expect(AlarmWords.disarmHeld(.changed, language: .german)
                == "Der Alarm hat sich inzwischen geändert, darum wurde nichts gesendet.")
        #expect(AlarmWords.disarmHeld(.noConnection, language: .english)
                == "No connection to the flat service, so nothing was sent.")
        #expect(AlarmWords.disarmHeld(.noConnection, language: .german)
                == "Keine Verbindung zum Wohnungsdienst, darum wurde nichts gesendet.")
        #expect(AlarmWords.armingAlreadyEnded(language: .english)
                == "Arming had already ended, so nothing was cancelled.")
        #expect(AlarmWords.armingAlreadyEnded(language: .german)
                == "Das Scharfschalten war schon vorbei, darum wurde nichts abgebrochen.")
    }

    /// Review #14: only a missing passcode asks for one; Face ID not available or no prompt possible says so.
    @Test func authenticationErrorsMapToWhatThePersonCanDo() {
        #expect(AlarmAuthentication.outcome(of: .passcodeNotSet) == .unavailable)
        #expect(AlarmAuthentication.outcome(of: .biometryNotAvailable) == .notNow)
        #expect(AlarmAuthentication.outcome(of: .notInteractive) == .notNow)
        for code in [LAError.Code.userCancel, .appCancel, .systemCancel, .authenticationFailed, .userFallback] {
            #expect(AlarmAuthentication.outcome(of: code) == .cancelled)
        }
    }
}

/// Review #4: the disarm the owner confirmed goes only for the alarm they were asked about, while live.
struct AlarmDisarmHoldTests {
    private let since = Date(timeIntervalSince1970: 1_767_225_600)

    @Test func onlyTheSameLiveAlarmThatNeedsTheOwnerIsTurnedOff() {
        let asked = FlatAlarm(state: .entry, since: since)
        #expect(AlarmDisarmHold.check(asked: asked, now: asked, live: true) == nil)
        // Its countdown and lists may change; the state and its start may not.
        #expect(AlarmDisarmHold.check(asked: asked, now: FlatAlarm(state: .entry, since: since, trouble: [.init(id: "x")]),
                                      live: true) == nil)
        #expect(AlarmDisarmHold.check(asked: asked, now: asked, live: false) == .noConnection)
        #expect(AlarmDisarmHold.check(asked: asked, now: nil, live: true) == .changed)
        let later = since.addingTimeInterval(1)
        for current in [FlatAlarm(state: .alarm, since: later), FlatAlarm(state: .entry, since: later),
                        FlatAlarm(state: .alarm, since: since), FlatAlarm(state: .off, since: later),
                        FlatAlarm(state: .entry)] {
            #expect(AlarmDisarmHold.check(asked: asked, now: current, live: true) == .changed)
        }
        // A state that needs no owner is never turned off this way, even unchanged.
        for state in [FlatAlarm.State.off, .exiting] {
            let alarm = FlatAlarm(state: state, since: since)
            #expect(AlarmDisarmHold.check(asked: alarm, now: alarm, live: true) == .changed)
        }
        let unknown = FlatAlarm(state: .unknown("maintenance"))
        #expect(AlarmDisarmHold.check(asked: unknown, now: unknown, live: true) == nil)
    }
}

/// Review #1, #3, #12: "Arm anyway?" for a minute, and its yes only for what it named.
struct AlarmArmConfirmationTests {
    private let side = FlatAlarm.Item(id: "contact:door_1", label: "Side door", reason: "open")
    private let front = FlatAlarm.Item(id: "contact:door_2", label: "Front door", reason: "offline")

    @Test func theQuestionHoldsForAMinute() {
        let asked = ContinuousClock.now
        let confirmation = AlarmArmConfirmation(items: [side], mode: .leave, message: nil, askedAt: asked)
        #expect(confirmation.isFresh(at: asked))
        #expect(confirmation.isFresh(at: asked + .seconds(59)))
        #expect(!confirmation.isFresh(at: asked + .seconds(60)))
        #expect(!confirmation.isFresh(at: asked - .seconds(1)))
    }

    @Test func itsYesCoversWhatItNamedOrLess() {
        #expect(FlatAlarm.Item.all([side], within: [side]))
        #expect(FlatAlarm.Item.all([side], within: [side, front]))
        #expect(FlatAlarm.Item.all([], within: [side]))
        // flatd's label may differ from the one asked with; the door and the reason count.
        #expect(FlatAlarm.Item.all([.init(id: "contact:door_1", reason: "open")], within: [side]))
        #expect(!FlatAlarm.Item.all([side, front], within: [side]))
        #expect(!FlatAlarm.Item.all([.init(id: "contact:door_1", reason: "offline")], within: [side]))
        #expect(!FlatAlarm.Item.all([front], within: [side]))
    }
}
