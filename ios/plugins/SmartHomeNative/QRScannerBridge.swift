import AVFoundation
import CoreImage
import UIKit

@objc(SHQRScannerBridge)
public final class QRScannerBridge: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    @objc public var event: ((String, NSArray) -> Void)?
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "smarthome.qr.session")
    private var presenter: UIViewController?
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var scanning = false
    private var permissionPending = false

    @objc public func startScan() -> Int {
        if scanning { return 0 }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return presentScanner()
        case .notDetermined:
            if permissionPending { return 1006 }
            permissionPending = true
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.permissionPending = false
                    if allowed {
                        let code = self.presentScanner()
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
        scanning = false
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.previewLayer?.removeFromSuperlayer()
            self.previewLayer = nil
            if let vc = self.presenter {
                self.presenter = nil
                vc.dismiss(animated: false)
            }
        }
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

    private func presentScanner() -> Int {
        guard let device = AVCaptureDevice.default(for: .video) else { return 1003 }
        guard let input = try? AVCaptureDeviceInput(device: device) else { return 1003 }
        guard let top = Self.topViewController() else { return 1003 }
        session.beginConfiguration()
        for existing in session.inputs { session.removeInput(existing) }
        for existing in session.outputs { session.removeOutput(existing) }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            return 1003
        }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            return 1003
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
        guard output.availableMetadataObjectTypes.contains(.qr) else {
            session.commitConfiguration()
            return 1003
        }
        output.metadataObjectTypes = [.qr]
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        session.commitConfiguration()

        let controller = UIViewController()
        controller.view.backgroundColor = .black
        controller.view.frame = UIScreen.main.bounds
        controller.modalPresentationStyle = .fullScreen
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = controller.view.bounds
        preview.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        controller.view.layer.addSublayer(preview)
        addOverlay(to: controller.view)
        presenter = controller
        previewLayer = preview
        scanning = true
        top.present(controller, animated: false)
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.session.isRunning { self.session.startRunning() }
        }
        return 0
    }

    private func addOverlay(to view: UIView) {
        let frame = UIView(frame: CGRect(x: 30, y: 0, width: view.bounds.width - 60, height: view.bounds.width - 60))
        frame.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        frame.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin]
        frame.layer.borderColor = UIColor(red: 1.0, green: 0.97, blue: 0.93, alpha: 1.0).cgColor
        frame.layer.borderWidth = 3
        frame.layer.cornerRadius = 12
        frame.backgroundColor = .clear
        view.addSubview(frame)
        let title = UILabel()
        title.text = "将电脑上的二维码放入框内"
        title.textColor = .white
        title.font = UIFont.systemFont(ofSize: 18, weight: .medium)
        title.textAlignment = .center
        title.numberOfLines = 2
        title.frame = CGRect(x: 24, y: 44, width: view.bounds.width - 48, height: 56)
        title.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin]
        view.addSubview(title)
        let button = UIButton(type: .system)
        button.setTitle("取消", for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .medium)
        button.backgroundColor = UIColor(white: 0.0, alpha: 0.55)
        button.layer.cornerRadius = 22
        button.frame = CGRect(x: 0, y: view.bounds.height - 96, width: 140, height: 44)
        button.center = CGPoint(x: view.bounds.midX, y: view.bounds.height - 74)
        button.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin]
        button.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        view.addSubview(button)
    }

    @objc private func cancelTapped() {
        stopScan()
        event?("qr_cancelled", [])
    }

    public func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        for object in metadataObjects {
            guard let code = object as? AVMetadataMachineReadableCodeObject,
                  code.type == .qr, let value = code.stringValue, !value.isEmpty else { continue }
            if !scanning { return }
            scanning = false
            stopScan()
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
