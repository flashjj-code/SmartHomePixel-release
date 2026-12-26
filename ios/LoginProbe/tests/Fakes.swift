import Foundation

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
    func get(_ name: String) throws -> String? { values[name] }
    func put(_ name: String, _ value: String?) throws {
        if name == broken { throw Failure.signing }
        values[name] = value
        #if targetEnvironment(simulator)
        if name == "active" { flags.set(value != nil, forKey: "occupied") }
        #endif
    }
    func marker() throws -> String? { state }
    func mark(_ value: String) throws { state = value }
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
    func start() async throws -> (URL, URL) {
        let url = URL(string: "https://example.invalid/" + UUID().uuidString)!
        return (url,url)
    }
    func poll(_ url: URL) async throws -> JSON {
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
