import XCTest

final class RunningUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        XCUIApplication().terminate()
    }

    private func launchApp(
        language: String = "en",
        locale: String = "en_US",
        additionalArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        if app.state != .notRunning {
            app.terminate()
        }
        app.launchArguments += [
            "-ui_testing_reset",
            "-ui_testing_disable_sound",
            "-AppleLanguages",
            "(\(language))",
            "-AppleLocale",
            locale,
            "-app_language",
            language
        ]
        app.launchArguments += additionalArguments
        app.launch()
        return app
    }

    private func assertMinimumTapTarget(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let frame = element.frame
        let shortestSide = min(frame.width, frame.height)
        // XCUI can report a 44 pt frame as 43.99999999999997 after rotation.
        if shortestSide < 44 {
            XCTAssertEqual(shortestSide, 44, accuracy: 1e-9, "Touch target: \(frame)", file: file, line: line)
        }
    }

    private func captureReferenceScreenshot(
        name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        // Best-effort file copy: the attachment above is authoritative.
        // Device sandboxes deny arbitrary /tmp paths, so write into the
        // runner's own temporary directory and never fail the test on IO.
        let screenshotsDirectory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("mini-hurdle-ui", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: screenshotsDirectory, withIntermediateDirectories: true)
            let screenshotURL = screenshotsDirectory.appendingPathComponent("\(name).png")
            try screenshot.pngRepresentation.write(to: screenshotURL)
        } catch {
            // Intentionally non-fatal — see note above.
        }
    }

    @discardableResult
    private func waitUntil(
        timeout: TimeInterval,
        pollInterval: TimeInterval = 0.1,
        condition: () -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(pollInterval))
        }
        return condition()
    }

    private func openPaceTrainingPlans(_ app: XCUIApplication) {
        let manage = app.buttons["pace_manage_button"]
        XCTAssertTrue(waitUntil(timeout: 10) { manage.exists && manage.isHittable })
        manage.tap()
        XCTAssertTrue(app.buttons["pace_add_plan_toolbar_button"].waitForExistence(timeout: 10))
    }

    private func addDefaultPaceGroup(_ app: XCUIApplication) {
        let addPlan = app.buttons["pace_add_plan_toolbar_button"]
        XCTAssertTrue(addPlan.waitForExistence(timeout: 3))
        addPlan.tap()

        let save = app.buttons["pace_editor_save_bar_button"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        save.tap()

        XCTAssertTrue(addPlan.waitForExistence(timeout: 3))
    }

    private func openIntervalTrainingPlans(_ app: XCUIApplication) {
        let manage = app.buttons["interval_manage_button"]
        XCTAssertTrue(waitUntil(timeout: 10) { manage.exists && manage.isHittable })
        manage.tap()
        XCTAssertTrue(app.buttons["interval_add_plan_toolbar_button"].waitForExistence(timeout: 10))
    }

    private func addDefaultIntervalGroup(_ app: XCUIApplication) {
        let addPlan = app.buttons["interval_add_plan_toolbar_button"]
        XCTAssertTrue(addPlan.waitForExistence(timeout: 3))
        addPlan.tap()

        let save = app.buttons["interval_editor_save_bar_button"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        save.tap()

        XCTAssertTrue(addPlan.waitForExistence(timeout: 3))
    }

    private func stopActiveTraining(_ app: XCUIApplication) {
        let stop = app.buttons["Stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()

        let confirm = app.alerts.buttons["Confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
    }

    private func openSettingsTab(_ app: XCUIApplication) {
        let settingsTab = app.buttons["home_tab_settings"]
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 5))
        settingsTab.tap()
        XCTAssertTrue(
            app.buttons["settings_login_button"].waitForExistence(timeout: 3)
            || app.buttons["settings_logout_button"].waitForExistence(timeout: 3)
        )
    }

    private func openMiniHurdleModule(_ app: XCUIApplication) {
        let miniHurdleEntry = app.buttons["mini_hurdle_open_button"]
        XCTAssertTrue(miniHurdleEntry.waitForExistence(timeout: 5))
        miniHurdleEntry.tap()
        XCTAssertTrue(app.scrollViews["mini_hurdle_scroll"].waitForExistence(timeout: 3))
    }

    private func replaceText(in element: XCUIElement, with text: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 3))
        element.tap()

        if let currentValue = element.value as? String,
           currentValue.isEmpty == false,
           currentValue != element.placeholderValue {
            let deleteSequence = String(repeating: XCUIKeyboardKey.delete.rawValue, count: currentValue.count)
            element.typeText(deleteSequence)
        }

        element.typeText(text)
    }

    private func waitForLabel(
        of element: XCUIElement,
        equals expectedLabel: String,
        timeout: TimeInterval = 3
    ) -> Bool {
        waitUntil(timeout: timeout) {
            element.exists && element.label == expectedLabel
        }
    }

    private func scrollToTop(_ scrollView: XCUIElement) {
        for _ in 0..<5 {
            scrollView.swipeDown()
        }
    }

    private func makeElementHittable(
        _ element: XCUIElement,
        in scrollView: XCUIElement,
        swipingUp maxSwipes: Int = 6
    ) {
        if element.waitForExistence(timeout: 1), element.isHittable {
            return
        }

        for _ in 0..<maxSwipes {
            scrollView.swipeUp()
            if element.waitForExistence(timeout: 1), element.isHittable {
                return
            }
        }
    }

    func test400ModelGeneratesPaceDraftPlan() throws {
        let app = launchApp()

        let modelEntry = app.buttons["model_400_open_button"]
        XCTAssertTrue(modelEntry.waitForExistence(timeout: 5))
        modelEntry.tap()

        let targetTimeTrigger = app.buttons["model_400_target_time_field"]
        XCTAssertTrue(targetTimeTrigger.waitForExistence(timeout: 3))
        targetTimeTrigger.tap()

        let floatingInputField = app.textFields["floating_input_textfield"]
        XCTAssertTrue(floatingInputField.waitForExistence(timeout: 3))
        floatingInputField.tap()
        floatingInputField.typeText("57")

        let floatingInputConfirm = app.buttons["floating_input_confirm"]
        XCTAssertTrue(floatingInputConfirm.waitForExistence(timeout: 3))
        assertMinimumTapTarget(floatingInputConfirm)
        floatingInputConfirm.tap()

        let sheetDismissed = waitUntil(timeout: 3) { !floatingInputConfirm.exists }
        if !sheetDismissed {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "floating-sheet-still-up"
            shot.lifetime = .keepAlways
            add(shot)
        }
        XCTAssertTrue(sheetDismissed, "Floating input sheet did not dismiss after one confirm tap")

        let generateButton = app.buttons["model_400_generate_button"]
        XCTAssertTrue(generateButton.waitForExistence(timeout: 3))
        // Landscape iPad may keep the CTA below the fold — bring it on
        // screen before tapping (off-screen taps silently do nothing).
        var generateScrollAttempts = 0
        while !generateButton.isHittable && generateScrollAttempts < 6 {
            app.swipeUp()
            generateScrollAttempts += 1
        }
        XCTAssertTrue(
            generateButton.isHittable,
            "Generate CTA not hittable: frame=\(generateButton.frame) window=\(app.frame) swipes=\(generateScrollAttempts)"
        )
        generateButton.tap()

        // Audit A3 flow: generation stays on this page and confirms with a
        // banner; navigation happens through its "View" action.
        let viewPlanButton = app.buttons["model_400_view_plan_button"]
        let bannerAppeared = viewPlanButton.waitForExistence(timeout: 5)
        if !bannerAppeared {
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "generate-no-banner"
            shot.lifetime = .keepAlways
            add(shot)
        }
        XCTAssertTrue(bannerAppeared)
        viewPlanButton.tap()

        let startButton = app.buttons["pace_start_training_button"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 5))

        let duplicateButtons = app.buttons.matching(identifier: "Duplicate group")
        XCTAssertTrue(waitUntil(timeout: 3) { duplicateButtons.count == 1 })
    }

    func test400ModelTargetFieldReplacesDefaultValue() throws {
        let app = launchApp()

        let modelEntry = app.buttons["model_400_open_button"]
        XCTAssertTrue(modelEntry.waitForExistence(timeout: 5))
        modelEntry.tap()

        let targetTimeTrigger = app.buttons["model_400_target_time_field"]
        XCTAssertTrue(targetTimeTrigger.waitForExistence(timeout: 3))
        targetTimeTrigger.tap()

        let floatingInputField = app.textFields["floating_input_textfield"]
        XCTAssertTrue(floatingInputField.waitForExistence(timeout: 3))
        floatingInputField.tap()
        floatingInputField.typeText("50")

        let floatingInputConfirm = app.buttons["floating_input_confirm"]
        XCTAssertTrue(floatingInputConfirm.waitForExistence(timeout: 3))
        assertMinimumTapTarget(floatingInputConfirm)
        floatingInputConfirm.tap()

        XCTAssertTrue(waitUntil(timeout: 3) { !floatingInputConfirm.exists }, "Floating input sheet did not dismiss after one confirm tap")

        let generateButton = app.buttons["model_400_generate_button"]
        XCTAssertTrue(generateButton.waitForExistence(timeout: 3))
        // Landscape iPad may keep the CTA below the fold — bring it on
        // screen before tapping (off-screen taps silently do nothing).
        var generateScrollAttempts = 0
        while !generateButton.isHittable && generateScrollAttempts < 6 {
            app.swipeUp()
            generateScrollAttempts += 1
        }
        generateButton.tap()

        // Audit A3 flow: the banner confirms generation; follow it to the
        // pace list and assert the generated plan name there. On device the
        // app can stay busy (CloudKit, haptics) — retry the tap if the
        // banner does not surface in time.
        let viewPlanButton = app.buttons["model_400_view_plan_button"]
        var bannerAppeared = viewPlanButton.waitForExistence(timeout: 5)
        var generateTaps = 1
        while !bannerAppeared && generateTaps < 3 {
            generateTaps += 1
            if generateButton.isHittable { generateButton.tap() }
            bannerAppeared = viewPlanButton.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(bannerAppeared, "Generation banner did not appear after \(generateTaps) generate taps")
        // A busy device can delay event delivery past the banner's 5s
        // auto-hide — re-check and re-generate if it expired before the tap.
        if !viewPlanButton.exists {
            if generateButton.isHittable { generateButton.tap() }
            XCTAssertTrue(viewPlanButton.waitForExistence(timeout: 5))
        }
        viewPlanButton.tap()

        let generatedTitle = app.staticTexts["Women 400m 50.00 - 50m"]
        XCTAssertTrue(generatedTitle.waitForExistence(timeout: 5))
    }

    func testMiniHurdleModuleRendersInChineseAndCapturesReferenceScreens() throws {
        let app = launchApp(language: "zh-Hans", locale: "zh_CN")

        let miniHurdleEntry = app.buttons["mini_hurdle_open_button"]
        XCTAssertTrue(miniHurdleEntry.waitForExistence(timeout: 5))
        miniHurdleEntry.tap()

        XCTAssertTrue(app.navigationBars.staticTexts["小栏架栏距"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.scrollViews["mini_hurdle_scroll"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["选择运动员"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["GT 下肢长（大转子高度）"].waitForExistence(timeout: 3))

        captureReferenceScreenshot(name: "mini-hurdle-top")

        let scrollView = app.scrollViews["mini_hurdle_scroll"]
        scrollView.swipeUp()

        XCTAssertTrue(app.staticTexts["摆点方案"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["本次摆栏结果"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["2.02 米"].waitForExistence(timeout: 3))

        captureReferenceScreenshot(name: "mini-hurdle-middle")

        scrollView.swipeUp()
        scrollView.swipeUp()

        XCTAssertTrue(app.staticTexts["加栏顺序"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["调距判断"].waitForExistence(timeout: 3))

        captureReferenceScreenshot(name: "mini-hurdle-bottom")
    }

    func testMiniHurdleModuleStagesVisualInspectionInChinese() throws {
        let app = launchApp(language: "zh-Hans", locale: "zh_CN")

        let miniHurdleEntry = app.buttons["mini_hurdle_open_button"]
        XCTAssertTrue(miniHurdleEntry.waitForExistence(timeout: 5))
        miniHurdleEntry.tap()

        XCTAssertTrue(app.staticTexts["选择运动员"].waitForExistence(timeout: 8))
        let scrollView = app.scrollViews["mini_hurdle_scroll"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 3))

        sleep(4)
        scrollView.swipeUp()
        XCTAssertTrue(app.staticTexts["本次摆栏结果"].waitForExistence(timeout: 5))

        sleep(4)
        scrollView.swipeUp()
        scrollView.swipeUp()
        XCTAssertTrue(app.staticTexts["调距判断"].waitForExistence(timeout: 5))

        sleep(4)
    }

    func testMiniHurdleDirectLaunchStagesVisualInspectionInChinese() throws {
        let app = XCUIApplication()
        if app.state != .notRunning {
            app.terminate()
        }
        app.launchArguments += [
            "-ui_testing_reset",
            "-ui_testing_disable_sound",
            "-ui_testing_open_mini_hurdle",
            "-AppleLanguages",
            "(zh-Hans)",
            "-AppleLocale",
            "zh_CN",
            "-app_language",
            "zh-Hans"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["选择运动员"].waitForExistence(timeout: 8))
        let scrollView = app.scrollViews["mini_hurdle_scroll"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 3))

        sleep(5)
        scrollView.swipeUp()
        XCTAssertTrue(app.staticTexts["本次摆栏结果"].waitForExistence(timeout: 5))

        sleep(5)
        scrollView.swipeUp()
        scrollView.swipeUp()
        XCTAssertTrue(app.staticTexts["调距判断"].waitForExistence(timeout: 5))

        sleep(5)
    }

    func testMiniHurdleMeasurementReferenceCapturesUpperAndLowerScreens() throws {
        let app = XCUIApplication()
        if app.state != .notRunning {
            app.terminate()
        }
        app.launchArguments += [
            "-ui_testing_reset",
            "-ui_testing_disable_sound",
            "-ui_testing_open_mini_hurdle",
            "-ui_testing_mini_hurdle_section",
            "measurement",
            "-AppleLanguages",
            "(zh-Hans)",
            "-AppleLocale",
            "zh_CN",
            "-app_language",
            "zh-Hans"
        ]
        app.launch()

        let scrollView = app.scrollViews["mini_hurdle_scroll"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["方法与依据"].waitForExistence(timeout: 5))

        // Audit MH-10: expand the collapsed diagram before asserting it.
        let illustrationToggle = app.buttons["mini_hurdle_measurement_illustration_toggle"]
        XCTAssertTrue(illustrationToggle.waitForExistence(timeout: 5))
        illustrationToggle.tap()
        XCTAssertTrue(app.images["mini_hurdle_measurement_full_image"].waitForExistence(timeout: 5))

        captureReferenceScreenshot(name: "mini-hurdle-measurement-upper")

        let detailToggle = app.buttons["mini_hurdle_measurement_detail_toggle"]
        XCTAssertTrue(detailToggle.waitForExistence(timeout: 3))
        detailToggle.tap()

        XCTAssertTrue(app.staticTexts["GT 测量口径"].waitForExistence(timeout: 5))
        captureReferenceScreenshot(name: "mini-hurdle-measurement-lower")
    }

    func testMiniHurdleMeasurementDiagramIsDirectAndActionable() throws {
        let app = XCUIApplication()
        if app.state != .notRunning {
            app.terminate()
        }
        app.launchArguments += [
            "-ui_testing_reset",
            "-ui_testing_disable_sound",
            "-ui_testing_open_mini_hurdle",
            "-ui_testing_mini_hurdle_section",
            "measurement",
            "-AppleLanguages",
            "(zh-Hans)",
            "-AppleLocale",
            "zh_CN",
            "-app_language",
            "zh-Hans"
        ]
        app.launch()

        let scrollView = app.scrollViews["mini_hurdle_scroll"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5))

        // Audit MH-10: the diagram now lives behind an opt-in disclosure —
        // expand it, then assert the diagram is rendered and actionable.
        let illustrationToggle = app.buttons["mini_hurdle_measurement_illustration_toggle"]
        XCTAssertTrue(illustrationToggle.waitForExistence(timeout: 5))
        illustrationToggle.tap()

        XCTAssertTrue(app.images["mini_hurdle_measurement_full_image"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["mini_hurdle_gt_marker"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any)["mini_hurdle_vertical_measure_line"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["mini_hurdle_measurement_detail_toggle"].waitForExistence(timeout: 3))
    }

    func testMiniHurdleMainTableMatchesWorkbookCumulativeCoordinates() throws {
        let app = XCUIApplication()
        if app.state != .notRunning {
            app.terminate()
        }
        app.launchArguments += [
            "-ui_testing_reset",
            "-ui_testing_disable_sound",
            "-ui_testing_open_mini_hurdle",
            "-ui_testing_mini_hurdle_section",
            "hurdles",
            "-AppleLanguages",
            "(zh-Hans)",
            "-AppleLocale",
            "zh_CN",
            "-app_language",
            "zh-Hans"
        ]
        app.launch()

        let scrollView = app.scrollViews["mini_hurdle_scroll"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["现场摆放表"].waitForExistence(timeout: 5))

        let firstPoint = app.staticTexts["mini_hurdle_point_1"]
        let firstSpacing = app.staticTexts["mini_hurdle_spacing_1"]
        let lastPoint = app.staticTexts["mini_hurdle_point_21"]

        XCTAssertTrue(firstPoint.waitForExistence(timeout: 5))
        XCTAssertTrue(firstSpacing.waitForExistence(timeout: 5))
        XCTAssertTrue(lastPoint.waitForExistence(timeout: 5))

        XCTAssertEqual(firstPoint.label, "10.155")
        XCTAssertEqual(firstSpacing.label, "1.61 米")
        XCTAssertEqual(lastPoint.label, "47.905")
    }

    func testMiniHurdleMainTableShowsContinuousExcelChainFromStartThroughAccMarks() throws {
        let app = XCUIApplication()
        if app.state != .notRunning {
            app.terminate()
        }
        app.launchArguments += [
            "-ui_testing_reset",
            "-ui_testing_disable_sound",
            "-ui_testing_open_mini_hurdle",
            "-ui_testing_mini_hurdle_section",
            "hurdles",
            "-AppleLanguages",
            "(zh-Hans)",
            "-AppleLocale",
            "zh_CN",
            "-app_language",
            "zh-Hans"
        ]
        app.launch()

        let scrollView = app.scrollViews["mini_hurdle_scroll"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5))

        let startPoint = app.staticTexts["mini_hurdle_sequence_point_0"]
        let acc7Point = app.staticTexts["mini_hurdle_sequence_point_7"]
        let hurdle1Point = app.staticTexts["mini_hurdle_point_1"]

        XCTAssertTrue(startPoint.waitForExistence(timeout: 5))
        XCTAssertTrue(acc7Point.waitForExistence(timeout: 5))
        XCTAssertTrue(hurdle1Point.waitForExistence(timeout: 5))

        XCTAssertEqual(startPoint.label, "0.00")
        XCTAssertEqual(acc7Point.label, "8.545")
        XCTAssertEqual(hurdle1Point.label, "10.155")

        captureReferenceScreenshot(name: "mini-hurdle-hurdles-chain")
    }

    func testMiniHurdleAthleteProfilesSupportSaveSwitchRenameAndDelete() throws {
        let app = launchApp(
            language: "zh-Hans",
            locale: "zh_CN",
            additionalArguments: [
                "-ui_testing_open_mini_hurdle",
                "-ui_testing_seed_mini_hurdle",
                "athleteProfiles"
            ]
        )
        let scrollView = app.scrollViews["mini_hurdle_scroll"]
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5))

        let currentAthleteName = app.staticTexts["mini_hurdle_current_athlete_name"]
        XCTAssertTrue(waitForLabel(of: currentAthleteName, equals: "AthleteB"))

        let switchButton = app.buttons["mini_hurdle_athlete_switch_button"]
        XCTAssertTrue(switchButton.waitForExistence(timeout: 3))
        switchButton.tap()

        let firstAthleteRow = app.buttons["mini_hurdle_athlete_picker_name_AthleteA"]
        XCTAssertTrue(firstAthleteRow.waitForExistence(timeout: 3))
        firstAthleteRow.tap()

        XCTAssertTrue(waitForLabel(of: currentAthleteName, equals: "AthleteA"))

        let manageButton = app.buttons["mini_hurdle_athlete_manage_button"]
        XCTAssertTrue(manageButton.waitForExistence(timeout: 3))
        manageButton.tap()

        let editorSaveButton = app.buttons["mini_hurdle_athlete_editor_save"]
        XCTAssertTrue(editorSaveButton.waitForExistence(timeout: 3))
        // 删除按钮位于编辑器表单底部，懒渲染需先滚动到可视区域
        app.swipeUp()

        let deleteButton = app.buttons["mini_hurdle_athlete_delete_button"]
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 3))
        deleteButton.tap()

        let deleteConfirmButton = app.buttons.matching(identifier: "mini_hurdle_athlete_delete_confirm").firstMatch
        XCTAssertTrue(deleteConfirmButton.waitForExistence(timeout: 3))
        deleteConfirmButton.tap()

        XCTAssertTrue(waitForLabel(of: currentAthleteName, equals: "AthleteB"))
    }

    func testTemporaryHurdleInputAndSavedAthleteStayIndependent() throws {
        verifyTemporaryHurdleInput(focusBeforeClearing: true)
    }

    func testDirectClearKeepsTemporaryHurdleInputIndependent() {
        verifyTemporaryHurdleInput(focusBeforeClearing: false)
    }

    private func verifyTemporaryHurdleInput(focusBeforeClearing: Bool) {
        let app = launchApp(additionalArguments: ["-ui_testing_open_mini_hurdle"])
        let scroll = app.scrollViews["mini_hurdle_scroll"]
        let gt = app.textFields["mini_hurdle_gt_input"]
        XCTAssertTrue(gt.waitForExistence(timeout: 5))
        let clear = app.buttons["mini_hurdle_clear_gt"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        if focusBeforeClearing { gt.tap() }
        clear.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !clear.isEnabled })
        XCTAssertTrue(app.buttons["mini_hurdle_gt_done"].waitForExistence(timeout: 4))
        gt.typeText("86.75")
        XCTAssertEqual(gt.value as? String, "86.75")
        XCTAssertTrue(app.staticTexts["Calculated as 0.8675 m."].exists)
        let done = app.buttons["mini_hurdle_gt_done"]
        XCTAssertTrue(done.isHittable)
        assertMinimumTapTarget(done)
        done.tap()
        XCTAssertFalse(done.exists)
        app.buttons["m"].tap()
        XCTAssertEqual(gt.value as? String, "0.8675")

        let save = app.buttons["mini_hurdle_athlete_save_button"]
        makeElementHittable(save, in: scroll)
        save.tap()
        let name = app.textFields["mini_hurdle_athlete_name_textfield"]
        replaceText(in: name, with: "Track A")
        // Typing can finish before the sheet has enabled Save. The controls
        // underneath it already exist in the accessibility tree.
        let editorSave = app.buttons["mini_hurdle_athlete_editor_save"]
        XCTAssertTrue(waitUntil(timeout: 5) {
            name.value as? String == "Track A" && editorSave.isEnabled && editorSave.isHittable
        })
        editorSave.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["mini_hurdle_athlete_manage_button"].waitForExistence(timeout: 5))

        scrollToTop(scroll)
        let increase = app.buttons["mini_hurdle_gt_step_up"]
        XCTAssertTrue(waitUntil(timeout: 3) { increase.exists && increase.isHittable })
        increase.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { gt.value as? String == "0.8775" })
        app.buttons["Temporary"].tap()
        XCTAssertEqual(gt.value as? String, "0.8675")

        app.buttons["Saved athlete"].tap()
        app.buttons["mini_hurdle_list_edit_Track A"].tap()
        let editor = app.scrollViews.containing(.textField, identifier: "mini_hurdle_editor_gt_input").firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.buttons["cm"].tap()
        XCTAssertEqual(editor.textFields["mini_hurdle_editor_gt_input"].value as? String, "87.75")
        app.buttons["mini_hurdle_athlete_editor_cancel"].tap()
        XCTAssertEqual(gt.value as? String, "0.8675")
        app.buttons["Saved athlete"].tap()
        app.buttons["mini_hurdle_list_select_Track A"].tap()
        XCTAssertEqual(gt.value as? String, "0.8775")

        app.terminate()
        app.launchArguments.removeAll { $0 == "-ui_testing_reset" }
        app.launch()
        XCTAssertTrue(gt.waitForExistence(timeout: 5))
        XCTAssertEqual(gt.value as? String, "0.8775")
        XCTAssertTrue(app.buttons["mini_hurdle_athlete_manage_button"].exists)
    }

    func testIncompleteHurdleMeasurementPreservesTheSavedAthlete() throws {
        let app = launchApp(additionalArguments: ["-ui_testing_open_mini_hurdle", "-ui_testing_seed_mini_hurdle", "athleteProfiles"])
        let gt = app.textFields["mini_hurdle_gt_input"]
        XCTAssertTrue(gt.waitForExistence(timeout: 5))
        XCTAssertEqual(gt.value as? String, "92")
        let clear = app.buttons["mini_hurdle_clear_gt"]
        gt.tap()
        clear.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !clear.isEnabled })
        gt.typeText("1")
        XCTAssertEqual(gt.value as? String, "1")
        let saveEnabled = app.buttons["mini_hurdle_athlete_save_button"].isEnabled

        app.terminate()
        app.launchArguments.removeAll { ["-ui_testing_reset", "-ui_testing_seed_mini_hurdle", "athleteProfiles"].contains($0) }
        app.launch()
        XCTAssertTrue(gt.waitForExistence(timeout: 5))
        XCTAssertEqual(gt.value as? String, "92")
        XCTAssertFalse(saveEnabled)
    }

    func testLandscapePaceControlsAlignWithTimer() throws {
        try verifyLandscapeControls(forPace: true, orientation: .landscapeLeft)
    }

    func testLandscapeIntervalControlsAlignWithTimer() throws {
        try verifyLandscapeControls(forPace: false, orientation: .landscapeRight)
    }

    func testConvertingToCustomPaceSegmentsPreservesTheTotalDistance() throws {
        let app = launchApp()
        openPaceTrainingPlans(app)
        app.buttons["pace_add_plan_toolbar_button"].tap()
        let scroll = app.scrollViews.firstMatch
        let total = app.buttons["pace_total_distance_1500"].firstMatch
        makeElementHittable(total, in: scroll)
        total.tap()
        let split = app.buttons["pace_segment_distance_200"].firstMatch
        makeElementHittable(split, in: scroll)
        split.tap()
        let custom = app.buttons["Custom Segments"].firstMatch
        makeElementHittable(custom, in: scroll)
        custom.tap()
        app.buttons["pace_editor_save_bar_button"].tap()

        XCTAssertTrue(app.staticTexts["1500m"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["1600m"].exists)
    }

    private func verifyLandscapeControls(forPace: Bool, orientation: UIDeviceOrientation) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone)
        XCUIDevice.shared.press(.home)
        XCUIDevice.shared.orientation = .portrait
        let app = launchApp()
        defer {
            XCUIDevice.shared.orientation = .portrait
            _ = waitUntil(timeout: 8) { app.frame.height > app.frame.width }
            XCUIDevice.shared.press(.home)
        }
        let prefix = forPace ? "pace" : "interval"
        let addGroup = forPace ? addDefaultPaceGroup : addDefaultIntervalGroup
        if forPace { openPaceTrainingPlans(app) } else { openIntervalTrainingPlans(app) }
        addGroup(app)
        let start = app.buttons["\(prefix)_start_training_button"]
        let groupPauses = app.buttons.matching(identifier: "training_group_pause")
        start.tap()
        XCTAssertTrue(groupPauses.firstMatch.waitForExistence(timeout: 12))
        stopActiveTraining(app)
        addGroup(app)
        XCTAssertTrue(waitUntil(timeout: 5) { start.isEnabled && start.isHittable })
        start.tap()
        XCUIDevice.shared.orientation = orientation
        let globalPause = app.buttons["training_pause_resume"]
        let stop = app.buttons["Stop"]

        func checkAlignment(name: String) {
            XCTAssertTrue(groupPauses.firstMatch.waitForExistence(timeout: 10))
            let viewport = app.scrollViews.firstMatch.frame
            XCTAssertLessThanOrEqual(viewport.maxY, globalPause.frame.minY + 1)
            XCTAssertEqual(stop.frame.maxX - groupPauses.firstMatch.frame.maxX, 20, accuracy: 2)
            XCTAssertEqual(globalPause.frame.midY, stop.frame.midY, accuracy: 1)
            assertMinimumTapTarget(globalPause)
            assertMinimumTapTarget(groupPauses.firstMatch)
            XCTAssertTrue(groupPauses.firstMatch.label.contains("Pause group"))
            captureReferenceScreenshot(name: name)
            globalPause.tap()
            XCTAssertEqual(globalPause.label, "Resume")
            XCTAssertTrue(app.staticTexts["Paused"].firstMatch.waitForExistence(timeout: 3))
            globalPause.tap()
            XCTAssertEqual(globalPause.label, "Pause")
            stopActiveTraining(app)
            XCTAssertTrue(waitUntil(timeout: 8) { start.isHittable && !stop.exists })
        }

        checkAlignment(name: "\(prefix)-landscape-single")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitUntil(timeout: 5) { app.frame.height > app.frame.width })
        let history = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "\(prefix)_setup_tab_picker", "History")).firstMatch
        history.tap()
        let plans = app.staticTexts.matching(identifier: "New Group")
        XCTAssertTrue(waitUntil(timeout: 4) { plans.count == 2 })
        // Starting the second plan selects it. Add the older plan to launch both.
        plans.element(boundBy: 1).tap()
        XCTAssertTrue(start.label.contains("(2)"))
        start.tap()
        XCUIDevice.shared.orientation = orientation
        XCTAssertTrue(app.staticTexts["PLAN 1"].waitForExistence(timeout: 10))
        checkAlignment(name: "\(prefix)-landscape-multiple")
    }

    func testPausingPreparationKeepsTheCountdownAcrossHome() throws {
        let app = launchApp()
        openPaceTrainingPlans(app)
        addDefaultPaceGroup(app)
        app.buttons["10s"].tap()
        app.buttons["pace_start_training_button"].tap()
        let pause = app.buttons["training_pause_resume"]
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        pause.tap()

        let seconds = app.staticTexts["training_preparation_seconds"]
        XCTAssertTrue(seconds.exists)
        let frozen = seconds.label
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        app.activate()
        XCTAssertTrue(pause.waitForExistence(timeout: 3))
        XCTAssertEqual(pause.label, "Resume")
        XCTAssertEqual(seconds.label, frozen)

        pause.tap()
        XCTAssertTrue(waitUntil(timeout: 12) {
            !seconds.exists
        })
        pause.tap()
        XCTAssertTrue(app.staticTexts["Paused"].firstMatch.waitForExistence(timeout: 3))
        stopActiveTraining(app)
    }

    func testPaceCardTapDoesNotTriggerDuplicate() throws {
        let app = launchApp()
        openPaceTrainingPlans(app)
        addDefaultPaceGroup(app)

        let duplicateButtons = app.buttons.matching(identifier: "Duplicate group")
        XCTAssertTrue(waitUntil(timeout: 3) { duplicateButtons.count == 1 })

        let groupName = app.staticTexts["New Group"]
        XCTAssertTrue(groupName.waitForExistence(timeout: 3))
        groupName.tap()

        XCTAssertEqual(duplicateButtons.count, 1)
    }

    func testPaceDeleteGroupDoesNotAutoSelectRemaining() throws {
        let app = launchApp()
        openPaceTrainingPlans(app)
        addDefaultPaceGroup(app)

        let duplicateButtons = app.buttons.matching(identifier: "Duplicate group")
        XCTAssertTrue(waitUntil(timeout: 3) { duplicateButtons.count == 1 })
        let duplicate = app.buttons["Duplicate group"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 3))
        duplicate.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { duplicateButtons.count == 2 })

        var deselectButtons = app.buttons.matching(identifier: "Deselect group")
        XCTAssertTrue(waitUntil(timeout: 3) { deselectButtons.count == 2 })
        while deselectButtons.count > 0 {
            deselectButtons.firstMatch.tap()
            deselectButtons = app.buttons.matching(identifier: "Deselect group")
        }

        let startButton = app.buttons["pace_start_training_button"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 2))
        XCTAssertFalse(startButton.isEnabled)

        let groupName = app.staticTexts["New Group"]
        XCTAssertTrue(groupName.waitForExistence(timeout: 3))
        groupName.swipeLeft()

        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 2))
        delete.tap()

        XCTAssertTrue(waitUntil(timeout: 3) { duplicateButtons.count == 1 })
        XCTAssertFalse(startButton.isEnabled)
    }

    func testIntervalCardTapDoesNotTriggerDuplicate() throws {
        let app = launchApp()
        openIntervalTrainingPlans(app)
        addDefaultIntervalGroup(app)

        let duplicateButtons = app.buttons.matching(identifier: "Duplicate group")
        XCTAssertTrue(waitUntil(timeout: 3) { duplicateButtons.count == 1 })

        let groupName = app.staticTexts["New Group"]
        XCTAssertTrue(groupName.waitForExistence(timeout: 3))
        groupName.tap()

        XCTAssertEqual(duplicateButtons.count, 1)
    }

    func testIntervalDeleteGroupDoesNotAutoSelectRemaining() throws {
        let app = launchApp()
        openIntervalTrainingPlans(app)
        addDefaultIntervalGroup(app)

        let duplicateButtons = app.buttons.matching(identifier: "Duplicate group")
        XCTAssertTrue(waitUntil(timeout: 3) { duplicateButtons.count == 1 })
        let duplicate = app.buttons["Duplicate group"]
        XCTAssertTrue(duplicate.waitForExistence(timeout: 3))
        duplicate.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { duplicateButtons.count == 2 })

        var deselectButtons = app.buttons.matching(identifier: "Deselect group")
        XCTAssertTrue(waitUntil(timeout: 3) { deselectButtons.count == 2 })
        while deselectButtons.count > 0 {
            deselectButtons.firstMatch.tap()
            deselectButtons = app.buttons.matching(identifier: "Deselect group")
        }

        let startButton = app.buttons["interval_start_training_button"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 2))
        XCTAssertFalse(startButton.isEnabled)

        let groupName = app.staticTexts["New Group"]
        XCTAssertTrue(groupName.waitForExistence(timeout: 3))
        groupName.swipeLeft()

        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 2))
        delete.tap()

        XCTAssertTrue(waitUntil(timeout: 3) { duplicateButtons.count == 1 })
        XCTAssertFalse(startButton.isEnabled)
    }

    func testIntervalGroupDuplicatesAtAnotherSpeed() throws {
        let app = launchApp()
        openIntervalTrainingPlans(app)
        addDefaultIntervalGroup(app)

        let groupName = app.staticTexts["New Group"]
        XCTAssertTrue(groupName.waitForExistence(timeout: 3))
        let scale = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'interval_group_scale_'")).firstMatch
        // A press and a slow drag opens the leading action where a quick swipe,
        // taken for a scroll while the simulator is busy, does not.
        for _ in 0..<3 where !scale.exists {
            let start = groupName.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            let end = start.withOffset(CGVector(dx: 160, dy: 0))
            start.press(forDuration: 0.1, thenDragTo: end)
            _ = scale.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(scale.exists)
        scale.tap()

        let ninety = app.buttons["90%"]
        XCTAssertTrue(ninety.waitForExistence(timeout: 5))
        ninety.tap()

        // The same distance at 90 % of the speed: 15 s of running becomes 17.
        XCTAssertTrue(app.staticTexts["New Group 90%"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons.matching(identifier: "Duplicate group").count, 2)
    }

    func testHITPlanControlsAndRestTotals() {
        let app = launchApp(language: "zh-Hans", locale: "zh_CN", additionalArguments: [
            "-ui_testing_seed_roster", "-ui_testing_seed_field_tests", "-ui_testing_open_hit_generator"
        ])
        let total = app.staticTexts["hit_total"]
        XCTAssertTrue(total.waitForExistence(timeout: 8))
        XCTAssertTrue(total.label.contains("共 16 次") && total.label.contains("4:00") && total.label.contains("10:30"), total.label)
        let minus = app.buttons["hit_sets_minus"]
        let rest = app.buttons["hit_set_rest_plus"]
        XCTAssertGreaterThanOrEqual(minus.frame.width, 44)
        XCTAssertGreaterThanOrEqual(minus.frame.height, 44)
        XCTAssertEqual(minus.frame.midY, app.buttons["hit_reps_minus"].frame.midY, accuracy: 1)
        XCTAssertEqual(rest.frame.midX, app.buttons["hit_sets_plus"].frame.midX, accuracy: 1)
        captureReferenceScreenshot(name: "hit-zh")
        minus.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { total.label.contains("共 8 次") && total.label.contains("3:45") })
        XCTAssertFalse(rest.isEnabled)
        XCTAssertEqual(app.staticTexts["hit_set_rest_value"].label, "—")
        for _ in 0..<7 { app.buttons["hit_reps_minus"].tap() }
        XCTAssertTrue(waitUntil(timeout: 3) { total.label.contains("共 1 次") && total.label.hasSuffix("0:15") })
        XCTAssertFalse(app.buttons["hit_rest_plus"].isEnabled)
        app.buttons["hit_sets_plus"].tap()
        XCTAssertTrue(waitUntil(timeout: 3) { total.label.hasSuffix("3:30") })
        rest.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { total.label.hasSuffix("3:45") })

        if UIDevice.current.userInterfaceIdiom == .pad {
            defer { XCUIDevice.shared.orientation = .portrait }
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(waitUntil(timeout: 8) { app.frame.width > app.frame.height && rest.isHittable })
            XCTAssertEqual(minus.frame.midY, app.buttons["hit_reps_minus"].frame.midY, accuracy: 1)
            XCTAssertEqual(rest.frame.midX, app.buttons["hit_sets_plus"].frame.midX, accuracy: 1)
            XCTAssertTrue(total.label.hasSuffix("3:45"))
            captureReferenceScreenshot(name: "hit-landscape-zh")
        }
    }

    func testHITGeneratorLanesRunInTheIntervalSession() throws {
        let app = launchApp(additionalArguments: [
            "-ui_testing_seed_roster", "-ui_testing_seed_field_tests", "-ui_testing_open_hit_generator"
        ])

        // The seeded squad at the default prescription makes three lanes; one athlete has no VIFT.
        let count = app.staticTexts["hit_lane_count"]
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        XCTAssertEqual(count.label, "3")
        // Each athlete shows the speed this prescription runs on, and how old it
        // is. Their card is down the page, laid out only once it comes into view.
        let liming = app.descendants(matching: .any).matching(identifier: "hit_athlete_李明").firstMatch
        // A slow drag scrolls where a quick swipe can be taken for a tap on the controls it crosses.
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        for _ in 0..<6 where !liming.exists {
            bottom.press(forDuration: 0.1, thenDragTo: top)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(liming.exists)
        XCTAssertTrue(liming.label.contains("VIFT 5.62"), liming.label)
        let missing = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS '周杰' AND label CONTAINS 'VIFT'")).firstMatch
        XCTAssertTrue(missing.waitForExistence(timeout: 5))
        // Measuring it or typing it: each way is its own button.
        XCTAssertTrue(app.buttons["hit_test_周杰"].exists)
        XCTAssertTrue(app.buttons["hit_enter_周杰"].exists)

        let generate = app.buttons["hit_generate_button"]
        XCTAssertTrue(waitUntil(timeout: 5) { generate.exists && generate.isEnabled })
        generate.tap()

        // The lanes open in the interval training that already exists, each naming its athletes.
        let roster = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'interval_lane_roster'"))
        XCTAssertTrue(waitUntil(timeout: 20) { roster.count == 3 })
        XCTAssertTrue(roster.firstMatch.label.contains("李明"))
        XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5))
        stopActiveTraining(app)
    }

    func testMissingVIFTTestReturnsToTheExistingSquad() throws {
        let app = launchApp(language: "zh-Hans", locale: "zh_CN", additionalArguments: [
            "-ui_testing_seed_roster", "-ui_testing_open_hit_generator", "-ui_testing_field_test_time_scale", "12"
        ])
        let test = app.buttons["hit_test_周杰"]
        XCTAssertTrue(app.buttons["hit_generate_button"].waitForExistence(timeout: 10))
        for _ in 0..<5 where !test.isHittable {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(test.isHittable)
        test.tap()
        let start = app.buttons["field_test_start_button"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        XCTAssertTrue(start.label.contains("1 人"))
        start.tap()
        let stop = app.buttons["field_test_live_stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 6)
        stop.tap()
        app.buttons["按最后完成的成绩记录并结束"].tap()
        let save = app.buttons["field_test_save_button"]
        XCTAssertTrue(save.waitForExistence(timeout: 8))
        save.tap()
        let back = app.buttons["field_test_return_hit"]
        XCTAssertTrue(back.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["field_test_plan_hit"].exists)
        back.tap()
        let lanes = app.staticTexts["hit_lane_count"]
        XCTAssertTrue(lanes.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(Int(lanes.label) ?? 0, 1)
        XCTAssertFalse(test.exists)
        XCTAssertTrue(app.buttons["hit_generate_button"].isEnabled)
    }

    func testProfileShortcutsKeepOnlyTheSelectedAthlete() {
        let app = launchApp(language: "zh-Hans", locale: "zh_CN", additionalArguments: [
            "-ui_testing_seed_roster", "-ui_testing_open_roster"
        ])
        let athlete = app.buttons["athlete_roster_row_李明"]
        XCTAssertTrue(athlete.waitForExistence(timeout: 8))
        athlete.tap()
        let test = app.buttons["athlete_start_test"]
        XCTAssertTrue(test.waitForExistence(timeout: 5))
        test.tap()
        let start = app.buttons["field_test_start_button"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        XCTAssertTrue(start.label.contains("1 人"), start.label)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let hit = app.buttons["athlete_plan_hit"]
        XCTAssertTrue(hit.waitForExistence(timeout: 5))
        hit.tap()
        let lanes = app.staticTexts["hit_lane_count"]
        XCTAssertTrue(lanes.waitForExistence(timeout: 6))
        XCTAssertEqual(lanes.label, "1")
        XCTAssertTrue(app.buttons["hit_generate_button"].isEnabled)
    }

    func testChineseBeepTestProtectsUnsavedResultsAndUsesMAS() throws {
        let app = launchApp(language: "zh-Hans", locale: "zh_CN", additionalArguments: [
            "-ui_testing_seed_roster", "-ui_testing_open_field_tests", "-ui_testing_field_test_time_scale", "14"
        ])
        let start = app.buttons["field_test_start_button"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        app.buttons.matching(identifier: "field_test_family_picker").element(boundBy: 2).tap()
        app.buttons["field_test_variant_srbt_28m"].tap()
        start.tap()
        let stop = app.buttons["field_test_live_stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 7)
        stop.tap()
        app.buttons["按最后完成的成绩记录并结束"].tap()
        let save = app.buttons["field_test_save_button"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        app.buttons["field_test_results_close"].tap()
        XCTAssertTrue(app.alerts.buttons["放弃"].waitForExistence(timeout: 4))
        app.alerts.buttons["取消"].tap()
        save.tap()
        let hit = app.buttons["field_test_plan_hit"]
        XCTAssertTrue(hit.waitForExistence(timeout: 6))
        hit.tap()
        let marker = app.staticTexts["hit_selected_method"]
        XCTAssertTrue(marker.waitForExistence(timeout: 10))
        XCTAssertEqual(marker.label, "% MAS")
        XCTAssertTrue(app.buttons["hit_generate_button"].isEnabled)
        captureReferenceScreenshot(name: "HIT-MAS")
    }

    func testFieldTestAFinishedAthleteKeepsTheirTileAndTheOthersStayPut() throws {
        let app = launchApp(additionalArguments: ["-ui_testing_seed_roster", "-ui_testing_open_field_tests"])
        let start = app.buttons["field_test_start_button"]
        XCTAssertTrue(waitUntil(timeout: 10) { start.exists && start.isEnabled })

        // The coach's own rule: three infractions for this Yo-Yo, instead of the test's two.
        XCTAssertEqual(app.staticTexts["field_test_out_count"].label, "2 infractions in all and they are out")
        app.buttons["field_test_out_plus"].tap()
        XCTAssertEqual(app.staticTexts["field_test_out_count"].label, "3 infractions in all and they are out")

        start.tap()

        let pause = app.buttons["field_test_live_pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 10))
        func tile(_ name: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: "field_test_tile_\(name)").firstMatch
        }
        // Jerseys 5, 7 and 8 stay in reading order in both the compact grid
        // and the narrower roster column beside the iPad timer.
        let liming = tile("李明")
        let zhaolei = tile("赵磊")
        let liuyang = tile("刘洋")
        XCTAssertTrue(liming.waitForExistence(timeout: 5))
        XCTAssertTrue(zhaolei.exists)
        XCTAssertTrue(liuyang.exists)
        let limingBefore = liming.frame
        let liuyangBefore = liuyang.frame
        func precedes(_ first: CGRect, _ second: CGRect) -> Bool {
            if abs(first.minY - second.minY) < 1 { return first.maxX <= second.minX }
            return first.maxY <= second.minY
        }
        XCTAssertTrue(precedes(zhaolei.frame, limingBefore))
        XCTAssertTrue(precedes(limingBefore, liuyangBefore))
        if app.frame.width < 500 {
            XCTAssertEqual(zhaolei.frame.minY, limingBefore.minY, accuracy: 1)
            XCTAssertGreaterThan(liuyangBefore.minY, limingBefore.minY)
        }

        // The rest after the second run (level 9): its finish beep has sounded, the next line's has not.
        let stage = app.staticTexts["field_test_live_stage"]
        let phase = app.staticTexts["field_test_live_phase"]
        XCTAssertTrue(waitUntil(timeout: 75) {
            stage.exists && stage.label == "9" && phase.exists && phase.label == "Rest"
        })
        pause.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { pause.label == "Resume" })

        // The rule of this test is on the board for the coach to read — the coach's rule.
        XCTAssertTrue(app.staticTexts["field_test_live_rule"].label.contains("3 infractions"))

        // 7 李明 did not make that line: a warning, with their last clean run still showing.
        liming.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { liming.label.contains("Infraction 1/3") })
        XCTAssertTrue(liming.label.hasSuffix(", 5.1"), liming.label)
        XCTAssertEqual(liuyang.frame.minX, liuyangBefore.minX, accuracy: 1)
        XCTAssertEqual(liuyang.frame.minY, liuyangBefore.minY, accuracy: 1)

        // They have had enough: a second tap ends them with the last clean run, and the
        // tile stays where it was — so does the one the coach may be reaching for next.
        Thread.sleep(forTimeInterval: 1.0)
        liming.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { liming.label == "7 李明, Finished, 5.1" })
        XCTAssertEqual(liming.frame.minX, limingBefore.minX, accuracy: 1)
        XCTAssertEqual(liming.frame.minY, limingBefore.minY, accuracy: 1)
        XCTAssertEqual(liuyang.frame.minX, liuyangBefore.minX, accuracy: 1)
        XCTAssertEqual(liuyang.frame.minY, liuyangBefore.minY, accuracy: 1)
        XCTAssertTrue(app.staticTexts["1 of 10 done"].waitForExistence(timeout: 5))

        // Undo takes the finish back and leaves the tap that was meant.
        app.buttons["field_test_live_undo"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { liming.label.contains("Infraction 1/3") })
        XCTAssertTrue(app.staticTexts["0 of 10 done"].waitForExistence(timeout: 5))

        // Done for good, then the sitting is ended; the rest is left unscored.
        Thread.sleep(forTimeInterval: 1.0)
        liming.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { liming.label == "7 李明, Finished, 5.1" })
        pause.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { pause.label == "Pause" })
        app.buttons["field_test_live_stop"].tap()
        let drop = app.buttons["End without scoring the rest"]
        XCTAssertTrue(drop.waitForExistence(timeout: 5))
        drop.tap()

        // Saving keeps the page and offers what the results are for.
        let save = app.buttons["field_test_save_button"]
        XCTAssertTrue(waitUntil(timeout: 10) { save.exists && save.isEnabled })
        save.tap()
        let plan = app.buttons["field_test_plan_hit"]
        XCTAssertTrue(waitUntil(timeout: 10) { plan.exists })
        XCTAssertTrue(app.buttons["field_test_results_done"].exists)

        // Only Li Ming has a score. The nine still running must not enter the prescription.
        plan.tap()
        let lanes = app.staticTexts["hit_lane_count"]
        XCTAssertTrue(lanes.waitForExistence(timeout: 10))
        XCTAssertEqual(lanes.label, "1")
        let banner = app.descendants(matching: .any).matching(identifier: "hit_fresh_banner").firstMatch
        XCTAssertTrue(banner.exists)
        XCTAssertTrue(banner.label.hasSuffix("1 athlete"), banner.label)

        // Back to the results, and out to the setup.
        app.buttons["hit_close"].tap()
        let done = app.buttons["field_test_results_done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(app.buttons["field_test_start_button"].waitForExistence(timeout: 10))
    }

    func testIR1ResultsDistinguishLastShuttleFromAdjustedSpeed() {
        let app = launchApp(language: "zh-Hans", locale: "zh_CN", additionalArguments: [
            "-ui_testing_seed_roster", "-ui_testing_open_field_tests", "-ui_testing_field_test_time_scale", "480"
        ])
        let start = app.buttons["field_test_start_button"]
        XCTAssertTrue(waitUntil(timeout: 10) { start.exists && start.isEnabled })
        start.tap()
        // The last two scores are 23.8 (19 km/h) and 23.7 (18.9375 km/h).
        let down = app.buttons["field_test_step_down_赵磊"]
        XCTAssertTrue(down.waitForExistence(timeout: 15))
        down.tap()
        let speed = app.staticTexts.containing(NSPredicate(format: "label CONTAINS '18.94 km/h'")).firstMatch
        XCTAssertTrue(speed.waitForExistence(timeout: 5))
        XCTAssertTrue(speed.label.contains("末趟 19 km/h"))
        XCTAssertTrue(speed.label.contains("5.26 m/s"))
        captureReferenceScreenshot(name: "IR1-results")
    }

    func testThirtyFifteenUsesTheFull28MetreRecording() throws {
        let app = launchApp(additionalArguments: ["-ui_testing_seed_roster", "-ui_testing_open_field_tests"])
        let start = app.buttons["field_test_start_button"]
        XCTAssertTrue(waitUntil(timeout: 10) { start.exists && start.isEnabled })

        // The 30-15 family: one tile per protocol, each a recording of its own.
        app.buttons.matching(identifier: "field_test_family_picker").element(boundBy: 1).tap()
        for variant in ["ift_28m", "ift_28m_10", "ift_40m", "ift_40m_10"] {
            XCTAssertTrue(app.buttons["field_test_variant_\(variant)"].waitForExistence(timeout: 5), variant)
        }
        app.buttons["field_test_variant_ift_28m"].tap()
        // The chosen protocol states its own start and steps before the start button is touched.
        XCTAssertTrue(waitUntil(timeout: 5) {
            app.staticTexts["field_test_speeds"].label.contains("8 · 8.5 · 9 · 9.5 · … 25")
        })
        app.buttons["field_test_variant_ift_28m_10"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) {
            app.staticTexts["field_test_speeds"].label.contains("10 · 10.5 · 11 · 11.5 · … 25")
        }, app.staticTexts["field_test_speeds"].label)
        // Its rule is three zones in a row, on the board before the start.
        XCTAssertTrue(app.staticTexts["field_test_out_count"].label.contains("3 zones"))

        start.tap()
        let pause = app.buttons["field_test_live_pause"]
        XCTAssertTrue(pause.waitForExistence(timeout: 15))
        XCTAssertTrue(pause.isEnabled)
        XCTAssertFalse(app.buttons["field_test_live_skip_voice"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["field_test_course_live"].exists)
        XCTAssertTrue(waitUntil(timeout: 10) {
            app.staticTexts["field_test_live_rule"].label.contains("3 zones")
        })
        XCTAssertEqual(app.staticTexts["field_test_live_stage"].label, "10")
        XCTAssertTrue(app.descendants(matching: .any)["field_test_course_live"].exists)
        // The 28 m track includes the complete 25 km/h stage.
        let stages = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Stage 1/31'")).firstMatch
        XCTAssertTrue(waitUntil(timeout: 10) { stages.exists }, "started at 10 km/h it has 31 stages")
        app.buttons["field_test_live_stop"].tap()
        let drop = app.buttons["End without scoring the rest"]
        XCTAssertTrue(drop.waitForExistence(timeout: 5))
    }

    func testFieldVoiceLanguageIsIndependentAndPreviewNeedsNoRoster() {
        let app = launchApp(language: "zh-Hans", locale: "zh_CN", additionalArguments: ["-ui_testing_open_field_tests"])
        let voice = app.buttons["field_test_voice_toggle"]
        let preview = app.buttons["field_preview"]
        XCTAssertTrue(voice.waitForExistence(timeout: 8))
        for _ in 0..<3 where !voice.isHittable { app.swipeUp() }
        voice.tap()
        let english = app.buttons["English"]
        XCTAssertTrue(english.waitForExistence(timeout: 4))
        english.tap()
        XCTAssertTrue(waitUntil(timeout: 4) { (voice.value as? String) == "English" })
        XCTAssertTrue(preview.isEnabled)
        XCTAssertFalse(app.buttons["field_test_start_button"].isEnabled)
        voice.tap()
        app.buttons["仅提示音"].tap()
        XCTAssertTrue(waitUntil(timeout: 4) { (voice.value as? String) == "仅提示音" })
    }

    func testChineseFieldCourseFollowsTheSelectedTrack() throws {
        for isIFT in [false, true] {
            let app = launchApp(language: "zh-Hans", locale: "zh_CN", additionalArguments: [
                "-ui_testing_seed_roster", "-ui_testing_open_field_tests", "-ui_testing_field_test_time_scale", "2"
            ])
            let start = app.buttons["field_test_start_button"]
            XCTAssertTrue(start.waitForExistence(timeout: 10))
            if isIFT {
                app.buttons.matching(identifier: "field_test_family_picker").element(boundBy: 1).tap()
                app.buttons["field_test_variant_ift_28m_10"].tap()
            } else {
                app.buttons["field_test_variant_yoyo_ie2"].tap()
                app.buttons["去回程分音"].tap()
            }
            let setup = app.descendants(matching: .any)["field_test_course_setup"]
            XCTAssertTrue(setup.exists)
            XCTAssertTrue((setup.value as? String)?.contains(isIFT ? "14 m" : "2.5 m") == true)
            if isIFT { XCTAssertTrue((setup.value as? String)?.contains("2 米到线区") == true) }
            let name = isIFT ? "IFT" : "YoYo"
            captureReferenceScreenshot(name: name + "-setup")
            start.tap()
            let pause = app.buttons["field_test_live_pause"]
            XCTAssertTrue(pause.waitForExistence(timeout: 10))
            XCTAssertTrue(app.descendants(matching: .any)["field_test_course_live"].exists)
            XCTAssertFalse(app.buttons["field_test_live_skip_voice"].exists)
            captureReferenceScreenshot(name: name + "-countdown")
            XCTAssertTrue(waitUntil(timeout: 10) { app.staticTexts["field_test_live_phase"].label == "跑步中" })
            Thread.sleep(forTimeInterval: 1.2)
            captureReferenceScreenshot(name: name + "-running")
            pause.tap()
            let display = app.staticTexts[isIFT ? "field_test_live_stage" : "field_test_live_lap"]
            XCTAssertEqual(display.label, isIFT ? "10" : "第 1 趟")
            if isIFT && app.frame.width > 700 {
                defer { XCUIDevice.shared.orientation = .portrait }
                XCUIDevice.shared.orientation = .landscapeLeft
                XCTAssertTrue(waitUntil(timeout: 6) { app.frame.width > app.frame.height })
                XCTAssertTrue(app.descendants(matching: .any)["field_test_course_live"].isHittable)
                XCTAssertEqual(display.label, "10")
                captureReferenceScreenshot(name: "IFT-landscape")
            }
            app.terminate()
        }
    }

    func testTheSevenBeepTestsAreAllThereAndEachStatesItsCourt() throws {
        let app = launchApp(additionalArguments: ["-ui_testing_seed_roster", "-ui_testing_open_field_tests"])
        XCTAssertTrue(waitUntil(timeout: 10) { app.buttons["field_test_start_button"].exists })
        app.buttons.matching(identifier: "field_test_family_picker").element(boundBy: 2).tap()
        for variant in ["srbt_28m", "srbt_28_7m", "srbt_20m", "srbt_20m_1_2s", "srbt_20m_original", "srbt_16m", "srbt_30m"] {
            XCTAssertTrue(app.buttons["field_test_variant_\(variant)"].waitForExistence(timeout: 5), variant)
        }
        // All seven start at 10 and step 0.5, up to 22; the original allows no time for a turn.
        XCTAssertTrue(waitUntil(timeout: 5) {
            app.staticTexts["field_test_speeds"].label.contains("10 · 10.5 · 11 · 11.5 · … 22")
        }, app.staticTexts["field_test_speeds"].label)
        app.buttons["field_test_variant_srbt_20m_original"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) {
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'no time allowed a turn'")).firstMatch.exists
        })
    }

    func testPaceTimeWheelsRequireConfirmation() {
        let app = launchApp()
        openPaceTrainingPlans(app)
        app.buttons["pace_add_plan_toolbar_button"].tap()
        let target = app.buttons["pace_total_time"]
        XCTAssertTrue(target.waitForExistence(timeout: 6))
        for approve in [false, true] {
            for _ in 0..<4 {
                if target.isHittable && target.frame.maxY < app.frame.maxY - 105 { break }
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.71))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.40)))
            }
            target.tap()
            let wheel = app.pickerWheels.firstMatch
            XCTAssertTrue(wheel.waitForExistence(timeout: 5))
            wheel.adjust(toPickerWheelValue: "5")
            app.buttons[approve ? "pace_time_confirm" : "pace_time_cancel"].tap()
            XCTAssertTrue(waitUntil(timeout: 5) { target.value as? String == (approve ? "5:00.00" : "4:00.00") })
        }
    }

    func testTrainingSoundSetAssignsTheCorrectMiddleCue() {
        for pace in [true, false] {
            let app = launchApp()
            if pace { openPaceTrainingPlans(app) } else { openIntervalTrainingPlans(app) }
            let key = pace ? "pace" : "interval"
            app.buttons[key + "_add_plan_toolbar_button"].tap()
            let menu = app.buttons["training_sound_set"]
            XCTAssertTrue(menu.waitForExistence(timeout: 6))
            captureReferenceScreenshot(name: key + "-editor")
            if pace { XCTAssertEqual(app.buttons["pace_total_time"].value as? String, "4:00.00") }
            // Set controls are lazy grid cells below the fold on a phone.
            let count = app.buttons["plan_set_count"]
            for _ in 0..<6 {
                if count.exists && count.isHittable && count.frame.maxY < app.frame.maxY - 105 { break }
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.72))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.44)))
            }
            XCTAssertTrue(count.exists && count.isHittable)
            assertMinimumTapTarget(count)
            captureReferenceScreenshot(name: key + "-sets")
            for _ in 0..<6 {
                if menu.isHittable && menu.frame.maxY < app.frame.maxY - 105 { break }
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.72))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.37)))
            }
            menu.tap()
            let timer = app.buttons["pack_gateStart"]
            XCTAssertTrue(timer.waitForExistence(timeout: 4))
            timer.tap()
            let middle = pace ? "pace_cue_segment_row" : "interval_cue_rest_row"
            XCTAssertTrue(waitUntil(timeout: 4) { app.buttons[middle].label.contains(pace ? "Gate tick" : "Low pair") })
            XCTAssertTrue(app.buttons[key + "_cue_start_row"].label.contains("High start"))
            XCTAssertTrue(app.buttons[key + "_cue_end_row"].label.contains("Timer finish"))
            if pace { XCTAssertEqual(app.buttons["pace_total_time"].value as? String, "4:00.00") }
            captureReferenceScreenshot(name: key + "-sounds")
            app.terminate()
        }
    }

    func testPreviewNewSoundDoesNotReplaceTheChosenCue() {
        let app = launchApp()
        openPaceTrainingPlans(app)
        app.buttons["pace_add_plan_toolbar_button"].tap()
        let start = app.buttons["pace_cue_start_row"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        // A safe-area inset can sit above a ScrollView row XCTest still reports as hittable.
        for _ in 0..<6 {
            if start.isHittable && start.frame.maxY < app.frame.maxY - 105 { break }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.72))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.30)))
        }
        XCTAssertLessThan(start.frame.maxY, app.frame.maxY - 105)
        start.tap()
        let track = app.buttons["sound_palette_row_trackStart"]
        let coach = app.buttons["sound_palette_row_coachStart"]
        XCTAssertTrue(coach.waitForExistence(timeout: 6))
        XCTAssertTrue(coach.isSelected)
        let indoor = app.buttons["sound_preview_arenaSplit"]
        for _ in 0..<3 where !indoor.isHittable { app.swipeUp() }
        indoor.tap()
        XCTAssertTrue(coach.isSelected)
        for _ in 0..<5 where !track.exists || !track.isHittable { app.swipeUp() }
        track.tap()
        XCTAssertTrue(track.isSelected)
        let preview = app.buttons["sound_preview_woodStart"]
        for _ in 0..<4 where !preview.exists || !preview.isHittable { app.swipeUp() }
        preview.tap()
        XCTAssertTrue(track.isSelected)
        XCTAssertFalse(app.buttons["sound_palette_row_woodStart"].isSelected)
        app.buttons["sound_picker_done_button"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { start.label.contains("Long pulse") })
    }

    func testPaceAddPlanDoesNotClearExistingGroups() throws {
        let app = launchApp()
        openPaceTrainingPlans(app)
        addDefaultPaceGroup(app)

        let duplicateButtons = app.buttons.matching(identifier: "Duplicate group")
        XCTAssertTrue(waitUntil(timeout: 3) {
            duplicateButtons.count == 1
        })

        let addPlan = app.buttons["pace_add_plan_toolbar_button"]
        XCTAssertTrue(addPlan.waitForExistence(timeout: 3))
        addPlan.tap()

        let save = app.buttons["pace_editor_save_bar_button"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        save.tap()

        XCTAssertTrue(waitUntil(timeout: 3) {
            duplicateButtons.count == 2
        })
    }

    func testIntervalAddPlanDoesNotClearExistingGroups() throws {
        let app = launchApp()
        openIntervalTrainingPlans(app)
        addDefaultIntervalGroup(app)

        let duplicateButtons = app.buttons.matching(identifier: "Duplicate group")
        XCTAssertTrue(waitUntil(timeout: 3) {
            duplicateButtons.count == 1
        })

        let addPlan = app.buttons["interval_add_plan_toolbar_button"]
        XCTAssertTrue(addPlan.waitForExistence(timeout: 3))
        addPlan.tap()

        let save = app.buttons["interval_editor_save_bar_button"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        save.tap()

        XCTAssertTrue(waitUntil(timeout: 3) {
            duplicateButtons.count == 2
        })
    }

    func testRecentPlanOpensOnTheSelectedHistoryRowWithoutStarting() {
        let app = launchApp()
        openPaceTrainingPlans(app)
        addDefaultPaceGroup(app)
        app.buttons["pace_start_training_button"].tap()
        stopActiveTraining(app)
        XCTAssertTrue(app.buttons["pace_add_plan_toolbar_button"].waitForExistence(timeout: 6))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["pace_manage_button"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["home_recent_pace_run"].exists)
        XCTAssertFalse(app.staticTexts["Recent Plans"].exists)
        XCTAssertFalse(app.buttons["module_recent_pace_run"].exists)
        openIntervalTrainingPlans(app)
        XCTAssertFalse(app.buttons["module_recent_pace_run"].exists)
        XCTAssertFalse(app.buttons["module_recent_interval_training"].exists)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        openPaceTrainingPlans(app)
        let recent = app.buttons["module_recent_pace_run"]
        XCTAssertTrue(recent.waitForExistence(timeout: 6))
        XCTAssertTrue(recent.label.contains("New Group"))
        recent.tap()
        let button = app.buttons["pace_start_training_button"]
        XCTAssertTrue(waitUntil(timeout: 5) { button.exists && button.label.contains("Start Selected Plan (1)") })
        XCTAssertFalse(app.buttons["Stop"].exists)
        XCTAssertTrue(app.staticTexts["New Group"].exists)
    }

    func testPaceHistoryEditCreatesNewPlanCopy() throws {
        let app = launchApp()
        openPaceTrainingPlans(app)
        addDefaultPaceGroup(app)

        let startButton = app.buttons["pace_start_training_button"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 3))
        startButton.tap()
        stopActiveTraining(app)

        let historyTab = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "pace_setup_tab_picker", "History")
        ).firstMatch
        XCTAssertTrue(historyTab.waitForExistence(timeout: 3))
        historyTab.tap()

        let historyTitles = app.staticTexts.matching(identifier: "New Group")
        XCTAssertTrue(waitUntil(timeout: 3) { historyTitles.count == 1 })
        historyTitles.firstMatch.swipeLeft()

        let edit = app.buttons["pace_history_edit_button"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.tap()

        let createTab = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "pace_setup_tab_picker", "Create")
        ).firstMatch
        XCTAssertTrue(createTab.waitForExistence(timeout: 3))

        XCTAssertTrue(startButton.waitForExistence(timeout: 3))
        startButton.tap()
        stopActiveTraining(app)

        XCTAssertTrue(historyTab.waitForExistence(timeout: 3))
        historyTab.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { historyTitles.count == 2 })
    }

    func testSettingsShowsLoginActionWhenLoggedOut() throws {
        let app = launchApp()
        openSettingsTab(app)

        XCTAssertTrue(app.buttons["settings_login_button"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["settings_logout_button"].exists)
    }

    func testLoginCanBeCancelledWithoutChangingTheAccount() {
        let app = launchApp()
        openSettingsTab(app)
        let login = app.buttons["settings_login_button"]
        login.tap()
        let cancel = app.buttons["login_cancel_button"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !cancel.exists && login.isHittable })
    }

    func testGuestLoginAndLogoutRoundTrip() throws {
        let app = launchApp()
        openSettingsTab(app)

        let loginButton = app.buttons["settings_login_button"]
        XCTAssertTrue(loginButton.waitForExistence(timeout: 3))
        loginButton.tap()

        let guestButton = app.buttons["login_guest_button"]
        XCTAssertTrue(guestButton.waitForExistence(timeout: 3))
        guestButton.tap()

        let logoutButton = app.buttons["settings_logout_button"]
        XCTAssertTrue(logoutButton.waitForExistence(timeout: 3))
        logoutButton.tap()

        XCTAssertTrue(app.buttons["settings_login_button"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["settings_logout_button"].exists)
    }

    func testGuestModeStillShowsAppleLoginEntry() throws {
        let app = launchApp()
        openSettingsTab(app)

        let loginButton = app.buttons["settings_login_button"]
        XCTAssertTrue(loginButton.waitForExistence(timeout: 3))
        loginButton.tap()

        let guestButton = app.buttons["login_guest_button"]
        XCTAssertTrue(guestButton.waitForExistence(timeout: 3))
        guestButton.tap()

        XCTAssertTrue(app.buttons["settings_login_button"].waitForExistence(timeout: 3))
    }
}
