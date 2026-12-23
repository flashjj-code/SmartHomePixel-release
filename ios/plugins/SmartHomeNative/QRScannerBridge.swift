import AVFoundation
import CoreImage
import UIKit

final class QRScannerViewController: UIViewController {
    let previewLayer: AVCaptureVideoPreviewLayer
    let frameView = UIView()
    let titleLabel = UILabel()
    let cancelButton = UIButton(type: .system)
    var onCancel: (() -> Void)?

    init(session: AVCaptureSession) {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        previewLayer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(previewLayer)
        frameView.backgroundColor = .clear
        frameView.layer.borderColor = UIColor(red: 1.0, green: 0.97, blue: 0.93, alpha: 1.0).cgColor
        frameView.layer.borderWidth = 3
        frameView.layer.cornerRadius = 12
        view.addSubview(frameView)
        titleLabel.text = "将电脑上的二维码放入框内"
        titleLabel.textColor = .white
        titleLabel.font = UIFont.systemFont(ofSize: 18, weight: .medium)
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.7
        view.addSubview(titleLabel)
        cancelButton.setTitle("取消", for: .normal)
        cancelButton.setTitleColor(.white, for: .normal)
        cancelButton.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .medium)
        cancelButton.backgroundColor = UIColor(white: 0.0, alpha: 0.55)
        cancelButton.layer.cornerRadius = 22
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        view.addSubview(cancelButton)
    }

    // 左右横屏直接互翻时尺寸不变，不会触发重新布局，这里单独补一次方向。
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(self, selector: #selector(deviceRotated),
            name: UIDevice.orientationDidChangeNotification, object: nil)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        NotificationCenter.default.removeObserver(self, name: UIDevice.orientationDidChangeNotification, object: nil)
        UIDevice.current.endGeneratingDeviceOrientationNotifications()
    }

    @objc private func deviceRotated() {
        // 等界面方向跟上设备方向后再取。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.applyPreviewOrientation() }
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .all }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutScanner()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { _ in
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
            self.layoutScanner()
        }, completion: { _ in
            self.view.setNeedsLayout()
            self.layoutScanner()
        })
    }

    func layoutScanner() {
        let bounds = view.bounds
        previewLayer.frame = bounds
        applyPreviewOrientation()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let safe = view.safeAreaInsets
        let margin: CGFloat = 12
        let top = safe.top + margin
        let bottom = bounds.height - safe.bottom - margin
        let left = max(margin, safe.left) + margin
        let right = max(margin, safe.right) + margin
        let availW = max(0, bounds.width - left - right)
        let titleHeight: CGFloat = 46
        titleLabel.frame = CGRect(x: left, y: top, width: availW, height: titleHeight)
        let buttonHeight: CGFloat = 44
        let buttonWidth = min(160, max(96, availW))
        let buttonY = bottom - buttonHeight
        cancelButton.frame = CGRect(x: (bounds.width - buttonWidth) / 2, y: buttonY, width: buttonWidth, height: buttonHeight)
        let areaTop = top + titleHeight + 10
        let areaBottom = buttonY - 10
        let availH = max(0, areaBottom - areaTop)
        let side = max(0, min(320, min(availW, availH)))
        frameView.frame = CGRect(x: left + (availW - side) / 2, y: areaTop + (availH - side) / 2, width: side, height: side)
        frameView.isHidden = side < 60
    }

    private func applyPreviewOrientation() {
        guard let connection = previewLayer.connection,
              let orientation = view.window?.windowScene?.interfaceOrientation else { return }
        if #available(iOS 17.0, *) {
            let angle: CGFloat
            switch orientation {
            case .landscapeRight: angle = 0
            case .landscapeLeft: angle = 180
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        } else if connection.isVideoOrientationSupported,
                  let video = AVCaptureVideoOrientation(rawValue: orientation.rawValue) {
            connection.videoOrientation = video
        }
    }

    @objc private func cancelTapped() {
        onCancel?()
    }
}

@objc(SHQRScannerBridge)
public final class QRScannerBridge: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    @objc public var event: ((String, NSArray) -> Void)?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "smarthome.qr.session")
    private var presenter: QRScannerViewController?
    private var scanning = false
    private var starting = false
    private var permissionPending = false
    private var generation = 0
    private var activeOutput: AVCaptureOutput?
    private var runtimeToken: NSObjectProtocol?
    private var interruptedToken: NSObjectProtocol?

    public override init() {
        super.init()
        runtimeToken = NotificationCenter.default.addObserver(forName: .AVCaptureSessionRuntimeError,
            object: session, queue: .main) { [weak self] _ in self?.failCurrent(1005) }
        interruptedToken = NotificationCenter.default.addObserver(forName: .AVCaptureSessionWasInterrupted,
            object: session, queue: .main) { [weak self] _ in self?.failCurrent(1005) }
    }

    deinit {
        if let token = runtimeToken { NotificationCenter.default.removeObserver(token) }
        if let token = interruptedToken { NotificationCenter.default.removeObserver(token) }
    }

    @objc public func startScan() -> Int {
        if scanning || starting || permissionPending { return 0 }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return scheduleStart()
        case .notDetermined:
            permissionPending = true
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.permissionPending = false
                    if allowed {
                        let code = self.scheduleStart()
                        if code != 0 { self.event?("qr_error", [code]) }
                    } else {
                        self.event?("qr_denied", [1002])
                    }
                }
            }
            return 1006
        default:
            return 1002
        }
    }

    @objc public func stopScan() {
        stopActive()
    }

    @objc public func scanImage(_ path: String) -> Int {
        guard let image = UIImage(contentsOfFile: path)?.cgImage else { return 1 }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: CIContext(options: nil),
                                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        let features = detector?.features(in: CIImage(cgImage: image)) ?? []
        for feature in features {
            if let qr = feature as? CIQRCodeFeature, let value = qr.messageString, !value.isEmpty {
                event?("qr_scanned", [value])
                return 0
            }
        }
        event?("qr_error", [1004])
        return 1
    }

    private func scheduleStart() -> Int {
        guard AVCaptureDevice.default(for: .video) != nil else { return 1003 }
        guard let top = Self.topViewController() else { return 1005 }
        generation += 1
        let gen = generation
        let controller = QRScannerViewController(session: session)
        controller.onCancel = { [weak self] in self?.cancelActive() }
        presenter = controller
        starting = true
        scanning = false
        top.present(controller, animated: false)
        sessionQueue.async { [weak self] in
            self?.configureAndStart(generation: gen)
        }
        return 0
    }

    private func configureAndStart(generation gen: Int) {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else {
            dispatchStartResult(gen, code: 1005)
            return
        }
        session.beginConfiguration()
        for existing in session.inputs { session.removeInput(existing) }
        for existing in session.outputs { session.removeOutput(existing) }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            dispatchStartResult(gen, code: 1005)
            return
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            dispatchStartResult(gen, code: 1005)
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        guard output.availableMetadataObjectTypes.contains(.qr) else {
            session.commitConfiguration()
            dispatchStartResult(gen, code: 1005)
            return
        }
        output.metadataObjectTypes = [.qr]
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        session.commitConfiguration()
        if !session.isRunning { session.startRunning() }
        dispatchStartResult(gen, code: session.isRunning ? 0 : 1005, output: output)
    }

    private func dispatchStartResult(_ gen: Int, code: Int, output: AVCaptureOutput? = nil) {
        DispatchQueue.main.async { [weak self] in
            self?.finishStart(gen, code: code, output: output)
        }
    }

    private func finishStart(_ gen: Int, code: Int, output: AVCaptureOutput?) {
        guard generation == gen else { return }
        starting = false
        if code == 0 {
            scanning = true
            activeOutput = output
            presenter?.view.setNeedsLayout()
            return
        }
        failCurrent(code)
    }

    private func failCurrent(_ code: Int) {
        guard scanning || starting || presenter != nil else { return }
        stopActive()
        event?("qr_error", [code])
    }

    private func cancelActive() {
        guard scanning || starting || presenter != nil else { return }
        stopActive()
        event?("qr_cancelled", [])
    }

    private func stopActive() {
        generation += 1
        activeOutput = nil
        scanning = false
        starting = false
        if let controller = presenter {
            presenter = nil
            controller.onCancel = nil
            controller.dismiss(animated: false)
        }
        sessionQueue.async { [weak self] in
            self?.stopSessionSync()
        }
    }

    private func stopSessionSync() {
        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        for existing in session.inputs { session.removeInput(existing) }
        for existing in session.outputs { session.removeOutput(existing) }
        session.commitConfiguration()
    }

    public func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        for object in metadataObjects {
            guard let code = object as? AVMetadataMachineReadableCodeObject,
                  code.type == .qr, let value = code.stringValue, !value.isEmpty else { continue }
            // 只认本次扫码的输出；上一次排队中的识别结果丢弃。
            if !scanning || output !== activeOutput { return }
            stopActive()
            event?("qr_scanned", [value])
            return
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}
