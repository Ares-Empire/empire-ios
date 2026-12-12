import Foundation
import Testing
@testable import Arestia

struct PresenceWordsTests {
    @Test func settingsInBothLanguages() {
        let cases: [(PresenceRow, PresenceRow, String, String)] = [
            (.init(enrolled: false, accessory: false, missing: false, route: .home),
             .notSetUp, "Not set up", "Nicht eingerichtet"),
            (.init(enrolled: false, accessory: false, missing: false, route: .remote),
             .homeRequired, "Set up at home", "Zu Hause einrichten"),
            (.init(enrolled: true, accessory: false, missing: false, route: .home),
             .pair, "Pair the board", "Modul koppeln"),
            (.init(enrolled: true, accessory: true, missing: false, route: nil),
             .on, "On", "An"),
            (.init(enrolled: true, accessory: true, missing: true, route: .remote),
             .missing, "Set up again at home", "Zu Hause neu einrichten"),
        ]
        for (row, expected, english, german) in cases {
            #expect(row == expected)
            #expect(row.text(language: .english) == english)
            #expect(row.text(language: .german) == german)
        }
    }

    @Test func statusInBothLanguages() throws {
        let time = try #require(Calendar.current.date(bySettingHour: 18, minute: 2, second: 0, of: .now))
        let cases: [(PresenceLine, String, String)] = [
            (.here(time), "This iPhone: here since 18:02", "Dieses iPhone: hier seit 18:02"),
            (.away(time), "This iPhone: not here since 18:02", "Dieses iPhone: nicht hier seit 18:02"),
            (.unknown("no board"), "This iPhone: unknown (board: disconnected)", "Dieses iPhone: unbekannt (Modul: getrennt)"),
            (.unknown("board unplugged"), "This iPhone: unknown (board: disconnected)",
             "Dieses iPhone: unbekannt (Modul: getrennt)"),
            (.unknown("identity key unavailable"), "This iPhone: unknown (board: keys unavailable)",
             "Dieses iPhone: unbekannt (Modul: Schlüssel nicht verfügbar)"),
            (.missing, "Set up again at home", "Zu Hause neu einrichten"),
            (.verified(time), "Bluetooth: verified 18:02", "Bluetooth: bestätigt um 18:02"),
            (.connecting, "Bluetooth: connecting", "Bluetooth: Verbindung wird hergestellt"),
            (.off, "Bluetooth is off", "Bluetooth ist aus"),
            (.stopped(.unknownKey), "Stopped: unknown key", "Gestoppt: unbekannter Schlüssel"),
            (.stopped(.badSignature), "Stopped: invalid signature", "Gestoppt: ungültige Signatur"),
            (.stopped(.failures), "Stopped: three failed attempts", "Gestoppt: drei Fehlversuche"),
            (.stopped(.unauthorized), "Stopped: Bluetooth access denied", "Gestoppt: Bluetooth-Zugriff verweigert"),
            (.stopped(.locked), "Stopped: unlock once after restarting", "Gestoppt: nach dem Neustart einmal entsperren"),
        ]
        for (line, english, german) in cases {
            #expect(line.text(language: .english) == english)
            #expect(line.text(language: .german) == german)
        }
    }
}
