enum MijiaCopy {
    static let guide = "使用说明"
    static let guideSections = [
        ("首次核对","第一次控制一台设备前，先确认是不是它。选好房间，点「是这台」；对不上就点「不是」。"),
        ("核对错了","等操作结束，点控制卡最上面的设备名，再点「不是」，就停止控制，设备保持原样。显示「结果未知」时，先回答再撤销。"),
        ("重名","同一房间里分不开的设备，先到米家改名。"),
        ("结果未知","列表里显示「结果未知」时，点这台设备，按实际情况回答。"),
        ("热水器","这里只能看温度和关闭。开启、调温请用米家。"),
        ("插座","有些插座只能看。带 USB 的插座，有的插孔也只能看。开关 USB 前会再问一次。"),
        ("网关路由","网关和路由器本身只能看，要操作请用米家。")
    ]
    static let loginTitle = "登录米家"
    static let scan = "相册扫码"
    static let skip = "先拍房间"
    static let capture = "拍房间"
    static let back = "返回"
    static let savePhoto = "保存到相册"
    static let confirmSave = "保存到相册？"
    static let save = "保存"
    static let cancel = "取消"
    static let openMijia = "打开米家"
    static let scanHelp = "打开米家扫一扫\n从相册选登录码"
    static let renewCode = "重新取码"
    static let waiting = "等待确认"
    static let cleanupPhoto = "删掉相册里的登录码"
    static let allowPhoto = "请允许添加照片"
    static let settings = "去设置"
    static let codeFailed = "取码失败"
    static let emptyHome = "没有房子"
    static let emptyRoom = "没有设备"
    static let unassigned = "未分配"
    static let refresh = "刷新设备"
    static let networkUnavailable = "网络未连接"
    static let refreshing = "正在刷新"
    static let refreshed = "已刷新"
    static let loading = "加载中"
    static let logout = "退出登录"
    static let confirmLogout = "退出登录？"
    static let exit = "退出"
    static let logoutFailed = "退出未完成"
    static let logoutHint = "本机信息未清除"
    static let diagnostics = "诊断"
    static let retry = "重试"
    static let expired = "登录过期"
    static let login = "登录"
    static let switchHouse = "切换房子"
    static let close = "关闭"
    static let more = "更多"
    static let offline = "离线"
    static let executing = "执行中"
    static let unknown = "结果未知"
    static let device = "设备"
    static let unconfirmed = "未核对"
    static let whichRoom = "在哪个房间？"
    static let noDevice = "不是"
    static let thisDevice = "是这台"
    static let duplicateName = "重名，请到米家改名"
    static let saveFailed = "保存失败"
    static func check(_ name: String) -> String { "是「\(name)」吗？" }

    struct Question: Equatable {
        let text: String
        let no: String
        let yes: String
    }
    enum Change {
        case option(String), percent(Int), temperature(String), period(String), ring(Int)
    }
    private static func quoted(_ value: String) -> String {
        value.hasPrefix("「") && value.hasSuffix("」") ? value : "「\(value)」"
    }
    private static func optionName(_ value: String) -> String {
        quoted(["低", "中", "高"].contains(value) ? value + "档" : value)
    }
    static func confirmOption(_ feature: String, value: String) -> String {
        "\(feature)改成\(optionName(value))？"
    }
    static func confirmFeature(_ device: MijiaDeviceName, _ feature: String, enabled: Bool) -> String {
        let label = device.duplicate && feature.count >= 6 ? quoted(feature) : feature
        return (enabled ? "开启" : "关闭") + device.qualifier + label + "？"
    }
    static func confirmOption(_ device: MijiaDeviceName, _ feature: String, value: String) -> String {
        confirmOption(device.qualifier + (device.duplicate && feature.count >= 6 ? quoted(feature) : feature), value: value)
    }
    static func confirmPeriod(_ device: MijiaDeviceName, from: String, to: String) -> String {
        (device.duplicate ? device.full + " " : "") + from + " 到 " + to + " 勿扰？"
    }
    static func speakerPrompt(_ device: MijiaDeviceName, execute: Bool) -> String {
        "让" + (device.duplicate ? device.full : "音箱") + (execute ? "执行？" : "念出来？")
    }
    static func commandQuestion(_ device: MijiaDeviceName) -> Question {
        Question(text: (device.duplicate ? device.full : "音箱") + "执行指令了吗？", no: "没执行", yes: "执行了")
    }
    static func question(_ device: MijiaDeviceName, _ feature: String, _ change: Change) -> Question {
        question(device.full, feature, change)
    }
    static func question(_ device: String, _ feature: String, _ change: Change) -> Question {
        let name = device + (feature.count >= 6 ? quoted(feature) : feature)
        let value: String
        switch change {
        case .option(let option):
            value = optionName(option)
        case .percent(let percent): value = " \(percent)% "
        case .period(let period): value = " \(period) "
        case .temperature(let number):
            return Question(text: "\(device)调到 \(number)°C 了吗？", no: "没调到", yes: "调到了")
        case .ring(let number):
            return Question(text: "\(device)闹钟铃声换成 \(number) 号了吗？", no: "没换", yes: "换了")
        }
        return Question(text: "\(name)改成\(value)了吗？", no: "没改", yes: "改了")
    }
}

// Provisional M82 P 2.3 presentation only. A reported None (3) has no selection.
enum MijiaPurifierMode: Int, CaseIterable {
    case auto = 0, sleep = 1, strong = 2
    var title: String {
        switch self {
        case .auto: return "自动"
        case .sleep: return "睡眠"
        case .strong: return "强劲"
        }
    }
}
