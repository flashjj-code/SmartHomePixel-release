import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

@MainActor
protocol Cloud {
    func preflight() async throws
    func start() async throws -> (URL, URL)
    func browserPage(for scan: URL) async throws -> URL
    func poll(_ url: URL) async throws -> JSON
    func exchange(_ reply: JSON, previous: Session?) async throws -> Session
    func inspect(_ data: Session) async throws -> Counts
}

func decode(_ bytes: Data) throws -> JSON {
    let prefix = Data("&&&START&&&".utf8)
    let raw = bytes.starts(with: prefix) ? bytes.dropFirst(prefix.count) : bytes
    guard let result = try JSONSerialization.jsonObject(with: raw) as? JSON else { throw Failure.invalid }
    return result
}

func session(_ reply: JSON, _ ticket: JSON, base: Session) throws -> Session {
    var data = base
    guard ticket["serviceToken"] != nil, reply["ssecurity"] != nil else { throw Failure.invalid }
    for source in [reply, ticket] {
        for key in Vault.fields where source[key] != nil && key != "ua" && key != "expireTime" {
            let value = try identifier(source[key])
            if ["userId", "cUserId", "deviceId"].contains(key), let old = data[key], value != old {
                throw Failure.identity
            }
            data[key] = value
        }
    }
    data["expireTime"] = String(Int(Date().timeIntervalSince1970) + 29 * 86400)
    guard Int(data["userId"] ?? "") != nil, Data(base64Encoded: data["ssecurity"] ?? "")?.isEmpty == false,
          Vault.fields.allSatisfy({ $0 == "pass_o" || data[$0] != nil }) else { throw Failure.invalid }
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

// The delegate cancels intentionally after examining the chain.
func checkChallenge(_ verified: Bool?, error: Error?) throws {
    if let code = (error as? URLError)?.code,
       [.timedOut, .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost].contains(code) {
        throw Failure.disconnected
    }
    guard let verified else { throw Failure.disconnected }
    guard verified else { throw Failure.trust }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

#if os(iOS)
import Security
// Negative control on the same server chain, without contacting another site.
private final class TrustCheck: NSObject, URLSessionDelegate, @unchecked Sendable {
    private(set) var verified: Bool?
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        defer { completionHandler(.cancelAuthenticationChallenge, nil) }
        guard let trust = challenge.protectionSpace.serverTrust else { return }
        guard SecTrustEvaluateWithError(trust, nil) else { verified = false; return }
        guard let chain = SecTrustCopyCertificateChain(trust) else { return }
        var bad: SecTrust?
        if SecTrustCreateWithCertificates(chain, SecPolicyCreateSSL(true, "mismatch.invalid" as CFString), &bad) == errSecSuccess,
           let bad { verified = !SecTrustEvaluateWithError(bad, nil) }
    }
}
#endif

@MainActor
final class LiveCloud: Cloud {
    private let account = "https://account.xiaomi.com"
    private let ua = "Android-12-7.0.0-Xiaomi-MIUI-MiHome-9.0.0"
    private var base = Session()

    private func config() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForResource = 130
        return c
    }

    func preflight() async throws {
        #if os(iOS)
        let check = TrustCheck()
        let c = config()
        c.timeoutIntervalForRequest = 12
        let client = URLSession(configuration: c, delegate: check, delegateQueue: .main)
        defer { client.invalidateAndCancel() }
        do { _ = try await client.data(from: URL(string: account)!) }
        catch { return try checkChallenge(check.verified, error: error) }
        try checkChallenge(check.verified, error: nil)
        #else
        throw Failure.disconnected
        #endif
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
        let client = URLSession(configuration: config(), delegate: NoRedirect(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let bytes: Data, response: URLResponse
        do { (bytes, response) = try await client.data(for: request) }
        catch URLError.timedOut { throw timeout == 125 ? Failure.expired : Failure.disconnected }
        catch { throw Failure.disconnected }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, bytes.count <= 16_777_216 else { throw Failure.invalid }
        #if targetEnvironment(simulator)
        if let stage = AuditStep.responseFailure(http.statusCode, data: bytes, service: url.path == "/pass/serviceLogin") {
            AuditStep.emit(stage)
            if stage == .addressDecode { throw Failure.invalid }
        }
        #endif
        if (300..<400).contains(http.statusCode) { throw Failure.unsafe }
        if http.statusCode == 401 && key != nil { throw Failure.auth }
        guard http.statusCode == 200 else { throw Failure.rejected }
        if let key {
            if bytes.first == 123 { return try decode(bytes) }
            guard let cipher = Data(base64Encoded: bytes) else { throw Failure.invalid }
            let plain = transform(cipher, key: key)
            #if os(iOS)
            if plain.starts(with: [31,139]) {
                var buffer = Data(count: 33_554_432)
                let size = buffer.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                    plain.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                        unpack(src.baseAddress, UInt32(src.count), dst.baseAddress, UInt32(dst.count))
                    }
                }
                guard size > 0 else { throw Failure.invalid }
                return try decode(buffer.prefix(Int(size)))
            }
            #endif
            return try decode(plain)
        }
        var result = (try? decode(bytes)) ?? JSON()
        if let fields = http.allHeaderFields as? [String: String] {
            for cookie in HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
                where Vault.fields.contains(cookie.name) && !cookie.value.isEmpty {
                if ["userId","cUserId"].contains(cookie.name), let old = result[cookie.name],
                   try identifier(old) != cookie.value { throw Failure.identity }
                result[cookie.name] = cookie.value
            }
        }
        return result
    }

    private func login(_ from: Session) async throws -> JSON {
        let keys = ["deviceId","pass_o","userId","cUserId","passToken"]
        let values = keys.compactMap { k in from[k].map { k + "=" + $0 } }
        let url = URL(string: account + "/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN")!
        return try await send(url, cookies: (["uLocale=zh_CN"] + values).joined(separator: "; "))
    }

    func start() async throws -> (URL, URL) {
        #if targetEnvironment(simulator)
        // The isolated UI check has no account, device ID, credentials or cookie jar.
        let reply = try await send(URL(string: account + "/pass/serviceLogin?_json=true&sid=mijia&_locale=zh_CN")!)
        #else
        base = ["ua": ua, "deviceId": String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16)).lowercased()]
        let reply = try await login(base)
        #endif
        guard let location = reply["location"] as? String,
              let query = URLComponents(string: location)?.percentEncodedQuery, !query.isEmpty,
              let url = URL(string: account + "/longPolling/loginUrl?" + query +
                "&theme=&bizDeviceType=&_hasLogo=false&_qrsize=240&_dc=" + String(Int(Date().timeIntervalSince1970 * 1000)))
            else { throw Failure.invalid }
        let pair = try await send(url)
        #if targetEnvironment(simulator)
        if let stage = AuditStep.pairFailure(pair) { AuditStep.emit(stage) }
        #endif
        return try (Route.scan.checked(pair["loginUrl"]), Route.poll.checked(pair["lp"]))
    }

    private func anonymous(_ url: URL, accept: String) async throws -> (HTTPURLResponse, Data) {
        try Task.checkCancellation()
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        let client = URLSession(configuration: config(), delegate: NoRedirect(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let response: URLResponse, bytes: Data
        do { (bytes, response) = try await client.data(for: request) }
        catch { throw Failure.disconnected }
        try Task.checkCancellation()
        #if targetEnvironment(simulator)
        if let result = response as? HTTPURLResponse,
           let stage = AuditStep.redirect(result.statusCode, at: accept == "text/html" ? .pageRedirect : .scanRedirect) {
            AuditStep.emit(stage)
        } else if response.url?.absoluteString != url.absoluteString {
            AuditStep.emit(accept == "text/html" ? .pageResponseMismatch : .scanResponseMismatch)
        }
        #endif
        guard let http = response as? HTTPURLResponse, http.url?.absoluteString == url.absoluteString,
              !(300..<400).contains(http.statusCode) else { throw Failure.unsafe }
        return (http, bytes)
    }

    func browserPage(for scan: URL) async throws -> URL {
        let api = try Route.scan.checked(scan.absoluteString)
        let (response, body) = try await anonymous(api, accept: "application/json")
        let target: URL
        do {
            target = try BrowserEntry.resolve(api, status: response.statusCode, mime: response.mimeType ?? "", body: body)
        } catch {
            #if targetEnvironment(simulator)
            AuditStep.emit(AuditStep.locationFailure(body, reason: error as? Failure ?? .invalid))
            #endif
            throw error
        }
        #if targetEnvironment(simulator)
        AuditStep.emit(.pageRequest)
        #endif
        let (page, document) = try await anonymous(target, accept: "text/html")
        do { try BrowserEntry.checkDocument(status: page.statusCode, mime: page.mimeType ?? "", body: document) }
        catch {
            #if targetEnvironment(simulator)
            AuditStep.emit(.pageNotHTML)
            #endif
            throw error
        }
        return target
    }

    func poll(_ url: URL) async throws -> JSON {
        try await send(Route.poll.checked(url.absoluteString), timeout: 125)
    }

    func exchange(_ reply: JSON, previous: Session?) async throws -> Session {
        var answer = reply
        if let previous { answer = try await login(previous) }
        guard number(answer["code"] ?? 0) == 0 else { throw Failure.rejected }
        guard answer["location"] != nil, answer["ssecurity"] != nil else { throw Failure.rejected }
        let ticket = try await send(Route.ticket.checked(answer["location"]))
        return try session(answer, ticket, base: previous ?? base)
    }

    func inspect(_ data: Session) async throws -> Counts {
        try await inventory { api, payload in
            #if canImport(CryptoKit)
            guard let secret = Data(base64Encoded: data["ssecurity"] ?? ""), !secret.isEmpty,
                  let user = data["cUserId"], let token = data["serviceToken"], let device = data["deviceId"]
                else { throw Failure.invalid }
            var nonce = Data((0..<8).map { _ in UInt8.random(in: 0...255) })
            var minute = UInt32(Date().timeIntervalSince1970 / 60).bigEndian
            withUnsafeBytes(of: &minute) { nonce.append(contentsOf: $0) }
            let key = Data(SHA256.hash(data: secret + nonce))
            let json = try JSONSerialization.data(withJSONObject: payload)
            func sign(_ fields: [String]) -> String {
                let parts = ["POST", api.rawValue] + fields + [key.base64EncodedString()]
                return Data(Insecure.SHA1.hash(data: Data(parts.joined(separator: "&").utf8))).base64EncodedString()
            }
            let hash = sign(["data=" + String(decoding: json, as: UTF8.self)])
            let encrypted = ["data=" + transform(json, key: key).base64EncodedString(),
                             "rc4_hash__=" + transform(Data(hash.utf8), key: key).base64EncodedString()]
            let fields = encrypted + ["signature=" + sign(encrypted), "ssecurity=" + secret.base64EncodedString(),
                                      "_nonce=" + nonce.base64EncodedString()]
            let form = fields.map { $0.replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: "/", with: "%2F") }
            let cookies = "cUserId=\(user); yetAnotherServiceToken=\(token); serviceToken=\(token); PassportDeviceId=\(device); countryCode=CN; locale=zh_CN; timezone_id=Asia/Shanghai"
            let url = URL(string: "https://api.mijia.tech/app" + api.rawValue)!
            let response = try await self.send(url, cookies: cookies, body: Data(form.joined(separator: "&").utf8), key: key)
            guard let code = number(response["code"]) else { throw Failure.invalid }
            if [401, 3, -704010000].contains(code) { throw Failure.auth }
            guard code == 0, let result = response["result"] else { throw Failure.rejected }
            return result
            #else
            throw Failure.invalid
            #endif
        }
    }
}
