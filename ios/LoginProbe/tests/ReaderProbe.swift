// Separate simulator executable. No production code, cookies or remote hosts.
#if targetEnvironment(simulator)
import UIKit
import SafariServices

@main
final class ReaderProbe: UIResponder, UIApplicationDelegate, SFSafariViewControllerDelegate {
    var window: UIWindow?
    private var started = false

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        self.window = window
        window.rootViewController = UIViewController()
        window.backgroundColor = .white
        window.makeKeyAndVisible()
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        let args = ProcessInfo.processInfo.arguments
        guard !started, let marker = args.firstIndex(of: "fixture"), args.count > marker + 2,
              let port = UInt16(args[marker + 1]), port > 1024 else { return }
        started = true
        let path = args[marker + 2] == "form" ? "form" : "negative"
        let url = URL(string: "http://localhost:\(port)/\(path)")!
        let sheet = SFSafariViewController(url: url)
        sheet.delegate = self
        sheet.isModalInPresentation = true
        DispatchQueue.main.async {
            self.window?.rootViewController?.present(sheet, animated: false)
        }
    }

    func safariViewController(_ controller: SFSafariViewController, didCompleteInitialLoad success: Bool) {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? Data().write(to: root.appendingPathComponent(success ? "ready" : "failed"))
    }
}
#endif
