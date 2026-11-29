import Foundation
import XCTest

enum NetworkSettingsFlow {
    private enum WiFiState: String {
        case on, disconnected, disabled
    }

    private static func wifiReading() throws -> (button: XCUIElement, state: WiFiState, text: String)? {
        guard let surface = try ControlCenter.surface() else { return nil }
        let ids = ["com.apple.control-center.WiFiModule", "com.apple.ControlCenter.WiFiModule"]
        let matches = PhoneUI.matching(in: surface, ids: ids).filter { [.button, .switch].contains($0.elementType) }
        guard let button = try PhoneUI.unique(matches, "the system Wi-Fi control"),
              ["Wi-Fi", "WLAN"].contains(button.label), let text = button.value as? String else { return nil }
        switch text.lowercased() {
        case "disabled", "deaktiviert": return (button, .disabled, text)
        case "disconnected", "getrennt", "disconnected until tomorrow", "bis morgen getrennt",
             "on (disconnected)", "ein (getrennt)", "not connected until tomorrow", "bis morgen nicht verbunden":
            return (button, .disconnected, text)
        case "on", "ein", "connected", "verbunden": return (button, .on, text)
        default: return nil
        }
    }

    static func wifi(state: String, log: PhoneTestLog) throws {
        guard ["on", "off"].contains(state) else { throw PhoneTestFailure("Expected Wi-Fi on or off.") }
        try ControlCenter.open()
        guard let original = try PhoneUI.until(5, { try wifiReading() }) else {
            throw PhoneTestFailure("Could not identify the system Wi-Fi control and read an unambiguous state.")
        }
        let requested: WiFiState = state == "on" ? .on : .disconnected
        if original.state == requested || (state == "off" && original.state == .disabled) {
            log.record("wifi-state", text: original.text, outcome: "unchanged")
            return
        }
        guard original.state != .disabled else {
            throw PhoneTestFailure("Wi-Fi was disabled in Settings. Control Center cannot restore that state.")
        }
        try log.saveStartingState([("wifi-starting-state", original.text, original.state.rawValue)])
        try restoring(log) {
            try PhoneUI.tap("tap-wifi", log: log, changesSetting: true) {
                guard let reading = try wifiReading(), reading.state == original.state else { return nil }
                return reading.button
            }
            try confirmWiFi(requested, step: "wifi-state", log: log)
        } restore: {
            try ControlCenter.open()
            guard let current = try PhoneUI.until(5, { try wifiReading() }), current.state != .disabled else {
                throw PhoneTestFailure("Could not read a restorable Wi-Fi state.")
            }
            if current.state != original.state {
                try PhoneUI.tap("restore-wifi", log: log) {
                    guard let reading = try wifiReading(), reading.state == current.state else { return nil }
                    return reading.button
                }
            }
            try confirmWiFi(original.state, step: "wifi-restoration", log: log)
        }
    }

    private static func confirmWiFi(_ state: WiFiState, step: String, log: PhoneTestLog) throws {
        guard try PhoneUI.until(8, {
            let reading = try wifiReading()
            let detected = PhoneTestLog.Stamp()
            guard let reading, reading.state == state else { return nil as Bool? }
            log.record(step, text: reading.text, outcome: state.rawValue, at: detected)
            return true
        }) != nil else {
            throw PhoneTestFailure("Could not verify the expected Wi-Fi state in Control Center.")
        }
    }

    private static let mainPage = ["Settings", "Einstellungen"]
    private static let developer = ["Developer", "Entwicklungsteam", "Entwickler"]
    private static let nlc = ["Network Link Conditioner", "Netzwerkverbindungskonditionierer",
                              "Netzwerk-Link-Conditioner"]
    private static let profileHeaders = ["profiles", "profile"]

    static func conditioner(profile requested: String, log: PhoneTestLog) throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        try openConditioner(settings, log: log)
        let originalProfile = try findSelectedProfile(in: settings)
        let originalOn = try readSwitchOnScreen(in: settings).on
        let requestedOn = requested != "off"
        if requestedOn {
            // Resolve the requested profile before changing anything, even if it's already selected.
            _ = try findProfileRow(requested, in: settings)
        }
        if originalOn == requestedOn && (!requestedOn || originalProfile == requested) {
            log.record("nlc-switch", outcome: "unchanged")
            return
        }

        try log.saveStartingState([
            ("nlc-starting-switch", nil, originalOn ? "on" : "off"),
            ("nlc-starting-profile", originalProfile, "observed")
        ])
        try restoring(log) {
            if requestedOn { try setProfile(requested, in: settings, log: log) }
            try setConditioner(requestedOn, in: settings, log: log)
        } restore: {
            try openConditioner(settings, log: log)
            if !originalOn { try setConditioner(false, in: settings, log: log) }
            try setProfile(originalProfile, in: settings, log: log)
            if originalOn { try setConditioner(true, in: settings, log: log) }

            // Verify both after the last restoration action.
            let profile = try findSelectedProfile(in: settings)
            let switchedOn = try readSwitchOnScreen(in: settings).on
            guard profile == originalProfile, switchedOn == originalOn else {
                throw PhoneTestFailure("Could not verify the starting conditioner switch and profile after restoration.")
            }
            log.record("nlc-restoration", text: profile, outcome: switchedOn ? "on" : "off")
        }
    }

    static func settingsList(in app: XCUIApplication, page: [String]) throws -> XCUIElement? {
        try PhoneUI.requireForeground(app, "Settings")
        let bars = PhoneUI.matching(in: app, type: .navigationBar, ids: page, labels: page)
        guard let bar = try PhoneUI.unique(bars, "the expected Settings navigation bar"), bar.isHittable,
              app.alerts.count == 0, app.sheets.count == 0 else { return nil }
        if page == mainPage {
            return try PhoneUI.unique(
                PhoneUI.matching(in: app, type: .collectionView, ids: ["com.apple.settings.sidebar.collectionView"]),
                "the main Settings list"
            )
        }
        return try PhoneUI.unique(app.tables.allElementsBoundByIndex + app.collectionViews.allElementsBoundByIndex,
                                  "the Settings page list")
    }

    private static func openConditioner(_ settings: XCUIApplication, log: PhoneTestLog) throws {
        if settings.state == .notRunning { settings.launch() }
        else if settings.state != .runningForeground { settings.activate() }
        if try settingsList(in: settings, page: nlc) != nil { return }
        if try settingsList(in: settings, page: mainPage) != nil {
            try tapSettingsRow(developer, page: mainPage, in: settings, log: log)
        }
        try tapSettingsRow(nlc, page: developer, in: settings, log: log)
        guard try PhoneUI.until(4, { try settingsList(in: settings, page: nlc) }) != nil else {
            throw PhoneTestFailure("Could not confirm the Network Link Conditioner page.")
        }
    }

    private static func tapSettingsRow(_ labels: [String], page: [String], in app: XCUIApplication,
                                       log: PhoneTestLog) throws {
        func row(in list: XCUIElement) throws -> XCUIElement? {
            // Settings can expose an old-style labeled cell or a collection cell containing a button.
            let cells = list.cells.matching(NSPredicate(format: "label IN %@", labels)).allElementsBoundByIndex
            let buttons = PhoneUI.matching(in: list, type: .button,
                                          ids: page == mainPage ? ["com.apple.settings.developer"] : [], labels: labels)
            return try PhoneUI.unique(cells + buttons, "the \(labels[0]) Settings row")
        }
        let _: XCUIElement = try findInList(in: app, page: page) { list in
            guard let match = try row(in: list), match.isHittable else { return nil }
            return match
        }
        try PhoneUI.tap("open-\(labels[0])", log: log) {
            guard let list = try settingsList(in: app, page: page) else { return nil }
            return try row(in: list)
        }
    }

    private static func findInList<T>(in app: XCUIApplication, page: [String],
                                      read: (XCUIElement) throws -> T?) throws -> T {
        for attempt in 0..<13 {
            guard let list = try settingsList(in: app, page: page), list.isHittable else { break }
            if let match = try read(list) { return match }
            if attempt < 6 { list.swipeUp() } else if attempt < 12 { list.swipeDown() }
        }
        throw PhoneTestFailure("Could not confirm the requested row or state on the \(page[0]) page.")
    }

    private typealias SwitchReading = (element: XCUIElement, on: Bool, text: String)

    private static func switchReading(in list: XCUIElement) throws -> SwitchReading? {
        let switches = PhoneUI.matching(in: list, type: .switch, labels: ["Enable", "Aktivieren"])
        guard let element = try PhoneUI.unique(switches, "the conditioner’s Enable switch"),
              let text = element.value as? String else { return nil }
        switch text.lowercased() {
        case "1", "on", "ein": return (element, true, text)
        case "0", "off", "aus": return (element, false, text)
        default: return nil
        }
    }

    private static func readSwitchOnScreen(in app: XCUIApplication) throws -> SwitchReading {
        try findInList(in: app, page: nlc) { list in
            guard let reading = try switchReading(in: list), reading.element.isHittable else { return nil }
            return reading
        }
    }

    private static func setConditioner(_ on: Bool, in app: XCUIApplication, log: PhoneTestLog) throws {
        if try readSwitchOnScreen(in: app).on != on {
            try PhoneUI.tap("tap-nlc-switch", log: log, changesSetting: true) {
                guard let list = try settingsList(in: app, page: nlc),
                      let reading = try switchReading(in: list), reading.on != on else { return nil }
                return reading.element
            }
        }
        guard try PhoneUI.until(5, {
            guard let list = try settingsList(in: app, page: nlc) else { return nil as Bool? }
            let reading = try switchReading(in: list)
            let detected = PhoneTestLog.Stamp()
            guard let reading, reading.on == on else { return nil }
            log.record("nlc-switch", text: reading.text, outcome: on ? "on" : "off", at: detected)
            return true
        }) != nil else {
            throw PhoneTestFailure("Could not verify the Network Link Conditioner switch state.")
        }
    }

    private static func profileCells(in node: any XCUIElementSnapshot) throws -> [any XCUIElementSnapshot]? {
        func isHeading(_ node: any XCUIElementSnapshot) -> Bool {
            (node.elementType == .other || node.elementType == .staticText) &&
                profileHeaders.contains(node.label.lowercased())
        }
        var sections: [[any XCUIElementSnapshot]] = []
        if isHeading(node), node.children.first?.elementType == .cell {
            sections.append(Array(node.children.prefix { $0.elementType == .cell }))
        }
        for (index, child) in node.children.enumerated() {
            if isHeading(child), !child.children.contains(where: { $0.elementType == .cell }) {
                let rows = node.children.dropFirst(index + 1).prefix { $0.elementType == .cell }
                if !rows.isEmpty { sections.append(Array(rows)) }
            }
            if child.elementType != .cell, let nested = try profileCells(in: child) {
                sections.append(nested)
            }
        }
        guard sections.count <= 1 else { throw PhoneTestFailure("The conditioner profile section was ambiguous.") }
        return sections.first
    }

    private static func profileRow(_ name: String, in list: XCUIElement, app: XCUIApplication) throws -> XCUIElement? {
        let rows = try profileCells(in: list.snapshot())?.filter { $0.label == name } ?? []
        guard rows.count <= 1 else { throw PhoneTestFailure("Multiple conditioner profiles had that exact name.") }
        let matches = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name))
        guard let row = rows.first else {
            if matches.count > 0 { throw PhoneTestFailure("That name matches an element outside the conditioner profile rows.") }
            return nil
        }
        let cells = list.cells.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex
        guard let cell = try PhoneUI.unique(cells, "the exact profile row"), cell.frame == row.frame,
              cell.switches.count == 0,
              matches.count == 1 + cell.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).count
        else {
            throw PhoneTestFailure("Could not confirm that the exact name belongs only to the conditioner profile row.")
        }
        return cell
    }

    private static func findProfileRow(_ name: String, in app: XCUIApplication) throws -> XCUIElement {
        try findInList(in: app, page: nlc) { list in
            guard let row = try profileRow(name, in: list, app: app), row.isHittable else { return nil }
            return row
        }
    }

    private static func selectedProfile(in list: XCUIElement) throws -> String? {
        let selected = try profileCells(in: list.snapshot())?.filter {
            !$0.label.isEmpty && ($0.isSelected || ["Selected", "Ausgewählt"].contains($0.value as? String ?? ""))
        } ?? []
        guard selected.count <= 1 else { throw PhoneTestFailure("The selected conditioner profile was ambiguous.") }
        return selected.first?.label
    }

    private static func findSelectedProfile(in app: XCUIApplication) throws -> String {
        try findInList(in: app, page: nlc, read: selectedProfile(in:))
    }

    private static func setProfile(_ name: String, in app: XCUIApplication, log: PhoneTestLog) throws {
        _ = try findProfileRow(name, in: app)
        guard let list = try settingsList(in: app, page: nlc) else {
            throw PhoneTestFailure("Settings left the conditioner page.")
        }
        if try selectedProfile(in: list) != name {
            try PhoneUI.tap("tap-nlc-profile", log: log, changesSetting: true) {
                guard let list = try settingsList(in: app, page: nlc) else { return nil }
                return try profileRow(name, in: list, app: app)
            }
        }
        guard try PhoneUI.until(5, {
            guard let list = try settingsList(in: app, page: nlc) else { return nil as Bool? }
            let profile = try selectedProfile(in: list)
            let detected = PhoneTestLog.Stamp()
            guard profile == name else { return nil }
            log.record("nlc-profile", text: profile, outcome: "confirmed", at: detected)
            return true
        }) != nil else {
            throw PhoneTestFailure("Could not verify the selected Network Link Conditioner profile.")
        }
    }

    private static func restoring(_ log: PhoneTestLog, action: () throws -> Void, restore: () throws -> Void) throws {
        let actionResult = Result { try action() }
        if case let .failure(error as PhoneTestFailure) = actionResult {
            log.record("setting-action", text: error.message, outcome: "failed")
        }
        guard log.attemptedSettingChange else {
            log.record("setting-action", outcome: "no-mutation")
            try actionResult.get()
            return
        }
        log.beginCleanup()
        do {
            try restore()
            try log.checkForFailure()
        } catch {
            let message = (error as? PhoneTestFailure)?.message ?? error.localizedDescription
            log.record("restore-setting", text: message, outcome: "restoration-failed")
            throw error
        }
        try actionResult.get()
    }
}
