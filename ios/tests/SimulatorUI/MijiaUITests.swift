import XCTest

final class MijiaUITests: XCTestCase {
    @MainActor private func launch(mode: String = "") -> XCUIApplication {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "com.example.smarthomepixel.i1batch1")
        app.launchEnvironment["SMARTHOME_I1_FIXTURE"] = "1"
        app.launchEnvironment["SMARTHOME_I1_MODE"] = mode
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

    @MainActor func testEntryDiagnostic() {
        let app = XCUIApplication(bundleIdentifier: "com.example.smarthomepixel.i1batch1")
        app.launchEnvironment["SMARTHOME_I1_FIXTURE"] = "1"
        app.launchEnvironment["SMARTHOME_I1_DIAGNOSTIC"] = "1"
        app.launch()
        let title = app.staticTexts["登录米家"].waitForExistence(timeout: 15)
        saveScreenshot("i1-diagnostic-first-screen")
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "i1-diagnostic-hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        XCTAssertTrue(title, "登录米家")
        XCTAssertTrue(app.buttons["相册扫码"].exists, "相册扫码")
        XCTAssertTrue(app.buttons["先拍房间"].exists, "先拍房间")
        touch("相册扫码", in: app)
        XCTAssertTrue(app.buttons["保存到相册"].waitForExistence(timeout: 8))
    }

    @MainActor func testNativeStorageDiagnostic() {
        let app = XCUIApplication(bundleIdentifier: "com.example.smarthomepixel.i1batch1")
        app.launchEnvironment["SMARTHOME_I1_FIXTURE"] = "1"
        app.launchEnvironment["SMARTHOME_I1_DIAGNOSTIC"] = "1"
        app.launchEnvironment["SMARTHOME_I1_NATIVE_STORAGE_PROBE"] = "1"
        app.launch()
        let login = app.staticTexts["登录米家"]
        let cleanup = app.staticTexts["退出未完成"]
        let visible = login.waitForExistence(timeout: 8) || cleanup.waitForExistence(timeout: 8)
        saveScreenshot("i1-diagnostic-native-storage")
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = "i1-diagnostic-hierarchy-native-storage"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        XCTAssertTrue(visible, "Expected a recognizable login or storage failure screen")
        XCTAssertTrue(login.exists)
        touch("相册扫码", in: app)
        XCTAssertTrue(app.buttons["保存到相册"].waitForExistence(timeout: 8))
    }

    @MainActor private func device(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "mijia-device")
            .matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    @MainActor private func signIn(_ app: XCUIApplication) {
        touch("相册扫码", in: app, timeout: 15)
        touch("保存到相册", in: app)
        touch("保存", in: app)
        touch("打开米家", in: app)
    }

    @MainActor private func signOut(_ app: XCUIApplication) {
        touch("更多", in: app)
        touch("退出登录", in: app)
        touch("退出", in: app)
    }

    @MainActor private func turnLandscape(_ app: XCUIApplication) {
        XCUIDevice.shared.orientation = .landscapeLeft
        let deadline = Date().addingTimeInterval(6)
        while app.frame.width <= app.frame.height && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
    }

    @MainActor func testApprovedCodeFailure() {
        let app = launch(mode: "code-failed")
        touch("相册扫码", in: app, timeout: 15)
        XCTAssertTrue(app.staticTexts["取码失败"].waitForExistence(timeout: 6))
        saveScreenshot("i1-17-code-failed-portrait")
        turnLandscape(app)
        saveScreenshot("i1-17-code-failed-landscape")
        touch("重新取码", in: app)
        XCTAssertTrue(app.buttons["保存到相册"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["删掉相册里的登录码"].exists)
        touch("返回", in: app)
        XCTAssertFalse(app.buttons["删掉相册里的登录码"].exists)
    }

    @MainActor func testApprovedEmptyHome() {
        let app = launch(mode: "empty")
        signIn(app)
        XCTAssertTrue(app.staticTexts["没有房子"].waitForExistence(timeout: 6))
        XCTAssertFalse(device("示例台灯", in: app).exists)
        if app.buttons["删掉相册里的登录码"].exists { touch("删掉相册里的登录码", in: app) }
        saveScreenshot("i1-04-empty-home-portrait")
        turnLandscape(app)
        saveScreenshot("i1-04-empty-home-landscape")
        touch("打开米家", in: app)
        Thread.sleep(forTimeInterval: 0.5)
        touch("更多", in: app)
        touch("刷新设备", in: app)
        XCTAssertTrue(app.staticTexts["没有房子"].waitForExistence(timeout: 6))
        Thread.sleep(forTimeInterval: 0.5)
        signOut(app)
        XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 6))
    }

    @MainActor func testApprovedLogoutFailure() {
        let app = launch(mode: "logout-failed")
        signIn(app)
        XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 8))
        if app.buttons["删掉相册里的登录码"].exists { touch("删掉相册里的登录码", in: app) }
        Thread.sleep(forTimeInterval: 0.5)
        signOut(app)
        XCTAssertTrue(app.staticTexts["退出未完成"].waitForExistence(timeout: 6))
        XCTAssertFalse(device("示例台灯", in: app).exists)
        saveScreenshot("i1-18-logout-failure-portrait")
        turnLandscape(app)
        saveScreenshot("i1-18-logout-failure-landscape")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.86)).tap()
        XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 6))
        touch("更多", in: app)
        touch("刷新设备", in: app)
        XCTAssertTrue(app.staticTexts["退出未完成"].waitForExistence(timeout: 6))
        XCTAssertFalse(device("示例台灯", in: app).exists)
        touch("重试", in: app)
        XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 6))
    }

    @MainActor func testApprovedLogoutDiagnostics() {
        let app = launch(mode: "logout-failed")
        signIn(app)
        XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 8))
        if app.buttons["删掉相册里的登录码"].exists { touch("删掉相册里的登录码", in: app) }
        Thread.sleep(forTimeInterval: 0.5)
        signOut(app)
        touch("诊断", in: app)
        let disappeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
            object: app.staticTexts["退出未完成"])
        XCTAssertEqual(XCTWaiter.wait(for: [disappeared], timeout: 6), .completed)
        XCTAssertEqual(app.state, .runningForeground)
        saveScreenshot("i1-18-capture-diagnostics")
        app.terminate()
        app.launchEnvironment["SMARTHOME_I1_MODE"] = ""
        app.launch()
        XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 12))
    }

    @MainActor func testApprovedPhotoDenied() {
        let app = launch(mode: "photo-denied")
        touch("相册扫码", in: app, timeout: 15)
        touch("保存到相册", in: app)
        touch("保存", in: app)
        XCTAssertTrue(app.staticTexts["请允许添加照片"].waitForExistence(timeout: 6))
        saveScreenshot("i1-17-photo-denied-portrait")
        turnLandscape(app)
        saveScreenshot("i1-17-photo-denied-landscape")
        touch("去设置", in: app)
        touch("保存到相册", in: app)
        XCTAssertTrue(app.staticTexts["保存到相册？"].exists)
        touch("取消", in: app)
        touch("返回", in: app)
        XCTAssertFalse(app.buttons["删掉相册里的登录码"].exists)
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
        turnLandscape(app)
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
