import XCTest

enum ControlCenter {
    private static let rootID = "cc-root-folder-view"

    static func surface() throws -> XCUIElement? {
        let board = PhoneUI.springboard
        guard let root = try PhoneUI.unique(
            PhoneUI.matching(in: board, type: .other, ids: [rootID]), "the Control Center page container"
        ), PhoneUI.matching(in: root, type: .pageIndicator, ids: ["Page control"]).count == 1 else { return nil }

        // Control Center is also available on the lock screen. Run over Arestia so a foreground
        // application can independently witness the unlocked surface underneath the overlay.
        try PhoneUI.requireForeground(PhoneUI.arestia, "Arestia behind Control Center")
        let editButtons = PhoneUI.matching(in: board, type: .button,
                                          labels: ["Add a Control", "Steuerelement hinzufügen"])
        guard !editButtons.contains(where: \.isHittable),
              PhoneUI.matching(in: board, ids: ["add-sheet-collection-view"]).isEmpty,
              PhoneUI.matching(in: root, type: .button, ids: ["DeleteButton"]).isEmpty else {
            throw PhoneTestFailure("Close Control Center editing before running this flow.")
        }
        return root
    }

    static func open(log: PhoneTestLog) throws {
        let app = PhoneUI.arestia
        try PhoneUI.rejectDialogs(log: log)
        if try surface() != nil { return }
        try PhoneUI.bringForward(app, log: log)
        // Opening from an application keeps an independent foreground witness while the overlay is up.
        let board = PhoneUI.springboard
        let corner = board.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.005))
        let end = board.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.58))
        try PhoneUI.requireForeground(app, "Arestia before opening Control Center")
        corner.press(forDuration: 0, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        guard try PhoneUI.until(4, { try surface() }) != nil else {
            throw PhoneTestFailure("Could not confirm the Control Center page.")
        }
    }

    static func arestiaControl(_ id: String, labels: [String]) throws -> XCUIElement? {
        guard let root = try surface() else { return nil }
        let matches = PhoneUI.matching(in: root, type: .button, ids: [id])
        guard let button = try PhoneUI.unique(matches, "the named Arestia control"),
              labels.contains(button.label) else { return nil }
        return button
    }
}
