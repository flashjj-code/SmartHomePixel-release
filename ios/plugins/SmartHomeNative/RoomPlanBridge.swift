import ARKit
import AVFoundation
import Foundation
import RoomPlan
import UIKit
import simd

@available(iOS 16.0, *)
@objc(SHRoomPlanBridge)
public final class RoomPlanBridge: NSObject, RoomCaptureSessionDelegate, ARSessionDelegate {
    @objc public var event: ((String, NSArray) -> Void)?

    private struct Scan {
        let id: String
        let folder: URL
        let capture: RoomCaptureSession
        let recorder: FrameRecorder
        let shared: Bool
        var closed = false
        var finishing = false
        var lastYaw: Float?
        var yaw: Float = 0
        var minYaw: Float = 0
        var maxYaw: Float = 0
    }

    private var home = ""
    private var ar: ARSession?
    private var sharedCapture: RoomCaptureSession?
    private var active: Scan?
    private var rooms: [String: CapturedRoom] = [:]
    private var exports: [String: URL] = [:]
    private let work = DispatchQueue(label: "smarthome.room.geometry", qos: .utility)
    private var requestingPermission = false

    public override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(handleBackground),
            name: UIApplication.willResignActiveNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc public func checkCapability() -> NSDictionary {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            if !requestingPermission {
                requestingPermission = true
                AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                    DispatchQueue.main.async {
                        self?.requestingPermission = false
                        self?.event?("capability_changed", [allowed ? 0 : 1002])
                    }
                }
            }
            return ["supported": false, "code": 1006]
        default: return ["supported": false, "code": 1002]
        }
        guard RoomCaptureSession.isSupported else { return ["supported": false, "code": 1001] }
        return ["supported": true, "code": 0]
    }

    @objc(startRoomScan:room:share:)
    public func startRoomScan(_ homeID: String, room: String, share: Bool) -> Int {
        let capability = checkCapability()["code"] as? Int ?? 1001
        guard capability == 0 else { return capability }
        guard active == nil, Self.safeID(homeID), Self.safeID(room) else { return 1003 }
        if home != homeID || !share {
            resetShared()
            home = homeID
        }
        do {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("smarthome-room-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let recorder: FrameRecorder
            do {
                recorder = try FrameRecorder(url: folder.appendingPathComponent("room.mp4"))
            } catch {
                remove(folder)
                return 1005
            }
            let capture: RoomCaptureSession
            let shared: Bool
            if #available(iOS 17.0, *), share {
                if let existing = sharedCapture {
                    capture = existing
                } else {
                    let session = ARSession()
                    ar = session
                    capture = RoomCaptureSession(arSession: session)
                    sharedCapture = capture
                }
                shared = true
            } else {
                capture = RoomCaptureSession()
                shared = false
            }
            capture.delegate = self
            capture.arSession.delegateQueue = .main
            capture.arSession.delegate = self
            active = Scan(id: room, folder: folder, capture: capture, recorder: recorder, shared: shared)
            rooms.removeValue(forKey: room)
            if let previous = exports.removeValue(forKey: room) { remove(previous) }
            capture.run(configuration: RoomCaptureSession.Configuration())
            event?("scan_stage_changed", [room, 1, 0, 0, false])
            return 0
        } catch {
            return 1005
        }
    }

    @objc public func pauseAndAbortRoom() -> Int {
        guard let scan = active else { return 1003 }
        active = nil
        scan.capture.delegate = nil
        scan.capture.stop()
        resetShared()
        scan.recorder.cancel()
        remove(scan.folder)
        event?("scan_interrupted", [scan.id, 1003])
        return 0
    }

    @objc public func finishRoomScan() -> NSDictionary {
        guard var scan = active, scan.closed, !scan.finishing else { return ["code": 1003] }
        scan.finishing = true
        active = scan
        if #available(iOS 17.0, *), scan.shared {
            scan.capture.stop(pauseARSession: false)
        } else {
            scan.capture.stop()
        }
        return ["code": 0]
    }

    @objc private func handleBackground() {
        if active != nil {
            _ = pauseAndAbortRoom()
        } else {
            resetShared()
        }
    }

    public func sessionWasInterrupted(_ session: ARSession) {
        guard let scan = active, scan.capture.arSession === session else { return }
        _ = pauseAndAbortRoom()
    }

    public func session(_ session: ARSession, didFailWithError error: Error) {
        sessionWasInterrupted(session)
    }

    public func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard var scan = active, !scan.finishing, scan.capture.arSession === session else { return }
        scan.recorder.submit(frame.capturedImage, timestamp: frame.timestamp)
        let forward = frame.camera.transform.columns.2
        let yaw = atan2(forward.x, forward.z)
        if let previous = scan.lastYaw {
            let step = yaw - previous
            scan.yaw += atan2(sin(step), cos(step))
            scan.minYaw = min(scan.minYaw, scan.yaw)
            scan.maxYaw = max(scan.maxYaw, scan.yaw)
        }
        scan.lastYaw = yaw
        active = scan
    }

    public func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        DispatchQueue.main.async { [weak self, weak session] in
            guard let self, let session, var scan = self.active, scan.capture === session,
                  !scan.finishing else { return }
            let openings = room.doors.count + room.windows.count + room.openings.count
            let passageCount = room.doors.count + room.openings.count
            let closed = Self.closureError(room.walls) <= 0.15 &&
                (passageCount > 0 || scan.maxYaw - scan.minYaw >= 2 * .pi)
            scan.closed = closed
            self.active = scan
            let stage = closed ? 3 : (room.walls.count >= 2 ? 2 : 1)
            self.event?("scan_stage_changed", [scan.id, stage, room.walls.count, openings, closed])
        }
    }

    public func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        DispatchQueue.main.async { [weak self, weak session] in
            guard let self, let session, let scan = self.active, scan.capture === session else { return }
            if error != nil || !scan.finishing {
                _ = self.pauseAndAbortRoom()
                return
            }
            let finishVideo = { (success: Bool) in
                guard success else {
                    DispatchQueue.main.async { [weak self] in self?.fail(scan, code: 1005) }
                    return
                }
                self.work.async {
                    Task {
                        do {
                            let room = try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
                            let path = scan.folder.appendingPathComponent("room.json")
                            try Self.write(Self.geometry(id: scan.id, room: room), to: path)
                            DispatchQueue.main.async {
                                guard self.active?.folder == scan.folder else {
                                    self.remove(scan.folder)
                                    return
                                }
                                self.active = nil
                                if scan.shared { self.rooms[scan.id] = room }
                                self.exports[scan.id] = scan.folder
                                self.event?("room_exported", [scan.id, path.path,
                                    scan.folder.appendingPathComponent("room.mp4").path])
                            }
                        } catch {
                            DispatchQueue.main.async { [weak self] in self?.fail(scan, code: 1003) }
                        }
                    }
                }
            }
            scan.recorder.finish(finishVideo)
        }
    }

    @objc(buildMergedStructure:)
    public func buildMergedStructure(_ roomIDs: [String]) -> NSDictionary {
        guard active == nil else { return ["code": 1003] }
        guard #available(iOS 17.0, *) else { return fallback() }
        let input = roomIDs.compactMap { rooms[$0] }
        guard input.count >= 2, input.count == roomIDs.count else { return fallback() }
        let captureHome = home
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("capture_queue", isDirectory: true)
            .appendingPathComponent(captureHome, isDirectory: true)
        resetShared()
        work.async { [weak self] in
            Task {
                do {
                    guard input.allSatisfy({ Self.closureError($0.walls) <= 0.15 }) else {
                        DispatchQueue.main.async { _ = self?.fallback() }
                        return
                    }
                    let structure = try await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: input)
                    guard structure.rooms.count == input.count,
                          structure.rooms.allSatisfy({ Self.closureError($0.walls) <= 0.15 }) else {
                        DispatchQueue.main.async { _ = self?.fallback() }
                        return
                    }
                    let target = folder.appendingPathComponent("merged.json")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try Self.write(["unit": "cm", "home_id": captureHome,
                        "walls": structure.walls.map(Self.surface),
                        "doors": structure.doors.map(Self.surface),
                        "windows": structure.windows.map(Self.surface),
                        "openings": structure.openings.map(Self.surface)], to: target)
                    DispatchQueue.main.async { self?.event?("merge_completed", [target.path]) }
                } catch {
                    DispatchQueue.main.async { _ = self?.fallback() }
                }
            }
        }
        return ["code": 0]
    }

    private func fallback() -> NSDictionary {
        resetShared()
        event?("merge_fallback_single_rooms", [1004])
        return ["code": 1004]
    }

    private func resetShared() {
        ar?.pause()
        ar = nil
        sharedCapture = nil
        rooms.removeAll()
    }

    private func fail(_ scan: Scan, code: Int) {
        remove(scan.folder)
        guard active?.folder == scan.folder else { return }
        active = nil
        resetShared()
        event?("scan_interrupted", [scan.id, code])
    }

    private func remove(_ folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }

    private static func endpoints(_ surface: CapturedRoom.Surface) -> (SIMD3<Float>, SIMD3<Float>) {
        let half = surface.dimensions.x / 2
        let a = surface.transform * SIMD4<Float>(-half, 0, 0, 1)
        let b = surface.transform * SIMD4<Float>(half, 0, 0, 1)
        return (SIMD3(a.x, a.y, a.z), SIMD3(b.x, b.y, b.z))
    }

    private static func closureError(_ walls: [CapturedRoom.Surface]) -> Float {
        guard walls.count >= 3 else { return .infinity }
        func ground(_ p: SIMD3<Float>) -> SIMD2<Float> { SIMD2(p.x, p.z) }
        var edges = walls.map(endpoints).map { (ground($0.0), ground($0.1)) }
        let first = edges.removeFirst()
        var tail = first.1
        var largest: Float = 0
        var area = first.0.x * first.1.y - first.1.x * first.0.y
        while !edges.isEmpty {
            guard let index = edges.firstIndex(where: {
                min(simd_distance(tail, $0.0), simd_distance(tail, $0.1)) <= 0.15
            }) else { return .infinity }
            let edge = edges.remove(at: index)
            let reverse = simd_distance(tail, edge.1) < simd_distance(tail, edge.0)
            let a = reverse ? edge.1 : edge.0
            let b = reverse ? edge.0 : edge.1
            largest = max(largest, simd_distance(tail, a))
            area += a.x * b.y - b.x * a.y
            tail = b
        }
        guard abs(area) > 0.02 else { return .infinity }
        return max(largest, simd_distance(tail, first.0))
    }

    private static func surface(_ surface: CapturedRoom.Surface) -> [String: Any] {
        let (a, b) = endpoints(surface)
        func cm(_ meters: Float) -> Int { Int((meters * 100).rounded()) }
        return ["a": [cm(a.x), cm(a.z)], "b": [cm(b.x), cm(b.z)],
                "center_height_cm": cm(a.y), "height_cm": cm(surface.dimensions.y)]
    }

    private static func geometry(id: String, room: CapturedRoom) -> [String: Any] {
        ["room_id": id, "unit": "cm", "walls": room.walls.map(surface),
         "doors": room.doors.map(surface), "windows": room.windows.map(surface),
         "openings": room.openings.map(surface)]
    }

    private static func write(_ geometry: [String: Any], to url: URL) throws {
        let json = try JSONSerialization.data(withJSONObject: geometry, options: [.sortedKeys])
        try json.write(to: url, options: .atomic)
    }

    private static func safeID(_ value: String) -> Bool {
        let bytes = value.utf8
        return (1...64).contains(bytes.count) && bytes.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) ||
                (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }
}
