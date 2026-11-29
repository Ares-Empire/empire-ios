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

    var failureCount: Int {
        guard let run = test.testRun else { return 0 }
        return run.totalFailureCount
    }

    func checkForFailure() throws {
        guard failureCount == 0 else {
            throw PhoneTestFailure("XCTest recorded a failure. Stopping the current action.")
        }
    }

    func begin(_ step: String, text: String? = nil, at stamp: Stamp = Stamp()) {
        start = stamp
        record(step, text: text, outcome: "started", at: stamp)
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
}

enum PhoneUI {
    static let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    static let arestia = XCUIApplication(bundleIdentifier: "de.ares-empire.arestia")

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

    /// Resolve the element inside its confirmed surface immediately before tapping it.
    static func tap(_ step: String, log: PhoneTestLog,
                    resolving: () throws -> XCUIElement?) throws {
        try log.checkForFailure()
        guard let element = try resolving(), springboard.alerts.count == 0,
              element.exists, element.isHittable, element.isEnabled else {
            throw PhoneTestFailure("Could not confirm a unique tappable element for \(step).")
        }
        let label = element.label
        try log.checkForFailure()
        let stamp = PhoneTestLog.Stamp()
        element.tap()
        log.begin(step, text: label, at: stamp)
        try log.checkForFailure()
    }
}
