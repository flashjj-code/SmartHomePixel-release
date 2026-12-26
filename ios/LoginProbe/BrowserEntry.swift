import Foundation

// A scan payload is never a browser address. Only the anonymous response to
// that precise payload can nominate a page. Never rebuild the signed query.
enum BrowserEntry {
    static let origin = "https://account.xiaomi.com"
    static let path = "/fe/service/login"

    static func page(_ raw: String) throws -> URL {
        guard raw.hasPrefix(origin + path + "?"), raw.utf8.allSatisfy({ (33...126).contains($0) }),
              !raw.contains("\\"), let parts = URLComponents(string: raw),
              parts.scheme == "https", parts.host == "account.xiaomi.com",
              parts.port == nil, parts.user == nil, parts.password == nil, parts.fragment == nil,
              parts.percentEncodedPath == path, parts.percentEncodedQuery?.isEmpty == false,
              let url = parts.url, url.absoluteString.utf8.elementsEqual(raw.utf8) else { throw Failure.unsafe }
        return url
    }

    // Inspect a copy only. The server may nest a continuation in qs/callback.
    private static func bound(_ source: URL, _ page: URL) -> Bool {
        let keys = ["ticket", "qrticket", "qrid", "qrcode", "qrtoken", "uuid"]
        let values = URLComponents(url: source, resolvingAgainstBaseURL: false)?.queryItems?
            .filter { keys.contains($0.name.lowercased()) } ?? []
        guard values.count == 1, let item = values.first, let value = item.value,
              value.utf8.count >= 12, !value.contains("&"), !value.contains("#"),
              let query = URLComponents(url: page, resolvingAgainstBaseURL: false)?.percentEncodedQuery
            else { return false }
        let expected = item.name + "=" + value
        var copy = query
        for _ in 0..<7 {
            let fields = copy.split(whereSeparator: { $0 == "?" || $0 == "&" })
            if fields.contains(where: { $0.utf8.elementsEqual(expected.utf8) }) { return true }
            guard let next = copy.removingPercentEncoding, next != copy else { break }
            copy = next
        }
        return false
    }

    static func resolve(_ source: URL, status: Int, mime: String, body: Data) throws -> URL {
        _ = try Route.scan.checked(source.absoluteString)
        guard status == 200, body.count <= 262144,
              ["application/json", "text/plain", "text/html", "text/json", "application/javascript"].contains(mime),
              body.starts(with: Data("&&&START&&&".utf8)) || mime == "application/json",
              let object = try? decode(body), number(object["code"]) == 70016,
              object["sid"] == nil || object["sid"] as? String == "passport",
              let raw = object["location"] as? String else { throw Failure.invalid }
        let target = try page(raw)
        guard bound(source, target) else { throw Failure.unbound }
        return target
    }

    // This only rules out a non-page response. Actual controls are checked
    // separately in the simulator, after Safari renders the page.
    static func checkDocument(status: Int, mime: String, body: Data) throws {
        guard status == 200, mime == "text/html", body.count <= 4_194_304,
              let html = String(data: body, encoding: .utf8)?.lowercased()
                .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}"))),
              html.hasPrefix("<!doctype html") || html.hasPrefix("<html"),
              html.contains("<body"), html.contains("</html>"),
              !html.contains("&&&start&&&"), !html.contains("&amp;&amp;&amp;start"),
              !html.contains("<pre"), !html.contains("\"code\":70016"),
              html.contains("<script") || html.contains("<form") else { throw Failure.notPage }
    }
}
