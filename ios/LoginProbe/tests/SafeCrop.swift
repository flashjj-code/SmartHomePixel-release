// This macOS helper only receives image bytes via stdin, after AX preflight.
// Only independently recognized static labels may leave memory.
import Foundation
import Vision
import ImageIO
import UniformTypeIdentifiers

let allowed = Set([
    "sign in", "signin", "log in", "login", "xiaomi account", "mi account",
    "password", "forgot password?", "forgot password", "create account", "sign up",
    "sign in with sms", "email/phone/xiaomi account", "email/phone/mi account",
    "terms of use", "privacy policy", "登录", "小米账号", "小米帐号", "密码", "忘记密码",
    "忘记密码？", "忘记密码?", "注册", "手机号登录", "短信登录", "验证码登录", "其他方式登录",
    "小米账号登录", "小米帐号登录", "邮箱/手机号码/小米ID".lowercased(), "隐私政策", "用户协议"
])
let actions = Set(["sign in", "signin", "log in", "login", "登录", "小米账号登录", "小米帐号登录"])

func strings(_ image: CGImage) throws -> [(String, CGRect)] {
    let text = VNRecognizeTextRequest()
    text.recognitionLevel = .accurate
    text.usesLanguageCorrection = false
    text.recognitionLanguages = ["en-US", "zh-Hans"]
    let codes = VNDetectBarcodesRequest()
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([text, codes])
    guard codes.results?.isEmpty == true else { throw CocoaError(.fileReadCorruptFile) }
    let width = CGFloat(image.width), height = CGFloat(image.height)
    return (text.results ?? []).compactMap { observation in
        guard let result = observation.topCandidates(1).first, result.confidence >= 0.6 else { return nil }
        let b = observation.boundingBox
        return (result.string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                CGRect(x: b.minX * width, y: (1 - b.maxY) * height,
                       width: b.width * width, height: b.height * height).integral)
    }
}

func verify() throws -> Bool {
    let data = FileHandle.standardInput.readDataToEndOfFile()
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          image.width == 1170, image.height == 2532 else { return false }
    if CommandLine.arguments.contains("--preflight") {
        // Compare the native region against this simulator's known empty-state
        // fixture. OCR of the actual Safari form is verified separately.
        guard let reference = CGImageSourceCreateWithData(
                try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments.last!)) as CFData, nil),
              let empty = CGImageSourceCreateImageAtIndex(reference, 0, nil) else { return false }
        func pixels(_ source: CGImage) -> [UInt8]? {
            guard let region = source.cropping(to: CGRect(x: 120, y: 820, width: 930, height: 840)),
                  let reduced = CGContext(data: nil, width: 310, height: 280, bitsPerComponent: 8,
                      bytesPerRow: 310, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
                  let storage = reduced.data else { return nil }
            reduced.interpolationQuality = .high
            reduced.draw(region, in: CGRect(x: 0, y: 0, width: 310, height: 280))
            return Array(UnsafeBufferPointer(start: storage.assumingMemoryBound(to: UInt8.self), count: 310 * 280))
        }
        guard let expected = pixels(empty), let current = pixels(image) else { return false }
        let ink = expected.indices.filter { expected[$0] < 185 }
        guard ink.count > 200 else { return false }
        return ink.filter { abs(Int(expected[$0]) - Int(current[$0])) < 40 }.count * 10 >= ink.count * 9
    }
    let readings = try strings(image)
    let all = readings.map { $0.0 }.joined(separator: " ")
    guard !["&&&", "70016", "ticket", "location", "_json", "qr code", "二维码", "扫码", "scan to"].contains(where: { all.contains($0) })
        else { return false }
    let w = image.width, h = image.height
    guard let canvas = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                 bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
    canvas.setFillColor(gray: 1, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: w, height: h))
    var copied = Set<String>()
    var bounds = CGRect.null
    for (label, box) in readings where allowed.contains(label) {
        guard box.minY > 210, box.maxY < 2290, box.height < 150, box.width < 900,
              let part = image.cropping(to: box) else { continue }
        let rect = CGRect(x: box.minX, y: CGFloat(h) - box.maxY, width: box.width, height: box.height)
        canvas.draw(part, in: rect)
        bounds = bounds.union(box)
        copied.insert(label)
    }
    guard copied.count >= 2, !copied.isDisjoint(with: actions),
          let safe = canvas.makeImage()?.cropping(to: bounds.insetBy(dx: -20, dy: -20)) else { return false }
    let final = Set(try strings(safe).map { $0.0 })
    guard final.isSubset(of: allowed), final.count >= 2, !final.isDisjoint(with: actions) else { return false }
    let bytes = NSMutableData()
    guard let output = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else { return false }
    CGImageDestinationAddImage(output, safe, nil)
    guard CGImageDestinationFinalize(output) else { return false }
    FileHandle.standardOutput.write(bytes as Data)
    return true
}

@main
struct SafeCrop {
    static func main() {
        if (try? verify()) != true { exit(1) }
    }
}
