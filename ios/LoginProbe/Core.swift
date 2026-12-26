import Foundation


typealias JSON = [String: Any]
typealias Session = [String: String]

enum Failure: String, Error {
    case unbound = "无法核对本次登录"
    case notPage = "未返回登录页面"
    case unsafe = "地址异常，停止验证"
    case invalid = "响应异常"
    case identity = "身份冲突，停止验证"
    case rejected = "请求被拒绝"
    case disconnected = "连接中断，请重新开始"
    case expired = "等待超时"
    case auth = "登录失效"
    case empty = "暂无可读灯"
    case locked = "请解锁后重试"
    case signing = "请检查签名权限"
    case storage = "本机存储失败"
    case cleanup = "清理未完成"
    case photo = "未保存登录码"
    case trust = "证书检查失败"
}

func number(_ value: Any?) -> Int? {
    guard let n = value as? NSNumber, String(cString: n.objCType) != "c",
          let i = Int(n.stringValue) ?? Int(exactly: n.doubleValue),
          NSNumber(value: i).compare(n) == .orderedSame else { return nil }
    return i
}

func identifier(_ value: Any?) throws -> String {
    guard let id = value as? String ?? number(value).map(String.init), !id.isEmpty,
          id.utf8.allSatisfy({ (33...126).contains($0) && $0 != 59 }) else { throw Failure.invalid }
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
              let url = c.url, url.absoluteString == text else { throw Failure.unsafe }
        let prefix = String(host.dropLast(rawValue.count))
        let regional = self != .ticket && host.hasSuffix(rawValue) &&
            prefix.range(of: #"^(ak|c[0-9]+)\.$"#, options: .regularExpression) != nil
        guard text.hasPrefix("https://" + host + "/"), host == rawValue || regional else { throw Failure.unsafe }
        switch self {
        case .scan: guard c.path == "/longPolling/login" else { throw Failure.unsafe }
        case .poll: guard c.path.hasPrefix("/lp/") else { throw Failure.unsafe }
        case .ticket:
            guard c.path == "/mijia/sts", c.query?.isEmpty == false else { throw Failure.unsafe }
        }
        return url
    }
}

enum ReadAPI: String, CaseIterable {
    case homes = "/v2/homeroom/gethome_merged"
    case devices = "/home/home_device_list"
    case properties = "/miotspec/prop/get"
}

struct Counts {
    var homes = 0, rooms = 0, devices = 0, pages = 0, values = 0
    var summary: String {
        "\(homes) 家 · \(rooms) 房 · \(devices) 台\n\(pages) 页 · 读到 \(values) 项"
    }
}

func more(_ result: JSON) throws -> Bool {
    guard let value = result["has_more"] else { return false }
    if let i = number(value), [0, 1].contains(i) { return i == 1 }
    guard let n = value as? NSNumber, String(cString: n.objCType) == "c" else { throw Failure.invalid }
    return n.boolValue
}

@MainActor
func inventory(_ query: (ReadAPI, JSON) async throws -> Any) async throws -> Counts {
    let result = try await query(.homes, ["fg": true, "fetch_share": true, "fetch_share_dev": true,
        "fetch_cariot": true, "limit": 300, "app_ver": 7, "plat_form": 0])
    guard let root = result as? JSON, try !more(root), let homes = root["homelist"] as? [JSON]
        else { throw Failure.invalid }
    var counts = Counts()
    var families = Set<Int>(), sampled = Set<String>()
    var sample = [JSON]()
    for home in homes {
        guard let id = Int(try identifier(home["id"])), let owner = Int(try identifier(home["uid"])),
              families.insert(id).inserted, let rooms = (home["roomlist"] ?? [JSON]()) as? [JSON]
            else { throw Failure.identity }
        var roomIDs = Set<String>()
        for room in rooms {
            guard try roomIDs.insert(identifier(room["id"])).inserted else { throw Failure.identity }
        }
        counts.homes += 1
        counts.rooms += rooms.count
        var cursor = "", visited = Set<String>(), devices = Set<String>()
        repeat {
            try Task.checkCancellation()
            guard visited.count < 100, visited.insert(cursor).inserted else { throw Failure.invalid }
            let page = try await query(.devices, ["home_owner": owner, "home_id": id, "limit": 100,
                "start_did": cursor, "get_split_device": true, "support_smart_home": true,
                "get_cariot_device": true, "get_third_device": true])
            guard let data = page as? JSON, let rows = data["device_info"] as? [JSON] else { throw Failure.invalid }
            counts.pages += 1
            for row in rows {
                let did = try identifier(row["did"])
                guard try identifier(row["home_id"] ?? id) == String(id) else { throw Failure.identity }
                guard devices.insert(did).inserted else { continue }
                counts.devices += 1
                let lamps = ["cuco.light.sl4", "devcea.light.ls2302", "devcea.light.ls2304"]
                if sample.count < 3, lamps.contains(row["model"] as? String ?? ""), row["isOnline"] as? Bool != false, sampled.insert(did).inserted {
                    sample.append(["did": did, "siid": 2, "piid": 1])
                }
            }
            if try !more(data) { break }
            cursor = try identifier(data["max_did"])
        } while true
    }
    guard !sample.isEmpty else { throw Failure.empty }
    try Task.checkCancellation()
    let answer = try await query(.properties, ["params": sample])
    guard let rows = answer as? [JSON], rows.count == sample.count else { throw Failure.invalid }
    var expected = Set(sample.compactMap { $0["did"] as? String })
    for row in rows {
        guard try expected.remove(identifier(row["did"])) != nil, number(row["siid"]) == 2,
              number(row["piid"]) == 1, let code = number(row["code"]) else { throw Failure.identity }
        if code == 0, let value = row["value"] as? NSNumber,
           String(cString: value.objCType) == "c" || [0, 1].contains(number(value) ?? -1) {
            counts.values += 1
        }
    }
    guard counts.values > 0 else { throw Failure.empty }
    return counts
}

struct Round {
    private(set) var id = UUID()
    private var deadline: ContinuousClock.Instant?
    private var consumed = false

    mutating func invalidate() { self = Round() }
    mutating func beginWait() { deadline = .now + .seconds(125) }
    func check(_ expected: UUID) throws {
        guard id == expected, !Task.isCancelled else { throw CancellationError() }
        if let deadline, !consumed, deadline <= .now { throw Failure.expired }
    }
    mutating func consume(_ expected: UUID) throws {
        try check(expected)
        guard !consumed, deadline != nil else { throw Failure.invalid }
        consumed = true
    }
}
