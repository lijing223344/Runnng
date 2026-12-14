import XCTest

@MainActor
final class ContinuityUITests: XCTestCase {
    private func capture(_ title: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = title
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testFieldActivityRunsBehindHomeAndRespectsManualPause() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui_testing_reset", "-ui_testing_disable_sound", "-app_language", "zh-Hans",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN",
                               "-ui_testing_seed_roster", "-ui_testing_open_field_tests", "-ui_testing_field_test_time_scale", "2"]
        app.launch()
        defer { app.terminate() }
        let start = app.buttons["field_test_start_button"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        app.buttons.matching(identifier: "field_test_family_picker").element(boundBy: 1).tap()
        start.tap()
        let pause = app.buttons["field_test_live_pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 12))
        Thread.sleep(forTimeInterval: 5)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        capture("Field-running")
        app.activate()
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        let resume = pause.label
        capture("Field-paused")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        capture("Field-held")
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let top = home.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.005))
        top.press(forDuration: 0.1, thenDragTo: home.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.85)))
        Thread.sleep(forTimeInterval: 1)
        capture("Field-lock-card")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        XCTAssertEqual(pause.label, resume)
        pause.tap()
        XCTAssertNotEqual(pause.label, resume)
        capture("Field-resumed")
    }
}
