import XCTest

enum ShortcutsFlow {
    private static let allNames = ["All Shortcuts", "Alle Kurzbefehle"]
    private static let sidebarNames = ["Library", "Mediathek"]
    private static let resultIDs = ["ShortcutsResultBanner", "ShortcutResultBanner", "WFRunShortcutResultBanner"]

    static func run(name: String, log: PhoneTestLog) throws {
        let app = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        if app.state == .notRunning { app.launch() } else { app.activate() }
        try rejectAlerts(in: app, log: log)

        if try library(in: app) == nil, try overview(in: app) != nil {
            try PhoneUI.tap("open-shortcuts-library", log: log) {
                guard let overview = try overview(in: app) else { return nil }
                return try PhoneUI.unique(
                    PhoneUI.matching(in: overview, type: .button, labels: allNames), "All Shortcuts in the library sidebar"
                )
            }
        }
        guard try PhoneUI.until(4, { try library(in: app) }) != nil else {
            throw PhoneTestFailure("Open the All Shortcuts library and close any editor or selection mode.")
        }

        let before = try resultText(in: app)
        try PhoneUI.tap("tap-shortcut", log: log) {
            try rejectAlerts(in: app, log: log)
            guard let grid = try library(in: app) else { return nil }
            return try shortcutTile(name, in: grid)
        }
        guard try PhoneUI.until(25, {
            try rejectAlerts(in: app, log: log)
            try PhoneUI.requireForeground(app, "Shortcuts")
            let result = try resultText(in: app)
            let detected = PhoneTestLog.Stamp()
            guard let result, result != before else { return nil as Bool? }
            log.record("shortcut-result", text: result, outcome: "observed", at: detected)
            return true
        }) != nil else {
            throw PhoneTestFailure("No new identifiable Shortcuts result exposed text within 25 seconds.")
        }
    }

    static func shortcutTile(_ name: String, in grid: XCUIElement) throws -> XCUIElement? {
        try PhoneUI.unique(
            PhoneUI.matching(in: grid, type: .button, ids: ["shortcut.button.run"]).filter {
                // Shortcuts reuses the identifier on a nested button without the tile's title.
                PhoneUI.matching(in: $0, type: .staticText, labels: [name]).count == 1
            },
            "the exact named tile in All Shortcuts"
        )
    }

    private static func navigationBar(in app: XCUIApplication, names: [String]) throws -> XCUIElement? {
        try PhoneUI.requireForeground(app, "Shortcuts")
        return try PhoneUI.unique(
            PhoneUI.matching(in: app, type: .navigationBar, ids: names), "the Shortcuts navigation bar"
        )
    }

    static func library(in app: XCUIApplication) throws -> XCUIElement? {
        guard let bar = try navigationBar(in: app, names: allNames),
              PhoneUI.matching(in: app, ids: ["editor"]).isEmpty,
              app.keyboards.count == 0,
              PhoneUI.matching(in: bar, type: .button, labels: ["Select", "Auswählen"]).count == 1,
              let container = try PhoneUI.unique(
                PhoneUI.matching(in: app, ids: ["all_shortcuts_library"]), "the All Shortcuts library container"
              ) else { return nil }
        return try PhoneUI.unique(container.collectionViews.allElementsBoundByIndex, "the All Shortcuts grid")
    }

    private static func overview(in app: XCUIApplication) throws -> XCUIElement? {
        guard try navigationBar(in: app, names: sidebarNames) != nil else { return nil }
        return try PhoneUI.unique(PhoneUI.matching(in: app, ids: ["library.sidebar"]), "the Shortcuts library sidebar")
    }

    private static func rejectAlerts(in app: XCUIApplication, log: PhoneTestLog) throws {
        let alerts = [app, PhoneUI.springboard].flatMap { $0.alerts.allElementsBoundByIndex }
        for alert in alerts {
            let detected = PhoneTestLog.Stamp()
            let text = alert.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
            log.record("shortcut-alert", text: text.isEmpty ? alert.label : text.joined(separator: "\n"),
                       outcome: "observed", at: detected)
        }
        if !alerts.isEmpty {
            throw PhoneTestFailure("Shortcuts showed an alert. Review the recorded text on the phone.")
        }
    }

    private static func resultText(in app: XCUIApplication) throws -> String? {
        let surfaces = [app, PhoneUI.springboard].flatMap { PhoneUI.matching(in: $0, ids: resultIDs) }
        guard let surface = try PhoneUI.unique(surfaces, "the Shortcuts result surface"), surface.isHittable else {
            return nil
        }
        let text = surface.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
        return text.isEmpty ? nil : text.joined(separator: "\n")
    }
}
