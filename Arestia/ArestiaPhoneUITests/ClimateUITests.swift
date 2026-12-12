import Foundation
import XCTest

#if targetEnvironment(simulator)
nonisolated final class ClimateUITests: XCTestCase {
    @MainActor func testFlatTemperatureAndPlacesGroupedByRoom() throws {
        let app = try launch(at: ["-openClimate"])
        let flat = app.descendants(matching: .any)["arestia.climate.summary"]
        XCTAssertTrue(flat.waitForExistence(timeout: 12))
        XCTAssertTrue(flat.label.contains("20.1\u{202F}°C"))
        XCTAssertTrue(flat.label.contains("Mean of the living-room sensors"))

        let rows = [
            "arestia.climate.room.living", "Desk", "Bed",
            "arestia.climate.room.kitchen", "Kitchen",
            "arestia.climate.room.hall", "Hall sensor",
            "arestia.climate.room.bath", "Mobile sensor",
        ].map { app.staticTexts[$0] }
        for row in rows {
            XCTAssertTrue(row.exists, "Missing \(row)")
        }
        for (above, below) in zip(rows, rows.dropFirst()) {
            XCTAssertLessThan(above.frame.midY, below.frame.midY, "\(above.label) should precede \(below.label)")
        }
    }

    @MainActor func testSliderEndsAndOffStepping() throws {
        let app = try launch(at: ["-scrollTo", "climate"])
        let slider = app.sliders["Target"]
        let raise = app.buttons["Raise the target"]
        let lower = app.buttons["Lower the target"]
        XCTAssertTrue(slider.waitForExistence(timeout: 12))

        // The 12.3 °C target is outside the slider range. Its thumb is one stop above Off.
        let startingTarget = "12.3\u{202F}°C"
        let minimumThumb = 0.13
        assertTarget(slider, startingTarget)
        slider.coordinate(withNormalizedOffset: CGVector(dx: minimumThumb, dy: 0.5)).press(forDuration: 0.15)
        let sending = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Sending")).firstMatch
        let noCommand = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: sending)
        noCommand.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [noCommand], timeout: 1.5), .completed)
        XCTAssertEqual(slider.value as? String, startingTarget)

        drag(slider, from: minimumThumb, to: 0.99)
        assertTarget(slider, "26.0\u{202F}°C")
        XCTAssertFalse(raise.isEnabled)

        drag(slider, from: 0.92, to: 0.01)
        assertTarget(slider, "Off")
        XCTAssertTrue(app.staticTexts["Off · frost protection"].waitForExistence(timeout: 8))
        XCTAssertFalse(lower.isEnabled)

        raise.tap()
        assertTarget(slider, "16.0\u{202F}°C")
        XCTAssertTrue(app.staticTexts["Valve closed"].waitForExistence(timeout: 8))

        lower.tap()
        assertTarget(slider, "Off")
        XCTAssertTrue(app.staticTexts["Off · frost protection"].waitForExistence(timeout: 8))
    }

    @MainActor private func launch(at arguments: [String]) throws -> XCUIApplication {
        guard let pairing = ProcessInfo.processInfo.environment["PHONE_TEST_FAKE_PAIRING"] else {
            throw XCTSkip("Set PHONE_TEST_FAKE_PAIRING for a loopback fake flatd.")
        }
        let code = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(pairing.utf8)) as? [String: String])
        let url = try XCTUnwrap(code["url"].flatMap(URL.init(string:)))
        guard url.scheme == "https", url.host() == "127.0.0.1" else {
            throw XCTSkip("Climate UI tests require the loopback fake flatd.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "home", "-flatdPairing", pairing, "-AppleLanguages", "(en)",
                               "-AppleLocale", "en_GB", "-appearance", "light"] + arguments
        app.launch()
        return app
    }

    @MainActor private func assertTarget(_ slider: XCUIElement, _ value: String) {
        let predicate = NSPredicate(format: "value == %@", value)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: slider)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed, "Expected target \(value)")
    }

    @MainActor private func drag(_ slider: XCUIElement, from start: CGFloat, to end: CGFloat) {
        let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
        let destination = slider.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5))
        thumb.press(forDuration: 0.1, thenDragTo: destination)
    }
}
#endif
