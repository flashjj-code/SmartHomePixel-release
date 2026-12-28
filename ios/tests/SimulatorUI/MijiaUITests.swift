import XCTest
import UIKit

final class MijiaUITests: XCTestCase {
    @MainActor private var target: XCUIApplication?
    @MainActor private var caseName = ""
    @MainActor private var collecting = false
    @MainActor private var issueNumber = 0

    @MainActor private func fixture(_ method: String) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "com.example.smarthomepixel.i1batch1")
        caseName = String(method.prefix(while: { $0.isLetter }))
        app.launchEnvironment["SMARTHOME_I1_FIXTURE"] = "1"
        app.launchEnvironment["SMARTHOME_I1_CASE_NAME"] = caseName
        app.launchEnvironment["SMARTHOME_I1_CASE_SCOPE"] = UUID().uuidString
        target = app
        // Do not rotate the previous case's live app while preparing a new launch.
        if app.state != .notRunning && app.state != .unknown {
            trace("previous-terminate")
            app.terminate()
            XCTAssertEqual(app.state, .notRunning)
            trace("previous-ended")
        }
        XCUIDevice.shared.orientation = .portrait
        return app
    }

    @MainActor private func launch(mode: String = "", method: String = #function) -> XCUIApplication {
        continueAfterFailure = false
        let app = fixture(method)
        app.launchEnvironment["SMARTHOME_I1_MODE"] = mode
        app.launch()
        return app
    }

    @MainActor private func trace(_ event: String) {
        let time = String(format: "%.3f", ProcessInfo.processInfo.systemUptime)
        print("I1_CONTROL \(caseName) \(time) \(event)")
    }

    // Take a single snapshot. Never include arbitrary labels, values, identifiers or debugDescription.
    @MainActor private func hierarchy(_ app: XCUIApplication) -> String {
        let allowed: Set<String> = [
            "登录米家", "相册扫码", "先拍房间", "保存到相册", "保存到相册？", "打开米家", "保存", "取消",
            "返回", "取码失败", "重新取码", "请允许添加照片", "去设置", "没有房子", "没有设备", "更多",
            "删掉相册里的登录码", "退出未完成", "退出登录", "退出", "重试", "诊断", "刷新设备", "关闭",
            "示例甲屋", "示例乙屋", "示例书房", "示例客厅", "示例甲屋，切换房子", "示例乙屋，切换房子"
        ]
        guard let root = try? app.snapshot() else { return "snapshot unavailable" }
        var lines = [String]()
        func visit(_ node: XCUIElementSnapshot, depth: Int) {
            let label = allowed.contains(node.label) ? node.label : (node.identifier == "mijia-device" ? "mijia-device" : "-")
            let frame = node.frame
            let rect = [frame.minX, frame.minY, frame.width, frame.height].map {
                $0.isFinite && abs($0) < 10000 ? String(Int($0.rounded())) : "?"
            }.joined(separator: ",")
            lines.append("\(depth) type=\(node.elementType.rawValue) enabled=\(node.isEnabled) frame=\(rect) label=\(label)")
            for child in node.children { visit(child, depth: depth + 1) }
        }
        visit(root, depth: 0)
        return lines.joined(separator: "\n")
    }

    override func record(_ issue: XCTIssue) {
        // continueAfterFailure may stop the case inside super.record.
        if Thread.isMainThread {
            MainActor.assumeIsolated { captureFailure() }
        } else {
            DispatchQueue.main.sync { self.captureFailure() }
        }
        super.record(issue)
    }

    @MainActor private func captureFailure() {
        guard !collecting, let app = target else { return }
        collecting = true
        defer { collecting = false }
        issueNumber += 1
        trace("failure-\(issueNumber)")
        let suffix = "\(caseName)-\(issueNumber)"
        // This runner only uses a fresh simulator, fake cloud and blank login code view.
        saveScreenshot("i1-failure-screen-" + suffix)
        let tree = XCTAttachment(string: hierarchy(app))
        tree.name = "i1-failure-hierarchy-" + suffix
        tree.lifetime = .keepAlways
        add(tree)
    }

    @MainActor private func touch(_ name: String, in app: XCUIApplication, timeout: TimeInterval = 8) {
        let button = app.buttons[name].firstMatch
        let reminder = name == "删掉相册里的登录码"
        let scan = name == "相册扫码"
        if scan {
            trace("scan-query")
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout), "scan foreground")
            XCTAssertGreaterThan(app.frame.height, app.frame.width, "scan portrait")
            trace("scan-foreground")
        }
        if reminder { trace("reminder-query") }
        if reminder && button.exists {
            XCTAssertTrue(button.exists, name)
        } else {
            XCTAssertTrue(button.waitForExistence(timeout: timeout), name)
        }
        if reminder { trace("reminder-visible") }
        // Sample the same hit condition now instead of waiting for the first periodic poll.
        if reminder && button.isHittable {
            XCTAssertTrue(button.isHittable, name)
        } else {
            let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: timeout), .completed, name)
        }
        if reminder {
            trace("reminder-hittable")
            if caseName == "testSupplementalViews" {
                saveScreenshot("i1-extra-reminder")
            }
        }
        if scan {
            XCTAssertTrue(button.isEnabled, name)
            trace("scan-hittable")
        }
        button.tap()
        if scan { trace("scan-tap-returned") }
        if reminder {
            trace("reminder-tap-returned")
            let absent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: button)
            XCTAssertEqual(XCTWaiter.wait(for: [absent], timeout: timeout), .completed, name)
            trace("reminder-absent")
        }
    }

    @MainActor private func settledLandscape() -> XCUIScreenshot {
        // The accessibility frame rotates before the compositor finishes. Compare
        // captured pixels, not PNG metadata, and attach the original settled frame.
        let end = ProcessInfo.processInfo.systemUptime + 6
        var shot = XCUIScreen.main.screenshot()
        var stableSince = ProcessInfo.processInfo.systemUptime
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            let next = XCUIScreen.main.screenshot()
            let now = ProcessInfo.processInfo.systemUptime
            if let a = shot.image.cgImage?.dataProvider?.data,
               let b = next.image.cgImage?.dataProvider?.data, CFEqual(a, b) {
                if now - stableSince >= 0.5 { return next }
            } else {
                stableSince = now
            }
            shot = next
        } while ProcessInfo.processInfo.systemUptime < end
        XCTFail("Landscape frame did not settle")
        return shot
    }

    @MainActor private func saveScreenshot(_ name: String) {
        let settle = name.hasSuffix("-landscape") || name == "i1-extra-room-overflow" || name == "i1-scroll-rooms-end"
        let shot = settle ? settledLandscape() : XCUIScreen.main.screenshot()
        let image = XCTAttachment(screenshot: shot)
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor func testEntryDiagnostic() {
        let app = fixture(#function)
        app.launchEnvironment["SMARTHOME_I1_DIAGNOSTIC"] = "1"
        app.launch()
        let title = app.staticTexts["登录米家"].waitForExistence(timeout: 15)
        saveScreenshot("i1-diagnostic-first-screen")
        let hierarchy = XCTAttachment(string: self.hierarchy(app))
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
        let app = fixture(#function)
        app.launchEnvironment["SMARTHOME_I1_DIAGNOSTIC"] = "1"
        app.launchEnvironment["SMARTHOME_I1_NATIVE_STORAGE_PROBE"] = "1"
        app.launch()
        let login = app.staticTexts["登录米家"]
        let cleanup = app.staticTexts["退出未完成"]
        let visible = login.waitForExistence(timeout: 8) || cleanup.waitForExistence(timeout: 8)
        saveScreenshot("i1-diagnostic-native-storage")
        let hierarchy = XCTAttachment(string: self.hierarchy(app))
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
        touch("删掉相册里的登录码", in: app)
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

    @MainActor private func waitForHit(_ element: XCUIElement) {
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 6), .completed)
    }

    @MainActor private func reopenList(_ app: XCUIApplication, mode: String) {
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["SMARTHOME_I1_MODE"] = mode
        app.launch()
        XCTAssertTrue(device("离线", in: app).waitForExistence(timeout: 12))
    }

    @MainActor func testDeviceConfirmation() {
        let app = launch(mode: "review-device")
        signIn(app)
        let row = app.buttons["mijia-device"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        XCTAssertTrue(row.label.contains("未核对"))
        touch("mijia-device", in: app)
        let question = app.staticTexts["是「示例台灯」吗？"]
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["在哪个房间？"].exists)
        XCTAssertTrue(app.buttons["示例客厅"].isSelected)
        XCTAssertFalse(app.buttons["更多"].exists)
        saveScreenshot("i1-review-card-portrait")
        touch("不是", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        XCTAssertTrue(row.label.contains("未核对"))
        touch("mijia-device", in: app)
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        touch("示例书房", in: app)
        turnLandscape(app)
        XCTAssertTrue(app.buttons["示例书房"].isSelected)
        saveScreenshot("i1-review-card-landscape")
        touch("是这台", in: app)
        XCTAssertFalse(question.exists)
        XCTAssertTrue(app.buttons["示例台灯"].waitForExistence(timeout: 6))
        touch("关闭", in: app)
        XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 6))
        XCTAssertFalse(device("未核对", in: app).exists)
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let restored = device("示例台灯", in: app)
        XCTAssertTrue(restored.waitForExistence(timeout: 12))
        XCTAssertFalse(device("未核对", in: app).exists)
        XCTAssertGreaterThan(restored.frame.minY, app.staticTexts["示例书房"].firstMatch.frame.maxY)
        touch("mijia-device", in: app)
        touch("示例台灯", in: app)
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["示例书房"].isSelected)
        touch("不是", in: app)
        XCTAssertTrue(device("未核对", in: app).waitForExistence(timeout: 6))
        app.terminate()
        app.launch()
        XCTAssertTrue(device("未核对", in: app).waitForExistence(timeout: 12))
        // Reconfirm after the cold revocation before accessing the real control card.
        XCTAssertFalse(app.buttons["mijia-switch-202"].exists)
        touch("mijia-device", in: app)
        touch("是这台", in: app)
        let power = app.buttons["mijia-switch-202"].firstMatch
        let ready = NSPredicate(format: "enabled == true AND hittable == true AND value == %@", "开启")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate:ready,object:power)],
                                       timeout:8), .completed)
        power.tap()
        let off = NSPredicate(format: "enabled == true AND value == %@", "关闭")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate:off,object:power)],
                                       timeout:8), .completed)
        touch("关闭", in:app)
        XCTAssertEqual(app.buttons["mijia-switch-202"].firstMatch.value as? String, "关闭")
    }

    @MainActor func testSupplementalViews() {
        // The same isolated domain survives these relaunches. Login and refresh use real controls.
        let app = launch(mode: "review-single")
        let long = "示例长名称住宅用于验证窄屏房屋标题和列表省略效果"
        let picker = long + "，切换房子"
        signIn(app)
        XCTAssertTrue(app.staticTexts[long].waitForExistence(timeout: 8))
        XCTAssertTrue(device("离线", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons[picker].exists)
        touch("更多", in: app)
        XCTAssertTrue(app.buttons["退出登录"].waitForExistence(timeout: 6))
        saveScreenshot("i1-extra-more-menu")
        touch("刷新设备", in: app)
        XCTAssertTrue(device("离线", in: app).waitForExistence(timeout: 8))
        turnLandscape(app)
        XCTAssertTrue(app.staticTexts[long].exists)
        saveScreenshot("i1-extra-single-long-landscape")

        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["SMARTHOME_I1_MODE"] = "review-many"
        app.launch()
        XCTAssertTrue(device("离线", in: app).waitForExistence(timeout: 12))
        touch(picker, in: app)
        XCTAssertTrue(app.buttons[long].waitForExistence(timeout: 6))
        saveScreenshot("i1-extra-long-house-menu")
        trace("houses-scroll-prepare")
        turnLandscape(app)
        XCTAssertTrue(app.buttons[long].exists)
        saveScreenshot("i1-extra-house-menu-landscape")
        trace("houses-scroll-start")
        app.buttons["示例住宅3"].swipeUp()
        waitForHit(app.buttons["示例住宅8"])
        trace("houses-last-visible")
        let lastHouse = app.buttons["示例住宅8"]
        if lastHouse.frame.maxY > app.frame.maxY - 27 + 1 { lastHouse.swipeUp() }
        saveScreenshot("i1-scroll-houses-end-landscape")
        // The final row ends at the inner edge (25 pt clearance plus 2 pt border).
        XCTAssertEqual(app.buttons["示例住宅8"].frame.maxY, app.frame.maxY - 27, accuracy: 1)
        trace("houses-scroll-end")
        touch(picker, in: app)
        XCTAssertFalse(app.buttons[long].exists)

        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["SMARTHOME_I1_MODE"] = "review-retry"
        app.launch()
        XCTAssertTrue(app.buttons["刷新设备"].waitForExistence(timeout: 12))
        saveScreenshot("i1-extra-refresh")
        let retry = app.buttons["刷新设备"].firstMatch
        XCTAssertEqual(retry.frame.width, 150, accuracy: 1)
        XCTAssertEqual(retry.frame.height, 44, accuracy: 1)
        XCTAssertEqual(retry.frame.midX, app.frame.midX, accuracy: 1)
        XCTAssertEqual(retry.frame.minY, 303, accuracy: 1)
        turnLandscape(app)
        _ = settledLandscape()
        XCTAssertEqual(retry.frame.width, 150, accuracy: 1)
        XCTAssertEqual(retry.frame.minY, 154, accuracy: 1)
        XCTAssertEqual(retry.frame.midX, app.frame.midX - 5, accuracy: 1)
        trace("retry-landscape-centered")
        touch("刷新设备", in: app)
        XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 8))

        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["SMARTHOME_I1_MODE"] = "review-expired"
        app.launch()
        XCTAssertTrue(app.staticTexts["登录过期"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["登录"].exists)
        saveScreenshot("i1-extra-expired")

        reopenList(app, mode: "review-offline-list")
        touch("更多", in: app)
        touch("刷新设备", in: app)
        XCTAssertFalse(app.buttons["退出登录"].exists)
        let cachedRetry = app.buttons["刷新设备"].firstMatch
        XCTAssertTrue(cachedRetry.waitForExistence(timeout: 8))
        XCTAssertEqual(cachedRetry.frame.width, app.frame.width - 24, accuracy: 1)
        XCTAssertEqual(cachedRetry.frame.minY, 163, accuracy: 1)
        XCTAssertTrue(device("离线", in: app).exists)
        saveScreenshot("i1-extra-offline-list")

        reopenList(app, mode: "review-expired-list")
        touch("更多", in: app)
        touch("刷新设备", in: app)
        XCTAssertTrue(app.staticTexts["登录过期"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts[long].exists)
        XCTAssertTrue(app.buttons["示例书房"].exists)
        XCTAssertTrue(device("离线", in: app).exists)
        XCTAssertFalse(app.buttons["mijia-device"].exists)
        saveScreenshot("i1-extra-expired-list")
        touch("登录", in: app)
        XCTAssertTrue(app.buttons["保存到相册"].waitForExistence(timeout: 8))
        touch("返回", in: app)
        XCTAssertTrue(app.staticTexts["登录过期"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts[long].exists)
        XCTAssertTrue(app.buttons["示例书房"].exists)
        XCTAssertTrue(device("离线", in: app).exists)
        XCTAssertFalse(app.buttons["mijia-device"].exists)
        saveScreenshot("i1-extra-expired-return")

        trace("rooms-scroll-prepare")
        reopenList(app, mode: "review-rooms")
        waitForHit(app.buttons["示例房间2"])
        saveScreenshot("i1-extra-room-overflow")
        trace("rooms-scroll-start")
        app.buttons["示例房间2"].swipeLeft()
        waitForHit(app.buttons["示例房间6"])
        trace("rooms-last-visible")
        let lastRoom = app.buttons["示例房间6"]
        if lastRoom.frame.maxX > app.frame.maxX - 12 + 1 { lastRoom.swipeLeft() }
        saveScreenshot("i1-scroll-rooms-end")
        XCTAssertEqual(app.buttons["示例房间6"].frame.maxX, app.frame.maxX - 12, accuracy: 1)
        trace("rooms-scroll-end")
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
        touch("删掉相册里的登录码", in: app)
        XCTAssertTrue(device("执行中", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(device("结果未知", in: app).exists)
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
