# M7 iOS 云端构建与模拟器验收（1.0.4）

> 版本状态：`1.0.4` 云端全绿，运行 <https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51239752028>（`conclusion: success`，2026-12-23，公开仓 main `a8aea91`）。  
> 分支：私有仓 `feat/m7-ios-ui-fix`（代码 `367bca0`，基线合入 `7a74cbd` / master `6f27aa4`）；**未合并 master，未改电脑端**。  
> 交付包：`Downloads/smarthome-v1-ipa/SmartHomePixel-unsigned-1.0.4.ipa`，38,328,832 B，SHA-256 `E193954D55F0CF1E546309FE1EA1EA66F3410B005A110303E57355CD83F683AD`；模拟器证据：`Downloads/smarthome-v1-ipa/simulator-smoke-1.0.4/`。旧 1.0.3 包保留未覆盖。

## 1. Workflow 结构（`.github/workflows/ios-unsigned-ipa.yml`）

单 job `runs-on: macos-26`，13 个步骤：
1. Checkout；2. Select Xcode 26；3. 下载官方 Godot 4.8 editor/templates/source；4. 生成 Godot iOS headers；5. 构建 `SmartHomeNative.xcframework`（含 `QRScannerBridge.swift`、`KeychainBridge.swift` 等）；6. 导出无签名 app 并 `xcodebuild` 构建；7. `Run phone entry checks`（`check_ios_entry.gd`）；8. 构建 arm64 simulator engine；9. **Run iOS simulator smoke with real PC 6f27aa4 (iPhone 13 Pro)**；10. 打包并校验 1.0.4 IPA；11. 上传 smoke 证据；12. 失败时上传日志；13. 上传 artifact。

### 1.1 真实 PC 6f27aa4 夹具服务
- 使用正式 master `6f27aa4` 的 `app/pc.tscn` 在 macOS 上以 `--headless` 运行隔离测试模式（独立 `user://pc-iso-*`，`link.test=true`、`link.connection=null`，不读系统凭据库/真实米家账号），不修改电脑端源码。
- 启动 4 个模式服务：`valid`（先产生旧码 `qr_expired.png` 再产生当前码 `qr_valid.png`）、`wrong`、`rescan`、`restore`；全部由真实 PC `begin(home_id, rooms)` 生成包装二维码（15 个房间）。
- **触发式生成二维码**：进程先完成工作区导入并写 `harness-started.txt`，等待 `trigger` 文件后再生成二维码；因为正式 PC 配对会话 TTL 为 180 秒，避免夹具启动/冷启动等待期间二维码过期。`restore` 二维码在 `restore_pair` 前单独触发，保证新鲜。
- **并发启动 + 直接路径**：主 shell 直接后台启动（不经命令替换子 shell），等待 `harness-started.txt`；复制二维码/夹具使用模拟器容器 `Documents` 直接路径，不用慢速 `find`；去掉裸 TCP `nc -z` 探测（会触发 TLS accept 阻塞），改为进程存活 + 心跳文件检查。
- **响应速度**：`pc_fixture_service.gd` 启动 PC 后设置 `Engine.max_fps=120`，并写 `heartbeat.txt`；真实 PC 超时为 1500 秒。`tr` 退出时收集各夹具 `pin.txt`、`heartbeat.txt`、`info.json`、`harness.log` 到 smoke 证据。
- **macOS Python 3.15 运行时**：`pc_platform.py` 使用 Python 隔离运行时；workflow 建 venv 安装 `cryptography`、`qrcode`、`Pillow`、`zxing-cpp`、`pyyaml`，以 `sys.implementation.cache_tag + "-" + sysconfig.get_platform()` 生成运行时目录，创建 `.tools/pc/<TAG>/active` 软链到 venv `site-packages`，并用 `python` wrapper 指向 venv Python，使 `python -S app/tools/pc_platform.py` 在 macOS 上可导入依赖。
- 二维码夹具：`genfix.py` 解码真实 PC 二维码，派生损坏 challenge 的 `qr_wrongcode.png`（用于错误短码），复制 `qr_valid/qr_expired/qr_rescan`，生成无效文本 `qr-invalid.png`；检查 4 个正式码均为 15 房间包装载荷；复制到模拟器应用 `Documents/ui-fixture/`。

### 1.2 iPhone 13 Pro 模拟器走查（`ios_smoke.gd`）
- 冷启动 3 次：`13pro-launch-1/2/3.png`。
- `walkthrough`（环境不注入能力/钥匙串替身，使用真实 `QRScannerBridge`/`KeychainBridge`/`BonjourBridge` 与真实 PC 服务）：
  - 入口竖屏/横屏、无手动粘贴、相机拒绝（真实权限拒绝 1002）、无效码、过期码（真实 PC 403）、错误短码（损坏码挑战 → 真实 PC 403 短码核对失败）、同码重扫（真实 PC 400 → 要求重新点配对手机，无 Wi‑Fi 文案）、有效码（真实 PC 200，短码页 6 位数字）、本地网络拒绝保留短码页、钥匙串保存失败（真实无签名 KeychainBridge 返回 `-34018`，显示错误码/重新签名/本次先用不保存）、「本次先用，不保存」进入 15 房间清单、竖屏拖动（房间名/空白/拍摄按钮，无拍摄触发）、底部可见、正常拍摄进入/暂停、横屏 15 房间拖动与底部可见、横屏旋转、房间清单「连接电脑」→相机拒绝→返回房间清单、「全部拍好了」→「返回房间清单」、家庭选择名称（stub 客户端验证不显示 id）、无 LiDAR 不支持设备（1001）。
  - 断言键：`font_has_cjk=true`、`font_is_sans=true`、`ok_entry_scan_button=true`、`ok_camera_denied=true`、`ok_qr_invalid=true`、`ok_qr_expired=true`、`ok_wrong_short_code=true`、`ok_rescan_400_pair_again=true`、`ok_local_net_code_page=true`、`ok_keychain_failure_page=true`、`ok_15_rooms=true`、`ok_portrait_drag_scroll=true`、`ok_portrait_drag_no_shoot=true`、`ok_room_list_bottom=true`、`ok_capture_entry=true`、`ok_landscape_drag_scroll=true`、`ok_landscape_drag_no_shoot=true`、`ok_landscape_room_list=true`、`ok_roomlist_connect_back=true`、`ok_all_done_back=true`、`ok_home_selection_names=true`、`ok_walkthrough=true`、`safe_ok_landscape_entry=true`、`safe_ok_code_page=true`。
  - 真实 PC 对账：`short_code=657634` = valid pin `657634`；`rescan_code=672621` = rescan pin `672621`；`wrong_phone=903778` ≠ wrong pin `789156`。
- `unsupported`：`13pro-17-unsupported.png`，`capability_code=1001`，`ok_unsupported_message=true`。
- 恢复模式（清 `capture_connection.json`、`smoke_keychain.json`、`capture_queue` 后）：
  - `restore_pair`：环境变量 `SMARTHOME_UI_SMOKE_SUPPORTED=1`、`SMARTHOME_UI_SMOKE_KEYCHAIN=1` 注入 `smoke_bridge.gd`/`smoke_keychain.gd`；扫描真实 PC `restore` 新码；`restore_short_code=276650` = restore pin；`restore_pair_rooms=15`、`settings_exists=true`；`13pro-restore-pair-room-list.png`；`ok_restore_pair=true`。
  - `restore_online`：新进程恢复令牌并 `/homes` 签名成功（`status=200`、`body={"local":0.0}`）；15 房间清单、无离线提示；`13pro-restore-online-room-list.png`；`ok_restore_online=true`。
  - `restore_offline`：`touch restore/stop` 并停掉真实 PC-restore 后重开；保留 15 房间清单 + 离线提示 + 重试连接；点击重试后仍保留清单与重试按钮；`13pro-restore-offline-room-list.png`；`ok_restore_offline=true`。
- 截图文件：`13pro-01-entry.png`、`13pro-02-landscape-entry.png`、`13pro-03-camera-denied.png`、`13pro-04-qr-invalid.png`、`13pro-05-qr-expired.png`、`13pro-06-short-code-failed.png`、`13pro-07-repair-qr.png`、`13pro-08-short-code.png`、`13pro-09-code-local-net.png`、`13pro-10-keychain-failure.png`、`13pro-11-room-list-top.png`、`13pro-12-room-list-bottom.png`、`13pro-13-scanning.png`、`13pro-14-room-list-landscape-bottom.png`、`13pro-15-all-done.png`、`13pro-16-home-selection.png`、`13pro-17-unsupported.png`、`13pro-restore-pair-room-list.png`、`13pro-restore-online-room-list.png`、`13pro-restore-offline-room-list.png`、`13pro-launch-1/2/3.png`（共 26 张模拟器图 + 宿主截图）。

### 1.3 打包与校验
- 产物：`SmartHomePixel-unsigned-1.0.4.ipa`；artifact `SmartHomePixel-unsigned-ipa-1.0.4`；smoke artifact `ios-simulator-smoke-1.0.4`。
- 打包步骤校验版本 1.0.4、四向屏幕、无签名、`SmartHomePixel` 可执行文件、PCK 内 `NotoSansSC-Regular`（无 `NotoSerifSC`）与关键脚本（`capture_flow`、`capture_sync`、`pc_fixture_service`、`smoke_keychain`、`smoke_bridge`、`real_pc_pairing_check`、`mijia_connection`、`pc_sync`、`pc_use_mode`、`cloud_miot_transport`）。

## 2. 1.0.4 迭代中修复的云端基础设施问题

1. macOS Python 3.15 的 `sysconfig.get_config_var("cache_tag")` 为 `None`：改用 `sys.implementation.cache_tag`。
2. 真实 PC 夹具进程从命令替换子 shell 启动会随子 shell 退出而不可用：改为主 shell 直接后台启动并做存活检查。
3. `nc -z` 裸 TCP 探测会卡住真实 PC `StreamPeerTLS.accept_stream` 导致后续模拟器连接超时：移除探测。
4. PC 180 秒二维码会话 TTL 在冷启动/夹具启动期间过期：改为触发器在模拟器就绪前即时生成；恢复二维码单独触发。
5. 模拟器应用 `user://` 实际在容器 `Documents`，`find` 容器慢：改直接路径复制与轮询。
6. 模拟器窗口 URL 解析 `localhost` 不稳定：客户端直接映射 `127.0.0.1`，并修正队列解析状态与后台线程兜底；每地址超时 4 秒；对 `/pair/start` 网络失败重试一次并按 400 判断已建立 pending；已签名 GET 网络失败重试一次。
7. 慢运行器上真实 PC 进程响应延迟：夹具 `Engine.max_fps=120`；PC 心跳/引脚落盘；模拟器文本像素采样降频（step 4、非空检测 step 20）缩短走查时间。
8. 滚动列表内已滚出视口的控件被误判越出安全区：模拟器安全区/文字像素检查按滚动视口裁剪可见矩形。

## 3. 本地验证与验证边界

- 本地：`tools/test_m5_native_contract.py`、`check_ios_entry.gd`、`run_capture_ui.gd`、`real_pc_pairing_check.gd` 均通过；本地真实 PC 综合验收报告在 `Downloads/smarthome-v1-ipa/real-pc-6f27/rework-9/report-real-pc-6f27.txt`。
- 验证边界详见 `qa/m7-ios-ui-fix.md` 第 4 节：真机实时相机/Bonjour/真实 Wi‑Fi、签名安装后的真机钥匙串成功路径未验证；恢复/滚动/不支持设备场景使用环境变量注入测试替身，正式配对与错误路径使用真实 PC 6f27aa4 和真实原生桥接；云端 PC 为 macOS 隔离测试模式而非 Windows 实机。
