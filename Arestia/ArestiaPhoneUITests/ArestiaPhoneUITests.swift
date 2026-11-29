import Foundation
import XCTest

nonisolated final class ArestiaPhoneUITests: XCTestCase {
    @MainActor private var app: XCUIApplication { XCUIApplication(bundleIdentifier: "de.ares-empire.arestia") }
    @MainActor private var springboard: XCUIApplication { PhoneUI.springboard }
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    @MainActor func testAppStatus() throws {
        try run("app-status") { argument, log in
            guard let duration = Double(argument), duration.isFinite, duration > 0 else {
                throw PhoneTestFailure("Expected a positive observation window in seconds.")
            }
            let app = app
            let status = app.staticTexts["arestia.home.connection-status"]
            #if targetEnvironment(simulator)
            if let pairing = environment["PHONE_TEST_FAKE_PAIRING"] {
                app.launchArguments = ["-tab", "home", "-flatdPairing", pairing]
            }
            #endif
            if app.launchArguments.isEmpty, app.state != .notRunning {
                log.begin("activate-app")
                app.activate()
            } else {
                if app.launchArguments.isEmpty { app.launchArguments = ["-tab", "home"] }
                log.begin("launch-app")
                app.launch()
            }
            if !status.exists {
                let tab = try PhoneUI.unique(in: app.tabBars.firstMatch, types: [.button],
                                             ids: ["arestia.tab.home"], labels: ["Home", "Zuhause"])
                if let tab, !tab.isSelected {
                    let label = tab.label
                    try PhoneUI.tap(tab) { log.begin("tap-home", text: label) }
                }
            }
            guard try PhoneUI.until(12, {
                try PhoneUI.checkUnlocked()
                return app.state == .runningForeground && status.exists ? true : nil
            }) != nil else {
                throw PhoneTestFailure("Home connection status was unavailable. Start with Arestia paired and its sheets closed.")
            }

            let end = log.elapsed + duration
            var last: String?
            var first = true
            repeat {
                guard app.state == .runningForeground else {
                    try PhoneUI.checkUnlocked()
                    throw PhoneTestFailure("Arestia left the foreground during observation.")
                }
                let current = status.exists ? status.label : nil
                if first || current != last {
                    log.record("connection-status", text: current, outcome: current == nil ? "unavailable" : "observed")
                    last = current
                    first = false
                }
                let remaining = end - log.elapsed
                if remaining > 0 { Thread.sleep(forTimeInterval: min(0.25, remaining)) }
            } while log.elapsed < end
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
            log.begin("terminate-app")
            app.terminate()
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
            try PhoneUI.openControlCenter()
            @MainActor func button() throws -> XCUIElement? {
                try PhoneUI.unique(in: springboard, types: [.button, .switch], ids: [kind], labels: labels)
            }
            guard let control = try PhoneUI.until(6, button) else {
                throw PhoneTestFailure("Put the named Arestia control on the first Control Center page.")
            }
            let initial = control.value as? String
            log.record("control-state", text: initial, outcome: initial == nil ? "unavailable" : "starting")
            let label = control.label
            try PhoneUI.tap(control) { log.begin("tap-control", text: label) }

            var last = initial
            var first = true
            var changedAt: Double?
            let settled = try PhoneUI.until(25) { () throws -> Bool? in
                try PhoneUI.checkUnlocked()
                let current = try button()?.value as? String
                if first || current != last {
                    log.record("control-state", text: current, outcome: current == nil ? "unavailable" : "observed")
                    if current != last { changedAt = log.elapsed }
                    first = false
                    last = current
                }
                if let changedAt, let current, log.elapsed - changedAt >= 1.5 {
                    log.record("control-state", text: current, outcome: "settled")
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

    @MainActor func testWiFi() throws {
        try run("wifi", onDeviceOnly: true) { state, log in
            try NetworkSettingsFlow.wifi(state: state, log: log)
        }
    }

    @MainActor func testNetworkLinkConditioner() throws {
        try run("nlc", onDeviceOnly: true) { profile, log in
            try NetworkSettingsFlow.conditioner(profile: profile, log: log)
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
        // XCTest can record an interaction failure without throwing. Keep cleanup reachable in those cases.
        continueAfterFailure = true
        let log = PhoneTestLog(flow: flow)
        defer { log.attach(to: self) }
        do {
            try PhoneUI.checkUnlocked()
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
