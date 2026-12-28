import SwiftUI
import XCTest

final class MijiaDeviceRowTests: XCTestCase {
    // Render the production row on transparent pixels, with no card or shadow behind it.
    @MainActor private func sample(_ power: Bool?, status: String? = nil,
                                   online: Bool? = true) throws -> (dot: [UInt8]?, nameX: Int) {
        let device = MijiaDevice(id: "sample", name: "示例设备", model: nil, specType: nil,
                                 parentID: nil, roomID: nil, online: online, powered: power)
        let row = MijiaView.deviceRow(device, status: status)
            .frame(width: 320, height: 52)
            .environment(\.layoutDirection, .leftToRight)
        let renderer = ImageRenderer(content: row)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        guard image.width == 320, image.height == 52 else {
            XCTFail("Unexpected device row size")
            return (nil, -1)
        }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return try withExtendedLifetime(context) {
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            func painted(_ x: Int) -> Bool {
                (0..<image.height).contains { bytes[($0 * image.width + x) * 4 + 3] != 0 }
            }
            // 12 pt inset, 10 pt indicator, 10 pt gap. Check the whole slot including its outline.
            let nameX = try XCTUnwrap((25..<80).first(where: painted))
            let center = (image.height / 2 * image.width + 17) * 4
            let rgb = (0..<3).map { bytes[center + $0] }
            return ((0..<25).contains(where: painted) ? rgb : nil, nameX)
        }
    }

    @MainActor func testPowerIndicatorAndNameAlignment() throws {
        let on = try sample(true)
        let off = try sample(false)
        let unread = try sample(nil)
        let offline = try sample(nil, online: false)
        let unknown = try sample(true, status: MijiaCopy.unknown)
        XCTAssertEqual(on.dot, [165, 98, 29])
        XCTAssertEqual(off.dot, [217, 204, 182])
        XCTAssertNil(unread.dot)
        XCTAssertNil(offline.dot)
        XCTAssertNil(unknown.dot)
        XCTAssertTrue((31...35).contains(on.nameX))
        for row in [off, unread, offline, unknown] {
            XCTAssertEqual(row.nameX, on.nameX)
        }
    }
}
