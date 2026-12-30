import ARKit
import AVFoundation
import Foundation
import RoomPlan
import UIKit
import simd

/// 关掉 RoomCaptureView 结束后的自带后处理：成品由我们用 RoomBuilder 生成一次就够了。
/// 苹果没写明返回 false 后 captureSession 的 didEndWith 是否照常调用，所以这里拿到的原始数据也交出去兜底。
@available(iOS 16.0, *)
@objc(SHSkipPostProcessing)
final class SkipPostProcessing: NSObject, RoomCaptureViewDelegate {
    var received: ((CapturedRoomData) -> Void)?
    override init() { super.init() }
    required init?(coder: NSCoder) { super.init() }
    func encode(with coder: NSCoder) {}
    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        if error == nil { received?(roomDataForProcessing) }
        return false
    }
}

@available(iOS 16.0, *)
@objc(SHRoomPlanBridge)
public final class RoomPlanBridge: NSObject, RoomCaptureSessionDelegate {
    @objc public var event: ((String, NSArray) -> Void)?

    private struct Scan {
        let id: String
        let folder: URL
        // 模拟器替身没有会话和录像。
        let view: UIView
        let capture: RoomCaptureSession?
        let recorder: FrameRecorder?
        var viewDelegate: SkipPostProcessing?
        var saving = false
        var closed = false
        var walls = 0
        var finishing = false
        var lastYaw: Float?
        var yaw: Float = 0
        var minYaw: Float = 0
        var maxYaw: Float = 0
    }

    private var active: Scan?
    // 画面帧从 currentFrame 读，全程不碰 ARSession.delegate（RoomPlan 靠它收数据）。
    // 超过这么久没有新画面就当作相机被打断。
    private static let stallSeconds: CFTimeInterval = 4
    private var standInFrozen = false
    private var standInStalled = false
    private var standInDelay = 0.3
    private var overlay: RoomScanOverlay?
    private var ticker: CADisplayLink?
    private var lastTimestamp: TimeInterval = 0
    private var lastFrameAt: CFTimeInterval = 0
    private var savedAt: CFTimeInterval = 0
    private var startedAt: CFTimeInterval = 0
    private var instructionHint = 0
    private var hint = 0
    private var diagnostics: [String: Any] = [:]
    private static let diagnosticsKey = "smarthome.scan.diagnostics"
    private var exports: [String: URL] = [:]
    private let work = DispatchQueue(label: "smarthome.room.geometry", qos: .utility)
    private var requestingPermission = false

    public override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(handleBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    #if targetEnvironment(simulator)
    private static let standIn = ProcessInfo.processInfo.environment["SMARTHOME_SCAN_STANDIN"] == "1"
    #else
    private static let standIn = false
    #endif

    @objc public func checkCapability() -> NSDictionary {
        if Self.standIn { return ["supported": true, "code": 0] }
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
        guard let window = Self.keyWindow() else { return 1005 }
        do {
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("smarthome-room-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var scan: Scan
            if Self.standIn {
                #if targetEnvironment(simulator)
                scan = Scan(id: room, folder: folder, view: RoomScanStandIn(frame: window.bounds),
                            capture: nil, recorder: nil)
                #else
                return 1001
                #endif
            } else {
                let recorder: FrameRecorder
                do {
                    recorder = try FrameRecorder(url: folder.appendingPathComponent("room.mp4"))
                } catch {
                    remove(folder)
                    return 1005
                }
                // 每间房一个新视图和新会话：结束时相机随之停下，清单页不耗电、不和扫码抢相机。
                let view = RoomCaptureView(frame: window.bounds)
                view.captureSession.delegate = self
                let viewDelegate = SkipPostProcessing()
                view.delegate = viewDelegate
                scan = Scan(id: room, folder: folder, view: view, capture: view.captureSession,
                            recorder: recorder)
                scan.viewDelegate = viewDelegate
                viewDelegate.received = { [weak self] data in
                    DispatchQueue.main.async {
                        guard let self, let current = self.active, current.folder == folder,
                              current.finishing else { return }
                        self.save(data, source: "视图代理")
                    }
                }
            }
            if let previous = exports.removeValue(forKey: room) { remove(previous) }
            active = scan
            show(scan.view, in: window)
            diagnostics = ["ios": UIDevice.current.systemVersion, "model": Self.machine(), "state": "正在拍摄",
                "started": Self.clock(), "seconds": 0, "frames": 0, "updates": 0, "instructions": 0,
                "walls": 0, "openings": 0, "tracking": "无", "interruptions": 0, "source": "无", "last_error": "无"]
            saveDiagnostics()
            scan.capture?.run(configuration: RoomCaptureSession.Configuration())
            event?("scan_stage_changed", [room, 1, 0, 0, false])
            return 0
        } catch {
            return 1005
        }
    }

    private func show(_ camera: UIView, in window: UIWindow) {
        hideOverlay()
        let view = RoomScanOverlay(camera: camera)
        view.frame = window.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.action = { [weak self] name in self?.event?("overlay_action", [name]) }
        window.addSubview(view)
        overlay = view
        instructionHint = 0
        hint = 0
        standInFrozen = false
        standInStalled = false
        lastTimestamp = 0
        startedAt = CACurrentMediaTime()
        lastFrameAt = startedAt
        savedAt = startedAt
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFramesPerSecond = 30
        link.add(to: .main, forMode: .common)
        ticker = link
    }

    private func hideOverlay() {
        ticker?.invalidate()
        ticker = nil
        overlay?.removeFromSuperview()
        overlay = nil
    }

    private func frameArrived(_ now: CFTimeInterval) {
        lastFrameAt = now
        count("frames")
    }

    private func isStalled(_ now: CFTimeInterval) -> Bool { now - lastFrameAt > Self.stallSeconds }

    @objc private func tick() {
        guard var scan = active, !scan.finishing else { return }
        let now = CACurrentMediaTime()
        guard let capture = scan.capture else {
            #if targetEnvironment(simulator)
            // 替身没有相机：没被冻结就算来了新画面，停顿判断和真机走同一段。
            if !standInFrozen {
                frameArrived(now)
                if standInStalled {
                    standInStalled = false
                    setHint(0, room: scan.id)
                }
            } else if isStalled(now) {
                standInStalled = true
                setHint(7, room: scan.id)
            }
            #endif
            return
        }
        var next = instructionHint
        if let frame = capture.arSession.currentFrame, frame.timestamp != lastTimestamp {
            lastTimestamp = frame.timestamp
            frameArrived(now)
            scan.recorder?.submit(frame.capturedImage, timestamp: frame.timestamp)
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
            var tracking = "正常"
            switch frame.camera.trackingState {
            case .normal:
                break
            case .notAvailable:
                tracking = "不可用"
                next = 6
            case .limited(let reason):
                switch reason {
                case .initializing: tracking = "初始化中"
                case .relocalizing: tracking = "重新定位"; next = 6
                case .excessiveMotion: tracking = "移动过快"; next = 3
                case .insufficientFeatures: tracking = "特征不足"; next = 5
                @unknown default: tracking = "受限"; next = 6
                }
            }
            if next == 0 || next == 5, let light = frame.lightEstimate, light.ambientIntensity < 150 { next = 4 }
            // 刚开始的几秒跟踪还没建立，不当作丢失。
            if next == 6, now - startedAt < 4 { next = instructionHint }
            diagnostics["tracking"] = tracking
        } else if isStalled(now) {
            next = 7
        } else {
            next = hint
        }
        setHint(next, room: scan.id)
        if now - savedAt > 2 {
            savedAt = now
            saveDiagnostics()
        }
    }

    private func setHint(_ value: Int, room: String) {
        guard value != hint else { return }
        hint = value
        if value == 7 { count("interruptions"); saveDiagnostics() }
        event?("scan_hint", [room, value])
    }

    @objc(setScanOverlay:message:primary:enabled:secondary:)
    public func setScanOverlay(_ title: String, message: String, primary: String, enabled: Bool, secondary: String) {
        overlay?.update(title: title, text: message, primaryText: primary, enabled: enabled, secondaryText: secondary)
    }

    @objc public func scanDiagnostics() -> NSDictionary {
        if active != nil { saveDiagnostics() }
        return (UserDefaults.standard.dictionary(forKey: Self.diagnosticsKey) ?? [
            "ios": UIDevice.current.systemVersion, "model": Self.machine(), "state": "还没有拍摄过"]) as NSDictionary
    }

    private func count(_ key: String) {
        diagnostics[key] = (diagnostics[key] as? Int ?? 0) + 1
    }

    private func saveDiagnostics() {
        guard !diagnostics.isEmpty else { return }
        diagnostics["seconds"] = Int(CACurrentMediaTime() - startedAt)
        UserDefaults.standard.set(diagnostics, forKey: Self.diagnosticsKey)
    }

    private func record(state: String, error: String? = nil) {
        guard !diagnostics.isEmpty else { return }
        diagnostics["state"] = state
        if let error { diagnostics["last_error"] = error }
        saveDiagnostics()
    }

    @objc public func pauseAndAbortRoom() -> Int {
        guard active != nil else { return 1003 }
        abort(code: 1003, state: "已暂停或中断")
        return 0
    }

    private func abort(code: Int, state: String, error: String? = nil) {
        guard let scan = active else { return }
        record(state: state, error: error)
        active = nil
        scan.capture?.delegate = nil
        // 保存中的会话已经停过了。
        if !scan.finishing { scan.capture?.stop() }
        hideOverlay()
        scan.recorder?.cancel()
        remove(scan.folder)
        event?("scan_interrupted", [scan.id, code])
    }

    @objc public func finishRoomScan() -> NSDictionary {
        guard var scan = active, scan.closed || scan.walls >= 2, !scan.finishing else { return ["code": 1003] }
        scan.finishing = true
        active = scan
        record(state: "正在保存")
        // stop() 默认连 ARSession 一起暂停。
        scan.capture?.stop()
        hideOverlay()
        #if targetEnvironment(simulator)
        if scan.capture == nil { exportStandIn(scan) }
        #endif
        return ["code": 0]
    }

    // 只有真正进后台才中断；控制中心、来电横幅等交给中断回调。已经在保存的让它存完。
    @objc private func handleBackground() {
        if let scan = active, !scan.finishing {
            abort(code: 1003, state: "切到后台中断")
        }
    }

    public func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        DispatchQueue.main.async { [weak self, weak session] in
            guard let self, let session, let scan = self.active, scan.capture === session,
                  !scan.finishing else { return }
            self.count("instructions")
            switch instruction {
            case .moveCloseToWall: self.instructionHint = 1
            case .moveAwayFromWall: self.instructionHint = 2
            case .slowDown: self.instructionHint = 3
            case .turnOnLight: self.instructionHint = 4
            case .lowTexture: self.instructionHint = 5
            case .normal: self.instructionHint = 0
            @unknown default: self.instructionHint = 0
            }
            self.setHint(self.instructionHint, room: scan.id)
        }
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
            scan.walls = room.walls.count
            self.active = scan
            self.count("updates")
            self.diagnostics["walls"] = room.walls.count
            self.diagnostics["openings"] = openings
            self.saveDiagnostics()
            let stage = closed ? 3 : (room.walls.count >= 2 ? 2 : 1)
            self.event?("scan_stage_changed", [scan.id, stage, room.walls.count, openings, closed])
        }
    }

    public func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        DispatchQueue.main.async { [weak self, weak session] in
            guard let self, let session, let scan = self.active, scan.capture === session,
                  scan.recorder != nil else { return }
            if let error {
                var code = 1104
                switch error as? RoomCaptureSession.CaptureError {
                case .deviceTooHot?: code = 1101
                case .exceedSceneSizeLimit?: code = 1102
                case .worldTrackingFailure?: code = 1103
                default: break
                }
                let detail = error as NSError
                self.abort(code: code, state: "会话出错", error: "\(detail.domain) \(detail.code)")
                return
            }
            if !scan.finishing {
                self.abort(code: 1104, state: "会话意外结束", error: "会话意外结束")
                return
            }
            self.save(data, source: "扫描会话")
        }
    }

    private func save(_ data: CapturedRoomData, source: String) {
        guard var current = active, current.finishing, !current.saving, let recorder = current.recorder else { return }
        current.saving = true
        active = current
        // 后台闭包只捕获常量。
        let scan = current
        diagnostics["source"] = source
        saveDiagnostics()
        let finishVideo = { (success: Bool) in
            guard success else {
                DispatchQueue.main.async { [weak self] in self?.fail(scan, code: 1005, detail: "录像写入失败") }
                return
            }
            self.work.async {
                Task {
                    do {
                        let room = try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: data)
                        guard !room.walls.isEmpty else {
                            DispatchQueue.main.async { [weak self] in self?.fail(scan, code: 1105, detail: "结果里没有墙") }
                            return
                        }
                        let path = scan.folder.appendingPathComponent("room.json")
                        try Self.write(Self.geometry(id: scan.id, room: room), to: path)
                        DispatchQueue.main.async {
                            guard self.active?.folder == scan.folder else {
                                self.remove(scan.folder)
                                return
                            }
                            self.active = nil
                            self.record(state: "已保存")
                            self.exports[scan.id] = scan.folder
                            self.event?("room_exported", [scan.id, path.path,
                                scan.folder.appendingPathComponent("room.mp4").path])
                        }
                    } catch {
                        let detail = error as NSError
                        DispatchQueue.main.async { [weak self] in
                            self?.fail(scan, code: 1104, detail: "生成结果失败 \(detail.domain) \(detail.code)")
                        }
                    }
                }
            }
        }
        recorder.finish(finishVideo)
    }

    /// 只给模拟器验收用：驱动替身，并报告按钮是否真的在最上层。真机版本什么都不做。
    @objc(debugScan:value:)
    public func debugScan(_ command: String, value: Int) -> NSDictionary {
        #if targetEnvironment(simulator)
        guard Self.standIn else { return [:] }
        if var scan = active, let camera = scan.view as? RoomScanStandIn {
            switch command {
            case "walls", "closed":
                scan.walls = value
                scan.closed = command == "closed"
                active = scan
                camera.walls = value
                count("updates")
                diagnostics["walls"] = value
                event?("scan_stage_changed", [scan.id, scan.closed ? 3 : 2, value, 0, scan.closed])
            case "hint":
                setHint(value, room: scan.id)
            case "resign":
                NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            case "background":
                NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            case "freeze":
                standInFrozen = value == 1
            case "slow_export":
                standInDelay = Double(value)
            case "error":
                abort(code: value, state: "会话出错", error: "替身错误 \(value)")
            default:
                break
            }
        }
        if command.hasPrefix("tap_"), let view = overlay {
            view.layoutIfNeeded()
            let button = command == "tap_primary" ? view.primary : view.secondary
            let hit = isOnTop(button)
            if hit && button.isEnabled { button.sendActions(for: .touchUpInside) }
            return ["hit": hit]
        }
        guard let view = overlay, let window = view.window else {
            return ["overlay": false, "scanning": active != nil, "ticking": ticker != nil]
        }
        view.layoutIfNeeded()
        let safe = window.bounds.inset(by: window.safeAreaInsets)
        func describe(_ button: UIButton) -> [String: Any] {
            ["title": button.title(for: .normal) ?? "", "enabled": button.isEnabled, "hit": isOnTop(button),
             "safe": safe.contains(button.convert(button.bounds, to: window)),
             "height": Int(button.bounds.height)]
        }
        return ["overlay": true, "scanning": active != nil, "ticking": ticker != nil,
            "camera": String(describing: type(of: view.camera)),
            "full": view.camera.bounds.size == window.bounds.size,
            "overlays": window.subviews.filter { $0 is RoomScanOverlay }.count,
            "message": view.message.text ?? "", "panel_safe": safe.contains(view.panel.frame),
            "font": Int(view.message.font.pointSize),
            "fits": view.message.bounds.height + 0.5 >= view.message.sizeThatFits(
                CGSize(width: view.message.bounds.width, height: .greatestFiniteMagnitude)).height,
            "clear": !view.panel.frame.intersects(view.primary.frame) && !view.panel.frame.intersects(view.secondary.frame)
                && view.panel.frame.maxY < window.bounds.height * 0.6,
            "landscape": window.bounds.width > window.bounds.height,
            "primary": describe(view.primary), "secondary": describe(view.secondary)]
        #else
        return [:]
        #endif
    }

    #if targetEnvironment(simulator)
    private func isOnTop(_ button: UIButton) -> Bool {
        guard let window = button.window else { return false }
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: window)
        // 禁用的按钮不参与命中测试，这里只验证遮挡关系。
        let enabled = button.isEnabled
        button.isEnabled = true
        defer { button.isEnabled = enabled }
        return window.hitTest(point, with: nil) === button
    }

    private func exportStandIn(_ scan: Scan) {
        let delay = standInDelay
        standInDelay = 0.3
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard self.active?.folder == scan.folder else { return }
            let walls = [[0, 0, 350, 0], [350, 0, 350, 200], [350, 200, 0, 200], [0, 200, 0, 0]]
                .prefix(max(1, scan.walls)).map { ["a": [$0[0], $0[1]], "b": [$0[2], $0[3]]] }
            let path = scan.folder.appendingPathComponent("room.json")
            let video = scan.folder.appendingPathComponent("room.mp4")
            try? Self.write(["room_id": scan.id, "unit": "cm", "walls": Array(walls)], to: path)
            try? Data([0, 0, 0, 24, 102, 116, 121, 112, 109, 112, 52, 50]).write(to: video)
            self.active = nil
            self.record(state: "已保存")
            self.exports[scan.id] = scan.folder
            self.event?("room_exported", [scan.id, path.path, video.path])
        }
    }
    #endif

    // 每间房是独立会话，坐标系不相通，不做多房间拼合；电脑端本来就按单间处理。
    @objc(buildMergedStructure:)
    public func buildMergedStructure(_ roomIDs: [String]) -> NSDictionary {
        return ["code": 1004]
    }

    private func fail(_ scan: Scan, code: Int, detail: String) {
        remove(scan.folder)
        guard active?.folder == scan.folder else { return }
        record(state: "保存失败", error: detail)
        active = nil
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

    private static func floorHeight(_ room: CapturedRoom) -> Float? {
        var heights: [Float] = []
        if #available(iOS 17.0, *) {
            heights = room.floors.map { $0.transform.columns.3.y }.filter { $0.isFinite }
        }
        if heights.isEmpty {
            heights = room.walls.map { $0.transform.columns.3.y - $0.dimensions.y / 2 }
                .filter { $0.isFinite }
        }
        heights.sort()
        guard !heights.isEmpty else { return nil }
        return (heights[(heights.count - 1) / 2] + heights[heights.count / 2]) / 2
    }

    private static func objectCategory(_ category: CapturedRoom.Object.Category) -> (String, String) {
        switch category {
        case .bathtub: return ("bathtub", "浴缸")
        case .bed: return ("bed", "床")
        case .chair: return ("chair", "椅子")
        case .dishwasher: return ("dishwasher", "洗碗机")
        case .fireplace: return ("fireplace", "壁炉")
        case .oven: return ("oven", "烤箱")
        case .refrigerator: return ("refrigerator", "冰箱")
        case .sink: return ("sink", "水槽")
        case .sofa: return ("sofa", "沙发")
        case .stairs: return ("stairs", "楼梯")
        case .storage: return ("storage", "储物柜")
        case .stove: return ("stove", "炉灶")
        case .table: return ("table", "桌子")
        case .television: return ("television", "电视")
        case .toilet: return ("toilet", "马桶")
        case .washerDryer: return ("washerDryer", "洗衣机或烘干机")
        @unknown default: return (String(describing: category), "未知家具")
        }
    }

    private static func object(_ object: CapturedRoom.Object, floor: Float?) -> [String: Any] {
        let (category, name) = objectCategory(object.category)
        let center = object.transform.columns.3
        let widthAxis = object.transform.columns.0
        let dimensions = object.dimensions
        let angle = atan2(widthAxis.z, widthAxis.x) * 180 / .pi
        let confidence: String
        switch object.confidence {
        case .low: confidence = "low"
        case .medium: confidence = "medium"
        case .high: confidence = "high"
        @unknown default: confidence = "unknown"
        }
        func cm(_ meters: Float) -> Int { Int((meters * 100).rounded()) }
        // Convert the shortest decimal preserving the measured Float, so 1.4 m stays exactly 140 cm.
        func heightCM(_ meters: Float) -> Double {
            (Double(String(meters)) ?? Double(meters)) * 100
        }
        var result: [String: Any] = [
            "name": name, "raw_category": category,
            "position_cm": [cm(center.x), cm(center.z)],
            "size_cm": ["w": cm(dimensions.x), "d": cm(dimensions.z), "h": heightCM(dimensions.y)],
            "rotation_deg": Double(angle), "confidence": confidence,
            "uncertain": confidence == "low" || confidence == "unknown"
        ]
        if let floor { result["center_height_cm"] = heightCM(center.y - floor) }
        return result
    }

    private static func geometry(id: String, room: CapturedRoom) -> [String: Any] {
        let floor = floorHeight(room)
        return ["room_id": id, "unit": "cm", "walls": room.walls.map(surface),
         "doors": room.doors.map(surface), "windows": room.windows.map(surface),
         "openings": room.openings.map(surface),
         "furniture": room.objects.map { object($0, floor: floor) }]
    }

    private static func write(_ geometry: [String: Any], to url: URL) throws {
        let json = try JSONSerialization.data(withJSONObject: geometry, options: [.sortedKeys])
        try json.write(to: url, options: .atomic)
    }

    private static func keyWindow() -> UIWindow? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
        return windows.first(where: { $0.isKeyWindow }) ?? windows.first
    }

    private static func machine() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static func clock() -> String {
        let format = DateFormatter()
        format.dateFormat = "MM-dd HH:mm"
        return format.string(from: Date())
    }

    private static func safeID(_ value: String) -> Bool {
        let bytes = value.utf8
        return (1...64).contains(bytes.count) && bytes.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) ||
                (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }
}
