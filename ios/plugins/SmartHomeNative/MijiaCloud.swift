import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

func mergedMijiaSession(_ reply: JSON, _ ticket: JSON, base: MijiaSession) throws -> MijiaSession {
    var data = base
    guard ticket["serviceToken"] != nil, reply["ssecurity"] != nil else { throw MijiaFailure.invalid }
    data["serviceToken"] = nil
    data["ssecurity"] = nil
    data["pass_o"] = nil
    for source in [reply, ticket] {
        for key in MijiaVault.fields where source[key] != nil && key != "ua" && key != "expireTime" {
            let value = try identifier(source[key])
            if ["userId", "cUserId", "deviceId"].contains(key), let old = data[key], value != old {
                throw MijiaFailure.identity
            }
            data[key] = value
        }
    }
    data["expireTime"] = String(Int(Date().timeIntervalSince1970) + 29 * 86400)
    guard Int(data["userId"] ?? "") != nil, Data(base64Encoded: data["ssecurity"] ?? "")?.isEmpty == false,
          MijiaVault.fields.allSatisfy({ $0 == "pass_o" || data[$0] != nil }) else { throw MijiaFailure.invalid }
    return data
}

// Same wire format as CloudMiotTransport.query. Each field starts a fresh stream.
func transform(_ input: Data, key: Data) -> Data {
    var box = Array(0...255), j = 0
    for i in 0..<256 {
        j = (j + box[i] + Int(key[i % key.count])) & 255
        box.swapAt(i, j)
    }
    j = 0
    var output = input
    for n in 0..<(input.count + 1024) {
        let i = (n + 1) & 255
        j = (j + box[i]) & 255
        box.swapAt(i, j)
        if n >= 1024 { output[n-1024] ^= UInt8(box[(box[i] + box[j]) & 255]) }
    }
    return output
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor
final class MijiaCloud: MijiaPropertyTransport {
    private let account = "https://account.xiaomi.com"
    private let ua = "Android-12-7.0.0-Xiaomi-MIUI-MiHome-9.0.0"

    private func config() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForResource = 130
        return c
    }

    private func send(_ url: URL, cookies: String = "", body: Data? = nil,
                      timeout: Double = 12, key: Data? = nil) async throws -> JSON {
        try Task.checkCancellation()
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(ua, forHTTPHeaderField: "User-Agent")
        if !cookies.isEmpty { request.setValue(cookies, forHTTPHeaderField: "Cookie") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.setValue("ENCRYPT-RC4", forHTTPHeaderField: "miot-encrypt-algorithm")
            request.setValue("PROTOCAL-HTTP2", forHTTPHeaderField: "x-xiaomi-protocal-flag-cli")
        }
        let configuration = config()
        if timeout == 7.5 { configuration.timeoutIntervalForResource = timeout }
        let client = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let bytes: Data, response: URLResponse
        do { (bytes, response) = try await client.data(for: request) }
        catch URLError.notConnectedToInternet { throw MijiaFailure.disconnected }
        catch URLError.timedOut where timeout == 125 { throw MijiaFailure.expired }
        catch {
            if key != nil { throw MijiaIndeterminateConnection() }
            throw MijiaFailure.disconnected
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, bytes.count <= 16_777_216 else { throw MijiaFailure.invalid }
        if (300..<400).contains(http.statusCode) { throw MijiaFailure.unsafe }
        if http.statusCode == 429 { throw MijiaFailure.limited }
        if http.statusCode == 401 && key != nil { throw MijiaFailure.auth }
        if http.statusCode == 403 { throw MijiaFailure.forbidden }
        if (500..<600).contains(http.statusCode) { throw MijiaFailure.disconnected }
        if (400..<500).contains(http.statusCode) { throw MijiaFailure.rejected }
        guard http.statusCode == 200 else { throw MijiaFailure.unexpectedResponse }
        if let key {
            if bytes.first == 123 { return try decode(bytes) }
            guard let cipher = Data(base64Encoded: bytes) else { throw MijiaFailure.invalid }
            let plain = transform(cipher, key: key)
            #if os(iOS)
            if plain.starts(with: [31,139]) {
                var buffer = Data(count: 33_554_432)
                let size = buffer.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                    plain.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                        unpack(src.baseAddress, UInt32(src.count), dst.baseAddress, UInt32(dst.count))
                    }
                }
                guard size > 0 else { throw MijiaFailure.invalid }
                return try decode(buffer.prefix(Int(size)))
            }
            #endif
            return try decode(plain)
        }
        var result = (try? decode(bytes)) ?? JSON()
        if let fields = http.allHeaderFields as? [String: String] {
            for cookie in HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
                where MijiaVault.fields.contains(cookie.name) && !cookie.value.isEmpty {
                if ["userId","cUserId"].contains(cookie.name), let old = result[cookie.name],
                   try identifier(old) != cookie.value { throw MijiaFailure.identity }
                result[cookie.name] = cookie.value
            }
        }
        return result
    }

    private func login(_ from: MijiaSession) async throws -> JSON {
        let keys = ["deviceId","pass_o","userId","cUserId","passToken"]
        let values = keys.compactMap { k in from[k].map { k + "=" + $0 } }
        let url = URL(string: account + "/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN")!
        return try await send(url, cookies: (["uLocale=zh_CN"] + values).joined(separator: "; "))
    }

    func start() async throws -> MijiaTicket {
        let hex = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let base = ["ua": ua, "deviceId": String(hex.prefix(16))]
        let reply = try await login(base)
        guard let location = reply["location"] as? String,
              let query = URLComponents(string: location)?.percentEncodedQuery, !query.isEmpty,
              let url = URL(string: account + "/longPolling/loginUrl?" + query +
                "&theme=&bizDeviceType=&_hasLogo=false&_qrsize=240&_dc=" + String(Int(Date().timeIntervalSince1970 * 1000)))
            else { throw MijiaFailure.invalid }
        let pair = try await send(url)
        return try MijiaTicket(qr: Route.scan.checked(pair["loginUrl"]), poll: Route.poll.checked(pair["lp"]), base: base)
    }

    func poll(_ url: URL) async throws -> JSON {
        try await send(Route.poll.checked(url.absoluteString), timeout: 125)
    }

    func renew(_ previous: MijiaSession) async throws -> MijiaSession {
        try await renew(previous, beforeTicket: {})
    }

    func renew(_ previous: MijiaSession, beforeTicket: () throws -> Void) async throws -> MijiaSession {
        let reply = try await login(previous)
        return try await exchange(reply, base: previous, beforeTicket: beforeTicket)
    }

    func exchange(_ answer: JSON, base: MijiaSession) async throws -> MijiaSession {
        try await exchange(answer, base: base, beforeTicket: {})
    }

    private func exchange(_ answer: JSON, base: MijiaSession,
                          beforeTicket: () throws -> Void) async throws -> MijiaSession {
        guard number(answer["code"] ?? 0) == 0 else { throw MijiaFailure.rejected }
        guard answer["location"] != nil, answer["ssecurity"] != nil else { throw MijiaFailure.rejected }
        try beforeTicket()
        let ticket = try await send(Route.ticket.checked(answer["location"]))
        return try mergedMijiaSession(answer, ticket, base: base)
    }

    func read(_ api: ReadAPI, _ payload: JSON, session data: MijiaSession) async throws -> Any {
        let response = try await request(api.rawValue, payload, session: data)
        guard let code = number(response["code"]) else { throw MijiaFailure.invalid }
        if code == 429 { throw MijiaFailure.limited }
        if [401, 3, -704010000].contains(code) { throw MijiaFailure.auth }
        if code == 403 { throw MijiaFailure.forbidden }
        if (500..<600).contains(code) { throw MijiaFailure.disconnected }
        if (400..<500).contains(code) { throw MijiaFailure.rejected }
        guard code == 0 else { throw MijiaFailure.unexpectedResponse }
        guard let result = response["result"] else { throw MijiaFailure.invalid }
        if api == .properties, let source = response["datasource"],
           ![0,1,2].contains(number(source) ?? -1) { throw MijiaFailure.invalid }
        return result
    }

    func submit(_ delivery: MijiaDelivery, session: MijiaSession) async throws -> JSON {
        let body = try delivery.consume(session)
        let reply = try await request(delivery.isAction ? "/miotspec/action" : "/miotspec/prop/set", body, session: session)
        guard let code = number(reply["code"]) else { throw MijiaFailure.invalid }
        if let error = MijiaWriteResult.requestFailure(code) { throw error }
        return reply
    }

    private func request(_ path: String, _ payload: JSON, session data: MijiaSession) async throws -> JSON {
        #if canImport(CryptoKit)
        guard let secret = Data(base64Encoded: data["ssecurity"] ?? ""), !secret.isEmpty,
              let user = data["cUserId"], let token = data["serviceToken"], let device = data["deviceId"]
            else { throw MijiaFailure.invalid }
        var nonce = Data((0..<8).map { _ in UInt8.random(in: 0...255) })
        var minute = UInt32(Date().timeIntervalSince1970 / 60).bigEndian
        withUnsafeBytes(of: &minute) { nonce.append(contentsOf: $0) }
        let key = Data(SHA256.hash(data: secret + nonce))
        let json = try JSONSerialization.data(withJSONObject: payload)
        func sign(_ fields: [String]) -> String {
            let parts = ["POST", path] + fields + [key.base64EncodedString()]
            return Data(Insecure.SHA1.hash(data: Data(parts.joined(separator: "&").utf8))).base64EncodedString()
        }
        let hash = sign(["data=" + String(decoding: json, as: UTF8.self)])
        let encrypted = ["data=" + transform(json, key: key).base64EncodedString(),
                         "rc4_hash__=" + transform(Data(hash.utf8), key: key).base64EncodedString()]
        let fields = encrypted + ["signature=" + sign(encrypted), "ssecurity=" + secret.base64EncodedString(),
                                  "_nonce=" + nonce.base64EncodedString()]
        let form = fields.map { $0.replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: "/", with: "%2F") }
        let cookies = "cUserId=\(user); yetAnotherServiceToken=\(token); serviceToken=\(token); PassportDeviceId=\(device); countryCode=CN; locale=zh_CN; timezone_id=Asia/Shanghai"
        let url = URL(string: "https://api.mijia.tech/app" + path)!
        return try await self.send(url, cookies: cookies, body: Data(form.joined(separator: "&").utf8),
                                   timeout: path.hasPrefix("/miotspec/") ? 7.5 : 12, key: key)
        #else
        throw MijiaFailure.invalid
        #endif
    }
}
