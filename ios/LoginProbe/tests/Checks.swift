import Foundation

func check(_ condition: Bool) {
    if !condition { fatalError("check failed") }
}

func rejects(_ f: () throws -> Void) {
    do { try f(); fatalError("unexpected acceptance") } catch {}
}

@main
struct Checks {
    @MainActor
    static func main() async throws {
        check(number(true) == nil && number("0") == nil && number(0.5) == nil && number(0.0) == 0)
        for url in ["http://account.xiaomi.com/longPolling/login",
                    "https://account.xiaomi.com.invalid/longPolling/login",
                    "https://account.xiaomi.com/longPolling/login/../login",
                    "https://account.xiaomi.com:443/longPolling/login",
                    "https://account.xiaomi.com/longPolling/login#x"] {
            rejects { _ = try Route.browser.checked(url) }
        }
        _ = try Route.browser.checked("https://account.xiaomi.com/longPolling/login")
        _ = try Route.poll.checked("https://c1.lp.account.xiaomi.com/lp/")
        rejects { _ = try Route.ticket.checked("https://sts.api.mijia.tech/mijia/sts") }
        let data = Data(UUID().uuidString.utf8)
        check(transform(transform(data, key: data), key: data) == data)
        let memory = Memory()
        let vault = Vault(memory)
        check(try !vault.startup())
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
        rejects { try vault.logout() }
        rejects { _ = try vault.load() }
        memory.broken = nil
        check(try !vault.startup())
        check(try vault.startup())
        check(try vault.load() == nil)
        try vault.save(original)
        memory.state = nil
        check(try !vault.startup())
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
