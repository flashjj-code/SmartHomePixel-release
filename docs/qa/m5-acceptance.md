# M5 iPhone 纯采集盲审验收清单

本次授权以 M2.5 `27a7bd9` 为起点。验收取 `1eed7ff` 的 M5、§4.5、§5.6，以及 `630f488` 的风格 A。审核当前代码提交时，以日志目录的 `REVISION.txt` 绑定原始测试输出、纯 Diff 和截图。

| 编号 | 验收条件 |
|---|---|
| AC-01 | iOS 从正式场景进入纯采集，房间清单有未拍、已拍好和中断续拍。无编辑操作。非 LiDAR 和权限拒绝有中文状态。界面采用暖木风格 A。 |
| AC-02 | 暂停或中断后保存房间级进度，继续采集从头拍该房间。重启后已确认房间及该房的 cm JSON、MP4 保留。 |
| AC-03 | 实时扫描阶段来自墙和门窗数。闭合并识别至少一个门或开口，或达到 360° 水平覆盖后，才允许完成。 |
| AC-04 | 单房 cm JSON 和 MP4 按 M2.5 冻结的清单和哈希校验打包。使用证书校验与签名请求上传。接收方持久保存后返回轮廓预览数据。 |
| AC-05 | 单房预览有「这个房间拍好了」「补拍」。补拍完整重拍。末房确认后显示「全部拍好了，去电脑上核对」。 |
| AC-06 | Godot iOS 插件由 `.gdip` 加静态 `.xcframework` 提供，有初始化、反初始化、相机和本地网络声明，仅 RoomPlan、Keychain、Bonjour 三类桥。 |
| AC-07 | RoomPlan 用同一 ARSession 的帧编码 720p H.264 MP4，录像最高 15fps。iOS 17+ 同批用 StructureBuilder 合并，跨会话、异常或超过 15 cm 时保留单房降级。 |
| AC-08 | Keychain 逐条按 service/account 存取，采用 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`，关闭同步。Bonjour 读取 PC TXT 并能前后台重建，权限拒绝时给出中文提示。 |
| AC-09 | 指定 Godot 4.8 运行 M5、全量单元、真渲染 UI 与 M2.5 TLS 回归，绿灯运行 stderr 为 0 字节。 |
