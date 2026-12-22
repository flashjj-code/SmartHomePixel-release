# M5 验收覆盖对照

提交与测试命令以 `artifacts/verify/m5/REVISION.txt` 和 `COMMANDS.txt` 为准。以下「源码核对」需要 macOS 和设备复验。

| 编号 | 测试或检查 | 覆盖边界 |
|---|---|---|
| AC-01 | `run_capture_ui.gd` 从 `main.tscn` 的正式入口启动，使用真实 OpenGL 3 和 390×844 视口。预览截图为 `ui-preview.png`。 `test_m5_style_tokens.py` 对照定稿的白天颜色 | Windows 实跑。桥和服务器预览在此用例中为夹具。支持状态来自模拟。 |
| AC-02 | `test_room_progress_survives_restart_and_retake`，加上 OpenGL UI 的暂停、继续采集 | GDScript 安全写文件和重新构造状态为实跑。iOS 来电、切后台和强杀待验。 |
| AC-03 | 状态机测试先拒绝未闭合导出，再接受闭合；OpenGL UI 的阶段文案和启用状态；RoomPlan 源码核对 | 实机墙面、门窗、360° 和闭合误差待验。 |
| AC-04 | `test_single_room_package_checks_cm_and_media`，`m5_sync_e2e.py`，M2.5 原有 `m25_sync_e2e.py` | 真实两个本机 Godot 进程，签名、TLS、分块、落盘和服务返回轮廓均实跑。4 MiB MP4 形状字节为回环夹具，无个人视频。 |
| AC-05 | `run_capture_ui.gd` 预览、补拍、确认、完成操作和文案；状态机测试 | Windows 真实渲染。设备扫描委托与媒体使用夹具。 |
| AC-06 | `test_m5_native_contract.py`，`swiftc -frontend -parse` | `.gdip`、plist、绑定名、Swift 语法有检查。Apple SDK 类型检查、ObjC++ 链接、XCFramework 生成、Xcode 签名和 Godot iOS 导出待验。 |
| AC-07 | `RoomPlanBridge.swift`、`FrameRecorder.swift` 和源码契约检查 | 源码覆盖 ARFrame、Writer、共享会话和拒绝路径。iPhone 13 Pro 两房、音视频实际兼容性、真实几何和跨房闭环需要设备证据。录像无音轨。 |
| AC-08 | `test_m5_native_contract.py`、`BonjourBridge.swift`、`KeychainBridge.swift` 和 Godot 接线核对 | Keychain 隔离、备份实测、Bonjour 广播与解析、权限切换待在设备复验。 |
| AC-09 | `full.xml`、`m5.xml`、`m25-sync-e2e.stdout`、OpenGL UI 和原始 stdout/stderr | 基线内置的 GUT 命令兼容运行器执行全量单元。真实 Godot 与渲染器运行证据在 Windows。 |

## 红绿证据

- 状态机 `state-red.*` → `state-green.*`
- 采集包 `package-red.*` → `package-green.*`
- Godot TLS 客户端 `tls-red-client.*` → `tls-verified-*.{stdout,stderr}`
- 正式启动与 UI `ui-red.*` → `ui-green.*`
- 原生导出契约 `native-red.*` → `native-contract.*`
- Keychain 访问级别 `keychain-contract-red.*` → `keychain-contract-green.*`
