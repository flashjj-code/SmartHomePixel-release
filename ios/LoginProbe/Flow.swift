import Foundation

@MainActor
final class Flow {
    enum Button: String {
        case web = "浏览页登录", confirm = "保存登录码", photo = "确认保存", cancel = "取消", logout = "退出登录"
        case retry = "重试", clean = "重试清理"
    }
    var render: (String, [Button]) -> Void = { _, _ in }
    var open: (URL) -> Void = { _ in }
    var savePhoto: (URL, UUID) async throws -> Void = { _, _ in throw Failure.photo }
    var close: () -> Void = {}
    var clearWebsite: (@escaping @MainActor () -> Void) -> Void = { _ in }
    var clearBudget: Duration = .seconds(15)
    var endBackground: () -> Void = {}
    var cloud: () -> Cloud
    let vault: Vault
    var active = false
    private(set) var waiting = false
    private(set) var round = Round()
    private var worker: Task<Void, Never>?
    private var cleanupPhoto = false
    private var started = ContinuousClock.now
    private var restored = false
    private var phase = ""

    init(_ vault: Vault, _ cloud: @escaping () -> Cloud) {
        self.vault = vault
        self.cloud = cloud
    }

    private func show(_ status: String, _ buttons: [Button] = []) {
        render(status + (cleanupPhoto ? "\n清理登录码及最近删除" : ""), buttons)
    }

    private func stop() {
        round.invalidate()
        worker?.cancel()
        worker = nil
        waiting = false
        endBackground()
        close()
    }

    func refreshTrial() {
        do {
            if let hint = try vault.trialHint() { show(hint) }
        } catch {
            show(Failure.storage.rawValue, [.retry, .logout])
        }
    }

    func rejectRedirect() {
        stop()
        show(Failure.unsafe.rawValue, [.logout])
    }

    func cancel() {
        stop()
        show("已取消", [.web, .confirm])
    }

    func foreground(_ id: UUID) async throws {
        try round.check(id)
        while !active {
            try await Task.sleep(for: .milliseconds(100))
            try round.check(id)
        }
    }

    private func logout() {
        stop()
        show("正在退出")
        let id = round.id
        let localOK: Bool
        do { try vault.beginLogout(); localOK = true }
        catch { localOK = false }
        worker = Task {
            try? await Task.sleep(for: self.clearBudget)
            guard self.round.id == id, !Task.isCancelled else { return }
            self.stop()
            self.show("退出未完成", [.clean])
        }
        clearWebsite { [weak self] in
            guard let self, self.round.id == id else { return }
            self.stop()
            do {
                guard localOK else { throw Failure.cleanup }
                try self.vault.finishLogout()
                self.show("本机已退出", [.retry])
            } catch { self.show("退出未完成", [.clean]) }
        }
    }

    func press(_ button: Button) {
        switch button {
        case .cancel: cancel()
        case .logout, .clean: logout()
        case .confirm: show("登录码可能同步到其他设备", [.photo, .cancel])
        case .retry, .web, .photo:
            stop()
            let id = round.id
            restored = button == .retry
            started = .now
            phase = restored ? "检查本机" : "获取登录请求"
            show(phase, restored ? [] : [.cancel])
            worker = Task {
                do {
                    try await self.run(button, id)
                } catch {
                    guard self.round.id == id else { return }
                    let reason = error as? Failure ?? .invalid
                    self.stop()
                    let blocked = [.unsafe, .identity, .trust].contains(reason)
                    let choices: [Button] = blocked ? [.logout] :
                        (self.restored || [.storage, .cleanup, .signing, .locked].contains(reason)
                         ? [.retry, .logout] : [.web, .confirm])
                    self.show(self.phase + " · " + reason.rawValue, choices)
                }
            }
        }
    }

    private func run(_ button: Button, _ id: UUID) async throws {
        try await foreground(id)
        let api = cloud()
        var data: Session
        var changed = !restored
        var renewed = false
        if restored {
            if try vault.needsCleanup() { logout(); return }
            guard try vault.startup() else { refreshTrial(); return }
            try await api.preflight()
            try await foreground(id)
            guard let existing = try vault.load() else {
                show("未登录", [.web, .confirm])
                return
            }
            data = existing
            if (Int(data["expireTime"] ?? "") ?? 0) <= Int(Date().timeIntervalSince1970) {
                phase = "更新登录"
                data = try await api.exchange([:], previous: existing)
                try await foreground(id)
                changed = true
                renewed = true
            }
        } else {
            let (url, poll) = try await api.start()
            try await foreground(id)
            let page: URL?
            if button == .web {
                phase = "检查登录页面"
                let target = try await api.browserPage(for: url)
                try await foreground(id)
                page = try BrowserEntry.page(target.absoluteString)
            } else {
                page = nil
                cleanupPhoto = true
                try await savePhoto(url, id)
                try await foreground(id)
            }
            phase = "等待确认"
            show(button == .photo ? "已保存 · 等待确认" : phase, [.cancel])
            round.beginWait()
            waiting = true
            if let page { open(page) }
            let answer = try await api.poll(poll)
            try round.check(id)
            waiting = false
            endBackground()
            try await foreground(id)
            try round.consume(id)
            close()
            phase = "换票"
            show(phase, [.cancel])
            data = try await api.exchange(answer, previous: nil)
            try await foreground(id)
        }
        phase = "读取清单与属性"
        show(phase, restored ? [.logout] : [.cancel])
        let counts: Counts
        do { counts = try await api.inspect(data) }
        catch Failure.empty {
            try await foreground(id)
            if changed { try vault.save(data) }
            show(Failure.empty.rawValue, [.retry, .logout])
            return
        }
        catch Failure.auth where restored && !renewed {
            try await foreground(id)
            let updated = try await api.exchange([:], previous: data)
            try await foreground(id)
            try vault.save(updated)
            show("已更新，请重新读取", [.retry, .logout])
            return
        }
        try await foreground(id)
        phase = "保存登录"
        if changed { try vault.save(data) }
        let seconds = started.duration(to: .now).components.seconds
        show((restored ? "已恢复" : "已登录") + " · \(seconds) 秒\n" + counts.summary, [.logout])
    }
}
