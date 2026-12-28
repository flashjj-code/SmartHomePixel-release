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
        if name == blockedKey { throw MijiaFailure.storage }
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

@MainActor private final class ReviewOperations: MijiaReviewOperations {
    var phase: MijiaOperationPhase = .idle
    var discarded = 0
    func phase(for key: MijiaIdentity) -> MijiaOperationPhase { phase }
    func discardDraft(for key: MijiaIdentity) { discarded += 1 }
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
        if CommandLine.arguments.contains("--cleanup-only") {
            try await Check.logoutFaults()
        } else {
            try await Check.run()
            try await PropertyChecks.run()
        }
    }
}
#endif

enum Check {
    @MainActor static func run() async throws {
        try await reconnectBeforeInventory()
        try reviewCopy()
        try reviewNames()
        try await reviewRevocation()
        try await deviceReview()
        try await reviewSessions()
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
        try require(MijiaCopy.check("台灯") == "是「台灯」吗？" && MijiaCopy.whichRoom == "在哪个房间？",
                    "approved questions")
        for (raw, text) in [("制冷", "制冷"), ("中", "中档"), ("数字电视", "数字电视"),
                            ("中上", "中上"), ("「不固定」", "不固定")] {
            let q = MijiaCopy.question("示例", "模式", .option(raw))
            try require(q.text == "示例模式改成「\(text)」了吗？" && q.no == "没改" && q.yes == "改了",
                        "quote option exactly once")
            try require(MijiaCopy.confirmOption("模式", value: raw) == "模式改成「\(text)」？",
                        "confirmation uses the same option formatting")
        }
        try require(MijiaCopy.confirmOption("模式", value: "制冷") == "模式改成「制冷」？" &&
                    MijiaCopy.question("空调", "风速微调", .percent(70)).text == "空调风速微调改成 70% 了吗？" &&
                    MijiaCopy.question("空调", "温度", .temperature("24.5")).text == "空调调到 24.5°C 了吗？" &&
                    MijiaCopy.question("音箱", "勿扰时段", .period("22:00–07:00")).text ==
                        "音箱勿扰时段改成 22:00–07:00 了吗？", "unquoted numeric and time values")
        let ring = MijiaCopy.question("客厅音箱", "闹钟铃声", .ring(5))
        try require(ring.text == "客厅音箱闹钟铃声换成 5 号了吗？" && ring.no == "没换" && ring.yes == "换了",
                    "alarm tone question")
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
                    MijiaCopy.speakerPrompt(speaker, execute: false) == "让主卧音箱念出来？" &&
                    MijiaCopy.commandQuestion(speaker).text == "主卧音箱执行指令了吗？", "same-name questions")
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

    @MainActor private static func reviewRevocation() async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        try vault.logout()
        try vault.save(credentials("100"))
        let api = FakeCloud()
        api.houseRows = [house(20, "甲")]
        let spec = "urn:miot-spec-v2:device:light:mock:lamp:1"
        let rows: [JSON] = [
            ["did": "a", "model": "mock.lamp", "spec_type": spec, "name": "同名"],
            ["did": "b", "model": "mock.lamp", "name": "同名", "room_id": 8],
            ["did": "c", "model": "mock.switch", "name": "按键", "room_id": 7, "channel_name": "左键"],
            ["did": "d", "model": "mock.switch", "name": "按键", "room_id": 7, "button_name": "右键"]
        ]
        let ui = MijiaControl(api: api, vault: vault)
        let ops = ReviewOperations()
        ui.operations = ops
        ui.attach()
        try await until("revoke fixture") { api.devices.count == 1 }
        api.devices[0].waiting.resume(returning: ["device_info": rows])
        try await until("ready to revoke") { ui.state.load == .loaded }
        func card(_ page: MijiaReview.Page) throws -> MijiaReview {
            guard let review = ui.state.review, review.page == page else {
                throw CheckFailure(name: "wrong device card")
            }
            return review
        }
        let list = ui.state.inventory!
        try require(list.displayName(list.devices[2]).title == "按键 左键" &&
                    list.displayName(list.devices[3]).title == "按键 右键", "explicit channel titles")
        ui.beginReview("a")
        let first = try card(.first)
        try require(ui.confirm(first, roomID: nil) && ui.state.inventory?.devices[0].roomID == nil,
                    "can remain unassigned")
        let control = try card(.controls)
        let key = control.identity
        let features = MijiaFeatureNames([.init(key: .action(2, 1), part: "灯", name: "切换"),
                                          .init(key: .action(3, 1), part: "灯", name: "切换")])
        try require(ui.reviewedFeature(.action(2, 1), names: features, identity: key, spec: spec) == nil,
                    "hidden action rejected at dispatch preflight")
        for phase in [MijiaOperationPhase.waiting, .unknown] {
            ops.phase = phase
            try require(!ui.revise(control) && ui.state.review == control, "wait or answer first")
        }
        ops.phase = .idle
        try require(ui.revise(control) && ops.discarded == 1, "title discards unsent draft")
        let redo = try card(.revise)
        let crash = try MijiaVault(storage).confirmations.read()
        try require(crash[key] == nil, "crash before a decision fails closed")
        ui.cancelReview()
        try require(ui.confirmedIdentity(for: "a") == key && !ui.reject(redo), "dismiss restores, stale tap ignored")
        ui.beginReview("a")
        let moved = try card(.controls)
        try require(ui.revise(moved), "change room")
        let change = try card(.revise)
        try require(ui.confirm(change, roomID: "7") && ui.state.inventory?.devices[0].roomID == "7",
                    "yes keeps binding and locally changes room")
        let active = try card(.controls)
        try require(ui.revise(active), "try duplicate destination")
        let duplicate = try card(.revise)
        try require(!ui.confirm(duplicate, roomID: "8") && ui.state.review?.page == .conflict &&
                    ui.confirmedIdentity(for: "a") == key && ui.state.inventory?.devices[0].roomID == "7",
                    "duplicate destination does not move or revoke")
        ui.cancelReview()
        ui.beginReview("a")
        let alreadyOpen = try card(.controls)
        ui.network(available: false, changed: true)
        try require(ui.revise(alreadyOpen), "offline title remains actionable")
        let offline = try card(.revise)
        try require(!ui.confirm(offline, roomID: "7"), "offline cannot affirm")
        let readCount = api.reads, writes = storage.writes
        storage.locked = true
        storage.failReceipt = true
        try require(ui.reject(offline) && ui.state.review == nil && ui.state.inventory?.devices[0].confirmed == false,
                    "offline rejection commits no new storage operations")
        ui.beginReview("b")
        try require(ui.state.review == nil && api.reads == readCount && storage.writes == writes, "no new offline card")
        storage.locked = false
        storage.failReceipt = false
        let cold = try MijiaVault(storage).confirmations.read()
        try require(cold[key] == nil, "all storage unavailable on reject cannot resurrect")
        ui.network(available: true, changed: true)
        try await until("restore inventory") { api.devices.count == 2 }
        api.devices[1].waiting.resume(returning: ["device_info": rows])
        try await until("connected") { ui.state.load == .loaded }
        ui.beginReview("a")
        let fresh = try card(.first)
        try require(ui.confirm(fresh, roomID: nil), "fresh confirmation")
        let prior = try card(.controls)
        ui.refresh()
        try await until("stale in flight") { api.devices.count == 3 }
        try require(ui.revise(prior), "stale open card can revoke")
        let inFlight = try card(.revise)
        try require(!ui.confirm(inFlight, roomID: nil) && ui.reject(inFlight), "stale only rejects")
        api.devices[2].waiting.resume(returning: ["device_info": rows])
        try await until("late refresh complete") { ui.state.load == .loaded }
        try require(ui.confirmedIdentity(for: "a") == nil, "late response never restores revoked control")
        print("PASS pre-armed revocation, offline and stale gates, conflicts, draft discard, cold restart and late read")
    }

    @MainActor private static func deviceReview() async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        try vault.logout()
        try vault.save(credentials("100"))
        let api = FakeCloud()
        api.houseRows = [house(20, "甲"), house(10, "乙")]
        let ui = MijiaControl(api: api, vault: vault)
        let a: JSON = ["did": "fixture.1", "name": "同名", "model": "mock.lamp", "room_id": 7]
        let b: JSON = ["did": "fixture.2", "name": "同名", "model": "mock.lamp", "room_id": 8]
        var index = 0
        func deliver(_ rows: [JSON]) async throws {
            try await until("review read") { api.devices.count > index }
            api.devices[index].waiting.resume(returning: ["device_info": rows])
            index += 1
            try await until("review inventory") { ui.state.load == .loaded }
        }
        func open(_ id: String) throws -> MijiaReview {
            ui.beginReview(id)
            guard let request = ui.state.review else { throw CheckFailure(name: "cannot open review") }
            return request
        }
        ui.attach()
        try await deliver([a, b])
        let before = api.reads
        let cancelled = try open("fixture.1")
        ui.cancelReview()
        let conflict = try open("fixture.1")
        try require(!ui.confirm(cancelled, roomID: "7") && !ui.confirm(conflict, roomID: "missing") &&
                    !ui.confirm(conflict, roomID: "8"), "stale, invalid or ambiguous room")
        try require(ui.state.review?.page == .conflict && ui.confirmedIdentity(for: "fixture.1") == nil,
                    "first review cannot move to a conflicting room")
        ui.cancelReview()
        let request = try open("fixture.1")
        try require(ui.confirm(request, roomID: "7") && !ui.confirm(request, roomID: "7"), "confirm once")
        ui.cancelReview()
        try require(ui.confirmedIdentity(for: "fixture.1") != nil && ui.confirmedIdentity(for: "fixture.2") == nil &&
                    api.reads == before && api.exchanges == 0, "same names isolated, no network on confirm")
        let stale = try open("fixture.2")
        ui.select(ui.state.homes[1])
        try require(!ui.confirm(stale, roomID: "8") && ui.state.review == nil, "switch invalidates open review")
        try await deliver([["did": "other", "name": "同名", "model": "mock.lamp"]])
        try require(ui.confirmedIdentity(for: "fixture.1") == nil, "only current house")
        ui.select(ui.state.homes[0])
        try require(ui.confirmedIdentity(for: "fixture.1") == nil, "no authority from cached inventory")
        try await deliver([a, b])
        try require(ui.confirmedIdentity(for: "fixture.1") != nil, "return to verified house")
        var renamed = a
        renamed["name"] = "新名"
        renamed["room_id"] = 8
        renamed["spec_type"] = "urn:miot-spec-v2:device:light:mock:lamp:3"
        ui.refresh()
        try await deliver([renamed, b])
        try require(ui.confirmedIdentity(for: "fixture.1") != nil &&
                    ui.state.inventory?.devices.first?.roomID == "8", "rename and room move preserve identity")
        var replacement = renamed
        replacement["model"] = "mock.replacement"
        ui.refresh()
        try await deliver([replacement, b])
        try require(ui.confirmedIdentity(for: "fixture.1") == nil, "model replacement")
        let local = try open("fixture.1")
        try require(ui.confirm(local, roomID: "7") && ui.state.inventory?.devices.first?.roomID == "7",
                    "local room correction")
        ui.cancelReview()
        ui.refresh()
        try await deliver([replacement, b])
        try require(ui.state.inventory?.devices.first?.roomID == "7", "correction survives refresh")
        ui.refresh()
        try await deliver([b])
        ui.refresh()
        try await deliver([replacement, b])
        try require(ui.confirmedIdentity(for: "fixture.1") == nil, "deleted device reappears unconfirmed")
        var sameRoom = b
        sameRoom["room_id"] = 7
        ui.refresh()
        try await deliver([a, sameRoom])
        let ambiguous = try open("fixture.1")
        try require(!ui.confirm(ambiguous, roomID: "7") && !ui.confirm(ambiguous, roomID: "8"),
                    "indistinguishable devices fail closed")
        ui.cancelReview()
        let parent: JSON = ["did": "parent", "model": "mock.hub"]
        var child = a
        child["parent_id"] = "parent"
        child["channel_id"] = "alpha"
        ui.refresh()
        try await deliver([child])
        ui.beginReview("fixture.1")
        try require(ui.state.review == nil, "orphan channel")
        ui.refresh()
        try await deliver([parent, child])
        let childCheck = try open("fixture.1")
        try require(ui.confirm(childCheck, roomID: "7"), "resolved child")
        ui.cancelReview()
        child["channel_id"] = "beta"
        ui.refresh()
        try await deliver([parent, child])
        try require(ui.confirmedIdentity(for: "fixture.1") == nil, "channel changed")
        var alias = child
        alias["did"] = "alias"
        ui.refresh()
        try await deliver([parent, child, alias])
        ui.beginReview("fixture.1")
        try require(ui.state.review == nil, "duplicate physical channel is not identifiable")
        ui.refresh()
        try await deliver([parent, child])
        let newChannel = try open("fixture.1")
        try require(ui.confirm(newChannel, roomID: "7"), "confirm changed channel")
        ui.cancelReview()
        ui.refresh()
        try await deliver([["did": "parent", "model": "mock.other"], child])
        try require(ui.confirmedIdentity(for: "fixture.1") == nil, "parent changed")
        let pending = try open("fixture.1")
        ui.refresh()
        try require(!ui.confirm(pending, roomID: "7"), "refresh invalidates old answer")
        try await until("pending inventory") { api.devices.count > index }
        let old = api.devices[index]
        index += 1
        ui.select(ui.state.homes[1])
        try await until("late inventory") { api.devices.count > index }
        api.devices[index].waiting.resume(returning: ["device_info": [b]])
        index += 1
        try await until("latest inventory") { ui.state.load == .loaded }
        old.waiting.resume(returning: ["device_info": [a]])
        try await Task.sleep(for: .milliseconds(25))
        try require(ui.state.selected?.id == "10" && !ui.confirm(pending, roomID: "7"), "old answer rejected")
        let current = try open("fixture.2")
        try require(ui.confirm(current, roomID: "8"), "new house confirmed")
        ui.network(available: false, changed: true)
        try require(ui.confirmedIdentity(for: "fixture.2") == nil, "offline guard")
        ui.network(available: true, changed: true)
        try await deliver([b])
        try require(ui.confirmedIdentity(for: "fixture.2") != nil, "confirmed after revalidation")
        api.houseRows = [house(20, "甲")]
        ui.refresh()
        try await deliver([a])
        api.houseRows = [house(20, "甲"), house(10, "乙")]
        ui.refresh()
        try await deliver([a])
        ui.select(ui.state.homes[1])
        try await deliver([b])
        try require(ui.confirmedIdentity(for: "fixture.2") == nil, "removed then rejoined home")
        var padded = b
        padded["name"] = " 同名　"
        ui.refresh()
        try await deliver([a, padded])
        let differentWhitespace = try open("fixture.1")
        try require(!ui.confirm(differentWhitespace, roomID: "8") && ui.state.review?.page == .conflict &&
                    ui.confirmedIdentity(for: "fixture.1") == nil, "whitespace cannot bypass room conflict")
        print("PASS per-device review, same names, cancellation, switch, move, local correction and identity changes")
    }

    @MainActor private static func reviewSessions() async throws {
        let storage = TestStorage()
        let vault = MijiaVault(storage)
        try vault.logout()
        try vault.save(credentials("100"))
        let api = FakeCloud()
        api.houseRows = [house(20, "同名屋")]
        let row: JSON = ["did": "same", "name": "同名", "model": "mock.lamp", "room_id": 7]
        var ui = MijiaControl(api: api, vault: vault)
        var index = 0
        func deliver() async throws {
            try await until("session read") { api.devices.count > index }
            api.devices[index].waiting.resume(returning: ["device_info": [row]])
            index += 1
            try await until("session loaded") { ui.state.load == .loaded }
        }
        func bind() throws -> MijiaIdentity {
            ui.beginReview("same")
            guard let request = ui.state.review, ui.confirm(request, roomID: "8"),
                  let key = ui.confirmedIdentity(for: "same") else { throw CheckFailure(name: "bind session") }
            return key
        }
        func revoke(_ key: MijiaIdentity) -> Bool {
            guard let card = ui.state.review, card.identity == key, ui.revise(card),
                  let question = ui.state.review else { return false }
            return ui.reject(question)
        }
        ui.attach()
        try await deliver()
        let first = try bind()
        ui.detach()
        ui = MijiaControl(api: api, vault: MijiaVault(storage))
        ui.attach()
        try await deliver()
        try require(ui.confirmedIdentity(for: "same") == first && ui.state.inventory?.devices[0].roomID == "8",
                    "restart restores only after fresh read")
        api.rejectNextRead = true
        ui.refresh()
        try await deliver()
        try require(ui.confirmedIdentity(for: "same") == first && api.renewals == 1, "same-user renewal")
        api.renewalError = .rejected
        for account in ["100", "200", "100"] {
            api.rejectNextRead = true
            ui.refresh()
            try await until("session expired") { ui.state.page == .expired }
            try require(ui.confirmedIdentity(for: "same") == nil, "expired blocks previously confirmed row")
            let ticketIndex = api.tickets.count
            ui.scan()
            try await until("relogin ticket") { api.tickets.count > ticketIndex }
            api.tickets[ticketIndex].resume(returning: ticket("synthetic"))
            try await until("relogin ready") { ui.state.scan == .ready }
            ui.savePhoto { _, validate in try validate() }
            try await until("relogin saved") { ui.state.scan == .saved }
            api.nextSession = credentials(account)
            ui.waitForConfirmation { true }
            try await until("relogin poll") { api.polls.count > ticketIndex }
            api.polls[ticketIndex].resume(returning: [:])
            try await deliver()
            if ticketIndex == 0 {
                try require(ui.confirmedIdentity(for: "same") == first, "same-user interactive login")
            } else {
                try require(ui.confirmedIdentity(for: "same") == nil &&
                            ui.state.inventory?.devices[0].roomID == "7", "switch clears prior grant and placement")
                let next = try bind()
                try require(next.account == account, "session is the account, not the shared home owner")
                if account == "200" { try require(!revoke(first), "reject old-account revocation") }
            }
        }
        guard let key = ui.confirmedIdentity(for: "same") else { throw CheckFailure(name: "missing binding") }
        try require(revoke(key) && ui.confirmedIdentity(for: "same") == nil, "explicit revocation")
        ui.refresh()
        try await deliver()
        try require(ui.confirmedIdentity(for: "same") == nil, "no silent restoration")
        let second = try bind()
        storage.blockedKey = "checks.0"
        try require(!revoke(second) && ui.confirmedIdentity(for: "same") == nil &&
                    storage.receipt == nil, "failed deletion blocks restoration")
        storage.blockedKey = nil
        ui.detach()
        ui = MijiaControl(api: api, vault: MijiaVault(storage))
        ui.attach()
        try await deliver()
        try require(ui.confirmedIdentity(for: "same") == nil, "cold start after failed deletion")
        storage.blockedKey = "checks.0"
        ui.beginReview("same")
        guard let failed = ui.state.review else { throw CheckFailure(name: "failed save review") }
        try require(!ui.confirm(failed, roomID: "7") && ui.confirmedIdentity(for: "same") == nil,
                    "storage failure cannot enable")
        try require(ui.state.review == failed && ui.state.saveFailure != nil, "save failed stays on review")
        storage.blockedKey = nil
        try require(ui.confirm(failed, roomID: "7") && ui.state.saveFailure == nil, "retry same review")
        guard let saved = ui.confirmedIdentity(for: "same") else { throw CheckFailure(name: "retry binding") }
        try require(revoke(saved), "revoke after successful retry")
        ui.refresh()
        try await deliver()
        _ = try bind()
        ui.refresh()
        try await until("access revoked") { api.devices.count > index }
        api.devices[index].waiting.resume(throwing: MijiaFailure.revoked)
        try await until("revoked cleared") { ui.state.page == .expired }
        try require(storage.values["checks.head"] == nil && storage.receipt == nil &&
                    ui.confirmedIdentity(for: "same") == nil, "revoked clears confirmation")
        print("PASS protected restart, renewal, relogin, account A-B-A, failed save, revocation and cold start")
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
                    ui.state.inventory?.devices.first?.id == "old" && !ui.state.canBrowseRows &&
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
        try require(!ui.state.canBrowseRows && ui.state.showRefreshIndicator, "cached switch stays gated")
        try await finish(6, rows)
        ui.network(available: false, changed: true)
        try require(!ui.state.canBrowseRows && ui.state.rowSlots != original, "failed read moves retry row")
        let offlineRows = ui.state.rowSlots
        let reads = api.reads
        ui.refresh()
        try require(ui.state.networkUnavailable && ui.state.showsRetry && reads == api.reads,
                    "offline shows a disabled retry without sending reads")
        ui.network(available: true, changed: true)
        try require(!ui.state.canBrowseRows, "reconnect still needs a complete read")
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
        let ui = MijiaControl(api: api, vault: vault)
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
        try require(original != nil && ui.state.inventory == original && ui.state.selected?.name == "原房",
                    "expired home retains previous inventory")
        let reads = api.reads
        let writes = storage.writes
        ui.select(alternate)
        ui.refresh()
        ui.foreground(true)
        ui.network(available: true, changed: true)
        await Task.yield()
        try require(api.reads == reads && storage.writes == writes && ui.state.inventory == original,
                    "expired selection and refresh cannot reuse credentials")
        ui.scan()
        try await until("scan from expired") { api.tickets.count == 1 }
        api.tickets[0].resume(returning: ticket("return"))
        try await until("scan ready") { ui.state.scan == .ready }
        ui.back()
        try require(ui.state.page == .expired && ui.state.inventory == original && ui.state.qr == nil,
                    "back restores read-only inventory")
        print("PASS expiry, read-only restrictions and scan return")

        for account in ["100", "200"] {
            let n = api.tickets.count
            let count = api.devices.count
            let previous = ui.state.inventory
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
            try require(updates.allSatisfy { $0.inventory == nil } &&
                        updates.first(where: { $0.page == .home })?.selected == nil &&
                        ui.state.selected?.name == (account == "100" ? "原房" : "新房"),
                        "no old data published before fresh account inventory")
            if account == "200" {
                try require(updates.allSatisfy { !$0.homes.contains { $0.name == "原房" } },
                            "no former account house during switch")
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
                try require(ui.state.inventory != previous, "same account fetched new data")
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
        api.devices[start + 2].waiting.resume(throwing: MijiaFailure.revoked)
        try await until("revoked") { ui.state.page == .expired }
        try require(ui.state.homes.isEmpty && ui.state.inventory == nil && ui.state.selected == nil &&
                    storage.values["active"] == nil, "revoked clears old account")
        print("PASS renewal and revocation")
        ui.detach()
        try vault.save(credentials("100"))
        let fresh = MijiaControl(api: api, vault: vault)
        fresh.attach()
        try await until("before explicit logout") { api.devices.count == start + 4 }
        api.devices[start + 3].waiting.resume(returning: ["device_info": [["did": "logout"]]])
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
    }

    @MainActor private static func logoutFault(_ fault: LogoutFault) async throws {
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
        ui.refresh()
        try await until("old request is pending") { cloud.devices.count == 2 }

        storage.failPrimary = fault.primary
        storage.failBackup = fault.backup
        storage.locked = fault.deletion
        ui.logout()
        let previousReads = cloud.reads
        cloud.devices[1].waiting.resume(returning: ["device_info": [["did": "fixture-late"]]])
        ui.refresh()
        ui.select(oldHome)
        ui.scan()
        ui.foreground(true)
        ui.network(available: true, changed: true)
        try await Task.sleep(for: .milliseconds(30))
        try require(ui.state.page == .cleanup && ui.state.homes.isEmpty && ui.state.selected == nil &&
            ui.state.inventory == nil && cloud.reads == previousReads && cloud.tickets.isEmpty,
            "current process suppresses old account and all late requests")

        let totalFailure = fault.primary && fault.backup && fault.deletion
        if totalFailure {
            // Nothing was persisted. Once storage is readable again, the old state is indistinguishable
            // from an install that did not try to sign out.
            storage.locked = false
        }
        let cold = MijiaControl(api: cloud, vault: vault)
        cold.attach()
        if totalFailure {
            try await until("residual risk: old request after total persistence failure") { cloud.devices.count == 3 }
            cloud.devices[2].waiting.resume(returning: ["device_info": [["did": "fixture-old-account"]]])
            try await until("residual risk: old account visible after cold start") { cold.state.inventory?.devices.count == 1 }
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
        print(totalFailure ? "REPRO I1-18 residual risk: \(fault.description)" : "PASS I1-18: \(fault.description)")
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
        try require(ui.state.inventory?.home.id == "20" && ui.state.load == .loading, "I1-09 own cache only")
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
            "I1-03 removed home falls back without old devices")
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
        print("PASS I1-18 selected offline assertions")
    }

    private static func tryChoice(_ vault: MijiaVault) -> String? { (try? vault.house(for: "100")) ?? nil }
}
