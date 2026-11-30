import XCTest

enum ShortcutsFlow {
    private static let allNames = ["All Shortcuts", "Alle Kurzbefehle"]
    private static let sidebarNames = ["Library", "Mediathek"]
    // iOS 27 on a real iPhone shows the result as a SpringBoard banner platter (seen 2026-11-30).
    private static let resultIDs = ["junior_link_result_platter_view", "ShortcutsResultBanner", "ShortcutResultBanner",
                                    "WFRunShortcutResultBanner"]
    private static let dismissNames = ["Fertig", "Done"]

    static func run(name: String, log: PhoneTestLog) throws {
        let app = PhoneUI.shortcuts
        try PhoneUI.bringForward(app, log: log)

        if try library(in: app) == nil, try overview(in: app) != nil {
            try PhoneUI.tap("open-shortcuts-library", log: log, foreground: app, surface: "Shortcuts") {
                guard let overview = try overview(in: app) else { return nil }
                return try PhoneUI.unique(
                    PhoneUI.query(in: overview, type: .button, labels: allNames), "All Shortcuts in the library sidebar"
                )
            }
        }
        guard try PhoneUI.until(4, { try library(in: app) }) != nil else {
            throw PhoneTestFailure("Open the All Shortcuts library and close any editor or selection mode.")
        }

        try PhoneUI.tap("tap-shortcut", log: log, foreground: app, surface: "Shortcuts") {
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
            try PhoneUI.rejectDialogs(in: app, log: log)
            try PhoneUI.requireForeground(app, "Shortcuts")
            return nil
        }) else {
            log.attachHierarchy("shortcuts-hierarchy", of: app)
            log.attachHierarchy("springboard-hierarchy", of: PhoneUI.springboard)
            throw PhoneTestFailure("No identifiable Shortcuts result appeared within 25 seconds.")
        }
        let (surface, detected) = detection
        try PhoneUI.rejectDialogs(in: app, log: log)
        try PhoneUI.requireForeground(app, "Shortcuts")
        let buttonLabels = Set(surface.buttons.allElementsBoundByIndex.map(\.label))
        let text = surface.staticTexts.allElementsBoundByIndex.map(\.label)
            .filter { !$0.isEmpty && !buttonLabels.contains($0) }
        try PhoneUI.rejectDialogs(in: app, log: log)
        guard !text.isEmpty else {
            throw PhoneTestFailure("The Shortcuts result did not expose text.")
        }
        log.record("shortcut-result", text: text.joined(separator: "\n"), outcome: "observed", at: detected)

        // Close the result card so the next run starts clean. Only its own Done button is tapped.
        try PhoneUI.tap("dismiss-result", log: log, foreground: app, surface: "Shortcuts") {
            guard let surface = try resultSurface(in: app) else { return nil }
            return try PhoneUI.unique(
                PhoneUI.query(in: surface, type: .button, labels: dismissNames), "the result's Done button"
            )
        }
    }

    static func shortcutTile(_ name: String, in grid: XCUIElement) throws -> XCUIElement? {
        // Shortcuts reuses the run identifier on a nested button without the tile's title. On a real iPhone
        // (iOS 27) a tap on the tile's centre opens the shortcut's page; only the nested ▶ button runs it.
        let title = NSPredicate(
            format: "elementType == %d AND label == %@", Int(XCUIElement.ElementType.staticText.rawValue), name
        )
        let tiles = PhoneUI.query(in: grid, type: .button, ids: ["shortcut.button.run"]).containing(title)
        guard let tile = try PhoneUI.unique(tiles, "the exact named tile in All Shortcuts") else { return nil }
        return try PhoneUI.unique(
            PhoneUI.query(in: tile, type: .button, ids: ["shortcut.button.run"]), "the run button in the named tile"
        )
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
