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
    func read(_ api: ReadAPI, _ payload: JSON, session: MijiaSession) async throws -> Any
}

struct MijiaRoom: Identifiable, Equatable {
    let id: String
    let name: String
    let members: Set<String>
}

struct MijiaHome: Identifiable, Equatable {
    let id: String
    let owner: String
    let name: String
    let rooms: [MijiaRoom]
}

struct MijiaDevice: Identifiable, Equatable {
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

struct MijiaInventory: Equatable {
    let home: MijiaHome
    var devices: [MijiaDevice]

    // A child is addressed by its own DID. The optional channel is an
    // additional identity discriminator, not a prerequisite for a gateway.
    func parentReady(for device: MijiaDevice) -> Bool {
        guard device.parentID != nil else { return true }
        guard let hub = parent(of: device) else { return false }
        return hub.online == true && !hub.controlRestricted && !hub.malformedRoute && hub.model?.isEmpty == false
    }

    func canOpenControls(_ device: MijiaDevice) -> Bool {
        guard canIdentify(device), device.online == true, parentReady(for: device),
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

    func homes() async throws -> [MijiaHome] {
        let result = try await api.read(.homes, ["fg": true, "fetch_share": true, "fetch_share_dev": true,
            "fetch_cariot": true, "limit": 300, "app_ver": 7, "plat_form": 0], session: session)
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
            let page = try await api.read(.devices, ["home_owner": owner, "home_id": homeID,
                "limit": 100, "start_did": cursor, "get_split_device": true, "support_smart_home": true,
                "get_cariot_device": true, "get_third_device": true], session: session)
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
                        guard id == homeID else { throw MijiaFailure.identity }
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
            let raw = try await api.read(.properties, ["params": params], session: session)
            guard let rows = raw as? [JSON] else { throw MijiaFailure.invalid }
            var expected = Dictionary(uniqueKeysWithValues: batch.map { (result.devices[$0].id, $0) })
            for row in rows {
                guard let index = try expected.removeValue(forKey: identifier(row["did"])),
                      number(row["siid"]) == 2, number(row["piid"]) == 1, let code = number(row["code"])
                else { throw MijiaFailure.identity }
                if code == 0, let value = row["value"] as? NSNumber,
                   String(cString: value.objCType) == "c" || [0, 1].contains(number(value) ?? -1) {
                    result.devices[index].powered = value.boolValue
                }
            }
        }
        return result
    }
}
