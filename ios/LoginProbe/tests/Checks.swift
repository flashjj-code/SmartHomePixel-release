import Foundation

func check(_ condition: Bool) {
    if !condition { fatalError("check failed") }
}

func rejects(_ f: () throws -> Void) {
    do { try f(); fatalError("unexpected acceptance") } catch {}
}

@main
struct Checks {
    static func testChallengeMapping() throws {
        for error: URLError? in [nil, URLError(.timedOut), URLError(.notConnectedToInternet), URLError(.networkConnectionLost)] {
            do { try checkChallenge(nil, error: error); fatalError() } catch Failure.disconnected {}
        }
        do { try checkChallenge(false, error: URLError(.cancelled)); fatalError() } catch Failure.trust {}
        try checkChallenge(true, error: URLError(.cancelled))
        print("PASS testChallengeMapping")
    }

    @MainActor
    static func testStoppedLogout() async throws {
        for reason in [Failure.trust, .unsafe, .identity, .disconnected] {
            let memory = Memory()
            memory.state = "checked"
            let vault = Vault(memory)
            try vault.save(synthetic())
            let fake = FakeCloud()
            if reason == .identity { fake.readError = reason } else { fake.preflightError = reason }
            let flow = Flow(vault) { fake }
            flow.active = true
            flow.clearWebsite = { $0() }
            var buttons = [Flow.Button]()
            flow.render = { _, b in buttons = b }
            flow.press(.retry)
            try await Task.sleep(for: .milliseconds(50))
            check(buttons == (reason == .disconnected ? [.retry, .logout] : [.logout]))
            check(try vault.load() != nil)
            flow.press(.logout)
            check(try vault.load() == nil)
        }
        print("PASS testStoppedLogout")
    }

    @MainActor
    static func testWebsiteCleanup() async throws {
        let memory = Memory()
        memory.state = "checked"
        let vault = Vault(memory)
        try vault.save(synthetic())
        let flow = Flow(vault) { FakeCloud() }
        flow.active = true
        var callbacks = [@MainActor () -> Void]()
        flow.clearWebsite = { callbacks.append($0) }
        flow.clearBudget = .milliseconds(30)
        var label = ""
        flow.render = { text, _ in label = text }
        flow.press(.logout)
        check(label == "正在退出" && memory.values.isEmpty)
        check(try vault.needsCleanup())
        try await Task.sleep(for: .milliseconds(100))
        check(label == "退出未完成")
        memory.broken = "active"
        flow.press(.clean)
        callbacks[1]()
        check(label == "退出未完成")
        memory.broken = nil
        flow.press(.clean)
        callbacks[0]()
        check(label == "正在退出")
        callbacks[2]()
        check(label == "本机已退出")
        check(try vault.load() == nil)
        print("PASS testWebsiteCleanup")
    }

    @MainActor
    static func testCoverGate() async throws {
        let memory = Memory()
        let first = Flow(Vault(memory)) { FakeCloud() }
        first.active = true
        var label = ""
        var buttons = [Flow.Button]()
        first.render = { label = $0; buttons = $1 }
        first.press(.retry)
        try await Task.sleep(for: .milliseconds(50))
        check(label.contains("锁屏再解锁") && buttons.isEmpty)
        first.vault.enteredBackground(covered: false)
        first.refreshTrial()
        check(label.contains("锁屏再解锁"))
        check(try !Vault(memory).startup())

        // No protected-data callback. Returning to the foreground is not a restart.
        memory.rejectMarker = true
        first.vault.enteredBackground(covered: true)
        check(memory.state == "trial0")
        check(try !Vault(memory).startup())
        memory.rejectMarker = false
        first.refreshTrial()
        check(memory.state == "trial1")
        check(label == "请划掉重开" && buttons.isEmpty)
        check(try !first.vault.startup())
        check(memory.values["trial"] != nil)
        rejects { _ = try first.vault.load() }

        let saved = memory.values.removeValue(forKey: "trial")
        let failed = Flow(Vault(memory)) { FakeCloud() }
        failed.active = true
        failed.render = { label = $0; buttons = $1 }
        failed.press(.retry)
        try await Task.sleep(for: .milliseconds(50))
        check(label.contains("本机存储失败") && buttons == [.retry, .logout])
        check(memory.state == "trial1")
        memory.values["trial"] = "invalid"
        rejects { _ = try Vault(memory).startup() }
        memory.values["trial"] = saved

        let flow = Flow(Vault(memory)) { FakeCloud() }
        flow.active = true
        flow.render = { label = $0; buttons = $1 }
        flow.press(.retry)
        try await Task.sleep(for: .milliseconds(50))
        check(label == "未登录" && buttons == [.web, .confirm] && memory.values.isEmpty)
        for state in ["trial0", "trial1", "trial2", "trial3"] {
            let old = Memory()
            old.state = state
            old.values["trial"] = UUID().uuidString
            check(try Vault(old).startup() == (state == "trial1" || state == "trial3"))
        }
        try flow.vault.save(synthetic())
        memory.state = "ready"
        let upgrade = Vault(memory)
        check(try !upgrade.startup())
        upgrade.enteredBackground(covered: true)
        check(try Vault(memory).startup())
        check(try upgrade.load() != nil)
        memory.state = nil
        try upgrade.beginLogout()
        try upgrade.finishLogout()
        check(try !upgrade.startup())
        print("PASS testCoverGate")
    }

    @MainActor
    static func testSharedAndEmpty() async throws {
        let did = UUID().uuidString
        let home = Int.random(in: 1...10000)
        let counts = try await inventory { api, payload in
            switch api {
            case .homes: return ["homelist": [home, home+1].map { ["id": $0, "uid": home] }]
            case .devices:
                let row = ["did": did, "model": "cuco.light.sl4"]
                return ["device_info": [row, row]]
            case .properties:
                check((payload["params"] as? [JSON])?.count == 1)
                return [["did": did, "siid": 2, "piid": 1, "code": 0, "value": true] as JSON]
            }
        }
        check(counts.homes == 2 && counts.devices == 2 && counts.values == 1)
        let memory = Memory()
        memory.state = "checked"
        let fake = FakeCloud()
        fake.readError = .empty
        let flow = Flow(Vault(memory)) { fake }
        flow.active = true
        var label = ""
        flow.render = { text, _ in label = text }
        flow.press(.web)
        try await Task.sleep(for: .milliseconds(50))
        check(label == "暂无可读灯")
        check(try flow.vault.load() != nil)
        fake.readError = nil
        flow.press(.retry)
        try await Task.sleep(for: .milliseconds(50))
        check(label.contains("已恢复") && fake.exchanges == 1)
        print("PASS testSharedAndEmpty")
    }

    @MainActor
    static func testBrowserIsolation() async throws {
        let fake = FakeCloud()
        let flow = Flow(Vault(Memory())) { fake }
        flow.active = true
        var pages = [URL](), photos = [Data]()
        flow.open = { pages.append($0) }
        flow.savePhoto = { url, _ in photos.append(Data(url.absoluteString.utf8)) }
        fake.error = .disconnected
        for action in [Flow.Button.web, .photo, .web] {
            if action == .photo { flow.press(.confirm) }
            flow.press(action)
            try await Task.sleep(for: .milliseconds(60))
        }
        check(fake.pairs.count == 3 && Set(fake.polls).count == 3)
        check(fake.polls == fake.pairs.map { $0.1 })
        check(fake.scans == [fake.pairs[0].0, fake.pairs[2].0])
        check(photos == [Data(fake.pairs[1].0.absoluteString.utf8)])
        check(pages == fake.resolved && pages.count == 2)
        check(pages.allSatisfy { $0.path == BrowserEntry.path && $0.absoluteString.hasSuffix("opaque=%2b%2F%3d") })
        fake.failResolution = true
        flow.press(.web)
        try await Task.sleep(for: .milliseconds(60))
        check(pages.count == 2 && fake.polls.count == 3)
        let path = BrowserEntry.path + "?x=1"
        for prefix in ["http://account.xiaomi.com", "https://ak.account.xiaomi.com", "https://account.xiaomi.com.invalid",
                       "https://account.xiaomi.com:444", "https://account.xiaomi.com@invalid.example",
                       "https://invalid.example@account.xiaomi.com", "https://%61ccount.xiaomi.com"] {
            rejects { _ = try BrowserEntry.page(prefix + path) }
        }
        rejects { _ = try BrowserEntry.page(fake.pairs[0].0.absoluteString) }
        for raw in [BrowserEntry.origin + "/fe/service/login?x=1#fragment",
                    BrowserEntry.origin + "/fe/service/%6cogin?x=1",
                    BrowserEntry.origin + "/fe/service/../service/login?x=1",
                    BrowserEntry.origin + "/fe/service/login"] {
            rejects { _ = try BrowserEntry.page(raw) }
        }
        let wrong = try JSONSerialization.data(withJSONObject: ["code": 70016, "location": pages[0].absoluteString])
        rejects { _ = try BrowserEntry.resolve(fake.pairs[2].0, status: 200, mime: "application/json", body: wrong) }
        rejects { _ = try BrowserEntry.resolve(fake.pairs[0].0, status: 200, mime: "image/png", body: wrong) }
        let regional = try Route.scan.checked("https://ak.account.xiaomi.com/longPolling/login?ticket=" + UUID().uuidString)
        _ = try FakeCloud.response(for: regional)
        try BrowserEntry.checkDocument(status: 200, mime: "text/html",
            body: Data("<!doctype html><html><body><form></form></body></html>".utf8))
        for text in ["&&&START&&&{}", "{}", "[]", "<html><body><pre>{}</pre></body></html>", "<html>error</html>"] {
            rejects { try BrowserEntry.checkDocument(status: 200, mime: "text/html", body: Data(text.utf8)) }
        }
        rejects { _ = try BrowserEntry.resolve(fake.pairs[0].0, status: 302, mime: "application/json", body: Data()) }
        print("PASS testBrowserIsolation")
    }

    static func testAuditStages() throws {
        for stage: AuditStep in [.serviceRedirect, .addressRedirect, .scanRedirect, .pageRedirect] {
            check(AuditStep.redirect(302, at: stage) == stage)
            check(AuditStep.redirect(200, at: stage) == nil)
        }
        var pair: JSON = [:]
        check(AuditStep.pairFailure(pair) == .scanMissing)
        check(AuditStep.pairFailure(["code": 1]) == .addressServerError)
        check(AuditStep.pairFailure(["loginUrl": true]) == .scanType)
        check(AuditStep.responseFailure(403, data: Data(), service: false) == .addressHTTP)
        check(AuditStep.responseFailure(302, data: Data(), service: false) == .addressRedirect)
        check(AuditStep.responseFailure(200, data: Data(), service: false) == .addressDecode)
        check(AuditStep.responseFailure(200, data: Data("{}".utf8), service: true) == .serviceLocationMissing)
        let samples: [(String, AuditStep)] = [
            ("", .scanEmpty), ("http://invalid.example", .scanProtocol), ("https://bad host/", .scanCharacters),
            ("https://[", .scanParse), ("https://example.invalid@account.xiaomi.com/", .scanUserInfo),
            ("https://account.xiaomi.com:444/", .scanPort), ("https://account.xiaomi.com/#", .scanFragment),
            ("https://account.xiaomi.com/%6cogin", .scanEncoding), ("https://account.xiaomi.com/../", .scanMalformedPath),
            ("https://region.account.xiaomi.com/", .scanUnknownRegion), ("https://invalid.example/", .scanOtherHost),
            ("https://account.xiaomi.com/other", .scanPath)
        ]
        for (raw, expected) in samples { check(AuditStep.pairFailure(["loginUrl": raw]) == expected) }
        let encodedHost = "https://%61ccount.xiaomi.com/longPolling/login"
        if URLComponents(string: encodedHost)?.host == Route.scan.rawValue {
            check(AuditStep.pairFailure(["loginUrl": encodedHost]) == .scanAuthorityOldOnly)
        }
        pair["loginUrl"] = BrowserEntry.origin + "/longPolling/login"
        check(AuditStep.pairFailure(pair) == .pollInvalid)
        pair["lp"] = "https://lp.account.xiaomi.com/lp/"
        check(AuditStep.pairFailure(pair) == nil)
        for (host, expected) in [("ak.account.xiaomi.com", AuditStep.regionalLocation),
                                 ("c3.account.xiaomi.com", .regionalLocation),
                                 ("account.xiaomi.com.invalid", .otherLocation),
                                 ("account.xiaomi.com", .locationShape)] {
            let body = try JSONSerialization.data(withJSONObject: ["location": "https://" + host + "/"])
            check(AuditStep.locationFailure(body, reason: .unsafe) == expected)
        }
        check(AuditStep.locationFailure(Data(), reason: .unbound) == .roundMismatch)
        check(AuditStep.locationFailure(Data(), reason: .invalid) == .scanResponseInvalid)
        print("PASS testAuditStages")
    }

    @MainActor
    static func main() async throws {
        try testAuditStages()
        try await testBrowserIsolation()
        try testChallengeMapping()
        try await testStoppedLogout()
        try await testWebsiteCleanup()
        try await testCoverGate()
        try await testSharedAndEmpty()
        check(number(true) == nil && number("0") == nil && number(0.5) == nil && number(0.0) == 0)
        for url in ["http://account.xiaomi.com/longPolling/login",
                    "https://account.xiaomi.com.invalid/longPolling/login",
                    "https://account.xiaomi.com/longPolling/login/../login",
                    "https://account.xiaomi.com:443/longPolling/login",
                    "https://account.xiaomi.com/longPolling/login#x"] {
            rejects { _ = try Route.scan.checked(url) }
        }
        _ = try Route.scan.checked("https://account.xiaomi.com/longPolling/login")
        _ = try Route.poll.checked("https://c1.lp.account.xiaomi.com/lp/")
        rejects { _ = try Route.ticket.checked("https://sts.api.mijia.tech/mijia/sts") }
        let data = Data(UUID().uuidString.utf8)
        check(transform(transform(data, key: data), key: data) == data)
        let memory = Memory()
        var vault = Vault(memory)
        check(try !vault.startup())
        vault.enteredBackground(covered: true)
        vault = Vault(memory)
        check(try vault.startup())
        let original = synthetic()
        try vault.save(original)
        memory.broken = "bua"
        rejects { try vault.save(synthetic()) }
        memory.broken = nil
        check(try vault.load() == original)
        var replacement = synthetic()
        replacement.removeValue(forKey: "pass_o")
        try vault.save(replacement)
        check(try vault.load() == replacement)
        memory.broken = "active"
        rejects { try vault.beginLogout() }
        rejects { _ = try vault.load() }
        memory.broken = nil
        check(try !vault.startup())
        vault.enteredBackground(covered: true)
        vault = Vault(memory)
        check(try vault.startup())
        check(try vault.load() == nil)
        try vault.save(original)
        memory.state = nil
        check(try !vault.startup())
        vault.enteredBackground(covered: true)
        vault = Vault(memory)
        check(try vault.startup())
        check(try vault.load() == nil)

        let did = UUID().uuidString
        let home = Int.random(in: 1...10000)
        var calls = [ReadAPI]()
        let counts = try await inventory { api, payload in
            calls.append(api)
            switch api {
            case .homes: return ["homelist": [["id": home, "uid": home]]]
            case .devices:
                if payload["start_did"] as? String == "" {
                    return ["device_info": [["did": did, "model": "cuco.light.sl4"]], "has_more": true, "max_did": did] as JSON
                }
                return ["device_info": [JSON]()]
            case .properties:
                check((payload["params"] as? [JSON])?.first?.count == 3)
                return [["did": did, "siid": 2, "piid": 1, "code": 0, "value": false] as JSON]
            }
        }
        check(counts.values == 1 && calls == [.homes, .devices, .devices, .properties])
        do {
            _ = try await inventory { api, _ in
                if api == .homes { return ["homelist": [["id": home, "uid": home]]] }
                return ["device_info": [JSON](), "has_more": true, "max_did": did] as JSON
            }
            fatalError("cursor loop")
        } catch Failure.invalid {}
        var round = Round()
        round.beginWait()
        let old = round.id
        try round.consume(old)
        rejects { try round.consume(old) }
        round.invalidate()
        rejects { try round.check(old) }

        let fake = FakeCloud()
        let flow = Flow(vault) { fake }
        flow.clearWebsite = { $0() }
        var label = ""
        flow.render = { text, _ in label = text }
        flow.active = true
        fake.held = true
        flow.press(.web)
        for _ in 0..<100 where fake.pending == nil { try await Task.sleep(for: .milliseconds(5)) }
        check(fake.pending != nil)
        flow.cancel()
        fake.release()
        try await Task.sleep(for: .milliseconds(30))
        check(fake.exchanges == 0)
        check(try vault.load() == nil)
        for failure in [Failure.disconnected, .rejected, .expired] {
            fake.error = failure
            flow.press(.web)
            try await Task.sleep(for: .milliseconds(30))
            check(label.contains(failure.rawValue))
            check(try vault.load() == nil)
        }
        fake.error = nil
        fake.held = true
        flow.press(.web)
        try await Task.sleep(for: .milliseconds(30))
        flow.active = false
        fake.release()
        try await Task.sleep(for: .milliseconds(50))
        check(fake.exchanges == 0)
        flow.active = true
        try await Task.sleep(for: .milliseconds(180))
        check(fake.exchanges == 1 && fake.reads == 1)
        check(try vault.load() != nil)
        flow.press(.retry)
        try await Task.sleep(for: .milliseconds(30))
        check(label.contains("已恢复") && fake.exchanges == 1)
        flow.press(.logout)
        check(try vault.load() == nil)
        print("PASS routes, pagination, storage, cancellation, foreground, restore, logout")
    }
}
