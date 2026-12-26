import UIKit
import SafariServices
import Photos
import CoreImage

@main
final class App: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private let page = Page()
    private let cover = UIWindow(frame: UIScreen.main.bounds)
    private var background = UIBackgroundTaskIdentifier.invalid
    private var launched = false
    var covered: Bool { !cover.isHidden }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        self.window = window
        window.rootViewController = page
        window.makeKeyAndVisible()
        cover.windowLevel = .alert + 1
        cover.rootViewController = UIViewController()
        cover.backgroundColor = .systemBackground
        page.flow.endBackground = { [weak self] in self?.end() }
        return true
    }

    func applicationWillResignActive(_ application: UIApplication) {
        cover.isHidden = false
        page.flow.active = false
        if page.flow.waiting && background == .invalid {
            background = application.beginBackgroundTask { [weak self] in self?.end() }
        }
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        page.flow.vault.enteredBackground(covered: covered)
    }

    func applicationProtectedDataWillBecomeUnavailable(_ application: UIApplication) {
        // An old notification after unlock must not cover an active app indefinitely.
        guard application.applicationState != .active || !application.isProtectedDataAvailable else { return }
        cover.isHidden = false
        page.flow.active = false
    }

    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        if application.applicationState == .active { applicationDidBecomeActive(application) }
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        end()
        guard application.isProtectedDataAvailable else { return }
        page.flow.active = true
        page.flow.refreshTrial()
        if !launched {
            launched = true
            page.flow.press(.retry)
            #if targetEnvironment(simulator)
            Task { await page.walk() }
            #endif
        }
        cover.isHidden = true
    }

    private func end() {
        if background != .invalid {
            UIApplication.shared.endBackgroundTask(background)
            background = .invalid
        }
    }
}

final class Page: UIViewController, SFSafariViewControllerDelegate {
    #if targetEnvironment(simulator)
    let fake = FakeCloud()
    lazy var flow = Flow(Vault(Memory())) { [unowned self] in self.fake }
    #else
    let flow = Flow(Vault(LocalStorage())) { LiveCloud() }
    #endif
    let status = UILabel()
    let stack = UIStackView()
    private weak var browser: SFSafariViewController?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let title = UILabel()
        title.text = "米家登录验证"
        title.font = .preferredFont(forTextStyle: .title2)
        status.numberOfLines = 0
        status.textAlignment = .center
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .center
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(status)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            stack.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -32)])
        flow.render = { [weak self] in self?.render($0, $1) }
        flow.clearWebsite = { done in
            SFSafariViewController.DataStore.default.clearWebsiteData(completionHandler: {
                Task { @MainActor in done() }
            })
        }
        flow.close = { [weak self] in
            self?.browser?.delegate = nil
            self?.browser?.dismiss(animated: false)
            self?.browser = nil
        }
        flow.open = { [weak self] url in
            #if targetEnvironment(simulator)
            guard self?.fake.anonymous == true else { return }
            #endif
            let sheet = SFSafariViewController(url: url)
            sheet.delegate = self
            sheet.isModalInPresentation = true
            self?.browser = sheet
            self?.present(sheet, animated: true)
        }
        flow.savePhoto = { [unowned self] url, id in
            #if targetEnvironment(simulator)
            let image = try self.code(url)
            let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil)
            let feature = detector?.features(in: image).first as? CIQRCodeFeature
            guard feature?.messageString == url.absoluteString else { throw Failure.photo }
            #else
            guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { throw Failure.photo }
            try await self.flow.foreground(id)
            let image = try self.code(url)
            guard let png = CIContext().pngRepresentation(of: image, format: .RGBA8,
                colorSpace: CGColorSpaceCreateDeviceRGB()) else { throw Failure.photo }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
                }
            } catch { throw Failure.photo }
            #endif
        }
    }

    func code(_ url: URL) throws -> CIImage {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { throw Failure.photo }
        filter.setValue(Data(url.absoluteString.utf8), forKey: "inputMessage")
        guard let qr = filter.outputImage else { throw Failure.photo }
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: qr.extent.insetBy(dx: -4, dy: -4))
        return qr.composited(over: white).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    }

    #if targetEnvironment(simulator)
    func safariViewController(_ controller: SFSafariViewController, didCompleteInitialLoad success: Bool) {
        guard controller === browser, fake.anonymous, success else { return }
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? Data().write(to: root.appendingPathComponent("loaded"))
    }
    #endif

    func safariViewController(_ controller: SFSafariViewController, initialLoadDidRedirectTo url: URL) {
        guard controller === browser else { return }
        if (try? BrowserEntry.page(url.absoluteString)) == nil {
            #if targetEnvironment(simulator)
            AuditStep.emit(.safariRedirect)
            #endif
            flow.rejectRedirect()
        }
    }

    func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
        if controller === browser { flow.cancel() }
    }

    private func render(_ text: String, _ buttons: [Flow.Button]) {
        status.text = text
        for old in stack.arrangedSubviews.dropFirst(2) { old.removeFromSuperview() }
        for choice in buttons {
            var config = UIButton.Configuration.tinted()
            config.title = choice.rawValue
            let button = UIButton(configuration: config, primaryAction: UIAction(title: choice.rawValue) { [weak self] _ in
                self?.flow.press(choice)
            })
            button.accessibilityIdentifier = choice.rawValue
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 48).isActive = true
            stack.addArrangedSubview(button)
        }
    }

}
