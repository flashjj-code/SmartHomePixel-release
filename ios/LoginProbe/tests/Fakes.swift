import Foundation

// Test-only closed vocabulary. Do not accept raw text in the diagnostic sink.
enum AuditStep: String, CaseIterable {
    case begin, duplicate, serviceRedirect, addressRedirect, pollInvalid
    case serviceHTTP, addressHTTP, serviceDecode, addressDecode, addressServerError
    case serviceLocationMissing, serviceLocationInvalid
    case scanMissing, scanType, scanEmpty, scanProtocol, scanCharacters, scanParse
    case scanUserInfo, scanPort, scanFragment, scanEncoding, scanMalformedPath
    case scanUnknownRegion, scanOtherHost, scanPath, scanAuthorityOldOnly, scanAuthority
    case scanUnknown, scanAPIBase, scanAPIRegion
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

    static func responseFailure(_ status: Int, data: Data, service: Bool) -> Self? {
        if (300..<400).contains(status) { return service ? .serviceRedirect : .addressRedirect }
        if status != 200 { return service ? .serviceHTTP : .addressHTTP }
        guard let object = try? decode(data) else { return service ? .serviceDecode : .addressDecode }
        if service {
            guard let raw = object["location"] as? String else { return .serviceLocationMissing }
            guard let query = URLComponents(string: raw)?.percentEncodedQuery, !query.isEmpty else {
                return .serviceLocationInvalid
            }
        }
        return nil
    }

    static func pairFailure(_ pair: JSON) -> Self? {
        if (try? Route.scan.checked(pair["loginUrl"])) != nil {
            return (try? Route.poll.checked(pair["lp"])) == nil ? .pollInvalid : nil
        }
        if let code = number(pair["code"]), code != 0 { return .addressServerError }
        guard let raw = pair["loginUrl"] else { return .scanMissing }
        guard let text = raw as? String else { return .scanType }
        guard !text.isEmpty else { return .scanEmpty }
        guard text.hasPrefix("https://") else { return .scanProtocol }
        guard !text.contains("\\"), text.utf8.allSatisfy({ (33...126).contains($0) }) else { return .scanCharacters }
        guard let parts = URLComponents(string: text), let host = parts.host, let url = parts.url else { return .scanParse }
        if parts.user != nil || parts.password != nil { return .scanUserInfo }
        if parts.port != nil { return .scanPort }
        if parts.fragment != nil { return .scanFragment }
        if parts.percentEncodedPath.contains("%") || url.absoluteString != text { return .scanEncoding }
        if parts.path.contains("..") { return .scanMalformedPath }
        let base = Route.scan.rawValue
        let prefix = String(host.dropLast(base.count))
        let regional = host.hasSuffix(base) && prefix.range(of: #"^(ak|c[0-9]+)\.$"#, options: .regularExpression) != nil
        guard host == base || regional else {
            return host.hasSuffix("." + base) ? .scanUnknownRegion : .scanOtherHost
        }
        // At this point every check in the old build except the path has passed.
        if !text.hasPrefix("https://" + host + "/") {
            return parts.path == "/longPolling/login" ? .scanAuthorityOldOnly : .scanAuthority
        }
        if parts.path != "/longPolling/login" { return .scanPath }
        return .scanUnknown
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
    #endif

    func start() async throws -> (URL, URL) {
        #if targetEnvironment(simulator)
        if anonymous {
            guard !started else { AuditStep.emit(.duplicate); throw Failure.unsafe }
            started = true
            AuditStep.emit(.begin)
            let pair = try await live.start()
            AuditStep.emit(pair.0.host == Route.scan.rawValue ? .scanAPIBase : .scanAPIRegion)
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
