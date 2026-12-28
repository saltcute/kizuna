import XCTest

/// Runs in the Simulator, where the app uses a made-up face in front of a phone 30° to the user's
/// left and 12° below. It follows the prompts, so the real flow can be tapped through.
@MainActor
final class CalibrationUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launch()
    }

    func testPositionCalibration() {
        app.buttons["Calibrate position"].tap()
        // Later prompts can come and go between two looks at the screen.
        XCTAssert(app.staticTexts["Sit normally and look at your monitor."].waitForExistence(timeout: 3))
        snapshot("calibrating")
        XCTAssert(app.staticTexts["Calibrated"].waitForExistence(timeout: 25))
        XCTAssert(app.staticTexts["The phone is 30° to your left and 12° below you."].exists)
        snapshot("position-done")
        app.buttons["Done"].tap()
        app.swipeUp()
        XCTAssert(app.staticTexts["Corrected"].waitForExistence(timeout: 5))
        snapshot("movement")
    }

    func testFaceCalibration() {
        app.buttons["Calibrate face"].tap()
        XCTAssert(app.staticTexts["Calibrated"].waitForExistence(timeout: 30))
        app.buttons["Done"].tap()
        app.tabBars.buttons["Blendshapes"].tap()
        XCTAssert(app.staticTexts["Eyes"].waitForExistence(timeout: 5))
        snapshot("shapes")
        app.tabBars.buttons["Settings"].tap()
        snapshot("settings")
    }

    func testCancel() {
        app.buttons["Calibrate position"].tap()
        app.buttons["Cancel"].tap()
        XCTAssert(app.buttons["Calibrate position"].waitForExistence(timeout: 5))
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
