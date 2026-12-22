# M7 iOS CI

GitHub Actions workflow `.github/workflows/ios-unsigned-ipa.yml` 在 GitHub 云 macOS 运行器上执行无签名 iOS 出包。2026-12-22 1.0.3 构建时因 `macos-15` 多次排队 15 分钟被取消，workflow 当前使用 `macos-26` 运行器（Xcode 选择逻辑仍取 `/Applications/Xcode_26.*.app` 最新版，2026-12-22 实际为 Xcode 26.6 / iOS 26 SDK）。

## 流程

1. 选择 Xcode 26（Godot 4.8 官方 iOS 模板的 `metal_cpp` 引用 iOS 26 SDK 的 `MTLTensorDomain` 等符号，旧版 Xcode 无法链接）。
2. 从 `godotengine/godot` 的 `4.8-stable` release 下载 macOS arm64 editor、导出模板和源码。
3. 用 SCons 仅生成 iOS 插件所需头文件（`core/object/gdvirtual.gen.h`、`core/disabled_classes.gen.h`、`core/extension/gdextension_interface.gen.h`）。
4. 运行 `ios/plugins/SmartHomeNative/build_xcframework.sh` 生成 `SmartHomeNative.release.xcframework`（arm64 真机 + arm64 模拟器静态库；Swift 列表已含 `QRScannerBridge.swift`）。
5. Godot `export_project_only` 导出 `SmartHomePixel.xcodeproj` 与 `SmartHomePixel/`，`xcodebuild -sdk iphoneos CODE_SIGNING_ALLOWED=NO` 构建无签名 `.app`。
6. 运行手机首屏检查 `app/tests/ui/phone/check_ios_entry.gd`。
7. 从同一 Godot 4.8-stable 源码用 scons 编译 arm64 模拟器引擎（`platform=ios ios_simulator=yes arch=arm64 target=template_release`），替换导出工程中仅 x86_64 的官方模拟器 `libgodot.a`（上游模板问题 godotengine/godot#118161 / #126450），用 `xcodebuild -sdk iphonesimulator ARCHS=arm64` 构建模拟器 `.app`。
8. 模拟器验收（`SMARTHOME_UI_SMOKE`，见 `app/tests/ui/phone/ios_smoke.gd` 与 [m7-ios-ui-fix.md](m7-ios-ui-fix.md)）：
   - 选择/创建 iPhone 13 Pro 模拟器（无该设备类型时退回同 1170x2532 屏幕的 iPhone 14 并记录），全新安装；
   - 运行 3 次冷启动 `launch` 检查；
   - 运行时用 Python `cryptography` 生成临时自签 EC 证书、用 `qrcode` 生成 QR 测试图；启动 3 个 `app/tools/run_minimal_sync_server.gd` 模拟电脑最小同步服务并准备 `house.json`；把 `ui-fixture` 复制到应用容器 `Documents/`；
   - 撤销相机权限后跑 `walkthrough`（横竖屏旋转、相机拒绝页、手动空/错/有效短码、无效/过期/连不上/错误短码、模拟电脑扫码完整流程到房间清单/拍摄入口、手动有效流程到书房清单），并逐屏校验安全区、文本/按钮像素、截图非空；
   - 对比模拟电脑日志打印的 6 位短码与手机页面显示短码；
   - 授予相机权限后跑 `unsupported` 验证真实原生插件 1001 提示；
   - 证据 artifact `ios-simulator-smoke-1.0.3` 包含报告、截图、应用日志、模拟电脑日志。
9. 校验 `.app`/`Info.plist`（版本 1.0.3、方向含竖横屏、相机/本地网络用途、Bonjour 服务、PCK 含 `NotoSansSC-Regular` 不含 `NotoSerifSC` 与 `capture_flow.gdc`、thin arm64、无签名）并打无签名 `.ipa`；上传 artifact `SmartHomePixel-unsigned-ipa-1.0.3`；失败时上传 `build-logs`。

## 构建记录

- 1.0.3：运行 [51136746307](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51136746307)（success），公开构建仓 `flashjj-code/SmartHomePixel-release` 构建提交 `b940962386048de2f19a06ad9a20dfb35b323614`，artifact `SmartHomePixel-unsigned-ipa-1.0.3` / `SmartHomePixel-unsigned-1.0.3.ipa`（38,245,627 B，SHA256 `1C731B02D7000505E25D267BC2DD79AB4A0AB676EF19F6F619B586480642D045`），本机位置 `%USERPROFILE%\Downloads\smarthome-v1-ipa\SmartHomePixel-unsigned-1.0.3.ipa`。
- 1.0.2：运行 [51096132087](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51096132087)（success，macos-15），构建提交 `330a20f7c38ef9fe2fee22c614cd0f3a9dd39002`，产物 38,584,038 B，SHA256 `031B5679114FD17B3BF0A499BE5961E70E1283259192019E1EB057E0AEA08C32`。
- 1.0.0 首次全绿：运行 [50991448292](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/50991448292)（success，macos-15），构建提交 `537137254f32bbfe060bcc1089cf67646c10cc7b`，产物 `SmartHomePixel-unsigned.ipa` 35,179,608 B，SHA256 `F76BA6F6A00A6846CDB4960EACAE0ED0FC9A606F92BAF7D17D2E8B148FF0925D`。

## 首次全绿所做的修正（保留）

- Bonjour 服务名统一为 `_smarthome._tcp`：`app/core/sync/lan_sync_server.gd`、`app/ui/capture/capture_flow.gd`、`app/tools/pc_bonjour.py`、`ios/plugins/SmartHomeNative/BonjourBridge.swift`、`ios/plugins/SmartHomeNative/Info.plist`、`app/ios/plugins/SmartHomeNative/SmartHomeNative.gdip`、`docs/SMARTHOME-V1-PLAN.md`。
- 重写 `app/export_presets.cfg` 为合法 Godot 4.8 iOS 预设：`export_project_only=true`、启用 `SmartHomeNative`、声明相机用途、bundle id 与占位 Team ID。
- 新增 1024x1024 图标 `app/assets/icon.png`，设置 `rendering/textures/vram_compression/import_etc2_astc=true`。
- Swift 桥接类及 `@objc` 成员改为 `public` 以便生成 `SH*` 声明；`SmartHomeNative.mm` 先导入 `ARKit`、`RoomPlan`、`AVFoundation` 框架头；插件入口使用 C++ 链接；插件系统框架补 `Metal.framework` 与 `QuartzCore.framework`。
- `.gdip` 去掉与导出预设重复的相机用途键，保留本地网络用途与 `NSBonjourServices`。
- 1.0.3 补充修正：`QRScannerBridge.swift` 的预览层为 `CALayer`，不能使用 `UIView.AutoresizingMask`，iOS 上 `CALayer.autoresizingMask` 不可用，已移除；事件桥接对 `NSArray` 元素显式转换为 `NSString *` / `NSNumber *`。

## 验证边界

- 流程只在 GitHub 云 macOS CI 上编译与打包；模拟器验收的替代部分（QR 图片解码、注入 peer、模拟电脑最小服务、夹具桥接/钥匙串）见 [m7-ios-ui-fix.md](m7-ios-ui-fix.md) 第 4 节。
- 不安装到真机、不签名；公开快照排除了 `.mijia-auth/`、`.mit-home/`、`.venv/`、`.tools/`、测试私钥（`app/tests/fixtures/m25/*.key.pem`）、`docs/qa` 下的原始日志/XML/JSON 与本地运行日志；每次推送前敏感扫描 0 命中。
