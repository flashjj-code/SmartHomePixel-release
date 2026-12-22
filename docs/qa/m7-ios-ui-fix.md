# M7 iPhone 房间采集修复与模拟器验收（1.0.3）

## 1. 版本摘要

- 1.0.1/1.0.2 修复了 iPhone 首屏无文字、横屏错位与无法操作：内置随包中文字体、安全区边距、48 px 按钮、首屏与连接页说明/返回、移除手机端隐藏 PC 控件；原生 `RoomPlanBridge.checkCapability()` 先查相机权限（1006/1002）再查激光雷达（1001）。
- 1.0.3 按主理 2026-12-22 要求补齐：
  1. 首屏主按钮改为「扫码连接电脑」，应用内原生扫码；手动粘贴资料降为备用入口；二维码格式完全沿用电脑端现有 `LanPairing.qr_payload`，电脑端配对代码未改。
  2. 相机权限拒绝、二维码无效、二维码过期、连不上电脑、没找到电脑、短码核对失败、房间清单读取失败均有白话提示与重试/备用/返回入口；拒绝相机权限文案包含 `设置 > 隐私与安全性 > 相机`。
  3. 字体由 Noto Serif SC 换回可随包分发的无衬线中文字体 Noto Sans SC 子集（OFL）。
  4. 连接页 `LineEdit`/`TextEdit` 按 `docs/design/UI-DESIGN-TOKENS.md` 令牌设置浅色底与深色文字、2 px 描边、4 px 圆角、占位色与焦点环。
  5. 恢复竖横双向支持：`display/window/handheld/orientation=6`（Sensor），竖屏 390x844 / 横屏 844x390 逻辑画布与安全区适配；依据 `docs/SMARTHOME-V1-PLAN.md` 第 17、200、207、799 行明确的「竖屏（地图 + 分房列表）与横屏（全屏地图）随手切」要求。
  6. 模拟器验收补齐：iPhone 13 Pro 屏幕尺寸全新安装连续 3 次冷启动、核对短码空/错/有效内容、相机拒绝页、无效/过期/连不上/错误短码、模拟电脑完整流程（识别二维码 → 核对短码 → 房间清单 → 拍摄入口）、横屏走查与截图。

## 2. 实现与代码位置

- 扫码原生插件：
  - 新增 `ios/plugins/SmartHomeNative/QRScannerBridge.swift`（类 `SHQRScannerBridge`）：
    - `startScan()`：先看相机权限，`denied/restricted` 返回 `1002`；`notDetermined` 请求权限返回 `1006` 并在回调发 `qr_denied 1002` 或打开扫码；`authorized` 后用 `AVCaptureSession` + `AVCaptureMetadataOutput(.qr)` 显示原生全屏扫码页（提示「将电脑上的二维码放入框内」、取消按钮、取景框与暗底界面），扫到后发 `qr_scanned` 并关闭；无相机设备返回 `1003`。
    - `scanImage(path)`：用 CoreImage `CIDetector` 识别 QR 图片并发出同一个 `qr_scanned` 事件（仅用于模拟器没有相机取景时的验收替代，见第 5 节）。
  - `ios/plugins/SmartHomeNative/SmartHomeNative.mm` 注册 `QRScannerBridge` 单例（信号 `qr_scanned/qr_cancelled/qr_denied/qr_error`，方法 `start_scan/stop_scan/scan_image`），`build_xcframework.sh` 的 `swift_sources` 已加入新文件；无需修改 `.gdip` 的权限说明（相机用途在导出预设）。
- 配对客户端 `app/ui/capture/capture_sync.gd`：
  - 抽出通用 `_request(method, path, body, expected_status, signed)`，记录 `last_status/last_error/last_body`；空请求体用本地 `HashingContext` 计算 SHA256，避免引擎错误日志。
  - `start_pairing()`：403 记为 `expired`；网络失败记为 `unreachable`；`pair()`：403 保留服务端 `error`（如 `bad_mac`），网络失败区分重试。
  - 新增签名 `GET /homes`（`fetch_homes`）与签名 `GET /homes/<home>/map`（`fetch_rooms`，解析 map 包中 base64 `house.json` 的 `floors[].rooms[]` 为 `{room_id: 房间名}`）。这些路由与签名算法均以电脑端现有 `app/ui/pc/pc_sync.gd` 为准，未改电脑端。
- 手机流程 `app/ui/capture/capture_flow.gd`：
  - 首屏：说明 + 主按钮「扫码连接电脑」+ 备用按钮「手动粘贴配对资料」。
  - 扫码：`start_scan()` 返回码分流（0 等待取景、1006 待授权、1002 拒绝权限指引、1003 扫码不可用）；`qr_scanned` 后校验 `v==1`、`pc_id`、`port`、`cert_der_b64` 可构造 TLS、`challenge` 为 32 字节、`sid` 非空；校验通过后按 Bonjour 发现结果匹配 `port + pc_id + cert_fp` 找电脑，`configure` + `start_pairing`。
  - 错误页与重试：相机拒绝（含设置路径与「重试扫码」）、相机扫码不可用、二维码无效（重新扫码/手动粘贴/返回）、二维码已过期（403，重新扫码/手动粘贴/返回）、连不上电脑（重试连接/重新扫码/手动粘贴/返回）、没找到电脑（重试查找，提示本地网络设置路径）、短码核对失败（403，重新扫码/手动粘贴/返回）、配对后读取房间失败（重试读取/重新扫码/手动粘贴/返回）、保存失败（重试保存）。
  - 6 位短码页：大号显示 6 位短码，主按钮「短码一致」；`pair` 成功后扫码模式继续读取 `/homes` → 唯一家庭直接取房间清单、多家庭显示选择页；手动模式使用粘贴资料里的 `home_id/rooms` 并保存连接。
  - 手动页：保留电脑地址 + 配对资料输入与「核对短码」「返回」；空内容提示「请先粘贴电脑配对资料…」、格式错误提示「配对资料格式不对…」、无效二维码信息提示、房间清单无效提示、未找到电脑提示；返回后保留上次输入内容。横屏时资料框高度自动收为 64 px 并在 844x390 安全区内完整显示。
  - 保存连接：Keychain 保存 `lan_bind_token` 到 `user://capture_connection.json` 对应设备账号（原逻辑），并写入 host/device/home_id/rooms/qr 子集；进入既有房间清单/采集流程。
- 字体与主题：
  - 删除 `app/assets/fonts/NotoSerifSC-Regular.otf`；新增 `app/assets/fonts/NotoSansSC-Regular.otf`（3,390,200 B，7,297 glyphs；family `Noto Sans CJK SC` / PostScript `NotoSansCJKsc-Regular`；覆盖 GB2312、ASCII/Latin 与项目界面用字）与对应 SIL OFL 许可 `app/assets/fonts/OFL.txt`。
  - `app/ui/fonts.gd` 路径改 `res://assets/fonts/NotoSansSC-Regular.otf`；`wood.gd` 新增 `bold_font()`（`FontVariation.variation_embolden=0.6`）供 `controls.gd` 粗体使用。
  - 核对 `docs/design/UI-DESIGN-TOKENS.md`：`--font-ui` 为 Segoe UI / PingFang SC / Microsoft YaHei / 系统无衬线；随包 Noto Sans SC 是无衬线替代（iOS 无苹方/微软雅黑可随包分发）；`--c-surface #f7efe0`、`--c-ink #3a281b`、`--c-ink-sub #6b5240`、`--c-line #5a3d27`、`--c-focus #4da3ff`、`--r-control 4`。
  - `app/ui/capture/capture_style.gd` 为 `LineEdit`/`TextEdit` 设置 `normal`（SURFACE 底、LINE 2 px 描边、圆角 4、内边距 10）、`focus`（边框 `#4da3ff`）、`read_only`（SUNKEN 底），文字 INK、占位 SECONDARY、caret INK、selection ACCENT、选中字 ON_ACCENT。
- 横竖屏：
  - `app/project.godot`：`display/window/handheld/orientation=6`（Sensor），版本 `1.0.3`；`app/export_presets.cfg` 版本 `1.0.3`。
  - `app/main.gd`：移动端监听 `window.size_changed`，窗口纵向时 `content_scale_size=390x844`、横向时 `844x390`，`CONTENT_SCALE_ASPECT_EXPAND`。
  - `capture_flow.gd`：`resized` 重算安全区边距与输入框高度；`_safe_insets()` 仍按 `DisplayServer.get_display_safe_area()` 与屏幕/视口换算逻辑边距。
- 自动检查：
  - `app/tests/ui/phone/check_ios_entry.gd`：Sensor 方向、无衬线字体与中文字形、无 PC Controls、输入框令牌颜色、首屏扫码/手动按钮、手动页空/错误短码提示、相机拒绝指引、不支持/无相机权限提示、触摸区尺寸与返回。
  - `app/tests/ui/phone/ios_smoke.gd`：在真导出包内以 `SMARTHOME_UI_SMOKE` 启动；`launch` 做首屏检查与截图；`walkthrough` 在 iPhone 13 Pro 上按顺序执行横竖屏旋转、相机拒绝、手动空/错/有效、无效/过期/连不上/错误短码、模拟电脑完整扫码流程、手动有效流程，并对每屏检查控件在安全区内、文本/占位/按钮像素、截图非空与最小尺寸；`unsupported` 验证真实原生插件 1001 提示。新增钥匙串探测（结果为 2002 时记录 `keychain_substituted=true` 并仅在烟测内改用内存夹具，见第 5 节）。

## 3. 模拟器验收逐项对照（iPhone 13 Pro，2026-12-22）

运行：[51136746307](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51136746307)（success；13 个步骤全部通过，含原生插件编译、导出、手机检查、arm64 模拟器引擎、iPhone 13 Pro 模拟器烟测、打包校验）。设备为 `M7-iPhone13Pro`（iPhone 13 Pro 设备类型，全新安装），实测 `window=(1170, 2532)`、`screen=(1170, 2532)`、安全区 `[P:(0,141), S:(1170,2289)]`，即逻辑屏 390x844pt@3x、安全区 top=47pt、bottom=34pt；逻辑边距 `top=59, bottom=46, left=12, right=12`。全部截图 1170x2532（横屏两张 2532x1170）。

1. **全新安装后连续冷启动 3 次**：
   - 同一安装包卸载重装后依次启动，PID `40201`、`41453`、`42349`；每份报告 `SMOKE_RESULT: PASS`、`cold_launch_ok=true`、`font_has_cjk=true`、`font_is_sans=true`，无 `SCRIPT ERROR`/崩溃；`sim-app-13pro-launch-1/2/3.log`、`report-13pro-launch-1/2/3.txt`、`13pro-launch-1/2/3.png`、`host-13pro-launch-1/2/3.png`。
   - 首屏主按钮「扫码连接电脑」、备用「手动粘贴配对资料」，面板顶部位于安全区内。
2. **核对短码：空内容、错误内容、有效内容**：
   - 空内容：点「核对短码」→ 错误提示「请先粘贴电脑配对资料，再点「核对短码」。」，截图 `13pro-05-setup-empty.png`。
   - 错误内容：输入「这不是有效的配对资料」→ 点「核对短码」→ 「配对资料格式不对，请确认粘贴的是电脑端完整的配对资料。」，截图 `13pro-06-setup-wrong.png`。
   - 有效内容：连接页粘贴来自模拟电脑 B 的完整配对资料并填写地址 `127.0.0.1` → 点「核对短码」→ 6 位短码页（截图 `13pro-14-manual-code.png`）→ 点「短码一致」→ 模拟电脑 B 配对通过，显示房间清单「书房」（截图 `13pro-15-manual-room-list.png`）；手机显示短码 `029023` 与模拟电脑 B 日志 `配对短码 029023` 一致。
3. **拒绝相机权限后的页面**：
   - `xcrun simctl privacy revoke camera com.example.smarthomepixel` 后点击首屏「扫码连接电脑」，真实原生 `startScan()` 返回 1002；页面标题「需要相机权限」，正文明确「请打开 iPhone 的『设置 > 隐私与安全性 > 相机』，找到 SmartHomePixel 并打开相机权限，然后返回这里点『重试扫码』」，按钮「重试扫码」「手动粘贴配对资料」「返回」；再点「重试扫码」仍停留该指引页。截图 `13pro-04-camera-denied.png`，报告 `ok_camera_denied=true`。
4. **模拟电脑端完整流程（识别二维码 → 核对短码 → 房间清单 → 拍摄入口）**：
   - 搭建：CI 用 Python `cryptography` 生成临时自签 EC P-256 证书（CN/ SAN `127.0.0.1`、`localhost`，仅本次运行，不进入仓库），用仓库既有 `app/tools/run_minimal_sync_server.gd` 启动 3 个最小同步服务（A/B/C，不同端口与 `pc_id`，`--show-pair-code` 打印短码），`house.json` 分别含客厅/书房/卧室；Python `qrcode` 把 ready JSON 生成为 `qrA.png` 等测试图并复制到模拟器应用 `Documents/ui-fixture/`。
   - 扫码识别：`QRScannerBridge.scanImage(qrA.png)` 由 CoreImage 解码出二维码字符串，通过原生 `qr_scanned` 事件进入生产 `_on_qr_scanned` → `_handle_scanned_payload` → 字段校验 → Bonjour 匹配逻辑（本测试注入匹配 peer `127.0.0.1`，见第 5 节）→ `configure` → `/pair/start` → 6 位短码页；手机显示 `369178`，模拟电脑 A 日志打印 `配对短码 369178` 一致（报告 `short_code=369178`、`serverA.log`）。
   - 点「短码一致」→ 真实 TLS `/pair/verify` 通过 → 签名 `GET /homes` 得 `{"home-a": ...}` → 签名 `GET /homes/home-a/map` 取回 `house.json` 解析出「客厅」→ 房间清单页（`13pro-12-room-list.png`，显示「已拍好 0 / 1 间」「客厅」「未拍」「拍摄」）→ 点「拍摄」进入采集页（`13pro-13-scanning.png`，标题「客厅」、状态「房间轮廓已闭合，可以点击「完成」」、「完成」「暂停」按钮），再点「暂停」回到房间清单。
   - 错误短码：用同一模拟电脑 C 的有效会话、篡改 challenge 的二维码，手机短码页显示 `920652`（模拟电脑 C 实际短码 `086179`），点「短码一致」→ 电脑返回 403 `bad_mac` → 页面「短码核对失败」+「重新扫码/手动粘贴配对资料/返回」，截图 `13pro-10-short-code-failed.png`。
   - 无效/过期/连不上：分别用无效内容 QR、过期/已失效 `sid` QR（模拟电脑 A 返回 403）、指向关闭端口 48299 的 QR，进入对应提示页并可返回，截图 `13pro-07-qr-invalid.png`、`13pro-08-qr-expired.png`、`13pro-09-cannot-connect.png`；连接失败页点「重试连接」仍停留错误页。
5. **横竖屏核对**：
   - 竖屏（1170x2532）首屏与连接页、横屏（2532x1170，逻辑 844x390）首屏与连接页均截图：`13pro-01-entry.png`、`13pro-03-landscape-setup.png`（竖屏连接页见 05/06 同布局）、`13pro-02-landscape-entry.png`、`13pro-03-landscape-setup.png`；报告 `orientation=landscape ok=true`、`orientation=portrait ok=true`、`safe_ok_landscape_entry=true`、`safe_ok_landscape_setup=true`。
   - `Info.plist` 的 `UISupportedInterfaceOrientations` 含 `Portrait`、`PortraitUpsideDown`、`LandscapeLeft`、`LandscapeRight`，与 Sensor 设置一致；横屏下连接页全部控件与「核对短码」「返回」均在安全区内可见且无需滚动。
6. **不支持设备路径（保留 1.0.2 能力）**：
   - `simctl privacy grant camera` 后真实原生 `RoomPlanBridge.check_capability()` 返回 `1001`（相机已授权但模拟器 `RoomCaptureSession.isSupported=false`），页面「此设备没有激光雷达，无法拍摄房间。」并保留扫码/手动入口，截图 `13pro-16-unsupported.png`，报告 `ok_unsupported_message=true`。

## 4. 替代部分说明（哪些不是真实设备路径）

- **相机实时取景扫码**：模拟器没有可用相机取景。验收用同一原生 `QRScannerBridge.scanImage` 从 QR 图片解码，并走同一个原生 `qr_scanned` 事件与同一个生产处理/校验/配对/短码/房间读取流程；相机权限拒绝页则由真实 `startScan()` 权限检查路径触发（1002）。真实 AVCaptureSession 实时相机预览、对焦与扫码动效未在本次模拟器验证。
- **Bonjour 局域网发现**：模拟器测试把匹配 `port/pc_id/cert_fp` 的 peer（`host=127.0.0.1`）注入 `capture._peers` 代替真实 Bonjour 广播/解析；生产 `_discovered_host` 的匹配逻辑仍被真实执行。真实 iPhone 与实体电脑的 Bonjour 发现、本地网络权限弹窗/拒绝未验证。
- **模拟电脑端**：使用仓库既有最小同步服务 `app/tools/run_minimal_sync_server.gd` + 运行时临时自签证书 + 临时 `house.json` 充当电脑端；真实 TLS、`/pair/start`、`/pair/verify`、签名 `/homes`、`/homes/<home>/map` 与 6 位短码协议全部为真实代码；电脑端 GUI 配对页与真实电脑上的证书/家庭数据未参与本次自动验收，电脑端代码未改。
- **RoomPlan/LiDAR 采集**：模拟器无激光雷达，房间清单点「拍摄」后的扫描页由烟测 `FixtureBridge` 发出合成 `scan_stage_changed` 事件驱动；真实 `RoomPlanBridge` 已加载并验证了 1001 不支持路径与 1002 相机拒绝路径，真实 RoomPlan 扫描、几何生成与视频导出未验证。
- **钥匙串**：本次无签名模拟器包探测 `KeychainBridge.set_secret` 返回 `2002`（`read_ok=false`），无法写入系统钥匙串；烟测在检测到探测失败后，仅在 smoke 进程内用内存 `FixtureKeychain` 替代 `capture._keychain` 完成配对 token 保存/读取，报告 `keychain_probe=2002 read_ok=false`、`keychain_substituted=true`。生产代码仍使用原生钥匙串；真机签名安装后的钥匙串读写/重启恢复未验证。
- **界面替代**：`FixtureBridge` 仅替代 LiDAR 能力与扫描事件；`capture_flow` 的界面渲染、状态机、配对请求、房间清单解析、保存与所有提示页均为真实生产代码。

## 5. 产物与校验

- 云端运行：[51136746307](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51136746307)（success）。
- 公开构建仓 `flashjj-code/SmartHomePixel-release` 构建提交：`b940962386048de2f19a06ad9a20dfb35b323614`；私有修复分支 `feat/m7-ios-ui-fix`。
- 验收 artifact：`ios-simulator-smoke-1.0.3`（本机 `%USERPROFILE%\Downloads\smarthome-v1-ipa\simulator-smoke-1.0.3\`）：报告 `report-13pro-launch-1/2/3.txt`、`report-13pro-walkthrough.txt`、`report-13pro-unsupported.txt`（均 `SMOKE_RESULT: PASS`）；截图 `13pro-01-entry.png`、`13pro-02-landscape-entry.png`、`13pro-03-landscape-setup.png`、`13pro-04-camera-denied.png`、`13pro-05-setup-empty.png`、`13pro-06-setup-wrong.png`、`13pro-07-qr-invalid.png`、`13pro-08-qr-expired.png`、`13pro-09-cannot-connect.png`、`13pro-10-short-code-failed.png`、`13pro-11-short-code.png`、`13pro-12-room-list.png`、`13pro-13-scanning.png`、`13pro-14-manual-code.png`、`13pro-15-manual-room-list.png`、`13pro-16-unsupported.png`、`13pro-launch-1/2/3.png`、`host-*.png`；日志 `sim-app-*.log`、`serverA/B/C.log`。
- 安装包：`%USERPROFILE%\Downloads\smarthome-v1-ipa\SmartHomePixel-unsigned-1.0.3.ipa`（38,245,627 字节，SHA256 `1C731B02D7000505E25D267BC2DD79AB4A0AB676EF19F6F619B586480642D045`）；未覆盖旧包 `SmartHomePixel-unsigned.ipa`（1.0.0，35,179,608 B）、`SmartHomePixel-unsigned-1.0.1.ipa`（38,578,445 B）、`SmartHomePixel-unsigned-1.0.2.ipa`（38,584,038 B）。
- 1.0.3 IPA 本地复验：
  - `Info.plist`：`CFBundleIdentifier=com.example.smarthomepixel`、`CFBundleShortVersionString=1.0.3`、`CFBundleVersion=1.0.3`、`MinimumOSVersion=15.0`；相机/本地网络中文用途；`NSBonjourServices=["_smarthome._tcp"]`；方向含 Portrait/PortraitUpsideDown/LandscapeLeft/LandscapeRight。
  - `SmartHomePixel.pck`（8,923,504 B，188 项，2 场景 `.scn`、83 `.gdc`、85 `.remap`）含 `main.scn`、`pc.scn`、`ui/capture/capture_flow.gdc`、`ui/fonts.gdc`、`tests/ui/phone/ios_smoke.gdc` 及字体 `NotoSansSC-Regular.otf-*.fontdata`；`has_NotoSansSC=true`、`has_NotoSerifSC=false`。
  - 可执行文件 thin arm64（78,793,664 B），无 `_CodeSignature`/`LC_CODE_SIGNATURE`，包含 `init_smart_home_native`、`deinit_smart_home_native`、`SHBonjourBridge`、`SHKeychainBridge`、`SHRoomPlanBridge`、`SHQRScannerBridge` 符号；`unzip -t` 无坏块。
  - 本地 `check_ios_entry.gd` 通过；`run_capture_ui.gd` 既有流程（入口、拍摄/暂停/继续、预览、补拍、完成、不支持提示）通过；本地曾用夹具模拟电脑 TLS 验证 `CaptureSync` 配对、`fetch_homes`、`fetch_rooms` 与 `capture_flow` 扫码到房间清单/拍摄入口逻辑。

## 6. 未验证与边界

- 未验证：真实 RoomPlan 激光雷达扫描/几何/视频管道；真机相机权限系统弹窗与真实 AVCaptureSession 扫码取景；真机 Bonjour 发现、真实本地网络权限拒绝与实体电脑 GUI 配对/TLS 联调；真机签名侧载后的 Keychain 读写与重启后自动恢复；移动 GPU 性能、触控手感、真机横竖屏旋转动画。
- 边界：只推已批准的 `flashjj-code/SmartHomePixel-release`，推送前敏感扫描 0 命中；未合并 master；新版本号 1.0.3，不覆盖旧包；电脑端配对代码与手机查看/控制主界面未在范围内。
- 构建 runner 说明：原 workflow 使用 `macos-15`，本次多次运行在队列等待 15 分钟被 GitHub 取消（macOS runner 容量不足），切换为同一 GitHub 云 macOS 的 `macos-26` 后运行成功；Xcode 仍按要求选择 `/Applications/Xcode_26.*.app`（26.6），Godot 源码与导出资源版本不变。模拟器引擎仍从 Godot 4.8-stable 源码编译 arm64 切片（官方 4.8 模板模拟器切片仅 x86_64）。
- 1.0.2 历史记录：运行 [51096132087](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51096132087)（success，iPhone 16 类设备 1179x2556，3 次冷启动 + 走查 pass）；1.0.0 首次全绿运行 [50991448292](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/50991448292)。
