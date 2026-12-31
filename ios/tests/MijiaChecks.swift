import Foundation

private struct CheckFailure: Error {
    let name: String
}

private func require(_ condition: Bool, _ name: String) throws {
    guard condition else { throw CheckFailure(name: name) }
}

final class TestStorage: MijiaStorage {
    var values: [String: String] = [:]
    var installation: String?
    var backup: String?
    var blockedKey: String?
    var blockedWrites = Set<String>()
    var blockedDeletes = Set<String>()
    var canRemoveInstallation = false
    var locked = false
    var unreadable = ""
    var writes = 0
    var failPrimary = false
    var failBackup = false
    var receipt: String?
    var failReceipt = false
    func checkReceipt() throws -> String? { receipt }
    func setCheckReceipt(_ value: String?) throws {
        if failReceipt { throw MijiaFailure.storage }
        receipt = value
    }

    func get(_ name: String) throws -> String? {
        if locked || name == unreadable { throw MijiaFailure.locked }
        return values[name]
    }
    func put(_ name: String, _ value: String?) throws {
        if locked { throw MijiaFailure.locked }
        writes += 1
        if name == blockedKey || (value != nil && blockedWrites.contains(name)) ||
            (value == nil && blockedDeletes.contains(name)) { throw MijiaFailure.storage }
        values[name] = value
    }
    func marker() throws -> String? {
        if unreadable == "file" { throw MijiaFailure.storage }
        return installation
    }
    func mark(_ value: String) throws {
        if failPrimary { throw MijiaFailure.storage }
        installation = value
    }
    func removeReadyMarker() throws {
        guard canRemoveInstallation, try marker() == "ready" else { throw MijiaFailure.storage }
        installation = nil
    }
    func logoutBlock() throws -> String? {
        if unreadable == "backup" { throw MijiaFailure.signing }
        return backup
    }
    func setLogoutBlock(_ value: String?) throws {
        writes += 1
        if failBackup { throw MijiaFailure.storage }
        backup = value
    }
}

@MainActor
private final class FakeCloud: MijiaAPI {
    struct Read {
        let home: Int
        let cursor: String
        let waiting: CheckedContinuation<Any, Error>
    }
    var houseRows: [JSON] = []
    var properties: [JSON] = []
    var failHomes = false
    var rejectNextRead = false
    var repeatAuth = false
    var devices: [Read] = []
    var tickets: [CheckedContinuation<MijiaTicket, Error>] = []
    var polls: [CheckedContinuation<JSON, Error>] = []
    var exchanges = 0
    var renewals = 0
    var renewalError: MijiaFailure?
    var reads = 0
    var nextSession = credentials("100")

    func start() async throws -> MijiaTicket { try await withCheckedThrowingContinuation { tickets.append($0) } }
    func poll(_ url: URL) async throws -> JSON { try await withCheckedThrowingContinuation { polls.append($0) } }
    func exchange(_ reply: JSON, base: MijiaSession) async throws -> MijiaSession {
        exchanges += 1
        return nextSession
    }
    func renew(_ previous: MijiaSession) async throws -> MijiaSession {
        renewals += 1
        if let renewalError { throw renewalError }
        return nextSession
    }
    func read(_ api: ReadAPI, _ payload: JSON, session: MijiaSession) async throws -> Any {
        reads += 1
        switch api {
        case .homes:
            if rejectNextRead || repeatAuth {
                rejectNextRead = false
                throw MijiaFailure.auth
            }
            if failHomes { throw MijiaFailure.disconnected }
            return ["homelist": houseRows]
        case .devices:
            return try await withCheckedThrowingContinuation {
                devices.append(Read(home: payload["home_id"] as? Int ?? -1,
                    cursor: payload["start_did"] as? String ?? "", waiting: $0))
            }
        case .properties: return properties
        }
    }
}

func credentials(_ user: String) -> MijiaSession {
    var data = Dictionary(uniqueKeysWithValues: MijiaVault.fields.map { ($0, "fixture-value") })
    data["userId"] = user
    data["expireTime"] = "4102444800"
    return data
}

private func house(_ id: Int, _ name: String) -> JSON {
    ["id": id, "uid": 100, "name": name, "roomlist": [
        ["id": 7, "name": "示例房间", "dids": ["child-1"]], ["id": 8, "name": "示例空房间"]
    ]]
}

private func ticket(_ id: String) -> MijiaTicket {
    MijiaTicket(qr: URL(string: "https://example.invalid/qr/" + id)!,
        poll: URL(string: "https://example.invalid/poll/" + id)!, base: [:])
}

@MainActor
private func until(_ name: String, _ test: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(2)
    while !test() {
        try require(.now < end, name)
        try await Task.sleep(for: .milliseconds(5))
    }
}

#if !os(iOS)
@main enum CheckMain {
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--request-verification-only") {
            try Check.requestVerification()
        } else if CommandLine.arguments.contains("--late-authorization-refusal-only") {
            try await PropertyChecks.lateAuthorizationRefusal()
        } else if CommandLine.arguments.contains("--late-renewal-refusal-only") {
            try await PropertyChecks.lateRenewalRefusal()
        } else if CommandLine.arguments.contains("--renewal-privacy-only") {
            try await PropertyChecks.renewalPrivacy()
        } else if CommandLine.arguments.contains("--owner-final-only") {
            try await PropertyChecks.ownerFinalBehavior()
        } else if CommandLine.arguments.contains("--natural-expiry-recovery-only") {
            try await PropertyChecks.naturalExpiryRecovery()
        } else if CommandLine.arguments.contains("--initial-renewal-backoff-only") {
            try await PropertyChecks.initialRenewalBackoff()
        } else if CommandLine.arguments.contains("--renewal-backoff-only") {
            try await PropertyChecks.renewalRecoveryBackoff()
        } else if CommandLine.arguments.contains("--renewal-valid-session-only") {
            try await PropertyChecks.renewalRequiresValidSession()
        } else if CommandLine.arguments.contains("--renewal-fallback-only") {
            try await PropertyChecks.renewalFallbackLoad()
        } else if CommandLine.arguments.contains("--renewal-extra-receipts-only") {
            try await PropertyChecks.renewalExtraReceipts()
        } else if CommandLine.arguments.contains("--ownership-order-only") {
            try await PropertyChecks.foreignOwnershipOrder()
        } else if CommandLine.arguments.contains("--late-write-security-only") {
            try await PropertyChecks.lateWriteIsolation()
        } else if CommandLine.arguments.contains("--late-read-security-only") {
            try await PropertyChecks.lateReadIsolation()
        } else if CommandLine.arguments.contains("--renewal-security-only") {
            try await PropertyChecks.renewalIsolationReceipt()
        } else if CommandLine.arguments.contains("--refresh-gestures-only") {
            try await PropertyChecks.refreshPreservesInteractions()
        } else if CommandLine.arguments.contains("--background-writes-only") {
            try await PropertyChecks.backgroundWriteReceipts()
        } else if CommandLine.arguments.contains("--write-redirect-scope-only") {
            try await PropertyChecks.writeRedirectScope()
        } else if CommandLine.arguments.contains("--renew-supersession-only") {
            try await PropertyChecks.renewalCurtainSupersession()
        } else if CommandLine.arguments.contains("--renew-background-only") {
            try await PropertyChecks.renewalInterruption(.background)
        } else if CommandLine.arguments.contains("--renew-redirect-only") {
            try await PropertyChecks.renewalInterruption(.redirect)
        } else if CommandLine.arguments.contains("--renew-receipt-fences-only") {
            try await PropertyChecks.renewalReceiptFences()
        } else if CommandLine.arguments.contains("--renew-results-only") {
            try await PropertyChecks.renewedWriteResults()
        } else if CommandLine.arguments.contains("--brightness-draft-only") {
            try await PropertyChecks.changedBrightnessDraft()
        } else if CommandLine.arguments.contains("--poll-failure-only") {
            try await PropertyChecks.pollingFailureIsolation()
        } else if CommandLine.arguments.contains("--wire-failure-only") {
            try await PropertyChecks.malformedAndUnknownWire()
        } else if CommandLine.arguments.contains("--write-scope-only") {
            try await PropertyChecks.writeFailureIsolation()
        } else if CommandLine.arguments.contains("--expiry-only") {
            try await PropertyChecks.expiryWhileIdle()
            try await PropertyChecks.expiredCardBeforeWatcher()
        } else if CommandLine.arguments.contains("--redirect-only") {
            try await PropertyChecks.redirectedWrite()
        } else if CommandLine.arguments.contains("--diffuser-omission-only") {
            try await PropertyChecks.diffuserAfterOmission()
        } else if CommandLine.arguments.contains("--request-scope-only") {
            try await PropertyChecks.requestFailureScopes()
            try await PropertyChecks.optionalInventoryFailure()
        } else if CommandLine.arguments.contains("--house-room-only") {
            try await PropertyChecks.houseRoomSwitch()
            try await PropertyChecks.houseRoomPermissions()
            try await PropertyChecks.housePendingWork()
            try await PropertyChecks.houseHoldScope()
            try await PropertyChecks.houseRemoteScope()
        } else if CommandLine.arguments.contains("--cleanup-only") {
            try await Check.logoutFaults()
        } else if CommandLine.arguments.contains("--living-curtain-only") {
            try await Check.livingCurtain()
            try await PropertyChecks.livingCurtain()
        } else {
            try await Check.run()
            try await PropertyChecks.run()
        }
    }
}
#endif

enum Check {
    @MainActor static func run() async throws {
        try requestVerification()
        try await verifiedEmptyInventory()
        try await reconnectBeforeInventory()
        try reviewCopy()
        try reviewNames()
        try await livingCurtain()
        try reviewStorage()
        try await firstRetry()
        try await deviceAuth()
        try await interruptedRenewal()
        try await renewalRounds()
        try await refreshFeedback()
        try await inventory()
        try await powerReadings()
        try await expiry()
        try await login()
        try vault()
        try await logoutFaults()
        print("PASS I1 Swift fake cloud and storage")
    }

    @MainActor static func requestVerification() throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        let old = credentials("100")
        try vault.logout()
        try vault.save(old)
        func candidate(_ data: MijiaSession) throws -> MijiaVault.RejectionCandidate {
            guard let authorization = try vault.rejectionCandidate(for: data) else {
                throw CheckFailure(name: "current authorization unavailable")
            }
            return authorization
        }
        func expectScan(_ reason: String) throws {
            do {
                _ = try MijiaVault(storage).load()
                throw CheckFailure(name: reason)
            } catch MijiaFailure.auth {}
        }
        let oldAuthorization = try candidate(old)
        let first = try vault.beginRequest(oldAuthorization)
        let second = try vault.beginRequest(oldAuthorization)
        try vault.finishRequest(oldAuthorization, second, .verified)
        try expectScan("out-of-order success cleared outstanding request")
        try vault.finishRequest(oldAuthorization, first, .unknown)
        let prior = try vault.unresolvedRequests(oldAuthorization)
        let inventory = try vault.beginRequest(oldAuthorization)
        let parallel = try vault.beginRequest(oldAuthorization)
        try vault.finishRequest(oldAuthorization, parallel, .unknown)
        try vault.finishRequest(oldAuthorization, inventory, .verified, verifiedByInventory: prior)
        try expectScan("inventory cleared an unknown response that arrived during refresh")
        let renewal = try vault.beginRequest(oldAuthorization)
        try vault.verifyRequest(oldAuthorization, renewal)
        var updated = old
        updated["ua"] = "renewed-fixture"
        try vault.saveRenewed(updated, replacing: oldAuthorization, request: renewal)
        try expectScan("credential promotion released the check before complete inventory")
        let newAuthorization = try candidate(updated)
        let awaitingInventory = try vault.unresolvedRequests(newAuthorization)
        let newInventory = try vault.beginRequest(newAuthorization)
        try vault.finishRequest(oldAuthorization, renewal, .rejected)
        try vault.finishRequest(newAuthorization, newInventory, .verified, verifiedByInventory: awaitingInventory)
        try require(try MijiaVault(storage).load() == updated, "early or stale result changed the current generation")
        let refusal = try vault.beginRequest(newAuthorization)
        let unrelated = try vault.beginRequest(newAuthorization)
        try vault.finishRequest(newAuthorization, refusal, .rejected)
        do {
            _ = try vault.beginRequest(newAuthorization)
            throw CheckFailure(name: "a refused generation could send another ordinary request")
        } catch MijiaFailure.auth {}
        try vault.finishRequest(newAuthorization, unrelated, .verified,
                                verifiedByInventory: vault.unresolvedRequests(newAuthorization))
        try expectScan("a same-generation success cleared an explicit refusal")
        let other = credentials("200")
        try vault.saveAuthenticated(other)
        try require(try MijiaVault(storage).load() == other, "explicit authentication inherited prior request state")
        print("PASS authenticated request markers, concurrent results, renewal promotion and account isolation")
    }

    @MainActor private static func verifiedEmptyInventory() async throws {
        for denyArchive in [false, true] {
            let storage = TestStorage()
            let vault = MijiaVault(storage)
            let cloud = FakeCloud()
            try vault.logout()
            try vault.save(credentials("100"))
            cloud.houseRows = [house(20, "旧家庭")]
            let ui = MijiaControl(api: cloud, vault: vault)
            ui.attach()
            try await until("empty archive test seeded inventory") { cloud.devices.count == 1 }
            cloud.devices[0].waiting.resume(returning:["device_info":[["did":"old-item"]]])
            try await until("nonempty archive persisted") { vault.snapshot(account:"100")?.selected == "20" }
            let oldArchive = storage.values["snapshot"]
            if denyArchive { storage.blockedWrites.insert("snapshot") }
            cloud.houseRows = []
            let before = cloud.reads
            ui.refresh()
            try await until("empty archive result settled") { ui.state.load != .loading }
            let cold = MijiaControl(api:cloud,vault:MijiaVault(storage))
            ui.detach()
            cold.network(available:false,changed:true)
            cold.attach()
            try require(cold.state.homes.isEmpty && cold.state.selected == nil && cold.state.inventory == nil &&
                        cloud.reads == before + 1 && cloud.devices.count == 1,
                        "offline restart never exposes the replaced household or sends requests")
            if denyArchive {
                try require(cold.state.page == .expired && storage.values["snapshot"] == oldArchive,
                            "archive write failure keeps the guard and retains the old archive")
            } else {
                try require(cold.state.page == .home && vault.snapshot(account:"100")?.homes.isEmpty == true,
                            "verified empty archive reopens without authentication")
            }
            cold.detach()
        }
        print("PASS empty inventory archive readback precedes authorization release; denied archive stays fenced")
    }

    @MainActor private static func reconnectBeforeInventory() async throws {
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let api = FakeCloud()
        api.houseRows = [house(20, "示例屋")]
        let ui = MijiaControl(api: api, vault: vault)
        ui.network(available: false, changed: true)
        ui.attach()
        try require(ui.state.showsRetry && ui.state.retryDisabled && api.reads == 0, "first offline")
        ui.network(available: true, changed: true)
        try await until("first reconnect") { api.devices.count == 1 }
        try require(ui.state.showsRetry && ui.state.retryDisabled && !ui.state.networkUnavailable,
                    "reconnecting empty list keeps visible retry disabled")
        ui.refresh()
        try await Task.sleep(for: .milliseconds(20))
        try require(api.devices.count == 1 && api.reads == 2, "reconnect tap ignored")
        api.devices[0].waiting.resume(throwing: MijiaFailure.disconnected)
        try await until("reconnect failure") { ui.state.load == .failed }
        try require(ui.state.showsRetry && !ui.state.retryDisabled, "online retry restored")
        ui.refresh()
        try await until("retry after reconnection") { api.devices.count == 2 }
        try require(!ui.state.showsRetry && ui.state.load == .loading, "manual retry shows loading")
        api.devices[1].waiting.resume(returning: ["device_info": [["did": "present"]]])
        try await until("manual retry loaded") { ui.state.load == .loaded }
        try require(ui.state.inventory?.devices.first?.id == "present" && !ui.state.showsRetry, "list visible")
        ui.refresh()
        try await until("refresh with cache") { api.devices.count == 3 }
        try require(ui.state.canBrowseRows && !ui.state.retryDisabled, "existing list still interactive")
        api.devices[2].waiting.resume(returning: ["device_info": []])
        try await until("cached refresh done") { ui.state.load == .loaded }
        print("PASS reconnect before first inventory, disabled tap, failure, manual retry and cached refresh")
    }

    private static func reviewCopy() throws {
        try require(MijiaCopy.guideSections.contains { $0.0 == "窗帘" } &&
                    !MijiaCopy.guideSections.contains { $0.0 == "首次核对" || $0.0 == "核对错了" },
                    "use guide matches direct controls")
        for (raw, text) in [("制冷", "制冷"), ("中", "中档"), ("数字电视", "数字电视"),
                            ("中上", "中上"), ("「不固定」", "不固定")] {
            try require(MijiaCopy.confirmOption("模式", value: raw) == "模式改成「\(text)」？",
                        "confirmation uses the same option formatting")
        }
        try require(MijiaCopy.guideSections.map { $0.0 } == ["设备","窗帘","热水器","插座","网关路由"] &&
                    MijiaCopy.guideSections[0].1 == "点可控设备打开控制卡。开关暂无状态时，点按刷新，长按可选开启或关闭。只读设备的状态显示在列表里。" &&
                    MijiaCopy.guideSections[1].1 == "方向已知时左关右开。拖动位置滑条，松手发送。移动中可点「暂停」。",
                    "approved five guide sections and exact copy")
        try require(MijiaPurifierMode.allCases.map(\.title) == ["自动", "睡眠", "强劲"] &&
                    MijiaPurifierMode(rawValue: 3) == nil, "None has no selected control")
        print("PASS review, quoted choices, percent, temperature, period, alarm and purifier")
    }

    private static func reviewNames() throws {
        let rooms = [MijiaRoom(id: "a", name: "客厅", members: []),
                     MijiaRoom(id: "b", name: "主卧", members: [])]
        let home = MijiaHome(id: "fixture", owner: "100", name: "合成", rooms: rooms)
        func row(_ id: String, _ name: String, _ room: String?, _ part: String? = nil) -> MijiaDevice {
            MijiaDevice(id: id, name: name, model: "mock.device", specType: nil, parentID: nil,
                        roomID: room, online: true, part: part)
        }
        let a = row("1", "吸顶灯", "a"), b = row("2", "吸顶灯", "b")
        var list = MijiaInventory(home: home, devices: [a, b])
        let main = list.displayName(b)
        try require(main.title == "吸顶灯" && main.full == "主卧吸顶灯" &&
                    !list.clashes(a, in: "a") && list.clashes(a, in: "b"), "same=1")
        let padded = row("spaced", "  吸顶灯　\n", "b")
        list.devices = [a, padded]
        try require(list.displayName(a).duplicate && list.displayName(padded).duplicate &&
                    list.clashes(a, in: "b") && list.clashes(padded, in: "a"), "trim both sides before comparing")
        let named = row("3", "主卧吸顶灯", "b")
        list.devices = [named, row("4", named.name, "a")]
        try require(list.displayName(named).full == named.name, "no repeated room prefix")
        let left = row("1", "墙壁开关", "a", "左键"), right = row("2", "墙壁开关", "a", "右键")
        list.devices = [left, right]
        try require(list.displayName(left).title == "墙壁开关 左键" && list.displayName(right).full == "墙壁开关 右键" &&
                    !list.clashes(left, in: "a"), "same=2")
        list.devices.append(row("3", "墙壁开关", "b"))
        try require(list.displayName(left).full == "客厅墙壁开关 左键", "near and far")
        list.devices = [left]
        try require(list.displayName(left).title == "墙壁开关" && list.displayName(left).qualifier.isEmpty,
                    "no qualifier without a duplicate")
        list.devices = [a, row("2", "吸顶灯", "a")]
        try require(list.clashes(a, in: "a"), "same=3")
        let none = row("3", "吸顶灯", nil)
        list.devices = [none, b]
        try require(list.displayName(none).full == "吸顶灯" && list.displayName(b).full == "主卧吸顶灯", "same=4")
        list.devices = [none, row("4", "吸顶灯", nil)]
        try require(list.clashes(none, in: nil), "same=5")
        let ac = MijiaDeviceName(base: "空调", suffix: "", full: "主卧空调", duplicate: true)
        let speaker = MijiaDeviceName(base: "音箱", suffix: "", full: "主卧音箱", duplicate: true)
        try require(MijiaCopy.confirmFeature(ac, "辅热", enabled: true) == "开启主卧空调辅热？" &&
                    MijiaCopy.confirmFeature(ac, "减少出风口滴水", enabled: false) == "关闭主卧空调「减少出风口滴水」？" &&
                    MijiaCopy.confirmOption(ac, "制冷力度", value: "弱冷") == "主卧空调制冷力度改成「弱冷」？" &&
                    MijiaCopy.confirmPeriod(speaker, from: "22:00", to: "07:00") == "主卧音箱 22:00 到 07:00 勿扰？" &&
                    MijiaCopy.speakerPrompt(speaker, execute: false) == "让主卧音箱念出来？", "same-name safety confirmation")
        let names = MijiaFeatureNames([
            .init(key: .property(2, 1), part: "指示灯", name: "开关"),
            .init(key: .property(3, 1), part: "左键", name: "开关"),
            .init(key: .property(4, 1), part: "右键", name: "开关"),
            .init(key: .action(2, 1), part: "设备", name: "重置"),
            .init(key: .action(2, 2), part: "设备", name: "重置")
        ])
        try require(names[.property(2, 1)] == "指示灯开关" && names[.property(3, 1)] == "左键" &&
                    names[.property(4, 1)] == "右键" && names[.action(2, 1)] == nil && names[.action(2, 2)] == nil,
                    "collision after qualification blocks both actions")
        print("PASS same=1...5, qualifiers, card features and hidden ambiguous actions")
    }

    @MainActor static func livingCurtain() async throws {
        try await directDeviceCards()
        try snapshotAndMigration()
    }

    @MainActor private static func directDeviceCards() async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        try vault.logout()
        try vault.save(credentials("100"))
        let property = MijiaCatalog.properties.first { $0.line == 1314 }!
        let spec = property.specs[0]
        let api = FakeCloud()
        api.houseRows = [house(20, "示例")]
        let ui = MijiaControl(api: api, vault: vault)
        ui.attach()
        try await until("device request") { api.devices.count == 1 }
        func lamp(_ did: String, _ name: String, _ room: String, online: Bool = true) -> JSON {
            ["did": did, "name": name, "model": property.model, "spec_type": spec, "room_id": room, "isOnline": online]
        }
        api.devices[0].waiting.resume(returning: ["device_info": [lamp("a", "同名", "7"), lamp("b", "同名", "7")]])
        try await until("direct card inventory") { ui.state.load == .loaded }
        ui.beginReview("a")
        try require(ui.state.review?.identity.did == "a", "first device opens directly")
        ui.cancelReview()
        ui.beginReview("b")
        try require(ui.state.review?.identity.did == "b", "same-room same-name device opens directly")
        ui.refresh()
        try await until("refresh devices") { api.devices.count == 2 }
        api.devices[1].waiting.resume(returning: ["device_info": [lamp("b", "新名", "8"), lamp("a", "同名", "7", online: false)]])
        try await until("fresh list") { ui.state.load == .loaded }
        try require(ui.state.review?.identity.did == "b" && ui.state.inventory?.devices.first?.name == "新名" &&
                    ui.state.inventory?.devices.first?.roomID == "8", "renamed or moved device keeps exact card")
        ui.cancelReview()
        ui.beginReview("a")
        try require(ui.state.review == nil && ui.commandContext("a") == nil, "offline device remains blocked")
        ui.detach()
        print("PASS direct cards, same-name DIDs, cloud names and rooms, offline admission")
    }

    private static func snapshotAndMigration() throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        try vault.logout()
        try vault.save(credentials("100"))
        let key = MijiaIdentity(account: "100", region: "cn", home: "20", owner: "100",
                                did: "a", model: "sample", parent: nil, parentModel: nil)
        let grant = UUID()
        let record = MijiaPending(spec: "example", line: 1314, value: 0, previous: 1)
        try vault.confirmations.replace([key: .init(identity: key, sourceRoom: "7", localRoom: "8", grant: grant)])
        try vault.savePending(record, for: grant)
        storage.blockedKey = "pending." + grant.uuidString
        do { try vault.migrateChecks(account: "100"); throw CheckFailure(name: "migration write fault") }
        catch MijiaFailure.storage {}
        try require(storage.values["checks.head"] != nil, "migration can resume")
        storage.blockedKey = nil
        try MijiaVault(storage).migrateChecks(account: "100")
        let pending = try vault.pending(for: key)
        try require(pending == record && storage.values["checks.head"] == nil && storage.receipt == nil &&
                    storage.values["pending." + grant.uuidString] == nil, "migration retains unresolved safety and clears old placement")
        let snapshot = MijiaSnapshot(account: "100", selected: "20", homes: [], inventories: [:], readings: [:], sensors: [:])
        try vault.saveSnapshot(snapshot)
        try require(MijiaVault(storage).snapshot(account: "100") == snapshot &&
                    !storage.values["snapshot", default: ""].contains("fixture-value"), "cold snapshot contains no session secrets")
        storage.values["snapshot"] = "invalid"
        try require(vault.snapshot(account: "100") == nil, "bad snapshot ignored")
        try vault.saveSnapshot(snapshot)
        try vault.save(credentials("200"))
        let dormant = try vault.pending(for: key)
        try require(storage.values["snapshot"] == nil && dormant == record, "different account hides the snapshot and retains the scoped journal")
        try vault.requireActiveAccount("200")
        do { try vault.requireActiveAccount("100"); throw CheckFailure(name: "dormant journal granted old account authority") }
        catch MijiaFailure.identity {}
        print("PASS legacy migration retry, safe journal, damaged snapshot, and account isolation")
    }

    private static func reviewStorage() throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        try vault.logout()
        try vault.save(credentials("100"))
        var entries = MijiaConfirmationStore.Entries()
        for i in 1...127 {
            let key = MijiaIdentity(account: "100", region: "cn", home: "20", owner: "100",
                                    did: "fake-\(i)", model: "mock.lamp", parent: nil, parentModel: nil)
            entries[key] = MijiaConfirmation(identity: key, sourceRoom: "7", localRoom: "8")
        }
        try vault.confirmations.replace(entries)
        let reloaded = try MijiaVault(storage).confirmations.read()
        try require(reloaded == entries && storage.values["checks.1"] != nil, "paged protected storage")
        let other = MijiaHome(id: "20", owner: "200", name: "同名", rooms: [])
        let ownerChange = try vault.confirmations.reconcile(account: "100", homes: [other])
        try require(ownerChange.isEmpty, "shared home owner change")
        let home = MijiaHome(id: "20", owner: "100", name: "同名", rooms: [])
        let key = MijiaIdentity(account: "100", region: "other", home: "20", owner: "100",
                                did: "fake-1", model: "mock.lamp", parent: nil, parentModel: nil)
        try vault.confirmations.replace([key: MijiaConfirmation(identity: key, sourceRoom: nil, localRoom: nil)])
        let foreign = try vault.confirmations.reconcile(account: "100", homes: [home])
        try require(foreign.isEmpty, "different service region")
        try vault.confirmations.replace(entries)
        let count = storage.writes
        storage.unreadable = "checks.0"
        do { _ = try MijiaVault(storage).confirmations.read(); throw CheckFailure(name: "unreadable page") }
        catch MijiaFailure.locked {}
        try require(storage.writes == count, "read failure causes no cleanup")
        storage.unreadable = ""
        storage.failReceipt = true
        do { try vault.confirmations.replace([:]); throw CheckFailure(name: "receipt failure") }
        catch MijiaFailure.storage {}
        storage.failReceipt = false
        let afterFault = try MijiaVault(storage).confirmations.read()
        try require(afterFault.isEmpty, "independent guard rejects previous generation")
        try vault.confirmations.replace(entries)
        storage.locked = true
        storage.failReceipt = true
        do { try vault.confirmations.replace([:]); throw CheckFailure(name: "both guards blocked") }
        catch MijiaFailure.locked {}
        storage.locked = false
        storage.failReceipt = false
        let recovered = try vault.confirmations.read()
        try require(recovered.isEmpty, "in-process lock persists until invalidation can be saved")
        try vault.confirmations.replace(entries)
        storage.blockedKey = "checks.1"
        do { try vault.confirmations.replace(entries); throw CheckFailure(name: "partial page update") }
        catch MijiaFailure.storage {}
        storage.blockedKey = nil
        let partial = try MijiaVault(storage).confirmations.read()
        try require(partial.isEmpty, "partial ledger never restored")
        try vault.confirmations.replace(entries)
        try vault.logout()
        try require(storage.values.isEmpty && storage.receipt == nil, "logout removes binding pages")
        try vault.save(credentials("100"))
        try vault.confirmations.replace(entries)
        storage.installation = nil
        let session = try MijiaVault(storage).load()
        try require(session == nil && storage.values.isEmpty && storage.receipt == nil, "reinstall drops bindings")
        print("PASS 127 synthetic entries, read fault protection, independent guard, logout and reinstall")
    }

    @MainActor private static func firstRetry() async throws {
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let api = FakeCloud()
        api.houseRows = [house(20, "甲")]
        let ui = MijiaControl(api: api, vault: vault)
        ui.attach()
        try await until("first device read") { api.devices.count == 1 }
        api.devices[0].waiting.resume(throwing: MijiaFailure.disconnected)
        try await until("first read failed") { ui.state.showsRetry }
        try require(ui.state.inventory == nil && !ui.state.networkUnavailable, "online retry without list")
        ui.refresh()
        try await until("manual retry in flight") { api.devices.count == 2 }
        let loading = ui.state
        ui.refresh()
        try await Task.sleep(for: .milliseconds(25))
        try require(loading.inventory == nil && loading.load == .loading && !loading.showsRetry &&
                    api.devices.count == 2 && api.reads == 4, "manual retry replaces button and coalesces taps")
        api.devices[1].waiting.resume(returning: ["device_info": []])
        try await until("original retry still accepted") { ui.state.load == .loaded }
        print("PASS empty-list manual retry, loading and repeat tap")
    }

    @MainActor private static func deviceAuth() async throws {
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let api = FakeCloud()
        api.houseRows = [house(20, "甲")]
        let ui = MijiaControl(api: api, vault: vault)
        ui.attach()
        try await until("devices auth read") { api.devices.count == 1 }
        api.devices[0].waiting.resume(throwing: MijiaFailure.auth)
        try await until("devices auth replayed read only") { api.devices.count == 2 }
        try require(api.reads == 4 && api.renewals == 1 && !ui.state.canBrowseRows &&
                    api.devices[1].home == 20, "single renewal and one complete read")
        api.devices[1].waiting.resume(throwing: MijiaFailure.auth)
        try await until("repeat device auth denied") { ui.state.page == .expired }
        try require(ui.state.diagnostic == .auth && !ui.state.canBrowseRows && api.renewals == 1 &&
                    api.reads == 4 && ui.state.inventory == nil, "repeat denial stops without publishing devices")
        print("PASS device read denied twice, one renewal, no loop")
    }

    @MainActor private static func interruptedRenewal() async throws {
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let api = FakeCloud()
        api.houseRows = [house(20, "甲")]
        let ui = MijiaControl(api: api, vault: vault)
        ui.attach()
        try await until("before interruption") { api.devices.count == 1 }
        api.devices[0].waiting.resume(returning: ["device_info": [["did": "old"]]])
        try await until("original list") { ui.state.load == .loaded }
        api.rejectNextRead = true
        ui.refresh()
        try await until("renewed read pending") { api.devices.count == 2 }
        ui.network(available: false, changed: true)
        try require(ui.state.load == .failed && ui.state.diagnostic == .disconnected &&
                    ui.state.inventory == nil && !ui.state.canBrowseRows &&
                    vault.snapshot(account: "100")?.inventories["20"]?.devices.first?.id == "old" &&
                    api.renewals == 1 && api.reads == 5, "interruption gates stale inventory")
        ui.network(available: true, changed: true)
        try await until("reconnect read") { api.devices.count == 3 }
        api.devices[2].waiting.resume(returning: ["device_info": [["did": "new"]]])
        try await until("reconnect success") { ui.state.load == .loaded }
        api.devices[1].waiting.resume(returning: ["device_info": [["did": "stale"]]])
        try await Task.sleep(for: .milliseconds(25))
        try require(api.renewals == 1 && api.reads == 7 && ui.state.canBrowseRows && ui.state.diagnostic == nil &&
                    ui.state.inventory?.devices.first?.id == "new", "recovery ignores late renewed read")
        print("PASS disconnect during renewed read, one recovery, stale response isolated")
    }

    @MainActor private static func renewalRounds() async throws {
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let api = FakeCloud()
        let ui = MijiaControl(api: api, vault: vault)
        ui.attach()
        try await until("initial empty home list") { ui.state.load == .loaded }
        for round in 1...2 {
            let prior = api.reads
            api.rejectNextRead = true
            ui.refresh()
            try await until("auth read") { api.reads > prior }
            try await until("renewal terminated") { ui.state.page == .expired || ui.state.load == .loaded }
            try require(api.renewals == round && api.reads == prior + 2,
                        "each independent auth failure gets exactly one renewed read")
            try require(ui.state.page == .home && ui.state.homesResolved, "empty list is a complete read")
        }
        let before = api.reads
        api.repeatAuth = true
        ui.refresh()
        try await until("second denial stops") { ui.state.page == .expired }
        try require(api.renewals == 3 && api.reads == before + 2, "no renewal loop")
        print("PASS independent renewals, one read after success, persistent auth stops")
    }

    @MainActor private static func refreshFeedback() async throws {
        let vault = MijiaVault(TestStorage())
        try vault.logout()
        try vault.save(credentials("100"))
        let api = FakeCloud()
        api.houseRows = [house(20, "甲"), house(10, "乙")]
        let ui = MijiaControl(api: api, vault: vault)
        let rows: [JSON] = [["did": "a", "room_id": 7], ["did": "b", "room_id": 7], ["did": "c"]]
        func finish(_ index: Int, _ entries: [JSON]) async throws {
            try await until("read started") { api.devices.count > index }
            api.devices[index].waiting.resume(returning: ["device_info": entries])
            try await until("read committed") { ui.state.load == .loaded }
        }
        ui.attach()
        try await finish(0, rows)
        let original = ui.state.rowSlots
        try require(original == [.home("100", "20"), .room("7"), .device("a"), .device("b"),
                                 .room("8"), .room(nil), .device("c")], "visible row order")
        ui.foreground(false)
        ui.foreground(true)
        try require(ui.state.canBrowseRows && !ui.state.showRefreshIndicator, "immediate automatic refresh")
        try await Task.sleep(for: .milliseconds(100))
        try require(!ui.state.showRefreshIndicator, "fast refresh does not flash")
        try await until("slow automatic spinner") { ui.state.showRefreshIndicator }
        try require(ui.state.canBrowseRows, "slow refresh does not block the loaded list")
        try await finish(1, rows)
        try require(ui.state.rowSlots == original && !ui.state.showRefreshIndicator, "unchanged refresh")
        ui.refresh()
        try require(ui.state.canBrowseRows && ui.state.showRefreshIndicator, "manual spinner immediately")
        var changed = rows
        changed[0]["isOnline"] = false
        try await finish(2, [changed[2], changed[0], changed[1]])
        try require(ui.state.rowSlots == original, "property and cross-group ordering do not move rows")
        ui.refresh()
        try await finish(3, [rows[1], rows[0], rows[2]])
        try require(ui.state.rowSlots != original, "same-room reorder moves rows")
        ui.foreground(true)
        try await until("superseded refresh") { api.devices.count == 5 }
        ui.select(ui.state.homes[1])
        try require(!ui.state.canBrowseRows && ui.state.inventory == nil, "switch hides old inventory")
        try await finish(5, [])
        api.devices[4].waiting.resume(throwing: MijiaFailure.disconnected)
        try await Task.sleep(for: .milliseconds(450))
        try require(!ui.state.showRefreshIndicator && ui.state.selected?.id == "10", "stale timer discarded")
        ui.select(ui.state.homes[0])
        try require(!ui.state.canBrowseRows && ui.state.inventory == nil && !ui.state.showRefreshIndicator,
                    "known target is hidden until the new household list succeeds")
        try await finish(6, rows)
        ui.network(available: false, changed: true)
        try require(!ui.state.canBrowseRows && ui.state.rowSlots != original, "failed read moves retry row")
        let offlineRows = ui.state.rowSlots
        let reads = api.reads
        ui.refresh()
        try require(ui.state.networkUnavailable && ui.state.showsRetry && reads == api.reads,
                    "offline shows a disabled retry without sending reads")
        ui.network(available: true, changed: true)
        try require(ui.state.canBrowseRows, "reconnect allows browsing the cached house")
        try require(!ui.state.networkUnavailable && ui.state.rowSlots == offlineRows,
                    "reconnect keeps the retry and existing rows in place")
        try await finish(7, rows)
        try require(ui.state.canBrowseRows && ui.state.rowSlots == original, "recovered current inventory")
        print("PASS automatic/manual refresh, current row order, stale timers, switching and recovery")
    }

    @MainActor private static func powerReadings() async throws {
        let cloud = FakeCloud()
        cloud.properties = [
            ["did": "on", "siid": 2, "piid": 1, "code": 0, "value": true],
            ["did": "off", "siid": 2, "piid": 1, "code": 0, "value": false],
            ["did": "failed", "siid": 2, "piid": 1, "code": -1, "value": false],
            ["did": "absent", "siid": 2, "piid": 1, "code": 0]
        ]
        let lamps = ["on", "off", "failed", "absent", "omitted"].map {
            MijiaDevice(id: $0, name: "示例灯", model: "cuco.light.sl4",
                specType: "urn:miot-spec-v2:device:light:0000A001:cuco-sl4:1",
                parentID: nil, roomID: nil, online: true)
        }
        let home = MijiaHome(id: "1", owner: "100", name: "示例", rooms: [])
        let reader = MijiaInventoryReader(api: cloud, session: credentials("100"))
        let inventory = try await reader.readLampStates(MijiaInventory(home: home, devices: lamps))
        try require(inventory.devices.map(\.powered) == [true, false, nil, nil, nil],
                    "only successful power readings distinguish on from off")
    }

    @MainActor private static func expiry() async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        try vault.logout()
        try vault.save(credentials("100"))
        let api = FakeCloud()
        api.houseRows = [house(20, "原房"), house(10, "其他房")]
        let backoffClock = ContinuousClock.now + .seconds(10)
        let ui = MijiaControl(api: api, vault: vault, sessionTiming:.init(retryNow:{backoffClock}))
        ui.attach()
        try await until("initial home") { api.devices.count == 1 }
        api.devices[0].waiting.resume(returning: ["device_info": [["did": "original"]]])
        try await until("initial inventory") { ui.state.load == .loaded }
        let original = ui.state.inventory
        let alternate = ui.state.homes[1]
        // Leave a non-cooperative old read in flight across expiry and the next login.
        ui.refresh()
        try await until("stale read") { api.devices.count == 2 }
        api.renewalError = .rejected
        ui.refresh()
        try await until("request before expiry") { api.devices.count == 3 }
        api.devices[2].waiting.resume(throwing: MijiaFailure.auth)
        try await until("rejected renewal") { ui.state.page == .expired }
        try require(original != nil && ui.state.inventory == nil && ui.state.selected == nil && ui.state.homes.isEmpty &&
                    vault.snapshot(account:"100")?.inventories["20"] == original,
                    "expired home retains the snapshot in storage only")
        let reads = api.reads
        let writes = storage.writes
        ui.select(alternate)
        ui.refresh()
        ui.foreground(true)
        ui.network(available: true, changed: true)
        await Task.yield()
        try require(api.reads == reads && storage.writes == writes && ui.state.inventory == nil,
                    "expired selection and refresh cannot reuse credentials")
        ui.scan()
        try await until("scan from expired") { api.tickets.count == 1 }
        api.tickets[0].resume(returning: ticket("return"))
        try await until("scan ready") { ui.state.scan == .ready }
        ui.back()
        try require(ui.state.page == .expired && ui.state.inventory == nil && ui.state.qr == nil,
                    "back to expired does not expose cached inventory")
        print("PASS expiry, read-only restrictions and scan return")

        for account in ["100", "200"] {
            let n = api.tickets.count
            let count = api.devices.count
            ui.scan()
            try await until("login scan") { api.tickets.count > n }
            api.tickets[n].resume(returning: ticket("again"))
            try await until("login ready") { ui.state.scan == .ready }
            ui.savePhoto { _, check in try check() }
            try await until("photo saved") { ui.state.scan == .saved }
            api.nextSession = credentials(account)
            // Reuse both house id and owner to catch cross-account cache leaks.
            api.houseRows = [house(20, account == "100" ? "原房" : "新房")]
            var updates: [MijiaControl.State] = []
            ui.changed = { updates.append($0) }
            ui.waitForConfirmation { true }
            try await until("login poll") { api.polls.count == n }
            api.polls[n - 1].resume(returning: [:])
            try await until("new read") { api.devices.count > count }
            try require(ui.state.selected?.name == (account == "100" ? "原房" : "新房"), "fresh selection belongs to account")
            if account == "100" {
                try require(updates.allSatisfy { $0.inventory == nil }, "same-account login waits for current inventory")
            } else {
                try require(!ui.commandBackoff, "new account does not inherit the previous account's backoff")
                try require(updates.allSatisfy { $0.inventory == nil && !$0.homes.contains { $0.name == "原房" } } &&
                            updates.first(where: { $0.page == .home })?.selected == nil,
                            "different account sees none of the previous inventory")
                api.devices[1].waiting.resume(returning: ["device_info": [["did": "late"]]])
            }
            api.devices[count].waiting.resume(returning: ["device_info": [["did": account]]])
            try await until("fresh login inventory") { ui.state.load == .loaded }
            try await Task.sleep(for: .milliseconds(25))
            try require(ui.state.inventory?.devices.first?.id == account &&
                        updates.allSatisfy { $0.inventory == nil || $0.inventory?.devices.first?.id == account },
                        "only fresh devices after sign-in")
            ui.changed = nil
            if account == "100" {
                try require(ui.state.inventory?.devices.first?.id == account, "same account fetched new data")
                ui.refresh()
                try await until("reauth request") { api.devices.count == count + 2 }
                api.devices[count + 1].waiting.resume(throwing: MijiaFailure.auth)
                try await until("second expiry") { ui.state.page == .expired }
            }
        }
        print("PASS same account re-login, account change and stale read")
        api.renewalError = nil
        let start = api.devices.count
        ui.refresh()
        try await until("same account renewal") { api.devices.count == start + 1 }
        api.devices[start].waiting.resume(throwing: MijiaFailure.auth)
        try await until("renewed read") { api.devices.count == start + 2 }
        api.devices[start + 1].waiting.resume(returning: ["device_info": [["did": "renewed"]]])
        try await until("renewed") { ui.state.inventory?.devices.first?.id == "renewed" }
        try require(ui.state.page == .home && api.renewals == 3, "one renewal then reload")
        ui.refresh()
        try await until("revoke request") { api.devices.count == start + 3 }
        ui.commandFailure(.limited)
        try require(ui.commandBackoff, "outgoing account is still rate limited")
        api.devices[start + 2].waiting.resume(throwing: MijiaFailure.revoked)
        try await until("revoked") { ui.state.page == .expired }
        try require(ui.state.homes.isEmpty && ui.state.inventory == nil && ui.state.selected == nil &&
                    storage.values["active"] == nil, "revoked clears old account")
        print("PASS renewal and revocation")
        let tickets = api.tickets.count
        let polls = api.polls.count
        ui.scan()
        try await until("new account scan starts") { api.tickets.count == tickets+1 }
        api.tickets[tickets].resume(returning:ticket("new-rate-limit-scope"))
        try await until("new account scan ready") { ui.state.scan == .ready }
        ui.savePhoto { _, check in try check() }
        try await until("new account photo saved") { ui.state.scan == .saved }
        api.nextSession = credentials("300")
        ui.waitForConfirmation { true }
        try await until("new account poll") { api.polls.count == polls+1 }
        api.polls[polls].resume(returning:[:])
        try await until("new account loads during previous account's backoff") { api.devices.count == start+4 }
        api.devices[start+3].waiting.resume(returning:["device_info":[["did":"new-account"]]])
        try await until("new account inventory") { ui.state.load == .loaded }
        try require(!ui.commandBackoff, "new account does not inherit the previous account's backoff")
        ui.logout()
        print("PASS rate limit stays scoped to the original account")
        ui.detach()
        try vault.save(credentials("100"))
        let fresh = MijiaControl(api: api, vault: vault)
        fresh.attach()
        try await until("before explicit logout") { api.devices.count == start + 5 }
        api.devices[start + 4].waiting.resume(returning: ["device_info": [["did": "logout"]]])
        try await until("logout inventory") { fresh.state.load == .loaded }
        fresh.logout()
        try require(fresh.state.page == .login && fresh.state.homes.isEmpty && fresh.state.inventory == nil &&
                    fresh.state.selected == nil && storage.values["active"] == nil, "explicit logout clears inventory")
        print("PASS explicit logout")
    }

    private struct LogoutFault {
        var primary = false
        var backup = false
        var deletion = false
        var description: String
    }

    @MainActor static func logoutFaults() async throws {
        let fresh = TestStorage()
        fresh.failBackup = true
        let first = MijiaControl(api: FakeCloud(), vault: MijiaVault(fresh))
        first.attach()
        try require(first.state.page == .login && fresh.installation == "ready" && fresh.writes == 0,
                    "fresh install must not write a logout block or delete credentials")
        for source in ["file", "backup", "active", "corrupt"] {
            let storage = TestStorage()
            let vault = MijiaVault(storage)
            storage.installation = "ready"
            try vault.save(credentials("100"))
            let saved = storage.values, writes = storage.writes
            if source == "corrupt" { storage.installation = "invalid" }
            storage.unreadable = source
            let cloud = FakeCloud()
            let ui = MijiaControl(api: cloud, vault: vault)
            ui.attach()
            if ui.state.page == .cleanup { ui.logout() }
            try require(ui.state.page != .home && cloud.reads == 0 && storage.values == saved &&
                        storage.writes == writes, "unreadable storage must not restore or erase: " + source)
        }
        print("PASS first install and non-destructive recovery")
        let faults = [
            LogoutFault(primary: true, description: "primary marker only"),
            LogoutFault(backup: true, description: "backup marker only"),
            LogoutFault(deletion: true, description: "credential deletion only"),
            LogoutFault(primary: true, deletion: true, description: "primary and deletion"),
            LogoutFault(backup: true, deletion: true, description: "backup and deletion"),
            LogoutFault(primary: true, backup: true, description: "both markers; deletion succeeds"),
            LogoutFault(primary: true, backup: true, deletion: true, description: "all stores unavailable")
        ]
        for fault in faults { try await logoutFault(fault) }
        try await logoutFault(LogoutFault(primary: true, backup: true, deletion: true,
                                         description: "all stores unavailable, no prior in-flight request"),
                              withInFlightRequest: false)
    }

    @MainActor private static func logoutFault(_ fault: LogoutFault, withInFlightRequest: Bool = true) async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        // Existing installs have the ready marker and an active slot, with no backup.
        storage.installation = "ready"
        try vault.save(credentials("100"))
        let cloud = FakeCloud()
        cloud.houseRows = [house(20, "示例家庭")]
        let ui = MijiaControl(api: cloud, vault: vault)
        ui.attach()
        try await until("legacy session can load") { cloud.devices.count == 1 }
        let oldHome = ui.state.homes[0]
        cloud.devices[0].waiting.resume(returning: ["device_info": [["did": "fixture-current"]]])
        try await until("initial list is visible") { ui.state.inventory?.devices.count == 1 }
        if withInFlightRequest {
            ui.refresh()
            try await until("old request is pending") { cloud.devices.count == 2 }
        }

        storage.failPrimary = fault.primary
        storage.failBackup = fault.backup
        storage.locked = fault.deletion
        ui.logout()
        let previousReads = cloud.reads
        if withInFlightRequest {
            cloud.devices[1].waiting.resume(returning: ["device_info": [["did": "fixture-late"]]])
        }
        ui.refresh()
        ui.select(oldHome)
        ui.scan()
        ui.foreground(true)
        ui.network(available: true, changed: true)
        try await Task.sleep(for: .milliseconds(30))
        try require(ui.state.page == .cleanup && ui.state.homes.isEmpty && ui.state.selected == nil &&
            ui.state.inventory == nil && cloud.reads == previousReads && cloud.tickets.isEmpty,
            "current process suppresses old account and all late requests")

        for _ in 0..<2 {
            ui.logout()
            try require(ui.state.page == .cleanup && ui.state.diagnostic != nil &&
                        ui.state.inventory == nil && cloud.reads == previousReads,
                        "failed logout retries stay isolated and remain retryable")
        }
        let totalFailure = fault.primary && fault.backup && fault.deletion
        if totalFailure {
            // Nothing was persisted. Once storage is readable again, the old state is indistinguishable
            // from an install that did not try to sign out.
            storage.locked = false
        }
        let cold = MijiaControl(api: cloud, vault: vault)
        cold.attach()
        if totalFailure && !withInFlightRequest {
            try await until("residual risk: old request after total persistence failure") { cloud.devices.count == 2 }
            cloud.devices[1].waiting.resume(returning: ["device_info": [["did": "fixture-old-account"]]])
            try await until("residual risk: old account visible after cold start") { cold.state.inventory?.devices.count == 1 }
        } else if totalFailure {
            try await Task.sleep(for: .milliseconds(30))
            try require(cold.state.page == .expired && cold.state.homes.isEmpty && cold.state.inventory == nil &&
                        cloud.reads == previousReads && cloud.devices.count == 2,
                        "prior verified request marker isolates when logout and receipt persistence both fail")
        } else {
            try await Task.sleep(for: .milliseconds(30))
            try require(cold.state.page == (fault.primary && fault.backup ? .login : .cleanup),
                "cold start resumes cleanup or sees no active credentials")
            try require(cloud.reads == previousReads && cold.state.homes.isEmpty && cold.state.inventory == nil,
                "cold start cannot expose old account")
        }
        storage.failPrimary = false
        storage.failBackup = false
        storage.locked = false
        cold.logout()
        try require(cold.state.page == .login && storage.backup == nil && storage.values["active"] == nil,
            "retry clears the gate and credentials")
        cold.scan()
        try await until("login allowed after cleanup") { cloud.tickets.count == 1 }
        cloud.tickets[0].resume(returning: ticket("after-cleanup"))
        try await until("new login code after cleanup") { cold.state.scan == .ready }
        cold.savePhoto { _, check in try check() }
        try await until("new login code saved") { cold.state.scan == .saved }
        cloud.houseRows = []
        cloud.nextSession = credentials("200")
        cold.waitForConfirmation { true }
        try await until("new login polls") { cloud.polls.count == 1 }
        cloud.polls[0].resume(returning: [:])
        try await until("new account logged in") { cold.state.page == .home && cold.state.load == .loaded }
        let session = try vault.load()
        try require(session?["userId"] == "200", "retry accepts new credentials")
        let residual = totalFailure && !withInFlightRequest
        print(residual ? "REPRO I1-18 residual risk: \(fault.description)" : "PASS I1-18: \(fault.description)")
    }

    @MainActor private static func inventory() async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        try vault.logout()
        try vault.save(credentials("100"))
        let cloud = FakeCloud()
        cloud.houseRows = [house(20, "乙"), house(10, "甲")]
        let ui = MijiaControl(api: cloud, vault: vault)
        ui.attach()
        try await until("I1-01 first request") { cloud.devices.count == 1 }
        try require(cloud.devices[0].home == 20 && ui.state.selected?.id == "20" &&
            ui.state.selected?.rooms.first?.id == "7", "I1-01 service order and first room")
        let parent: JSON = ["did": "parent-1", "name": "示例设备", "spec_type": "urn:miot-spec-v2:device:light:0000A001:test-a:2"]
        let child: JSON = ["did": "child-1", "parent_id": "parent-1", "name": "示例设备"]
        cloud.devices[0].waiting.resume(returning: ["device_info": [parent], "has_more": true, "max_did": "page2"])
        try await until("I1-19 second page") { cloud.devices.count == 2 }
        try require(cloud.devices[1].cursor == "page2" && ui.state.inventory == nil, "I1-19 no partial publication")
        cloud.devices[1].waiting.resume(returning: ["device_info": [parent, child]])
        try await until("I1-19 loaded") { ui.state.load == .loaded }
        let result = ui.state.inventory!
        try require(result.devices.count == 2 && result.devices[0].specVersion == 2 &&
            result.devices[0].roomID == nil && result.devices[1].roomID == "7" &&
            result.parent(of: result.devices[1])?.id == "parent-1", "I1-19 identity, version, parent and unassigned")

        let b = ui.state.homes[0], a = ui.state.homes[1]
        ui.select(a)
        try require(ui.state.inventory == nil && ui.state.load == .loading, "I1-10 no other home's cache")
        try await until("I1-06 A1 started") { cloud.devices.count == 3 }
        ui.select(b)
        try require(ui.state.inventory == nil && ui.state.load == .loading &&
                    vault.snapshot(account: "100")?.inventories["20"] == result,
                    "I1-09 previous household stays in storage during a switch")
        try await until("I1-06 B started") { cloud.devices.count == 4 }
        ui.select(a)
        try await until("I1-06 A2 started") { cloud.devices.count == 5 }
        cloud.devices[4].waiting.resume(returning: ["device_info": [["did": "new-A", "name": "示例设备"]]])
        try await until("I1-06 latest loaded") { ui.state.load == .loaded }
        cloud.devices[2].waiting.resume(returning: ["device_info": [["did": "stale-A", "name": "示例设备"]]])
        cloud.devices[3].waiting.resume(throwing: MijiaFailure.rejected)
        try await Task.sleep(for: .milliseconds(30))
        try require(ui.state.inventory?.devices.first?.id == "new-A" && ui.state.load == .loaded,
            "I1-06 rejects stale success and stale failure")
        let originalChoice = try vault.house(for: "100")
        let otherChoice = try vault.house(for: "200")
        try require(originalChoice == "10" && otherChoice == nil, "I1-02 account scoped choice")

        ui.refresh()
        try await until("I1-09 page one") { cloud.devices.count == 6 }
        cloud.devices[5].waiting.resume(returning: ["device_info": [], "has_more": true, "max_did": "page2"])
        try await until("I1-09 page two") { cloud.devices.count == 7 }
        cloud.devices[6].waiting.resume(throwing: MijiaFailure.disconnected)
        try await until("I1-09 failure") { ui.state.load == .failed }
        try require(ui.state.inventory?.devices.first?.id == "new-A", "I1-09 keeps complete cache")
        ui.detach()
        let reopened = MijiaControl(api: cloud, vault: vault)
        reopened.attach()
        try await until("I1-02 restart") { cloud.devices.count == 8 }
        try require(cloud.devices[7].home == 10, "I1-02 restored saved selection")
        cloud.devices[7].waiting.resume(returning: ["device_info": []])
        try await until("I1-02 loaded") { reopened.state.load == .loaded }
        cloud.houseRows = [house(20, "乙")]
        reopened.refresh()
        try await until("I1-03 fallback") { cloud.devices.count == 9 }
        try require(reopened.state.selected?.id == "20" && reopened.state.inventory == nil,
            "I1-03 fallback hides old data while awaiting the replacement household")
        cloud.devices[8].waiting.resume(returning: ["device_info": [["did": "bad", "home_id": 10]]])
        try await until("I1-19 wrong home rejected") { reopened.state.load == .failed }
        cloud.failHomes = true
        reopened.refresh()
        try await until("I1-04 request failure") { reopened.state.load == .failed }
        try require(tryChoice(vault) == "20", "I1-04 failure preserves selection")
        cloud.failHomes = false
        cloud.houseRows = []
        reopened.refresh()
        try await until("I1-04 empty success") { reopened.state.load == .loaded }
        try require(reopened.state.selected == nil && tryChoice(vault) == nil, "I1-04 empty clears selection")
        print("PASS I1-01/02/03/04/06/09/10/19 selected offline assertions")
    }

    @MainActor private static func login() async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        let cloud = FakeCloud()
        let ui = MijiaControl(api: cloud, vault: vault)
        ui.attach()
        ui.scan()
        try await until("I1-17 fetch old") { cloud.tickets.count == 1 }
        ui.scan()
        try await until("I1-17 fetch new") { cloud.tickets.count == 2 }
        cloud.tickets[1].resume(returning: ticket("new"))
        try await until("I1-17 new ready") { ui.state.scan == .ready }
        cloud.tickets[0].resume(returning: ticket("old"))
        ui.savePhoto { _, check in try check(); throw MijiaFailure.denied }
        try await until("I1-17 denied") { ui.state.scan == .denied }
        try require(ui.state.qr == ticket("new").qr && cloud.polls.isEmpty, "I1-17 denied stops before polling")
        ui.photoPermissionChanged()
        ui.savePhoto { _, check in try check() }
        try await until("I1-16 saved") { ui.state.scan == .saved }
        ui.waitForConfirmation { true }
        try await until("I1-17 poll old") { cloud.polls.count == 1 }
        ui.scan()
        try await until("I1-17 renew code") { cloud.tickets.count == 3 }
        cloud.tickets[2].resume(returning: ticket("latest"))
        try await until("I1-17 next code ready") { ui.state.scan == .ready }
        ui.savePhoto { _, check in try check() }
        try await until("I1-17 next saved") { ui.state.scan == .saved }
        ui.waitForConfirmation { true }
        try await until("I1-17 poll new") { cloud.polls.count == 2 }
        cloud.polls[0].resume(returning: [:])
        try await Task.sleep(for: .milliseconds(30))
        try require(cloud.exchanges == 0 && storage.values["active"] == nil, "I1-17 stale poll cannot exchange or save")
        cloud.polls[1].resume(returning: [:])
        try await until("I1-16 login") { ui.state.page == .home && ui.state.load == .loaded }
        try require(cloud.exchanges == 1 && storage.values["active"] != nil, "I1-16 one exchange and save")
        ui.logout(expired: true)
        ui.scan()
        try await until("I1-17 expired direct scan") { cloud.tickets.count == 4 }
        ui.back()
        cloud.tickets[3].resume(returning: ticket("cancelled"))
        try await Task.sleep(for: .milliseconds(30))
        try require(ui.state.page == .expired && ui.state.qr == nil, "I1-17 returns to expired home")
        ui.logout()
        let reopened = MijiaControl(api: cloud, vault: vault)
        reopened.attach()
        try require(reopened.state.page == .login && storage.values["active"] == nil, "I1-16 logout persisted")
        print("PASS I1-16/17 selected offline assertions")
    }

    private static func vault() throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        let old = credentials("100"), updated = credentials("200")
        try vault.logout()
        try vault.save(old)
        storage.blockedKey = "bpassToken"
        do { try vault.save(updated); throw CheckFailure(name: "I1-18 missing write failure") }
        catch MijiaFailure.storage {}
        storage.blockedKey = nil
        let restored = try vault.load()
        try require(restored == old, "I1-18 partial write preserves previous complete slot")
        storage.locked = true
        do { _ = try vault.load(); throw CheckFailure(name: "I1-18 missing lock failure") }
        catch MijiaFailure.locked {}
        storage.locked = false
        storage.blockedKey = "apassToken"
        do { try vault.logout(); throw CheckFailure(name: "I1-18 missing cleanup failure") }
        catch MijiaFailure.storage {}
        do { _ = try vault.load(); throw CheckFailure(name: "I1-18 blocked marker restored") }
        catch MijiaFailure.cleanup {}
        storage.blockedKey = nil
        try vault.logout()
        try vault.save(old)
        storage.installation = nil
        let reinstalled = try vault.load()
        try require(reinstalled == nil && storage.values.isEmpty, "I1-18 reinstall clears both slots")
        try vault.save(old)
        // Reproduce a legacy installation whose only remaining record is its pointer.
        storage.values["aauthorization-format"] = nil
        storage.values["aauthorization-id"] = nil
        storage.failPrimary = true
        storage.failBackup = true
        storage.blockedKey = "active"
        storage.blockedWrites = ["snapshot", "logout-intent"]
        do { try vault.logout(); throw CheckFailure(name: "I1-18 missing pointer deletion failure") }
        catch MijiaFailure.storage {}
        try require(storage.values == ["active": "a"], "I1-18 only active pointer remains")

        storage.failPrimary = false
        storage.failBackup = false
        storage.blockedKey = nil
        storage.unreadable = "bexpireTime"
        let writesBeforeLock = storage.writes
        do { _ = try vault.load(); throw CheckFailure(name: "I1-18 incomplete slot read lock was bypassed") }
        catch MijiaFailure.locked {}
        try require(storage.writes == writesBeforeLock && storage.values == ["active": "a"],
                    "I1-18 partial inspection cannot authorize cleanup")
        storage.unreadable = ""

        for (field, value) in old { storage.values["b" + field] = value }
        let ambiguous = storage.values
        do { _ = try vault.load(); throw CheckFailure(name: "I1-18 inactive slot unexpectedly trusted") }
        catch MijiaFailure.storage {}
        try require(storage.values == ambiguous && storage.writes == writesBeforeLock,
                    "I1-18 inactive complete slot must not be deleted or promoted")
        for field in MijiaVault.fields { storage.values["b" + field] = nil }

        let recovered = try vault.load()
        try require(recovered == nil && storage.values.isEmpty && storage.backup == nil,
                    "I1-18 restart recovers an orphaned active pointer")
        for snapshotWritable in [true, false] {
            let store = TestStorage()
            let vault = MijiaVault(store)
            try vault.logout()
            try vault.save(old)
            store.values["snapshot"] = "{}"
            store.failPrimary = true
            store.failBackup = true
            store.blockedKey = "active"
            if !snapshotWritable { store.blockedWrites = ["snapshot"] }
            do { try vault.logout(); throw CheckFailure(name: "I1-18 expected retryable logout") }
            catch MijiaFailure.storage {}
            try require(snapshotWritable ? store.values["snapshot"] != nil : store.values["logout-intent"] != nil,
                        "I1-18 successful fallback records intent")
            store.failPrimary = false
            store.failBackup = false
            let reopened = MijiaVault(store)
            do { _ = try reopened.load(); throw CheckFailure(name: "I1-18 fallback let the old session load") }
            catch MijiaFailure.cleanup {}
            store.blockedKey = nil
            let clean = try reopened.load()
            try require(clean == nil && store.values["active"] == nil && store.values["snapshot"] == nil &&
                        store.values["logout-intent"] == nil, "I1-18 verified cleanup clears all fallback records")
        }
        let deletionOnly = TestStorage()
        let sessionVault = MijiaVault(deletionOnly)
        try sessionVault.logout()
        try sessionVault.save(old)
        deletionOnly.failPrimary = true
        deletionOnly.failBackup = true
        deletionOnly.blockedDeletes = Set(["active"] + ["a","b"].flatMap { slot in
            MijiaVault.fields.map { slot + $0 }
        })
        deletionOnly.blockedWrites = ["snapshot", "logout-intent"]
        deletionOnly.canRemoveInstallation = true
        deletionOnly.unreadable = "file"
        do { try sessionVault.logout(); throw CheckFailure(name: "I1-18 locked logout succeeded") }
        catch MijiaFailure.storage {}
        try require(deletionOnly.installation == "ready", "I1-18 read error does not authorize marker deletion")
        deletionOnly.unreadable = ""
        do { try sessionVault.logout(); throw CheckFailure(name: "I1-18 reported success after fallback deletion") }
        catch MijiaFailure.storage {}
        try require(deletionOnly.installation == nil && deletionOnly.values["active"] != nil,
                    "I1-18 fallback is verified marker removal while credential delete is blocked")
        let remainder = deletionOnly.values
        deletionOnly.failPrimary = false
        deletionOnly.failBackup = false
        deletionOnly.blockedDeletes.removeAll()
        deletionOnly.unreadable = "bexpireTime"
        do { _ = try MijiaVault(deletionOnly).load(); throw CheckFailure(name: "I1-18 locked slot during restart") }
        catch MijiaFailure.locked {}
        try require(deletionOnly.values == remainder && deletionOnly.installation == nil,
                    "I1-18 missing marker does not bypass a slot read lock")
        deletionOnly.unreadable = ""
        let cleanAfterDeletion = try MijiaVault(deletionOnly).load()
        try require(cleanAfterDeletion == nil && deletionOnly.values.isEmpty && deletionOnly.installation == "ready",
                    "I1-18 fallback deletion blocks old session and restart cleans up")
        let generations = TestStorage()
        let generationVault = MijiaVault(generations)
        try generationVault.logout()
        try generationVault.save(old)
        guard let obsolete = try generationVault.rejectionCandidate(for: old) else {
            throw CheckFailure(name: "I1-18 capture original authorization")
        }
        try generationVault.saveAuthenticated(old)
        try generationVault.saveAuthenticated(old)
        let fresh = generations.values
        try generationVault.recordRejectedSession(obsolete)
        try require(generations.values == fresh, "I1-18 reused slot cannot revive an old rejection")

        generations.values["operations"] = "{}"
        generations.values["curtain-directions"] = "[]"
        generations.values["snapshot"] = "{}"
        guard let current = try generationVault.rejectionCandidate(for: old) else {
            throw CheckFailure(name: "I1-18 capture current authorization")
        }
        generations.failPrimary = true
        generations.blockedWrites = ["session-rejected", "snapshot"]
        generations.blockedKey = "active"
        try generationVault.recordRejectedSession(current)
        do { _ = try MijiaVault(generations).load(); throw CheckFailure(name: "I1-18 deleted authorization restored") }
        catch MijiaFailure.auth {}
        try require(generations.values["active"] != nil && generations.values["snapshot"] == "{}",
                    "I1-18 revoking a generation does not clear an archive")
        generations.blockedKey = nil
        try generations.put("active", nil)
        generations.blockedWrites = ["active"]
        do { try generationVault.saveAuthenticated(old); throw CheckFailure(name: "I1-18 injected commit not blocked") }
        catch MijiaFailure.storage {}
        try require(generations.values["active"] == nil && generations.values["operations"] == "{}" &&
                    generations.values["curtain-directions"] == "[]" && generations.values["snapshot"] == "{}",
                    "I1-18 uncommitted authentication retains dormant data")
        print("PASS I1-18 selected offline assertions")
    }

    private static func tryChoice(_ vault: MijiaVault) -> String? { (try? vault.house(for: "100")) ?? nil }
}
