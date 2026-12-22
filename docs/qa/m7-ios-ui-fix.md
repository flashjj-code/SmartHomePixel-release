# M7 iPhone 首屏修复与模拟器验收（1.0.2）

## 真机现象（1.0.0）

主人安装 1.0.0 无签名 IPA 后打开：横屏深色背景，顶部奶油色面板内只有一条棕色按钮，所有文字不显示，无法看懂和操作。

## 根因与证据

1. **文字全部缺失：项目未内置字体，依赖了 Windows 系统字体。**
   - 修复前 `app/ui/wood.gd` 与 `app/ui/capture/capture_style.gd` 用 `SystemFont`，字体名列表为 `Segoe UI, PingFang SC, Microsoft YaHei, Microsoft YaHei UI`（含 Windows 字体）。
   - 修复前项目没有任何 `.ttf/.otf/.ttc` 文件；旧包 1.0.0 的 `SmartHomePixel.pck`（5,875,768 B）扫描 `has_fonts=false`、`has_NotoSerifSC=false`，IPA 内无字体文件。
   - Windows 本机因安装 Segoe UI/微软雅黑而显示正常，掩盖了依赖；iOS 真机上 `SystemFont` 未得到可用中文字形，截图只剩面板与棕色按钮。
2. **横屏且布局错位：未设置竖屏方向，移动端画布按横屏 390x360 计算。**
   - 修复前 `app/project.godot` 无 `display/window/handheld/orientation`，Godot 默认 Landscape；旧包 `Info.plist` 的 `UISupportedInterfaceOrientations = ["UIInterfaceOrientationLandscapeLeft"]`。
   - `app/main.gd` 移动端使用 `content_scale_size=390x360` + `EXPAND`，在横屏 iPhone 13 Pro（2532x1170）上得到约 779x360 逻辑画布，面板被拉成顶部一条。
3. **操作困惑与隐藏 PC 控件。**
   - 旧首屏只有面板+棕色按钮，无任何说明文字；连接电脑页没有返回按钮。
   - 旧手机模式在 `Capture` 下层仍挂载 PC 的 `ui/controls.gd`（被全屏背景遮住）。
   - 本地用旧提交 `44ff092` 在手机逻辑画布下合成触摸复现，按钮信号本身能从首屏切到连接页，未发现独立的 hit-test 拦截；真机“无法操作”来自文字全失、横屏错位、只有单一配对入口且连接页无提示/返回。
4. **原生插件与资源完整。**
   - 1.0.2 模拟器烟测显示 `capture_bridge=true`、`capture_keychain=true`，`RoomPlanBridge`/`KeychainBridge`/`BonjourBridge` 三个单例全部加载，入口、连接页、能力页均正常渲染。

## 修复内容

- 打包开源中文字体 `app/assets/fonts/NotoSerifSC-Regular.otf`（3,809,524 B，SIL OFL 许可 `app/assets/fonts/OFL.txt`），新增 `app/ui/fonts.gd` 统一加载；`wood.gd` 与 `capture_style.gd` 改用随包 `FontFile`，不再依赖系统字体。
- `app/project.godot` 设置 `display/window/handheld/orientation=1`（竖屏），版本在 1.0.2 包中为 `1.0.2`；`app/export_presets.cfg` 同步版本。
- `app/main.gd` 在手机（`mobile` 或 `--capture` 测试模式）使用 `content_scale_size=390x844` + `EXPAND`，不再挂载 PC `Controls`，并兼容 `restore_session`/`can_exit`。
- `app/ui/capture/capture_flow.gd`：按 `DisplayServer.get_display_safe_area()` 换算安全区边距（模拟器实测屏幕 1179x2556、安全区 `(0,177,1179,2277)`，逻辑边距 `top=71, bottom=46, left=12, right=12`）；首屏增加中文流程说明与 48 px 大按钮；连接页增加操作说明、输入框加高，并新增「返回」按钮。
- `ios/plugins/SmartHomeNative/RoomPlanBridge.swift`：`check_capability()` 先检查相机权限（拒绝 1002 / 待授权 1006），再检查 `RoomCaptureSession.isSupported`（不支持 1001），使模拟器可通过系统相机权限状态走通拒绝权限与不支持两种真实原生路径。
- 自动检查：
  - `app/tests/ui/phone/check_ios_entry.gd`：内置字体/中文字形、竖屏设置、无 PC Controls、文字与按钮尺寸、合成触摸点击、返回、无激光雷达与无相机权限提示。
  - `app/tests/ui/phone/ios_smoke.gd`：仅在 `SMARTHOME_UI_SMOKE` 非空时挂载；支持 `launch`（冷启动首屏）、`walkthrough`（逐屏走查）、`unsupported`（相机已授权但无激光雷达）三种模式；报告字体、安全区、原生单例、控件矩形、文本像素统计与截图，并对可点击项发合成触摸。
- workflow：出包前强制运行首屏检查与模拟器烟测；模拟器从同一 Godot 4.8-stable 源码编译 arm64 模拟器引擎（官方 4.8 模板模拟器切片只有 x86_64，见 godotengine/godot#118161 / #126450），替换导出工程的模拟器 `libgodot.a` 后构建同一套导出资源；对全新安装执行 3 次冷启动、完整走查与不支持路径，全部通过后才打包 1.0.2 IPA。

## 补充验收门槛逐项对照

1. **同一提交/同一套资源，全新安装后连续 3 次冷启动不白屏不闪退**
   - workflow 先 `simctl uninstall` 再 `simctl install`，同一安装包、同一份导出 `SmartHomePixel.pck`；`launch-1/2/3` 每次先终止应用再冷启动，进程 PID 分别为 20575、21349、22175，三次均产生报告并保持存活（脚本写入报告后等待 2 秒确认进程仍存活）。
   - 三次 `report-launch-1/2/3.txt` 均 `SMOKE_RESULT: PASS`：`cold_launch_ok=true`、`font_has_cjk=true`、`safe_ok_entry=true`，文本像素数一致（标题 711、说明 3509、按钮 531），日志无 SCRIPT ERROR/Crash。
2. **首屏文字完整，不被刘海和底部横条遮挡**
   - 模拟器为 1179x2556（iPhone 16 系列，Dynamic Island 安全区顶部 177 px、底部 102 px）；逻辑安全区 `top=58.5, bottom=33.7`，实际边距 `top=71, bottom=46`；`safe_ok_entry=true` 断言所有 Label/Button/Panel 均在安全区内。
   - 截图：`01-entry.png`、`launch-1.png`、`host-launch-1.png`（含 Dynamic Island 与状态栏的模拟器整屏），面板明显位于刘海下方、底部留白充足。
3. **逐个点击首屏所有按钮并走查各页面（每步截图）**
   - 首屏全部按钮：仅「连接电脑」一个按钮；合成触摸点击后进入连接页（`02-setup.png`）。
   - 连接页按钮：「核对短码」空输入点击后出现“配对资料或房间清单有误。”（`02b-setup-invalid.png`）；「返回」点击回到首屏（`03-entry-return.png`）。
   - 拒绝相机权限：`simctl privacy revoke camera` 后调用真实原生 `enter()` 路径，`check_capability()` 返回 `1002`，页面显示“请在系统设置中允许相机访问。”（`04-permission-denied.png`）。
   - 拍房间入口：模拟器无激光雷达，使用同一 `capture_flow.enter()` 代码路径与夹具桥接展示房间清单（`05-room-list.png`），点击「拍摄」进入采集页并显示“房间轮廓已闭合，可以点击「完成」”及「完成」「暂停」按钮（`06-scanning.png`）。
   - 设备不支持扫描：`simctl privacy grant camera` 后调用真实原生路径，相机已授权但 `RoomCaptureSession.isSupported=false`，`check_capability()` 返回 `1001`，页面显示“此设备没有激光雷达，无法拍摄房间。”（`07-unsupported.png`）。
4. **最终安装包内资源齐全，并说明真机包与模拟器包差异**
   - 1.0.2 IPA 的 PCK（9,285,876 B，188 个文件项）核对：2 个场景 `.scn`（`main.scn`、`pc.scn` 及 `main.tscn.remap`、`pc.tscn.remap`）；83 个 `.gdc` / 85 个 `.remap`，包含 `main.gd`、`ui/capture/capture_flow.gd`、`ui/capture/capture_style.gd`、`ui/fonts.gd`、`ui/wood.gd`、`core/state/capture_session_state.gd`、`core/sync/lan_sync_server.gd`、`tests/ui/phone/ios_smoke.gd`；字体 `.godot/imported/NotoSerifSC-Regular.otf-*.fontdata`（约 3.3 MB）与 `assets/fonts/NotoSerifSC-Regular.otf.import`；`icon.png`、`living-room-day.png` 纹理；`Info.plist` 与 `PrivacyInfo.xcprivacy` 等（IPA 共 16 项）。
   - 主二进制 78,721,816 B、thin arm64 Mach-O，无 `_CodeSignature`、无 `LC_CODE_SIGNATURE`；包含 `init_smart_home_native`、`deinit_smart_home_native`、`SHBonjourBridge`、`SHKeychainBridge`、`SHRoomPlanBridge` 符号（原生插件静态链接进可执行文件，无 PlugIns 目录）；Info.plist 含相机/本地网络中文用途、`NSBonjourServices=["_smarthome._tcp"]`、仅竖屏、版本 `1.0.2`。
   - **真机包与模拟器包差异**：真机 IPA 用同一导出工程的 `-sdk iphoneos` arm64 构建并打成无签名 `.ipa`；模拟器包用同一导出工程/同一 `SmartHomePixel.pck`/同一 `Info.plist`/同一 `SmartHomeNative` 插件资源，以 `-sdk iphonesimulator` arm64 构建；唯一引擎差异是模拟器把官方模板仅 x86_64 的模拟器 `libgodot.a` 替换为用同一 Godot 4.8-stable 源码编译的 arm64 模拟器 `libgodot.a`，并链接插件模拟器切片。模拟器包未签名为通过 `simctl install` 安装的 .app。
5. **模拟器无法验证的项目**
   - RoomPlan 真实激光雷达扫描与房间几何生成/多房合并、真实相机权限系统弹窗的点击、ARKit/相机帧录制与 MP4 保存；
   - 与实体电脑的局域网 Bonjour 发现、TLS 配对与上传（本次房间清单/采集页用夹具桥接验证 UI 与点击路径）；
   - 真机安装与签名（无签名 IPA 侧载）、真机触控手感与性能、真实移动 GPU/OpenGL ES 渲染差异。

## 验证记录（2026-12-22）

- 云端运行：[51096132087](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51096132087)（success；含手机首屏检查、arm64 模拟器引擎构建、模拟器烟测、打包校验全部通过）
- 公开构建仓构建提交：`flashjj-code/SmartHomePixel-release` `330a20f7c38ef9fe2fee22c614cd0f3a9dd39002`
- 模拟器烟测证据（artifact `ios-simulator-smoke-1.0.2`，本机 `%USERPROFILE%\Downloads\smarthome-v1-ipa\simulator-smoke-1.0.2\`）：`report-launch-1/2/3.txt`、`report-walkthrough.txt`、`report-unsupported.txt`（均 `SMOKE_RESULT: PASS`）；截图 `01-entry.png`、`02-setup.png`、`02b-setup-invalid.png`、`03-entry-return.png`、`04-permission-denied.png`、`05-room-list.png`、`06-scanning.png`、`07-unsupported.png`、`launch-1/2/3.png`、`host-launch-1/2/3.png`、`host-walkthrough.png`、`host-unsupported.png`；日志 `sim-app-*.log`。
- 新安装包：`%USERPROFILE%\Downloads\smarthome-v1-ipa\SmartHomePixel-unsigned-1.0.2.ipa`（38,584,038 字节，SHA256 `031B5679114FD17B3BF0A499BE5961E70E1283259192019E1EB057E0AEA08C32`）；旧包 `SmartHomePixel-unsigned.ipa`（1.0.0，35,179,608 B）与 `SmartHomePixel-unsigned-1.0.1.ipa`（38,578,445 B）均未覆盖。
- 本地额外验证：`check_ios_entry.gd` 通过；既有手机采集流程测试 `run_capture_ui.gd` 通过（入口、拍摄/暂停/继续、预览、补拍、完成、无激光雷达提示）。

## 未验证与边界

- 上述模拟器无法验证项目；模拟器明确不能做 RoomPlan 扫描，烟测已用真实原生插件验证不支持提示（code 1001）与相机拒绝提示（code 1002）。
- 未修改电脑端配对服务代码（高级工程师星防龙处理）；未修改手机查看与控制主界面；未合并 master，仅更新已批准的 `SmartHomePixel-release` 公开构建仓。
