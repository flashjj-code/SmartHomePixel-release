import Foundation

// A confirmation identifies a device, not a grant to send a particular operation.
// The current transport is CN-only. Names, room placement and spec versions are mutable.
struct MijiaIdentity: Hashable, Codable {
    let account: String
    let region: String
    let home: String
    let owner: String
    let did: String
    let model: String
    let parent: String?
    let parentModel: String?
    var channel: String?
}

struct MijiaReview: Equatable {
    enum Page { case first, controls, revise, conflict }
    let identity: MijiaIdentity
    let round: UUID
    var page: Page = .first
    let token = UUID()
}

struct MijiaDeviceName: Equatable {
    let base: String
    let suffix: String
    let full: String
    let duplicate: Bool
    var title: String { base + suffix }
    var qualifier: String { duplicate ? full : "" }
}

enum MijiaOperationPhase { case idle, waiting, unknown }

@MainActor protocol MijiaReviewOperations: AnyObject {
    func phase(for key: MijiaIdentity) -> MijiaOperationPhase
    func discardDraft(for key: MijiaIdentity)
}

// Resolve a single device card for one exact specification version. Lookups for
// display and dispatch use the same map, including its unresolved omissions.
struct MijiaFeatureNames {
    enum Key: Hashable { case property(Int, Int), action(Int, Int) }
    struct Item {
        let key: Key
        let part: String
        let name: String
    }
    private let labels: [Key: String]

    init(_ items: [Item]) {
        let names = Dictionary(grouping: items, by: \.name)
        let keys = Dictionary(grouping: items, by: \.key)
        let candidates = items.map { item -> (Key, String) in
            let name = item.name
            let part = item.part
            guard names[name]?.count != 1, !part.isEmpty else { return (item.key, name) }
            if name == "开关", let button = ["左键", "中键", "右键"].first(where: { part.hasPrefix($0) }) {
                return (item.key, button)
            }
            if part.hasSuffix(name) { return (item.key, part) }
            return (item.key, name.hasPrefix(part) ? name : part + name)
        }
        var allowed = [Key: String]()
        for (label, group) in Dictionary(grouping: candidates, by: { $0.1 }) {
            guard !label.isEmpty, group.count == 1, let key = group.first?.0, keys[key]?.count == 1 else { continue }
            allowed[key] = label
        }
        labels = allowed
    }

    subscript(_ key: Key) -> String? { labels[key] }
}

struct MijiaConfirmation: Codable, Equatable {
    let identity: MijiaIdentity
    let sourceRoom: String?
    let localRoom: String?
    var grant: UUID? = UUID()
}

extension MijiaInventory {
    func displayName(_ device: MijiaDevice) -> MijiaDeviceName {
        let base = device.hasDisplayName ? device.name : MijiaCopy.device
        let others = devices.filter { $0.id != device.id && $0.comparisonName == device.comparisonName }
        let near = others.contains { $0.roomID == device.roomID }
        let far = others.contains { $0.roomID != device.roomID }
        let room = home.rooms.first { $0.id == device.roomID }?.name ?? ""
        let suffix = near ? device.part.map { " " + $0 } ?? "" : ""
        let prefix = far && !room.isEmpty && !base.contains(room) ? room : ""
        return MijiaDeviceName(base: base, suffix: suffix, full: prefix + base + suffix, duplicate: !others.isEmpty)
    }

    func clashes(_ device: MijiaDevice, in room: String?) -> Bool {
        devices.contains { other in
            other.id != device.id && other.comparisonName == device.comparisonName &&
                other.roomID == room && other.part == device.part
        }
    }

    func canIdentify(_ device: MijiaDevice) -> Bool {
        guard device.model?.isEmpty == false, device.hasDisplayName else { return false }
        return hasUniqueRoute(device)
    }

    private func hasUniqueRoute(_ device: MijiaDevice) -> Bool {
        // Also closes previously confirmed routes when reconciling old ledgers.
        guard !device.malformedRoute, MijiaCommandTarget.canAddress(device.id) else { return false }
        if device.parentID != nil && parent(of: device)?.model?.isEmpty != false { return false }
        guard let parentID = device.parentID, let channel = device.channelID else { return true }
        return !devices.contains { $0.id != device.id && $0.parentID == parentID && $0.channelID == channel }
    }

    func identity(_ device: MijiaDevice, account: String) -> MijiaIdentity? {
        guard !account.isEmpty, let model = device.model, !model.isEmpty, hasUniqueRoute(device) else { return nil }
        let parentModel = parent(of: device)?.model
        return MijiaIdentity(account: account, region: "cn", home: home.id, owner: home.owner,
                             did: device.id, model: model, parent: device.parentID, parentModel: parentModel,
                             channel: device.channelID)
    }

    func applying(_ entries: [MijiaIdentity: MijiaConfirmation], account: String) -> Self {
        var result = self
        for (index, row) in devices.enumerated() {
            guard let key = identity(row, account: account), let entry = entries[key] else { continue }
            result.devices[index].confirmed = true
            // A subsequent move in the cloud supersedes a previous local correction.
            if row.roomID == entry.sourceRoom {
                result.devices[index].roomID = entry.localRoom
            }
        }
        return result
    }
}

extension MijiaDevice {
    fileprivate var comparisonName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var hasDisplayName: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        name != id && name != model && name != parentID
    }
}

// Keep opaque installation receipts separate from the protected, non-synchronizing
// Keychain pages. Invalidate the receipt before rewriting even one page. A partial
// replacement, including a failed revocation, must not restore the previous grant.
final class MijiaConfirmationStore {
    typealias Entries = [MijiaIdentity: MijiaConfirmation]
    private let store: MijiaStorage
    private let head = "checks.head"
    private let pageSize = 2048
    private let maxPages = 512
    private var loaded: (generation: String, entries: Entries)?
    private var pendingInvalidation = false
    private(set) var pendingGeneration: String?

    init(_ store: MijiaStorage) { self.store = store }
    func forget() { loaded = nil }

    func reconcile(account: String, homes: [MijiaHome], inventory: MijiaInventory? = nil) throws -> Entries {
        let original = try read()
        var remaining = original.filter { key, _ in
            key.account == account && key.region == "cn" &&
            homes.contains { $0.id == key.home && $0.owner == key.owner }
        }
        if let inventory {
            guard homes.contains(where: { $0.id == inventory.home.id && $0.owner == inventory.home.owner })
            else { throw MijiaFailure.identity }
            var rows = [String: MijiaDevice]()
            for row in inventory.devices {
                guard rows.updateValue(row, forKey: row.id) == nil else { throw MijiaFailure.identity }
            }
            for key in Array(remaining.keys) where key.home == inventory.home.id || rows[key.did] != nil {
                guard let row = rows[key.did], inventory.identity(row, account: account) == key,
                      let binding = remaining[key] else {
                    remaining[key] = nil
                    continue
                }
                if row.roomID != binding.sourceRoom ||
                    (binding.localRoom != nil && !inventory.home.rooms.contains { $0.id == binding.localRoom }) {
                    remaining[key] = MijiaConfirmation(identity: key, sourceRoom: row.roomID, localRoom: row.roomID,
                                                        grant: binding.grant)
                }
            }
        }
        if remaining != original { try replace(remaining) }
        return remaining
    }

    private func put(_ name: String, _ value: String?) throws {
        try store.put(name, value)
        guard try store.get(name) == value else { throw MijiaFailure.storage }
    }

    private func header() throws -> (String, Int)? {
        guard let text = try store.get(head) else { return nil }
        let pieces = text.split(separator: ":", omittingEmptySubsequences: false)
        guard pieces.count == 2, let count = Int(pieces[1]), (1...maxPages).contains(count)
        else { throw MijiaFailure.storage }
        return (String(pieces[0]), count)
    }

    func invalidate() throws {
        if let loaded { pendingGeneration = loaded.generation }
        loaded = nil
        pendingInvalidation = true
        do {
            try store.setCheckReceipt(nil)
            guard try store.checkReceipt() == nil else { throw MijiaFailure.storage }
            pendingInvalidation = false
            pendingGeneration = nil
        } catch {
            // If the installation file is locked, disable the Keychain side too.
            if let (_, count) = try header() { try put(head, "blocked:\(count)") }
            pendingInvalidation = false
            pendingGeneration = nil
            throw error
        }
    }

    func retryInvalidation(_ generation: String) throws {
        guard pendingInvalidation, pendingGeneration == generation else { return }
        guard try header()?.0 == generation else {
            pendingInvalidation = false
            pendingGeneration = nil
            return
        }
        try invalidate()
    }

    // A title retry needs a durable answer, not the current in-memory denial.
    func readForRevision() throws -> Entries {
        return try read(retrying: false)
    }

    func clear() throws {
        loaded = nil
        guard let (_, count) = try header() else { return }
        try invalidate()
        for i in 0..<count { try put("checks.\(i)", nil) }
        try put(head, nil)
    }

    func read(retrying: Bool = true) throws -> Entries {
        if pendingInvalidation && retrying {
            if let pendingGeneration { try retryInvalidation(pendingGeneration) }
            else { try invalidate() }
        }
        guard let (generation, count) = try header() else { return [:] }
        guard let receipt = try store.checkReceipt(), UUID(uuidString: generation) != nil,
              generation == receipt else {
            try clear()
            return [:]
        }
        if retrying, let loaded, loaded.generation == generation { return loaded.entries }
        var encoded = ""
        for i in 0..<count {
            guard let page = try store.get("checks.\(i)") else { throw MijiaFailure.storage }
            encoded += page
        }
        guard let data = Data(base64Encoded: encoded),
              let records = try? JSONDecoder().decode([MijiaConfirmation].self, from: data)
        else { throw MijiaFailure.storage }
        var entries = Entries()
        for record in records {
            guard entries.updateValue(record, forKey: record.identity) == nil else { throw MijiaFailure.storage }
        }
        loaded = (generation, entries)
        return entries
    }

    func replace(_ entries: Entries) throws {
        try invalidate()
        let oldCount = try header()?.1 ?? 0
        let encoded = try JSONEncoder().encode(Array(entries.values)).base64EncodedString()
        let count = entries.isEmpty ? 0 : (encoded.utf8.count + pageSize - 1) / pageSize
        guard count <= maxPages else { throw MijiaFailure.storage }
        let generation = UUID().uuidString
        // Keep a cleanup bound even if a growing write is interrupted.
        if count > oldCount { try put(head, "blocked:\(count)") }
        var remaining = encoded[...]
        for i in 0..<max(count, oldCount) {
            let page = remaining.prefix(pageSize)
            try put("checks.\(i)", i < count ? String(page) : nil)
            remaining = remaining.dropFirst(page.count)
        }
        try put(head, count > 0 ? "\(generation):\(count)" : nil)
        if count > 0 {
            do {
                try store.setCheckReceipt(generation)
                guard try store.checkReceipt() == generation else { throw MijiaFailure.storage }
            } catch {
                try invalidate()
                throw error
            }
        }
        loaded = (generation, entries)
    }
}
