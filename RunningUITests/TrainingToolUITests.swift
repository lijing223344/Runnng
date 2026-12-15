import XCTest

@MainActor
final class TrainingToolUITests: XCTestCase {
    private func launch(language: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ui_testing_reset", "-ui_testing_disable_sound", "-app_language", language,
                               "-AppleLanguages", "(\(language))", "-AppleLocale", language == "en" ? "en_US" : "zh_CN"]
        app.launch()
        return app
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.lifetime = .keepAlways
        shot.name = name
        add(shot)
    }

    func testZeroRestTimerFinishesOnceAndDismissesWithoutStopAlert() {
        let app = launch(language: "zh-Hans")
        let timer = app.buttons["home_quick_timer"]
        XCTAssertTrue(timer.waitForExistence(timeout: 8))
        timer.tap()
        for (field, seconds) in [("quick_work", 1), ("quick_rest", 0)] {
            let edit = app.buttons["quick_edit_" + field]
            XCTAssertTrue(edit.waitForExistence(timeout: 5))
            edit.tap()
            let wheel = app.pickerWheels.element(boundBy: 1)
            XCTAssertTrue(wheel.waitForExistence(timeout: 4))
            wheel.adjust(toPickerWheelValue: "\(seconds) 秒")
            app.buttons["完成"].tap()
        }
        XCTAssertEqual(app.staticTexts["quick_total"].label, "00:08")
        app.buttons["quick_start"].tap()
        let done = app.buttons["完成"]
        XCTAssertTrue(done.waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts["quick_phase"].label, "训练完成")
        XCTAssertEqual(app.staticTexts["quick_remaining"].label, "00:08")
        capture("interval-complete")
        done.tap()
        XCTAssertTrue(app.buttons["quick_start"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        // The setup view exists underneath the dismissing training screen.
        // Wait for its back button to receive taps before leaving the page.
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 6))
        back.tap()
        let history = app.buttons["home_tab_history"]
        XCTAssertTrue(history.wait(for: \.isHittable, toEqual: true, timeout: 6))
        history.tap()
        let records = app.buttons.matching(identifier: "history_quick_timer")
        XCTAssertTrue(records.firstMatch.waitForExistence(timeout: 4))
        XCTAssertEqual(records.count, 1)
    }

    func testIntervalPresetPauseResumeHistory() {
        let app = launch(language: "zh-Hans")
        let timer = app.buttons["home_quick_timer"]
        XCTAssertTrue(timer.waitForExistence(timeout: 8))
        capture("home")
        timer.tap()
        let total = app.staticTexts["quick_total"]
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(total.label, "07:30")
        app.buttons["quick_example_20"].tap()
        XCTAssertEqual(total.label, "03:50")
        capture("interval")
        app.buttons["quick_edit_quick_work"].tap()
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 3))
        app.buttons["取消"].tap()
        XCTAssertEqual(total.label, "03:50")
        app.buttons["quick_start"].tap()
        let toggle = app.buttons["training_pause_resume"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        let remaining = app.staticTexts["quick_remaining"]
        let held = remaining.label
        XCTAssertTrue(app.staticTexts["quick_phase"].label.contains("暂停"))
        Thread.sleep(forTimeInterval: 1.1)
        XCTAssertEqual(held, remaining.label)
        toggle.tap()
        let running = NSPredicate(format: "label == %@", "训练")
        let phase = app.staticTexts["quick_phase"]
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: running, object: phase)], timeout: 10), .completed)
        XCTAssertEqual(phase.label, "训练")
        capture("interval-live")
        app.buttons["停止"].tap()
        app.alerts.buttons["确定"].tap()
        XCTAssertTrue(app.buttons["quick_start"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["home_tab_history"].tap()
        let replay = app.buttons["history_quick_timer"]
        XCTAssertTrue(replay.waitForExistence(timeout: 4))
        XCTAssertTrue(replay.label.contains("间歇计时器"))
        capture("history")
        replay.tap()
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(total.label, "03:50")
        XCTAssertFalse(toggle.exists)
    }

    func testChineseTapTempoAndPreview() {
        let app = launch(language: "zh-Hans")
        let open = app.buttons["home_metronome"]
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        open.tap()
        let tap = app.buttons["tempo_tap"]
        XCTAssertTrue(tap.waitForExistence(timeout: 4))
        app.buttons["tempo_160"].tap()
        app.buttons["tempo_mallet"].tap()
        XCTAssertTrue(app.buttons["tempo_mallet"].isSelected)
        capture("metronome-cn")
        tap.tap()
        Thread.sleep(forTimeInterval: 0.4)
        tap.tap()
        let tempo = Int(app.staticTexts["tempo_bpm"].label) ?? 0
        XCTAssertTrue((40...150).contains(tempo))
        if app.frame.width >= 700 {
            defer { XCUIDevice.shared.orientation = .portrait }
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(app.buttons["tempo_play"].isHittable)
            XCTAssertGreaterThan(app.frame.width, app.frame.height)
            capture("metronome-wide")
        }
    }

    func testMetronomeCanRetuneChangeVoiceAndStop() {
        let app = launch(language: "en")
        let open = app.buttons["home_metronome"]
        XCTAssertTrue(open.waitForExistence(timeout: 8))
        open.tap()
        let bpm = app.staticTexts["tempo_bpm"]
        XCTAssertTrue(bpm.waitForExistence(timeout: 4))
        XCTAssertEqual(bpm.label, "170")
        app.buttons["tempo_180"].tap()
        app.buttons["tempo_plus"].tap()
        XCTAssertEqual(bpm.label, "181")
        let play = app.buttons["tempo_play"]
        play.tap()
        XCTAssertEqual(play.label, "Stop")
        app.buttons["tempo_minus"].tap()
        XCTAssertEqual(bpm.label, "180")
        capture("metronome")
        let tone = app.buttons["tempo_glass"]
        if !tone.isHittable || tone.frame.maxY > play.frame.minY { app.swipeUp() }
        tone.tap()
        XCTAssertTrue(tone.isSelected)
        app.buttons["Every 3"].tap()
        capture("metronome-sounds")
        play.tap()
        XCTAssertEqual(play.label, "Start")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        open.tap()
        XCTAssertEqual(bpm.label, "180")
        XCTAssertTrue(tone.isSelected)
    }
}
