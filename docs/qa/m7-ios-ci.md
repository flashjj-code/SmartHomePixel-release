# M7 iOS CI

GitHub Actions workflow `.github/workflows/ios-unsigned-ipa.yml` 在 `macos-15` 运行器上执行无签名 iOS 出包：

1. 选择运行器预装的 Xcode 26（Godot 4.8 官方 iOS 模板的 `metal_cpp` 引用 iOS 26 SDK 的 `MTLTensorDomain` 等符号，默认 Xcode 16.4 无法链接）。
2. 从 `godotengine/godot` 的 `4.8-stable` release 下载 macOS arm64 editor、导出模板和源码。
3. 用 SCons 仅生成 iOS 插件所需头文件（`core/object/gdvirtual.gen.h`、`core/disabled_classes.gen.h`、`core/extension/gdextension_interface.gen.h`），不编译整份引擎。
4. 运行 `ios/plugins/SmartHomeNative/build_xcframework.sh` 生成 `SmartHomeNative.release.xcframework`（真机 arm64 + 模拟器 arm64 静态库）。
5. 通过 Godot 的 `export_project_only` 导出 `SmartHomePixel.xcodeproj` 与 `SmartHomePixel/`，再用 `xcodebuild` 以 `CODE_SIGNING_ALLOWED=NO` 构建无签名 `.app`。
6. 校验并打包为无签名 `.ipa`，上传 artifact `SmartHomePixel-unsigned-ipa`；失败时上传 `build-logs`。

## 首次全绿记录（2026-12-22）

- 运行：[50991448292](https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/50991448292)（success）
- 公开构建仓：`flashjj-code/SmartHomePixel-release`，构建提交 `537137254f32bbfe060bcc1089cf67646c10cc7b`
- 产物：`SmartHomePixel-unsigned-ipa` / `SmartHomePixel-unsigned.ipa`，35,179,608 字节，SHA256 `F76BA6F6A00A6846CDB4960EACAE0ED0FC9A606F92BAF7D17D2E8B148FF0925D`
- 本机下载位置：`%USERPROFILE%\Downloads\smarthome-v1-ipa\SmartHomePixel-unsigned.ipa`
- 产物校验：`Payload/SmartHomePixel.app/Info.plist` 通过 `plutil`；`CFBundleIdentifier=com.example.smarthomepixel`、`CFBundleShortVersionString=1.0.0`、`CFBundleVersion=1.0.0`、`MinimumOSVersion=15.0`；相机与本地网络中文用途说明完整；`NSBonjourServices=["_smarthome._tcp"]`；主二进制为 thin arm64 Mach-O，无 `_CodeSignature` 目录、无 `LC_CODE_SIGNATURE` 加载命令；包含 `init_smart_home_native`/`deinit_smart_home_native` 与 `SHBonjourBridge` 符号；`unzip -t` 通过。

## 为首次全绿所做的修正

- Bonjour 服务名统一为 `_smarthome._tcp`：`app/core/sync/lan_sync_server.gd`、`app/ui/capture/capture_flow.gd`、`app/tools/pc_bonjour.py`、`ios/plugins/SmartHomeNative/BonjourBridge.swift`、`ios/plugins/SmartHomeNative/Info.plist`、`app/ios/plugins/SmartHomeNative/SmartHomeNative.gdip` 及 `docs/SMARTHOME-V1-PLAN.md`。
- 重写 `app/export_presets.cfg` 为合法的 Godot 4.8 iOS 预设：`export_project_only=true`、启用 `SmartHomeNative` 插件、声明相机用途、bundle id 与占位 Team ID（10 位，仅用于生成工程，不参与签名）。
- 新增 1024×1024 应用图标 `app/assets/icon.png`（由客厅定妆图裁切），在 `app/project.godot` 设置图标、版本号与 `rendering/textures/vram_compression/import_etc2_astc=true`。
- Swift 桥接类及 `@objc` 成员改为 `public` 以便生成含 `SH*` 声明的 `SmartHomeNative-Swift.h`；`SmartHomeNative.mm` 先导入 `ARKit` 与 `RoomPlan` 框架头；插件入口函数使用 C++ 链接（去掉 `extern "C"`）以匹配 Godot 生成的 `dummy.cpp`；插件系统框架补 `Metal.framework` 与 `QuartzCore.framework`。
- `.gdip` 去掉与导出预设重复的相机用途键，保留本地网络用途与 `NSBonjourServices` 原始 plist 片段。

## 验证边界

本流程只在 macOS 15 CI 上编译与打包，不运行 Godot 单元测试、不安装到真机、不签名。公开快照排除了 `.mijia-auth/`、`.mit-home/`、`.venv/`、`.tools/`、6 个测试私钥文件（`app/tests/fixtures/m25/*.key.pem`）以及运行日志与本地路径。

后续 1.0.1/1.0.2 已加入手机首屏检查、arm64 模拟器真应用烟测与截图（出包前强制通过）；1.0.2 进一步加入 3 次冷启动、逐按钮走查、拒绝相机权限与不支持路径验证，详见 [m7-ios-ui-fix.md](m7-ios-ui-fix.md)。
