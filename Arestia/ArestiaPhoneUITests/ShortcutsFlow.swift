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
                    PhoneUI.query(in: overview, type: .button, labels: allNames), "All Shortcuts in the library sidebar"
                )
            }
        }
        guard try PhoneUI.until(4, { try library(in: app) }) != nil else {
            throw PhoneTestFailure("Open the All Shortcuts library and close any editor or selection mode.")
        }

        try PhoneUI.tap("tap-shortcut", log: log) {
            try rejectAlerts(in: app, log: log)
            guard let grid = try library(in: app) else { return nil }
            guard try resultSurface(in: app) == nil else {
                throw PhoneTestFailure("Dismiss the existing Shortcuts result before running the shortcut.")
            }
            return try shortcutTile(name, in: grid)
        }
        guard let detection = try PhoneUI.until(25, { () -> (XCUIElement, PhoneTestLog.Stamp)? in
            if let surface = try resultSurface(in: app), surface.isHittable {
                return (surface, PhoneTestLog.Stamp())
            }
            try rejectAlerts(in: app, log: log)
            try PhoneUI.requireForeground(app, "Shortcuts")
            return nil
        }) else {
            throw PhoneTestFailure("No identifiable Shortcuts result appeared within 25 seconds.")
        }
        let (surface, detected) = detection
        try rejectAlerts(in: app, log: log)
        try PhoneUI.requireForeground(app, "Shortcuts")
        let text = surface.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
        try rejectAlerts(in: app, log: log)
        guard !text.isEmpty else {
            throw PhoneTestFailure("The Shortcuts result did not expose text.")
        }
        log.record("shortcut-result", text: text.joined(separator: "\n"), outcome: "observed", at: detected)
    }

    static func shortcutTile(_ name: String, in grid: XCUIElement) throws -> XCUIElement? {
        // Shortcuts reuses the run identifier on a nested button without the tile's title.
        let title = NSPredicate(
            format: "elementType == %d AND label == %@", Int(XCUIElement.ElementType.staticText.rawValue), name
        )
        let tiles = PhoneUI.query(in: grid, type: .button, ids: ["shortcut.button.run"]).containing(title)
        return try PhoneUI.unique(tiles, "the exact named tile in All Shortcuts")
    }

    private static func navigationBar(in app: XCUIApplication, names: [String]) throws -> XCUIElement? {
        try PhoneUI.requireForeground(app, "Shortcuts")
        return try PhoneUI.unique(
            PhoneUI.query(in: app, type: .navigationBar, ids: names), "the Shortcuts navigation bar"
        )
    }

    static func library(in app: XCUIApplication) throws -> XCUIElement? {
        guard let bar = try navigationBar(in: app, names: allNames),
              PhoneUI.matching(in: app, ids: ["editor"]).isEmpty,
              app.keyboards.count == 0,
              PhoneUI.matching(in: bar, type: .button, labels: ["Select", "Auswählen"]).count == 1,
              let container = try PhoneUI.unique(
                PhoneUI.query(in: app, ids: ["all_shortcuts_library"]), "the All Shortcuts library container"
              ) else { return nil }
        return try PhoneUI.unique(container.collectionViews, "the All Shortcuts grid")
    }

    private static func overview(in app: XCUIApplication) throws -> XCUIElement? {
        guard try navigationBar(in: app, names: sidebarNames) != nil else { return nil }
        return try PhoneUI.unique(PhoneUI.query(in: app, ids: ["library.sidebar"]), "the Shortcuts library sidebar")
    }

    private static func rejectAlerts(in app: XCUIApplication, log: PhoneTestLog) throws {
        guard app.alerts.count > 0 || PhoneUI.springboard.alerts.count > 0 else { return }
        let alerts = [app, PhoneUI.springboard].flatMap { $0.alerts.allElementsBoundByIndex }
        for alert in alerts {
            let detected = PhoneTestLog.Stamp()
            let text = alert.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
            log.record("shortcut-alert", text: text.isEmpty ? alert.label : text.joined(separator: "\n"),
                       outcome: "observed", at: detected)
        }
        throw PhoneTestFailure("Shortcuts showed an alert. Review the recorded text on the phone.")
    }

    private static func resultSurface(in app: XCUIApplication) throws -> XCUIElement? {
        let local = PhoneUI.query(in: app, ids: resultIDs)
        let system = PhoneUI.query(in: PhoneUI.springboard, ids: resultIDs)
        let localCount = local.count
        switch localCount + system.count {
        case 0: return nil
        case 1: return localCount == 1 ? local.element : system.element
        default:
            throw PhoneTestFailure("More than one element matched the Shortcuts result surface.")
        }
    }
}
