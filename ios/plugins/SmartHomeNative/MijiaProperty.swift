import Foundation

// Temporary first-release device policy. Use the actual target model, never
// its gateway ancestor, display name, list position or an installation identifier.
enum MijiaDevicePolicy {
    private static let readOnly: Set<String> = [
        "chuangmi.plug.m1", "xiaomi.gateway.hub1", "lumi.gateway.v3",
        "xiaomi.router.ra69", "xiaomi.router.rn02", "xiaomi.router.v2", "xiaomi.router.r3p"
    ]
    static func permits(model: String, key: MijiaFeatureNames.Key) -> Bool {
        guard !readOnly.contains(model) else { return false }
        if model == "chuangmi.plug.hmi208", key == .property(2,1) { return false }
        if model == "zemi.curtain.zm85", key == .property(3,1) { return false }
        return true
    }
}

enum MijiaRisk: Int, Codable { case direct, confirm, hold }

struct MijiaProperty: Decodable, Identifiable, Equatable {
    let line: Int
    let model: String
    let specs: [String]
    let service, field: Int
    let format, unit: String
    let readable: Bool
    let part, label: String
    let risk: MijiaRisk
    let values: [Int]?
    let names: [String]?
    let limits: [Double]?
    let operation: MijiaOperation?
    let inputIDs: [Int]?

    var id: Int { line }
    var key: MijiaFeatureNames.Key { isAction ? .action(service,field) : .property(service, field) }
    var isSwitch: Bool { format == "bool" }
    var isPlugPower: Bool { [167,179,190,233,245,701,1004].contains(line) }
    var isHeater: Bool { model == "viomi.waterheater.u1" }
    var isHeaterPower: Bool { isHeater && service == 2 && field == 6 }
    var isAC: Bool { specs.first?.contains(":air-conditioner:") == true }
    var isPower: Bool {
        isPlugPower || isHeaterPower || [644,957,809].contains(line) || (isSwitch && service == 2 && field == 1 &&
            ["空调","电热毯","灯","新风机","除湿机","洗衣机","加湿器","空气净化器","风扇","总开关"].contains(part))
    }
    var quick: Bool {
        readable && isPower && line != 1092
    }
    var wall: Bool { [394,397,400,644,655,659,671,674,957,973,976,979].contains(line) }
    var oneShot: Bool {
        isPulse || !readable || [217,258,259,260,371,587,921,948,1038,1383].contains(line)
    }
    var needsMode: Bool { [350,352,1059,1061,1161,1163,1340,1342].contains(line) }
    var modeLine: Int? {
        switch line {
        case 350,352: return 351
        case 1059,1061: return 1060
        case 1161,1163: return 1162
        case 1340,1342: return 1341
        default: return nil
        }
    }
    var choices: [Int] {
        if [351,1060,1341].contains(line) { return [1,2,4,3,0] }
        if movement { return [1,0,2] }
        if [203,281,317].contains(line) { return (values ?? []).filter { $0 != 0 } }
        if line == 206 { return (values ?? []).filter { $0 != -1 } }
        if line == 1172 { return [0,2,7,3,8,4] }
        return (values ?? []).filter { line != 1360 || MijiaPurifierMode(rawValue:$0) != nil }
    }
    var canStopUnknown: Bool {
        isPower && (isHeater || isPlugPower || isAC || part == "灯" || part == "空气净化器")
    }
    var minimum: Double { limits?[0] ?? 0 }
    var maximum: Double { line == 1178 ? 100 : (limits?[1] ?? 1) }
    var step: Double { limits?[2] ?? 1 }
    func accepts(_ value: Double, forWrite: Bool = true) -> Bool {
        guard value.isFinite else { return false }
        if isAction { return canSendWithoutParameters && value == 0 }
        if isTime { return MijiaPeriod(packed:value) != nil }
        if operation == .blocked || operation == .mosquito || operation == .rgb { return false }
        if isSwitch { return value == 0 || value == 1 }
        if let values {
            guard let code = Int(exactly: value) else { return false }
            return (forWrite ? choices : values).contains(code)
        }
        guard let limits, limits.count == 3, step > 0, value >= minimum,
              value <= maximum else { return false }
        return Int(exactly: (value - minimum) / step) != nil
    }

    func decode(_ raw: Any?) -> Double? {
        if isTime {
            guard let string = raw as? String else { return nil }
            return MijiaPeriod(reading:string)?.packed
        }
        guard !isAction, let number = raw as? NSNumber else { return nil }
        let boolean = String(cString: number.objCType) == "c"
        if boolean != isSwitch { return nil }
        let value = number.doubleValue
        return accepts(value, forWrite: false) ? value : nil
    }

    func wireValue(_ value: Double) throws -> Any {
        guard !isAction, accepts(value) else { throw MijiaFailure.invalid }
        if isTime, let period = MijiaPeriod(packed:value) { return period.wire }
        if isSwitch { return value == 1 }
        if format == "float" { return value }
        guard let n = Int(exactly: value) else { throw MijiaFailure.invalid }
        return n
    }

    func display(_ value: Double) -> String {
        if isSwitch { return value == 1 ? "开启" : "关闭" }
        if isTime, let period = MijiaPeriod(packed:value) { return period.display }
        if [295,296,297,331,332,333].contains(line) { return String(format:"%.1f秒",value/1000) }
        if line == 1383 { return value == 0 ? "关" : String(Int(ceil(value/60))) + " 分钟" }
        if line == 1102 { return value == 1 ? "开" : "关" }
        if line == 1373, let i = Int(exactly:value), (1...4).contains(i) { return ["一档","二档","三档","四档"][i-1] }
        if let values, let names, let i = values.firstIndex(where: { Double($0) == value }) {
            if [395,398,401,645,656,660,672,675,958,974,977,980].contains(line) { return value == 1 ? "开" : "关" }
            if line == 246 { return ["恢复原样","开","关"][i] }
            if line == 505 { return ["自身音乐","外部声音"][i] }
            if line == 582 { return ["恢复原样","开灯"][i] }
            if line == 570 && i == 0 { return "单色" }
            if line == 565 { return names[i].replacingOccurrences(of:"模式",with:"") }
            if [1036,1139].contains(line) && i == 0 { return "关" }
            if [1017,1345,1378].contains(line) && names[i].hasPrefix("档位"), let n = names[i].last?.wholeNumberValue, (1...5).contains(n) {
                return ["一档","二档","三档","四档","五档"][n-1]
            }
            return names[i]
        }
        let suffix = ["celsius":"°C","percentage":"%","kelvin":"K","minutes":"分钟",
                      "seconds":"秒","hours":"小时","watt":"W"][unit] ?? ""
        return (Int(exactly: value).map(String.init) ?? String(value)) + suffix
    }

    func needsMatch(_ value: Double) -> Bool {
        line == 1383 || (isPlugPower && value == 0) || ([388,454,489,523,1262,1294].contains(line) && value == 1)
    }

    func requirement(_ value: Double, mode: Double?, critical: Bool) -> MijiaRisk {
        if isPlugPower { return .direct }
        if [168,191,467,468,502,503,702].contains(line) { return .confirm }
        if wall { return critical ? .confirm : .direct }
        if [364,1014,1016,1041,1092,1122,1124,1153,1165,1343].contains(line) && value == 0 { return .direct }
        if line == 627 && value == 0 { return .direct }
        if [351,1060,1162,1341].contains(line) { return ["制热","自动"].contains(display(value)) ? .confirm : .direct }
        if needsMode {
            if isPower && value == 0 { return .direct }
            let nonHeating: [Double] = line == 1161 || line == 1163 ? [2,3,4] : [1,2,4]
            return mode.map(nonHeating.contains) == true ? .direct : .confirm
        }
        if [248,253,261,367,372,373,633,996,1020,1037,1071,1072,1075,1101,1128,1129,1141,1348,1377].contains(line) {
            return value == 0 ? .hold : .confirm
        }
        if [388,454,489,523,1262,1294].contains(line) && value == 1 { return .confirm }
        return risk
    }

    func permitsDeviceWrite(_ value: Double) -> Bool {
        guard MijiaDevicePolicy.permits(model:model,key:key), accepts(value), line != 921 else { return false }
        // The reference represents relative shortcuts with absolute sliders.
        if [1320,1321,1322].contains(line) { return false }
        if line == 948 && [2,3,4].contains(value) { return false }
        if isHeater { return isHeaterPower && value == 0 }
        return true
    }
}

enum MijiaCatalog {
    static let properties = (try? JSONDecoder().decode([MijiaProperty].self,
        from: Data(MijiaCatalogData.json.utf8))) ?? []
    static let operations = (try? JSONDecoder().decode([MijiaProperty].self,
        from: Data(MijiaOperationData.json.utf8))) ?? []
    private static let extra = Dictionary(grouping: operations.filter(\.offered), by: \.model)
    static func additional(model:String, spec:String) -> [MijiaProperty] {
        extra[model]?.filter { $0.specs.contains(spec) } ?? []
    }
    private static let indexed = Dictionary(grouping: properties, by: \.model)
    static func fields(model: String, spec: String) -> [MijiaProperty] {
        indexed[model]?.filter { $0.specs.contains(spec) } ?? []
    }
    static func hasControls(_ row: MijiaDevice) -> Bool {
        guard let model = row.model, let spec = row.specType, !row.controlRestricted else { return false }
        return fields(model:model,spec:spec).contains(where:\.offered) || !additional(model:model,spec:spec).isEmpty
    }
    static func names(_ fields: [MijiaProperty]) -> MijiaFeatureNames {
        MijiaFeatureNames(fields.map { .init(key: $0.key, part: $0.part, name: $0.titleLabel) })
    }
}

enum MijiaWriteResult: Equatable {
    case success, accepted, failed, denied, offline, unauthorized, limited, unknown
    static func parse(_ response: JSON, did: String, property: MijiaProperty) -> Self {
        guard let top = number(response["code"]) else { return .unknown }
        if property.isAction {
            // Only the no-input/no-output Cookie contract is verified. In particular,
            // action code 1, a plist-style array or an absent echo is not a success.
            guard property.canSendWithoutParameters else { return .unknown }
            if top != 0 {
                guard response["result"] == nil, top != 1 else { return .unknown }
                return rejection(top,item:false)
            }
            guard let item = response["result"] as? JSON, (try? identifier(item["did"])) == did,
                  number(item["siid"]) == property.service, number(item["aiid"]) == property.field,
                  item["piid"] == nil, let code = number(item["code"]),
                  item["out"] == nil || (item["out"] as? [Any])?.isEmpty == true else { return .unknown }
            return code == 0 ? .success : rejection(code,item:true)
        }
        let rows = response["result"] as? [JSON]
        var code: Int?
        if let rows, !rows.isEmpty {
            guard rows.count == 1, let r = rows.first, (try? identifier(r["did"])) == did,
                  number(r["siid"]) == property.service, number(r["piid"]) == property.field,
                  let item = number(r["code"]) else { return .unknown }
            code = item
        } else if response["result"] != nil && rows == nil { return .unknown }
        if top == -704083036 || code == -704083036 { return .unknown }
        if [0,1].contains(top) {
            guard let code else { return .unknown }
            if code == 0 || code == 1 { return top == 0 && code == 0 ? .success : .accepted }
            return rejection(code, item: true)
        }
        guard code == nil || code == top else { return .unknown }
        return rejection(top, item: false)
    }
    private static func rejection(_ code: Int, item: Bool) -> Self {
        switch code {
        case -704010000: return item ? .denied : .unauthorized
        case 401, 3: return item ? .unknown : .unauthorized
        case 429: return .limited
        case -704042011, -704090001: return .offline
        case 403: return item ? .denied : .failed
        case -704030013, -704040002, -704040003, -704040999, -704220008, -704220043: return .failed
        default: return .unknown
        }
    }
}
extension MijiaProperty {
    func title(device: MijiaDeviceName, name: String, value: Double) -> String {
        if let title = operationTitle(device,value:value) { return title }
        if line == 1092 { return value == 1 ? "开启" + device.full + "？" : "关闭" + device.full + "？" }
        if isPower { return (value == 1 ? "开启" : "关闭") + device.full + "？" }
        if [351,1060,1341].contains(line), display(value) == "自动" { return device.full + "切到自动？" }
        if isSwitch { return MijiaCopy.confirmFeature(device,name,enabled:value == 1) }
        if unit == "celsius" { return device.full + "调到 " + display(value) + "？" }
        if values != nil {
            if (isAC || [351,1060,1341].contains(line)) && display(value) == "制热" { return device.full + "切到制热？" }
            return MijiaCopy.confirmOption(device,name,value:display(value))
        }
        return device.full + name + "调到 " + display(value) + "？"
    }
    func question(device: MijiaDeviceName, name: String, value: Double) -> MijiaCopy.Question {
        if let question = operationQuestion(device,value:value) { return question }
        let feature = name.count >= 6 ? "「" + name + "」" : name
        if isSwitch {
            let prefix = device.full + (isPower ? "" : feature)
            return value == 1 ? .init(text:prefix+"开了吗？",no:"没开",yes:"开了")
                              : .init(text:prefix+"关了吗？",no:"没关",yes:"关了")
        }
        if values != nil { return MijiaCopy.question(device,name,.option(display(value))) }
        if line == 1178 { return MijiaCopy.question(device,name,.percent(Int(value))) }
        return .init(text:device.full + (unit == "celsius" ? "" : feature) + "调到 " +
                     display(value) + " 了吗？",no:"没调到",yes:"调到了")
    }
}
