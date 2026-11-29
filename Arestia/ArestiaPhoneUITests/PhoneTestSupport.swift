import Foundation
import XCTest

struct PhoneTestFailure: Error {
    let message: String

    init(_ message: String) { self.message = message }
}

/// Date aligns with the server log. Uptime keeps elapsed times monotonic across clock adjustments.
final class PhoneTestLog {
    struct Event: Encodable {
        let time: String
        let elapsed: Double
        let flow: String
        let run: Int
        let step: String
        let text: String?
        let outcome: String
    }

    let flow: String
    private let run = Int(ProcessInfo.processInfo.environment["PHONE_TEST_RUN"] ?? "") ?? 1
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private var start = ProcessInfo.processInfo.systemUptime
    private var lines: [String] = []

    var elapsed: Double { ProcessInfo.processInfo.systemUptime - start }

    init(flow: String) { self.flow = flow }

    func begin(_ step: String, text: String? = nil) {
        start = ProcessInfo.processInfo.systemUptime
        record(step, text: text, outcome: "started")
    }

    func record(_ step: String, text: String? = nil, outcome: String) {
        let event = Event(time: formatter.string(from: .now), elapsed: (elapsed * 1000).rounded() / 1000,
                          flow: flow, run: run, step: step, text: text, outcome: outcome)
        // All fields are primitive Codable values and uptime is finite.
        let data = try! JSONEncoder().encode(event)
        let line = "PHONE-TEST " + String(decoding: data, as: UTF8.self)
        lines.append(line)
        print(line)
    }

    func attach(to test: XCTestCase) {
        // Device runner stdout is not guaranteed to reach xcodebuild's stdout.
        let attachment = XCTAttachment(string: lines.joined(separator: "\n") + "\n")
        attachment.name = "PHONE-TEST-events"
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }
}

enum PhoneUI {
    static let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    static var elementTypes: [XCUIElement.ElementType] { [.button, .switch, .cell, .other] }

    static func matching(in root: XCUIElement, types: [XCUIElement.ElementType] = elementTypes,
                         ids: [String] = [], labels: [String] = []) -> [XCUIElement] {
        let candidates = root.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@ OR label IN %@", ids, labels
        ))
        let elements = candidates.allElementsBoundByIndex.filter { types.contains($0.elementType) }
        let identified = elements.filter { ids.contains($0.identifier) }
        return identified.isEmpty ? elements : identified
    }

    static func unique(in root: XCUIElement, types: [XCUIElement.ElementType] = elementTypes,
                       ids: [String] = [], labels: [String] = []) throws -> XCUIElement? {
        let matches = matching(in: root, types: types, ids: ids, labels: labels).filter(\.isHittable)
        guard matches.count <= 1 else {
            throw PhoneTestFailure("More than one visible element matched the requested control.")
        }
        return matches.first
    }

    static func until<T>(_ seconds: Double, _ read: () throws -> T?) rethrows -> T? {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if let result = try read() { return result }
            let remaining = end - ProcessInfo.processInfo.systemUptime
            if remaining > 0 { Thread.sleep(forTimeInterval: min(0.25, remaining)) }
        } while ProcessInfo.processInfo.systemUptime < end
        return nil
    }

    static func checkUnlocked() throws {
        #if !targetEnvironment(simulator)
        let passcode = matching(in: springboard, types: [.staticText, .other, .secureTextField],
                                ids: ["SBPasscodeEntryView", "SBUIPasscodeLockView", "LockScreenView"],
                                labels: ["Enter Passcode", "Enter passcode", "Code eingeben", "Entsperren",
                                         "Swipe up to unlock", "Zum Entsperren nach oben streichen"])
        if passcode.contains(where: \.isHittable) {
            throw PhoneTestFailure("LOCKED: unlock the phone")
        }
        #endif
    }

    static func tap(_ element: XCUIElement, beforeTap: () -> Void = {}) throws {
        try checkUnlocked()
        guard element.exists, element.isHittable, element.isEnabled else {
            throw PhoneTestFailure("The requested element is no longer tappable.")
        }
        beforeTap()
        element.tap()
    }

    static func openControlCenter() throws {
        try checkUnlocked()
        XCUIDevice.shared.press(.home)
        // The dock identifies an unlocked Home Screen before the only coordinate gesture in the flows.
        guard try until(4, {
            try checkUnlocked()
            return matching(in: springboard, types: [.other, .collectionView],
                            ids: ["Dock", "SBDockView", "HomeScreenDock"], labels: ["Dock"])
                .contains(where: \.isHittable) ? true : nil
        }) != nil else {
            throw PhoneTestFailure("Could not confirm the Home Screen before opening Control Center.")
        }
        let corner = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.005))
        let end = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.58))
        corner.press(forDuration: 0.05, thenDragTo: end)
        guard try until(4, {
            try checkUnlocked()
            let markers = matching(
                in: springboard, types: [.button, .other, .slider],
                ids: ["com.apple.control-center.BrightnessModule", "com.apple.control-center.WiFiModule",
                      "wifi-button", "ControlCenterView"],
                labels: ["Brightness", "Helligkeit", "Airplane Mode", "Airplane mode", "Flugmodus",
                         "Wi-Fi", "WLAN", "Control Center", "Kontrollzentrum"]
            )
            return markers.contains(where: \.isHittable) ? true : nil
        }) != nil else {
            throw PhoneTestFailure("Could not confirm Control Center.")
        }
    }
}
