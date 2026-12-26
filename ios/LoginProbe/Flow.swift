import Foundation

@MainActor
final class Flow {
    enum Button: String {
        case web = "浏览页登录", confirm = "保存登录码", photo = "确认保存", cancel = "取消", logout = "退出登录"
        case retry = "重试", clean = "重试清理", unlock = "已检查锁屏遮罩"
    }
    var render: (String, [Button]) -> Void = { _, _ in }
    var open: (URL) -> Void = { _ in }
    var savePhoto: (URL, UUID) async throws -> Void = { _, _ in throw Failure.photo }
    var close: () -> Void = {}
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

    func press(_ button: Button) {
        switch button {
        case .cancel: cancel()
        case .logout, .clean:
            stop()
            do {
                try vault.logout()
                show("本机已退出", [.retry])
            } catch { show("退出未完成", [.clean]) }
        case .confirm: show("登录码可能同步到其他设备", [.photo, .cancel])
        case .unlock: show("未登录", [.web, .confirm])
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
                    let choices: [Button] = blocked ? [] :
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
            guard try vault.startup() else { show("请划掉应用后重开"); return }
            try await api.preflight()
            try await foreground(id)
            guard let existing = try vault.load() else {
                show("本机检查通过", [.unlock])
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
            if button == .photo {
                cleanupPhoto = true
                try await savePhoto(url, id)
                try await foreground(id)
            }
            phase = "等待确认"
            show(button == .photo ? "已保存 · 等待确认" : phase, [.cancel])
            round.beginWait()
            waiting = true
            if button == .web { open(url) }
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
