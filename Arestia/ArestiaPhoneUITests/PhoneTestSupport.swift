import Foundation
import XCTest

struct PhoneTestFailure: Error {
    let message: String

    init(_ message: String) { self.message = message }
}

/// Date aligns with the server log. Uptime keeps elapsed times monotonic across clock adjustments.
final class PhoneTestLog {
    struct Stamp {
        let uptime = ProcessInfo.processInfo.systemUptime
        let date = Date.now
    }

    struct Event: Encodable {
        let time: String
        let elapsed: Double
        let flow: String
        let run: Int
        let session: String?
        let step: String
        let text: String?
        let outcome: String
    }

    private let flow: String
    private unowned let test: XCTestCase
    private let run = Int(ProcessInfo.processInfo.environment["PHONE_TEST_RUN"] ?? "") ?? 1
    private let session = ProcessInfo.processInfo.environment["PHONE_TEST_SESSION"]
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private var start = Stamp()
    private var lines: [String] = []

    var elapsed: Double { ProcessInfo.processInfo.systemUptime - start.uptime }

    init(flow: String, test: XCTestCase) {
        self.flow = flow
        self.test = test
    }

    func begin(_ step: String, text: String? = nil, outcome: String = "started", at stamp: Stamp = Stamp()) {
        start = stamp
        record(step, text: text, outcome: outcome, at: stamp)
    }

    func record(_ step: String, text: String? = nil, outcome: String, at stamp: Stamp = Stamp()) {
        let event = Event(time: formatter.string(from: stamp.date),
                          elapsed: ((stamp.uptime - start.uptime) * 1000).rounded() / 1000,
                          flow: flow, run: run, session: session, step: step, text: text, outcome: outcome)
        // All fields are primitive Codable values and uptime is finite.
        let data = try! JSONEncoder().encode(event)
        let line = "PHONE-TEST " + String(decoding: data, as: UTF8.self)
        lines.append(line)
        try? FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8))
    }

    func attach() {
        let attachment = XCTAttachment(string: lines.joined(separator: "\n") + "\n")
        attachment.name = "PHONE-TEST-events"
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }

    /// Keeps a UI hierarchy in the local result bundle so a missing selector can be found after a failed device run.
    func attachHierarchy(_ name: String, of app: XCUIApplication) {
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }

    func recordDialog(_ dialog: XCUIElement) {
        let detected = Stamp()
        let text = dialog.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
        record("dialog", text: text.isEmpty ? dialog.label : text.joined(separator: "\n"),
               outcome: "failed", at: detected)
    }
}

enum PhoneUI {
    static let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    static let arestia = XCUIApplication(bundleIdentifier: "de.ares-empire.arestia")
    static let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")

    static func matching(in root: XCUIElement, type: XCUIElement.ElementType = .any,
                         ids: [String] = [], labels: [String] = []) -> [XCUIElement] {
        query(in: root, type: type, ids: ids, labels: labels).allElementsBoundByIndex
    }

    static func query(in root: XCUIElement, type: XCUIElement.ElementType = .any,
                      ids: [String] = [], labels: [String] = []) -> XCUIElementQuery {
        root.descendants(matching: type).matching(NSPredicate(
            format: "identifier IN %@ OR label IN %@", ids, labels
        ))
    }

    static func unique(_ query: XCUIElementQuery, _ description: String) throws -> XCUIElement? {
        switch query.count {
        case 0: return nil
        case 1: return query.element
        default: throw PhoneTestFailure("More than one element matched \(description).")
        }
    }

    static func unique(_ matches: [XCUIElement], _ description: String) throws -> XCUIElement? {
        guard matches.count <= 1 else {
            throw PhoneTestFailure("More than one element matched \(description).")
        }
        return matches.first
    }

    static func until<T>(_ seconds: Double, interval: Double = 0.25, _ read: () throws -> T?) rethrows -> T? {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if let result = try read() { return result }
            let remaining = end - ProcessInfo.processInfo.systemUptime
            if remaining > 0 { Thread.sleep(forTimeInterval: min(interval, remaining)) }
        } while ProcessInfo.processInfo.systemUptime < end
        return nil
    }

    static func requireForeground(_ app: XCUIApplication, _ name: String) throws {
        guard app.state == .runningForeground,
              matching(in: springboard, ids: ["proud-lock"]).isEmpty else {
            throw PhoneTestFailure("LOCKED: unlock the phone. Could not confirm \(name) is in the foreground.")
        }
    }

    // The destination may be stopped. Require a known foreground app or visible Home Screen icons.
    static func requireLaunchSurface() throws {
        guard (arestia.state == .runningForeground || shortcuts.state == .runningForeground ||
               (springboard.state == .runningForeground &&
                springboard.icons.allElementsBoundByIndex.contains(where: \.isHittable))),
              matching(in: springboard, ids: ["proud-lock"]).isEmpty else {
            throw PhoneTestFailure("LOCKED: unlock the phone and show Home, Arestia or Shortcuts.")
        }
    }

    static func bringForward(_ app: XCUIApplication, log: PhoneTestLog, coldLaunchArguments: [String] = []) throws {
        let foregroundApp = [arestia, shortcuts].first { $0.state == .runningForeground }
        try rejectDialogs(in: foregroundApp, log: log)
        if !app.launchArguments.isEmpty || app.state == .notRunning {
            if app.launchArguments.isEmpty { app.launchArguments = coldLaunchArguments }
            log.begin("launch-app")
            try requireLaunchSurface()
            app.launch()
        } else {
            log.begin("activate-app")
            try requireLaunchSurface()
            app.activate()
        }
        try rejectDialogs(in: app, log: log)
    }

    static func rejectDialogs(in app: XCUIApplication? = nil, log: PhoneTestLog) throws {
        let alerts = springboard.alerts.allElementsBoundByIndex + (app?.alerts.allElementsBoundByIndex ?? [])
        guard !alerts.isEmpty else { return }
        for alert in alerts { log.recordDialog(alert) }
        throw PhoneTestFailure("A dialog appeared. Review the recorded text on the phone.")
    }

    /// Resolve the element inside its confirmed surface immediately before tapping it.
    static func tap(_ step: String, log: PhoneTestLog, foreground app: XCUIApplication, surface: String,
                    resolving: () throws -> XCUIElement?) throws {
        try rejectDialogs(in: app, log: log)
        guard let element = try resolving(),
              element.exists, element.isHittable, element.isEnabled else {
            throw PhoneTestFailure("Could not confirm a unique tappable element for \(step).")
        }
        let label = element.label
        try rejectDialogs(in: app, log: log)
        try requireForeground(app, surface)
        log.begin(step, text: label, outcome: "tap-dispatching")
        element.tap()
        log.record(step, text: label, outcome: "tap-returned")
    }
}
