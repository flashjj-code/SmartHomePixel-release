#if os(iOS)
import CoreImage
import Network
import Photos
import SwiftUI
import UIKit

@available(iOS 16.0, *)
@MainActor
@objc(SHMijiaControlBridge)
public final class MijiaControlBridge: NSObject {
    private let screen: MijiaScreen
    private let monitor = NWPathMonitor()
    private var path: NWPath?
    private var controller: UIHostingController<MijiaView>?
    private let privacyCover = UIView()
    private var captureRequested = false
    private var diagnosticsRequested = false
    private var returnedFromPhotoSettings = false
    #if targetEnvironment(simulator)
    private var lastEntryReport = ""
    #endif
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var observers: [NSObjectProtocol] = []
    private var stateObserver: ((MijiaControl.State) -> Void)?
    private let fixture: Bool
    #if targetEnvironment(simulator)
    private let fixtureMode: String
    private var fixtureDeniedPhoto = false
    #endif

    public override init() {
        #if targetEnvironment(simulator)
        fixture = ProcessInfo.processInfo.environment["SMARTHOME_I1_FIXTURE"] == "1"
        fixtureMode = fixture ? ProcessInfo.processInfo.environment["SMARTHOME_I1_MODE"] ?? "" : ""
        let observeNativeStorage = ProcessInfo.processInfo.environment["SMARTHOME_I1_NATIVE_STORAGE_PROBE"] == "1"
        let storage: MijiaStorage = fixture && !observeNativeStorage
            ? MijiaSimulatorStorage(failLogout: fixtureMode == "logout-failed", scope: MijiaFixtureTrace.scope.uuidString)
            : MijiaLocalStorage()
        MijiaFixtureTrace.record(observeNativeStorage ? "storage-native" : "storage-synthetic")
        let vault = MijiaVault(storage)
        // The no-cache retry fixture starts without the snapshot from the preceding test scene.
        if fixture && !observeNativeStorage && fixtureMode == "review-retry" {
            try? storage.setSnapshot(nil)
        }
        let control = MijiaControl(api: MijiaSimulator(enabled: fixture, mode: fixtureMode,
            fixtureVault: fixture && !observeNativeStorage ? vault : nil), vault: vault)
        #else
        fixture = false
        let control = MijiaControl(api: MijiaCloud(), vault: MijiaVault(MijiaLocalStorage()))
        #endif
        screen = MijiaScreen(control)
        super.init()
        #if targetEnvironment(simulator)
        if fixture {
            if let syntheticStorage = storage as? MijiaSimulatorStorage {
                control.enableFixtureTerminationGate(flush: syntheticStorage.flushForRestart)
            }
            screen.compactFixture = fixtureMode == "guide-narrow" ||
                (fixtureMode == "card-1285" && ProcessInfo.processInfo.environment["SMARTHOME_I1_COMPACT_CARD"] == "1")
            screen.rotationFixture = fixtureMode == "review-rotation"
            screen.simulatedBadge = { home, device in
                switch (home, device) {
                case ("20", "1001"): return MijiaCopy.executing
                default: return nil
                }
            }
        }
        #endif
        screen.capture = { [weak self] in self?.captureRequested = true }
        screen.diagnostics = { [weak self] in self?.diagnosticsRequested = true }
        screen.save = { [weak self] in
            self?.screen.control.savePhoto { [weak self] url, check in
                guard let self else { throw CancellationError() }
                try await self.writePhoto(url, check: check)
            }
        }
        screen.openMijia = { [weak self] in Task { _ = await self?.openMijia() } }
        screen.scanWithMijia = { [weak self] in
            self?.screen.control.waitForConfirmation { [weak self] in await self?.openMijia() ?? false }
        }
        screen.settings = { [weak self] in
            guard let self else { return }
            if self.fixture {
                self.screen.control.photoPermissionChanged()
                return
            }
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            self.returnedFromPhotoSettings = true
            UIApplication.shared.open(url) { [weak self] opened in
                if !opened { self?.returnedFromPhotoSettings = false }
            }
        }
        stateObserver = control.changed
        control.changed = { [weak self] state in
            guard let self else { return }
            self.screen.qr = self.fixture ? nil : state.qr.flatMap { self.makeImage($0) }
            #if targetEnvironment(simulator)
            if self.fixture && (self.screen.state.page != state.page || self.screen.state.scan != state.scan) {
                MijiaFixtureTrace.record("page-\(state.page)-\(state.scan)")
            }
            #endif
            self.stateObserver?(state)
            if let failure = state.diagnostic { self.logEntry("state=\(state.page) failure=\(failure.rawValue)") }
            if state.page != .scan || state.scan != .waiting { self.endBackgroundTask() }
        }
        observe(UIApplication.willResignActiveNotification) { $0.hideForBackground() }
        observe(UIApplication.didBecomeActiveNotification) { $0.becomeActive() }
        observe(UIApplication.protectedDataDidBecomeAvailableNotification) { $0.screen.control.restore() }
        monitor.pathUpdateHandler = { [weak self] newPath in
            Task { @MainActor in self?.pathChanged(newPath) }
        }
        monitor.start(queue: DispatchQueue(label: "SmartHomeNative.MijiaPath"))
    }

    @objc public func showControl() -> Bool {
        guard controller == nil else { return true }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first(where: { !$0.isHidden }),
              let root = window.rootViewController, let view = root.view else {
            logEntry("mount waiting windows=\(windows.count)")
            return false
        }
        let host = UIHostingController(rootView: MijiaView(screen: screen))
        root.addChild(host)
        host.view.backgroundColor = .clear
        host.view.accessibilityViewIsModal = true
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: root)
        privacyCover.backgroundColor = UIColor(red: 250/255, green: 239/255, blue: 223/255, alpha: 1)
        privacyCover.frame = host.view.bounds
        privacyCover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.addSubview(privacyCover)
        controller = host
        logEntry("mounted key=\(window.isKeyWindow) root=\(type(of: root)) hostInWindow=\(host.view.window != nil) bounds=\(host.view.bounds)")
        updateCover()
        screen.control.foreground(UIApplication.shared.applicationState == .active)
        #if targetEnvironment(simulator)
        if fixture && fixtureMode == "guide-offline" { screen.control.network(available:false,changed:true) }
        #endif
        screen.control.attach()
        #if targetEnvironment(simulator)
        MijiaFixtureTrace.record("attached-\(screen.control.state.page)")
        #endif
        return true
    }

    @objc public func hideControl() {
        screen.control.detach()
        endBackgroundTask()
        guard let controller else { return }
        controller.willMove(toParent: nil)
        privacyCover.removeFromSuperview()
        controller.view.removeFromSuperview()
        controller.removeFromParent()
        self.controller = nil
    }

    @objc public func takeCaptureRequest() -> Bool {
        let requested = captureRequested
        captureRequested = false
        return requested
    }

    @objc public func takeDiagnosticsRequest() -> Bool {
        let requested = diagnosticsRequested
        diagnosticsRequested = false
        return requested
    }

    @objc public func shutdown() {
        hideControl()
        monitor.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
    }

    private func observe(_ name: Notification.Name, _ action: @escaping (MijiaControlBridge) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { if let self { action(self) } }
        })
    }

    private func hideForBackground() {
        guard controller != nil else { return }
        Self.applyPrivacyCover(privacyCover, to: controller?.view, appIsActive: false)
        #if targetEnvironment(simulator)
        MijiaFixtureTrace.record("cover-background")
        #endif
        screen.control.foreground(false)
        if screen.state.page == .scan && screen.state.scan == .waiting && backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
                Task { @MainActor in
                    self?.screen.control.expireWait()
                    self?.endBackgroundTask()
                }
            }
        }
    }

    private func becomeActive() {
        endBackgroundTask()
        updateCover()
        screen.control.foreground(true)
        if returnedFromPhotoSettings {
            returnedFromPhotoSettings = false
            screen.control.photoPermissionChanged()
        }
    }

    private func updateCover() {
        let active = UIApplication.shared.applicationState == .active
        Self.applyPrivacyCover(privacyCover, to: controller?.view, appIsActive: active)
        #if targetEnvironment(simulator)
        MijiaFixtureTrace.record(active ? "cover-hidden" : "cover-visible")
        #endif
        logEntry("privacy active=\(active) scene=\(String(describing: controller?.view.window?.windowScene?.activationState.rawValue)) coverHidden=\(privacyCover.isHidden) page=\(screen.state.page)")
    }

    // Cover the control page before the app switcher takes its background snapshot.
    static func applyPrivacyCover(_ cover: UIView, to page: UIView?, appIsActive: Bool) {
        cover.isHidden = appIsActive
        page?.accessibilityElementsHidden = !appIsActive
    }

    private func logEntry(_ message: String) {
        #if targetEnvironment(simulator)
        guard fixture, ProcessInfo.processInfo.environment["SMARTHOME_I1_DIAGNOSTIC"] == "1",
              lastEntryReport != message else { return }
        lastEntryReport = message
        NSLog("I1_ENTRY_PROBE %@", message)
        #endif
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        let current = backgroundTask
        backgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(current)
    }

    private func pathChanged(_ newPath: NWPath) {
        let old = path
        path = newPath
        let changed = old.map {
            $0.status != newPath.status ||
                $0.usesInterfaceType(.wifi) != newPath.usesInterfaceType(.wifi) ||
                $0.usesInterfaceType(.cellular) != newPath.usesInterfaceType(.cellular)
        } ?? (newPath.status != .satisfied)
        #if targetEnvironment(simulator)
        if fixture && fixtureMode == "guide-offline" { return }
        #endif
        screen.control.network(available: fixture || newPath.status == .satisfied, changed: changed && !fixture)
    }

    private func openMijia() async -> Bool {
        #if targetEnvironment(simulator)
        return fixture
        #else
        guard let url = URL(string: "mihome://") else { return false }
        return await UIApplication.shared.open(url)
        #endif
    }

    private func makeImage(_ url: URL) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(url.absoluteString.utf8), forKey: "inputMessage")
        guard let output = filter.outputImage else { return nil }
        let background = CIImage(color: .white).cropped(to: output.extent.insetBy(dx: -4, dy: -4))
        let image = output.composited(over: background).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func writePhoto(_ url: URL, check: @escaping () throws -> Void) async throws {
        #if targetEnvironment(simulator)
        guard fixture else { throw MijiaFailure.denied }
        try check()
        if fixtureMode == "photo-denied", !fixtureDeniedPhoto {
            fixtureDeniedPhoto = true
            throw MijiaFailure.denied
        }
        #else
        guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
            throw MijiaFailure.denied
        }
        try check()
        guard let data = makeImage(url)?.pngData() else { throw MijiaFailure.photo }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
        } catch { throw MijiaFailure.photo }
        #endif
    }
}
#endif
