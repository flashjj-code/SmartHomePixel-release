# 智能家居像素风项目文档目录

> 按团队第 16 条铁律维护：本项目所有需求、计划、架构与拍板决议统一归档在本仓库 `docs/` 目录，任何新建或改动文档均须在此登记一行。

| 文档 | 一句话说明 |
|---|---|
| [qa/M7-PC-PAIRING.md](qa/M7-PC-PAIRING.md) | Windows 连接组件的后台准备与等待提示、首次防火墙询问、配对凭据与隔离验收。 |
| [REQUIREMENTS-BASELINE.md](REQUIREMENTS-BASELINE.md) | 归档经主人确认的 Q1–Q70 完整需求基线（来源于原始交接记录与 Orca Item 264，不含未批准的竞品建议）。 |
| [ARCHITECTURE-DECISIONS.md](ARCHITECTURE-DECISIONS.md) | 记录 SOP 第 3 步双盲架构规划合并统一基线与主人 2026-12-20 三项拍板决议（iPhone 纯采集模式、Godot 4 + iOS 薄 Swift 插件、双端独立米家登录与 MiHomeGateway 第 5 步前置实测）。 |
| [MIJIA-API-SPIKE-REPORT.md](MIJIA-API-SPIKE-REPORT.md) | 归档 SOP 第 5 步真实账号（4 家庭 / 15 房间 / 127 设备 / 83 model）米家协议实测结论、6s 超时与无官方 MQTT 推送证据、HA 许可/回调红线核查及实测错误码清单。 |
| [SMARTHOME-V1-PLAN.md](SMARTHOME-V1-PLAN.md) | SOP 第 6 步完整 V1 实施规格书：涵盖 M1–M7（含 M2.5）里程碑、cm 地图包与双槽位同事务持久化 Schema、PC/iPhone 职责与原型 v4 落地、Godot 4 渲染/全灭底图三层灯具与 2.5D Room-ID 零漏光光照、设备动画双一票否决红线、iOS/Win 原生插件、米家方案 A 网关规范、性能预算与防坑清单。 |
| [KNOWN-GAPS.md](KNOWN-GAPS.md) | 记录 Windows 原生 DLL、真实 DLL 故障注入与正式 GUT v9.x 的打包阶段缺口，以及当前自定义防假绿运行器。 |
| [KNOWN-GAPS.md](KNOWN-GAPS.md) | 登记 MiCredentialStore 内存替身及 R4 延期至二期性能优化。 |
| [M3 验收范围](KNOWN-GAPS.md#m3) | 主人批准引擎与完整家具美术解耦，M3 使用基础测试件验收。 |
| [开灯](art-sample/m3-living-room-night.png) / [全灭](art-sample/m3-living-room-night-off.png) | Godot 4.8 OpenGL3 生产光照 shader 实拍，包含 L 形房间、相邻房、前排高柜与两个三层灯具测试件。 |
| [原夜景参考](art-sample/reference-living-room-night.png) | 保留烘焙亮灯的原始美术参考，仅供目视对照，禁止作为运行时底图。 |
| [M4 设备动画和风格 A](qa/M4.md) | 全灭夜景、M3 逐灯遮挡与移除遮挡对照、风格 A 截图和本机 OpenGL3 回归。 |
| [M6 PC 编辑与同步](qa/M6.md) | 含 B1–B5、S2、S3 及 R1–R4 回归，附墙缝补拍截图、设备核验计时、灯具及移门证据。 |
| [qa/m5-acceptance.md](qa/m5-acceptance.md) | M5 iPhone 纯采集盲审的验收清单。 |
| [qa/m5-coverage.md](qa/m5-coverage.md) | M5 逐项验收覆盖、红绿证据与实跑边界。 |
| [qa/m5-runbook.md](qa/m5-runbook.md) | Windows 复跑和 macOS、iPhone 补验路径。 |
| [prototype/smarthome-ui-style-compare.html](prototype/smarthome-ui-style-compare.html) | 像素风 UI 视觉定稿对比页：A 暖木像素卡片 / B iOS 毛玻璃 / C 复古掌机三套风格叠在客厅定妆图上，可切昼夜、三列对照或单套沉浸，5 类组件均可交互（双击离线打开，底图读 `art-sample/`）。 |
| [design/smarthome-ui-design-v1.html](design/smarthome-ui-design-v1.html) | UI 定稿 v1：主人选定的风格 A 暖木像素卡片高保真交互页，顶部 `:root{}` 是完整设计令牌，支持昼夜切换，双击即可离线打开。 |
| [design/UI-DESIGN-TOKENS.md](design/UI-DESIGN-TOKENS.md) | 设计令牌表（白天值、夜晚值、用途）和 5 类组件视觉规范，供 Godot 4 主题 1:1 复刻。 |
| [art-sample/](art-sample/) | 客厅 HD-2D 像素定妆图（`living-room-day.png` 白天、`living-room-night.png` 夜晚，2720×1530），作为 UI 原型与定稿页的底图。 |
| [M7 iOS CI](qa/m7-ios-ci.md) | GitHub 云 macOS 上构建原生插件、arm64 模拟器引擎与无签名 iOS 导出的 workflow 说明；1.0.4 真实电脑端 6f27aa4 夹具服务、iPhone 13 Pro 全套模拟器验收、产物与验证边界（含 1.0.0–1.0.3 历史）。 |
| [M7 iPhone 房间采集修复](qa/m7-ios-ui-fix.md) | 当前 1.0.8（不再碰 ARSession.delegate，按画面停顿提示中断，结束数据两路取其一；真机待确认）；1.0.7（按成品判断闭合、任意房间可补拍、保存超时、中断恢复、清单页停相机；真机待确认）；1.0.6（拍摄时显示 RoomCaptureView、中文提示、未闭合可确认结束、诊断页；相机与识别待真机确认）；1.0.5（旧结果丢弃/取消/重新解析/扫码方向，云端连续 2 次通过）；1.0.4（电脑端基线 6f27aa4）：正式包装二维码直接解析、15 房间全区域拖动与横竖屏、多地址解析/同网段优先、去手动粘贴与死路修复、钥匙串失败错误码/本次先用、相机队列/取景框；本地真实 PC 与云端 iPhone 13 Pro 全绿证据及未验证边界。 |
| [M7-A PC 米家只读连接](qa/M7-A.md) | 记录登录、家庭设备同步、摆放保存、不保存退出、手机配对及隔离实测边界。 |
