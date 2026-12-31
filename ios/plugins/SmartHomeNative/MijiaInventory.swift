import Foundation

struct MijiaTicket {
    let qr: URL
    let poll: URL
    let base: MijiaSession
}

@MainActor
protocol MijiaAPI {
    func start() async throws -> MijiaTicket
    func poll(_ url: URL) async throws -> JSON
    func exchange(_ reply: JSON, base: MijiaSession) async throws -> MijiaSession
    func renew(_ previous: MijiaSession) async throws -> MijiaSession
    func renew(_ previous: MijiaSession, beforeTicket: () throws -> Void) async throws -> MijiaSession
    func read(_ api: ReadAPI, _ payload: JSON, session: MijiaSession) async throws -> Any
}

extension MijiaAPI {
    func renew(_ previous: MijiaSession, beforeTicket: () throws -> Void) async throws -> MijiaSession {
        try await renew(previous)
    }
}

struct MijiaRoom: Identifiable, Equatable, Codable {
    let id: String
    let name: String
    let members: Set<String>
}

struct MijiaHome: Identifiable, Equatable, Codable {
    let id: String
    let owner: String
    let name: String
    let rooms: [MijiaRoom]
}

struct MijiaDevice: Identifiable, Equatable, Codable {
    let id: String
    let name: String
    let model: String?
    let specType: String?
    let parentID: String?
    var roomID: String?
    let online: Bool?
    var powered: Bool?
    var confirmed = false
    var part: String?
    var channelID: String?
    var controlRestricted = false
    var malformedRoute = false

    var specVersion: Int? {
        guard let parts = specType?.split(separator: ":", omittingEmptySubsequences: false),
              (parts.count == 7 || (parts.count == 8 && parts[7].count == 8 && parts[7].allSatisfy(\.isHexDigit))),
              parts[0...2] == ["urn", "miot-spec-v2", "device"],
              parts[3...5].allSatisfy({ !$0.isEmpty }) else { return nil }
        return Int(parts[6])
    }
}

struct MijiaInventory: Equatable, Codable {
    let home: MijiaHome
    var devices: [MijiaDevice]

    var withoutSplitRows: MijiaInventory {
        let models = Dictionary(devices.compactMap { device -> (String, String)? in
            guard device.parentID == nil, let model = device.model else { return nil }
            return (device.id, model)
        }, uniquingKeysWith: { first, _ in first })
        return MijiaInventory(home: home, devices: devices.filter { device in
            if device.id.range(of: "[.]s[0-9]+$", options: .regularExpression) != nil { return false }
            guard let parentID = device.parentID, parentID != device.id,
                  let model = device.model else { return true }
            return models[parentID] != model
        })
    }

    // A child is addressed by its own DID. The optional channel is an
    // additional identity discriminator, not a prerequisite for a gateway.
    func parentReady(for device: MijiaDevice) -> Bool {
        guard device.parentID != nil else { return true }
        guard let hub = parent(of: device) else { return false }
        return hub.online == true && !hub.controlRestricted && !hub.malformedRoute && hub.model?.isEmpty == false
    }

    func canOpenControls(_ device: MijiaDevice) -> Bool {
        guard canIdentify(device), device.online != false, !device.controlRestricted, parentReady(for: device),
              let model = device.model, MijiaCatalog.hasControls(device) else { return false }
        return !MijiaCommandTarget.splitReadOnly(did:device.id, model:model, parentModel:parent(of:device)?.model)
    }

    func parent(of device: MijiaDevice) -> MijiaDevice? {
        guard let parentID = device.parentID, parentID != device.id,
              let parent = devices.first(where: { $0.id == parentID }), parent.parentID == nil else { return nil }
        return parent
    }
}

@MainActor
struct MijiaInventoryReader {
    let api: MijiaAPI
    let session: MijiaSession
    var foreignOwnership: (() -> Void)? = nil
    var readAuthorized: ((ReadAPI, JSON) async throws -> Any)? = nil

    private func read(_ route: ReadAPI, _ payload: JSON) async throws -> Any {
        if let readAuthorized { return try await readAuthorized(route, payload) }
        return try await api.read(route, payload, session: session)
    }

    func homes() async throws -> [MijiaHome] {
        let result = try await read(.homes, ["fg": true, "fetch_share": true, "fetch_share_dev": true,
            "fetch_cariot": true, "limit": 300, "app_ver": 7, "plat_form": 0])
        guard let root = result as? JSON, try !more(root), let rows = root["homelist"] as? [JSON],
              let shared = (root["share_home_list"] ?? [JSON]()) as? [JSON]
        else { throw MijiaFailure.invalid }
        var seen: [String: MijiaHome] = [:]
        var ordered: [MijiaHome] = []
        for row in rows + shared {
            let id = try identifier(row["id"])
            guard let rooms = (row["roomlist"] ?? [JSON]()) as? [JSON] else { throw MijiaFailure.invalid }
            var roomIDs = Set<String>()
            let mapped = try rooms.map { room in
                let roomID = try identifier(room["id"])
                guard roomIDs.insert(roomID).inserted else { throw MijiaFailure.identity }
                guard let members = (room["dids"] ?? [Any]()) as? [Any] else { throw MijiaFailure.invalid }
                return try MijiaRoom(id: roomID, name: room["name"] as? String ?? "", members: Set(members.map(identifier)))
            }
            let home = try MijiaHome(id: id, owner: identifier(row["uid"]),
                name: row["name"] as? String ?? "", rooms: mapped)
            if let duplicate = seen[id] {
                guard duplicate == home else { throw MijiaFailure.identity }
            } else {
                seen[id] = home
                ordered.append(home)
            }
        }
        return ordered
    }

    func devices(in home: MijiaHome) async throws -> MijiaInventory {
        guard let owner = Int(home.owner), let homeID = Int(home.id) else { throw MijiaFailure.invalid }
        var cursor = ""
        var visited = Set<String>()
        var rows: [MijiaDevice] = []
        var byID: [String: MijiaDevice] = [:]
        var assignments: [String: Set<String>] = [:]
        for room in home.rooms {
            for member in room.members { assignments[member, default: []].insert(room.id) }
        }
        let roomIDs = Set(home.rooms.map(\.id))
        repeat {
            try Task.checkCancellation()
            guard visited.count < 100, visited.insert(cursor).inserted else { throw MijiaFailure.invalid }
            let page = try await read(.devices, ["home_owner": owner, "home_id": homeID,
                "limit": 100, "start_did": cursor, "get_split_device": false, "support_smart_home": true,
                "get_cariot_device": true, "get_third_device": true])
            guard let root = page as? JSON, let devices = root["device_info"] as? [JSON] else {
                throw MijiaFailure.invalid
            }
            for row in devices {
                let did = try identifier(row["did"])
                var malformed = did == "0"
                // An omitted row field inherits the scope of this home-specific
                // request. Only a definite foreign home invalidates the entire page.
                if let field = row["home_id"], !(field is NSNull), field as? String != "" {
                    if let text = try? identifier(field), let id = Int(text), id > 0, String(id) == text {
                        guard id == homeID else {
                            foreignOwnership?()
                            throw MijiaFailure.identity
                        }
                    } else {
                        malformed = true
                    }
                }
                var rooms = assignments[did] ?? []
                if let room = row["room_id"], let id = try? identifier(room), roomIDs.contains(id) {
                    rooms.insert(id)
                }
                // A malformed optional route must not fail the entire page or
                // silently become a writable standalone target. Channel 0 is a
                // discriminator; only parent_id uses zero as the absent sentinel.
                func routeID(_ raw: Any?) -> String? {
                    guard let raw, !(raw is NSNull) else { return nil }
                    guard let value = try? identifier(raw) else { malformed = true; return nil }
                    return value
                }
                let raw = row["parent_id"]
                let emptyParent = raw as? String == "" || number(raw) == 0 || raw as? String == "0"
                let parent = emptyParent ? nil : routeID(raw)
                var device = MijiaDevice(id: did, name: row["name"] as? String ?? "",
                    model: row["model"] as? String, specType: row["spec_type"] as? String, parentID: parent,
                    roomID: rooms.count == 1 ? rooms.first : nil, online: row["isOnline"] as? Bool)
                func validFlag(_ key: String, _ expected: Bool) -> Bool {
                    guard let value = row[key] else { return true }
                    guard let flag = value as? NSNumber, String(cString:flag.objCType) == "c" else { return false }
                    return flag.boolValue == expected
                }
                // Conflicting membership identifies no authoritative room or
                // permission, even when the owner or optional flags look valid.
                device.controlRestricted = rooms.count > 1 || !validFlag("isOnline",true) ||
                    !validFlag("canControl",true) || !validFlag("readOnly",false) ||
                    !validFlag("requiresAuthentication",false)
                // Never derive a label or physical channel from a DID suffix or array index.
                device.channelID = routeID(row["channel_id"])
                device.malformedRoute = malformed
                if malformed { device.controlRestricted = true }
                let labels = Set(["channel_name", "button_name"].compactMap {
                    (row[$0] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                }.filter { !$0.isEmpty && !$0.allSatisfy(\.isNumber) && $0 != did &&
                           $0 != parent && $0 != device.model && $0 != device.channelID })
                if labels.count == 1 { device.part = labels.first }
                if let existing = byID[did] {
                    guard existing == device else { throw MijiaFailure.identity }
                    continue
                }
                byID[did] = device
                rows.append(device)
            }
            guard try more(root) else { break }
            cursor = try identifier(root["max_did"])
            guard !cursor.isEmpty else { throw MijiaFailure.invalid }
        } while true
        return MijiaInventory(home: home, devices: rows)
    }

    func readLampStates(_ inventory: MijiaInventory) async throws -> MijiaInventory {
        // Include the protected sockets for display only. Never infer a write grant from this read.
        let models = ["cuco.light.sl4", "devcea.light.ls2302", "devcea.light.ls2304"]
        let eligible = inventory.devices.indices.filter {
            let row = inventory.devices[$0]
            let outlet = row.model == "chuangmi.plug.m1" || row.model == "chuangmi.plug.hmi208"
            let exactOutlet = outlet && row.specType.map {
                MijiaCatalog.fields(model:row.model ?? "",spec:$0).contains(where:\.isPlugPower)
            } == true
            return !row.malformedRoute && row.parentID == nil && row.specVersion != nil && row.online != false &&
                (models.contains(row.model ?? "") || exactOutlet)
        }
        var result = inventory
        for start in stride(from: 0, to: eligible.count, by: 30) {
            try Task.checkCancellation()
            let batch = eligible.dropFirst(start).prefix(30)
            let params: [JSON] = batch.map { ["did": result.devices[$0].id, "siid": 2, "piid": 1] }
            let raw = try await read(.properties, ["params": params])
            guard let rows = raw as? [JSON] else { throw MijiaFailure.invalid }
            var expected = Dictionary(uniqueKeysWithValues: batch.map { (result.devices[$0].id, $0) })
            for row in rows {
                if let affiliation = row["home_id"], !(affiliation is NSNull), affiliation as? String != "" {
                    let homeID = try identifier(affiliation)
                    guard let numeric = Int(homeID), numeric > 0, String(numeric) == homeID else {
                        throw MijiaFailure.invalid
                    }
                    guard homeID == inventory.home.id else {
                        foreignOwnership?()
                        throw MijiaFailure.identity
                    }
                }
                guard let index = try expected.removeValue(forKey: identifier(row["did"])),
                      number(row["siid"]) == 2, number(row["piid"]) == 1, let code = number(row["code"])
                else {
                    foreignOwnership?()
                    throw MijiaFailure.identity
                }
                if code == 0, let value = row["value"] as? NSNumber,
                   String(cString: value.objCType) == "c" || [0, 1].contains(number(value) ?? -1) {
                    result.devices[index].powered = value.boolValue
                }
            }
        }
        return result
    }
}

// Explicit presentation fields only. These descriptors cannot enter the write catalog.
struct MijiaStatus {
    enum Format {
        case temperature, humidity, occupancyCount, occupancyState, motion, pressure, contactLock, bolt, battery, outlet

        func display(_ raw: Any?) -> String? {
            switch self {
            case .temperature, .humidity:
                guard let value = raw as? NSNumber, String(cString: value.objCType) != "c",
                      value.doubleValue.isFinite else { return nil }
                let n = value.doubleValue
                if self == .humidity {
                    return (0...100).contains(n) ? "\(Int(n.rounded()))%" : nil
                }
                return String(format: "%.1f°C", n)
            case .occupancyCount, .occupancyState:
                guard let n = number(raw), n >= 0, self == .occupancyCount || n <= 1 else { return nil }
                return n == 0 ? "无人" : "有人"
            case .contactLock:
                return [1: "已打开", 2: "已关上"][number(raw) ?? -1]
            case .bolt:
                return [1: "已上锁", 2: "未上锁", 4: "未关好"][number(raw) ?? -1]
            case .battery:
                guard let value = number(raw), (0...100).contains(value) else { return nil }
                return "电量 \(value)%"
            case .motion, .pressure, .outlet:
                guard let value = raw as? NSNumber, String(cString: value.objCType) == "c" else { return nil }
                if self == .motion { return value.boolValue ? "有人移动" : "无人移动" }
                if self == .pressure { return value.boolValue ? "有压力" : "无压力" }
                return value.boolValue ? "已开启" : "已关闭"
            }
        }
    }

    let service: Int
    let field: Int
    let format: Format

    static func fields(for row: MijiaDevice) -> [Self] {
        let spec: String
        let fields: [Self]
        switch row.model {
        case "lumi.weather.v1":
            spec = "temperature-humidity-sensor:0000A00A:lumi-weather-v1:1"
            fields = [.init(service: 2, field: 1, format: .temperature), .init(service: 2, field: 2, format: .humidity)]
        case "miaomiaoce.sensor_ht.t2":
            spec = "temperature-humidity-sensor:0000A00A:miaomiaoce-t2:1"
            fields = [.init(service: 2, field: 1, format: .temperature), .init(service: 2, field: 2, format: .humidity)]
        case "xiaomi.sensor_ht.new3pr":
            spec = "temperature-humidity-sensor:0000A00A:xiaomi-new3pr:1:0000D063"
            fields = [.init(service: 7, field: 1001, format: .temperature), .init(service: 7, field: 1002, format: .humidity)]
        case "linp.sensor_occupy.es2":
            spec = "occupancy-sensor:0000A0BF:linp-es2:1"
            fields = [.init(service: 2, field: 1078, format: .occupancyCount)]
        case "xiaomi.sensor_occupy.03":
            spec = "occupancy-sensor:0000A0BF:xiaomi-03:"
            fields = [.init(service: 2, field: 1078, format: .occupancyState)]
        case "lumi.sensor_motion.aq2":
            spec = "motion-sensor:0000A014:lumi-aq2:1"
            fields = [.init(service: 2, field: 1, format: .motion)]
        case "lumi.sensor_motion.v2":
            spec = "motion-sensor:0000A014:lumi-v2:"
            fields = [.init(service: 2, field: 1, format: .motion)]
        case "linp.senpres.ps1bb":
            spec = "pressure-sensor:0000A0D3:linp-ps1bb:1"
            fields = [.init(service: 2, field: 1060, format: .pressure)]
        case "lumi.lock.mcn01":
            spec = "lock:0000A038:lumi-mcn01:1"
            fields = [.init(service: 5, field: 1, format: .contactLock)]
        case "oms.lock.dl01":
            spec = "lock:0000A038:oms-dl01:1"
            fields = [.init(service: 4, field: 1021, format: .bolt)]
        case "xiaomi.toothbrush.24p":
            spec = "toothbrush:0000A07E:xiaomi-24p:1"
            fields = [.init(service: 3, field: 1003, format: .battery)]
        case "chuangmi.plug.m1":
            spec = "outlet:0000A002:chuangmi-m1:1"
            fields = [.init(service: 2, field: 1, format: .outlet)]
        default: return []
        }
        let prefix = "urn:miot-spec-v2:device:" + spec
        let specs = spec.hasSuffix(":") ? (1...(row.model == "lumi.sensor_motion.v2" ? 2 : 3)).map { prefix + String($0) } : [prefix]
        return specs.contains(row.specType ?? "") ? fields : []
    }
}

struct MijiaSnapshot: Codable, Equatable {
    let account: String
    let selected: String?
    let homes: [MijiaHome]
    let inventories: [String: MijiaInventory]
    let readings: [MijiaCommands.StatusKey: MijiaCommands.StoredReading]
    let sensors: [MijiaCommands.StatusKey: String]
}
