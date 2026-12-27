import XCTest

final class MijiaUITests: XCTestCase {
    @MainActor private func launch() -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "com.example.smarthomepixel.i1batch1")
        app.launchEnvironment["SMARTHOME_I1_FIXTURE"] = "1"
        app.launch()
        return app
    }

    @MainActor private func touch(_ name: String, in app: XCUIApplication, timeout: TimeInterval = 8) {
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: timeout), name)
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: button)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: timeout), .completed, name)
        button.tap()
    }

    @MainActor private func saveScreenshot(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor private func device(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "mijia-device")
            .matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    @MainActor func testCaptureBeforeLogin() {
        let app = launch()
        touch("先拍房间", in: app, timeout: 15)
        let disappeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
            object: app.buttons["先拍房间"])
        XCTAssertEqual(XCTWaiter.wait(for: [disappeared], timeout: 6), .completed)
        XCTAssertEqual(app.state, .runningForeground)
        saveScreenshot("i1-15-skip-login-to-capture")
    }

    @MainActor func testPhotoLoginHouseSwitchRefreshRestoreAndLogout() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["网页登录"].exists)
        saveScreenshot("i1-16-login-portrait")
        touch("相册扫码", in: app)
        touch("保存到相册", in: app)
        XCTAssertTrue(app.staticTexts["保存到相册？"].exists)
        touch("取消", in: app)
        touch("保存到相册", in: app)
        touch("保存", in: app)
        touch("打开米家", in: app)
        XCTAssertTrue(device("执行中", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(device("结果未知", in: app).exists)
        if app.buttons["删掉相册里的登录码"].exists { touch("删掉相册里的登录码", in: app) }
        XCTAssertTrue(app.buttons["示例乙屋，切换房子"].exists)
        saveScreenshot("i1-01-list-portrait")
        // House chooser and completed refresh apply the agreed debounce interval.
        Thread.sleep(forTimeInterval: 0.5)
        touch("示例乙屋，切换房子", in: app)
        XCTAssertTrue(app.buttons["示例甲屋"].waitForExistence(timeout: 4))
        saveScreenshot("i1-05-house-picker-portrait")
        Thread.sleep(forTimeInterval: 0.5)
        touch("示例甲屋", in: app)
        XCTAssertTrue(app.staticTexts["示例书房"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(device("结果未知", in: app).waitForExistence(timeout: 6))
        XCTAssertFalse(device("执行中", in: app).exists)
        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { [app] _, _ in
            app.frame.width > app.frame.height
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [landscape], timeout: 6), .completed)
        saveScreenshot("i1-20-list-landscape")
        Thread.sleep(forTimeInterval: 0.5)
        touch("更多", in: app)
        touch("刷新设备", in: app)
        XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["示例甲屋，切换房子"].waitForExistence(timeout: 10))
        XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 6))
        Thread.sleep(forTimeInterval: 0.5)
        touch("更多", in: app)
        touch("退出登录", in: app)
        touch("退出", in: app)
        XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 12))
        saveScreenshot("i1-16-logout-reopen")
    }
}
