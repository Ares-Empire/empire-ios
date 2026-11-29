import XCTest

enum ShortcutsFlow {
    static func run(name: String, log: PhoneTestLog) throws {
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        try PhoneUI.checkUnlocked()
        if shortcuts.state == .notRunning { shortcuts.launch() } else { shortcuts.activate() }
        guard let card = try PhoneUI.until(8, {
            try PhoneUI.checkUnlocked()
            guard shortcuts.state == .runningForeground else { return nil as XCUIElement? }
            return try shortcutCard(name, in: shortcuts)
        }) else {
            throw PhoneTestFailure("Make the exact named shortcut visible in the Shortcuts library.")
        }

        let before = resultTexts(shortcuts)
        guard shortcuts.alerts.firstMatch.exists == false else {
            throw PhoneTestFailure("Close the existing Shortcuts dialog before the run.")
        }
        let label = card.label
        try PhoneUI.tap(card) { log.begin("tap-shortcut", text: label) }
        guard try PhoneUI.until(25, {
            try PhoneUI.checkUnlocked()
            // Existing notifications are not the result of this tap.
            let result = resultTexts(shortcuts).filter { !before.contains($0) }
            for text in result { log.record("shortcut-result", text: text, outcome: "observed") }
            return result.isEmpty ? nil : true
        }) != nil else {
            throw PhoneTestFailure("No new Shortcuts dialog or result banner exposed text within 25 seconds.")
        }
    }

    private static func shortcutCard(_ name: String, in app: XCUIApplication) throws -> XCUIElement? {
        if let cell = try PhoneUI.unique(in: app, types: [.cell], labels: [name]) { return cell }
        // Search inside the library grid so a shortcut name cannot match a toolbar or tab bar button.
        let collections = app.collectionViews.allElementsBoundByIndex
        let grids = collections.isEmpty ? app.scrollViews.allElementsBoundByIndex : collections
        let cards = try grids.compactMap {
            try PhoneUI.unique(in: $0, types: [.button], labels: [name])
        }
        guard cards.count <= 1 else { throw PhoneTestFailure("More than one shortcut card has that name.") }
        return cards.first
    }

    private static func resultTexts(_ app: XCUIApplication) -> [String] {
        let resultIDs = ["ShortcutsResultBanner", "ShortcutResultBanner", "WFRunShortcutResultBanner",
                         "SiriSnippetView"]
        let sourceLabels = ["Shortcuts", "Kurzbefehle"]
        let resultLabels = ["Shortcut Result", "Kurzbefehl-Ergebnis"]
        let notifications = PhoneUI.matching(in: PhoneUI.springboard, types: [.other],
                                             ids: ["BannerNotification"], labels: sourceLabels).filter {
            sourceLabels.contains($0.label) ||
                $0.staticTexts.allElementsBoundByIndex.contains { sourceLabels.contains($0.label) }
        }
        let surfaces = app.alerts.allElementsBoundByIndex
            + PhoneUI.matching(in: app, types: [.other], ids: resultIDs, labels: resultLabels)
            + PhoneUI.matching(in: PhoneUI.springboard, types: [.other], ids: Array(resultIDs.dropLast()), labels: resultLabels)
            + notifications
        var seen: Set<String> = []
        return surfaces.filter(\.isHittable).flatMap { surface in
            surface.staticTexts.allElementsBoundByIndex.map(\.label)
        }.filter { !$0.isEmpty && !sourceLabels.contains($0) && seen.insert($0).inserted }
    }
}
