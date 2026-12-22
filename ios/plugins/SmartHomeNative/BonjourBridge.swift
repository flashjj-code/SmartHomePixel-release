import Foundation
import Network
import UIKit
import dnssd

@objc(SHBonjourBridge)
public final class BonjourBridge: NSObject, NetServiceDelegate {
    @objc public var event: ((String, NSArray) -> Void)?
    private let queue = DispatchQueue(label: "smarthome.bonjour")
    private var browser: NWBrowser?
    private var serviceType: String?
    private var peers: [String: NWBrowser.Result] = [:]
    private var resolutions: [String: NetService] = [:]

    public override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(suspend),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resume),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc(startBrowse:)
    public func startBrowse(_ type: String) -> Int {
        guard type == "_smarthome._tcp" else { return 3002 }
        serviceType = type
        resume()
        return 0
    }

    @objc public func stopBrowse() {
        serviceType = nil
        suspend()
    }

    @objc private func suspend() {
        browser?.cancel()
        browser = nil
        for service in resolutions.values { service.stop() }
        resolutions.removeAll()
        let departed = Array(peers.keys)
        peers.removeAll()
        for id in departed { event?("peer_lost", [id]) }
    }

    @objc private func resume() {
        guard browser == nil, let type = serviceType else { return }
        let current = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: "local."), using: .tcp)
        browser = current
        current.stateUpdateHandler = { [weak self, weak current] state in
            let error: NWError?
            switch state {
            case .waiting(let reason), .failed(let reason): error = reason
            default: error = nil
            }
            if case .dns(let code)? = error, code == kDNSServiceErr_PolicyDenied {
                DispatchQueue.main.async {
                    guard let self, let current, self.browser === current else { return }
                    self.event?("local_net_denied", [3001])
                }
            }
        }
        current.browseResultsChangedHandler = { [weak self, weak current] results, _ in
            DispatchQueue.main.async {
                guard let self, let current, self.browser === current else { return }
                self.update(results)
            }
        }
        current.start(queue: queue)
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var next: [String: NWBrowser.Result] = [:]
        for result in results {
            guard case .service(let name, let type, let domain, _) = result.endpoint else { continue }
            let id = "\(name)|\(type)|\(domain)"
            next[id] = result
        }
        let previous = peers
        peers = next
        for id in previous.keys where next[id] == nil {
            resolutions.removeValue(forKey: id)?.stop()
            event?("peer_lost", [id])
        }
        for (id, result) in next where result != previous[id] {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            event?("peer_found", [id, name, "", 0, txt(result)])
        }
    }

    @objc(resolvePeer:)
    public func resolvePeer(_ id: String) -> Int {
        guard let result = peers[id],
              case .service(let name, let type, let domain, _) = result.endpoint else { return 3002 }
        if resolutions[id] != nil { return 0 }
        let service = NetService(domain: domain, type: type.hasSuffix(".") ? type : type + ".", name: name)
        resolutions[id] = service
        service.delegate = self
        service.resolve(withTimeout: 5)
        return 0
    }

    public func netServiceDidResolveAddress(_ sender: NetService) {
        guard let id = finishResolution(sender), let result = peers[id],
              let host = sender.hostName, sender.port > 0 else { return }
        event?("peer_found", [id, sender.name, host, sender.port, txt(result)])
    }

    public func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        if let id = finishResolution(sender) { event?("peer_resolve_failed", [id, 3002]) }
    }

    private func finishResolution(_ service: NetService) -> String? {
        guard let id = resolutions.first(where: { $0.value === service })?.key else { return nil }
        resolutions.removeValue(forKey: id)
        return id
    }

    private func txt(_ result: NWBrowser.Result) -> [String: String] {
        if case .bonjour(let record) = result.metadata { return record.dictionary }
        return [:]
    }
}
