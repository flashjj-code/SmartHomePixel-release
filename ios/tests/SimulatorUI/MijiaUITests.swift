import XCTest
import UIKit

final class MijiaUITests: XCTestCase {
    @MainActor private var target: XCUIApplication?
    @MainActor private var caseName = ""
    private let caseScope = UUID().uuidString.lowercased()
    @MainActor private var collecting = false
    @MainActor private var issueNumber = 0
    @MainActor private var moreQuery = 0
    @MainActor private var curtainPhaseName = ""
    @MainActor private var curtainPhaseAttempt = 0
    @MainActor private var curtainPhaseOrientation = "portrait"
    @MainActor private var curtainFirstFailure = false
    @MainActor private var curtainSampleQuery = ""
    @MainActor private var curtainQueryIssueReported = false
    @MainActor private var curtainLastSample = CurtainSampleProblem(reason:"unavailable")

    // The assertion itself reports the original file/line and captures the failure.
    // Only prerequisites for the next action stop a scenario.
    private struct Stop: Error {}

    @MainActor private func need(_ check: () -> Void) throws {
        let before = issueNumber
        check()
        if issueNumber != before { throw Stop() }
    }

    @MainActor private func scene(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) {
        do { try body() }
        catch is Stop { /* already recorded */ }
        catch { XCTFail("Unexpected scenario error: \(error)", file: file, line: line) }
    }

    @MainActor private func foreground(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
        try need { XCTAssertEqual(app.state, .runningForeground, file: file, line: line) }
    }

    @MainActor private func readyToAct(_ element: XCUIElement, in app: XCUIApplication,
                                      file: StaticString = #filePath, line: UInt = #line) throws {
        try foreground(app, file: file, line: line)
        try need { XCTAssertTrue(element.exists, file: file, line: line) }
        try need { XCTAssertTrue(element.isEnabled && element.isHittable, file: file, line: line) }
    }

    // Identifier queries also match values, including an off switch whose value is "关闭".
    @MainActor private func closeButtons(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "label == %@", "关闭"))
    }

    @MainActor private func requireBackdrop(_ app: XCUIApplication, at point: CGPoint,
                                           outside content: [XCUIElement], padding: CGFloat,
                                           file: StaticString = #filePath, line: UInt = #line) throws {
        try foreground(app, file: file, line: line)
        // Compare app-space frames only. Keep screenPoint for rotation diagnostics.
        let raw = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: point.x - app.frame.minX, dy: point.y - app.frame.minY)).screenPoint
        print("I1_BACKDROP app=\(app.frame) point=\(point) screenPoint=\(raw)")
        let covers = closeButtons(app).allElementsBoundByIndex.filter {
            $0.identifier != "mijia-guide-close"
        }
        try need { XCTAssertEqual(covers.count, 1, file: file, line: line) }
        let cover = covers[0]
        try need { XCTAssertTrue(cover.exists && cover.isEnabled, file: file, line: line) }
        let bounds = cover.frame
        try need { XCTAssertTrue(app.frame.contains(point) && bounds.contains(point), file: file, line: line) }
        // Both probes tap the left margin. The panel covers the veil's center.
        // Its full-width scroll body or two-button row includes the leftmost content edge.
        try need { XCTAssertFalse(content.isEmpty, file: file, line: line) }
        for element in content {
            try need { XCTAssertTrue(element.exists, file: file, line: line) }
            let frame = element.frame
            try need { XCTAssertTrue(!frame.isEmpty && bounds.contains(frame), file: file, line: line) }
            try need { XCTAssertLessThan(point.x, frame.minX - padding, file: file, line: line) }
        }
    }

    @MainActor private func checkHiddenList(_ app: XCUIApplication, guide: Bool = false) {
        moreQuery += 1
        let matches = app.buttons.matching(identifier: "更多").allElementsBoundByIndex
        // Only fixture literals. Never print the accessibility value or an unrestricted snapshot.
        let allowed: Set<String> = ["", "更多", "关闭", "使用说明", "拍房间", "刷新设备", "退出登录",
                                    "ellipsis", "mijia-more-controls", "mijia-guide-close", "mijia-device"]
        let prefix = "I1_MORE \(caseName) query=\(moreQuery) guide=\(guide) count=\(matches.count)"
        var details = [prefix]
        for (index, match) in matches.enumerated() {
            guard let node = try? match.snapshot() else {
                details.append("\(prefix) index=\(index) snapshot unavailable")
                continue
            }
            let id = allowed.contains(node.identifier) ? node.identifier : "[redacted]"
            let label = allowed.contains(node.label) ? node.label : "[redacted]"
            details.append("\(prefix) index=\(index) frame=\(node.frame) id=[\(id)] label=[\(label)]")
        }
        // The existing evidence exporter preserves the runner log but filters custom attachments.
        let report = details.joined(separator: "\n")
        print(report)
        if !matches.isEmpty {
            let attachment = XCTAttachment(string: report)
            attachment.name = "i1-more-matches"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertFalse(app.buttons["更多"].exists)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "mijia-device").count, 0)
    }

    @MainActor private func fixture(_ method: String) throws -> XCUIApplication {
        continueAfterFailure = true
        let app = XCUIApplication(bundleIdentifier: "com.example.smarthomepixel.i1batch1")
        caseName = String(method.prefix(while: { $0.isLetter }))
        app.launchEnvironment["SMARTHOME_I1_FIXTURE"] = "1"
        app.launchEnvironment["SMARTHOME_I1_CASE_NAME"] = caseName
        app.launchEnvironment["SMARTHOME_I1_CASE_SCOPE"] = caseScope
        target = app
        // Do not rotate the previous case's live app while preparing a new launch.
        if app.state != .notRunning && app.state != .unknown {
            trace("previous-terminate")
            app.terminate()
            try need { XCTAssertEqual(app.state, .notRunning) }
            trace("previous-ended")
        }
        XCUIDevice.shared.orientation = .portrait
        return app
    }

    @MainActor private func launch(mode: String = "", method: String = #function) throws -> XCUIApplication {
        let app = try fixture(method)
        app.launchEnvironment["SMARTHOME_I1_MODE"] = mode
        app.launch()
        try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
        return app
    }

    @MainActor private func trace(_ event: String) {
        let time = String(format: "%.3f", ProcessInfo.processInfo.systemUptime)
        print("I1_CONTROL \(caseName) \(time) \(event) scope=\(caseScope)")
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
        // Capture each issue before returning control to a continuing test.
        if Thread.isMainThread {
            MainActor.assumeIsolated { captureFailure() }
        } else {
            DispatchQueue.main.sync { self.captureFailure() }
        }
        super.record(issue)
    }

    @MainActor private func captureFailure() {
        guard !collecting else { return }
        if caseName == "testOwnerCurtainDragAcrossOrientations", !curtainPhaseName.isEmpty {
            if !curtainSampleQuery.isEmpty && !curtainQueryIssueReported {
                curtainQueryIssueReported = true
                curtainSample(state:"query-issue",problem:CurtainSampleProblem(reason:"xctest-issue",query:curtainSampleQuery))
            }
            if !curtainFirstFailure {
                curtainFirstFailure = true
                curtainPhase(curtainPhaseName, state:"failed")
            }
        }
        issueNumber += 1
        guard let app = target else { return }
        collecting = true
        defer { collecting = false }
        trace("failure-\(issueNumber)")
        let suffix = "\(caseName)-\(issueNumber)"
        // This runner only uses a fresh simulator, fake cloud and blank login code view.
        saveScreenshot("i1-failure-screen-" + suffix)
        let tree = XCTAttachment(string: hierarchy(app))
        tree.name = "i1-failure-hierarchy-" + suffix
        tree.lifetime = .keepAlways
        add(tree)
    }

    @MainActor private func touch(_ name: String, in app: XCUIApplication, timeout: TimeInterval = 8) throws {
        let close = name == "关闭" ? closeButtons(app) : nil
        let button = close?.firstMatch ?? app.buttons[name].firstMatch
        let reminder = name == "删掉相册里的登录码"
        let scan = name == "相册扫码"
        if scan {
            trace("scan-query")
            try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: timeout), "scan foreground") }
            try need { XCTAssertGreaterThan(app.frame.height, app.frame.width, "scan portrait") }
            trace("scan-foreground")
        } else {
            try foreground(app)
        }
        if reminder { trace("reminder-query") }
        if reminder && button.exists {
            try need { XCTAssertTrue(button.exists, name) }
        } else {
            try need { XCTAssertTrue(button.waitForExistence(timeout: timeout), name) }
        }
        if reminder { trace("reminder-visible") }
        let photoIssues = issueNumber
        let photoDialog = name == "保存" || (name == "取消" && app.staticTexts["保存到相册？"].exists)
        if name == "取消" && !photoDialog {
            try need { XCTAssertTrue(app.staticTexts["关闭 USB 供电？"].exists) }
        }
        if name == "退出" {
            try need { XCTAssertTrue(app.staticTexts["退出登录？"].exists) }
            checkHiddenList(app)
        }
        if name == "使用说明" || name == "退出登录" { checkHiddenList(app) }
        if photoDialog {
            try need { XCTAssertTrue(app.staticTexts["保存到相册？"].exists) }
            XCTAssertFalse(app.staticTexts["相册扫码"].exists)
            XCTAssertEqual(app.buttons.matching(identifier: "保存").count, 1)
            XCTAssertEqual(app.buttons.matching(identifier: "取消").count, 1)
            XCTAssertFalse(app.buttons["保存到相册"].exists)
            XCTAssertFalse(app.buttons["返回"].exists)
        }
        // Sample the same hit condition now instead of waiting for the first periodic poll.
        if reminder && button.isHittable {
            try need { XCTAssertTrue(button.isHittable, name) }
        } else {
            let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: button)
            let result = XCTWaiter.wait(for: [hittable], timeout: timeout)
            if result != .completed && (name == "是这台" || name == "不是") && button.exists {
                // Retain the failed state before the one diagnostic tap can change it.
                let suffix = "\(caseName)-card-before-\(issueNumber + 1)"
                saveScreenshot("i1-failure-screen-" + suffix)
                let tree = XCTAttachment(string: hierarchy(app))
                tree.name = "i1-failure-hierarchy-" + suffix
                tree.lifetime = .keepAlways
                add(tree)
                let question = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "是「")).firstMatch
                let shown = question.exists
                let area = button.frame
                print("I1_CARD_FRAME \(area)")
                app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: area.midX - app.frame.minX, dy: area.midY - app.frame.minY)).tap()
                let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: question)
                trace(shown && XCTWaiter.wait(for: [gone], timeout: 3) == .completed ? "card-tap-fired" : "card-tap-dead")
            }
            // A diagnostic response never converts a failed wait into success or a second tap.
            try need { XCTAssertEqual(result, .completed, name) }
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
        }
        // A duplicate hidden node is an isolation issue. Two actionable targets are unsafe.
        if photoDialog || name == "取消" || name == "关闭" || name == "mijia-device" {
            let matches = (close ?? app.buttons.matching(identifier: name)).allElementsBoundByIndex
            if matches.count > 1 {
                try need { XCTAssertEqual(matches.filter { $0.isEnabled && $0.isHittable }.count, 1, name) }
            }
        }
        try readyToAct(button, in: app)
        if photoDialog && issueNumber == photoIssues { trace("save-dialog-isolated") }
        if scan {
            try need { XCTAssertTrue(button.isEnabled, name) }
            trace("scan-hittable")
        }
        if scan { trace("scan-tap") }
        if name == "保存到相册" { trace("photo-request-tap") }
        if photoDialog { trace(name == "保存" ? "photo-save-tap" : "photo-cancel-tap") }
        try need { button.tap() }
        if scan { trace("scan-tap-returned") }
        if name == "保存到相册" { trace("photo-request-returned") }
        if photoDialog { trace(name == "保存" ? "photo-save-returned" : "photo-cancel-returned") }
        if reminder {
            trace("reminder-tap-returned")
            let absent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: button)
            let before = issueNumber
            XCTAssertEqual(XCTWaiter.wait(for: [absent], timeout: timeout), .completed, name)
            if issueNumber == before { trace("reminder-absent") }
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
        scene {
            let app = try fixture(#function)
            app.launchEnvironment["SMARTHOME_I1_DIAGNOSTIC"] = "1"
            app.launch()
            try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
            let title = app.staticTexts["登录米家"].waitForExistence(timeout: 15)
            saveScreenshot("i1-diagnostic-first-screen")
            let hierarchy = XCTAttachment(string: self.hierarchy(app))
            hierarchy.name = "i1-diagnostic-hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            try need { XCTAssertTrue(title, "登录米家") }
            XCTAssertTrue(app.buttons["相册扫码"].exists, "相册扫码")
            XCTAssertTrue(app.buttons["先拍房间"].exists, "先拍房间")
            try touch("相册扫码", in: app)
            XCTAssertTrue(app.buttons["保存到相册"].waitForExistence(timeout: 8))
        }
    }

    @MainActor func testNativeStorageDiagnostic() {
        scene {
            let app = try fixture(#function)
            app.launchEnvironment["SMARTHOME_I1_DIAGNOSTIC"] = "1"
            app.launchEnvironment["SMARTHOME_I1_NATIVE_STORAGE_PROBE"] = "1"
            app.launch()
            try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
            let login = app.staticTexts["登录米家"]
            let cleanup = app.staticTexts["退出未完成"]
            let visible = login.waitForExistence(timeout: 8) || cleanup.waitForExistence(timeout: 8)
            saveScreenshot("i1-diagnostic-native-storage")
            let hierarchy = XCTAttachment(string: self.hierarchy(app))
            hierarchy.name = "i1-diagnostic-hierarchy-native-storage"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            try need { XCTAssertTrue(visible, "Expected a recognizable login or storage failure screen") }
            try need { XCTAssertTrue(login.exists) }
            try touch("相册扫码", in: app)
            XCTAssertTrue(app.buttons["保存到相册"].waitForExistence(timeout: 8))
        }
    }

    @MainActor private func device(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "mijia-device")
            .matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
    }

    @MainActor private func signIn(_ app: XCUIApplication) throws {
        try touch("相册扫码", in: app, timeout: 15)
        try finishFixtureSignIn(app)
    }

    @MainActor private func finishFixtureSignIn(_ app: XCUIApplication) throws {
        try touch("保存到相册", in: app)
        try touch("保存", in: app)
        try touch("打开米家", in: app)
        try touch("删掉相册里的登录码", in: app)
    }

    @MainActor private func signOut(_ app: XCUIApplication) throws {
        try touch("更多", in: app)
        try touch("退出登录", in: app)
        try touch("退出", in: app)
    }

    @MainActor private func turnLandscape(_ app: XCUIApplication) throws {
        try foreground(app)
        XCUIDevice.shared.orientation = .landscapeLeft
        let deadline = Date().addingTimeInterval(6)
        while app.frame.width <= app.frame.height && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        try need { XCTAssertGreaterThan(app.frame.width, app.frame.height) }
        try foreground(app)
    }

    @MainActor private func waitForHit(_ element: XCUIElement) throws {
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: element)
        try need { XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 6), .completed) }
    }

    // `isHittable` can record a failure while the scroll is still settling, before AX has
    // an activation point. Decide by settled geometry, then keep the hard hit check.
    @MainActor private func scrollUntilShown(_ item: XCUIElement, in scroll: XCUIElement, app: XCUIApplication,
                                             swipes: Int, bottom: CGFloat = 0) throws {
        func shown() throws -> Bool {
            try need { XCTAssertTrue(item.exists && scroll.exists) }
            var frame = item.frame
            var since = ProcessInfo.processInfo.systemUptime
            let limit = since + 3
            while ProcessInfo.processInfo.systemUptime < limit {
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
                let next = item.frame
                let now = ProcessInfo.processInfo.systemUptime
                if next != frame {
                    frame = next
                    since = now
                } else if now - since >= 0.5 {
                    let area = scroll.frame.insetBy(dx: -0.5, dy: -0.5)
                    return !frame.isEmpty && area.contains(frame) && app.frame.contains(frame) &&
                        scroll.frame.maxY - frame.maxY >= bottom
                }
            }
            return false
        }
        var visible = try shown()
        for _ in 0..<swipes where !visible {
            try readyToAct(scroll, in: app)
            try need { scroll.swipeUp() }
            visible = try shown()
        }
        try need { XCTAssertTrue(visible, "Text is not fully inside the settled scroll area") }
        try waitForHit(item)
    }

    @MainActor private func restartSignal(_ app: XCUIApplication, name: String,
                                          send: String? = nil, timeout: TimeInterval = 10,
                                          action: () throws -> Void = {}) throws {
        let scope = try XCTUnwrap(app.launchEnvironment["SMARTHOME_I1_CASE_SCOPE"]).lowercased()
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let ready = XCTestExpectation(description: name)
        let observer = Unmanaged.passUnretained(ready).toOpaque()
        let received = "i1.fixture." + name + "." + scope
        CFNotificationCenterAddObserver(center, observer, { _, observer, _, _, _ in
            guard let observer else { return }
            Unmanaged<XCTestExpectation>.fromOpaque(observer).takeUnretainedValue().fulfill()
        }, received as CFString, nil, .deliverImmediately)
        defer {
            CFNotificationCenterRemoveObserver(center, observer,
                CFNotificationName(rawValue:received as CFString), nil)
        }
        if let send {
            let trigger = "i1.fixture." + send + "." + scope
            CFNotificationCenterPostNotification(center,CFNotificationName(rawValue:trigger as CFString),nil,nil,true)
        }
        try action()
        try need { XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:timeout),.completed) }
    }

    @MainActor private func terminateSettled(_ app: XCUIApplication) throws {
        try restartSignal(app, name:"restart-ready", send:"restart-pause")
        app.terminate()
    }

    @MainActor private func reauthenticateFixture(_ app: XCUIApplication) throws {
        try need { XCTAssertTrue(app.staticTexts["登录过期"].waitForExistence(timeout:8)) }
        try touch("登录", in:app)
        try finishFixtureSignIn(app)
    }

    @MainActor private func reopenList(_ app: XCUIApplication, mode: String) throws {
        let expired = app.staticTexts["登录过期"].exists
        if expired { app.terminate() } else { try terminateSettled(app) }
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["SMARTHOME_I1_MODE"] = mode
        app.launch()
        try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
        if expired { try reauthenticateFixture(app) }
        try need { XCTAssertTrue(device("离线", in: app).waitForExistence(timeout: 12)) }
    }

    @MainActor private func assertCardIsolation(_ app: XCUIApplication) {
        // Neither the list nor its visual row copy is an accessibility target.
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "mijia-device").count, 0)
        let close = closeButtons(app)
        XCTAssertEqual(close.count, 1)
        XCTAssertTrue(close.firstMatch.isHittable)
        if app.frame.width > app.frame.height {
            XCTAssertGreaterThan(close.firstMatch.frame.midX, app.frame.midX)
        }
    }

    @MainActor private func assertRotationLayout(_ app: XCUIApplication, question: XCUIElement) throws {
        try need { XCTAssertTrue(question.waitForExistence(timeout: 6)) }
        try waitForHit(closeButtons(app).firstMatch)
        let close = closeButtons(app).firstMatch
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        var value = ""
        var stableSince = ProcessInfo.processInfo.systemUptime
        repeat {
            let next = close.value as? String ?? ""
            let now = ProcessInfo.processInfo.systemUptime
            if next != value {
                value = next
                stableSince = now
            } else if !value.isEmpty && now - stableSince >= 0.5 {
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        } while ProcessInfo.processInfo.systemUptime < deadline
        try need {
            XCTAssertTrue(!value.isEmpty && ProcessInfo.processInfo.systemUptime - stableSince >= 0.5,
                          "Rotation geometry did not settle")
        }
        let fields = value.split(separator: ",", omittingEmptySubsequences: false)
        let points = fields.compactMap { Double($0) }.filter(\.isFinite).map { CGFloat($0) }
        try need { XCTAssertEqual(fields.count, 20, value) }
        try need { XCTAssertEqual(points.count, fields.count, value) }
        func frame(_ index: Int) -> CGRect {
            CGRect(x: points[index], y: points[index + 1], width: points[index + 2], height: points[index + 3])
        }
        let canvas = frame(0), viewport = frame(4), row = frame(8), highlight = frame(12), card = frame(16)
        XCTAssertEqual(canvas.width > canvas.height, app.frame.width > app.frame.height)
        XCTAssertLessThanOrEqual(canvas.width, app.frame.width + 0.5)
        XCTAssertLessThanOrEqual(canvas.height, app.frame.height + 0.5)
        XCTAssertFalse(highlight.isEmpty)
        XCTAssertFalse(card.isEmpty)
        XCTAssertTrue(canvas.contains(highlight), "Highlight \(highlight) is outside \(canvas)")
        XCTAssertTrue(canvas.contains(card), "Card \(card) is outside \(canvas)")
        XCTAssertTrue(app.frame.contains(question.frame))
        XCTAssertEqual(question.value as? String, "示例书房", "Selected room survives the card overlay")
        XCTAssertTrue(viewport.contains(row), "Target row \(row) is outside \(viewport)")
        XCTAssertEqual(highlight.minX, row.minX, accuracy: 0.5)
        XCTAssertEqual(highlight.minY, row.minY, accuracy: 0.5)
        XCTAssertEqual(highlight.maxX, row.maxX, accuracy: 0.5)
        XCTAssertEqual(highlight.maxY, row.maxY, accuracy: 0.5)
        assertCardIsolation(app)
    }

    @MainActor func testOffscreenDeviceCardSurvivesRoundTripRotation() {
        scene {
            let app = try launch(mode: "review-rotation")
            try signIn(app)
            try need { XCTAssertGreaterThan(app.frame.height, app.frame.width) }
            let scroll = app.scrollViews.matching(identifier: "mijia-rotation-list").firstMatch
            let first = device("示例首行灯", in: app)
            let row = device("示例远端灯", in: app)
            try need { XCTAssertTrue(scroll.waitForExistence(timeout: 12)) }
            try waitForHit(first)
            try need {
                XCTAssertTrue(scroll.frame.contains(first.frame))
                XCTAssertTrue(!row.exists || !scroll.frame.intersects(row.frame), "Target starts in the first screen")
            }
            // The initial assertion requires at least one real swipe to reach this row.
            for _ in 0..<18 {
                try readyToAct(scroll, in: app)
                try need { scroll.swipeUp() }
                if row.exists && scroll.frame.contains(row.frame) { break }
            }
            try scrollUntilShown(row, in: scroll, app: app, swipes: 0)
            try touch("示例书房", in: app)
            XCTAssertTrue(app.buttons["示例书房"].isSelected)
            try scrollUntilShown(row, in: scroll, app: app, swipes: 8)
            try readyToAct(row, in: app)
            try need { row.tap() }
            let question = app.staticTexts["示例远端灯"].firstMatch
            try need { XCTAssertTrue(question.waitForExistence(timeout: 6)) }

            try turnLandscape(app)
            try assertRotationLayout(app, question: question)
            XCUIDevice.shared.orientation = .portrait
            let deadline = Date().addingTimeInterval(6)
            while app.frame.height <= app.frame.width && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            try need { XCTAssertGreaterThan(app.frame.height, app.frame.width) }
            try foreground(app)
            try assertRotationLayout(app, question: question)
        }
    }

    @MainActor func testDeviceConfirmation() {
        scene {
            let app = try launch(mode: "review-device")
            try signIn(app)
            let row = app.buttons["mijia-device"].firstMatch
            try need { XCTAssertTrue(row.waitForExistence(timeout: 12)) }
            XCTAssertFalse(row.label.contains("未核对"))
            try touch("mijia-device", in: app)
            let title = app.staticTexts["示例台灯"].firstMatch
            try need { XCTAssertTrue(title.waitForExistence(timeout: 6)) }
            XCTAssertFalse(app.buttons["是这台"].exists)
            XCTAssertFalse(app.buttons["不是"].exists)
            assertCardIsolation(app)
            trace("review-isolated")
            saveScreenshot("i1-review-card-portrait")
            try turnLandscape(app)
            saveScreenshot("i1-review-card-landscape")
            try waitForHit(app.buttons["mijia-switch-202"].firstMatch)
            assertCardIsolation(app)
            trace("controls-isolated")
            try touch("mijia-switch-202", in: app)
            try need { XCTAssertEqual(app.buttons["mijia-switch-202"].firstMatch.value as? String, "关闭") }
            try touch("关闭", in: app)
            try need { XCTAssertEqual(app.buttons["mijia-switch-202"].firstMatch.value as? String, "关闭") }
            try terminateSettled(app)
            app.launch()
            try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
            try need { XCTAssertTrue(row.waitForExistence(timeout: 12)) }
            XCTAssertFalse(row.label.contains("未核对"))
            try touch("mijia-device", in: app)
            try waitForHit(app.buttons["mijia-switch-202"].firstMatch)
            XCTAssertFalse(app.buttons["是这台"].exists)
        }
    }

    @MainActor func testApprovedGuideAndReadOnlyDevice() {
        scene {
            let app = try launch(mode:"card-179")
            try signIn(app)
            scene {
                let row = device("示例只读插座",in:app)
                try need { XCTAssertTrue(row.waitForExistence(timeout:12)) }
                XCTAssertFalse(app.buttons["mijia-switch-179"].exists)
                XCTAssertFalse(app.buttons["mijia-device"].exists)
                XCTAssertFalse(row.label.contains("未核对"))
                try readyToAct(row, in: app)
                try need { row.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap() }
                XCTAssertFalse(app.buttons["是这台"].exists)
                for edge in ["portrait","landscape"] {
                    if edge == "landscape" { try turnLandscape(app) }
                    try touch("更多",in:app)
                    var bottom: CGFloat = 0
                    for title in ["拍房间","刷新设备","使用说明","退出登录"] {
                        let button = app.buttons[title].firstMatch
                        try waitForHit(button)
                        XCTAssertTrue(button.isEnabled)
                        XCTAssertTrue(app.frame.contains(button.frame))
                        XCTAssertGreaterThanOrEqual(button.frame.minY,bottom)
                        bottom = button.frame.maxY
                    }
                    saveScreenshot("i1-card-menu-"+edge)
                    try touch("使用说明",in:app)
                    try need { XCTAssertTrue(app.staticTexts["设备"].waitForExistence(timeout:5)) }
                    XCTAssertTrue(app.staticTexts["点可控设备打开控制卡。开关暂无状态时，点按刷新，长按可选开启或关闭。只读设备的状态显示在列表里。"].exists)
                    XCTAssertTrue(app.staticTexts["方向已知时左关右开。拖动位置滑条，松手发送。移动中可点「暂停」。"].exists)
                    XCTAssertFalse(app.staticTexts["结果未知"].exists)
                    XCTAssertEqual(app.staticTexts.matching(identifier:"使用说明").count,1)
                    checkHiddenList(app, guide: true)
                    saveScreenshot("i1-card-guide-"+edge)
                    XCTAssertTrue(app.staticTexts["这里只能看温度和关闭。开启、调温请用米家。"].exists)
                    XCTAssertTrue(app.staticTexts["有些插座只能看。带 USB 的插座，有的插孔也只能看。开关 USB 前会再问一次。"].exists)
                    let end = app.staticTexts["网关和路由器本身只能看，要操作请用米家。"]
                    let scroll = app.scrollViews.containing(.staticText, identifier: "设备").firstMatch
                    try need { XCTAssertTrue(scroll.waitForExistence(timeout:5)) }
                    try scrollUntilShown(end, in: scroll, app: app, swipes: 5, bottom: 9.5)
                    XCTAssertTrue(app.frame.contains(end.frame))
                    saveScreenshot("i1-card-guide-end-"+edge)
                    try touch("mijia-guide-close",in:app)
                    try need { XCTAssertTrue(row.waitForExistence(timeout:5)) }
                    XCTAssertFalse(app.staticTexts["设备"].exists)
                }
            }
            for (mode,label) in [("empty","没有房子"),("review-retry","刷新设备"),("guide-offline","网络未连接"),("review-expired","登录过期")] {
                scene {
                    try terminateSettled(app)
                    XCUIDevice.shared.orientation = .portrait
                    app.launchEnvironment["SMARTHOME_I1_MODE"] = mode
                    app.launch()
                    try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
                    let marker = app.descendants(matching:.any).matching(NSPredicate(format:"label == %@",label)).firstMatch
                    try need { XCTAssertTrue(marker.waitForExistence(timeout:12),mode) }
                    try touch("更多",in:app)
                    try touch("使用说明",in:app)
                    try need { XCTAssertTrue(app.staticTexts["设备"].waitForExistence(timeout:6)) }
                    checkHiddenList(app, guide: true)
                    try touch("mijia-guide-close",in:app)
                    try need { XCTAssertTrue(marker.waitForExistence(timeout:6)) }
                }
            }
            scene {
                try need { XCTAssertTrue(app.staticTexts["登录过期"].exists) }
                app.terminate()
                XCUIDevice.shared.orientation = .portrait
                app.launchEnvironment["SMARTHOME_I1_MODE"] = "guide-narrow"
                app.launch()
                try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
                try reauthenticateFixture(app)
                for edge in ["portrait","landscape"] {
                    if edge == "landscape" { try turnLandscape(app) }
                    let last = device("示例只读插座22",in:app)
                    // A lazy group may not expose its last row until scrolled into view.
                    let plugs = app.scrollViews.containing(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "mijia-device", "示例只读插座")).firstMatch
                    try need { XCTAssertTrue(plugs.waitForExistence(timeout: 12)) }
                    var swipes = 0
                    while !last.exists && swipes < 10 {
                        try readyToAct(plugs, in: app)
                        try need { plugs.swipeUp() }
                        swipes += 1
                    }
                    try need { XCTAssertTrue(last.waitForExistence(timeout:12)) }
                    let scroll = app.scrollViews.containing(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "mijia-device", "示例只读插座22")).firstMatch
                    try scrollUntilShown(last, in: scroll, app: app, swipes: 10 - swipes)
                    _ = settledLandscape()
                    let frame = last.frame
                    for backdrop in [false,true] {
                        try touch("更多",in:app)
                        var bottom:CGFloat = 0
                        for title in ["拍房间","刷新设备","使用说明","退出登录"] {
                            let item = app.buttons[title].firstMatch
                            try waitForHit(item)
                            XCTAssertTrue(item.isEnabled)
                            XCTAssertTrue(app.frame.contains(item.frame))
                            XCTAssertGreaterThanOrEqual(item.frame.minY,bottom)
                            // The 44 pt frame can round to 43.99999999999997 in the AX snapshot.
                            XCTAssertGreaterThanOrEqual(item.frame.height, 44 - 0.001)
                            bottom = item.frame.maxY
                        }
                        if !backdrop { saveScreenshot("i1-card-small-menu-"+edge) }
                        try touch("使用说明",in:app)
                        try need { XCTAssertTrue(app.staticTexts["设备"].waitForExistence(timeout: 6)) }
                        checkHiddenList(app, guide: true)
                        let close = app.buttons["mijia-guide-close"]
                        try waitForHit(close)
                        let end = app.staticTexts["网关和路由器本身只能看，要操作请用米家。"]
                        let scroll = app.scrollViews.containing(.staticText, identifier: "设备").firstMatch
                        try scrollUntilShown(end, in: scroll, app: app, swipes: 6, bottom: 9.5)
                        XCTAssertTrue(close.isHittable)
                        XCTAssertLessThan(close.frame.maxY,end.frame.minY)
                        if backdrop {
                            let pad:CGFloat = edge == "portrait" ? 320 : 568
                            let tap = app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
                                .withOffset(CGVector(dx:8-pad/2,dy:0))
                            let point = CGPoint(x: app.frame.midX + 8 - pad/2, y: app.frame.midY)
                            try requireBackdrop(app, at: point, outside: [close, scroll], padding: 16)
                            try need { tap.tap() }
                        } else {
                            saveScreenshot("i1-card-small-guide-end-"+edge)
                            try touch("mijia-guide-close",in:app)
                        }
                        try need { XCTAssertTrue(last.waitForExistence(timeout:6)) }
                        XCTAssertEqual(last.frame.minY,frame.minY,accuracy:1)
                        XCTAssertFalse(app.staticTexts["设备"].exists)
                    }
                }
            }
        }
    }

    private static func listBCountEvent(_ value: String?, variant: String) throws -> String {
        let fields = try XCTUnwrap(value, "Missing List B counters").split(separator: "-", omittingEmptySubsequences: false)
        guard fields.count == 5, fields[0] == "list", fields[1] == "b",
              let requests = Int(fields[2]), requests >= 0,
              let listBSplitReads = Int(fields[3]), listBSplitReads >= 0,
              let listBWriteAttempts = Int(fields[4]), listBWriteAttempts >= 0 else {
            XCTFail("Invalid List B counters")
            throw Stop()
        }
        XCTAssertEqual(listBSplitReads, 0, "List B split reads")
        XCTAssertEqual(listBWriteAttempts, 0, "List B write attempts")
        return "owner-list-b-counts-\(variant)-\(requests)-\(listBSplitReads)-\(listBWriteAttempts)"
    }

    @MainActor func testListBRequestsNoSplitRows() {
        scene {
            let app = try launch(mode:"split-panel")
            try signIn(app)
            for name in ["panel","triple","double","neutral"] {
                scene {
                    if name != "panel" {
                        try terminateSettled(app)
                        app.launchEnvironment["SMARTHOME_I1_MODE"] = "split-" + name
                        app.launch()
                        try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
                    }
                    let normal = app.buttons["mijia-device"].firstMatch
                    let splitIssues = issueNumber
                    try need { XCTAssertTrue(normal.waitForExistence(timeout:12)) }
                    XCTAssertEqual(app.buttons.matching(identifier:"mijia-device").count,1)
                    XCTAssertTrue(normal.label.contains("示例主开关") && !normal.label.contains("未核对"))
                    XCTAssertEqual(normal.value as? String,"list-b-1-0-0")
                    saveScreenshot("i1-card-split-" + name + "-portrait")
                    for label in ["同型主机分路","未标主机分路","零值主机分路","网关直连分路"] {
                        let row = device(label,in:app)
                        XCTAssertFalse(row.exists)
                        XCTAssertTrue(normal.isHittable)
                    }
                    try touch("mijia-device",in:app)
                    try need { XCTAssertTrue(app.staticTexts["示例主开关"].firstMatch.waitForExistence(timeout:6)) }
                    let labels = name == "panel" || name == "triple" ? ["左键","中键","右键"] : ["左键","右键"]
                    let keys = app.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH %@", "mijia-panel-key-"))
                    XCTAssertEqual(keys.allElementsBoundByIndex.map(\.label), labels)
                    saveScreenshot("i1-owner-list-b-parent-" + name)
                    try touch("关闭",in:app)
                    try need { XCTAssertTrue(normal.waitForExistence(timeout:5)) }
                    let measuredCounts = normal.value as? String
                    XCTAssertEqual(measuredCounts,"list-b-1-0-0")
                    trace(try Self.listBCountEvent(measuredCounts, variant: name))
                    if issueNumber == splitIssues { trace("split-" + name + "-verified") }
                }
            }
        }
    }

    @MainActor func testUnknownSwitchTapReadsAndLongPressCanWrite() {
        scene {
            let app = try launch(mode:"owner-unknown-switch")
            try signIn(app)
            try touch("mijia-device",in:app)
            let toggle = app.buttons["mijia-switch-1314"].firstMatch
            try readyToAct(toggle,in:app)
            let initialReads = (toggle.value as? String)?.split(separator:"-").first.flatMap { Int($0) } ?? -1
            XCTAssertGreaterThanOrEqual(initialReads,0)
            try need { toggle.tap() }
            try need {
                XCTAssertTrue(app.staticTexts["没读到状态，长按可开启或关闭"].waitForExistence(timeout:4))
            }
            XCTAssertEqual(toggle.value as? String,"\(initialReads+1)-0")
            saveScreenshot("i1-owner-unknown-refresh")
            try need { toggle.press(forDuration:1.2) }
            let enable = app.buttons["开启"].firstMatch
            try need { XCTAssertTrue(enable.waitForExistence(timeout:4)) }
            XCTAssertTrue(app.buttons["关闭"].exists)
            XCTAssertEqual(toggle.value as? String,"\(initialReads+1)-0","opening the menu never starts a read or write")
            trace("owner-unknown-long-press-no-read")
            saveScreenshot("i1-owner-unknown-choice")
            try need { enable.tap() }
            let written = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value ENDSWITH %@", "-1"),object:toggle)
            XCTAssertEqual(XCTWaiter.wait(for:[written],timeout:5),.completed)
            XCTAssertEqual(toggle.value as? String,"\(initialReads+1)-1","choosing a menu action performs the single write without a second refresh")
        }
    }

    @MainActor func testOwnerUnknownSwitchSlideAwayAndBackgroundMenu() {
        scene {
            let app = try fixture(#function)
            app.launchEnvironment["SMARTHOME_I1_MODE"] = "owner-unknown-switch"
            app.launchEnvironment["SMARTHOME_I1_UNKNOWN_SCROLL"] = "1"
            app.launch()
            try signIn(app)
            let toggle = app.buttons["mijia-switch-1314"].firstMatch
            try readyToAct(toggle,in:app)
            let peerRows = app.descendants(matching: .any).matching(identifier: "mijia-device")
                .matching(NSPredicate(format: "label BEGINSWITH %@", "示例只读设备"))
            let anchor = try XCTUnwrap(peerRows.allElementsBoundByIndex.filter { $0.isHittable }
                .min { abs($0.frame.midY - app.frame.midY) < abs($1.frame.midY - app.frame.midY) })
            let startY = anchor.frame.minY
            let initial = try XCTUnwrap(toggle.value as? String)
            XCTAssertTrue(initial.hasPrefix("pid-") && initial.hasSuffix("-0"),"fixture has a process ID and starts with no write")
            let start = toggle.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
            let finish = start.withOffset(CGVector(dx:0,dy:-160))
            try need { start.press(forDuration:0.05,thenDragTo:finish) }
            XCTAssertTrue(anchor.exists && !anchor.frame.isEmpty)
            XCTAssertLessThan(anchor.frame.minY, startY - 12,"the same list row moved upward")
            XCTAssertFalse(app.buttons["开启"].exists)
            app.swipeDown()
            try readyToAct(toggle,in:app)
            XCTAssertEqual(toggle.value as? String,initial)
            trace("owner-unknown-slide-away")
            try need { toggle.press(forDuration:1.2) }
            try need { XCTAssertTrue(app.buttons["关闭"].waitForExistence(timeout:5)) }
            XCTAssertEqual(toggle.value as? String,initial)
            XCUIDevice.shared.press(.home)
            try need { XCTAssertTrue(app.wait(for:.runningBackground,timeout:6)) }
            app.activate()
            try readyToAct(toggle,in:app)
            XCTAssertFalse(app.buttons["开启"].exists)
            XCTAssertFalse(app.buttons["关闭"].exists)
            XCTAssertEqual(toggle.value as? String,initial,"foreground returned in the original process with no new transport")
            let late = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value != %@",initial),object:toggle)
            late.isInverted = true
            XCTAssertEqual(XCTWaiter.wait(for:[late],timeout:2.5),.completed,"no delayed read, write or relaunch")
            XCTAssertEqual(toggle.value as? String,initial)
            trace("owner-unknown-menu-return")
            saveScreenshot("i1-owner-unknown-menu-return")
        }
    }

    @MainActor func testListBParentKeysUseTheirOwnAddresses() {
        scene {
            let app = try launch(mode:"owner-list-b-keys")
            try signIn(app)
            try touch("mijia-device",in:app)
            let header = app.staticTexts["示例主开关"].firstMatch
            let scope = try XCTUnwrap(app.launchEnvironment["SMARTHOME_I1_CASE_SCOPE"]).lowercased()
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            let entered = expectation(description:"Left key write reached transport")
            let observer = Unmanaged.passUnretained(entered).toOpaque()
            let enteredName = CFNotificationName(rawValue: ("i1.fixture.list-b-left-entered." + scope) as CFString)
            let releaseName = CFNotificationName(rawValue: ("i1.fixture.list-b-left-release." + scope) as CFString)
            CFNotificationCenterAddObserver(center,observer,{ _, token, _, _, _ in
                guard let token else { return }
                Unmanaged<XCTestExpectation>.fromOpaque(token).takeUnretainedValue().fulfill()
            },enteredName.rawValue,nil,.deliverImmediately)
            defer {
                CFNotificationCenterRemoveObserver(center,observer,enteredName,nil)
                CFNotificationCenterPostNotification(center,releaseName,nil,nil,true)
            }
            let positions = [(394,"左键",10),(397,"中键",11),(400,"右键",12)]
            var expected: [String] = []
            for (line,label,service) in positions {
                if line == 397 { try turnLandscape(app) }
                let key = app.buttons["mijia-switch-\(line)"].firstMatch
                try waitForHit(key)
                try readyToAct(key,in:app)
                XCTAssertEqual(key.label,label + "开关")
                let known = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value CONTAINS %@","开启"),object:key)
                try need { XCTAssertEqual(XCTWaiter.wait(for:[known],timeout:5),.completed) }
                expected.append("\(service)-1-0")
                try need { key.tap() }
                if line == 394 {
                    try need { XCTAssertEqual(XCTWaiter.wait(for:[entered],timeout:5),.completed) }
                    let leftWait = app.descendants(matching:.any)["mijia-key-wait-394"].firstMatch
                    try need { XCTAssertTrue(leftWait.waitForExistence(timeout:5)) }
                    XCTAssertFalse(app.descendants(matching:.any)["mijia-key-wait-397"].exists)
                    XCTAssertFalse(app.descendants(matching:.any)["mijia-key-wait-400"].exists)
                    trace("owner-list-b-local-key-wait")
                    saveScreenshot("i1-owner-list-b-local-key-wait")
                    CFNotificationCenterPostNotification(center,releaseName,nil,nil,true)
                }
                let receipt = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",expected.joined(separator:",")),object:header)
                try need { XCTAssertEqual(XCTWaiter.wait(for:[receipt],timeout:5),.completed) }
                if line == 394 { saveScreenshot("i1-owner-list-b-keys-portrait") }
            }
            trace("owner-list-b-parent-addresses")
            saveScreenshot("i1-owner-list-b-keys-landscape")
        }
    }

    private final class CurtainSignals {
        private let stages = ["editing-admitted","editing-blocked","preview-first","editing-ended","commit","consume","ax","cancel"]
        private let lock = NSLock()
        private var seen = Set<String>()

        init(scope: String, orientation: String, attempt: Int) {
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            for stage in stages {
                let name = "i1.fixture.curtain-drag.\(scope).\(orientation).\(attempt).\(stage)"
                CFNotificationCenterAddObserver(center,Unmanaged.passUnretained(self).toOpaque(),
                    { _, token, notification, _, _ in
                        guard let token, let notification else { return }
                        let observer = Unmanaged<CurtainSignals>.fromOpaque(token).takeUnretainedValue()
                        let name = notification.rawValue as String
                        if let stage = name.split(separator:".").last { observer.record(String(stage)) }
                    }, name as CFString,nil,.deliverImmediately)
            }
        }

        deinit {
            CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                Unmanaged.passUnretained(self).toOpaque(),nil,nil)
        }

        private func record(_ stage: String) {
            lock.lock()
            defer { lock.unlock() }
            seen.insert(stage)
        }

        var summary: String {
            lock.lock()
            defer { lock.unlock() }
            return stages.filter { seen.contains($0) }.joined(separator:",")
        }
    }

    private struct CurtainGeometry {
        let window: CGRect
        let slider: CGRect
        let left: CGPoint
        let right: CGPoint
        let leftCoordinate: XCUICoordinate

        func agrees(with other: Self) -> Bool {
            func near(_ a: CGPoint, _ b: CGPoint) -> Bool {
                abs(a.x - b.x) <= 0.5 && abs(a.y - b.y) <= 0.5
            }
            func nearRect(_ a: CGRect, _ b: CGRect) -> Bool {
                near(a.origin, b.origin) &&
                    near(CGPoint(x:a.maxX,y:a.maxY), CGPoint(x:b.maxX,y:b.maxY))
            }
            return nearRect(window,other.window) && nearRect(slider,other.slider) &&
                near(left,other.left) && near(right,other.right)
        }
    }

    private struct CurtainSampleProblem {
        let reason: String
        var query: String = "none"
        var axis: String = "none"
        var deltaMilli: Int? = nil
        var width: Int? = nil
        var height: Int? = nil
        var intersects: Bool? = nil
    }

    @MainActor private func curtainSample(state: String, problem: CurtainSampleProblem) {
        guard caseName == "testOwnerCurtainDragAcrossOrientations", (1...2).contains(curtainPhaseAttempt) else { return }
        var row: [String:Any] = ["state":state, "reason":problem.reason, "query":problem.query,
                                 "axis":problem.axis, "attempt":curtainPhaseAttempt,
                                 "orientation":curtainPhaseOrientation]
        if let value = problem.deltaMilli { row["deltaMilli"] = value }
        if let value = problem.width { row["width"] = value }
        if let value = problem.height { row["height"] = value }
        if let value = problem.intersects { row["intersects"] = value }
        if let data = try? JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]) {
            print("I1_CURTAIN_SAMPLE " + String(decoding:data,as:UTF8.self))
        }
    }

    @MainActor private func curtainRead<T>(_ query: String, _ body: () -> T) throws -> T {
        curtainSampleQuery = query
        curtainQueryIssueReported = false
        let before = issueNumber
        let result = body()
        curtainSampleQuery = ""
        if issueNumber != before { throw Stop() }
        return result
    }

    @MainActor private func curtainReject(_ problem: CurtainSampleProblem) -> CurtainGeometry? {
        curtainLastSample = problem
        return nil
    }

    @MainActor private func curtainPlanPoint(_ query: String, _ body: () -> CGPoint) throws -> CGPoint {
        let point = try curtainRead(query,body)
        let values = [point.x,point.y]
        guard values.allSatisfy({ $0.isFinite && abs($0) < 10_000 && abs(($0 * 1_000).rounded()) < 10_000_000 }) else {
            curtainSample(state:"rejected",problem:CurtainSampleProblem(reason:"point-invalid",query:query))
            try need { XCTFail("Curtain plan point is invalid") }
            throw Stop()
        }
        return point
    }

    @MainActor private func curtainPhase(_ phase: String, state: String = "begin", frame: CGRect? = nil) {
        guard caseName == "testOwnerCurtainDragAcrossOrientations", (1...2).contains(curtainPhaseAttempt) else { return }
        if state == "begin" { curtainPhaseName = phase }
        var row: [String:Any] = ["phase":phase, "state":state, "attempt":curtainPhaseAttempt,
                                 "orientation":curtainPhaseOrientation]
        if let frame, frame.width.isFinite, frame.height.isFinite,
           frame.width >= 0, frame.height >= 0, frame.width < 10_000, frame.height < 10_000 {
            row["width"] = Int(frame.width.rounded())
            row["height"] = Int(frame.height.rounded())
            row["observed"] = frame.width > frame.height ? "landscape" : frame.height > frame.width ? "portrait" : "square"
            row["basis"] = "app-frame"
        }
        if let data = try? JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]) {
            print("I1_CURTAIN_PHASE " + String(decoding:data,as:UTF8.self))
        }
    }

    @MainActor private func curtainSnapshot(_ slider: XCUIElement, app: XCUIApplication, window: CGRect, landscape: Bool) throws -> CurtainGeometry? {
        let bounds = [window.minX,window.minY,window.maxX,window.maxY,window.width,window.height]
        guard bounds.allSatisfy({ $0.isFinite && abs($0) < 10_000 }), window.width >= 0, window.height >= 0 else {
            return curtainReject(CurtainSampleProblem(reason:"window-invalid"))
        }
        guard window.width > 0, window.height > 0 else { return curtainReject(CurtainSampleProblem(reason:"window-empty")) }
        guard landscape ? window.width > window.height : window.height > window.width else {
            return curtainReject(CurtainSampleProblem(reason:"orientation"))
        }
        guard try curtainRead("app-state", { app.state }) == .runningForeground else { return curtainReject(CurtainSampleProblem(reason:"foreground")) }
        guard try curtainRead("slider-exists", { slider.exists }) else { return curtainReject(CurtainSampleProblem(reason:"slider-missing")) }
        guard try curtainRead("slider-enabled", { slider.isEnabled }) else { return curtainReject(CurtainSampleProblem(reason:"slider-disabled")) }
        let frame = try curtainRead("slider-frame") { slider.frame }
        let frameValues = [frame.minX,frame.minY,frame.maxX,frame.maxY,frame.width,frame.height]
        guard frameValues.allSatisfy({ $0.isFinite && abs($0) < 10_000 }), frame.width >= 0, frame.height >= 0 else {
            return curtainReject(CurtainSampleProblem(reason:"frame-invalid"))
        }
        let width = Int(frame.width), height = Int(frame.height)
        guard frame.width > 16, frame.height > 0 else { return curtainReject(CurtainSampleProblem(reason:"frame-small",width:width,height:height)) }
        let visible = window.intersection(frame)
        let intersects = !visible.isNull && visible.width > 0 && visible.height > 0
        guard intersects else { return curtainReject(CurtainSampleProblem(reason:"viewport",width:width,height:height,intersects:false)) }
        guard try curtainRead("slider-hittable", { slider.isHittable }) else { return curtainReject(CurtainSampleProblem(reason:"slider-not-hittable",width:width,height:height,intersects:true)) }
        func valid(_ point: CGPoint) -> Bool { point.x.isFinite && point.y.isFinite && abs(point.x) < 10_000 && abs(point.y) < 10_000 }
        let origin = try curtainRead("app-origin") { app.coordinate(withNormalizedOffset:.zero).screenPoint }
        guard valid(origin) else { return curtainReject(CurtainSampleProblem(reason:"point-invalid",query:"app-origin")) }
        let appRight = try curtainRead("app-right") { app.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0)).screenPoint }
        guard valid(appRight) else { return curtainReject(CurtainSampleProblem(reason:"point-invalid",query:"app-right")) }
        let appBottom = try curtainRead("app-bottom") { app.coordinate(withNormalizedOffset:CGVector(dx:0,dy:1)).screenPoint }
        guard valid(appBottom) else { return curtainReject(CurtainSampleProblem(reason:"point-invalid",query:"app-bottom")) }
        let leftCoordinate = try curtainRead("slider-left") { slider.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0.5)) }
        let left = try curtainRead("slider-left") { leftCoordinate.screenPoint }
        guard valid(left) else { return curtainReject(CurtainSampleProblem(reason:"point-invalid",query:"slider-left")) }
        let right = try curtainRead("slider-right") { slider.coordinate(withNormalizedOffset:CGVector(dx:1,dy:0.5)).screenPoint }
        guard valid(right) else { return curtainReject(CurtainSampleProblem(reason:"point-invalid",query:"slider-right")) }
        let top = try curtainRead("slider-top") { slider.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0)).screenPoint }
        guard valid(top) else { return curtainReject(CurtainSampleProblem(reason:"point-invalid",query:"slider-top")) }
        let bottom = try curtainRead("slider-bottom") { slider.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:1)).screenPoint }
        guard valid(bottom) else { return curtainReject(CurtainSampleProblem(reason:"point-invalid",query:"slider-bottom")) }
        let dx = origin.x - window.minX, dy = origin.y - window.minY
        let screenWindow = window.offsetBy(dx:dx,dy:dy), screenSlider = frame.offsetBy(dx:dx,dy:dy)
        let screenBounds = [screenWindow.minX,screenWindow.minY,screenWindow.maxX,screenWindow.maxY,
                            screenSlider.minX,screenSlider.minY,screenSlider.maxX,screenSlider.maxY]
        guard screenBounds.allSatisfy({ $0.isFinite && abs($0) < 10_000 }) else { return curtainReject(CurtainSampleProblem(reason:"screen-bounds")) }
        let axes: [(String,CGFloat,CGFloat)] = [("app-right-x",appRight.x,screenWindow.maxX),("app-right-y",appRight.y,screenWindow.minY),
            ("app-bottom-x",appBottom.x,screenWindow.minX),("app-bottom-y",appBottom.y,screenWindow.maxY),
            ("slider-left-x",left.x,screenSlider.minX),("slider-left-y",left.y,screenSlider.midY),
            ("slider-right-x",right.x,screenSlider.maxX),("slider-right-y",right.y,screenSlider.midY),
            ("slider-top-x",top.x,screenSlider.midX),("slider-top-y",top.y,screenSlider.minY),
            ("slider-bottom-x",bottom.x,screenSlider.midX),("slider-bottom-y",bottom.y,screenSlider.maxY)]
        for (axis,actual,expected) in axes {
            let delta = abs(actual-expected)
            if delta > 0.5 {
                return curtainReject(CurtainSampleProblem(reason:"axis",axis:axis,deltaMilli:min(9_999_999,Int(ceil(delta * 1_000))),width:width,height:height,intersects:true))
            }
        }
        return CurtainGeometry(window:screenWindow,slider:screenSlider,left:left,right:right,leftCoordinate:leftCoordinate)
    }

    @MainActor private func curtainTurnLandscape(_ app: XCUIApplication) throws {
        curtainPhase("rotation-before")
        try foreground(app)
        curtainPhase("rotation-orientation")
        XCUIDevice.shared.orientation = .landscapeLeft
        let deadline = Date().addingTimeInterval(6)
        var frame = try curtainRead("app-frame") { app.frame }
        try need { XCTAssertTrue([frame.minX,frame.minY,frame.width,frame.height].allSatisfy({ $0.isFinite && abs($0) < 10_000 }) && frame.width >= 0 && frame.height >= 0) }
        while frame.width <= frame.height && Date() < deadline {
            RunLoop.current.run(until:Date().addingTimeInterval(0.1))
            frame = try curtainRead("app-frame") { app.frame }
            try need { XCTAssertTrue([frame.minX,frame.minY,frame.width,frame.height].allSatisfy({ $0.isFinite && abs($0) < 10_000 }) && frame.width >= 0 && frame.height >= 0) }
        }
        curtainPhase("rotation-orientation",state:"observed",frame:frame)
        try need { XCTAssertGreaterThan(frame.width,frame.height) }
        curtainPhase("rotation-after")
        try foreground(app)
    }

    @MainActor private func curtainGeometry(_ slider: XCUIElement, app: XCUIApplication,
                                             landscape: Bool) throws -> CurtainGeometry {
        let end = ProcessInfo.processInfo.systemUptime + 6
        var previous: CurtainGeometry?
        var lastRejected: CurtainSampleProblem?
        var reportedOrientation = false
        var awaitingStable = false
        while ProcessInfo.processInfo.systemUptime < end {
            let window = try curtainRead("app-frame") { app.frame }
            if !reportedOrientation {
                curtainPhase(curtainPhaseName == "return" ? "return" : "geometry",state:"observed",frame:window)
                reportedOrientation = true
            }
            let sample = try curtainSnapshot(slider,app:app,window:window,landscape:landscape)
            if ProcessInfo.processInfo.systemUptime >= end {
                lastRejected = sample == nil ? curtainLastSample : CurtainSampleProblem(reason:"deadline-overrun")
                awaitingStable = false
                break
            }
            if let sample {
                if let previous, sample.agrees(with:previous) {
                    if let lastRejected { curtainSample(state:"recovered",problem:lastRejected) }
                    if ProcessInfo.processInfo.systemUptime >= end {
                        lastRejected = CurtainSampleProblem(reason:"deadline-overrun")
                        awaitingStable = false
                        break
                    }
                    curtainPhase(curtainPhaseName == "return" ? "return" : "geometry",state:"observed",frame:window)
                    if ProcessInfo.processInfo.systemUptime >= end {
                        lastRejected = CurtainSampleProblem(reason:"deadline-overrun")
                        awaitingStable = false
                        break
                    }
                    return sample
                }
                if previous != nil { lastRejected = CurtainSampleProblem(reason:"unstable") }
                previous = sample
                awaitingStable = true
            } else {
                previous = nil
                lastRejected = curtainLastSample
                awaitingStable = false
            }
            let remaining = end - ProcessInfo.processInfo.systemUptime
            if remaining <= 0 { break }
            RunLoop.current.run(until:Date().addingTimeInterval(min(0.05,remaining)))
        }
        curtainSample(state:"deadline",problem:awaitingStable ? CurtainSampleProblem(reason:"unstable") : (lastRejected ?? CurtainSampleProblem(reason:"unstable")))
        try need { XCTFail("Curtain slider frame and screen anchors did not settle in the requested orientation") }
        throw Stop()
    }

    @MainActor private func curtainAX(_ slider: XCUIElement) -> String {
        guard slider.exists, let fields = (slider.value as? String)?.split(separator:":"), fields.count == 2,
              let count = Int(fields[0]), count >= 0,
              let thumb = Int(fields[1]), (0...100).contains(thumb) else { return "unavailable" }
        return "\(count)-\(thumb)"
    }

    @MainActor private var curtainDiagnosticSequence = 0

    @MainActor private func curtainEvent(_ event: String, app: XCUIApplication, orientation: String,
                                          attempt: Int, fields: [String:Int] = [:], basis: String? = nil) {
        let env = app.launchEnvironment
        guard env["SMARTHOME_I1_FIXTURE"] == "1", env["SMARTHOME_I1_CURTAIN_DRAG_TRACE"] == "1",
              env["SMARTHOME_I1_MODE"] == "card-945", caseName == "testOwnerCurtainDragAcrossOrientations",
              env["SMARTHOME_I1_CASE_SCOPE"] == caseScope else { return }
        curtainDiagnosticSequence += 1
        var row: [String:Any] = ["v":1, "source":"runner", "caseName":caseName, "scope":caseScope,
            "orientation":orientation, "attempt":attempt, "sequence":curtainDiagnosticSequence,
            "uptimeMs":Int(ProcessInfo.processInfo.systemUptime * 1_000), "event":event]
        for (key, value) in fields { row[key] = value }
        if let basis { row["basis"] = basis }
        if let data = try? JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]) {
            print("I1_CURTAIN_DIAG " + String(decoding:data,as:UTF8.self))
        }
    }

    @MainActor private func curtainAXFields(_ slider: XCUIElement, wait: Int) -> [String:Int] {
        var fields = ["wait":wait]
        let value = curtainAX(slider).split(separator:"-")
        if value.count == 2, let count = Int(value[0]), let thumb = Int(value[1]) {
            fields["axCount"] = count
            fields["axThumb"] = thumb
        }
        return fields
    }

    @MainActor func testOwnerCurtainDragAcrossOrientations() {
        scene {
            let app = try fixture(#function)
            app.launchEnvironment["SMARTHOME_I1_MODE"] = "card-945"
            app.launchEnvironment["SMARTHOME_I1_CURTAIN_DRAG_TRACE"] = "1"
            app.launchEnvironment["SMARTHOME_I1_CURTAIN_DRAG_RELAY"] = "1"
            app.launch()
            try need { XCTAssertTrue(app.wait(for:.runningForeground,timeout:15)) }
            try signIn(app)
            try touch("mijia-device",in:app)
            var sent = 0
            curtainFirstFailure = false
            for (index, edge) in ["portrait","landscape"].enumerated() {
                let attempt = index + 1
                curtainPhaseAttempt = attempt
                curtainPhaseOrientation = edge
                var result = -1
                let slider = app.sliders["示例窗帘位置"].firstMatch
                curtainEvent("runner-begin",app:app,orientation:edge,attempt:attempt)
                defer {
                    if result == -1 && !curtainFirstFailure && !curtainPhaseName.isEmpty {
                        curtainFirstFailure = true
                        curtainPhase(curtainPhaseName,state:"failed")
                    }
                    curtainEvent("runner-final",app:app,orientation:edge,attempt:attempt,
                                 fields:curtainAXFields(slider,wait:result))
                }
                if edge == "landscape" { try curtainTurnLandscape(app) }
                curtainPhase("geometry")
                let geometry = try curtainGeometry(slider,app:app,landscape:edge == "landscape")
                curtainPhase("ready")
                try readyToAct(slider,in:app)
                curtainPhase("labels")
                XCTAssertFalse(app.staticTexts["关"].exists)
                XCTAssertFalse(app.staticTexts["开"].exists)
                XCTAssertFalse(app.staticTexts["全开"].exists)
                curtainPhase("capture")
                saveScreenshot("i1-owner-curtain-"+edge+"-before")
                curtainPhase("ax")
                let state = try XCTUnwrap((slider.value as? String)?.split(separator:":"))
                try need { XCTAssertEqual(state.count,2) }
                try need { XCTAssertEqual(String(state[0]),String(sent)) }
                let thumb = try XCTUnwrap(Int(state[1]))
                try need { XCTAssertTrue((0...100).contains(thumb)) }
                curtainPhase("plan")
                // Rotation and readback can move the thumb before the second gesture.
                let currentWindow = try curtainRead("app-frame") { app.frame }
                guard let currentGeometry = try curtainSnapshot(slider,app:app,window:currentWindow,landscape:edge == "landscape") else {
                    curtainSample(state:"rejected",problem:curtainLastSample)
                    try need { XCTFail("Curtain geometry is invalid") }
                    throw Stop()
                }
                try need { XCTAssertTrue(geometry.agrees(with:currentGeometry), "Curtain geometry moved before the drag") }
                let width = currentGeometry.slider.width
                let destination = thumb >= 50 ? 25.0 : 70.0
                let startOffset = 8 + (width - 16) * CGFloat(thumb) / 100
                let endOffset = 8 + (width - 16) * CGFloat(destination) / 100
                let origin = currentGeometry.leftCoordinate.withOffset(CGVector(dx:startOffset,dy:0))
                let end = currentGeometry.leftCoordinate.withOffset(CGVector(dx:endOffset,dy:0))
                let startPoint = try curtainPlanPoint("plan-start") { origin.screenPoint }
                let endPoint = try curtainPlanPoint("plan-end") { end.screenPoint }
                let axBefore = curtainAX(slider)
                let traceText = """
                orientation=\(edge)
                window=\(currentGeometry.window) slider=\(currentGeometry.slider)
                left=\(currentGeometry.left) right=\(currentGeometry.right)
                start=\(startPoint) end=\(endPoint) axBefore=\(axBefore)
                """
                trace("curtain-drag-\(edge)-ax-before-\(axBefore)")
                let signals = app.launchEnvironment["SMARTHOME_I1_FIXTURE"] == "1" &&
                    app.launchEnvironment["SMARTHOME_I1_CURTAIN_DRAG_TRACE"] == "1" &&
                    app.launchEnvironment["SMARTHOME_I1_CURTAIN_DRAG_RELAY"] == "1" &&
                    app.launchEnvironment["SMARTHOME_I1_MODE"] == "card-945" &&
                    app.launchEnvironment["SMARTHOME_I1_CASE_SCOPE"] == caseScope &&
                    caseName == "testOwnerCurtainDragAcrossOrientations"
                    ? CurtainSignals(scope:caseScope,orientation:edge,attempt:attempt) : nil
                defer {
                    let evidence = traceText + "\nattempt=\(attempt) result=\(result) axFinal=\(curtainAX(slider)) stages=\(signals?.summary ?? "")"
                    print("I1_CURTAIN_TOUCH " + evidence.replacingOccurrences(of:"\n",with:" "))
                    let attachment = XCTAttachment(string:evidence)
                    attachment.name = "i1-owner-curtain-\(edge)-touch"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
                let recheckWindow = try curtainRead("app-frame") { app.frame }
                guard let recheck = try curtainSnapshot(slider,app:app,window:recheckWindow,landscape:edge == "landscape") else {
                    curtainSample(state:"rejected",problem:curtainLastSample)
                    try need { XCTFail("Curtain geometry is invalid during dispatch check") }
                    throw Stop()
                }
                curtainPhase("ax")
                let dispatchAX = curtainAX(slider)
                try need { XCTAssertEqual(dispatchAX,"\(sent)-\(thumb)", "Curtain AX changed before dispatch") }
                curtainPhase("plan")
                let dispatchStart = try curtainPlanPoint("dispatch-start") { origin.screenPoint }
                let dispatchEnd = try curtainPlanPoint("dispatch-end") { end.screenPoint }
                func near(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x-b.x) <= 0.5 && abs(a.y-b.y) <= 0.5 }
                try need {
                    XCTAssertTrue(currentGeometry.agrees(with:recheck), "Curtain geometry moved before dispatch")
                    XCTAssertTrue(near(startPoint,CGPoint(x:currentGeometry.left.x+startOffset,y:currentGeometry.left.y)) &&
                                  near(endPoint,CGPoint(x:currentGeometry.left.x+endOffset,y:currentGeometry.left.y)) &&
                                  near(dispatchStart,startPoint) && near(dispatchEnd,endPoint), "Curtain dispatch coordinates moved")
                    XCTAssertTrue(recheck.window.contains(dispatchStart) && recheck.window.contains(dispatchEnd) &&
                        recheck.slider.contains(dispatchStart) && recheck.slider.contains(dispatchEnd),
                        "Curtain drag endpoints must lie inside the native slider and window")
                }
                let points = [dispatchStart.x,dispatchStart.y,dispatchEnd.x,dispatchEnd.y]
                try need { XCTAssertTrue(points.allSatisfy({ $0.isFinite && abs($0) < 10_000 && abs(($0 * 1_000).rounded()) < 10_000_000 })) }
                let scaled = points.map { Int(($0 * 1_000).rounded()) }
                curtainEvent("runner-plan",app:app,orientation:edge,attempt:attempt,
                    fields:["startX":scaled[0],"startY":scaled[1],"endX":scaled[2],"endY":scaled[3],
                            "axCount":sent,"axThumb":thumb],basis:"xctest-screen")
                curtainPhase("dispatch")
                try need { origin.press(forDuration:0.1,thenDragTo:end) }
                sent += 1
                curtainPhase("wait")
                let written = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value BEGINSWITH %@", "\(sent):"),object:slider)
                let waitResult = XCTWaiter.wait(for:[written],timeout:5)
                result = Int(waitResult.rawValue)
                curtainEvent("runner-wait",app:app,orientation:edge,attempt:attempt,
                             fields:curtainAXFields(slider,wait:result))
                trace("curtain-drag-\(edge)-ax-after-\(curtainAX(slider))-wait-\(waitResult.rawValue)")
                XCTAssertEqual(waitResult,.completed)
                curtainPhase("capture")
                saveScreenshot("i1-owner-curtain-"+edge+"-after")
            }
            curtainPhaseOrientation = "portrait"
            curtainPhase("return")
            XCUIDevice.shared.orientation = .portrait
            let returned = app.sliders["示例窗帘位置"].firstMatch
            _ = try curtainGeometry(returned, app:app, landscape:false)
            XCTAssertTrue((returned.value as? String)?.hasPrefix("2:") == true,
                          "Returning to portrait must not send another target")
            curtainEvent("runner-return",app:app,orientation:"portrait",attempt:0,
                         fields:curtainAXFields(returned,wait:-1))
            trace("curtain-drag-return-ax-\(curtainAX(returned))")
        }
    }

    @MainActor func testOwnerCurtainKnownEndpointsKeepRawPercentages() {
        scene {
            let app = try fixture(#function)
            app.launchEnvironment["SMARTHOME_I1_MODE"] = "card-945"
            for endpoint in [0, 100] {
                if endpoint == 100 {
                    try terminateSettled(app)
                    XCUIDevice.shared.orientation = .portrait
                }
                app.launchEnvironment["SMARTHOME_I1_CURTAIN_ENDPOINT"] = String(endpoint)
                app.launch()
                if endpoint == 0 { try signIn(app) }
                try touch("mijia-device",in:app)
                for orientation in ["portrait","landscape"] {
                    if orientation == "landscape" { try turnLandscape(app) }
                    let slider = app.sliders["示例窗帘位置"].firstMatch
                    try readyToAct(slider,in:app)
                    XCTAssertEqual(slider.value as? String,"当前 73%，目标 73%，\(endpoint)% 为全开")
                    saveScreenshot("i1-owner-curtain-known-\(endpoint)-\(orientation)")
                }
            }
        }
    }

    @MainActor func testOwnerColdSnapshotStaysReadOnly() {
        scene {
            let app = try launch(mode:"card-1314")
            try signIn(app)
            try need { XCTAssertTrue(app.buttons["mijia-device"].firstMatch.waitForExistence(timeout:8)) }
            try terminateSettled(app)
            app.launchEnvironment["SMARTHOME_I1_PAUSE_COLD_INVENTORY"] = "1"
            app.launch()
            let cached = device("示例灯",in:app)
            try need { XCTAssertTrue(cached.waitForExistence(timeout:10)) }
            XCTAssertFalse(app.buttons["mijia-device"].exists)
            let lockedSwitch = app.buttons["mijia-switch-1314"].firstMatch
            try need { XCTAssertTrue(lockedSwitch.waitForExistence(timeout:5)) }
            XCTAssertFalse(lockedSwitch.isEnabled)
            XCTAssertEqual(lockedSwitch.value as? String,"cold-0")
            try need { lockedSwitch.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap() }
            saveScreenshot("i1-owner-cold-failure-readonly")
            trace("owner-cold-readonly-visible")
            try readyToAct(cached,in:app)
            try need { cached.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap() }
            XCTAssertFalse(app.buttons["mijia-device"].exists)
            XCTAssertFalse(lockedSwitch.isEnabled)
            XCTAssertEqual(lockedSwitch.value as? String,"cold-0")
            try touch("更多",in:app)
            try touch("刷新设备",in:app)
            try touch("mijia-device",in:app)
            let header = app.staticTexts["示例灯"].firstMatch
            try need { XCTAssertTrue(header.waitForExistence(timeout:5)) }
            XCTAssertEqual(header.value as? String,"cold-0")
            saveScreenshot("i1-owner-cold-failure-ready")
            trace("owner-cold-ready")
            let toggle = app.buttons["mijia-switch-1314"].firstMatch
            try readyToAct(toggle,in:app)
            try need { toggle.tap() }
            let sent = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "cold-1"),object:header)
            XCTAssertEqual(XCTWaiter.wait(for:[sent],timeout:5),.completed)
        }
    }

    @MainActor func testOwnerColdRestartWithOutstandingPropertyRequiresScan() {
        scene {
            let app = try fixture(#function)
            app.launchEnvironment["SMARTHOME_I1_MODE"] = "card-1314"
            app.launchEnvironment["SMARTHOME_I1_HOLD_RESTART_PROPERTY"] = "1"
            app.launch()
            try signIn(app)
            let lamp = app.buttons["mijia-device"].firstMatch
            try need { XCTAssertTrue(lamp.waitForExistence(timeout:8)) }
            try restartSignal(app, name:"restart-property-entered", timeout:12) {
                try touch("mijia-device", in:app)
            }
            app.terminate()
            try need { XCTAssertEqual(app.state,.notRunning) }
            app.launch()
            let expired = app.staticTexts["登录过期"]
            try need { XCTAssertTrue(expired.waitForExistence(timeout:8)) }
            XCTAssertEqual(expired.value as? String,"restart-0-0")
            XCTAssertTrue(app.buttons["登录"].exists)
            XCTAssertFalse(app.staticTexts["示例屋"].exists)
            XCTAssertFalse(app.buttons["示例客厅"].exists)
            XCTAssertFalse(device("示例灯",in:app).exists)
            XCTAssertFalse(app.buttons["mijia-device"].exists)
            trace("owner-restart-property-fenced")
            saveScreenshot("i1-owner-cold-outstanding-expired")
        }
    }

    @MainActor func testOwnerColdSnapshotStaysReadOnlyWhileRequestIsHeld() {
        scene {
            let app = try launch(mode:"card-1314")
            let scope = try XCTUnwrap(app.launchEnvironment["SMARTHOME_I1_CASE_SCOPE"]).lowercased()
            let entered = expectation(description:"Cold inventory has entered the synthetic transport")
            let saved = XCTestExpectation(description:"A snapshot containing the lamp brightness was saved")
            // persistSnapshot may emit multiple changed snapshots; this is the pre-restart anchor only.
            saved.assertForOverFulfill = false
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            let savedObserver = Unmanaged.passUnretained(saved).toOpaque()
            let observer = Unmanaged.passUnretained(entered).toOpaque()
            let savedName = "i1.fixture.cold-saved." + scope
            let enteredName = "i1.fixture.cold-entered." + scope
            let releaseName = "i1.fixture.cold-release." + scope
            CFNotificationCenterAddObserver(center,savedObserver,{ _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<XCTestExpectation>.fromOpaque(observer).takeUnretainedValue().fulfill()
            },savedName as CFString,nil,.deliverImmediately)
            CFNotificationCenterAddObserver(center,observer,{ _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<XCTestExpectation>.fromOpaque(observer).takeUnretainedValue().fulfill()
            },enteredName as CFString,nil,.deliverImmediately)
            defer {
                CFNotificationCenterRemoveObserver(center,savedObserver,CFNotificationName(rawValue:savedName as CFString),nil)
                CFNotificationCenterRemoveObserver(center,observer,CFNotificationName(rawValue:enteredName as CFString),nil)
                CFNotificationCenterPostNotification(center,CFNotificationName(rawValue:releaseName as CFString),nil,nil,true)
            }
            try signIn(app)
            try need { XCTAssertEqual(XCTWaiter.wait(for:[saved],timeout:12),.completed) }
            try terminateSettled(app)
            app.launchEnvironment["SMARTHOME_I1_HOLD_COLD_INVENTORY"] = "1"
            app.launch()
            try need { XCTAssertEqual(XCTWaiter.wait(for:[entered],timeout:12),.completed) }
            let cached = device("示例灯",in:app)
            try need { XCTAssertTrue(cached.waitForExistence(timeout:6)) }
            XCTAssertTrue(cached.label.contains("70"),"pre-restart brightness is visible while the request is held")
            XCTAssertFalse(app.buttons["mijia-device"].exists)
            let lockedSwitch = app.buttons["mijia-switch-1314"].firstMatch
            try need { XCTAssertTrue(lockedSwitch.waitForExistence(timeout:5)) }
            XCTAssertFalse(lockedSwitch.isEnabled)
            XCTAssertEqual(lockedSwitch.value as? String,"cold-0")
            try need { lockedSwitch.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap() }
            try readyToAct(cached,in:app)
            try need { cached.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5)).tap() }
            XCTAssertFalse(app.buttons["mijia-device"].exists)
            XCTAssertFalse(lockedSwitch.isEnabled)
            XCTAssertEqual(lockedSwitch.value as? String,"cold-0")
            try assertArchivedSwitchHollow(lockedSwitch)
            saveScreenshot("i1-owner-cold-readonly")
            trace("owner-cold-held-visible")
            CFNotificationCenterPostNotification(center,CFNotificationName(rawValue:releaseName as CFString),nil,nil,true)
            try touch("mijia-device",in:app)
            let header = app.staticTexts["示例灯"].firstMatch
            try need { XCTAssertTrue(header.waitForExistence(timeout:5)) }
            XCTAssertEqual(header.value as? String,"cold-0")
            saveScreenshot("i1-owner-cold-ready")
            trace("owner-cold-held-ready")
            let toggle = app.buttons["mijia-switch-1314"].firstMatch
            try readyToAct(toggle,in:app)
            try need { toggle.tap() }
            let sent = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "cold-1"),object:header)
            XCTAssertEqual(XCTWaiter.wait(for:[sent],timeout:5),.completed)
        }
    }

    @MainActor private func assertArchivedSwitchHollow(_ control: XCUIElement) throws {
        let shot = XCUIScreen.main.screenshot()
        let image = try XCTUnwrap(shot.image.cgImage)
        let width = image.width, height = image.height
        let space = try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data:nil,width:width,height:height,bitsPerComponent:8,
            bytesPerRow:width*4,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to:UInt8.self)
        let scale = CGFloat(width) / shot.image.size.width
        let frame = control.frame
        XCTAssertEqual(frame.width,44,accuracy:2)
        let y = frame.midY
        let center = frame.midX + 8  // Archived lamp power is on, so the thumb is at the right.
        func sample(_ x: CGFloat, _ y: CGFloat) -> [Int] {
            let col = min(width-1,max(0,Int(x*scale)))
            let row = min(height-1,max(0,Int(y*scale)))
            let offset = (row*width+col)*4
            return (0..<3).map { Int(pixels[offset+$0]) }
        }
        func difference(_ a: [Int], _ b: [Int]) -> Int {
            zip(a,b).map { abs($0.0-$0.1) }.max() ?? 0
        }
        let track = sample(frame.midX-6,y)
        XCTAssertLessThanOrEqual(difference(sample(center,y),track),6,"thumb interior exposes the track")
        let outline = [7.0,7.5,8.0].map { difference(sample(center-CGFloat($0),y),track) }.max() ?? 0
        XCTAssertTrue((5...120).contains(outline),"faint hollow outline has visible contrast")
        withExtendedLifetime(context) {}
        trace("owner-cold-switch-hollow")
    }

    @MainActor func testOwnerDisabledSliderIsFaintAndHollow() {
        scene {
            let app = try launch(mode:"owner-disabled-slider")
            try signIn(app)
            try touch("mijia-device",in:app)
            let slider = app.sliders["mijia-slider-1315"].firstMatch
            try need { XCTAssertTrue(slider.waitForExistence(timeout:6)) }
            XCTAssertFalse(slider.isEnabled)
            XCTAssertEqual(slider.value as? String,"disabled-0")
            let thumbStart = slider.coordinate(withNormalizedOffset:CGVector(dx:0.7,dy:0.5))
            let thumbEnd = slider.coordinate(withNormalizedOffset:CGVector(dx:0.2,dy:0.5))
            try need { thumbStart.press(forDuration:0.1,thenDragTo:thumbEnd) }
            XCTAssertEqual(slider.value as? String,"disabled-0","disabled drag never hands off a write")
            let shot = XCUIScreen.main.screenshot()
            let image = try XCTUnwrap(shot.image.cgImage)
            let width = image.width, height = image.height
            let space = try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
            let context = try XCTUnwrap(CGContext(data:nil,width:width,height:height,
                bitsPerComponent:8,bytesPerRow:width*4,space:space,
                bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to:UInt8.self)
            let scale = CGFloat(width)/shot.image.size.width
            let frame = slider.frame
            let thumb = frame.minX+8+(frame.width-16)*(69.0/99.0)
            let y = frame.midY
            func pixel(_ x: CGFloat, _ y: CGFloat) -> [Int] {
                let row = min(height-1,max(0,Int(y*scale)))
                let column = min(width-1,max(0,Int(x*scale)))
                let index = (row*width+column)*4
                return (0..<3).map { Int(pixels[index+$0]) }
            }
            func difference(_ a: [Int], _ b: [Int]) -> Int {
                zip(a,b).map { pair in abs(pair.0 - pair.1) }.max() ?? 0
            }
            let paper = pixel(thumb,y-9)
            XCTAssertLessThanOrEqual(difference(pixel(thumb,y),paper),5,"thumb center is empty")
            let contrast = [5.0,6.0,7.0].map { difference(pixel(thumb+$0,y),paper) }.max() ?? 0
            XCTAssertTrue((5...120).contains(contrast),"faint outline is visible")
            withExtendedLifetime(context) {}
            let attachment = XCTAttachment(screenshot:shot)
            attachment.name = "i1-owner-disabled-hollow"
            attachment.lifetime = .keepAlways
            add(attachment)
            trace("owner-disabled-hollow-verified")
        }
    }

    @MainActor func testOwnerForegroundCanOperateDuringHeldSameHomeRefresh() {
        scene {
            let app = try fixture(#function)
            app.launchEnvironment["SMARTHOME_I1_MODE"] = "card-1314"
            app.launchEnvironment["SMARTHOME_I1_HOLD_FOREGROUND_RELOAD"] = "1"
            let scope = try XCTUnwrap(app.launchEnvironment["SMARTHOME_I1_CASE_SCOPE"]).lowercased()
            let entered = expectation(description:"Foreground inventory entered the synthetic transport")
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            let observer = Unmanaged.passUnretained(entered).toOpaque()
            let enteredName = "i1.fixture.foreground-entered." + scope
            let releaseName = "i1.fixture.foreground-release." + scope
            CFNotificationCenterAddObserver(center,observer,{ _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<XCTestExpectation>.fromOpaque(observer).takeUnretainedValue().fulfill()
            },enteredName as CFString,nil,.deliverImmediately)
            defer {
                CFNotificationCenterRemoveObserver(center,observer,CFNotificationName(rawValue:enteredName as CFString),nil)
                CFNotificationCenterPostNotification(center,CFNotificationName(rawValue:releaseName as CFString),nil,nil,true)
            }
            app.launch()
            try signIn(app)
            try need { XCTAssertTrue(app.buttons["mijia-device"].firstMatch.waitForExistence(timeout:8)) }
            XCUIDevice.shared.press(.home)
            try need { XCTAssertTrue(app.wait(for:.runningBackground,timeout:6)) }
            app.activate()
            try need { XCTAssertEqual(XCTWaiter.wait(for:[entered],timeout:10),.completed) }
            try touch("mijia-device",in:app)
            let header = app.staticTexts["示例灯"].firstMatch
            try need { XCTAssertTrue(header.waitForExistence(timeout:5)) }
            XCTAssertEqual(header.value as? String,"cold-0")
            let toggle = app.buttons["mijia-switch-1314"].firstMatch
            try readyToAct(toggle,in:app)
            try need { toggle.tap() }
            let sent = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "cold-1"),object:header)
            XCTAssertEqual(XCTWaiter.wait(for:[sent],timeout:5),.completed)
            trace("owner-foreground-held-write")
            saveScreenshot("i1-owner-foreground-ready")
        }
    }

    @MainActor func testDiffuserDirection() {
        scene {
            let app = try launch(mode:"diffuser-blocked")
            try signIn(app)
            for scene in ["blocked","enable","disable"] {
                self.scene {
                    if scene != "blocked" {
                        try terminateSettled(app)
                        app.launchEnvironment["SMARTHOME_I1_MODE"] = "diffuser-" + scene
                        app.launch()
                        try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
                    }
                    let diffuserIssues = issueNumber
                    try need { XCTAssertTrue(device("示例香薰机",in:app).waitForExistence(timeout:12)) }
                    try touch("mijia-device",in:app)
                    try touch("mijia-more-controls",in:app)
                    let option = app.buttons["mijia-switch-815"].firstMatch
                    let initial = scene == "disable" ? "开启" : "关闭"
                    let known = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",initial),object:option)
                    try need { XCTAssertEqual(XCTWaiter.wait(for:[known],timeout:8),.completed) }
                    let scroll = app.scrollViews.containing(.button, identifier: "mijia-switch-815").firstMatch
                    try need { XCTAssertTrue(scroll.exists && option.exists) }
                    if !app.frame.contains(option.frame) || !scroll.frame.contains(option.frame) {
                        try readyToAct(scroll, in: app)
                        try need { scroll.swipeUp() }
                    }
                    try need { XCTAssertEqual(option.isEnabled,scene != "blocked") }
                    if scene == "blocked" {
                        // Negative probe: only tap the visible disabled control at its original center.
                        try foreground(app)
                        try need { XCTAssertTrue(option.exists && !option.isEnabled && option.isHittable) }
                        try need { XCTAssertTrue(scroll.exists && scroll.frame.contains(option.frame)) }
                        try need { XCTAssertTrue(app.frame.contains(option.frame) && option.frame.height > 0) }
                        try need {
                            app.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0))
                                .withOffset(CGVector(dx:option.frame.midX,dy:option.frame.midY)).tap()
                        }
                        XCTAssertEqual(option.value as? String,"关闭")
                        XCTAssertFalse(app.staticTexts["没成功"].exists)
                    } else {
                        try waitForHit(option)
                        try readyToAct(option, in: app)
                        try need { option.tap() }
                        let final = scene == "enable" ? "开启" : "关闭"
                        let done = XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",final),object:option)
                        XCTAssertEqual(XCTWaiter.wait(for:[done],timeout:8),.completed)
                        XCTAssertFalse(app.staticTexts["没成功"].exists)
                    }
                    saveScreenshot("i1-card-diffuser-" + scene + "-portrait")
                    if issueNumber == diffuserIssues { trace("diffuser-" + scene + "-verified") }
                }
            }
        }
    }

    @MainActor func testGatewayChildrenWithoutChannel() {
        scene {
            let app = try launch(mode:"gateway-hub-lamp")
            try signIn(app)
            for hub in ["hub","lumi"] {
                for (kind,label,line) in [("lamp","示例灯",1314),("wall","示例墙壁开关",644),
                                         ("curtain","示例窗帘",945),("plug","示例插座",190)] {
                    scene {
                        if hub != "hub" || kind != "lamp" {
                            try terminateSettled(app)
                            app.launchEnvironment["SMARTHOME_I1_MODE"] = "gateway-\(hub)-\(kind)"
                            app.launch()
                            try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
                        }
                        let row = app.buttons["mijia-device"].firstMatch
                        let childIssues = issueNumber
                        try need { XCTAssertTrue(row.waitForExistence(timeout:12)) }
                        XCTAssertEqual(app.buttons.matching(identifier:"mijia-device").count,1)
                        XCTAssertTrue(row.label.contains(label) && !row.label.contains("未核对"))
                        XCTAssertFalse(device("示例网关",in:app).label.contains("未核对"))
                        try touch("mijia-device",in:app)
                        let header = app.staticTexts[label].firstMatch
                        try need { XCTAssertTrue(header.waitForExistence(timeout:6)) }
                        XCTAssertEqual(header.value as? String, "示例客厅|0")
                        if line == 945 {
                            // Both gateway curtain fixtures are the position-capable M58.
                            let slider = app.sliders[label + "位置"].firstMatch
                            try need { XCTAssertTrue(slider.waitForExistence(timeout:6)) }
                            try touch("打开",in:app)
                            let written = XCTNSPredicateExpectation(
                                predicate:NSPredicate(format:"value == %@", "示例客厅|1"), object:header)
                            let unexpectedNotice = XCTNSPredicateExpectation(
                                predicate:NSPredicate(format:"exists == true"), object:app.staticTexts["已发送"].firstMatch)
                            unexpectedNotice.isInverted = true
                            XCTAssertEqual(XCTWaiter.wait(for:[written,unexpectedNotice],timeout:6),.completed)
                            XCTAssertFalse(app.staticTexts["已发送"].exists)
                            XCTAssertTrue(slider.exists)
                        } else {
                            let power = app.buttons["mijia-switch-\(line)"].firstMatch
                            let ready = XCTNSPredicateExpectation(predicate:NSPredicate(
                                format:"enabled == true AND hittable == true AND value == %@", "开启"),object:power)
                            try need { XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:8),.completed) }
                            try readyToAct(power, in: app)
                            try need { power.tap() }
                            let off = XCTNSPredicateExpectation(predicate:NSPredicate(
                                format:"enabled == true AND value == %@", "关闭"),object:power)
                            XCTAssertEqual(XCTWaiter.wait(for:[off],timeout:8),.completed)
                        }
                        if issueNumber == childIssues { trace("child-" + hub + "-" + kind + "-verified") }
                    }
                }
            }
        }
    }

    // Reuse the confirmed synthetic speaker without repeating playback or replacing the full-size shots.
    @MainActor private func checkCompactSpeaker(_ app: XCUIApplication) throws {
        try terminateSettled(app)
        app.launchEnvironment["SMARTHOME_I1_COMPACT_CARD"] = "1"
        defer { app.launchEnvironment.removeValue(forKey: "SMARTHOME_I1_COMPACT_CARD") }
        try need { app.launch() }
        try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
        try turnLandscape(app)
        let row = device("示例音箱", in: app)
        try need { XCTAssertTrue(row.waitForExistence(timeout: 12)) }
        XCTAssertFalse(row.label.contains("未核对"))
        try touch("mijia-device", in: app)
        try touch("mijia-more-controls", in: app)
        try waitForHit(app.buttons["播放音乐"].firstMatch)

        // The upper-right tab must still receive its tap before the backdrop closes the card.
        try touch("不常用", in: app)
        try need { XCTAssertTrue(app.buttons["唤醒"].waitForExistence(timeout: 6)) }
        assertCardIsolation(app)
        let close = closeButtons(app).firstMatch
        try need { XCTAssertTrue(close.exists) }
        XCTAssertEqual(close.frame.width, 44, accuracy: 1)
        XCTAssertEqual(close.frame.height, 44, accuracy: 1)
        XCTAssertEqual(close.frame.midX, app.frame.midX + 568 / 2 - 22, accuracy: 1)
        XCTAssertGreaterThan(close.frame.midY, app.frame.midY)
        try touch("关闭", in: app)
        try need { XCTAssertTrue(row.waitForExistence(timeout: 6)) }
        XCTAssertFalse(app.buttons["唤醒"].exists)
        XCTAssertFalse(close.exists)

        // Reopen the same confirmed card to exercise the exposed bottom strip separately.
        try touch("mijia-device", in: app)
        try touch("mijia-more-controls", in: app)
        try waitForHit(app.buttons["播放音乐"].firstMatch)
        try touch("不常用", in: app)
        try need { XCTAssertTrue(app.buttons["唤醒"].waitForExistence(timeout: 6)) }
        assertCardIsolation(app)
        try need { XCTAssertEqual(closeButtons(app).count, 1) }
        try readyToAct(close, in: app)
        let frame = close.frame
        let point = CGPoint(x: frame.midX, y: frame.minY + 31.5)
        try need { XCTAssertTrue(frame.contains(point) && app.frame.contains(point)) }
        try need { XCTAssertGreaterThan(frame.midY, app.frame.midY) }
        let tap = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: point.x - app.frame.minX, dy: point.y - app.frame.minY))
        trace("compact-close-point-tap")
        let before = issueNumber
        try need { tap.tap() }
        try need { XCTAssertTrue(row.waitForExistence(timeout: 6)) }
        XCTAssertFalse(app.buttons["唤醒"].exists)
        XCTAssertFalse(close.exists)
        if issueNumber == before { trace("compact-close-point-dismissed") }
    }

    @MainActor private func confirmUSBOff(_ app: XCUIApplication, name: String) throws {
        let usb = app.buttons["mijia-switch-168"].firstMatch
        let title = app.staticTexts[name].firstMatch
        try need { XCTAssertTrue(title.exists) }
        try need { XCTAssertEqual(usb.value as? String, "开启") }
        try need { XCTAssertEqual(title.value as? String, "usb-0-0") }
        try touch("mijia-switch-168", in: app)
        let dialog = app.staticTexts["关闭 USB 供电？"]
        try need { XCTAssertTrue(dialog.waitForExistence(timeout: 5)) }
        let cancel = app.buttons["取消"].firstMatch
        try need { XCTAssertTrue(cancel.exists) }
        let left = cancel.frame
        // The full-screen dismiss veil has the same label as the affirmative button.
        let targets = closeButtons(app).allElementsBoundByIndex.filter {
            let frame = $0.frame
            return frame.minX > left.maxX && abs(frame.midY - left.midY) <= 1 &&
                abs(frame.width - left.width) <= 1 && abs(frame.height - left.height) <= 1
        }
        try need { XCTAssertEqual(targets.count, 1) }
        let confirm = targets[0]
        try readyToAct(confirm, in: app)
        trace("usb-confirm-tap")
        let before = issueNumber
        try need { confirm.tap() }
        let off = NSPredicate(format: "enabled == true AND value == %@", "关闭")
        let written = NSPredicate(format: "value == %@", "usb-1-1")
        try need {
            XCTAssertEqual(XCTWaiter.wait(for: [
                XCTNSPredicateExpectation(predicate: off, object: usb),
                XCTNSPredicateExpectation(predicate: written, object: title)
            ], timeout: 8), .completed)
        }
        XCTAssertFalse(dialog.exists)
        XCTAssertFalse(app.buttons["mijia-switch-167"].exists)
        XCTAssertFalse(app.staticTexts["没成功"].exists)
        XCTAssertEqual(usb.value as? String, "关闭")
        XCTAssertEqual(title.value as? String, "usb-1-1")
        if issueNumber == before { trace("usb-off-once-verified") }
    }

    @MainActor func testThreeKeyReadFixtureShowsAllSliders() {
        scene {
            let app = try launch(mode: "card-973")
            try signIn(app)
            let parent = device("示例三开", in: app)
            try readyToAct(parent, in: app)
            try need { parent.tap() }
            for (line, expected) in [(973, "开启"), (976, "关闭"), (979, "开启")] {
                let slider = app.buttons["mijia-switch-\(line)"].firstMatch
                let visibleReading = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "exists == true AND value == %@", expected), object: slider)
                try need { XCTAssertEqual(XCTWaiter.wait(for: [visibleReading], timeout: 8), .completed) }
                XCTAssertFalse(slider.frame.isEmpty)
                XCTAssertTrue(app.frame.contains(slider.frame))
                XCTAssertTrue(slider.isEnabled)
            }
            XCTAssertFalse(app.buttons["是这台"].exists)
        }
    }

    @MainActor func testApprovedControlCards() {
        scene {
            let cards = [(1314,"灯","lamp"), (168,"插座","plug"), (394,"墙壁开关","wall"),
                         (1161,"空调","ac"), (1360,"净化器","purifier"), (1285,"音箱","speaker"),
                         (1232,"电视","tv"), (945,"窗帘","curtain"), (1099,"洗衣机","washer"),
                         (1153,"热水器","heater"), (1383,"风扇","fan")]
            let app = try launch(mode:"card-1314")
            try signIn(app)
            for (line,kind,slug) in cards {
                scene {
                    if line != 1314 {
                        try terminateSettled(app)
                        XCUIDevice.shared.orientation = .portrait
                        app.launchEnvironment["SMARTHOME_I1_MODE"] = "card-\(line)"
                        app.launch()
                        try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
                    }
                    let name = line == 1153 ? kind : "示例"+kind
                    try need { XCTAssertTrue(device(name,in:app).waitForExistence(timeout:12)) }
                    try touch("mijia-device",in:app)
                    try need { XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout:6)) }
                    try need { XCTAssertTrue(app.staticTexts[name].firstMatch.waitForExistence(timeout:6)) }
                    if line == 1153 {
                        XCTAssertTrue(app.buttons["关闭热水器"].waitForExistence(timeout:6))
                        XCTAssertFalse(app.buttons["开启"].exists)
                        XCTAssertFalse(app.buttons["升高温度"].exists)
                        XCTAssertFalse(app.buttons["降低温度"].exists)
                        XCTAssertTrue(app.staticTexts["45°C"].firstMatch.waitForExistence(timeout:6))
                    }
                    if line == 945 {
                        try need { XCTAssertTrue(app.sliders.firstMatch.waitForExistence(timeout: 6)) }
                        for action in ["关闭", "暂停", "打开"] {
                            XCTAssertTrue(app.buttons[action].firstMatch.exists)
                        }
                        XCTAssertFalse(app.buttons["降低位置"].exists)
                        XCTAssertFalse(app.buttons["升高位置"].exists)
                        XCTAssertFalse(app.staticTexts["关"].exists)
                        XCTAssertFalse(app.staticTexts["开"].exists)
                    }
                    if line == 1232 { XCTAssertFalse(app.buttons["开机"].exists) }
                    if line == 1285 {
                        XCTAssertFalse(app.buttons["快进10秒"].exists)
                        let play = app.buttons["播放"].firstMatch
                        let playable = XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:play)
                        try need { XCTAssertEqual(XCTWaiter.wait(for:[playable],timeout:8),.completed) }
                        try touch("播放",in:app)
                        XCTAssertFalse(app.staticTexts["没成功"].exists)
                    }
                    if line == 168 {
                        XCTAssertFalse(app.buttons["mijia-switch-167"].exists)
                        try touch("mijia-switch-168",in:app)
                        let commandIssues = issueNumber
                        try need { XCTAssertTrue(app.staticTexts["关闭 USB 供电？"].waitForExistence(timeout:5)) }
                        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "mijia-device").count, 0)
                        XCTAssertFalse(app.buttons["更多"].exists)
                        XCTAssertFalse(app.staticTexts[name].firstMatch.exists)
                        XCTAssertFalse(app.buttons["mijia-more-controls"].exists)
                        XCTAssertFalse(app.buttons["mijia-switch-168"].exists)
                        // The confirmation owns a full-screen close veil. Its 44 pt card
                        // close button must disappear while the confirmation is present.
                        XCTAssertFalse(closeButtons(app).allElementsBoundByIndex
                            .contains { $0.frame.width == 44 && $0.frame.height == 44 })
                        XCTAssertTrue(app.buttons["取消"].isHittable)
                        if issueNumber == commandIssues { trace("command-isolated") }
                        try touch("取消",in:app)
                        let dismissedIssues = issueNumber
                        try need { XCTAssertTrue(app.buttons["mijia-switch-168"].waitForExistence(timeout:5)) }
                        XCTAssertFalse(app.staticTexts["关闭 USB 供电？"].exists)
                        XCTAssertTrue(app.buttons["mijia-switch-168"].isHittable)
                        assertCardIsolation(app)
                        XCTAssertEqual(app.staticTexts[name].firstMatch.value as? String, "usb-0-0")
                        XCTAssertEqual(app.buttons["mijia-switch-168"].firstMatch.value as? String, "开启")
                        if issueNumber == dismissedIssues { trace("command-dismissed") }
                    }
                    saveScreenshot("i1-card-"+slug+"-portrait")
                    if line == 1285 {
                        try touch("mijia-more-controls",in:app)
                        let b = ["播放音乐","播放电台","单曲循环","结束播放"].map { app.buttons[$0].firstMatch }
                        for item in b { XCTAssertTrue(item.waitForExistence(timeout:5)) }
                        XCTAssertEqual(b[0].frame.minY,b[1].frame.minY,accuracy:1)
                        XCTAssertEqual(b[2].frame.minY,b[3].frame.minY,accuracy:1)
                        XCTAssertLessThan(b[0].frame.minY,b[2].frame.minY)
                        XCTAssertFalse(app.buttons["快进10秒"].exists)
                        XCTAssertFalse(app.buttons["快退10秒"].exists)
                        saveScreenshot("i1-card-speaker-more-portrait")
                        try touch("mijia-more-controls",in:app)
                    }
                    try turnLandscape(app)
                    XCTAssertTrue(app.staticTexts[name].firstMatch.exists)
                    saveScreenshot("i1-card-"+slug+"-landscape")
                    if line == 168 { try confirmUSBOff(app, name: name) }
                    if line == 1285 {
                        try touch("mijia-more-controls",in:app)
                        try waitForHit(app.buttons["播放音乐"].firstMatch)
                        XCTAssertEqual(app.buttons["播放音乐"].frame.minY,app.buttons["播放电台"].frame.minY,accuracy:1)
                        saveScreenshot("i1-card-speaker-more-landscape")
                        try touch("不常用",in:app)
                        XCTAssertFalse(app.staticTexts["说话"].exists)
                        XCTAssertFalse(app.staticTexts["音箱"].exists)
                        XCTAssertTrue(app.buttons["唤醒"].waitForExistence(timeout:6))
                        assertCardIsolation(app)
                        saveScreenshot("i1-card-speaker-advanced-landscape")
                        try checkCompactSpeaker(app)
                    }
                }
            }
        }
    }

    @MainActor func testSupplementalViews() {
        scene {
            // The same isolated domain survives these relaunches. Login and refresh use real controls.
            let app = try launch(mode: "review-single")
            let long = "示例长名称住宅用于验证窄屏房屋标题和列表省略效果"
            let picker = long + "，切换房子"
            try signIn(app)
            scene {
                XCTAssertTrue(app.staticTexts[long].waitForExistence(timeout: 8))
                try need { XCTAssertTrue(device("离线", in: app).waitForExistence(timeout: 8)) }
                XCTAssertFalse(app.buttons[picker].exists)
                try touch("更多", in: app)
                try need { XCTAssertTrue(app.buttons["退出登录"].waitForExistence(timeout: 6)) }
                checkHiddenList(app)
                saveScreenshot("i1-extra-more-menu")
                try touch("刷新设备", in: app)
                try need { XCTAssertTrue(device("离线", in: app).waitForExistence(timeout: 8)) }
                try turnLandscape(app)
                XCTAssertTrue(app.staticTexts[long].exists)
                saveScreenshot("i1-extra-single-long-landscape")
            }

            scene {
                try terminateSettled(app)
                XCUIDevice.shared.orientation = .portrait
                app.launchEnvironment["SMARTHOME_I1_MODE"] = "review-many"
                app.launch()
                try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
                try need { XCTAssertTrue(device("离线", in: app).waitForExistence(timeout: 12)) }
                try touch(picker, in: app)
                try need { XCTAssertTrue(app.buttons[long].waitForExistence(timeout: 6)) }
                saveScreenshot("i1-extra-long-house-menu")
                trace("houses-scroll-prepare")
                try turnLandscape(app)
                XCTAssertTrue(app.buttons[long].exists)
                saveScreenshot("i1-extra-house-menu-landscape")
                trace("houses-scroll-start")
                try readyToAct(app.buttons["示例住宅3"], in: app)
                try need { app.buttons["示例住宅3"].swipeUp() }
                try waitForHit(app.buttons["示例住宅8"])
                trace("houses-last-visible")
                let lastHouse = app.buttons["示例住宅8"]
                if lastHouse.frame.maxY > app.frame.maxY - 27 + 1 {
                    try readyToAct(lastHouse, in: app)
                    try need { lastHouse.swipeUp() }
                }
                saveScreenshot("i1-scroll-houses-end-landscape")
                // The final row ends at the inner edge (25 pt clearance plus 2 pt border).
                XCTAssertEqual(app.buttons["示例住宅8"].frame.maxY, app.frame.maxY - 27, accuracy: 1)
                trace("houses-scroll-end")
                try touch(picker, in: app)
                XCTAssertFalse(app.buttons[long].exists)
            }

            scene {
                try terminateSettled(app)
                XCUIDevice.shared.orientation = .portrait
                app.launchEnvironment["SMARTHOME_I1_MODE"] = "review-retry"
                app.launch()
                try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
                try need { XCTAssertTrue(app.buttons["刷新设备"].waitForExistence(timeout: 12)) }
                saveScreenshot("i1-extra-refresh")
                let retry = app.buttons["刷新设备"].firstMatch
                let retryIssues = issueNumber
                XCTAssertEqual(retry.frame.width, 150, accuracy: 1)
                XCTAssertEqual(retry.frame.height, 44, accuracy: 1)
                XCTAssertEqual(retry.frame.midX, app.frame.midX, accuracy: 1)
                XCTAssertEqual(retry.frame.minY, 303, accuracy: 1)
                try turnLandscape(app)
                _ = settledLandscape()
                XCTAssertEqual(retry.frame.width, 150, accuracy: 1)
                XCTAssertEqual(retry.frame.minY, 154, accuracy: 1)
                XCTAssertEqual(retry.frame.midX, app.frame.midX - 5, accuracy: 1)
                if issueNumber == retryIssues { trace("retry-landscape-centered") }
                try touch("刷新设备", in: app)
                XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 8))
            }

            scene {
                try terminateSettled(app)
                XCUIDevice.shared.orientation = .portrait
                app.launchEnvironment["SMARTHOME_I1_MODE"] = "review-expired"
                app.launch()
                try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
                try need { XCTAssertTrue(app.staticTexts["登录过期"].waitForExistence(timeout: 12)) }
                XCTAssertTrue(app.buttons["登录"].exists)
                saveScreenshot("i1-extra-expired")
            }

            scene {
                try reopenList(app, mode: "review-offline-list")
                try touch("更多", in: app)
                try touch("刷新设备", in: app)
                XCTAssertFalse(app.buttons["退出登录"].exists)
                let cachedRetry = app.buttons["刷新设备"].firstMatch
                try need { XCTAssertTrue(cachedRetry.waitForExistence(timeout: 8)) }
                XCTAssertEqual(cachedRetry.frame.width, app.frame.width - 24, accuracy: 1)
                XCTAssertEqual(cachedRetry.frame.minY, 163, accuracy: 1)
                XCTAssertTrue(device("离线", in: app).exists)
                saveScreenshot("i1-extra-offline-list")
            }

            scene {
                try reopenList(app, mode: "review-expired-list")
                try need {
                    XCTAssertTrue(app.staticTexts[long].exists)
                    XCTAssertTrue(app.buttons["示例书房"].exists)
                    XCTAssertTrue(device("离线", in: app).exists)
                }
                try touch("更多", in: app)
                try touch("刷新设备", in: app)
                try need { XCTAssertTrue(app.staticTexts["登录过期"].waitForExistence(timeout: 8)) }
                XCTAssertFalse(app.staticTexts[long].exists)
                XCTAssertFalse(app.buttons["示例书房"].exists)
                XCTAssertFalse(device("离线", in: app).exists)
                XCTAssertTrue(app.buttons["登录"].exists)
                XCTAssertFalse(app.buttons["mijia-device"].exists)
                saveScreenshot("i1-extra-expired-list")
                try touch("登录", in: app)
                try need { XCTAssertTrue(app.buttons["保存到相册"].waitForExistence(timeout: 8)) }
                try touch("返回", in: app)
                try need { XCTAssertTrue(app.staticTexts["登录过期"].waitForExistence(timeout: 8)) }
                XCTAssertFalse(app.staticTexts[long].exists)
                XCTAssertFalse(app.buttons["示例书房"].exists)
                XCTAssertFalse(device("离线", in: app).exists)
                XCTAssertTrue(app.buttons["登录"].exists)
                XCTAssertFalse(app.buttons["mijia-device"].exists)
                saveScreenshot("i1-extra-expired-return")
            }

            scene {
                trace("rooms-scroll-prepare")
                try reopenList(app, mode: "review-rooms")
                try waitForHit(app.buttons["示例房间2"])
                saveScreenshot("i1-extra-room-overflow")
                trace("rooms-scroll-start")
                try readyToAct(app.buttons["示例房间2"], in: app)
                try need { app.buttons["示例房间2"].swipeLeft() }
                try waitForHit(app.buttons["示例房间6"])
                trace("rooms-last-visible")
                let lastRoom = app.buttons["示例房间6"]
                if lastRoom.frame.maxX > app.frame.maxX - 12 + 1 {
                    try readyToAct(lastRoom, in: app)
                    try need { lastRoom.swipeLeft() }
                }
                saveScreenshot("i1-scroll-rooms-end")
                XCTAssertEqual(app.buttons["示例房间6"].frame.maxX, app.frame.maxX - 12, accuracy: 1)
                trace("rooms-scroll-end")
            }
        }
    }

    @MainActor func testApprovedCodeFailure() {
        scene {
            let app = try launch(mode: "code-failed")
            try need { XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 15)) }
            trace("code-login-visible")
            try touch("相册扫码", in: app, timeout: 15)
            try need { XCTAssertTrue(app.staticTexts["取码失败"].waitForExistence(timeout: 6)) }
            trace("code-failure-visible")
            saveScreenshot("i1-17-code-failed-portrait")
            try turnLandscape(app)
            saveScreenshot("i1-17-code-failed-landscape")
            try touch("重新取码", in: app)
            try need { XCTAssertTrue(app.buttons["保存到相册"].waitForExistence(timeout: 6)) }
            let backIssues = issueNumber
            XCTAssertFalse(app.buttons["删掉相册里的登录码"].exists)
            try touch("返回", in: app)
            XCTAssertFalse(app.buttons["删掉相册里的登录码"].exists)
            try need { XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 6)) }
            if issueNumber == backIssues { trace("code-back-verified") }
        }
    }

    @MainActor func testApprovedEmptyHome() {
        scene {
            let app = try launch(mode: "empty")
            try signIn(app)
            try need { XCTAssertTrue(app.staticTexts["没有房子"].waitForExistence(timeout: 6)) }
            XCTAssertFalse(device("示例台灯", in: app).exists)
            saveScreenshot("i1-04-empty-home-portrait")
            try turnLandscape(app)
            saveScreenshot("i1-04-empty-home-landscape")
            try touch("打开米家", in: app)
            Thread.sleep(forTimeInterval: 0.5)
            try touch("更多", in: app)
            try touch("刷新设备", in: app)
            try need { XCTAssertTrue(app.staticTexts["没有房子"].waitForExistence(timeout: 6)) }
            Thread.sleep(forTimeInterval: 0.5)
            try signOut(app)
            try need { XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 6)) }
        }
    }

    @MainActor func testApprovedLogoutFailure() {
        scene {
            let app = try launch(mode: "logout-failed")
            try signIn(app)
            try need { XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 8)) }
            Thread.sleep(forTimeInterval: 0.5)
            try signOut(app)
            try need { XCTAssertTrue(app.staticTexts["退出未完成"].waitForExistence(timeout: 6)) }
            XCTAssertFalse(device("示例台灯", in: app).exists)
            checkHiddenList(app)
            saveScreenshot("i1-18-logout-failure-portrait")
            try turnLandscape(app)
            saveScreenshot("i1-18-logout-failure-landscape")
            let tap = app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.86))
            let point = CGPoint(x: app.frame.minX + app.frame.width * 0.08, y: app.frame.minY + app.frame.height * 0.86)
            try requireBackdrop(app, at: point, outside: [
                app.staticTexts["退出未完成"], app.buttons["诊断"], app.buttons["重试"]
            ], padding: 20)
            try need { tap.tap() }
            try need { XCTAssertTrue(app.buttons["更多"].waitForExistence(timeout: 6)) }
            try touch("更多", in: app)
            try touch("刷新设备", in: app)
            try need { XCTAssertTrue(app.staticTexts["退出未完成"].waitForExistence(timeout: 6)) }
            XCTAssertFalse(device("示例台灯", in: app).exists)
            try touch("重试", in: app)
            try need { XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 6)) }
        }
    }

    @MainActor func testApprovedLogoutDiagnostics() {
        scene {
            let app = try launch(mode: "logout-failed")
            try signIn(app)
            try need { XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 8)) }
            Thread.sleep(forTimeInterval: 0.5)
            try signOut(app)
            try touch("诊断", in: app)
            let disappeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                object: app.staticTexts["退出未完成"])
            try need { XCTAssertEqual(XCTWaiter.wait(for: [disappeared], timeout: 6), .completed) }
            try need { XCTAssertEqual(app.state, .runningForeground) }
            saveScreenshot("i1-18-capture-diagnostics")
            app.terminate()
            app.launchEnvironment["SMARTHOME_I1_MODE"] = ""
            app.launch()
            try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
            try need { XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 12)) }
        }
    }

    @MainActor private func checkPhotoBackdrop(_ app: XCUIApplication) throws {
        let back = app.buttons["返回"].firstMatch
        let entry = app.buttons["保存到相册"].firstMatch
        try need { XCTAssertTrue(entry.waitForExistence(timeout: 8)) }
        try readyToAct(back, in: app)
        let frame = back.frame
        let point = CGPoint(x: frame.midX, y: frame.midY)
        let loginCount = entry.value as? String
        try need { XCTAssertTrue(loginCount?.hasPrefix("login-") == true) }
        try touch("保存到相册", in: app)
        let dialog = app.staticTexts["保存到相册？"]
        try need { XCTAssertTrue(dialog.waitForExistence(timeout: 5)) }
        let tap = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: point.x - app.frame.minX, dy: point.y - app.frame.minY))
        try requireBackdrop(app, at: point, outside: [
            dialog, app.buttons["取消"].firstMatch, app.buttons["保存"].firstMatch
        ], padding: 20)
        let before = issueNumber
        trace("photo-backdrop-tap")
        try need { tap.tap() }
        let present = NSPredicate(format: "exists == true")
        let absent = NSPredicate(format: "exists == false")
        try need {
            XCTAssertEqual(XCTWaiter.wait(for: [
                XCTNSPredicateExpectation(predicate: absent, object: dialog),
                XCTNSPredicateExpectation(predicate: present, object: app.staticTexts["相册扫码"]),
                XCTNSPredicateExpectation(predicate: present, object: entry)
            ], timeout: 5), .completed)
        }
        XCTAssertFalse(dialog.exists)
        XCTAssertTrue(app.staticTexts["相册扫码"].exists)
        XCTAssertTrue(entry.exists)
        XCTAssertEqual(entry.value as? String, loginCount)
        if issueNumber == before { trace("photo-backdrop-dismissed") }
    }

    @MainActor func testApprovedPhotoDenied() {
        scene {
            let app = try launch(mode: "photo-denied")
            try touch("相册扫码", in: app, timeout: 15)
            try touch("保存到相册", in: app)
            try touch("保存", in: app)
            try need { XCTAssertTrue(app.staticTexts["请允许添加照片"].waitForExistence(timeout: 6)) }
            saveScreenshot("i1-17-photo-denied-portrait")
            try turnLandscape(app)
            saveScreenshot("i1-17-photo-denied-landscape")
            try touch("去设置", in: app)
            try checkPhotoBackdrop(app)
            try touch("保存到相册", in: app)
            try need { XCTAssertTrue(app.staticTexts["保存到相册？"].exists) }
            try touch("取消", in: app)
            XCTAssertFalse(app.staticTexts["保存到相册？"].exists)
            XCTAssertTrue(app.staticTexts["相册扫码"].exists)
            try touch("返回", in: app)
            XCTAssertFalse(app.buttons["删掉相册里的登录码"].exists)
        }
    }

    @MainActor func testCaptureBeforeLogin() {
        scene {
            let app = try launch()
            try touch("先拍房间", in: app, timeout: 15)
            let disappeared = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"),
                object: app.buttons["先拍房间"])
            try need { XCTAssertEqual(XCTWaiter.wait(for: [disappeared], timeout: 6), .completed) }
            try need { XCTAssertEqual(app.state, .runningForeground) }
            saveScreenshot("i1-15-skip-login-to-capture")
        }
    }

    @MainActor func testPhotoLoginHouseSwitchRefreshRestoreAndLogout() {
        scene {
            let app = try launch()
            try need { XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 15)) }
            XCTAssertFalse(app.buttons["网页登录"].exists)
            saveScreenshot("i1-16-login-portrait")
            try touch("相册扫码", in: app)
            try touch("保存到相册", in: app)
            try need { XCTAssertTrue(app.staticTexts["保存到相册？"].exists) }
            try touch("取消", in: app)
            XCTAssertFalse(app.staticTexts["保存到相册？"].exists)
            XCTAssertTrue(app.buttons["返回"].isHittable)
            try touch("保存到相册", in: app)
            try touch("保存", in: app)
            try touch("打开米家", in: app)
            try touch("删掉相册里的登录码", in: app)
            XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 10))
            XCTAssertFalse(device("结果未知", in: app).exists)
            try need { XCTAssertTrue(app.buttons["示例乙屋，切换房子"].exists) }
            saveScreenshot("i1-01-list-portrait")
            // House chooser and completed refresh apply the agreed debounce interval.
            Thread.sleep(forTimeInterval: 0.5)
            try touch("示例乙屋，切换房子", in: app)
            try need { XCTAssertTrue(app.buttons["示例甲屋"].waitForExistence(timeout: 4)) }
            saveScreenshot("i1-05-house-picker-portrait")
            Thread.sleep(forTimeInterval: 0.5)
            try touch("示例甲屋", in: app)
            try need { XCTAssertTrue(app.staticTexts["示例书房"].firstMatch.waitForExistence(timeout: 6)) }
            XCTAssertFalse(device("结果未知", in: app).exists)
            XCTAssertFalse(device("执行中", in: app).exists)
            try turnLandscape(app)
            saveScreenshot("i1-20-list-landscape")
            Thread.sleep(forTimeInterval: 0.5)
            try touch("更多", in: app)
            try touch("刷新设备", in: app)
            try need { XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 6)) }
            try terminateSettled(app)
            app.launch()
            try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
            try need { XCTAssertTrue(app.buttons["示例甲屋，切换房子"].waitForExistence(timeout: 10)) }
            try need { XCTAssertTrue(device("示例台灯", in: app).waitForExistence(timeout: 6)) }
            Thread.sleep(forTimeInterval: 0.5)
            try touch("更多", in: app)
            try touch("退出登录", in: app)
            try touch("退出", in: app)
            try need { XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 6)) }
            app.terminate()
            app.launch()
            try need { XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15)) }
            try need { XCTAssertTrue(app.staticTexts["登录米家"].waitForExistence(timeout: 12)) }
            saveScreenshot("i1-16-logout-reopen")
        }
    }
}
