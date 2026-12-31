import AVFoundation
import CoreImage
import CoreVideo

final class FrameRecorder {
    private static let width = 1280
    private static let height = 720
    private let queue = DispatchQueue(label: "smarthome.room.video", qos: .utility)
    private let pending = DispatchSemaphore(value: 1)
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let renderer = CIContext()
    private var first: TimeInterval?
    private var last: TimeInterval?
    private var failed = false
    private var stopped = false

    init(url: URL) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Self.width,
            AVVideoHeightKey: Self.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 1_200_000,
                AVVideoExpectedSourceFrameRateKey: 15
            ]
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.width,
            kCVPixelBufferHeightKey as String: Self.height
        ])
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
    }

    func submit(_ pixels: CVPixelBuffer, timestamp: TimeInterval) {
        guard pending.wait(timeout: .now()) == .success else { return }
        queue.async {
            defer { self.pending.signal() }
            self.append(pixels, timestamp: timestamp)
        }
    }

    private func append(_ pixels: CVPixelBuffer, timestamp: TimeInterval) {
        guard !failed, !stopped else { return }
        if let last, timestamp - last < 1.0 / 15 - 0.001 { return }
        if first == nil {
            guard writer.startWriting() else {
                failed = true
                return
            }
            first = timestamp
            writer.startSession(atSourceTime: .zero)
        }
        guard let first, input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        let width = CGFloat(Self.width)
        let height = CGFloat(Self.height)
        let scale = max(width / image.extent.width, height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let centered = scaled.transformed(by: CGAffineTransform(
            translationX: (width - scaled.extent.width) / 2,
            y: (height - scaled.extent.height) / 2))
        renderer.render(centered, to: buffer)
        let time = CMTime(seconds: timestamp - first, preferredTimescale: 60_000)
        failed = !adaptor.append(buffer, withPresentationTime: time)
        last = timestamp
    }

    func finish(_ completion: @escaping (Bool) -> Void) {
        queue.async {
            self.stopped = true
            guard !self.failed, self.last != nil, self.writer.status == .writing else {
                if self.writer.status == .writing { self.writer.cancelWriting() }
                completion(false)
                return
            }
            self.input.markAsFinished()
            self.writer.finishWriting { completion(self.writer.status == .completed) }
        }
    }

    func cancel() {
        queue.async {
            guard !self.stopped else { return }
            self.stopped = true
            if self.writer.status == .writing { self.writer.cancelWriting() }
        }
    }
}
