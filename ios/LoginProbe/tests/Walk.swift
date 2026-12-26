#if targetEnvironment(simulator)
import UIKit

extension Page {
    func walk() async {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        func until(_ predicate: () -> Bool) async throws {
            for _ in 0..<150 {
                if predicate() { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            throw Failure.expired
        }
        func tap(_ key: Flow.Button) async throws {
            try await until { self.stack.arrangedSubviews.contains { $0.accessibilityIdentifier == key.rawValue } }
            view.layoutIfNeeded()
            guard let button = stack.arrangedSubviews.first(where: { $0.accessibilityIdentifier == key.rawValue }) as? UIButton,
                  button.isEnabled, button.window != nil, button.bounds.height >= 44,
                  button.hitTest(CGPoint(x: button.bounds.midX, y: button.bounds.midY), with: nil) != nil
                else { throw Failure.invalid }
            button.sendActions(for: .primaryActionTriggered)
        }
        func shot(_ name: String, _ expected: String) async throws {
            try await until { self.status.text?.contains(expected) == true }
            try await Task.sleep(for: .milliseconds(300))
            view.layoutIfNeeded()
            guard let window = view.window, window.safeAreaLayoutGuide.layoutFrame.contains(stack.convert(stack.bounds, to: window).insetBy(dx: 1, dy: 1)) else { throw Failure.invalid }
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            guard let png = image.pngData() else { throw Failure.invalid }
            try png.write(to: root.appendingPathComponent(name + ".png"), options: .atomic)
        }
        do {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("anonymous") {
                try await until { self.status.text == "未登录" }
                fake.diagnostic = { host in
                    // Only a host already validated by Route.scan, never a URL.
                    try? Data(host.utf8).write(to: root.appendingPathComponent("api-host"), options: .atomic)
                }
                // No request on launch. The external reader must first prove it can
                // inspect this very process, capture to a pipe and run OCR.
                let permit = root.appendingPathComponent("reader-permit")
                guard !FileManager.default.fileExists(atPath: permit.path) else { throw Failure.unsafe }
                try Data().write(to: root.appendingPathComponent("reader-ready"))
                for _ in 0..<1200 {
                    if FileManager.default.fileExists(atPath: permit.path) {
                        try FileManager.default.removeItem(at: permit)
                        try Data().write(to: root.appendingPathComponent("request-possible"))
                        fake.anonymous = true
                        try await tap(.web)
                        return
                    }
                    try await Task.sleep(for: .milliseconds(100))
                }
                throw Failure.expired
            }
            if args.contains("initial") {
                try await shot("01-trial", "锁屏再解锁")
                guard let app = UIApplication.shared.delegate as? App else { throw Failure.invalid }
                guard !app.covered else { throw Failure.invalid }
                app.applicationDidEnterBackground(.shared)
                app.applicationDidBecomeActive(.shared)
                guard status.text?.contains("锁屏再解锁") == true else { throw Failure.invalid }
            } else if args.contains("backgroundOnly") {
                try await shot("01b-missing-cover", "锁屏再解锁")
                guard let app = UIApplication.shared.delegate as? App else { throw Failure.invalid }
                guard let memory = flow.vault.store as? Memory else { throw Failure.invalid }
                memory.rejectMarker = true
                app.applicationWillResignActive(.shared)
                app.applicationDidEnterBackground(.shared)
                guard app.covered, memory.state == "trial0" else { throw Failure.invalid }
                memory.rejectMarker = false
                app.applicationDidBecomeActive(.shared)
                guard !app.covered, status.text == "请划掉重开", stack.arrangedSubviews.count == 2 else {
                    throw Failure.invalid
                }
                try await shot("01c-reopen", "请划掉重开")
            } else if args.contains("missingTrial") {
                try await shot("01d-missing-trial", "本机存储失败")
                guard fake.reads == 0, !stack.arrangedSubviews.contains(where: {
                    $0.accessibilityIdentifier == Flow.Button.web.rawValue
                }) else { throw Failure.invalid }
            } else if args.contains("login") {
                try await shot("02-entry", "未登录")
                fake.held = true
                try await tap(.web)
                try await until { self.fake.pending != nil }
                try await shot("03-wait", "等待确认")
                guard let app = UIApplication.shared.delegate as? App else { throw Failure.invalid }
                app.applicationWillResignActive(.shared)
                guard app.covered, !flow.active else { throw Failure.invalid }
                app.applicationDidBecomeActive(.shared)
                guard !app.covered, flow.active else { throw Failure.invalid }
                try await tap(.cancel)
                fake.release()
                try await shot("04-cancel", "已取消")
                guard fake.exchanges == 0 else { throw Failure.invalid }
                fake.error = .disconnected
                try await tap(.web)
                try await shot("05-offline", "连接中断")
                fake.error = nil
                try await tap(.web)
                try await shot("06-browser", "已登录")
                try await tap(.logout)
                try await tap(.retry)
                try await tap(.confirm)
                try await shot("07-consent", "可能同步")
                try await tap(.cancel)
                try await tap(.confirm)
                try await tap(.photo)
                try await shot("08-photo", "已登录")
                guard fake.exchanges == 2, fake.reads == 2 else { throw Failure.invalid }
            } else if args.contains("restore") {
                try await shot("09-restored", "已恢复")
                guard fake.exchanges == 0, fake.reads == 1 else { throw Failure.invalid }
                guard let memory = flow.vault.store as? Memory else { throw Failure.invalid }
                memory.broken = "active"
                try await tap(.logout)
                try await shot("10-blocked", "未完成")
                memory.broken = nil
                try await tap(.clean)
                try await shot("10-logout", "已退出")
            } else if args.contains("empty") {
                try await shot("11-empty", "未登录")
                guard fake.reads == 0 else { throw Failure.invalid }
            } else { throw Failure.invalid }
            try Data().write(to: root.appendingPathComponent("done"))
        } catch { try? Data().write(to: root.appendingPathComponent("failed")) }
    }
}
#endif
