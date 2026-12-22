# M7 iPhone 房间采集修复与模拟器验收（1.0.3，电脑端基线 6f27aa4）

## 1. 版本摘要

- 1.0.1/1.0.2 修复了 iPhone 首屏无文字、横屏错位与无法操作：内置随包中文字体、安全区边距、48 px 按钮、首屏与连接页说明/返回、移除手机端隐藏 PC 控件；原生 `RoomPlanBridge.checkCapability()` 先查相机权限（1006/1002）再查激光雷达（1001）。
- 1.0.3 按主理要求补齐：
  1. 首屏主按钮「扫码连接电脑」，应用内原生扫码；手动粘贴资料为备用入口；二维码内容严格对齐本地 master `6f27aa4` 的电脑端真实配对服务：包装载荷 `{"home_id":..., "rooms":{...}, "qr":{v,pc_id,port,cert_der_b64,challenge,sid}, "host":...}`。
  2. 相机权限拒绝、二维码无效、二维码过期、连不上电脑、没找到电脑、短码核对失败、房间清单读取失败都有白话提示与重试/备用/返回入口；拒绝相机权限文案包含 `设置 > 隐私与安全性 > 相机`。
  3. 字体由 Noto Serif SC 换回可随包分发的无衬线中文字体 Noto Sans SC 子集（OFL）。
  4. 连接页 `LineEdit`/`TextEdit` 按 `docs/design/UI-DESIGN-TOKENS.md` 令牌设置浅色底与深色文字、2 px 描边、4 px 圆角、占位色与焦点环。
  5. 恢复竖横双向支持：`display/window/handheld/orientation=6`（Sensor），竖屏 390x844 / 横屏 844x390 逻辑画布与安全区适配；依据 `docs/SMARTHOME-V1-PLAN.md` 第 17、200、207、799 行明确的「竖屏（地图 + 分房列表）与横屏（全屏地图）随手切」要求。
  6. 验收补齐：iPhone 13 Pro 屏幕尺寸全新安装连续 3 次冷启动、核对短码空/错/有效内容、相机拒绝页、无效/过期/连不上/错误短码、模拟电脑完整流程、横屏走查与截图。
- 2026-12-22 主理补充：电脑端配对修复已合并到本地 master `6f27aa4`，本轮已将该基线并入修复分支（merge commit `7a74cbd`，master 本身未动），手机端二维码解析/host/房间清单/签名接口均按 `6f27aa4` 对齐；并在隔离 Windows 环境用**这一版真实电脑端配对服务代码**完成实际二维码解码、6 位短码核对、配对、保存令牌与读取房间清单的端到端验收，最终版已重新跑完全部模拟器测试。

## 2. 实现与代码位置

- 电脑端基线：
  - `feat/m7-ios-ui-fix` 以 merge commit `7a74cbd` 并入 `6f27aa4`；`app/ui/pc/*`、`app/core/sync/*`、`app/tools/pc_*` 与 `6f27aa4` 一致（仅 `app/tools/pc_bonjour.py` 同时保留本分支的 `_smarthome._tcp` 服务名严格校验；`pc_requirements`、`pc_prepare`、`pc_runtime`、`pc_platform`、`pc_sync`、`pc_use_mode`、`mijia_connection`、`cloud_miot_transport` 等全部来自 `6f27aa4`）。
  - `pc_use_mode.pair_phone()` 生成的真实二维码内容为包装载荷：`pc_sync.begin(ws.home.home_id, {room_id: 房间名})` → `{"home_id":..., "rooms":{...}, "qr": LanPairing.qr_payload(...), "host": ...}`，由 `pc_platform.py` 的 `cmd:"qr"` 生成 PNG。
- 手机扫码流程 `app/ui/capture/capture_flow.gd`：
  - 解析二维码文本：若为包装载荷则取内层 `qr` 为协议载荷、取 `home_id/rooms/host`；同时兼容未包装的旧协议载荷。
  - 校验 `v==1`、`pc_id`、`port`、`cert_der_b64` 可构造 TLS、`challenge` 32 字节、`sid` 非空；包装载荷的 `home_id/rooms` 通过 `CaptureSessionState.open` 校验。
  - 电脑地址：优先 Bonjour 发现结果按 `port + pc_id + cert_fp` 匹配；等待 3 秒仍未找到时回退到二维码里的 `host` 字段（`6f27aa4` 配对二维码携带，测试模式为 `localhost`，正常模式为 `<pc_id>.local`）；仍为空才显示「还没有找到电脑」及本地网络设置指引。
  - 短码核对：`start_pairing` → 大号 6 位短码页 →「短码一致」→ `pair`（真实 TLS `/pair/verify`，校验 `server_mac`）。
  - 配对后读取房间清单：签名 `GET /homes` 验证令牌并取得家庭列表；若包装载荷有 `home_id/rooms` 且 `/homes` 含该家庭，则先尝试签名 `GET /homes/<home>/map` 解析 `house.json` 房间，若地图未发布（`no_map` 等）则回退使用实际电脑二维码里的 `rooms`；无包装载荷时沿用多家庭选择/`fetch_rooms`。随后 `_save_connection` 先用 Keychain 保存 `lan_bind_token` 并写 `user://capture_connection.json`（host/device/home_id/rooms/qr 子集），再进入房间清单。
  - 错误页与重试：相机拒绝（设置路径 + 重试扫码/手动/返回）、相机扫码不可用、二维码无效、二维码已过期（403）、连不上电脑（重试连接/重新扫码/手动/返回）、没找到电脑（重试查找）、短码核对失败（403）、读取房间清单失败（重试读取/重新扫码/手动/返回）、保存失败（重试保存）。
  - 手动页：`_prepare_pairing` 支持包装资料（`home_id/rooms/qr/host`），空内容/格式错误/无效二维码/房间清单错误/未找到电脑分别提示；host 留空时同样 Bonjour 发现后回退 `data.host`；有效资料走真实 `/pair/start` → 短码页 → `/pair/verify` → 房间清单。横屏资料框自动收为 64 px 且全部控件在 844x390 安全区内可见。
- 扫码原生插件：
  - 新增 `ios/plugins/SmartHomeNative/QRScannerBridge.swift`（`SHQRScannerBridge`）：`startScan()` 先看相机权限（denied/restricted→1002，notDetermined→请求并返回 1006），authorized 后用 `AVCaptureSession` + `AVCaptureMetadataOutput(.qr)` 全屏取景框、提示与取消按钮，扫码成功发 `qr_scanned`；`scanImage(path)` 用 CoreImage `CIDetector` 从图片解码并发同一个 `qr_scanned` 事件（模拟器验收替代）。
  - `SmartHomeNative.mm` 注册 `QRScannerBridge` 单例（信号 `qr_scanned/qr_cancelled/qr_denied/qr_error`，方法 `start_scan/stop_scan/scan_image`）；`build_xcframework.sh` 加入新 Swift 文件。
- 配对客户端 `app/ui/capture/capture_sync.gd`：
  - 通用 `_request(method, path, body, expected_status, signed)`；记录 `last_status/last_error/last_body`；空请求体本地计算 SHA256，避免引擎错误日志。
  - `start_pairing()` 403 记为 `expired`，网络失败 `unreachable`；`pair()` 403 保留 `last_body.error`，网络失败可重试。
  - 签名 `GET /homes`（`fetch_homes`）与签名 `GET /homes/<home>/map`（`fetch_rooms` 解析 map 包内 base64 `house.json` 的 `floors[].rooms[]`）；均按 `6f27aa4` 的 `pc_sync.route` 与 `request_auth.verify_headers` 实现。
- 字体与主题：
  - 删除 `NotoSerifSC-Regular.otf`；新增 `app/assets/fonts/NotoSansSC-Regular.otf`（3,390,200 B，7,297 glyphs；family `Noto Sans CJK SC` / PostScript `NotoSansCJKsc-Regular`；覆盖 GB2312、ASCII/Latin 与界面用字）与 SIL OFL `app/assets/fonts/OFL.txt`。
  - `app/ui/fonts.gd` 指向 `res://assets/fonts/NotoSansSC-Regular.otf`；`wood.gd` 新增 `bold_font()`（`FontVariation.variation_embolden=0.6`）供 `controls.gd` 使用。
  - 核对 `docs/design/UI-DESIGN-TOKENS.md`：`--font-ui` 为无衬线字体栈；Noto Sans SC 为可随包分发的无衬线替代；`--c-surface #f7efe0`、`--c-ink #3a281b`、`--c-ink-sub #6b5240`、`--c-line #5a3d27`、`--c-focus #4da3ff`、`--r-control 4`。
  - `capture_style.gd` 为 `LineEdit`/`TextEdit` 设置 `normal`（SURFACE 底、LINE 2 px 描边、圆角 4、内边距 10）、`focus`（边框 `#4da3ff`）、`read_only`（SUNKEN），文字 INK、占位 SECONDARY、caret INK、selection ACCENT、选中字 ON_ACCENT。
- 横竖屏：
  - `app/project.godot` `display/window/handheld/orientation=6`（Sensor），版本 `1.0.3`；`app/export_presets.cfg` 版本 `1.0.3`。
  - `app/main.gd` 移动端监听 `window.size_changed`，纵向 `390x844`、横向 `844x390`，`CONTENT_SCALE_ASPECT_EXPAND`；`capture_flow.gd` 的 `resized` 重算安全区与输入框高度。
- 自动检查：
  - `app/tests/ui/phone/check_ios_entry.gd`：方向、无衬线字体/中文字形、无 PC Controls、输入框令牌颜色、首屏扫码/手动按钮、手动页空/错误短码提示、相机拒绝指引、不支持/无相机权限提示、触摸区尺寸与返回。
  - `app/tests/ui/phone/ios_smoke.gd`：真导出包内 `launch`（首屏）、`walkthrough`（横竖屏、相机拒绝、手动空/错/有效、无效/过期/连不上/错误短码、模拟电脑扫码完整流程到房间清单/拍摄入口、手动有效）、`unsupported`（真实原生 1001）；各屏检查安全区、文本/占位/按钮像素、控件不裁切、截图非空；钥匙串探测失败（无签名模拟器返回 2002）时记录 `keychain_substituted=true` 并仅在 smoke 内换内存夹具。
  - `app/tests/ui/phone/real_pc_pairing_check.gd`：Windows 本地隔离真实电脑端验收脚本（见第 3.7 节）。
- workflow `.github/workflows/ios-unsigned-ipa.yml`：手机首屏检查 → arm64 模拟器引擎 → iPhone 13 Pro 全新安装 3 次冷启动 + 走查 + 不支持路径（固定生成 master 格式包装 QR 夹具）→ 打包校验；报告等待轮询 480 次以适应较慢运行器。

## 3. 验收证据

### 3.1 云端最终版（2026-12-22，run 51157416311）

- 运行：[51157416311](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51157416311)（success；13 步骤全部通过）。
- 公开构建提交：`ea97c963db627e0fbb1b4e4ada02a49bca878649`；私有功能代码 `a8629ef` / workflow 等待上限 `9d1ec50`。
- 设备 `M7-iPhone13Pro`（iPhone 13 Pro 设备类型，全新卸载重装）；`screen=(1170, 2532)`、`safe=[P:(0,141), S:(1170,2289)]`，即 390x844pt@3x、安全区 top=47pt/bottom=34pt；逻辑边距 `top=59,bottom=46,left=12,right=12`。
- 证据目录：`%USERPROFILE%\Downloads\smarthome-v1-ipa\simulator-smoke-1.0.3-final\`（artifact `ios-simulator-smoke-1.0.3`）：`report-13pro-launch-1/2/3.txt`、`report-13pro-walkthrough.txt`、`report-13pro-unsupported.txt` 均 `SMOKE_RESULT: PASS`；截图全部 1170x2532（横屏两张 2532x1170）。

1. **3 次冷启动**：PID `40583`、`41549`、`42358`，三份报告 `cold_launch_ok=true`、`font_has_cjk=true`、`font_is_sans=true`、无 `SCRIPT ERROR`/崩溃；`13pro-launch-1/2/3.png`、`host-13pro-launch-1/2/3.png`、`sim-app-13pro-launch-*.log`。
2. **核对短码空/错/有效**：
   - 空：「核对短码」→「请先粘贴电脑配对资料，再点「核对短码」。」（`13pro-05-setup-empty.png`）。
   - 错：输入「这不是有效的配对资料」→「配对资料格式不对，请确认粘贴的是电脑端完整的配对资料。」（`13pro-06-setup-wrong.png`）。
   - 有效：粘贴电脑 B 完整包装资料并填 `127.0.0.1` → 短码页 `877753`（`13pro-14-manual-code.png`）→「短码一致」→ 房间清单「书房」（`13pro-15-manual-room-list.png`）；模拟电脑 B 日志 `配对短码 877753` 一致。
3. **相机拒绝页**：`simctl privacy revoke camera` 后点「扫码连接电脑」，真实 `startScan()` 返回 1002；页面「需要相机权限」含「设置 > 隐私与安全性 > 相机」指引及「重试扫码/手动粘贴配对资料/返回」；`13pro-04-camera-denied.png`，`ok_camera_denied=true`。
4. **模拟电脑完整流程**：二维码为 master 格式包装载荷（`home_id/rooms/qr/host`）→ 解码 → 内层 qr 校验 → 匹配 peer → `/pair/start` → 短码页 `829098`（模拟电脑 A 日志 `配对短码 829098` 一致）→「短码一致」→ `/pair/verify` → 签名 `/homes` + `/homes/home-a/map` 解析「客厅」→ 房间清单（`13pro-12-room-list.png`，已拍好 0/1 间、客厅、未拍、拍摄）→「拍摄」进入采集页（`13pro-13-scanning.png`，轮廓已闭合、完成/暂停）→「暂停」回房间清单。错误短码：模拟电脑 C 实际短码 `295010`，篡改 challenge 的 QR 手机显示 `150257`，被 403 `bad_mac` 拒绝（`13pro-10-short-code-failed.png`）。无效/过期/连不上见 `13pro-07/08/09-*.png`。
5. **横竖屏**：`orientation=landscape ok=true window=(2532,1170) visible=(844,390)`、`orientation=portrait ok=true`、`safe_ok_landscape_entry=true`、`safe_ok_landscape_setup=true`；`13pro-02-landscape-entry.png`、`13pro-03-landscape-setup.png`，连接页全部控件与按钮在安全区内无需滚动。
6. **不支持设备**：授权相机后真实 `RoomPlanBridge.check_capability()` 返回 1001，页面「此设备没有激光雷达，无法拍摄房间。」（`13pro-16-unsupported.png`、`ok_unsupported_message=true`）。

### 3.2 隔离真实电脑端配对服务验收（本地 Windows，电脑端基线 6f27aa4）

- 运行方式：在项目隔离 worktree（已并入 `6f27aa4`，位于项目工作区目录内），用临时 `APPDATA` 目录启动独立 Godot 进程，`pc.tscn` 的 `data_root="user://pc-real-iso"`（不是默认 `user://pc`，也不碰主目录真实数据）；`pc_sync.start(ws, local_only=true)` 因 `data_root != "user://pc"` 自动进入隔离测试模式：`identity(test=true)` 仅内存生成临时 EC 证书/密钥（不读写 Windows 凭据管理器），`pc_sync` 不 save/load 手机凭据，`connection_null=true`（不加载米家凭据/真实账号），监听 `127.0.0.1:48271` 回环且不广播 Bonjour；运行后在控制台日志核对 `link_test_mode=true`、`connection_null=true`。测试脚本 `app/tests/ui/phone/real_pc_pairing_check.gd` 与电脑端代码均在隔离 worktree 内，Python 运行时 `.tools/pc` 由 `pc_prepare.py` 在该 worktree 内准备。
- 实际步骤与结果（证据：`%USERPROFILE%\Downloads\smarthome-v1-ipa\real-pc-6f27\report-real-pc-6f27.txt`、`pc-qr-6f27.png`、`decoded-qr-6f27.txt`）：
  1. 在真实 `pc.tscn` 隔离工作区导入临时目录（`import_catalog`：home_id=`local`，房间 `bedroom=卧室`、`living=客厅`），`pc.ws.publish()` 发布地图（`map_version=1`），点击真实「配对手机」按钮。
  2. 从 PC 配对弹窗实际 `TextureRect` 取出 404x404 二维码 PNG（`pc-qr-6f27.png`），用外部 zxing-cpp 解码得到 768 字符包装 JSON：`home_id=local`、`rooms={"bedroom":"卧室","living":"客厅"}`、`host=localhost`、内层 `qr` 字段 `v/pc_id/port/cert_der_b64/challenge/sid`。
  3. 把该实际二维码字符串交给手机生产处理入口 `_on_qr_scanned`（同一生产校验/短码/配对/房间清单代码）；手机显示短码 `759220`，真实 PC `pc.link.pin=759220`，真实 PC 界面标签显示「核对短码   759 220」，并调用 `LanPairing.pin6` 协议计算复核，三者一致（`ok_short_code_match=true`）。
  4. 点「短码一致」→ 真实 PC TLS `/pair/verify` 通过；PC 界面提示「手机已配对」并关闭二维码弹窗（`pc_modal_visible=false`、`pc_link_session_empty=true`，真实 PC `_process` 在 paired 后收起并复位会话）；手机端房间清单显示「房间清单 / 已拍好 0 / 2 间 / 客厅 / 未拍 / 卧室 / 未拍」，与实际 PC 房间一致。
  5. 令牌与设置：隔离 `user://capture_connection.json` 已保存（`home_id=local`、`host=localhost`、`rooms={bedroom:卧室,living:客厅}`、`device`、`qr` 子集）；内存钥匙串夹具已保存令牌（长度 44）。新建 `CaptureSync` 实例用保存的 `host/qr/device` 与保存的令牌 `restore_token` 后请求真实 PC：签名 `GET /homes` 返回 `{"local":1.0}`；签名 `GET /homes/local/map` 返回 `{"bedroom":"卧室","living":"客厅"}`（`token_restore=true`、`ok_signed_homes=true`、`ok_room_list_from_real_pc=true`）。
  6. 点「拍摄」进入采集页：显示「客厅」「房间轮廓已闭合，可以点击「完成」」及「完成/暂停」按钮；最终 `REAL_PC_RESULT: PASS`、退出码 0。
- 本地真实电脑端验收中的替代部分：
  - **相机实时扫码**：Windows 无手机相机取景，改为从真实 PC 弹窗取出实际二维码图片，用 zxing-cpp 解码后把字符串送入手机生产 `_on_qr_scanned` 同一处理路径（非夹具 payload）。
  - **Bonjour 发现**：PC 隔离测试模式按设计只监听回环、不广播 Bonjour，手机侧本地验收无 iOS `BonjourBridge`，由手机生产流程读取实际 PC 二维码里的 `host=localhost` 回退字段完成连接（`_discovered_host` 匹配逻辑在云端模拟器与其它测试中覆盖）。
  - **钥匙串**：Windows 桌面无 iOS Keychain，使用脚本内内存 `FixtureKeychain` 代替手机钥匙串保存令牌；生产 `KeychainBridge` 未改，真机签名后的钥匙串仍待真机验证。
  - **RoomPlan/LiDAR**：进入采集页用 `FixtureBridge` 发出合成扫描事件；真实 RoomPlan 扫描不在模拟器/Windows 范围。
  - **电脑端本身为真实代码**：`pc.tscn`、`pc_use_mode.gd`、`pc_sync.gd`、`pc_platform.py`、`pc_prepare.py`、`workspace.gd`、`MapManifest`、TLS 与二维码生成全部来自 `6f27aa4`，未改电脑端代码；仅运行在隔离 `data_root` 与临时 `APPDATA`/临时身份下。

### 3.3 云端模拟器 vs 本机真实电脑端（替代边界说明）

- 云端 GitHub macOS 运行器无法访问本机 Windows 电脑及本机网络，因此云端模拟器验收使用仓库既有 `app/tools/run_minimal_sync_server.gd` 作为协议兼容模拟电脑，并用临时自签证书 + 与 master 同格式的包装 QR 夹具；它不运行 Windows 真实 `pc.tscn` 配对服务，也不访问真实凭据。实际电脑端真实服务代码的端到端验收在 3.2 节的本地隔离 Windows 验收完成（同一份并入 `6f27aa4` 的代码、同一手机端 `capture_flow`/`capture_sync`）。
- 云端模拟器其余替代：相机取景 → 原生 `QRScannerBridge.scanImage(qr.png)` 解码并走同一原生 `qr_scanned` 信号与生产处理；Bonjour 发现 → 注入匹配 peer（127.0.0.1）替代广播解析（生产 `_discovered_host` 逻辑执行，且包装 QR 也带 `host`）；RoomPlan → `FixtureBridge` 合成扫描事件；钥匙串 → 无签名模拟器 `KeychainBridge.set_secret` 返回 2002，仅在 smoke 进程内用内存 `FixtureKeychain` 替代（报告 `keychain_probe=2002 read_ok=false`、`keychain_substituted=true`）。

## 4. 产物与校验（最终版 1.0.3）

- 云端运行：[51157416311](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51157416311)（success）。
- 公开构建仓 `flashjj-code/SmartHomePixel-release` 构建提交：`ea97c963db627e0fbb1b4e4ada02a49bca878649`。
- 最终安装包：`%USERPROFILE%\Downloads\smarthome-v1-ipa\SmartHomePixel-unsigned-1.0.3.ipa`（38,281,570 字节，SHA256 `7F25AE6ABD6EA05967BAFED39DFEFF37CFA8093ECD5F25A3494E973B1DE2F4DA`）。
- 旧包均未覆盖：`SmartHomePixel-unsigned.ipa`（1.0.0，35,179,608 B）、`SmartHomePixel-unsigned-1.0.1.ipa`（38,578,445 B）、`SmartHomePixel-unsigned-1.0.2.ipa`（38,584,038 B）；本轮此前未并入 6f27aa4 的 1.0.3 中间包另存为 `SmartHomePixel-unsigned-1.0.3-r1-pre-pc-baseline.ipa`（38,245,627 B，SHA256 `1C731B02D7000505E25D267BC2DD79AB4A0AB676EF19F6F619B586480642D045`）。
- 最终 IPA 本地复验：
  - `Info.plist`：`CFBundleIdentifier=com.example.smarthomepixel`、`CFBundleShortVersionString=1.0.3`、`CFBundleVersion=1.0.3`、`MinimumOSVersion=15.0`；相机/本地网络中文用途与 `NSBonjourServices=["_smarthome._tcp"]`；方向含 Portrait/PortraitUpsideDown/LandscapeLeft/LandscapeRight。
  - `SmartHomePixel.pck`（8,959,988 B，196 项，2 场景 `.scn`、87 `.gdc`）包含 `ui/capture/capture_flow.gdc`（24,994 B）、`tests/ui/phone/real_pc_pairing_check.gdc`、`ui/pc/mijia_connection.gdc`、`core/gateway/cloud_miot_transport.gdc`、`ui/pc/pc_sync.gdc`、`ui/pc/pc_use_mode.gdc` 与字体 `NotoSansSC-Regular.otf-*.fontdata`；`has_NotoSansSC=true`、`has_NotoSerifSC=false`，证明已并入 6f27aa4 电脑端新模块且无衬线字体生效。
  - 可执行文件 thin arm64（78,793,664 B），无 `_CodeSignature`/`LC_CODE_SIGNATURE`，包含 `init_smart_home_native`、`deinit_smart_home_native`、`SHBonjourBridge`、`SHKeychainBridge`、`SHRoomPlanBridge`、`SHQRScannerBridge`；`unzip -t` 无坏块。
  - 本地 `check_ios_entry.gd` 通过；`run_capture_ui.gd` 既有流程（入口、拍摄/暂停/继续、预览、补拍、完成、不支持提示）通过；`real_pc_pairing_check.gd` 对真实 PC 服务 `REAL_PC_RESULT: PASS`。

## 5. 未验证与边界

- 未验证：真实 RoomPlan 激光雷达扫描/几何/视频；真机相机权限系统弹窗与真实 AVCaptureSession 扫码取景；真机 Bonjour 发现、本地网络权限拒绝与实体电脑跨设备 Wi-Fi 联调；真机签名侧载后的 Keychain 保存/重启恢复；真实 Windows 凭据管理器与真实米家账号（本轮按要求使用隔离临时身份，未触碰正式凭据）；移动 GPU 性能、触控手感与旋转动画。
- 边界：只推已批准的 `flashjj-code/SmartHomePixel-release`，推送前敏感扫描 0 命中；未修改 master（仅把 master `6f27aa4` 并入修复分支）；新版本号 1.0.3，旧版本包保留；电脑端配对代码未改（使用 6f27aa4 原样）；手机查看/控制主界面未改、不在范围。
- 构建 runner 说明：`macos-15` 多次排队 15 分钟超时后改用 `macos-26`（Xcode 26.6），并按慢运行器把模拟器 smoke 报告等待轮询由 120 提高到 480；Godot 4.8-stable 与验收逻辑不变。
