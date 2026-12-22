# M7 iPhone 首屏修复（1.0.1）

## 真机现象

主人安装 1.0.0 无签名 IPA 后打开：横屏深色背景，顶部奶油色面板内只有一条棕色按钮，所有文字不显示，无法看懂和操作。

## 根因与证据

1. **文字全部缺失：项目未内置字体，依赖了 Windows 系统字体。**
   - 修复前 `app/ui/wood.gd` 与 `app/ui/capture/capture_style.gd` 用 `SystemFont`，字体名列表为 `Segoe UI, PingFang SC, Microsoft YaHei, Microsoft YaHei UI`（前两个 Windows 字体）。
   - 修复前项目内没有任何 `.ttf/.otf/.ttc` 字体文件；旧包 1.0.0 的 `SmartHomePixel.pck`（5,875,768 B）扫描结果 `has_fonts=false`、`has_NotoSerifSC=false`，IPA 内无任何字体文件。
   - Windows 本机测试因安装了 Segoe UI/微软雅黑而正常，掩盖了该依赖；iOS 真机上 `SystemFont` 未解析出可用中文字体，Label/按钮文字无字形，导致截图只剩面板与棕色按钮。
2. **横屏且布局错位：未设置竖屏方向，移动端画布按横屏 390x360 计算。**
   - 修复前 `app/project.godot` 没有 `display/window/handheld/orientation`，Godot 默认 Landscape；旧包 `Info.plist` 的 `UISupportedInterfaceOrientations = ["UIInterfaceOrientationLandscapeLeft"]`。
   - `app/main.gd` 移动端使用 `content_scale_size=390x360` + `EXPAND`，在横屏 iPhone 13 Pro（2532x1170）上得到约 779x360 逻辑画布，面板被拉成顶部一条。
3. **操作困惑与隐藏 PC 控件。**
   - 旧首屏只有面板+棕色按钮，没有任何文字说明；连接电脑页没有返回按钮。
   - 修复前手机模式在 `Capture` 下方仍挂载了 PC 的 `ui/controls.gd`，虽被全屏背景遮住但属于不应存在的隐藏界面。
   - 在本地用旧提交 `44ff092` 复现（手机逻辑画布 + 合成触摸），按钮按下信号本身能把首屏切到连接页，未发现独立的触摸拦截缺陷；真机“点了没反应/什么都不能做”的表象来自文字全缺失、横屏布局、只有单一配对入口且连接页也没有任何可读提示。
4. **原生插件与资源完整。**
   - 修复后模拟器真应用烟测显示：`capture_bridge=true`、`capture_keychain=true`，`RoomPlanBridge`/`KeychainBridge`/`BonjourBridge` 三个单例全部加载，入口场景、连接页、能力页脚本与资源均可正常渲染。
   - 模拟器无激光雷达，`RoomPlanBridge.check_capability()` 返回 `{"supported": false, "code": 1001}`，并正确显示“此设备没有激光雷达，无法拍摄房间。”。

## 修复内容

- 打包开源中文字体 `app/assets/fonts/NotoSerifSC-Regular.otf`（3,809,524 B，SIL OFL 许可 `app/assets/fonts/OFL.txt`），新增 `app/ui/fonts.gd` 统一加载；`wood.gd` 与 `capture_style.gd` 改用随包 `FontFile`，不再依赖系统字体。
- `app/project.godot` 设置 `display/window/handheld/orientation=1`（竖屏）、版本 `1.0.1`；`app/export_presets.cfg` 版本同步为 `1.0.1`。
- `app/main.gd` 在手机（`mobile` 或 `--capture` 测试模式）使用 `content_scale_size=390x844` + `EXPAND`，不再挂载 PC `Controls`，并兼容 `restore_session`/`can_exit`。
- `app/ui/capture/capture_flow.gd`：按 `DisplayServer.get_display_safe_area()` 换算安全区边距（本次模拟器实测屏幕 1179x2556、安全区 `(0,177,1179,2277)`，逻辑边距 `top=71, bottom=46, left=12, right=12`）；首屏增加中文流程说明与 48 px 大按钮；连接页增加操作说明、输入框加高，并新增「返回」按钮。
- 新增自动检查：
  - `app/tests/ui/phone/check_ios_entry.gd`：字体为内置 `FontFile` 且含中文字形、竖屏设置、无 PC `Controls`、首屏/连接页文字尺寸与按钮触摸区域、合成触摸点击、返回、无激光雷达与无相机权限两种大白话提示。
  - `app/tests/ui/phone/ios_smoke.gd`：仅在 `SMARTHOME_UI_SMOKE=1` 时挂载，打印字体/安全区/原生插件诊断，保存首屏、连接页、能力页截图并合成触摸点击验证按钮与返回。
- workflow 出包前强制运行 `check_ios_entry.gd` 与模拟器烟测（模拟器烟测包含从同一 Godot 源码编译 arm64 模拟器引擎并替换官方 x86_64-only 模拟器切片）；打包校验新增 1.0.1 版本、竖屏方向、PCK 含内置字体、无签名检查，产物改名为 `SmartHomePixel-unsigned-1.0.1.ipa`。

## 验证记录（2026-12-22）

- 云端运行：[51066929243](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51066929243)（success，全部步骤通过）
- 公开构建仓：`flashjj-code/SmartHomePixel-release`，构建提交 `d53c8b7df569f6a48dea6dc62714c91ae711bfd1`
- 模拟器烟测报告与截图（`ios-simulator-smoke` artifact）：本机 `%USERPROFILE%\Downloads\smarthome-v1-ipa\simulator-smoke-1.0.1\`
  - `report.txt`：`os=iOS mobile=true`、window 1179x2556、visible 390x845、safe `(0,177,1179,2277)`、三个原生单例=true、`font_class=FontFile font_has_cjk=true`、`SMOKE_RESULT: PASS`
  - `01-entry.png`（首屏）、`02-setup.png`（连接电脑页，触摸连接电脑后）、`03-capability.png`（不支持提示，触摸返回并调用真实原生能力检查后）、`04-host-screenshot.png`
- 新安装包：`%USERPROFILE%\Downloads\smarthome-v1-ipa\SmartHomePixel-unsigned-1.0.1.ipa`（38,578,445 字节，SHA256 `74B8D2C422E1613F7AD6F55609CE3656F36D27F9165CB88B0BF46DE05BDFA640`）；旧包 `SmartHomePixel-unsigned.ipa` 未覆盖。
- 新包本地校验：`CFBundleIdentifier=com.example.smarthomepixel`、版本 `1.0.1`、`UISupportedInterfaceOrientations=["UIInterfaceOrientationPortrait"]`、相机与本地网络中文用途说明完整、`NSBonjourServices=["_smarthome._tcp"]`、PCK 9,278,292 B 且 `has_NotoSerifSC=true`、主二进制 thin arm64、无 `_CodeSignature`/`LC_CODE_SIGNATURE`、`unzip -t` 通过。
- 本地额外验证：`check_ios_entry.gd` 通过；既有手机采集流程测试 `run_capture_ui.gd` 通过（入口、拍摄/暂停/继续、预览、补拍、完成、无激光雷达提示）。

## 未验证与边界

- RoomPlan 真实激光雷达扫描、相机权限系统弹窗、与电脑的真实配对/TLS 上传、真机触控与刘海实机观感未在本次验证；模拟器只能验证渲染、字体、竖屏/安全区、触摸合成与能力提示，且模拟器明确不支持 RoomPlan 扫描。
- 未修改电脑端配对服务代码（由高级工程师星防龙处理）；未修改手机查看与控制主界面；未合并 master，仅更新了已批准的 `SmartHomePixel-release` 公开构建仓。
