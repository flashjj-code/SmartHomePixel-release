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
        let photoDialog = name == "保存" || (name == "取消" && app.staticTexts["保存到相册？"].exists)
        if photoDialog {
            XCTAssertTrue(app.staticTexts["保存到相册？"].exists)
            XCTAssertEqual(app.buttons.matching(identifier: "保存").count, 1)
            XCTAssertEqual(app.buttons.matching(identifier: "取消").count, 1)
            XCTAssertFalse(app.buttons["保存到相册"].exists)
            XCTAssertFalse(app.buttons["返回"].exists)
        }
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
        if photoDialog {
            XCTAssertTrue(app.buttons["保存"].isHittable)
            XCTAssertTrue(app.buttons["取消"].isHittable)
            trace("save-dialog-isolated")
        }
        if scan {
            XCTAssertTrue(button.isEnabled, name)
            trace("scan-hittable")
        }
        if scan { trace("scan-tap") }
        if name == "保存到相册" { trace("photo-request-tap") }
        if photoDialog { trace(name == "保存" ? "photo-save-tap" : "photo-cancel-tap") }
        button.tap()
        if scan { trace("scan-tap-returned") }
        if name == "保存到相册" { trace("photo-request-returned") }
        if photoDialog { trace(name == "保存" ? "photo-save-returned" : "photo-cancel-returned") }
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
        let settle = name.hasPrefix("i1-card-") || name.hasSuffix("-landscape") || name == "i1-extra-room-overflow" || name == "i1-scroll-rooms-end"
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

    @MainActor private func assertCardIsolation(_ app: XCUIApplication) {
        // Neither the list nor its visual row copy is an accessibility target.
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "mijia-device").count, 0)
        XCTAssertEqual(app.buttons.matching(identifier: "关闭").count, 1)
        XCTAssertTrue(app.buttons["关闭"].isHittable)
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
        assertCardIsolation(app)
        trace("review-isolated")
        touch("关闭", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        XCTAssertFalse(question.exists)
        XCTAssertTrue(row.label.contains("未核对"))
        touch("mijia-device", in: app)
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        assertCardIsolation(app)
        saveScreenshot("i1-review-card-portrait")
        touch("不是", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        XCTAssertTrue(row.label.contains("未核对"))
        touch("mijia-device", in: app)
        XCTAssertTrue(question.waitForExistence(timeout: 6))
        touch("示例书房", in: app)
        turnLandscape(app)
        XCTAssertTrue(app.buttons["示例书房"].isSelected)
        assertCardIsolation(app)
        saveScreenshot("i1-review-card-landscape")
        touch("是这台", in: app)
        XCTAssertFalse(question.exists)
        XCTAssertTrue(app.buttons["示例台灯"].waitForExistence(timeout: 6))
        assertCardIsolation(app)
        trace("controls-isolated")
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
        assertCardIsolation(app)
        power.tap()
        let off = NSPredicate(format: "enabled == true AND value == %@", "关闭")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate:off,object:power)],
                                       timeout:8), .completed)
        touch("关闭", in:app)
        XCTAssertEqual(app.buttons["mijia-switch-202"].firstMatch.value as? String, "关闭")
    }

    @MainActor func testApprovedGuideAndReadOnlyDevice() {
        let app = launch(mode:"card-179")
        signIn(app)
        let row = device("示例只读插座",in:app)
        XCTAssertTrue(row.waitForExistence(timeout:12))
        XCTAssertFalse(app.buttons["mijia-switch-179"].exists)
        XCTAssertFalse(app.buttons["mijia-device"].exists)
        XCTAssertFalse(row.label.contains("未核对"))
        row.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
        XCTAssertFalse(app.buttons["是这台"].exists)
        for edge in ["portrait","landscape"] {
            if edge == "landscape" { turnLandscape(app) }
            touch("更多",in:app)
            var bottom: CGFloat = 0
            for title in ["拍房间","刷新设备","使用说明","退出登录"] {
                let button = app.buttons[title].firstMatch
                waitForHit(button)
                XCTAssertTrue(button.isEnabled)
                XCTAssertTrue(app.frame.contains(button.frame))
                XCTAssertGreaterThanOrEqual(button.frame.minY,bottom)
                bottom = button.frame.maxY
            }
            saveScreenshot("i1-card-menu-"+edge)
            touch("使用说明",in:app)
            XCTAssertTrue(app.staticTexts["首次核对"].waitForExistence(timeout:5))
            XCTAssertEqual(app.staticTexts.matching(identifier:"使用说明").count,1)
            saveScreenshot("i1-card-guide-"+edge)
            let end = app.staticTexts["网关和路由器本身只能看，要操作请用米家。"]
            let scroll = app.scrollViews.firstMatch
            XCTAssertTrue(scroll.waitForExistence(timeout:5))
            for _ in 0..<5 where !end.isHittable { scroll.swipeUp() }
            waitForHit(end)
            XCTAssertTrue(app.frame.contains(end.frame))
            saveScreenshot("i1-card-guide-end-"+edge)
            touch("mijia-guide-close",in:app)
            XCTAssertTrue(row.waitForExistence(timeout:5))
            XCTAssertFalse(app.staticTexts["首次核对"].exists)
        }
        for (mode,label) in [("empty","没有房子"),("review-retry","刷新设备"),("guide-offline","网络未连接"),("review-expired","登录过期")] {
            app.terminate()
            XCUIDevice.shared.orientation = .portrait
            app.launchEnvironment["SMARTHOME_I1_MODE"] = mode
            app.launch()
            let marker = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@",label)).firstMatch
            XCTAssertTrue(marker.waitForExistence(timeout:12),mode)
            touch("更多",in:app)
            touch("使用说明",in:app)
            XCTAssertTrue(app.staticTexts["首次核对"].waitForExistence(timeout:6))
            touch("mijia-guide-close",in:app)
            XCTAssertTrue(marker.waitForExistence(timeout:6))
        }
        app.terminate()
        app.launchEnvironment["SMARTHOME_I1_MODE"] = "guide-narrow"
        app.launch()
        for edge in ["portrait","landscape"] {
            if edge == "landscape" { turnLandscape(app) }
            let last = device("示例只读插座22",in:app)
            XCTAssertTrue(last.waitForExistence(timeout:12))
            let scroll = app.scrollViews.firstMatch
            for _ in 0..<10 where !last.isHittable { scroll.swipeUp() }
            waitForHit(last)
            _ = settledLandscape()
            let frame = last.frame
            for backdrop in [false,true] {
                touch("更多",in:app)
                var bottom:CGFloat = 0
                for title in ["拍房间","刷新设备","使用说明","退出登录"] {
                    let item = app.buttons[title].firstMatch
                    waitForHit(item)
                    XCTAssertTrue(item.isEnabled)
                    XCTAssertTrue(app.frame.contains(item.frame))
                    XCTAssertGreaterThanOrEqual(item.frame.minY,bottom)
                    XCTAssertGreaterThanOrEqual(item.frame.height,44)
                    bottom = item.frame.maxY
                }
                if !backdrop { saveScreenshot("i1-card-small-menu-"+edge) }
                touch("使用说明",in:app)
                let close = app.buttons["mijia-guide-close"]
                waitForHit(close)
                let end = app.staticTexts["网关和路由器本身只能看，要操作请用米家。"]
                for _ in 0..<6 where !end.isHittable { app.scrollViews.firstMatch.swipeUp() }
                waitForHit(end)
                XCTAssertTrue(close.isHittable)
                XCTAssertLessThan(close.frame.maxY,end.frame.minY)
                if backdrop {
                    let pad:CGFloat = edge == "portrait" ? 320 : 568
                    app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
                        .withOffset(CGVector(dx:8-pad/2,dy:0)).tap()
                } else {
                    saveScreenshot("i1-card-small-guide-end-"+edge)
                    touch("mijia-guide-close",in:app)
                }
                XCTAssertTrue(last.waitForExistence(timeout:6))
                XCTAssertEqual(last.frame.minY,frame.minY,accuracy:1)
                XCTAssertFalse(app.staticTexts["首次核对"].exists)
            }
        }
    }

    @MainActor func testSplitRowsStayReadOnly() {
        let app = launch(mode:"split-panel")
        signIn(app)
        for name in ["panel","triple","double","neutral"] {
            if name != "panel" {
                app.terminate()
                app.launchEnvironment["SMARTHOME_I1_MODE"] = "split-" + name
                app.launch()
            }
            let normal = app.buttons["mijia-device"].firstMatch
            XCTAssertTrue(normal.waitForExistence(timeout:12))
            XCTAssertEqual(app.buttons.matching(identifier:"mijia-device").count,1)
            XCTAssertTrue(normal.label.contains("示例主开关") && normal.label.contains("未核对"))
            saveScreenshot("i1-card-split-" + name + "-portrait")
            for label in ["同型主机分路","未标主机分路","零值主机分路","网关直连分路"] {
                let row = device(label,in:app)
                XCTAssertTrue(row.waitForExistence(timeout:5))
                XCTAssertTrue(app.frame.contains(row.frame) && row.frame.height > 0)
                XCTAssertFalse(row.label.contains("未核对"))
                row.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap()
                XCTAssertFalse(app.buttons["是这台"].exists)
                XCTAssertFalse(app.buttons[label].exists)
                XCTAssertTrue(normal.isHittable)
            }
            touch("mijia-device",in:app)
            XCTAssertTrue(app.staticTexts["是「示例主开关」吗？"].waitForExistence(timeout:6))
            touch("不是",in:app)
            XCTAssertTrue(normal.waitForExistence(timeout:5))
            trace("split-" + name + "-verified")
        }
    }

    @MainActor func testDiffuserDirection() {
        let app = launch(mode:"diffuser-blocked")
        signIn(app)
        for scene in ["blocked","enable","disable"] {
            if scene != "blocked" {
                app.terminate()
                app.launchEnvironment["SMARTHOME_I1_MODE"] = "diffuser-" + scene
                app.launch()
            }
            XCTAssertTrue(device("示例香薰机",in:app).waitForExistence(timeout:12))
            touch("mijia-device",in:app)
            touch("是这台",in:app)
            touch("mijia-more-controls",in:app)
            let option = app.buttons["mijia-switch-815"].firstMatch
            let initial = scene == "disable" ? "开启" : "关闭"
            let known = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",initial),object:option)
            XCTAssertEqual(XCTWaiter.wait(for:[known],timeout:8),.completed)
            if !app.frame.contains(option.frame) { app.scrollViews.firstMatch.swipeUp() }
            XCTAssertEqual(option.isEnabled,scene != "blocked")
            if scene == "blocked" {
                XCTAssertTrue(app.frame.contains(option.frame) && option.frame.height > 0)
                app.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0))
                    .withOffset(CGVector(dx:option.frame.midX,dy:option.frame.midY)).tap()
                XCTAssertEqual(option.value as? String,"关闭")
                XCTAssertFalse(app.staticTexts["没成功"].exists)
            } else {
                waitForHit(option)
                option.tap()
                let final = scene == "enable" ? "开启" : "关闭"
                let done = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",final),object:option)
                XCTAssertEqual(XCTWaiter.wait(for:[done],timeout:8),.completed)
                XCTAssertFalse(app.staticTexts["没成功"].exists)
            }
            saveScreenshot("i1-card-diffuser-" + scene + "-portrait")
            trace("diffuser-" + scene + "-verified")
        }
    }

    @MainActor func testGatewayChildrenWithoutChannel() {
        let app = launch(mode:"gateway-hub-lamp")
        signIn(app)
        for hub in ["hub","lumi"] {
            for (kind,label,line) in [("lamp","示例灯",1314),("wall","示例墙壁开关",644),
                                     ("curtain","示例窗帘",945),("plug","示例插座",190)] {
                if hub != "hub" || kind != "lamp" {
                    app.terminate()
                    app.launchEnvironment["SMARTHOME_I1_MODE"] = "gateway-\(hub)-\(kind)"
                    app.launch()
                }
                let row = app.buttons["mijia-device"].firstMatch
                XCTAssertTrue(row.waitForExistence(timeout:12))
                XCTAssertEqual(app.buttons.matching(identifier:"mijia-device").count,1)
                XCTAssertTrue(row.label.contains(label) && row.label.contains("未核对"))
                XCTAssertFalse(device("示例网关",in:app).label.contains("未核对"))
                touch("mijia-device",in:app)
                XCTAssertTrue(app.staticTexts["是「\(label)」吗？"].waitForExistence(timeout:6))
                XCTAssertTrue(app.buttons["示例客厅"].isSelected)
                touch("是这台",in:app)
                XCTAssertTrue(app.buttons[label].waitForExistence(timeout:6))
                if line == 945 {
                    touch("打开",in:app)
                    XCTAssertTrue(app.staticTexts["已发送"].waitForExistence(timeout:6))
                } else {
                    let power = app.buttons["mijia-switch-\(line)"].firstMatch
                    let ready = XCTNSPredicateExpectation(predicate:NSPredicate(
                        format:"enabled == true AND hittable == true AND value == %@", "开启"),object:power)
                    XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:8),.completed)
                    power.tap()
                    let off = XCTNSPredicateExpectation(predicate:NSPredicate(
                        format:"enabled == true AND value == %@", "关闭"),object:power)
                    XCTAssertEqual(XCTWaiter.wait(for:[off],timeout:8),.completed)
                }
                trace("child-" + hub + "-" + kind + "-verified")
            }
        }
    }

    @MainActor func testApprovedControlCards() {
        let cards = [(1314,"灯","lamp"), (168,"插座","plug"), (394,"墙壁开关","wall"),
                     (1161,"空调","ac"), (1360,"净化器","purifier"), (1285,"音箱","speaker"),
                     (1232,"电视","tv"), (945,"窗帘","curtain"), (1099,"洗衣机","washer"),
                     (1153,"热水器","heater"), (1383,"风扇","fan")]
        let app = launch(mode:"card-1314")
        signIn(app)
        for (line,kind,slug) in cards {
            if line != 1314 {
                app.terminate()
                XCUIDevice.shared.orientation = .portrait
                app.launchEnvironment["SMARTHOME_I1_MODE"] = "card-\(line)"
                app.launch()
            }
            let name = line == 1153 ? kind : "示例"+kind
            XCTAssertTrue(device(name,in:app).waitForExistence(timeout:12))
            touch("mijia-device",in:app)
            XCTAssertTrue(app.staticTexts["是「\(name)」吗？"].waitForExistence(timeout:6))
            touch("是这台",in:app)
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout:6))
            if line == 1153 {
                XCTAssertTrue(app.buttons["关闭热水器"].waitForExistence(timeout:6))
                XCTAssertFalse(app.buttons["开启"].exists)
                XCTAssertFalse(app.buttons["升高温度"].exists)
                XCTAssertFalse(app.buttons["降低温度"].exists)
                XCTAssertTrue(app.staticTexts["45°C"].firstMatch.waitForExistence(timeout:6))
            }
            if line == 1232 { XCTAssertFalse(app.buttons["开机"].exists) }
            if line == 1285 {
                XCTAssertFalse(app.buttons["快进10秒"].exists)
                let play = app.buttons["播放"].firstMatch
                let playable = XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:play)
                XCTAssertEqual(XCTWaiter.wait(for:[playable],timeout:8),.completed)
                touch("播放",in:app)
                XCTAssertFalse(app.staticTexts["没成功"].exists)
            }
            if line == 168 {
                XCTAssertFalse(app.buttons["mijia-switch-167"].exists)
                touch("mijia-switch-168",in:app)
                XCTAssertTrue(app.staticTexts["关闭 USB 供电？"].waitForExistence(timeout:5))
                XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "mijia-device").count, 0)
                XCTAssertFalse(app.buttons["更多"].exists)
                XCTAssertFalse(app.buttons[name].exists)
                XCTAssertFalse(app.buttons["mijia-more-controls"].exists)
                XCTAssertFalse(app.buttons["mijia-switch-168"].exists)
                XCTAssertTrue(app.buttons["取消"].isHittable)
                trace("command-isolated")
                touch("取消",in:app)
                XCTAssertTrue(app.buttons["mijia-switch-168"].waitForExistence(timeout:5))
                XCTAssertFalse(app.staticTexts["关闭 USB 供电？"].exists)
                XCTAssertTrue(app.buttons["mijia-switch-168"].isHittable)
                trace("command-dismissed")
            }
            saveScreenshot("i1-card-"+slug+"-portrait")
            if line == 1285 {
                touch("mijia-more-controls",in:app)
                let b = ["播放音乐","播放电台","单曲循环","结束播放"].map { app.buttons[$0].firstMatch }
                for item in b { XCTAssertTrue(item.waitForExistence(timeout:5)) }
                XCTAssertEqual(b[0].frame.minY,b[1].frame.minY,accuracy:1)
                XCTAssertEqual(b[2].frame.minY,b[3].frame.minY,accuracy:1)
                XCTAssertLessThan(b[0].frame.minY,b[2].frame.minY)
                XCTAssertFalse(app.buttons["快进10秒"].exists)
                XCTAssertFalse(app.buttons["快退10秒"].exists)
                saveScreenshot("i1-card-speaker-more-portrait")
                touch("mijia-more-controls",in:app)
            }
            turnLandscape(app)
            XCTAssertTrue(app.buttons[name].exists)
            saveScreenshot("i1-card-"+slug+"-landscape")
            if line == 1285 {
                touch("mijia-more-controls",in:app)
                waitForHit(app.buttons["播放音乐"].firstMatch)
                XCTAssertEqual(app.buttons["播放音乐"].frame.minY,app.buttons["播放电台"].frame.minY,accuracy:1)
                saveScreenshot("i1-card-speaker-more-landscape")
                touch("不常用",in:app)
                XCTAssertFalse(app.staticTexts["说话"].exists)
                XCTAssertFalse(app.staticTexts["音箱"].exists)
                XCTAssertTrue(app.buttons["唤醒"].waitForExistence(timeout:6))
                saveScreenshot("i1-card-speaker-advanced-landscape")
            }
        }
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
        XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 15))
        trace("code-login-visible")
        touch("相册扫码", in: app, timeout: 15)
        XCTAssertTrue(app.staticTexts["取码失败"].waitForExistence(timeout: 6))
        trace("code-failure-visible")
        saveScreenshot("i1-17-code-failed-portrait")
        turnLandscape(app)
        saveScreenshot("i1-17-code-failed-landscape")
        touch("重新取码", in: app)
        XCTAssertTrue(app.buttons["保存到相册"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["删掉相册里的登录码"].exists)
        touch("返回", in: app)
        XCTAssertFalse(app.buttons["删掉相册里的登录码"].exists)
        XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 6))
        trace("code-back-verified")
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
