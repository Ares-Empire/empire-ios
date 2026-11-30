import XCTest

enum ShortcutsFlow {
    private static let allNames = ["All Shortcuts", "Alle Kurzbefehle"]
    private static let sidebarNames = ["Library", "Mediathek"]
    // iOS 27 on a real iPhone shows a shortcut's result as a SpringBoard banner platter inside an attribution element
    // named after the app whose action produced it (seen 2026-11-30). Only Arestia's platter counts as the result.
    private static let platterID = "junior_link_result_platter_view"
    // Earlier guesses at a result surface: a run is refused while any of these shows anywhere.
    private static let anyResultIDs = [platterID, "ShortcutsResultBanner", "ShortcutResultBanner",
                                       "WFRunShortcutResultBanner"]
    private static let arestiaAttributionID = "junior_attribution: Arestia"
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
            guard PhoneUI.query(in: PhoneUI.springboard, ids: anyResultIDs).count == 0,
                  PhoneUI.query(in: app, ids: anyResultIDs).count == 0 else {
                throw PhoneTestFailure("Dismiss the existing Shortcuts result before running the shortcut.")
            }
            return try shortcutTile(name, in: grid)
        }
        guard let detection = try PhoneUI.until(25, { () -> (String, PhoneTestLog.Stamp)? in
            if let text = try arestiaResultText() {
                return (text, PhoneTestLog.Stamp())
            }
            try PhoneUI.rejectDialogs(in: app, log: log)
            try PhoneUI.requireForeground(app, "Shortcuts")
            return nil
        }) else {
            let platters = PhoneUI.query(in: PhoneUI.springboard, ids: [platterID]).count
            let attributions = PhoneUI.query(in: PhoneUI.springboard, ids: [arestiaAttributionID]).count
            log.record("result-missing", text: "platters=\(platters) arestia-attributions=\(attributions)",
                       outcome: "diagnostic")
            if ProcessInfo.processInfo.environment["PHONE_TEST_KEEP_UI_TREES"] == "1" {
                log.attachHierarchy("shortcuts-hierarchy", of: app)
                log.attachHierarchy("springboard-hierarchy", of: PhoneUI.springboard)
            }
            throw PhoneTestFailure("No identifiable Shortcuts result appeared within 25 seconds.")
        }
        let (text, detected) = detection
        try PhoneUI.rejectDialogs(in: app, log: log)
        try PhoneUI.requireForeground(app, "Shortcuts")
        guard !text.isEmpty else {
            throw PhoneTestFailure("The Shortcuts result did not expose text.")
        }
        log.record("shortcut-result", text: text, outcome: "observed", at: detected)

        // By default the owner closes the card (the next run refuses while one shows). With --close-results the flow
        // taps the Done button of the one Arestia platter that still shows the text just read, checked in one
        // snapshot just before the tap. Known limit: a card appearing between that check and the touch could get
        // the tap; a result card's Done only closes the card.
        guard ProcessInfo.processInfo.environment["PHONE_TEST_CLOSE_RESULTS"] == "1" else { return }
        try PhoneUI.tap("dismiss-result", log: log, foreground: app, surface: "Shortcuts") {
            guard try arestiaResultText() == text,
                  let platter = try PhoneUI.unique(
                    PhoneUI.query(in: PhoneUI.springboard, ids: [platterID]), "the result platter"
                  ) else { return nil }
            return try PhoneUI.unique(
                PhoneUI.query(in: platter, type: .button, labels: dismissNames), "the result's Done button"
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

    /// The result's text, read from one SpringBoard snapshot: only while exactly one result platter is on screen and
    /// it sits inside Arestia's attribution. Static texts inside buttons are left out by ancestry, so a result that
    /// reads "Fertig" is kept. Nil while there is no such platter; a second platter fails the run.
    private static func arestiaResultText() throws -> String? {
        let root = try PhoneUI.springboard.snapshot()
        var platters: [(node: XCUIElementSnapshot, arestia: Bool)] = []
        func find(_ node: XCUIElementSnapshot, inArestia: Bool) {
            let inArestia = inArestia || node.identifier == arestiaAttributionID
            if node.identifier == platterID { platters.append((node, inArestia)) }
            node.children.forEach { find($0, inArestia: inArestia) }
        }
        find(root, inArestia: false)
        guard !platters.isEmpty else { return nil }
        guard platters.count == 1 else {
            throw PhoneTestFailure("More than one element matched the Shortcuts result surface.")
        }
        guard platters[0].arestia else { return nil }
        var lines: [String] = []
        func read(_ node: XCUIElementSnapshot) {
            if node.elementType == .button { return }
            if node.elementType == .staticText, !node.label.isEmpty { lines.append(node.label) }
            node.children.forEach(read)
        }
        read(platters[0].node)
        return lines.joined(separator: "\n")
    }
}
