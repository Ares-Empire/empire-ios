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

        // The 12.3 °C fixture places the thumb one stop above Off. The valve changes if flatd takes 16 °C.
        let startingStatus = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Heating · valve 40")).firstMatch
        let minimumPosition = 1.0 / 21
        let minimumThumb = 0.13
        XCTAssertTrue(startingStatus.waitForExistence(timeout: 8))
        XCTAssertEqual(slider.normalizedSliderPosition, minimumPosition, accuracy: 0.02)
        slider.coordinate(withNormalizedOffset: CGVector(dx: minimumThumb, dy: 0.5)).press(forDuration: 0.15)
        let sending = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@",
                                                           "Sending", "Setting")).firstMatch
        let noCommand = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: sending)
        noCommand.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [noCommand], timeout: 1.5), .completed)
        XCTAssertTrue(startingStatus.exists)
        XCTAssertEqual(slider.normalizedSliderPosition, minimumPosition, accuracy: 0.02)

        drag(in: app, slider, from: minimumThumb, to: 0.99)
        let maximumStatus = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Heating · valve 100")).firstMatch
        XCTAssertTrue(maximumStatus.waitForExistence(timeout: 8))
        XCTAssertEqual(slider.normalizedSliderPosition, 1, accuracy: 0.02)
        XCTAssertFalse(raise.isEnabled)

        drag(in: app, slider, from: 0.92, to: 0.01)
        XCTAssertTrue(app.staticTexts["Off · frost protection"].waitForExistence(timeout: 8))
        XCTAssertEqual(slider.normalizedSliderPosition, 0, accuracy: 0.02)
        XCTAssertFalse(lower.isEnabled)

        raise.tap()
        XCTAssertTrue(app.staticTexts["Valve closed"].waitForExistence(timeout: 8))
        XCTAssertEqual(slider.normalizedSliderPosition, minimumPosition, accuracy: 0.02)

        lower.tap()
        XCTAssertTrue(app.staticTexts["Off · frost protection"].waitForExistence(timeout: 8))
        XCTAssertEqual(slider.normalizedSliderPosition, 0, accuracy: 0.02)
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

    @MainActor private func drag(in app: XCUIApplication, _ slider: XCUIElement, from start: CGFloat, to end: CGFloat) {
        let frame = slider.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let thumb = origin.withOffset(CGVector(dx: frame.minX + frame.width * start, dy: frame.midY))
        let destination = origin.withOffset(CGVector(dx: frame.minX + frame.width * end, dy: frame.midY))
        thumb.press(forDuration: 0.05, thenDragTo: destination, withVelocity: .fast, thenHoldForDuration: 0.1)
    }
}
#endif
