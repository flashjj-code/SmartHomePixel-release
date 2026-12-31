import Foundation

typealias JSON = [String: Any]
typealias MijiaSession = [String: String]

enum MijiaFailure: String, Error {
    case invalid, identity, unsafe, rejected, disconnected, expired, auth, revoked, locked, signing, storage, cleanup, photo, denied, limited
    case forbidden, unexpectedResponse
}

// The transport could not establish whether an authenticated request got a reply.
struct MijiaIndeterminateConnection: Error {}

func decode(_ bytes: Data) throws -> JSON {
    let prefix = Data("&&&START&&&".utf8)
    let raw = bytes.starts(with: prefix) ? bytes.dropFirst(prefix.count) : bytes
    guard let result = (try? JSONSerialization.jsonObject(with: raw)) as? JSON else { throw MijiaFailure.invalid }
    return result
}

func number(_ value: Any?) -> Int? {
    guard let n = value as? NSNumber, String(cString: n.objCType) != "c",
          let i = Int(n.stringValue) ?? Int(exactly: n.doubleValue),
          NSNumber(value: i).compare(n) == .orderedSame else { return nil }
    return i
}

func identifier(_ value: Any?) throws -> String {
    guard let id = value as? String ?? number(value).map(String.init), !id.isEmpty,
          id.utf8.allSatisfy({ (33...126).contains($0) && $0 != 59 }) else { throw MijiaFailure.invalid }
    return id
}

enum Route: String {
    case scan = "account.xiaomi.com"
    case poll = "lp.account.xiaomi.com"
    case ticket = "sts.api.mijia.tech"

    func checked(_ input: Any?) throws -> URL {
        guard let text = input as? String, text.hasPrefix("https://"),
              !text.contains("\\"), text.utf8.allSatisfy({ (33...126).contains($0) }),
              let c = URLComponents(string: text), let host = c.host,
              c.user == nil, c.password == nil, c.port == nil, c.fragment == nil,
              !c.percentEncodedPath.contains("%"), !c.path.contains(".."),
              let url = c.url, url.absoluteString == text else { throw MijiaFailure.unsafe }
        let prefix = String(host.dropLast(rawValue.count))
        let regional = self != .ticket && host.hasSuffix(rawValue) &&
            prefix.range(of: #"^(ak|c[0-9]+)\.$"#, options: .regularExpression) != nil
        guard text.hasPrefix("https://" + host + "/"), host == rawValue || regional else { throw MijiaFailure.unsafe }
        switch self {
        case .scan: guard c.path == "/longPolling/login" else { throw MijiaFailure.unsafe }
        case .poll: guard c.path.hasPrefix("/lp/") else { throw MijiaFailure.unsafe }
        case .ticket:
            guard c.path == "/mijia/sts", c.query?.isEmpty == false else { throw MijiaFailure.unsafe }
        }
        return url
    }
}

enum ReadAPI: String, CaseIterable {
    case homes = "/v2/homeroom/gethome_merged"
    case devices = "/home/home_device_list"
    case properties = "/miotspec/prop/get"
}

func more(_ result: JSON) throws -> Bool {
    guard let value = result["has_more"] else { return false }
    if let i = number(value), [0, 1].contains(i) { return i == 1 }
    guard let n = value as? NSNumber, String(cString: n.objCType) == "c" else { throw MijiaFailure.invalid }
    return n.boolValue
}
