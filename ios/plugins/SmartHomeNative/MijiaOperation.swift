import Foundation

// Keys remain in distinct MIoT namespaces even when the numeric IIDs coincide.
// Unsupported signatures stay in the audit catalogue, never in the device's controls.
enum MijiaOperation: String, Decodable {
    case action, seek, speak, directive, calibration, blocked, rgb, single
    case period, ring, minute, option, mosquito
}

enum MijiaFeedback { case ask, media, transient, remote }

struct MijiaPeriod: Equatable {
    let start: Int
    let end: Int
    init?(start: Int, end: Int) {
        guard (0..<1440).contains(start), (0..<1440).contains(end) else { return nil }
        self.start = start
        self.end = end
    }
    init?(reading: String) {
        let sides = reading.split(separator:"-",omittingEmptySubsequences:false)
        func minutes(_ side: Substring) -> Int? {
            let fields = side.split(separator:":",omittingEmptySubsequences:false)
            guard fields.count == 3, fields.allSatisfy({ $0.utf8.count == 2 && $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  let hours = Int(fields[0]), hours < 24, let minutes = Int(fields[1]), minutes < 60,
                  fields[2] == "00" else { return nil }
            return hours*60 + minutes
        }
        guard sides.count == 2, let a = minutes(sides[0]), let b = minutes(sides[1]) else { return nil }
        self.init(start:a,end:b)
    }
    // Lossless local representation for the existing scalar journal. Never sent on the wire.
    init?(packed: Double) {
        guard let n = Int(exactly:packed), n >= 0 else { return nil }
        self.init(start:n/1440,end:n%1440)
    }
    var packed: Double { Double(start*1440+end) }
    static func clock(_ minute: Int) -> String { String(format:"%02d:%02d",minute/60,minute%60) }
    var display: String { Self.clock(start) + "–" + Self.clock(end) }
    var wire: String { Self.clock(start) + ":00-" + Self.clock(end) + ":00" }
}

// Only the reviewed, presentable keys are eligible. Rows within each card use this
// ordering, then the exact profile filters out any absent service or version.
enum MijiaCard {
    static let front = [
        167,168,169,179,180,190,192,191,202,204,203,233,235,245,249,278,279,314,315,
        350,352,351,364,366,365,394,397,400,
        445,452,449,450,453,480,487,484,485,488,517,521,519,520,522,544,545,562,563,
        627,644,655,659,671,674,684,701,702,809,810,811,817,827,828,916,918,945,946,
        957,973,976,979,993,995,1004,1006,1014,1015,1021,1031,1032,1033,1059,1061,1060,
        1099,1100,1093,1111,1112,1113,1122,1140,1142,1153,1161,1163,1162,
        1232,1235,1233,1234,1260,1266,1264,1263,1265,1285,1292,1289,1290,1293,
        1314,1315,1316,1340,1342,1341,1358,1360,1372,1373,1378,1376
    ]
    static let more = [
        206,207,210,208,246,250,258,259,281,280,282,317,316,318,
        353,354,371,368,369,370,367,387,403,406,405,414,409,411,410,419,418,417,393,
        446,462,459,447,451,465,466,455,456,457,481,498,495,482,486,499,500,490,491,492,504,505,
        518,530,527,531,532,524,564,565,566,567,568,570,634,635,636,633,645,646,656,660,657,672,675,
        812,813,818,815,816,958,961,974,977,980,982,983,996,
        1016,1017,1022,1023,1020,1018,1019,1040,1038,1036,1034,1037,1039,1042,1041,1045,1062,1063,
        1094,1095,1096,1097,1098,1102,1101,1092,1110,1139,1141,1170,1171,1172,1169,1164,1165,1166,1167,1168,
        1236,1245,1243,1247,1244,1246,1239,1240,1242,1241,1231,
        1261,1268,1270,1272,1286,1300,1297,1287,1291,1304,1305,1301,1302,1303,
        1317,1318,1345,1346,1347,1343,1344,1349,1350,1359,1362,1363,1364,1361,
        1374,1375,1379,1380,1384,1383,1382,1381,1377
    ]
    static let advanced: [(String,[Int])] = [
        ("维护",[212]),("保护",[248]),("用电提醒",[263,264,265]),
        ("助眠",[288,287,289,290,324,323,325,326]),("唤醒",[292,291,293,294,328,327,329,330]),
        ("渐变",[295,296,297,331,332,333]),("保护",[372,373]),
        ("无线开关",[395,398,401]),("音箱",[389,388,390,464,454,458,463,467,468,
            493,489,494,501,503,502,525,523,526,534,1273,1262,1269,1295,1294,1296,1306]),
        ("设置",[582,584,585,586,589]),("睡眠",[1180,1189]),("喜好",[1192,1193]),
        ("冷热",[1194,1195]),("风",[1178,1196]),("声音和灯",[1173,1197,1198,1199,1200,1174,1175]),
        ("维护",[1191,1202])
    ]
    // Each group is one horizontal row. A missing key never creates a dummy action.
    static let strips = [
        [452,449,450,453],[462,459],[447,451],[487,484,485,488],[498,495],[482,486],[521,519,520,522],[530,527],
        [827,828],[993,995],[1099,1100],[1111,1112,1113],
        [1233,1234],[1243,1247,1244],[1239,1240,1242,1241],
        [1266,1264,1263,1265],[1268,1270],[1292,1289,1290,1293],[1300,1297],[1287,1291],[1379,1380]
    ]
    static let order = front + more + advanced.flatMap { $0.1 }
    static let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element,$0.offset) })
    static let titles: [Int:String] = [
        212:"重置场景",168:"USB 供电",169:"指示灯",191:"USB 供电",206:"场景",208:"场景亮度",235:"指示灯",
        246:"来电后",248:"童锁",249:"指示灯",250:"指示灯勿扰",253:"充电保护",258:"倒计时关闭",
        261:"功率限制",263:"用电提醒",264:"每日提醒",265:"每月提醒",282:"墙开关不断电",318:"墙开关不断电",
        288:"自定义助眠",292:"自定义唤醒",324:"自定义助眠",328:"自定义唤醒",
        295:"开灯渐变",296:"关灯渐变",297:"调节渐变",331:"开灯渐变",332:"关灯渐变",333:"调节渐变",
        352:"温度",353:"风速",366:"温度",367:"童锁",369:"指示灯",370:"状态灯",371:"倒计时关闭",
        372:"防冻保护",373:"防烫伤保护",388:"麦克风静音",394:"左键",397:"中键",400:"右键",
        395:"左键无线开关",398:"中键无线开关",401:"右键无线开关",403:"屏幕亮度",406:"自动亮度",409:"按键音",
        417:"回主页",454:"麦克风静音",455:"闹钟",467:"环境音检测",468:"分贝检测",
        489:"麦克风静音",490:"闹钟",502:"分贝检测",503:"环境音检测",504:"声光律动",523:"麦克风静音",
        563:"亮度",564:"色温",566:"主灯",567:"氛围灯",570:"氛围灯效果",582:"来电后",
        585:"墙开关不断电",589:"遥控器",635:"长续航",636:"末端减速",645:"无线开关",646:"来电后",
        655:"左键",656:"左键无线开关",657:"左键来电后",659:"右键",660:"右键无线开关",
        671:"左键",672:"左键无线开关",674:"右键",675:"右键无线开关",702:"来电后",
        812:"氛围灯",813:"氛围灯亮度",827:"继续",828:"结束",946:"位置",958:"无线开关",961:"指示灯",
        974:"左键无线开关",977:"中键无线开关",980:"右键无线开关",982:"指示灯",983:"防闪烁",
        995:"停止",1006:"指示灯",1017:"加热档位",1018:"重置中效滤芯",1019:"重置高效滤芯",1020:"童锁",
        1021:"风量",1022:"屏幕",1033:"湿度",1036:"指示灯",1037:"童锁",1038:"定时关机",1039:"关机后吹干",
        1040:"负离子",1041:"紫外线",1061:"温度",1062:"风速",1092:"电源",1094:"水量",1097:"水温",
        1098:"烘干",1099:"开始",1101:"童锁",1102:"提示音",1110:"吸力",1111:"开始",1112:"停止",1113:"回充",
        1140:"冷藏温度",1141:"冷藏室",1142:"冷冻温度",1342:"温度",1345:"风速",1347:"上下角度",
        1349:"指示灯",1350:"指示灯亮度",1373:"档位",1378:"档位",1375:"摆风角度",1377:"童锁",
        1382:"指示灯",1383:"倒计时关闭",1384:"风速微调"
    ]
}

extension MijiaProperty {
    func matches(_ observed: Double, target: Double, previous: Double?, elapsed: Duration) -> Bool {
        guard let previous, target != previous, observed != previous else { return false }
        if observed == target { return true }
        guard line == 1383, observed > 0, observed < target, elapsed >= .zero else { return false }
        // Countdown seconds tick at an unknown phase. One boundary tick plus
        // actual whole seconds, never more than the 10-second verification window.
        let ticks = min(10, Int(elapsed.components.seconds) + 1)
        return target - observed <= Double(ticks)
    }
    var controlStep: Double { line == 1038 ? 10 : line == 1383 ? 600 : step }
    func next(from value:Double,direction:Double) -> Double {
        if let i = choices.firstIndex(where:{ Double($0) == value }) {
            let next = i + (direction < 0 ? -1 : 1)
            return choices.indices.contains(next) ? Double(choices[next]) : .nan
        }
        let units = value/controlStep
        return (direction < 0 ? ceil(units)-1 : floor(units)+1)*controlStep
    }
    var isAction: Bool { format == "action" }
    var isPulse: Bool { isAction || operation == .single }
    var isTime: Bool { operation == .period }
    var isRing: Bool { operation == .ring }
    var titleLabel: String { MijiaCard.titles[line] ?? label }
    var feedback: MijiaFeedback {
        switch line {
        case 417...419,1239...1247,1379,1380: return .remote
        case 447...453,459,462,482...488,495,498,519...522,527,530,
             1233,1234,1263...1266,1268,1270,1287...1293,1297,1300: return .media
        case 390,391,393,457,458,460,463,492,494,496,501,524,526,528,534,
             1267,1269,1272,1296,1298,1303,1306: return .transient
        default: return .ask
        }
    }
    var isStop: Bool { [828,993,995,1100,1112].contains(line) }
    var movement: Bool { [627,684,945].contains(line) }
    func isStop(_ value: Double) -> Bool { isStop || (movement && value == 0) }
    var canSendWithoutParameters: Bool { operation == .action && inputIDs == [] && line != 1238 }
    var offered: Bool {
        guard MijiaCard.rank[line] != nil, MijiaDevicePolicy.permits(model:model,key:key) else { return false }
        switch operation {
        case .none, .period, .ring, .single, .option: return true
        case .action: return canSendWithoutParameters
        default: return false
        }
    }
    func allowsControl(_ value: Double) -> Bool {
        guard offered, accepts(value) else { return false }
        if [1122,1153].contains(line) { return value == 0 }
        if values != nil && !choices.contains(Int(value)) { return false }
        if line == 1038 && Int(value) % 10 != 0 { return false }
        if line == 1383 && Int(value) % 600 != 0 { return false }
        return true
    }

    func operationTitle(_ device: MijiaDeviceName, value: Double) -> String? {
        if isTime, let period = MijiaPeriod(packed:value) {
            return MijiaCopy.confirmPeriod(device,from:MijiaPeriod.clock(period.start),to:MijiaPeriod.clock(period.end))
        }
        let n = device.full
        if line == 168 || line == 191 {
            return (value == 1 ? "开启" : "关闭") + (device.duplicate ? n + "「USB 供电」" : " USB 供电") + "？"
        }
        switch line {
        case 212: return "重置" + n + "场景？"
        case 627: return (value == 1 ? "打开" : "关闭") + n + "？"
        case 827: return n + "继续打印？"
        case 1018: return "重置" + n + "中效滤芯？"
        case 1019: return "重置" + n + "高效滤芯？"
        case 1045: return "重置" + n + "滤网？"
        case 1099: return n + "开始洗？"
        case 1111: return n + "开始清扫？"
        case 1113: return n + "回去充电？"
        case 1190: return "重置" + n + "驱蚊滤网？"
        case 1191,1361: return "重置" + n + "滤芯？"
        case 1202: return "恢复" + n + "默认设置？"
        case 1232: return "关闭" + n + "？"
        default: return nil
        }
    }
    func operationQuestion(_ device: MijiaDeviceName, value: Double) -> MijiaCopy.Question? {
        if isRing { return MijiaCopy.question(device,"",.ring(Int(value))) }
        if isTime, let period = MijiaPeriod(packed:value) { return MijiaCopy.question(device,"勿扰时段",.period(period.display)) }
        let n = device.full
        func ask(_ detail: String, _ no: String, _ yes: String) -> MijiaCopy.Question {
            .init(text:n+detail+"了吗？",no:no,yes:yes)
        }
        if movement {
            if value == 0 { return ask("停","没停","停了") }
            return value == 1 ? ask("开","没开","开了") : ask("关","没关","关了")
        }
        switch line {
        case 212: return ask("场景重置","没重置","重置了")
        case 817: return ask("快速出香","没出","出了")
        case 827: return ask("继续打印","没继续","继续了")
        case 993,1100: return ask("暂停","没暂停","暂停了")
        case 828,995,1112: return ask("停","没停","停了")
        case 1018: return ask("中效滤芯重置","没重置","重置了")
        case 1019: return ask("高效滤芯重置","没重置","重置了")
        case 1045: return ask("滤网重置","没重置","重置了")
        case 1099: return ask("开始洗","没开始","开始了")
        case 1111: return ask("开始清扫","没开始","开始了")
        case 1113: return ask("回去充电","没回","回去了")
        case 1190: return ask("驱蚊滤网重置","没重置","重置了")
        case 1191,1361: return ask("滤芯重置","没重置","重置了")
        case 1202: return ask("恢复默认","没恢复","恢复了")
        case 1232: return ask("关","没关","关了")
        default: return nil
        }
    }
    func confirmationButton(_ value: Double, hold: Bool) -> String {
        if [212,1018,1019,1045,1190,1191,1361].contains(line) { return "按住重置" }
        if line == 1202 { return "按住恢复" }
        if line == 1099 { return "按住开始" }
        if line == 1232 { return "关机" }
        if line == 627 { return value == 1 ? "打开" : "关闭" }
        if isSwitch { return (hold ? "按住" : "") + (value == 1 ? "开启" : "关闭") }
        return hold ? "按住执行" : "确定"
    }
}
