import XCTest

@MainActor
final class WatchHandoffUITests: XCTestCase {
    func testSendFromSetupLeavesPhoneIdle() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("iPhone only") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui_testing_reset", "-ui_testing_disable_sound", "-ui_testing_watch_paired"]
        app.launch()
        let quick = app.buttons["home_quick_timer"]
        XCTAssertTrue(quick.waitForExistence(timeout: 8))
        quick.tap()
        let quickSend = app.buttons["watch_send"]
        XCTAssertTrue(quickSend.wait(for: \.isHittable, toEqual: true, timeout: 5))
        quickSend.tap()
        XCTAssertTrue(app.buttons["quick_start"].isHittable)
        XCTAssertFalse(app.staticTexts["quick_phase"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        for type in ["interval", "pace"] {
            let manage = app.buttons["\(type)_manage_button"]
            XCTAssertTrue(manage.waitForExistence(timeout: 8))
            manage.tap()
            app.buttons["\(type)_add_plan_toolbar_button"].tap()
            app.buttons["\(type)_editor_save_bar_button"].tap()
            let send = app.buttons["watch_send"]
            XCTAssertTrue(send.wait(for: \.isHittable, toEqual: true, timeout: 5))
            send.tap()
            XCTAssertTrue(app.buttons["\(type)_start_training_button"].isHittable)
            XCTAssertFalse(app.buttons["training_pause_resume"].exists)
            app.navigationBars.buttons.firstMatch.tap()
        }
    }
}
