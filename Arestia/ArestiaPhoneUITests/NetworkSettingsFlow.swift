import Foundation
import XCTest

enum NetworkSettingsFlow {
    private enum WiFiState: String {
        case on, disconnected, disabled
    }

    private static func wifiReading(afterDisconnect: Bool = false) throws -> (XCUIElement, WiFiState, String?)? {
        try PhoneUI.checkUnlocked()
        let board = PhoneUI.springboard
        guard let button = try PhoneUI.unique(
            in: board, types: [.button, .switch],
            ids: ["com.apple.control-center.WiFiModule", "com.apple.ControlCenter.WiFiModule", "wifi-button"],
            labels: ["Wi-Fi", "WLAN"]
        ) else { return nil }

        let text = button.value as? String
        switch text?.lowercased() {
        case "off", "aus": return (button, afterDisconnect ? .disconnected : .disabled, text)
        case "disabled", "deaktiviert": return (button, .disabled, text)
        case "disconnected", "getrennt", "disconnected until tomorrow", "bis morgen getrennt",
             "on (disconnected)", "ein (getrennt)", "not connected until tomorrow", "bis morgen nicht verbunden":
            return (button, .disconnected, text)
        case "on", "ein", "connected", "verbunden": return (button, .on, text)
        case "not connected", "nicht verbunden":
            if button.isSelected { return (button, .on, text) }
            return afterDisconnect ? (button, .disconnected, text) : nil
        default: return button.isSelected ? (button, .on, text) : nil
        }
    }

    static func wifi(state: String, log: PhoneTestLog) throws {
        try PhoneUI.openControlCenter()
        guard let (button, original, text) = try PhoneUI.until(5, { try wifiReading() }) else {
            throw PhoneTestFailure("Could not read Wi-Fi on the first Control Center page.")
        }
        log.record("wifi-starting-state", text: text, outcome: original.rawValue)
        let requested: WiFiState = state == "on" ? .on : .disconnected
        if original == requested || (state == "off" && original == .disabled) {
            log.record("wifi-restoration", text: text, outcome: "unchanged")
            return
        }
        guard original != .disabled else {
            throw PhoneTestFailure("Wi-Fi was fully off in Settings. Control Center cannot restore that state.")
        }
        try restoring(log) {
            let label = button.label
            try PhoneUI.tap(button) { log.begin("tap-wifi", text: label) }
            try confirmWiFi(requested, afterDisconnect: original == .on,
                            step: "wifi-state", outcome: "confirmed", log: log)
        } restore: {
            guard let (currentButton, current, currentText) = try PhoneUI.until(5, {
                try wifiReading(afterDisconnect: original == .on)
            }),
                  current != .disabled else {
                throw PhoneTestFailure("Wi-Fi state could not be read for restoration.")
            }
            if current == original {
                log.record("wifi-restoration", text: currentText, outcome: "unchanged")
                return
            }
            let label = currentButton.label
            try PhoneUI.tap(currentButton) { log.begin("restore-wifi", text: label) }
            try confirmWiFi(original, afterDisconnect: original == .on,
                            step: "wifi-restoration", outcome: "restored", log: log)
        }
    }

    private static func confirmWiFi(_ state: WiFiState, afterDisconnect: Bool,
                                    step: String, outcome: String, log: PhoneTestLog) throws {
        guard let reading = try PhoneUI.until(8, {
            if let reading = try wifiReading(afterDisconnect: afterDisconnect), reading.1 == state { return reading }
            return nil
        }) else {
            throw PhoneTestFailure("Wi-Fi state could not be confirmed in Control Center.")
        }
        log.record(step, text: reading.2, outcome: outcome)
    }

    private static let developer = ["Developer", "Entwickler"]
    private static let nlc = ["Network Link Conditioner", "Netzwerkverbindungskonditionierer",
                              "Netzwerk-Link-Conditioner"]

    static func conditioner(profile requested: String, log: PhoneTestLog) throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        try PhoneUI.checkUnlocked()
        if settings.state == .notRunning { settings.launch() } else { settings.activate() }
        try openConditioner(settings)
        guard let start = try PhoneUI.until(4, { try conditionerSwitch(in: settings) }) else {
            throw PhoneTestFailure("Could not read the Network Link Conditioner switch.")
        }
        let original = requested == "off" ? try selectedProfile(in: settings) : try findSelectedProfile(in: settings)
        log.record("nlc-starting-switch", text: start.text, outcome: start.on ? "on" : "off")
        if let original { log.record("nlc-starting-profile", text: original, outcome: "observed") }
        let requestedOn = requested != "off"
        if requestedOn && original == nil {
            throw PhoneTestFailure("Could not read the selected profile. No profile can be changed safely.")
        }
        if start.on == requestedOn && (!requestedOn || original == requested) {
            log.record("nlc-restoration", outcome: "unchanged")
            return
        }

        // Resolve the requested row before changing anything. Scroll only inside the confirmed NLC page.
        if requestedOn && requested != original { _ = try profileRow(requested, in: settings) }
        try restoring(log) {
            if requestedOn && requested != original {
                try setProfile(requested, in: settings, log: log)
            }
            try setConditioner(requestedOn, in: settings, log: log)
        } restore: {
            // Remove the test profile's effect before restoring the profile if NLC was off originally.
            let turnOff = Result { if !start.on { try setConditioner(false, in: settings, log: log) } }
            let restoreProfile = Result {
                if requestedOn, let original, original != requested {
                    try setProfile(original, in: settings, log: log)
                }
            }
            let turnOn = Result { if start.on { try setConditioner(true, in: settings, log: log) } }
            try turnOff.get()
            try restoreProfile.get()
            try turnOn.get()
            log.record("nlc-restoration", text: original, outcome: start.on ? "restored-on" : "restored-off")
        }
    }

    private static func onPage(_ app: XCUIApplication, _ names: [String]) -> Bool {
        app.state == .runningForeground && !PhoneUI.matching(in: app, types: [.navigationBar], labels: names).isEmpty
    }

    private static func openConditioner(_ settings: XCUIApplication) throws {
        if onPage(settings, nlc) { return }
        if onPage(settings, ["Settings", "Einstellungen"]) {
            try PhoneUI.tap(findRow(developer, in: settings, page: ["Settings", "Einstellungen"]))
        }
        guard try PhoneUI.until(4, {
            try PhoneUI.checkUnlocked()
            return onPage(settings, developer) ? true : nil
        }) != nil else {
            throw PhoneTestFailure("Open Settings at its main page, Developer or Network Link Conditioner.")
        }
        try PhoneUI.tap(findRow(nlc, in: settings, page: developer))
        guard try PhoneUI.until(4, {
            try PhoneUI.checkUnlocked()
            return onPage(settings, nlc) ? true : nil
        }) != nil else {
            throw PhoneTestFailure("Could not confirm the Network Link Conditioner page.")
        }
    }

    private static func findRow(_ labels: [String], in app: XCUIApplication, page: [String]) throws -> XCUIElement {
        for attempt in 0..<13 {
            try PhoneUI.checkUnlocked()
            guard onPage(app, page) else { throw PhoneTestFailure("Settings left the expected page.") }
            if let row = try PhoneUI.unique(in: app, types: [.cell], labels: labels)
                ?? PhoneUI.unique(in: app, types: [.button], labels: labels) { return row }
            if attempt < 6 { app.swipeUp() } else if attempt < 12 { app.swipeDown() }
        }
        throw PhoneTestFailure("The requested Settings row was unavailable.")
    }

    private static func conditionerSwitch(in app: XCUIApplication) throws -> (element: XCUIElement, on: Bool, text: String)? {
        try PhoneUI.checkUnlocked()
        guard onPage(app, nlc) else { throw PhoneTestFailure("Settings left the Network Link Conditioner page.") }
        let switches = app.switches.allElementsBoundByIndex
        guard switches.count == 1, let element = switches.first, let text = element.value as? String else { return nil }
        switch text.lowercased() {
        case "1", "on", "ein": return (element, true, text)
        case "0", "off", "aus": return (element, false, text)
        default: return nil
        }
    }

    private static func setConditioner(_ on: Bool, in app: XCUIApplication, log: PhoneTestLog) throws {
        guard let reading = try PhoneUI.until(4, { try conditionerSwitch(in: app) }) else {
            throw PhoneTestFailure("Could not read the Network Link Conditioner switch.")
        }
        if reading.on != on {
            // Put the switch back on screen after scrolling the profile list.
            for _ in 0..<8 where !reading.element.isHittable {
                try PhoneUI.checkUnlocked()
                guard onPage(app, nlc) else { throw PhoneTestFailure("Settings left the Network Link Conditioner page.") }
                app.swipeDown()
            }
            guard let current = try conditionerSwitch(in: app), current.on == reading.on else {
                throw PhoneTestFailure("The Network Link Conditioner switch changed while scrolling.")
            }
            let label = current.element.label
            try PhoneUI.tap(current.element) { log.begin("tap-nlc-switch", text: label) }
        }
        guard let confirmed = try PhoneUI.until(5, {
            if let reading = try conditionerSwitch(in: app), reading.on == on { return reading.text }
            return nil
        }) else {
            throw PhoneTestFailure("Could not confirm the Network Link Conditioner switch state.")
        }
        log.record("nlc-switch", text: confirmed, outcome: on ? "on" : "off")
    }

    private static func profileRow(_ name: String, in app: XCUIApplication) throws -> XCUIElement {
        let row = try findRow([name], in: app, page: nlc)
        guard !row.switches.firstMatch.exists else {
            throw PhoneTestFailure("The requested row was the enable switch rather than a profile.")
        }
        return row
    }

    private static func selectedProfile(in app: XCUIApplication) throws -> String? {
        try PhoneUI.checkUnlocked()
        guard onPage(app, nlc) else { throw PhoneTestFailure("Settings left the Network Link Conditioner page.") }
        let selected = app.cells.allElementsBoundByIndex.filter {
            !$0.label.isEmpty && ($0.isSelected || ["Selected", "Ausgewählt"].contains($0.value as? String ?? ""))
        }
        guard selected.count <= 1 else { throw PhoneTestFailure("The selected profile was ambiguous.") }
        return selected.first?.label
    }

    private static func findSelectedProfile(in app: XCUIApplication) throws -> String? {
        for attempt in 0..<13 {
            if let selected = try selectedProfile(in: app) { return selected }
            if attempt < 6 { app.swipeUp() } else if attempt < 12 { app.swipeDown() }
        }
        return nil
    }

    private static func setProfile(_ name: String, in app: XCUIApplication, log: PhoneTestLog) throws {
        let row = try profileRow(name, in: app)
        if try selectedProfile(in: app) != name {
            let label = row.label
            try PhoneUI.tap(row) { log.begin("tap-nlc-profile", text: label) }
        }
        guard let current = try PhoneUI.until(5, {
            let current = try selectedProfile(in: app)
            return current == name ? current : nil
        }) else {
            throw PhoneTestFailure("Could not confirm the selected Network Link Conditioner profile.")
        }
        log.record("nlc-profile", text: current, outcome: "confirmed")
    }

    private static func restoring(_ log: PhoneTestLog, action: () throws -> Void, restore: () throws -> Void) throws {
        let actionResult = Result { try action() }
        if case let .failure(error as PhoneTestFailure) = actionResult {
            log.record("setting-action", text: error.message, outcome: "failed")
        }
        do {
            try restore()
        } catch let error as PhoneTestFailure {
            log.record("restore-setting", text: error.message, outcome: "restoration-failed")
            throw error
        }
        try actionResult.get()
    }
}
