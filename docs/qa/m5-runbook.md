# M5 本地复跑与 iOS 补验

## Windows

从项目根目录运行。引擎取同级 `godot4-living-room-slice` 的 Godot 4.8 Console。PowerShell 包装器保留进程 stdout 和 stderr。务必保留 Godot 的 `--`，现有 GUT 兼容运行器从用户参数读取目录。

```powershell
$engine = (Resolve-Path ../godot4-living-room-slice/.tools/godot/Godot_v4.8-stable_win64_console.exe).Path
./tools/run_m5_godot.ps1 m5 @('--headless','-s','addons/gut/gut_cmdln.gd','--','-gdir=res://tests/unit/m5','-gexit','-gjunit_xml_file=res://../artifacts/verify/m5/m5.xml')
./tools/run_m5_godot.ps1 full @('--headless','-s','addons/gut/gut_cmdln.gd','--','-gdir=res://tests/unit','-gexit','-gjunit_xml_file=res://../artifacts/verify/m5/full.xml')
./tools/run_m5_godot.ps1 ui @('--rendering-driver','opengl3','-s','res://tests/ui/phone/run_capture_ui.gd','--','--capture','res://../artifacts/verify/m5/ui-preview.png')
python tools/m5_sync_e2e.py $engine tls-final
python tools/m25_sync_e2e.py $engine
python tools/test_m5_native_contract.py
python tools/test_m5_style_tokens.py
swiftc -frontend -parse (Get-ChildItem ios/plugins/SmartHomeNative/*.swift).FullName
```

基线的 M2.5 测试会重写已跟踪的 `artifacts/verify/m25_day1_tls_verify.json` 和联调结果。复跑后先把实际输出复制到 M5 日志目录，再核对并恢复基线测试产物。日志保留在本机 `artifacts/verify/m5/`。

## macOS 与 iPhone

1. 用匹配 Godot `6b1d9928d` 的 iOS 模板和生成头文件，运行 `bash ios/plugins/SmartHomeNative/build_xcframework.sh /path/to/godot release`。需要 Debug 时同样传 `debug`。在 iOS 导出预设启用 SmartHomeNative，将目标设为 iOS 16 或更高。生成库、链接、签名和安装需在 Xcode 验证。 [Godot iOS 插件配置](https://docs.godotengine.org/en/stable/tutorials/platform/ios/ios_plugin.html)
2. PC 默认开环回夹具服务。设备联调须指定 `--bind=<PC 网卡 IP>`、非夹具 P-256 自签 `--cert=<证书 PEM>`、`--key=<私钥 PEM>`、`--show-pair-code`、`--home=<家庭 ID>`、`--root=<隔离数据目录>`、`--ready=<配对资料路径>`。Godot 服务入口为 `--headless --path app --script res://tools/run_minimal_sync_server.gd --`。证书名称必须匹配手机所选连接地址。Windows 若安装 Bonjour DNS-SD 命令，可选传 `--dns-sd=<dns-sd.exe 完整路径>` 广播服务及 TXT。无广播时填写电脑地址。此 PC 最小服务仅保留进程内配对凭据，重启后需重新配对。创建 `<配对资料路径>.stop` 停止服务。
3. iPhone「连接电脑」粘贴形如 `{"home_id":"home-a","rooms":{"living":"客厅","bed":"卧室"},"qr":{...}}` 的资料，`qr` 取 PC ready 文件内容。点击「核对短码」时 PC 控制台和手机各显示短码，核对后继续。手动粘贴是当前交付的配对资料导入方式。上传通过证书校验并签名。PC 接收目录为 `captures/<room_id>/`，补拍成功后替换该房间的接收内容。
4. 先在非 LiDAR 设备／模拟器核对中文提示，再在 iPhone 13 Pro 扫描两个房间。验证拒绝相机和本地网络后可恢复。拍完第一房，第二房扫描中途暂停或切后台，重启 App 后复查房间清单和第一房文件，再重新拍第二房。另跑连续两房合并，及跨会话导致的单房降级。用设备 MP4 检查 H.264、720p、帧率和录像时长。核对 Bonjour 的 TXT、后台重建和实际 TLS。 [Apple RoomPlan 多房扫描](https://developer.apple.com/documentation/roomplan/scanning-the-rooms-of-a-single-structure)

## 审查边界

- 当前工作区从 M2.5 启动，正式场景接入纯采集。全屋查看控制、地图原子切换和 PC 编辑器属于本次纯采集派工外的阶段工作。M5 的整阶段 Exit Gate 仍开放。
- 预览由 PC 从已收包的墙线提取 cm 端点，再由 Godot 本地画成像素轮廓。服务分块接收后一次解析，线载荷上限 64 MiB。超限或断网显示上传失败，房间处于续拍。单房文件已在手机队列保存。
- 连续房间由 Swift 合并并本机输出 `merged.json`，PC 端通过单房包验收。实际跨房配准、扫描反馈充分性、帧回调能否与 RoomPlan 共存、真机性能和 Bonjour 环境需要 L3。Windows 未生成或签署 XCFramework。
- 当前主题取 630f488 的白天颜色、同款字族、2px 描边、6/4px 圆角和 12/8px 间距。手机预览区和扫描提示仍待对照设备实际安全区签核。
