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

    func testUpperBodyIsOptional() {
        XCTAssert(app.buttons["Calibrate position"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Settings"].tap()
        set("Send VMC protocol", on: true)
        // Settings are kept between runs, also by one that failed halfway.
        set("Track upper body", on: false)
        app.tabBars.buttons["Track"].tap()
        XCTAssert(app.staticTexts["Tracking both arms"].waitForNonExistence(timeout: 5))
        app.tabBars.buttons["Settings"].tap()
        set("Track upper body", on: true)
        XCTAssert(app.sliders["Lean strength"].exists && app.sliders["Move/Lean ratio"].exists)
        let slider = app.sliders["Body tracking rate"].firstMatch, field = app.textFields["Body tracking frames per second"]
        slider.adjust(toNormalizedSliderPosition: 1)
        XCTAssertEqual(field.value as? String, "60")
        type("99", into: field)
        XCTAssertEqual(field.value as? String, "60")
        type("7", into: field)
        XCTAssertEqual(slider.value as? String, "7 fps")
        snapshot("upper-body-settings")
        slider.adjust(toNormalizedSliderPosition: 0.5)
        XCTAssertEqual(field.value as? String, "30")
        app.tabBars.buttons["Track"].tap()
        XCTAssert(app.staticTexts["Tracking both arms"].waitForExistence(timeout: 5))
        XCTAssert(app.staticTexts["Tracking your left hand"].waitForExistence(timeout: 5))
        snapshot("upper-body")
        app.tabBars.buttons["Settings"].tap()
        set("Track upper body", on: false)
        set("Send VMC protocol", on: false)
        app.tabBars.buttons["Track"].tap()
        XCTAssert(app.staticTexts["Tracking both arms"].waitForNonExistence(timeout: 5))
    }

    func testStreamingHidesUI() {
        app.tabBars.buttons["Streaming"].tap()
        XCTAssert(app.buttons["Hide controls"].waitForExistence(timeout: 5))
        snapshot("streaming")
        app.buttons["Hide controls"].tap()
        XCTAssert(app.buttons["Show controls"].waitForExistence(timeout: 5))
        let tab = app.tabBars.buttons["Track"]
        let hidden = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { !tab.exists || !tab.isHittable }
        }, evaluatedWith: nil)
        wait(for: [hidden], timeout: 5)
        snapshot("streaming-hidden")
        app.buttons["Show controls"].tap()
        XCTAssert(tab.waitForExistence(timeout: 5))
        tab.tap()
        XCTAssert(app.buttons["Calibrate position"].waitForExistence(timeout: 5))
        snapshot("after-streaming")
    }

    func testPhoneAddress() {
        app.tabBars.buttons["Settings"].tap()
        set("Send VTube Studio protocol", on: true)
        XCTAssert(app.staticTexts["VTube Studio Compatible Output"].exists)
        let field = app.textFields["IP address"]
        XCTAssert(field.waitForExistence(timeout: 5))
        XCTAssertFalse(field.isEnabled)
        snapshot("address")
        // Depends on the Mac's networks.
        let all = app.buttons["Show all IP addresses"]
        guard all.exists else { return }
        all.tap()
        XCTAssert(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS ': ' AND label CONTAINS '.'")).firstMatch.waitForExistence(timeout: 5))
        snapshot("addresses")
    }

    func testLimitedBodyWarning() {
        app.terminate()
        app.launchArguments = ["-limitedBody", "YES"]
        app.launch()
        app.tabBars.buttons["Settings"].tap()
        set("Send VMC protocol", on: true)
        let alert = app.alerts["Limited body tracking"]
        // Left on by a test that failed halfway.
        if alert.waitForExistence(timeout: 1) { alert.buttons["Turn off"].tap() }
        set("Track upper body", on: true)
        XCTAssert(alert.waitForExistence(timeout: 5))
        snapshot("limited-body")
        alert.buttons["Turn off"].tap()
        XCTAssertEqual(app.switches["Track upper body"].firstMatch.value as? String, "0")
        set("Track upper body", on: true)
        alert.buttons["Use anyway"].tap()
        XCTAssertEqual(app.switches["Track upper body"].firstMatch.value as? String, "1")
        set("Track upper body", on: false)
        set("Send VMC protocol", on: false)
    }

    func testLowLightNotice() {
        let notice = app.staticTexts["Your environment could be too dark for steady tracking."]
        XCTAssert(app.buttons["Calibrate position"].waitForExistence(timeout: 5))
        XCTAssertFalse(notice.exists)
        app.terminate()
        app.launchArguments = ["-tooDark", "YES"]
        app.launch()
        XCTAssert(notice.waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["ISO: 1600 (target: 800 or lower)"].exists)
        XCTAssert(app.staticTexts["Exposure: 1/61 s"].exists)
        snapshot("too-dark")
    }

    func testLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let turned = expectation(for: NSPredicate { app, _ in
            MainActor.assumeIsolated { (app as! XCUIApplication).frame.width > (app as! XCUIApplication).frame.height }
        }, evaluatedWith: app)
        wait(for: [turned], timeout: 10)
        // Scrolls to it.
        app.buttons["Calibrate position"].tap()
        XCTAssert(app.staticTexts["Sit normally and look at your monitor."].waitForExistence(timeout: 3))
        XCTAssert(app.buttons["Cancel"].isHittable)
        snapshot("landscape-calibrating")
        XCTAssert(app.staticTexts["Calibrated"].waitForExistence(timeout: 30))
        snapshot("landscape-done")
        app.buttons["Done"].tap()
        // Swiping the app itself does nothing in landscape.
        for _ in 0..<4 where !app.staticTexts["Corrected"].isHittable { app.collectionViews.firstMatch.swipeUp() }
        XCTAssert(app.staticTexts["Corrected"].isHittable)
        snapshot("landscape-movement")
    }

    private func set(_ name: String, on: Bool) {
        let toggle = app.switches[name].firstMatch
        for _ in 0..<4 where !toggle.isHittable { app.swipeUp(velocity: .slow) }
        for _ in 0..<4 where !toggle.isHittable { app.swipeDown(velocity: .slow) }
        // The row is the switch for accessibility, but only its knob reacts.
        if (toggle.value as? String == "1") != on { toggle.switches.firstMatch.tap() }
        XCTAssertEqual(toggle.value as? String, on ? "1" : "0")
    }

    private func type(_ text: String, into field: XCUIElement) {
        field.tap()
        // The old number gets selected.
        XCTAssert(app.menuItems.firstMatch.waitForExistence(timeout: 2) || app.keyboards.firstMatch.exists)
        field.typeText(text)
        app.buttons["Done"].tap()
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
