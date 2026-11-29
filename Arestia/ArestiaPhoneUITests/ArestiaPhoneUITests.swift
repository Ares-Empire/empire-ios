import Foundation
import XCTest

nonisolated final class ArestiaPhoneUITests: XCTestCase {
    @MainActor private var app: XCUIApplication { PhoneUI.arestia }
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    @MainActor func testAppStatus() throws {
        try run("app-status") { argument, log in
            guard let duration = Double(argument), duration.isFinite, duration > 0 else {
                throw PhoneTestFailure("Expected a positive observation window in seconds.")
            }
            let app = app
            let status = app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier == %@", "arestia.home.connection-status"
            ))
            #if targetEnvironment(simulator)
            if let pairing = environment["PHONE_TEST_FAKE_PAIRING"] {
                app.launchArguments = ["-tab", "home", "-flatdPairing", pairing]
            }
            #endif
            try PhoneUI.bringForward(app, log: log, coldLaunchArguments: ["-tab", "home"])
            if status.count == 0 {
                try PhoneUI.tap("tap-home", log: log, foreground: app, surface: "Arestia") {
                    try PhoneUI.requireForeground(app, "Arestia")
                    guard app.tabBars.count == 1, app.sheets.count == 0 else { return nil }
                    return try PhoneUI.unique(
                        PhoneUI.matching(in: app.tabBars.element, type: .button, ids: ["arestia.tab.home"]),
                        "Arestia’s Home tab"
                    )
                }
            }
            guard try PhoneUI.until(12, {
                try PhoneUI.rejectDialogs(in: app, log: log)
                try PhoneUI.requireForeground(app, "Arestia")
                return status.count == 1 ? true : nil
            }) != nil else {
                throw PhoneTestFailure("Home connection status was unavailable. Start with Arestia paired and its sheets closed.")
            }

            let end = log.elapsed + duration
            var last: String?
            var first = true
            var observedStatus = false
            repeat {
                try PhoneUI.rejectDialogs(in: app, log: log)
                try PhoneUI.requireForeground(app, "Arestia")
                let label = status.count == 1
                    ? status.element.label.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
                        .first?.trimmingCharacters(in: .whitespacesAndNewlines)
                    : nil
                let current = label == "" ? nil : label
                let detected = PhoneTestLog.Stamp()
                observedStatus = observedStatus || current != nil
                if first || current != last {
                    log.record("connection-status", text: current, outcome: current == nil ? "unavailable" : "observed",
                               at: detected)
                    last = current
                    first = false
                }
                let remaining = end - log.elapsed
                if remaining > 0 { Thread.sleep(forTimeInterval: min(0.25, remaining)) }
            } while log.elapsed < end
            guard observedStatus else {
                throw PhoneTestFailure("No non-empty connection status was observed.")
            }
            log.record("observation-ended", text: last, outcome: "completed")
        }
    }

    @MainActor func testQuitApp() throws {
        try run("quit-app") { _, log in
            let app = app
            if app.state == .notRunning {
                log.record("terminate-app", outcome: "already-stopped")
                return
            }
            try PhoneUI.rejectDialogs(in: app, log: log)
            let stamp = PhoneTestLog.Stamp()
            try PhoneUI.requireForeground(app, "Arestia before termination")
            app.terminate()
            log.begin("terminate-app", at: stamp)
            guard app.wait(for: .notRunning, timeout: 5) else {
                throw PhoneTestFailure("Arestia did not terminate.")
            }
            log.record("terminate-app", outcome: "confirmed")
        }
    }

    @MainActor func testControl() throws {
        try run("control", onDeviceOnly: true) { argument, log in
            let controls = [
                ("de.ares-empire.arestia.fans", ["Fans", "Ventilatoren"]),
                ("de.ares-empire.arestia.cooking", ["Cooking", "Kochen"])
            ]
            guard let (kind, labels) = controls.first(where: { $0.1.contains(argument) }) else {
                throw PhoneTestFailure("Expected Fans, Ventilatoren, Cooking or Kochen.")
            }
            var values = ["On", "Off", "An", "Aus"]
            if kind == "de.ares-empire.arestia.cooking" {
                values += ["On · not all followed", "Off · not all followed",
                           "An · nicht alle gefolgt", "Aus · nicht alle gefolgt"]
            }
            try ControlCenter.open(log: log)
            @MainActor func button() throws -> XCUIElement? {
                try PhoneUI.rejectDialogs(in: app, log: log)
                return try ControlCenter.arestiaControl(kind, labels: labels)
            }
            @MainActor func knownValue(_ element: XCUIElement?) -> String? {
                guard let value = element?.value as? String, values.contains(value) else { return nil }
                return value
            }
            guard let initial = try PhoneUI.until(6, {
                try knownValue(button())
            }) else {
                throw PhoneTestFailure("The named Arestia control or its initial value was unavailable. No control was tapped.")
            }
            log.record("control-state", text: initial, outcome: "starting")
            try PhoneUI.tap("tap-control", log: log, foreground: app, surface: "Arestia behind Control Center") {
                guard let control = try button(), knownValue(control) == initial else { return nil }
                return control
            }

            var last: String? = initial
            var changedAt: Double?
            let settled = try PhoneUI.until(25) { () throws -> Bool? in
                let current = try knownValue(button())
                let detected = PhoneTestLog.Stamp()
                if current != last {
                    let changed = current != nil && current != initial
                    changedAt = changed ? detected.uptime : nil
                    log.record("control-state", text: current,
                               outcome: changed ? "changed" : (current == nil ? "unavailable" : "observed"),
                               at: detected)
                    last = current
                }
                if let changedAt, detected.uptime - changedAt >= 1.5 {
                    log.record("control-state", text: current, outcome: "settled", at: detected)
                    return true
                }
                return nil
            }
            if settled == nil {
                log.record("control-state", text: last, outcome: "settling-unconfirmed")
                throw PhoneTestFailure("No change in the control's accessibility value settled within 25 seconds.")
            }
        }
    }

    @MainActor func testShortcut() throws {
        try run("shortcut", onDeviceOnly: true) { name, log in
            try ShortcutsFlow.run(name: name, log: log)
        }
    }

    @MainActor private func run(_ flow: String, onDeviceOnly: Bool = false,
                     _ action: (String, PhoneTestLog) throws -> Void) throws {
        guard environment["PHONE_TEST_FLOW"] == flow else {
            throw XCTSkip("Select this flow explicitly with scripts/phone-test.sh.")
        }
        #if targetEnvironment(simulator)
        if onDeviceOnly { throw XCTSkip("This flow requires a real iPhone.") }
        #endif
        continueAfterFailure = false
        let log = PhoneTestLog(flow: flow, test: self)
        addTeardownBlock { log.attach() }
        addUIInterruptionMonitor(withDescription: "Fail on an unexpected dialog") { dialog in
            log.recordDialog(dialog)
            XCTFail("An unexpected dialog interrupted the flow. Review the recorded text on the phone.")
            // Claim interruptions that reach this monitor so XCTest does not try another handler.
            return true
        }
        do {
            try action(environment["PHONE_TEST_ARGUMENT"] ?? "", log)
            log.record("flow-ended", outcome: "completed")
        } catch let error as PhoneTestFailure {
            log.record("flow-ended", text: error.message, outcome: "failed")
            XCTFail(error.message)
        } catch {
            log.record("flow-ended", outcome: "failed")
            throw error
        }
    }
}
