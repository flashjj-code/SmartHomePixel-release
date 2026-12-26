import Foundation

// Test-only closed vocabulary. Do not accept raw text in the diagnostic sink.
enum AuditStep: String, CaseIterable {
    case begin, duplicate, serviceRedirect, addressRedirect, scanInvalid, pollInvalid
    case scanRequest, scanRedirect, scanResponseMismatch, scanResponseInvalid
    case regionalLocation, otherLocation, locationShape, roundMismatch
    case pageRequest, pageRedirect, pageResponseMismatch, pageNotHTML
    case safari, safariRedirect

    static func emit(_ stage: Self) {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.arguments.contains("anonymous") else { return }
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? Data(stage.rawValue.utf8).write(to: root.appendingPathComponent("audit-stage"), options: .atomic)
        #endif
    }

    static func redirect(_ status: Int, at stage: Self) -> Self? {
        (300..<400).contains(status) ? stage : nil
    }

    static func pairFailure(_ pair: JSON) -> Self? {
        guard (try? Route.scan.checked(pair["loginUrl"])) != nil else { return .scanInvalid }
        guard (try? Route.poll.checked(pair["lp"])) != nil else { return .pollInvalid }
        return nil
    }

    static func locationFailure(_ body: Data, reason: Failure) -> Self {
        if reason == .unbound { return .roundMismatch }
        guard reason == .unsafe, let object = try? decode(body),
              let raw = object["location"] as? String,
              let host = URLComponents(string: raw)?.host else { return .scanResponseInvalid }
        if host == "account.xiaomi.com" { return .locationShape }
        if host.range(of: #"^(?:ak|c[0-9]+)\.account\.xiaomi\.com$"#, options: .regularExpression) != nil {
            return .regionalLocation
        }
        return .otherLocation
    }
}

final class Memory: Storage {
    var values = Session()
    #if targetEnvironment(simulator)
    // Only record the presence of synthetic slots. Generate fresh dummy contents on launch.
    private let flags = UserDefaults.standard
    var state: String? {
        get { flags.string(forKey: "step") }
        set { flags.set(newValue, forKey: "step") }
    }
    init() {
        if state?.hasPrefix("trial") == true && !ProcessInfo.processInfo.arguments.contains("missingTrial") {
            values["trial"] = UUID().uuidString
        }
        if flags.bool(forKey: "occupied") {
            values["active"] = "a"
            for (key, value) in synthetic() { values["a" + key] = value }
        }
    }
    #else
    var state: String?
    #endif
    var broken: String?
    var rejectMarker = false
    func get(_ name: String) throws -> String? { values[name] }
    func put(_ name: String, _ value: String?) throws {
        if name == broken { throw Failure.signing }
        values[name] = value
        #if targetEnvironment(simulator)
        if name == "active" { flags.set(value != nil, forKey: "occupied") }
        #endif
    }
    func marker() throws -> String? { state }
    func mark(_ value: String) throws {
        if rejectMarker { throw Failure.locked }
        state = value
    }
}

func synthetic() -> Session {
    var data = Session()
    for field in Vault.fields { data[field] = UUID().uuidString }
    data["expireTime"] = String(Int(Date().timeIntervalSince1970) + 600)
    return data
}

@MainActor
final class FakeCloud: Cloud {
    var error: Failure?
    var held = false
    var exchanges = 0
    var reads = 0
    var pending: CheckedContinuation<Void, Never>?
    var preflightError: Failure?
    var readError: Failure?
    func preflight() async throws {
        if let preflightError { throw preflightError }
    }
    var anonymous = false
    var started = false
    var scans: [URL] = []
    var polls: [URL] = []
    var resolved: [URL] = []
    var pairs: [(URL, URL)] = []
    var failResolution = false
    #if targetEnvironment(simulator)
    private let live = LiveCloud()
    var diagnostic: (String) -> Void = { _ in }
    #endif

    func start() async throws -> (URL, URL) {
        #if targetEnvironment(simulator)
        if anonymous {
            guard !started else { AuditStep.emit(.duplicate); throw Failure.unsafe }
            started = true
            AuditStep.emit(.begin)
            let pair = try await live.start()
            diagnostic(pair.0.host ?? "unknown")
            return pair
        }
        #endif
        let nonce = UUID().uuidString
        let scan = URL(string: BrowserEntry.origin + "/longPolling/login?ticket=" + nonce + "&x=%2B%3D")!
        let poll = URL(string: "https://lp.account.xiaomi.com/lp/" + nonce)!
        pairs.append((scan, poll))
        return (scan, poll)
    }

    func browserPage(for scan: URL) async throws -> URL {
        #if targetEnvironment(simulator)
        if anonymous {
            AuditStep.emit(.scanRequest)
            let page = try await live.browserPage(for: scan)
            AuditStep.emit(.safari)
            let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? Data().write(to: root.appendingPathComponent("page-validated"))
            return page
        }
        #endif
        scans.append(scan)
        let target = try Self.response(for: scan, mismatched: failResolution)
        resolved.append(target)
        return target
    }

    static func response(for scan: URL, mismatched: Bool = false) throws -> URL {
        let nested = mismatched ? UUID().uuidString : scan.absoluteString
        let encoded = nested.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let raw = BrowserEntry.origin + BrowserEntry.path + "?qs=" + encoded + "&opaque=%2b%2F%3d"
        let body = Data("&&&START&&&".utf8) + (try JSONSerialization.data(withJSONObject: ["code": 70016, "location": raw]))
        return try BrowserEntry.resolve(scan, status: 200, mime: "application/json", body: body)
    }
    func poll(_ url: URL) async throws -> JSON {
        #if targetEnvironment(simulator)
        if anonymous {
            // No live polling, approval, exchange or inventory in the anonymous audit.
            try await Task.sleep(for: .seconds(360))
            throw Failure.expired
        }
        #endif
        polls.append(url)
        if held { await withCheckedContinuation { pending = $0 } }
        if let error { throw error }
        return [:]
    }
    func release() {
        held = false
        pending?.resume()
        pending = nil
    }
    func exchange(_ reply: JSON, previous: Session?) async throws -> Session {
        exchanges += 1
        return synthetic()
    }
    func inspect(_ data: Session) async throws -> Counts {
        reads += 1
        if let readError { throw readError }
        return Counts(homes: 1, rooms: 2, devices: 3, pages: 2, values: 1)
    }
}
