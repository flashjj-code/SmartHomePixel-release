# M7 iOS CI

GitHub Actions workflow `.github/workflows/ios-unsigned-ipa.yml` 在 macOS 15 上从 `godotengine/godot` 的 `4.8-stable` release 下载 macOS arm64 editor、导出模板和源码，用 SCons 仅生成 iOS 插件所需头文件（`gdvirtual.gen.h`、`disabled_classes.gen.h`、`gdextension_interface.gen.h`），构建 `SmartHomeNative.xcframework`，再通过 Godot 的 `export_project_only` 导出 Xcode 工程，以 `CODE_SIGNING_ALLOWED=NO` 构建无签名 `.app` 并打包为无签名 `.ipa` 上传 artifact。

联网发现服务名已统一对齐为 `_smarthome._tcp`：Godot 侧 `LanSyncServer`、Windows 端 `pc_bonjour.py`、Swift `BonjourBridge.swift`、插件 `Info.plist`/`.gdip` 与 iOS 导出预设保持一致；导出预设启用 `SmartHomeNative` 插件、声明相机/本地网络用途与 `NSBonjourServices`。本流程只在 macOS 15 CI 上编译与打包，不运行真机测试。
