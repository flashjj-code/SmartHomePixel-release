# 智能家居像素风项目｜V1 完整实施规格书（SMARTHOME-V1-PLAN）

> **文档状态**：SOP 第 6 步修订定稿（已闭环质量经理独立技术审稿全部 N1–N14 必改项与 S1–S10 优化建议）  
> **适用版本**：V1.0（Windows 原生 PC 唯一编辑端 + iPhone 13 Pro 独立原生 App）  
> **基准规模**：真实环境 4 家庭 / 15 房间 / 127 台米家设备 / 83 种 `model`（运行时动态拉取，不硬编码）  
> **前置定稿基线**：`cb19e18`（需求基线 + 第 3 步架构决议）、`0156687`（原型 v4 与 94/94 自测）、`5b7b4fd`（Godot 4 客厅实机样板返工版 + 定妆图）、[MIJIA-API-SPIKE-REPORT.md](MIJIA-API-SPIKE-REPORT.md)（SOP 第 5 步真实账号实测与方案 A）及设备动画双一票否决红线

---

## 1. 文档定位、大白话总览、基线索引与死红线

### 1.1 大白话总览：V1 解决什么问题、核心收益与主要风险

**V1 要解决的核心问题**：米家 App 的卡片列表在家庭和设备增多（实测 4 家庭、15 房间、127 台设备、83 种 `model`）后缺乏空间直觉，找设备慢、缺少居家氛围感；而直接做 3D 实景又在手机上发热耗电、观感杂乱。V1 用**固定斜角轻量 2.5D 像素风**把真实户型画成一张“活的像素小家”：白天气息明朗、夜晚关灯时是纯净冷蓝暗态、开哪盏灯就只在那个房间的墙体与家具表面内亮起柔和真实的暖光晕；点一下就能就近控制设备，且无需依赖任何第三方中转服务器或 Home Assistant。

**主人拿到手后的核心体验收益**：
1. **空间即控制**：iPhone 竖屏（地图 + 分房列表）与横屏（全屏地图）随手切，点房间平滑放大、点设备沿像素轮廓泛起暖色外发光并就近弹出紧凑操作卡，一眼看清关键数值（温度、湿度、空气质量、开合度、功率等）。
2. **PC 唯一编辑 + iPhone 轻量采集**：用 iPhone 13 Pro 的 LiDAR（RoomPlan）逐房间拍一遍、支持房间级断点续拍，传到 Windows PC 上核对合并、摆家具、确认新设备位置，点击「完成编辑」或主动退出编辑模式即发布新版本，iPhone 回前台自动更新；PC 关机时 iPhone 仍直连米家正常控制。
3. **双端独立安全接入米家**：PC 和 iPhone 各自独立扫码登录米家，凭据仅分条存入本机系统安全库（Windows Credential Manager / iOS Keychain），不经过第三方服务器、不打包任何 GPL 代码、不碰 Home Assistant 源码；按可见房间优先 20–30 条属性分片并发读，彻底避开实测确认的米家云端 6 秒超时上限。
4. **真机电影级像素光影与自然微动画**：房间底图由 cm 几何与像素材质程序化烘焙（`night_base` 严格全灭冷蓝暗态），每盏灯具（含控灯开关关联灯体）拆分为灭态贴图、亮态灯体与室内裁剪光照三层，关灯时灯罩与环境 0.3 秒内同步变暗；通过与主场景同 y-sort 的 2.5D Room-ID 缓冲确保跨房与前后遮挡绝对零漏光；设备专属动画看齐 `5b7b4fd` 物理衰减水准，视野外房间自动停帧省电。

**V1 最主要的 5 个技术与交付风险**：
1. **光影与特效“敷衍感”风险**：如果夜景底图烘焙了亮灯灯罩，或 2.5D 遮挡处跨房漏光，或动效做成硬边色块/假同心圆/廉价贴片，会直接毁掉像素风核心卖点 → 通过**程序化全灭底图 + `light_fixtures[]` 三层拆分 + 2.5D Room-ID 缓冲**及**真机逐项截图双一票否决门禁**锁死。
2. **127 台真实米家设备边界数据与 6s 超时风险**：实测账号存在 14 台 `.sN` 子设备、8 台 IPv6 + 1 台公网 IPv4 `localip`、3 台未分配房间设备、9 类实测错误码与 `code=1` 已受理未确认语义，且单批 50–160 条属性必撞 6s 超时 → 通过 **20–30 条分片并发读**、可见房间优先调度与完整边界兼容/状态机化解。
3. **15 房间真机显存与发热风险**：若把 `2720×1530` 定妆参考图当成单房运行时纹理直接常驻 15 间，会直接撑爆 iPhone 13 Pro 显存 → 通过**随包 ASTC 4×4 公共图集 + 地图包仅下发增量烘焙底图（常驻 6 间 RGBA8 约 24 MB）+ 视野外房间卸载**严格控制在 ≤ 180 MB VRAM。
4. **PC 编辑器崩溃、自动保存失败与云端对账撕裂风险**：编辑态同时涉及多家庭户型、家具、灯具、设备、摆位记忆与跨重启撤销栈 → 通过**按 `home_id` 隔离的唯一双槽位原子落盘（`slot_A`/`slot_B` + `ReplaceFileW`）**与**不可跨越 `UNDO_BARRIER` 防撕裂机制**彻底根治。
5. **RoomPlan 采集拼接与跨端同步稳定性风险**：多房连续扫描可能发生漂移或中断，iOS 切后台可能挂起 Bonjour → 通过**房间级断点续拍、iOS 17+ `StructureBuilder` 优先 + PC 门洞拼接降级、`ARFrame.capturedImage` + `AVAssetWriter` 异步录像**与 **M2.5 独立同步契约层**保障闭环。

---

### 1.2 前置定稿溯源表

本文全部技术决策、实测数据与交互细节均严格溯源至以下已拍板基线，下游实现不得擅自偏离：

| 溯源标识 | 来源文档 / 分支 / 提交 | 核心约束内容 | 在本文中的落地章节 |
|---|---|---|---|
| **REQ-BASE** | `docs/baseline-and-step3-arch` (`cb19e18`) [REQUIREMENTS-BASELINE.md](REQUIREMENTS-BASELINE.md) | Q1–Q70 完整需求基线：PC 唯一编辑、iPhone 13 Pro（最低 iOS 27.2.1）查看控制、双端独立米家登录、自动保存/跨重启 Undo-Redo/异常恢复、待确认设备 PC 强制确认 & iPhone 只看不控、控制失败不自动重试、Q29/Q65 视觉信息密度、日常间歇使用验收口径 | 第 1、3、4、6、7 章 |
| **ARCH-STEP3** | `docs/baseline-and-step3-arch` (`cb19e18`) [ARCHITECTURE-DECISIONS.md](ARCHITECTURE-DECISIONS.md) | ADR-01（iPhone 纯采集模式）、ADR-02（Godot 4 + iOS 薄 Swift 插件：RoomPlan / Keychain / Bonjour）、ADR-03（双端独立登录 + `MiHomeGateway`）、7 条双盲合并架构基线（cm 真值、3DGS 仅后台参考、同事务 Undo、`PlacementMemory` 等） | 第 3、4、5、6 章 |
| **PROTO-V4** | `proto/step4-v1` (`0156687`) `docs/prototype/smarthome-proto-v1.html` | 29 个关键状态与 **94/94 自测通过**：统一顶部居中 3.5s 单槽位浮条（废弃左上角常驻框）、左下角 `‹ 返回全屋` 锚点、设备像素轮廓暖色外发光、PC/iPhone 同款就近弹出紧凑操作卡（四向翻转）、待确认阻塞锁、采集核对、首次配对、异常退出恢复、**产品界面零英文** | 第 3、4、7 章 |
| **SLICE-G4** | `spike/godot4-living-room-slice` (`5b7b4fd`) `godot-slice/` + `docs/art-sample/` | Godot 4 实机样板返工版：`gl_compatibility`、`default_texture_filter=0`（Nearest）、`canvas_items`、MSDF 字体、`lighting.gdshader` 高斯指数衰减乘法提亮（`exp(-pow(d/sigma,2)*k)` + 暖琥珀 `vec3(1.0,0.48,0.16)`）；美术定妆参考图 `2720×1530`（16:9） | 第 5、7 章 |
| **MIJIA-A** | SOP 第 5 步实测报告 [MIJIA-API-SPIKE-REPORT.md](MIJIA-API-SPIKE-REPORT.md) | 真实账号 4 家庭 / 15 房间 / 127 设备 / 83 种 `model` 实测：`passToken` 超 200 天 748ms 续期、`get_devices_list` 1447ms、`prop/get` 10 条 ~190ms、50–160 条撞 6s 上限、无官方 MQTT 推送、HA 仅限非商业且回调锁死 `homeassistant.local:8123`；8 台 IPv6 + 1 台公网 IPv4 `localip`、14 台 `.sN`、3 台未分配、9 个实测错误码与 `code=1` 语义；锁定方案 A（零 GPL / 零 HA，二期预留 `LocalMiioTransport`） | 第 2、6、7、8 章 |
| **ANIM-V1** | 设备专属像素动画首版清单 | A1–A7 全选 + B1（无播放态自动降级静态）+ C1（普通开关插座纯静态变色，**控灯墙壁开关通过 `bound_fixture_ids[]` 按 A3 处理**）；4–8fps 切帧（开关灯 0.3s 平滑过渡）、视野外房间停帧、设置页保留「精简动画（纯静态模式）」 | 第 3、5、7 章 |
| **VETO-FX** | 主人补充：特效真实度一票否决红线 | 所有设备特效必须看齐 `5b7b4fd` 柔和物理衰减与真实方向感，严禁硬边缘几何块、假同心圆、廉价半透明贴片、敷衍占位；真机逐类截图核验并签核归档，未达标**一票否决** | 第 1.4、5.4、7.2、7.3 章 |
| **VETO-LIGHT** | 主人补充：全灭夜景底图与灯具三层拆分红线 | 发现 `living-room-night.png` 烘焙亮灯罩导致关灯后仍亮；强制 `night_base` 为全灯关闭冷蓝暗态，每盏 `light_fixtures[]` 灯体拆分为 `sprite_off` + `sprite_on` + `light_layer`，关灯 0.3s 内灯体与环境同步变暗；逐灯全灭对比截图核验并签核归档，未达标**一票否决** | 第 1.4、3.4、5.2、7.2、7.3 章 |

---

### 1.3 明确不做什么（V1 Non-Goals）

1. **不做局域网 miIO 直连控制**：V1 仅在 `MiHomeGateway` 下预留 `LocalMiioTransport` 抽象接口位与路由钩子，实际局域网控制二期实现。
2. **不做米家云端推送订阅**：经 [MIJIA-API-SPIKE-REPORT.md](MIJIA-API-SPIKE-REPORT.md) 实测确认方案 A 无官方 MQTT 推送接口，V1 采用可见房间优先 20–30 条分片并发轮询。
3. **不接入非米家生态**：首版仅接入米家云端（MIoT），不接 HomeKit、Matter、涂鸦、Home Assistant。
4. **不做米家场景与自动化编排**：首版仅支持单设备状态展示与参数控制，不读写米家场景/智能自动化规则。
5. **不在 iPhone 提供任何编辑功能**：iPhone 仅提供「查看控制」与「纯采集（拍房间）」；房屋/家具/灯具/设备位置编辑与撤销栈严格归属 PC 独占。
6. **不做整屋历史版本回退**：PC 仅做跨重启撤销/重做栈，不提供多快照时间轴版本库。
7. **不以 3DGS / 实景画面替代像素主控画面**：3DGS 仅在 PC 后台作为采集参考与配色辅助，算力不足自动降级为视频关键帧预览，绝不进入主控视图。
8. **不做云端多人协同与跨互联网 PC 同步**：PC ↔ iPhone 地图包同步与采集上传仅限同家庭局域网（Bonjour + 局域网安全传输）；不支持远程公网同步或多账号协同编辑。
9. **不做非 LiDAR 机型强上 RoomPlan**：无 LiDAR 硬件的 iPhone 清晰提示无法使用纯采集模式，但不影响其日常查看控制。
10. **不针对长期插电墙挂 / 副屏 7×24 常亮设计特殊架构**：性能与发热仅按日常间歇使用（单次 1–10 分钟、连续压测 30 分钟封顶）验收。
11. **不引入 C# / .NET 运行时**：引擎脚本统一采用 Godot 4 GDScript，原生能力采用 iOS `.gdip` + `.xcframework`（Swift）与 Windows C++ GDExtension。

---

### 1.4 绝不可破的八条工程死红线

| 编号 | 死红线名称 | 强制规则 | 违背后果 |
|---|---|---|---|
| **RL-01** | **法律与依赖合规红线** | 严禁打包任何 GPL/AGPL/LGPL 强传染开源库，严禁复制、参考或引用任何 Home Assistant（HA）源码；`MiHomeGateway` 须为纯原生自研薄适配层（参考 `Do1e/mijia-api` 公开 HTTP 协议交互规范自行实现）。 | 合规扫描失败，阻断发布 |
| **RL-02** | **全灭夜景底图与灯具三层拆分红线（一票否决）** | 房间夜景底图（`night_base`）必须是**全灯关闭的纯粹冷蓝暗态**，绝对禁止把任何灯具发光、亮色灯罩或环境泛光烘焙进底图；每盏 `light_fixtures[]`（含 A3 灯具及 C1 控灯开关关联灯体）必须拆分为 `sprite_off`、`sprite_on`、`light_layer` 三层，关灯时 0.3s 内灯体与环境光同步变暗。 | **验收一票否决，直接打回返工** |
| **RL-03** | **2.5D 遮挡零漏光与特效真实度红线（一票否决）** | 房间灯光必须通过 `polygon_cm` 派生多边形 + Layer3 同 y-sort **Room-ID Buffer** 逐像素裁剪在本房间墙体与家具表面内、**绝对零溢出**到相邻房间、前景遮挡物或室外留白；A1–A7、B1、C1 控灯开关全部特效必须看齐 `5b7b4fd` 柔和物理衰减与真实方向感，严禁硬边缘几何块、假同心圆、廉价半透明贴片、敷衍占位。 | **真机逐类截图验收一票否决，打回返工** |
| **RL-04** | **物理厘米（cm）唯一真值红线** | 房间多边形、墙体、门窗、家具、灯具实例、光照 `sigma`/`offset`、设备锚点与热区一律以整数厘米（`int32 cm`）为唯一持久化几何事实源；持久化 Schema 严禁出现像素裁剪多边形或屏幕 UV 比例坐标。 | 架构审稿不通过 |
| **RL-05** | **静动态分离与双槽位同事务持久化红线** | 实时设备运行状态绝不写回地图版本文件；PC 端按 `home_id` 独立隔离工作区，采用唯一**双槽位原子落盘协议（`slot_A`/`slot_B` + `ReplaceFileW` 切换 `active_pointer.json`）**，草稿、撤销栈与 `PlacementMemory` 同事务落盘，任意时刻强杀不得损毁地图包。 | 稳定性门禁阻断 |
| **RL-06** | **凭据安全与权限边界红线** | 米家登录凭据与配对密钥仅分条存入 Windows Credential Manager（`CRED_PERSIST_LOCAL_MACHINE`）与 iOS Keychain，严禁明文落盘、跨端传明文 Token、进地图包或进日志；待确认设备在 PC 确认前 iPhone 严格只看不控；控制失败立即报错、严禁自动重试。 | 安全审计阻断 |
| **RL-07** | **米家 6s 分片避坑与停帧节能红线** | `get_properties` 严格按可见房间优先、单批 20–30 条属性分片并发读以规避实测 6s 超时上限；视野外房间自动暂停全部动画切帧与特效更新；保留「精简动画（纯静态模式）」总开关。 | 性能与压测门禁阻断 |
| **RL-08** | **产品界面零英文与原型一致性红线** | 面向用户的全部正式 UI（含弹窗、浮条、菜单、操作卡、采集引导、首次无地图引导）必须为自然中文（除数字/单位外零英文，对齐 `0156687` 自测规则）；所有非阻塞提示统一顶部居中 3.5s 单槽位浮条，绝不遮挡左下角「‹ 返回全屋」。 | 交互验收不通过 |

---

## 2. 分阶段开发里程碑（M1–M7，含独立 M2.5）

### 2.1 无环里程碑依赖图（DAG）

将「局域网配对与同步协议 + 采集包格式冻结 + PC 最小同步服务」前置独立拆为 **M2.5**，彻底解开 M5（iPhone）与 M6（PC 编辑器）之间的双向等待环：M5 与 M6 各自仅单向依赖 M2.5，开发与验收可完全并行推进。

```mermaid
flowchart LR
    M1["M1: 工程骨架 / cm Schema / 双槽位存储"] --> M2["M2: MiHomeGateway 与双端独立鉴权"]
    M1 --> M25["M2.5: 配对与同步协议 / 采集格式 / PC最小同步服务"]
    M1 --> M3["M3: Godot 4 程序化烘焙 / 三层灯具 / 2.5D Room-ID 光照"]
    M3 --> M4["M4: 设备专属像素动画引擎 A1-A7 / B1 / C1"]
    M2 --> M5["M5: iPhone 查看控制 + Swift 插件与纯采集"]
    M25 --> M5
    M4 --> M5
    M2 --> M6["M6: PC 唯一编辑器 / 核对 / 发布同步"]
    M25 --> M6
    M4 --> M6
    M5 --> M7["M7: 真机全量联调 / 双红线截图签核 / 压测合规"]
    M6 --> M7
```

---

### 2.2 分阶段详细定义

> **自动化测试框架与渲染验证铁律**：
> - 纯逻辑/数据/协议单元测试统一采用 **GUT（Godot Unit Test v9.x）**，测试目录 `app/tests/unit/<milestone>/`，可使用 `--headless` 执行；
> - 任何涉及渲染输出、光照零溢出、2.5D 遮挡像素差分、帧序列截图与 UI 交互的验证**严禁使用 `--headless`**，必须使用真实渲染器进程执行（Windows/桌面端 `godot --path app --rendering-driver opengl3 ...`）并通过 `Viewport.get_texture().get_image()` 落盘比对。

#### M1｜工程骨架、cm 地图包 Schema 与双槽位同事务持久化内核
- **阶段目标与负责端**：搭建 Godot 4 跨端仓库目录骨架、集成 GUT v9.x、锁定引擎配置与导出模板；实现纯 cm 真值地图包（含 `light_fixtures[]`、持久化层零像素裁剪坐标）与 `manifest.json` 校验、按 `home_id` 隔离的 PC 双槽位同事务存储、`PlacementMemory` 与带 `UNDO_BARRIER` 的撤销/重做栈。（负责端：共享核心 + Windows C++ GDExtension 存储适配）
- **前置门禁（Entry Gate）**：本规格书经质量经理复审通过并获主人批准；锁定精确 Godot 4.x patch 版本写入 `godot-version.txt`。
- **具体改动与交付物**：
  - `app/project.godot`（锁定 `gl_compatibility`、`default_texture_filter=0`、`canvas_items`、MSDF 字体）
  - `app/addons/gut/`（GUT v9.x 自动化测试框架）
  - `app/core/schema/`：`map_package_schema.gd`、`schema_validator.gd`、`coord_transform.gd`（cm ↔ 世界逻辑坐标 & 2.5D 确定性投影）
  - `app/core/storage/`：`dual_slot_store.gd`（`slot_A`/`slot_B` + `active_pointer.json` 原子替换）、`undo_stack.gd`（含 `UNDO_BARRIER` 与失效补丁跳过）、`placement_memory.gd`
  - `native/win_platform/`（C++ GDExtension：封装 Win32 `ReplaceFileW`、`FlushFileBuffers` 与 `CredWriteW/CredReadW/CredDeleteW`）
  - `app/tests/unit/m1/`（GUT 单测套）
- **可运行验收标准（Exit Gate）**：
  - 运行 `godot --headless --path app -s addons/gut/gut_cmdln.gd -gdir=res://tests/unit/m1 -gexit -gjunit_xml_file=artifacts/verify/m1_junit.xml`，要求 `0 failures`、`0 errors`。
  - 故障注入脚本 `python tools/fault_inject_dual_slot.py --runs=50`：在写入非活动槽位及切换指针前后随机强杀进程 50 次，重启校验 50/50 自动加载健康槽位并修复 `active_pointer.json`，地图与撤销栈 100% 一致，0 损坏。
- **本阶段风险与回退方案**：
  - 风险：Windows 防病毒软件短暂占用 `active_pointer.json` 导致 `ReplaceFileW` 返回共享冲突。
  - 回退/防坑：C++ GDExtension 内置 3 次退避重试（50ms / 150ms / 300ms），仍失败则保持旧槽位不动并在 UI 提示「没保存上，改动还在 [重试]」并提供应急导出。

#### M2｜`MiHomeGateway` 米家协议适配层与双端独立鉴权（方案 A）
- **阶段目标与负责端**：按 [MIJIA-API-SPIKE-REPORT.md](MIJIA-API-SPIKE-REPORT.md) 方案 A 纯原生实现 `MiHomeGateway`、`CloudMiotTransport`、扫码登录流、RC4/SHA1/Nonce 加解密、按 `model` 本地 Spec 缓存（83 种实测型号）、20–30 条分片并发轮询器、4 类真实边界数据兼容、9 个实测错误码映射及 `code=1` 差异化核验状态机；预留 `LocalMiioTransport` 接口位。（负责端：共享核心 + Windows C++ 凭据插件）
- **前置门禁（Entry Gate）**：M1 目录骨架、GUT 测试套件与事件总线就绪。
- **具体改动与交付物**：
  - `app/core/mijia/mihome_gateway.gd`、`transport_interface.gd`、`cloud_miot_transport.gd`、`local_miio_transport_stub.gd`
  - `app/core/mijia/miot_crypto.gd`（含完整 RC4 跳过 1024 字节 keystream & SHA1 签名实现）
  - `app/core/mijia/qr_auth_flow.gd`、`poll_scheduler.gd`、`spec_cache.gd`、`device_normalizer.gd`
  - `app/core/mijia/reconcile_service.gd`（云端对账不可撤销事务 + `UNDO_BARRIER` + 自动发布触发）
  - `app/tests/unit/m2/`（GUT 单测：3 组离线 RC4/SHA1 测试向量、`.sN`/IPv6 & 公网 `localip`/未分配房间、9 个错误码、`code=0` 与 `code=1` 差异化读回窗口、6s 熔断降批、失败 0 次自动重试）
- **可运行验收标准（Exit Gate）**：
  - 运行 `godot --headless --path app -s addons/gut/gut_cmdln.gd -gdir=res://tests/unit/m2 -gexit -gjunit_xml_file=artifacts/verify/m2_junit.xml` 全部通过（`0 failures`）。
  - 真实账号联调脚本 `godot --headless --path app --script res://tools/verify_mijia_live.gd -- --report=artifacts/verify/m2_live.json`：独立扫码登录、分条写入 Windows Credential Manager（`CRED_PERSIST_LOCAL_MACHINE`）、拉取 4 家庭 / 15 房间 / 127 设备 / 83 种 `model`、单批 `prop/get` 严格 20–30 条且 0 次 6s 整包超时、人工注错确认 0 次后台写重试。
  - 运行合规扫描 `python tools/audit_licenses.py --out=artifacts/verify/license_audit.json`：GPL/AGPL/LGPL 命中数为 `0`，Home Assistant 源码引用数为 `0`。
- **本阶段风险与回退方案**：
  - 风险：高延迟子设备在 24 条批次中接近 6s 超时。
  - 回退/防坑：触发 5.5s 预警/6.0s 硬超时后自动降批至 20 条，并将连续 2 次超时的慢速设备隔离至独立慢速批次。

#### M2.5｜局域网配对与同步协议、采集格式冻结与 PC 最小同步服务
- **阶段目标与负责端**：把跨端协同契约前置沉淀为独立可测基础设施——冻结首次配对认证协议（确定性 6 位核对短码 + HMAC-SHA256 挑战-响应 + 二维码携带完整自签 ECDSA P-256 证书）、纯 TLS 局域网安全传输协议（仅保留 TLS，由 Godot `TLSOptions.client(自签证书)` 校验）、RoomPlan 采集包 JSON 协议、地图包 `manifest.json` 校验契约，并交付无 GUI 的 **PC 最小同步服务**（mDNS 广播、配对签发、采集包接收落盘、版本快照分发），使 M5 与 M6 彻底解耦并行。（负责端：共享网络核心 + Windows 局域网服务）
- **前置门禁（Entry Gate）**：M1 `manifest.json` 与 `home_id` 多家庭目录 Schema 冻结。
- **具体改动与交付物**：
  - `app/core/sync/pair_protocol.gd`（基于 `challenge + cert_fp + client_nonce` 确定性推导 6 位核对短码 + HMAC-SHA256 挑战-响应 + 长期 `lan_bind_token` 签发）
  - `app/core/sync/lan_transport_tls.gd`（PC 自签 P-256 证书生成、二维码 DER Base64 封装与客户端 `TLSOptions.client(自签证书)` 校验；纯 TLS 通道，无明文或自定义降级加密）
  - `app/core/sync/capture_package_schema.gd`（冻结 iPhone 上传至 PC 的单房/合并 cm JSON + MP4 元数据契约）
  - `app/platform/windows/pc_minimal_sync_server.gd`（mDNS `_smarthome._tcp` 广播、配对接口、采集包分块接收、按 `home_id` 分发 `published/homes/<home_id>/v<N>/`）
  - `app/tests/unit/m25/`（GUT 契约测试：配对短码一致性/错码拒签、伪造自签证书 TLS 拒绝、`manifest.json` 字节数/哈希篡改整包拒收、模拟采集包上传落盘、多家庭 `map_version` 独立查询）
- **可运行验收标准（Exit Gate）**：
  - **M2.5 Day 1 首日硬门禁**：在 M2.5 第一天必须完成 **`TLSOptions.client(自签 P-256 证书)` 真机/局域网连通与伪造证书拒绝的最小验证**（输出 `artifacts/verify/m25_day1_tls_verify.json`，确认合法证书握手通过、篡改证书连接被拒）。
  - 运行 `godot --headless --path app -s addons/gut/gut_cmdln.gd -gdir=res://tests/unit/m25 -gexit -gjunit_xml_file=artifacts/verify/m25_junit.xml` 全部通过（`0 failures`）。
  - 独立运行 `godot --headless --path app --script res://tools/run_minimal_sync_server.gd -- --port=48271` 配合模拟客户端完成端到端配对、下载地图包与上传模拟采集包校验，输出 `artifacts/verify/m25_sync_e2e.json` 全项 `PASS`。
- **本阶段风险与回退方案**：
  - 风险：Windows 防火墙默认阻止入站 TCP 端口或 UDP 5353 mDNS 广播。
  - 回退/防坑：安装包阶段注册入站放行规则；运行期启动自检端口监听状态，被拦截时在配对窗口输出明确中文排查指引。

#### M3｜Godot 4 程序化底图烘焙、三层灯具与 2.5D Room-ID 零漏光光照管线
- **阶段目标与负责端**：实现基于 cm 几何 + 材质瓦片 + 静态家具的程序化房间底图烘焙（产出 `day_base` 与全灭 `night_base`）、`light_fixtures[]` 三层灯具控制器（0.3s 同步明暗过渡）、由 `polygon_cm` 动态派生裁剪多边形 + Layer3 同 y-sort **Room-ID Buffer** 的 15 房间 2.5D 零漏光光照 Shader（参数全 `cm` 化）、选中设备轮廓暖色外发光与 ASTC/按需常驻 VRAM 管理。（负责端：渲染与 Shader 团队 + 美术材质/灯具资产）
- **前置门禁（Entry Gate）**：M1 Schema（含 `light_fixtures[]` 与 `cm` 光照参数）定稿；美术交付基础地板/墙面瓦片集与至少 3 个相邻/前后遮挡测试房间（含 1 个 L 形凹多边形房间）的独立三层灯具资产（`sprite_off` / `sprite_on` / `light_profile`）。
- **具体改动与交付物**：
  - `app/render/room_base_baker.gd`（按脏房间增量程序化烘焙 `day_base` 与全灭 `night_base` + 瓦片图集管理）
  - `app/render/vram_room_streamer.gd`（可见房间 + 相邻 1 跳预取常驻，2 跳外卸载，iOS ASTC 4×4 压缩导入配置）
  - `app/render/room_id_buffer_pass.gd`（由 `polygon_cm`/墙厚/层高动态派生底图多边形 + Layer3 立体精灵同 y-sort 输出 `FORMAT_R8` Room-ID Buffer）
  - `app/render/shaders/room_lighting.gdshader`（采样 Room-ID Buffer，世界逻辑 cm 坐标高斯指数衰减 + 线段灯带衰减 + 暖琥珀乘法提亮）
  - `app/render/shaders/device_outline_glow.gdshader`（选中设备像素轮廓暖色外发光 `#FFB43A`）
  - `app/render/light_fixture_node.gd`（三层灯具与 C1 `bound_fixture_ids[]` 驱动，0.3s 同步明暗过渡）
  - `app/tools/asset_validator.py` & `app/tools/verify_render_lighting.gd`（真实渲染器像素差分验证脚本）
- **可运行验收标准（Exit Gate）**：
  - 运行 `python app/tools/asset_validator.py --assets=app/assets --out=artifacts/verify/m3_asset_audit.json` 返回 Exit Code `0`（确认全灭底图 0 违禁亮斑、所有灯具三层资产齐备）。
  - 使用**真实渲染器**执行 `godot --path app --rendering-driver opengl3 --script res://tools/verify_render_lighting.gd -- --out=artifacts/verify/m3_lighting`（脚本捕获 `Viewport.get_texture().get_image()` 并输出对比 PNG 与 `report.json`）：
    - 相邻两房（含凹多边形）开/关灯差分检测：隔壁房间与室外留白像素暖光增量 `ΔRGB == 0`（`leak_pixels == 0`）；
    - **前后 2.5D 遮挡专项用例**：后排房间 A 全开灯、前排房间 B 关灯且 B 的高墙/高柜在 2.5D 投影上覆盖 A 的部分区域，前排遮挡物与房间 B 像素暖光增量严格为 `0`（`occluder_leak_pixels == 0`）；
    - 逐灯关灯 0.3s 后截图差分：与纯全灭态参考图最大像素差 `max_delta_rgb == 0`。
  - **ASTC 压缩画质核验**：输出「ASTC 4×4 压缩公共图集 vs 原始 PNG」像素硬边 1:1 及 4× 放大对比截图至 `artifacts/verify/m3_astc_compare/`，人工核验无像素边缘糊化或明显块效应。
  - **样板回归目视对照**：用正式全屋渲染管线渲染基准客厅（`900×700 cm`），输出夜景开灯截图并与 `5b7b4fd` 中的 `docs/art-sample/godot-slice-night.png` 做目视对照核验，确认椭圆暖光晕比例、衰减柔和度与灯带贴墙观感完全看齐样板。
- **本阶段风险与回退方案**：
  - 风险：独立 `SubViewport` 输出 Room-ID Buffer 在动态更新帧增加额外 Draw Call。
  - 回退/防坑：仅渲染视口内可见房间并合批静态墙体/家具，已将动态更新帧镜像世界开销全额计入总 Draw Call 预算（iPhone 13 Pro 静止帧 ≤ 90 / 动态帧 ≤ 145）；相机静止且可见动态精灵无位移/形变时跳过重绘。

#### M4｜设备专属像素动画引擎（A1–A7 / B1 / C1 控灯开关）与精简模式
- **阶段目标与负责端**：实现全品类设备专属像素动画（A1–A7、B1 含无播放态自动降级静态、C1 普通纯静态 & 控灯开关通过 `bound_fixture_ids[]` 驱动 A3 光晕）、4–8fps 切帧调度、视野外房间自动停帧与设置页「精简动画（纯静态模式）」总开关。（负责端：渲染特效 + 美术动画）
- **前置门禁（Entry Gate）**：M3 真实渲染器零漏光与三层灯具验收通过。
- **具体改动与交付物**：
  - `app/render/anim/device_fx_manager.gd`（4–8fps 全局时钟、视口 AABB 房间剔除停帧、精简模式开关）
  - `app/render/anim/fx_ac_airflow.gd`（A1）、`fx_air_stream.gd`（A2）、`fx_curtain.gd`（A4）、`fx_appliance_micro.gd`（A5）、`fx_tv_screen.gd`（A6）、`fx_security_pulse.gd`（A7）、`fx_speaker_notes.gd`（B1）、`fx_switch_router.gd`（C1 → `bound_fixture_ids[]` 路由至 A3）
  - `app/tools/verify_render_fx.gd`（真实渲染器逐品类输出动态帧序列 PNG 与停帧/精简模式指标报告）
- **可运行验收标准（Exit Gate）**：
  - 使用**真实渲染器**执行 `godot --path app --rendering-driver opengl3 --script res://tools/verify_render_fx.gd -- --out=artifacts/verify/m4_fx`：
    - 输出 A1–A7、B1（播放态 + 无播放态降级）、C1（普通插座 + 控灯单键多灯）全部序列帧 PNG 至 `artifacts/verify/m4_fx/`；
    - 报告断言：视野外房间 `active_fx_nodes == 0` 且 `fx_cpu_ms == 0.0`；开启精简模式后非静态帧切换次数为 `0`；
    - 视觉初审确认 0 处硬边几何块、0 处假同心圆、0 处廉价贴片。
- **本阶段风险与回退方案**：
  - 风险：部分小爱音箱无 `playing-state` 属性或状态滞后。
  - 回退/防坑：严格按 Spec 探测，缺失可读播放态属性或读回非 `playing` 时强制静默降级为静态，绝不伪造音符。

#### M5｜iPhone 查看控制模式 + 薄 Swift 插件（`.gdip` + `.xcframework`）与纯采集模式
- **阶段目标与负责端**：1:1 落地原型 v4 的 iPhone 查看控制（含竖横屏、首次安装无地图空状态引导、`FileManager.replaceItemAt` 原子切换地图包），交付独立解耦的 `CaptureSessionState` 纯采集模式与 iOS 薄 Swift 插件（RoomPlan / Keychain / Bonjour）；联调与验收直接对接 **M2.5 PC 最小同步服务**，不依赖 M6 GUI。（负责端：iOS Swift 插件 + Godot 移动端 UI）
- **前置门禁（Entry Gate）**：M2、M2.5、M4 各自 Exit Gate 通过；配备真机 **iPhone 13 Pro（iOS 27.2.1+）** 与 Xcode 签名环境。
- **具体改动与交付物**：
  - `ios/plugins/SmartHomeNative/`（Swift 源码编译为 `SmartHomeNative.xcframework` + 插件配置 `SmartHomeNative.gdip`）：
    - `RoomPlanBridge.swift`（LiDAR 探测、房间级断点续拍、iOS 17+ 共享 `ARSession` + `RoomPlan.StructureBuilder` 合并 & 单房 cm JSON 降级导出、`ARFrame.capturedImage` + `AVAssetWriter` 异步录像、阶段性状态回调）
    - `KeychainBridge.swift`（分条安全读写米家凭据与 `lan_bind_token`）
    - `BonjourBridge.swift`（`NWBrowser` 发现与前后台自动重建）
  - `app/ui/phone/`：竖横屏查看控制、首次安装无地图空状态引导、房间放大与左下角 `‹ 返回全屋`、四向翻转就近操作卡、统一顶部居中 3.5s 单槽位浮条、「更多」菜单、首次配对核对页
  - `app/ui/capture/`：独立 `CaptureSessionState` 纯采集界面（房间状态列表、阶段性扫描文案、房间级中断续拍、上传至 M2.5 服务、单房预览确认/补拍，0 编辑入口）
  - `app/tests/ui/phone/`（GUT UI 自动化测试）
- **可运行验收标准（Exit Gate）**：
  - 桌面端真渲染器运行 `godot --path app --rendering-driver opengl3 -s addons/gut/gut_cmdln.gd -gdir=res://tests/ui/phone -gexit -gjunit_xml_file=artifacts/verify/m5_ui_junit.xml` 全部通过（涵盖原型 v4 移动端用例、首次无地图空状态、零英文校验）。
  - iPhone 13 Pro 真机对接 M2.5 最小同步服务实测：完成首次配对、下载并 `replaceItemAt` 原子应用地图包、断网/旧地图/PC 关机 3.5s 浮条不遮挡 `‹ 返回全屋`；完成 2 个真实房间扫描（含中途暂停房间级续拍、无相机独占冲突同步录像 MP4、`StructureBuilder` 合并及强制降级单房导出分支测试）并成功上传至 M2.5 服务。
  - 非 LiDAR 机型/模拟器实测：进入采集模式清晰中文退化提示，不崩溃，查看控制 100% 正常。
- **本阶段风险与回退方案**：
  - 风险：iOS 切后台导致 `NWBrowser` 挂起或本地网络权限被拒。
  - 回退/防坑：`applicationDidBecomeActive` 自动重建 `NWBrowser`；权限被拒弹明确中文设置指引，不影响直连米家控制。

#### M6｜PC 唯一编辑器（采集核对 / `PlacementMemory` / 待确认阻塞 / Undo-Redo / 发布同步）
- **阶段目标与负责端**：落地 Windows PC 默认使用模式（同款就近操作卡）与唯一编辑模式全套能力：接入 **M2.5 PC 最小同步服务**完成采集包接收、门洞配对人工拼接（降级路径）、3DGS 后台辅助预览（显存 < 4GB 自动降级视频关键帧）、采集核对向导、户型/门窗/家具/`light_fixtures[]`/设备编辑、C1 开关绑定 `bound_fixture_ids[]`、待确认设备阻塞锁（含未分配选房/确认不入 Undo/换房对账/全清自动发布）、主动退出编辑发布与异常恢复弹窗。（负责端：PC UI/交互 + Windows C++ 平台适配）
- **前置门禁（Entry Gate）**：M2、M2.5、M4 各自 Exit Gate 通过（**完全不依赖 M5**）。
- **具体改动与交付物**：
  - `app/ui/pc/pc_use_mode.gd`（默认使用模式：家庭切换、左侧分房列表、全屋地图、就近操作卡、`N 个房间待核对` 入口）
  - `app/ui/pc/pc_editor_mode.gd`（左侧结构树、四边手柄调房、家具/门窗/`light_fixtures[]` 编辑、C1 开关多灯绑定、快捷键、脏房间增量烘焙触发、完成编辑/主动退出编辑发布）
  - `app/ui/pc/pending_blocker.gd`（强制阻塞弹窗、未分配设备先选目标房间引导、放置确认不进 Undo、全清自动递增 `map_version` 发布）
  - `app/ui/pc/capture_review_wizard.gd`（采集结果核对 + 单房降级门洞拼接引导 + 后台 3DGS/关键帧降级预览）
  - `app/tests/ui/pc/`（GUT UI 自动化测试，使用 M2.5 模拟采集包夹具独立验收，零反向依赖 M5）
- **可运行验收标准（Exit Gate）**：
  - 真实渲染器运行 `godot --path app --rendering-driver opengl3 -s addons/gut/gut_cmdln.gd -gdir=res://tests/ui/pc -gexit -gjunit_xml_file=artifacts/verify/m6_ui_junit.xml` 全部通过（覆盖原型 v4 全部 PC 用例、N9 云端对账 `UNDO_BARRIER`、N13 全部 4 个待确认边界、S10 主动退出编辑触发发布、自动保存失败退出弹窗、异常恢复弹窗、零英文校验）。
  - 对接 M2.5 最小同步服务实测：接收模拟多房采集包与单房降级包完成核对拼接、脏房间增量烘焙出全灭 `night_base`、`map_version` 仅按当前 `home_id` 递增发布。
- **本阶段风险与回退方案**：
  - 风险：无独显办公 PC 运行 3DGS 预览卡死主线程。
  - 回退/防坑：独立子进程运行并在启动前检测 VRAM；VRAM < 4GB 或集显直接自动降级为视频关键帧预览，子进程异常退出不影响主编辑器。

#### M7｜真机全量联调、双一票否决截图签核终验、性能压测与合规审计
- **阶段目标与负责端**：在真实 **4 家庭 / 15 房间 / 127 设备 / 83 种 `model`** 环境下完成 PC ↔ iPhone 13 Pro 端到端闭环联调，执行**全灭底图与逐灯关灯全暗核验（一票否决）**、**全品类设备特效真机逐项截图核验（一票否决）**、2.5D 遮挡零漏光终验、30 分钟定量性能压测与最终合规审计，并归档标准人工签核表。（负责端：全员联调 + 质量经理独立验收）
- **前置门禁（Entry Gate）**：M5、M6 各自 Exit Gate 100% 绿灯。
- **具体改动与交付物**：
  - GUT 全量端到端测试报告（`artifacts/verify/m7_e2e_junit.xml`）
  - 渲染差分与零漏光终验报告（`artifacts/verify/m7_render_audit/`）
  - 一票否决项真机截图包与人工签核表归档：`docs/qa/v1-signoff-<YYYYMMDD>-<sha>.md`
  - Xcode Instruments & Windows Profiler 30 分钟定量性能压测报告
  - 第三方依赖 SBOM 与零 GPL / 零 HA 审计报告
- **可运行验收标准（Exit Gate）**：第 7.2 节全部 9 大类门禁（含 `V1-ACC-04` 与 `V1-ACC-05` 签核通过）100% 达标，无 P0/P1 遗留缺陷。
- **本阶段风险与回退方案**：
  - 风险：任意一类特效或任意一盏灯真机截图未通过一票否决审查。
  - 回退/防坑：立即冻结发版，按缺陷归属回退至 M3/M4 专项返工并重走完整真机截图签核流程，严禁带病放行。

---

## 3. 完整数据模型、地图包 Schema 与双槽位同事务持久化

### 3.1 目录结构与多家庭完全隔离（按 `home_id` 隔离）

PC 端按 **`home_id`** 为每个家庭划分完全独立的工作区与发布目录，确保 4 个家庭之间的草稿、双槽位原子提交、撤销栈、`PlacementMemory` 与 `map_version` 彻底隔离、互不干扰：

```text
# Windows PC 本地数据根：%LOCALAPPDATA%/SmartHomePixel/
SmartHomePixel/
├── workspace/
│   └── homes/
│       └── <home_id>/                          # 每个家庭独立隔离（支持 4+ 家庭）
│           ├── .editor.lock                    # 进程存活锁（异常退出检测）
│           ├── active_pointer.json             # 唯一原子切换指针（Windows ReplaceFileW 目标）
│           ├── slot_A/                         # 双槽位 A（完整自包含一致快照）
│           │   ├── slot_manifest.json          # 槽位版本号、提交时间、本槽全部文件 bytes + sha256
│           │   ├── house.json                  # 楼层/房间多边形/墙体/门窗（纯 cm，无 px 字段）
│           │   ├── furniture.json              # 家具实例（cm）
│           │   ├── light_fixtures.json         # 灯具实例数组（cm + 光照 cm 参数）
│           │   ├── devices.json                # 米家设备、热区、fixture_id / bound_fixture_ids[]
│           │   ├── undo_stack.json             # 跨重启撤销/重做栈（含 UNDO_BARRIER）
│           │   └── placement_memory.json       # 该家庭历史设备摆位记忆
│           ├── slot_B/                         # 双槽位 B（与 slot_A 结构完全一致）
│           │   └── ...
│           ├── baked_bases/                    # 程序化烘焙缓存（按脏房间增量更新）
│           │   └── <room_id>/
│           │       ├── day_base.png
│           │       └── night_base.png          # 强制全灭冷蓝暗态（零烘焙亮灯）
│           └── captures/                       # M2.5 同步服务接收的 RoomPlan 原始包
│               └── <capture_session_id>/
│                   ├── capture_bundle.json     # 合并或单房 cm 真值几何
│                   ├── <room_id>.mp4           # ARFrame.capturedImage 异步录制视频
│                   └── preview_cache/          # 3DGS 或降级关键帧缓存
├── published/
│   └── homes/
│       └── <home_id>/
│           └── v<map_version>/                 # 按 home_id 独立单调递增，分发给 iPhone 的唯一来源
│               ├── manifest.json               # 逐文件精确 path / sha256 / bytes
│               ├── house.json
│               ├── furniture.json
│               ├── light_fixtures.json
│               ├── devices.json
│               ├── assets_catalog.json         # 仅含增量烘焙底图路径与随 App 包公共资产 ID 引用
│               └── assets/
│                   └── rooms/<room_id>/        # 地图包仅下发增量烘焙底图（RGBA8 PNG），不再携带公共图集
│                       ├── day_base.png
│                       └── night_base.png
└── cache/
    ├── miot_specs/<model_hash>.json            # 83 种 model 的 MIoT Spec 缓存
    └── logs/                                   # 脱敏运行日志（严禁输出任何 Token/密钥）

# iPhone 本地沙盒：Application Support/SmartHomePixel/
SmartHomePixel/
├── synced_maps/
│   ├── active/<home_id>/                       # 当前生效的已校验地图包
│   ├── staging/<home_id>_v<N>/                 # 下载与校验暂存区（校验通过后 replaceItemAt 切换）
│   └── previous_good/<home_id>/                # 上一可用旧地图（同步失败自动保留）
├── capture_queue/<home_id>/                    # 房间级断点续拍队列（已拍好房间持久保留）
└── cache/miot_specs/
# 注：米家凭据与局域网配对令牌绝不落入上述目录，仅分条存入 Windows Credential Manager / iOS Keychain。
```

---

### 3.2 版本号、迁移与静动态分离规则

- **`schema_version`**（语义化版本字符串，V1 锁定 `"1.0.0"`）：主版本不兼容时拒载并提示升级；次版本向后兼容，由加载器执行幂等前向迁移。
- **`map_version`**（单调递增 `uint32`，**按单个 `home_id` 独立维护**）：仅在以下 3 种确定事件发生时递增 `+1` 并写入 `published/homes/<home_id>/v<map_version>/` 触发同步（PC 每个家庭维护显式状态守卫标记 **`has_unpublished_user_edits: bool`**，凡用户执行过户型/家具/灯具/设备编辑自动保存即置 `true`，发布完成后清 `false`）：
  1. PC 用户在编辑模式点击「完成编辑」且存在已保存未发布变更（发布并清零 `has_unpublished_user_edits`）；
  2. **PC 用户主动退出编辑模式**（如切家庭前确认退出、返回使用模式或关闭窗口确认保存退出）且存在已保存未发布变更（发布并清零 `has_unpublished_user_edits`）；
  3. **系统级改动自动发布（严格受 `has_unpublished_user_edits` 守卫）**：
     - **仅当 `has_unpublished_user_edits == false`（当前家庭没有未发布的用户编辑草稿）时**，待确认设备队列全部确认完成或云端对账通过 `PlacementMemory` 自动复原完所有设备后，系统立即自动递增该家庭 `map_version` 并触发发布同步；
     - **当 `has_unpublished_user_edits == true`（存在已保存但未发布的用户编辑）时**，严禁提前自动发布（避免把半成品编辑草稿带到 iPhone），系统改动必须推迟到本次编辑会话结束（用户点击「完成编辑」或「主动退出编辑模式」）时一并合并发布。
- **静动态严格分离不变量**：`devices.json` 绝不持久化任何 `on/off`、`temperature`、`brightness`、`online` 等实时状态字段；所有实时状态仅存运行态内存表 `DeviceRuntimeStore`。

---

### 3.3 空间坐标系与 cm ↔ 逻辑世界坐标确定性投影

1. **物理真值唯一坐标系**：
   - 全局右手平面坐标系，单位强制为**整数厘米（`int32 cm`）**：`x_cm`（东/右）、`y_cm`（南/下）、`z_cm`（离地高度，地板 `0`，天花板默认 `280`）。
   - 房间顶点、墙体、门窗、家具、灯具实例、光照 `sigma_cm`/`offset_cm`、设备锚点与热区一律以整数 `cm` 存储；编辑拖拽默认吸附步长 `5 cm`（按住 `Alt` 可精细至 `1 cm`）。
2. **2.5D 确定性投影与像素对齐**：
   - 固定 2:1 等距逻辑投影常数：`ISO_X_PER_CM = 0.50`、`ISO_Y_PER_CM = 0.25`、`ISO_Z_PER_CM = 0.50`（对应 `1 逻辑像素 = 2 cm` 水平跨度，保证任意 cm 坐标经纯函数 `cm_to_world_px(x_cm, y_cm, z_cm)` 确定性映射到唯一逻辑坐标，绝不落盘任何派生像素坐标）。
   - **杜绝亚像素模糊**：所有 Sprite 在逻辑像素空间 `round()` 对齐，渲染管线全程 `NEAREST`（`default_texture_filter=0`），禁用 Mipmap。

---

### 3.4 核心实体 JSON Schema

#### (1) `manifest.json`（逐文件精确路径、SHA-256 与字节数）
```json
{
  "schema_version": "1.0.0",
  "home_id": "home_8821094",
  "home_name": "我的家",
  "map_version": 8,
  "published_at_utc": "2026-12-20T12:31:00Z",
  "publisher_device_id": "pc-win-7f9a",
  "total_rooms": 6,
  "total_furniture": 18,
  "total_light_fixtures": 9,
  "total_devices": 32,
  "files": [
    { "path": "house.json", "sha256": "e3b0c442...", "bytes": 4821 },
    { "path": "furniture.json", "sha256": "9f86d081...", "bytes": 6104 },
    { "path": "light_fixtures.json", "sha256": "4b227777...", "bytes": 3290 },
    { "path": "devices.json", "sha256": "5feceb66...", "bytes": 9412 },
    { "path": "assets_catalog.json", "sha256": "6b86b273...", "bytes": 5120 },
    { "path": "assets/rooms/room_living/day_base.png", "sha256": "d4735e3a...", "bytes": 184320 },
    { "path": "assets/rooms/room_living/night_base.png", "sha256": "4e074085...", "bytes": 142110 }
  ]
}
```
- **强校验不变量**：接收端必须遍历 `files[]` 校验每一个文件存在、**实际文件字节数 `== bytes`**、**实际 `SHA-256 == sha256`**，且目录中不存在未在清单登记的额外脏文件；任意 1 项不匹配则**整包拒收**并丢弃 `staging/`。

#### (2) `house.json`（纯 cm 几何，持久化层零像素裁剪坐标）
```json
{
  "schema_version": "1.0.0",
  "home_id": "home_8821094",
  "home_name": "我的家",
  "floors": [
    {
      "floor_id": "floor_1",
      "name": "一层",
      "elevation_cm": 0,
      "bounds_cm": { "min_x": 0, "min_y": 0, "max_x": 1600, "max_y": 1200 },
      "rooms": [
        {
          "room_id": "room_living",
          "mijia_room_id": "123456789",
          "room_mask_id": 1,
          "name": "客厅",
          "floor_material": "wood_warm",
          "wall_material": "plaster_cream",
          "ceiling_height_cm": 280,
          "polygon_cm": [[0, 0], [900, 0], [900, 700], [0, 700]],
          "pending_tray_rect_cm": { "x": 30, "y": 585, "w": 220, "h": 90 },
          "capture_status": "reviewed"
        }
      ],
      "walls": [
        {
          "wall_id": "w_01",
          "start_cm": [0, 0],
          "end_cm": [900, 0],
          "thickness_cm": 22,
          "height_cm": 280,
          "role": "back_exterior",
          "adjacent_room_ids": ["room_living"]
        }
      ],
      "openings": [
        {
          "opening_id": "dr_01",
          "kind": "door",
          "wall_id": "w_02",
          "origin_cm": [900, 200],
          "axis": "y",
          "width_cm": 100,
          "height_cm": 210,
          "sill_height_cm": 0,
          "connects_room_ids": ["room_living", "room_kitchen"]
        },
        {
          "opening_id": "wn_01",
          "kind": "window",
          "wall_id": "w_01",
          "origin_cm": [200, 0],
          "axis": "x",
          "width_cm": 300,
          "height_cm": 160,
          "sill_height_cm": 80,
          "connects_room_ids": ["room_living"]
        }
      ]
    }
  ]
}
```
- **裁剪多边形内存派生约束**：持久化 `house.json` **不包含任何像素坐标字段**；地图加载或房间编辑变更后，由 `room_id_buffer_pass.gd` 根据该房间的 `polygon_cm`、关联 `walls[*].thickness_cm` 与 `ceiling_height_cm`，通过确定性 2.5D 投影公式在内存实时派生房间封闭裁剪多边形（仅内存缓存，不落盘、不进入 `manifest.json` 哈希）。`room_mask_id` 取值 `1..255`（`0` 保留给室外留白）。

#### (3) `light_fixtures.json`（新增独立灯具实例层，支持智能灯、非智能灯与单键控多灯）
```json
{
  "schema_version": "1.0.0",
  "light_fixtures": [
    {
      "fixture_id": "fix_living_floor_01",
      "asset_id": "light_floor_lamp_01",
      "room_id": "room_living",
      "name": "客厅落地灯灯体",
      "position_cm": { "x": 180, "y": 520, "z": 0 },
      "rotation_deg": 0,
      "transition_sec": 0.3,
      "light_profile": {
        "emitter_type": "point_dual",
        "color_rgb": [1.0, 0.48, 0.16],
        "wall_offset_cm": [0, 0, 132],
        "wall_sigma_cm": 200,
        "wall_falloff_k": 1.65,
        "wall_weight": 0.54,
        "floor_offset_cm": [143, 63, 0],
        "floor_sigma_cm": 340,
        "floor_falloff_k": 1.75,
        "floor_weight": 0.22
      }
    },
    {
      "fixture_id": "fix_living_strip_01",
      "asset_id": "light_ceiling_strip_01",
      "room_id": "room_living",
      "name": "客厅天花暖光灯带",
      "position_cm": { "x": 0, "y": 0, "z": 280 },
      "rotation_deg": 0,
      "transition_sec": 0.3,
      "light_profile": {
        "emitter_type": "segment_pair",
        "color_rgb": [1.0, 0.48, 0.16],
        "segments_local_cm": [[[0, 0, 0], [900, 0, 0]], [[0, 0, 0], [0, 700, 0]]],
        "sigma_cm": 70,
        "falloff_k": 1.35,
        "weight": 0.24
      }
    }
  ]
}
```
- **灯具实例建模价值**：
  - 将「物理灯体（`light_fixtures[]`）」与「米家控制设备（`devices[]`）」彻底解耦：
    - A3 智能灯具设备通过单一 `fixture_id` 驱动对应灯具实例；
    - C1 控灯墙壁开关通过 **`bound_fixture_ids[]`** 数组驱动 1 盏或多盏灯具实例（天然支持**单键控多盏筒灯/射灯**以及**智能墙壁开关控制传统非智能灯**）；
    - 当多个开关或双控开关绑定同一 `fixture_id` 时，只要任一绑定的有效控制源为 `on`，即按亮度最大值驱动该灯具实例的 `sprite_off/sprite_on/light_layer`。

#### (4) `assets_catalog.json`（全灭底图与三层灯具资产强校验元数据）
```json
{
  "schema_version": "1.0.0",
  "room_bases": [
    {
      "room_id": "room_living",
      "baked_resolution_px": [1024, 640],
      "day_base": "assets/rooms/room_living/day_base.png",
      "night_base": "assets/rooms/room_living/night_base.png",
      "night_base_all_lights_off_verified": true,
      "night_base_max_warm_luma": 0.38
    }
  ],
  "light_assets": [
    {
      "asset_id": "light_floor_lamp_01",
      "size_cm": [45, 45, 165],
      "anchor_cm": [22, 22, 0],
      "sprite_off": "assets/lights/light_floor_lamp_01/sprite_off.png",
      "sprite_on": "assets/lights/light_floor_lamp_01/sprite_on.png"
    }
  ],
  "device_sprites": [
    {
      "asset_id": "dev_ac_wall_01",
      "fx_category": "A1",
      "size_cm": [90, 22, 30],
      "sprite_idle": "assets/devs/ac_wall_01_idle.png",
      "fx_sheet": "assets/fx/ac_airflow_sheet.png",
      "fx_fps": 6,
      "airflow_angle_deg": 145
    }
  ]
}
```
- **双重拦截校验规则（`schema_validator.gd` + `asset_validator.py`）**：
  1. 所有 `room_bases[*].night_base` 必须经全灭检查（`night_base_all_lights_off_verified == true`，且在所有灯具包围盒内不得存在暖色高亮自发光像素）；
  2. 所有 `light_assets[*]` 强制同时具备同尺寸同锚点的 `sprite_off` 与 `sprite_on`，且 `sprite_on` 仅含灯罩/灯带本体像素，禁止大面积泛光贴片；
  3. 所有 `light_fixtures[*].light_profile` 参数单位严格为 `cm`，`transition_sec ∈ [0.2, 0.4]`（默认 `0.3`）。

#### (5) `devices.json`（米家设备实例、`fixture_id` 与 `bound_fixture_ids[]`）
```json
{
  "schema_version": "1.0.0",
  "devices": [
    {
      "device_key": "did:412890112.s1",
      "mijia_did": "412890112.s1",
      "parent_did": "412890112",
      "sub_index": 1,
      "model": "lumi.ctrl_ln2.aq1",
      "name": "客厅主灯开关",
      "home_id": "home_8821094",
      "room_id": "room_living",
      "mijia_room_id": "123456789",
      "unassigned": false,
      "pending": false,
      "category": "C1",
      "controls_light": true,
      "fixture_id": null,
      "bound_fixture_ids": ["fix_living_main_01", "fix_living_strip_01"],
      "position_cm": { "x": 15, "y": 320, "z": 130 },
      "hotspot_radius_cm": 45,
      "rotation_deg": 0,
      "asset_id": "dev_wall_switch_01",
      "bound_opening_id": null,
      "miot_spec_ref": "urn:miot-spec-v2:device:switch:0000A003:lumi-aq1:1",
      "show_key_metric": true,
      "last_localip_readonly": ""
    },
    {
      "device_key": "did:509182736",
      "mijia_did": "509182736",
      "parent_did": "509182736",
      "sub_index": null,
      "model": "yeelink.light.lamp4",
      "name": "客厅落地灯",
      "home_id": "home_8821094",
      "room_id": "room_living",
      "mijia_room_id": "123456789",
      "unassigned": false,
      "pending": false,
      "category": "A3",
      "controls_light": true,
      "fixture_id": "fix_living_floor_01",
      "bound_fixture_ids": [],
      "position_cm": { "x": 180, "y": 520, "z": 0 },
      "hotspot_radius_cm": 50,
      "rotation_deg": 0,
      "asset_id": "light_floor_lamp_01",
      "bound_opening_id": null,
      "miot_spec_ref": "urn:miot-spec-v2:device:light:0000A001:yeelink-lamp4:1",
      "show_key_metric": false,
      "last_localip_readonly": "fe80::1a2b:3c4d"
    }
  ]
}
```

#### (6) `furniture.json`（家具实例）
```json
{
  "schema_version": "1.0.0",
  "furniture": [
    {
      "furn_id": "f_02",
      "type": "sofa",
      "name": "沙发",
      "asset_id": "furn_sofa_green_3seat",
      "room_id": "room_living",
      "origin_cm": { "x": 100, "y": 460, "z": 0 },
      "size_cm": { "w": 240, "d": 95, "h": 80 },
      "rotation_deg": 180,
      "is_floor_decal": false,
      "confidence": 0.94,
      "needs_position_review": false
    }
  ]
}
```

---

### 3.5 `PlacementMemory`（摆位记忆，兼容 `light_fixtures[]` 与 `bound_fixture_ids[]`）

按家庭存放在各自槽位内的 `placement_memory.json`：
```json
{
  "schema_version": "1.0.0",
  "max_entries": 2000,
  "entries": {
    "did:412890112.s1": {
      "mijia_did": "412890112.s1",
      "model": "lumi.ctrl_ln2.aq1",
      "home_id": "home_8821094",
      "room_id": "room_living",
      "position_cm": { "x": 15, "y": 320, "z": 130 },
      "rotation_deg": 0,
      "controls_light": true,
      "fixture_id": null,
      "bound_fixture_ids": ["fix_living_main_01", "fix_living_strip_01"],
      "fixture_snapshots": [
        { "fixture_id": "fix_living_main_01", "asset_id": "light_ceiling_main_01", "room_id": "room_living", "position_cm": { "x": 450, "y": 350, "z": 280 }, "rotation_deg": 0 }
      ],
      "show_key_metric": true,
      "room_polygon_hash": "sha256:9ab3...",
      "removed_at_utc": "2026-12-20T10:00:00Z",
      "updated_at_utc": "2026-12-20T10:00:00Z"
    }
  }
}
```
- **匹配与恢复规则**：
  1. **设备从米家移除**：`devices.json` 与前端列表**立即删除**该设备；同步保存其坐标、朝向、`fixture_id`、`bound_fixture_ids[]` 及灯具快照至 `PlacementMemory`（对于 A3 智能灯独占的灯具实例同步移出 `light_fixtures.json`；对于非智能灯或被其他开关共享的灯具实例保留在 `light_fixtures.json`）。
  2. **设备重新加入米家**：按 `mijia_did`（含 `.sN`）精确检索：
     - **命中且有效**：`room_id` 仍存在且 `position_cm` 落在该房间当前 `polygon_cm` 内（含 15cm 墙面容差）→ 自动恢复原位置、原显示设置、`fixture_id`（必要时从 `fixture_snapshots` 还原灯具实例）及仍有效的 `bound_fixture_ids[]`（`pending = false`）；
     - **命中但失效**：原房间已删或原坐标落在房间外 → 保留显示配置，置 `pending = true` 进入新所属房间待确认区；
     - **未命中（全新设备）**：置 `pending = true` 进所属房间待确认区（未分配房间则进入「未分配设备」待确认队列）。

---

### 3.6 PC 唯一双槽位同事务持久化、云端对账防撕裂与异常恢复协议

#### (1) 唯一 PC 落盘协议：按 `home_id` 隔离的双槽位原子切换协议
PC 端所有工作区持久化（用户编辑自动保存 500ms 防抖、云端设备对账、待确认放置确认）**统一且唯一**走以下双槽位原子提交协议：

1. **定位非活动槽位**：读取 `workspace/homes/<home_id>/active_pointer.json`（格式 `{ "active_slot": "slot_A", "tx_id": 42, "committed_at_utc": "..." }`），确定写入目标为另一槽位（如 `slot_B`）。
2. **全量写满非活动槽位**：将本家庭一致状态下的全部 6 个数据文件（`house.json`、`furniture.json`、`light_fixtures.json`、`devices.json`、`undo_stack.json`、`placement_memory.json`）完整写入 `slot_B/`，逐个校验 JSON Schema 并计算 `bytes` 与 `sha256`。
3. **逐文件刷盘**：对 `slot_B/` 内全部 6 个文件依次调用 Win32 `FlushFileBuffers`；随后写入 `slot_B/slot_manifest.json`（含 `tx_id`、`committed_at_utc`、房间/家具/设备计数及 6 文件 `bytes`+`sha256`）并调用 `FlushFileBuffers`。
4. **原子切换指针**：将新的指针内容写入 `active_pointer.json.tmp` 并 `FlushFileBuffers`，然后通过 Windows C++ GDExtension 执行原子落盘：
   - **首次创建**（目标文件 `active_pointer.json` 尚不存在时）：调用 Win32 **`MoveFileExW(L"active_pointer.json.tmp", L"active_pointer.json", MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)`**；
   - **已有指针覆盖更新**（目标文件已存在时）：调用 Win32 **`ReplaceFileW(L"active_pointer.json", L"active_pointer.json.tmp", NULL, REPLACEFILE_WRITE_THROUGH, NULL, NULL)`**（失败时自动退避重试 3 次：50ms / 150ms / 300ms）。
5. **失败零污染**：上述任意一步失败，均不修改旧的 `active_pointer.json`，活动槽位保持 100% 完好；UI 保留内存未保存改动，状态栏显示 `没保存上，改动还在` + `重试` 按钮。

#### (2) PC 启动异常恢复顺序（严格写死）
PC 启动加载每个家庭时按固定 4 步执行：
1. 检测 `workspace/homes/<home_id>/.editor.lock` 是否存在上次未正常清理的进程锁，标记 `crashed_last_time = true`。
2. 读取 `active_pointer.json` 指向的槽位（如 `slot_A`），逐项校验 `slot_A/slot_manifest.json` 登记的 6 个文件实际 `bytes` 与 `sha256` 是否 100% 匹配。
3. **自动回退校验**：若 `active_pointer.json` 缺失/损坏，或所指槽位任意 1 个文件哈希/字节数校验失败，立即自动回退校验另一槽位（`slot_B`）；另一槽位校验通过后，先用 `ReplaceFileW` 修复 `active_pointer.json` 指向健康槽位，再加载该槽位内的完整房屋与撤销栈。
4. 若 `crashed_last_time == true`，进入使用模式并弹出异常恢复摘要弹窗（对齐原型 v4）：
   - 标题：`上次没有正常退出`
   - 正文：`已恢复到 HH:MM 的房屋状态：X 个房间、Y 件家具、Z 个设备`（取自健康槽位 `slot_manifest.json`）
   - 警示行：`没保存的改动找不回了`
   - 按钮：`知道了`

#### (3) 撤销栈规则、云端对账防撕裂与自动发布
- **撤销覆盖范围**：家具增删移旋、墙体/房间边界拖动、门窗增删移调宽、`light_fixtures[]` 增删移、已确认设备移动与控灯绑定修改。连续拖拽合并为 1 步 Undo；撤销后新编辑清空 Redo；最大深度 `100` 步；「完成编辑」或退出编辑**不清空撤销栈**。
- **放置确认不进撤销栈**：待确认设备的「放置确认」操作直接提交双槽位落盘，**严禁压入 `undo_stack.json`**，防止撤销把已确认设备撤回待确认死循环。
- **云端设备对账事务与撤销栈防撕裂**：
  - 每次米家云端清单对账（新增待确认设备、移除已删设备、云端换房、`PlacementMemory` 自动复原）作为**不可撤销的系统事务**，与当前草稿、`PlacementMemory` 及更新后的 `undo_stack.json` 在**同一次双槽位切换**中原子落盘。
  - 对账事务在 `undo_stack.json` 顶部压入不可跨越的 **`UNDO_BARRIER`（撤销屏障）**，阻断用户通过撤销把远端已删除或已重同步的拓扑强行回退；同时，任何常规 Patch 回放若检测到目标 `device_key` / `fixture_id` 引用已不存在，自动跳过该无效变更并在顶部居中弹出 3.5s 浮条「部分已移除设备的旧改动已跳过」，**严禁回滚出幽灵设备**。
  - **系统改动自动发布防半成品守卫**：云端对账完成 `PlacementMemory` 自动复原或待确认设备全清时，必须检查本家庭 `has_unpublished_user_edits`：仅在 `has_unpublished_user_edits == false` 时立即自动递增 `map_version` 并触发发布；若 `has_unpublished_user_edits == true`（存在未发布用户编辑草稿），推迟至本次编辑会话结束（点击「完成编辑」或「主动退出编辑模式」）一并合并发布，绝不把半成品编辑草稿提前同步到 iPhone。
- **自动保存失败点击「完成编辑」弹窗**：按钮不变灰，弹出「有改动没保存上」，提供：`返回重试`、`导出应急备份`（另存独立备份 JSON）、`放弃改动并退出`（回滚内存草稿至当前活动健康槽位并退回使用模式）。

---

## 4. PC 编辑器 + iPhone 查看控制 / 纯采集模式模块拆分与职责边界

### 4.1 跨端模块架构图与职责矩阵

```mermaid
flowchart TB
    subgraph Shared["Godot 4 GDScript 共享核心层（PC & iOS 100% 复用，无 C#/.NET）"]
        CoreMap["MapPackage / SchemaValidator / 2.5D cm 确定性投影"]
        CoreRender["RoomBaseBaker / RoomIDBufferPass / RoomLightingShader / DeviceFXManager"]
        CoreMijia["MiHomeGateway (方案A: CloudMiotTransport + 20-30分片轮询)"]
        CoreUI["CompactControlCard / TopNoticeBar(3.5s) / DeviceOutlineGlow"]
    end

    subgraph Sync["M2.5 跨端安全同步契约层"]
        PairProto["确定性6位短码 + HMAC-SHA256 / 自签P-256证书TLS"]
        PCSync["PC 最小同步服务（mDNS / 配对 / 采集接收 / 版本分发）"]
    end

    subgraph PC["Windows PC 端独占层"]
        PCUse["PC 使用模式（默认进入）"]
        PCEdit["PC 唯一编辑器（户型/家具/灯具/设备/C1多灯绑定）"]
        PCBlock["待确认阻塞锁 & 采集核对/门洞拼接向导"]
        PCStore["按 home_id 隔离双槽位存储 / Undo-Barrier / PlacementMemory"]
        PC3DGS["后台 3DGS 参考预览（VRAM<4GB 降级关键帧）"]
        WinNative["Windows C++ GDExtension (ReplaceFileW / Credential Manager)"]
    end

    subgraph iOS["iPhone 独立原生 App 独占层"]
        PhoneCtl["ViewerControlState（查看控制 / 首次无地图引导 / replaceItemAt）"]
        PhoneCap["CaptureSessionState（独立状态机 / 零编辑 / 房间级续拍）"]
        SwiftPlug["iOS 薄 Swift 插件 (.gdip + .xcframework): RoomPlan / Keychain / Bonjour"]
    end

    PCUse --> CoreRender
    PCUse --> CoreUI
    PCUse --> CoreMijia
    PCEdit --> CoreMap
    PCEdit --> PCStore
    PCEdit --> PCBlock
    PCStore --> WinNative
    PCEdit --> PCSync
    PCUse --> PCSync
    PCSync <-->|"HTTP/1.1 + 纯TLS(自签P-256证书校验)"| SwiftPlug

    PhoneCtl --> CoreRender
    PhoneCtl --> CoreUI
    PhoneCtl --> CoreMijia
    PhoneCap --> SwiftPlug
    SwiftPlug --> CoreMijia
```

| 能力域 | PC 使用模式 | PC 编辑模式 | iPhone 查看控制 | iPhone 纯采集模式 |
|---|---|---|---|---|
| 像素地图渲染、昼夜切换、A1–A7/B1/C1 动画 | 支持 | 支持（编辑态关闭昼夜暗化） | 支持（省电稳定档） | 仅单房像素预览 |
| 设备实时状态查看与就近操作卡控制 | 支持（待确认禁控） | 只看状态、不控 | 支持（待确认只看不控） | 不涉及（状态机隔离） |
| 米家独立扫码登录与安全存储 | Win Credential Manager（分条） | 共用 PC 登录态 | iOS Keychain（分条） | 共用 iPhone 登录态 |
| 房间/墙体/门窗/家具/灯具编辑与 Undo | 不支持 | **唯一支持端** | 严禁 | 严禁 |
| 采集结果核对与单房降级门洞拼接 | 顶部入口提示数量 | **唯一支持端** | 不支持 | 仅单房确认/补拍 |
| 待确认设备位置确认与选房 | 发现即阻塞引导进编辑 | **唯一支持端** | 只显示待确认标签，禁控 | 不涉及 |
| LiDAR RoomPlan 扫描与同步录像 | 不支持 | 接收并生成预览 | 建图后收进「更多→补拍房间」 | **唯一支持端** |
| 地图版本发布与局域网同步 | 后台分发（M2.5） | 完成编辑 / 主动退出 / 待确认全清自动发布 | 回前台静默检测 + `replaceItemAt` 切换 | 上传采集包给 PC |

---

### 4.2 PC 端：默认使用模式 + 唯一编辑模式 + 待确认完整状态机

1. **默认使用模式（对齐原型 v4）**：
   - 顶部工具栏：家庭切换（4+ 家庭）、`白天 / 夜晚`、设置（精简动画开关、米家账号）、`N 个房间待核对` 入口、`进入编辑` 按钮。
   - 左侧分房设备列表（含底部 `未分配设备` 分组），中间全屋地图 + 关键数值芯片；点击设备热区或列表项**就近弹出与 iPhone 同款紧凑操作卡**（≤ 260px，无右侧固定控制面板），点空白处收起。
2. **待确认设备完整状态机（全面补齐边界死角）**：
   - **阻塞触发**：使用模式与编辑模式只要检测到当前家庭存在 `pending == true` 设备且不在 `placing` 态，立即弹出不可绕过的阻塞模态框：`发现 N 个新设备` / `放好它们的位置，才能继续使用（或编辑）`。
   - **死角 1｜未分配房间设备前置选房**：若待确认设备标记为 `unassigned == true`（米家未分配房间，实测 3 台），点「放置」进入放置态时，顶部放置引导条**强制先弹出目标房间下拉选择**（「先选择它所在的房间」），选定目标房间并把图标放入该房待确认区后，方可拖放到实际位置并点「确认位置」（确认后 `unassigned = false, pending = false`，仅写入本地房间映射不反向篡改米家房间）。
   - **死角 2｜放置确认不进撤销栈**：点击「确认位置」后，直接以不可撤销状态确认事务原子写入双槽位，**绝不压入 `undo_stack.json`**，避免 `Ctrl+Z` 触发待确认死循环。
   - **死角 3｜米家云端换房对账**：当云端同步发现某已确认设备的 `mijia_room_id` 变更为新房间时，计算该设备现有本地 `position_cm` 是否仍落在新房间 `polygon_cm` 内（含 15cm 墙面容差）——**仍在内则静默更新 `room_id` 并保留原位；不在内则更新 `room_id` 并置 `pending = true` 移入新房间待确认队列**触发阻塞确认。
   - **死角 4｜全清自动发布（受 `has_unpublished_user_edits` 守卫）**：当本家庭所有待确认设备全部确认完毕（`pending_count` 归 `0`）：
     - 若 **`has_unpublished_user_edits == false`**（无未发布用户编辑草稿），系统立即自动递增该家庭 `map_version` 并发布至 `published/homes/<home_id>/v<N>/` 触发同步，提示「设备位置已确认，手机打开后更新地图」；
     - 若 **`has_unpublished_user_edits == true`**（存在未发布用户编辑草稿），严禁提前发布半成品草稿，待用户点击「完成编辑」或「主动退出编辑模式」时一并合并发布。
3. **PC 编辑模式与采集核对向导**：
   - 支持新增/移动/旋转/删除家具、门窗、灯具实例（`light_fixtures[]`）与拖拽四边调整房间边界；选中 C1 墙壁开关（含 `.sN` 子键）可勾选「控制灯具开关」并多选绑定目标 `bound_fixture_ids[]`（支持单键控多灯及传统非智能灯）。
   - 采集核对：点选 `拍好待核对` 房间展示识别统计、不确定家具逐项确认与门连通关系确认；若该采集会话触发了单房降级导出，提供**门洞配对引导拼接**（高亮两房间相邻门洞，一键吸附对齐后允许人工微调 5cm 吸附）；后台辅助抽屉提供 3DGS 参考预览（显存 < 4GB 或集显自动降级为视频关键帧预览）。
   - **编辑发布触发（补全主动退出编辑）**：点击「完成编辑」或**主动退出编辑模式**（返回使用模式/切换家庭确认退出/关闭应用确认保存退出）时，只要存在已保存未发布变更，立即触发脏房间增量烘焙 → 递增该家庭 `map_version` → 写入 `published/` 并广播新版本供 iPhone 同步。

---

### 4.3 首次配对认证算法与局域网安全传输协议（M2.5 规范）

1. **首次配对认证算法（二维码携带完整自签 P-256 证书 + 确定性 6 位核对短码 + HMAC-SHA256）**：
   - **二维码与服务端证书**：PC 首次初始化生成本地自签 **ECDSA P-256 TLS 证书**（DER 编码并计算指纹 `cert_fp = SHA256(cert_der)`）；点击「配对手机」时生成 256-bit 加密随机 `challenge`（有效期 `180s`，单次使用/失败 3 次即作废），展示一次性配对二维码，载荷直接携带**完整自签 P-256 证书（DER Base64）**、连接端点与 `challenge`：
     `{ "v": 1, "pc_id": "...", "port": 48271, "cert_der_b64": "<完整P-256证书DER Base64>", "challenge": "<b64>", "sid": "<pair_session_id>" }`。
   - **TLS 握手与确定性 6 位核对短码**：
     1. iPhone 扫码解析出 `cert_der_b64` 并还原为 Godot `X509Certificate`，通过 Bonjour 找到 PC 地址后，直接使用 Godot 原生 **`TLSOptions.client(cert)`** 严格校验服务端证书并建立纯 TLS 连接（任何伪造证书立即拒绝）；
     2. iPhone 生成 128-bit 随机 `client_nonce` 通过该 TLS 连接发送配对握手请求 `{ client_device_id, client_nonce, sid }`；
     3. **双方确定性推导同一个 6 位数字短码**：PC 与 iPhone 各自独立计算
        `pin6 = format("%06d", uint32_be(SHA256(challenge || cert_fp || client_nonce)[0..3]) % 1_000_000)`，
        两端屏幕同时显示该 6 位短码（如 `428 913`），由用户目视核对并在手机端点击**「一样 / 不一样」**确认（点「不一样」立即断开并作废本次配对会话）；
     4. 用户点击「一样」后，iPhone 计算 `client_mac = HMAC-SHA256(key = pin6 || challenge, msg = client_device_id || client_nonce || sid)` 发送给 PC；PC 校验通过后签发 256-bit 长期绑定令牌 `lan_bind_token` 并返回 `server_mac = HMAC-SHA256(key = pin6 || challenge, msg = pc_id || client_nonce || lan_bind_token)`；
     5. 双方校验通过后，将 `{ pc_id / phone_id, cert_der_b64, cert_fp, lan_bind_token }` 分条存入各自系统安全库（iOS Keychain / Windows Credential Manager）。
2. **局域网传输协议（纯 TLS）与 Bonjour TXT 规范**：
   - **协议栈（只保留 TLS）**：局域网地图包同步与采集包上传**统一且唯一使用 HTTP/1.1 over TLS**（客户端通过已安全存储的自签 P-256 证书调用 Godot `TLSOptions.client(cert)` 校验服务端身份），绝不使用明文通道或自定义应用层对称加密降级通道；每次业务请求叠加头 `X-SH-Device`、`X-SH-Timestamp`（±60s 防重放）、`X-SH-Nonce` 与 `X-SH-Sig = HMAC-SHA256(lan_bind_token, method + path + ts + nonce + body_sha256)`。
   - **端口与 Bonjour 服务**：服务类型 `_smarthome._tcp`，首选端口 `48271`（占用时顺延 `48272–48290` 并动态写入 Bonjour）；TXT 记录精确字段：
     - `v=1`（协议版本）
     - `pc_id=<16位十六进制设备ID>`
     - `cert_fp=<前16字节SHA-256十六进制指纹>`
     - `proto=https-tls`（固定纯 TLS）
     - `homes_ver=<home_id1>:<ver1>,<home_id2>:<ver2>`（iPhone 无需建连即可先比对各家庭 `map_version`）

---

### 4.4 iPhone 查看控制模式（1:1 落地原型 v4 + 原子切换与首次无地图空状态）

1. **首次安装无地图空状态与引导流程**：
   - iPhone 首次安装启动且 `synced_maps/active/` 为空时，展示纯中文极简像素小家空状态页：
     - 提示文案：「还没有户型地图」/「先和电脑配对，把户型图同步到手机，或配对后拍房间建图」；
     - 主按钮 1：`配对电脑同步地图`（进入扫码配对页）；
     - 次按钮 2：`先登录米家看设备列表`（无需等待地图即可先独立扫码登录米家，以分房列表态控制已分配设备）；
     - 若已完成配对且本机支持 LiDAR，提供入口 `开始拍房间建图`（进入独立纯采集状态机）。
2. **双方向布局、房间放大、轮廓光晕、就近操作卡与 3.5s 顶部居中浮条**：
   - 完整 1:1 落地原型 v4（`0156687` 全部 29 态与 94 项自测）：竖屏（地图 + 分房列表）与横屏（全屏地图、左侧刘海/灵动岛安全留白 `56pt`、点设备弹卡片地图不缩放）；点击房间 0.35s 平滑放大 + 左下角固定 `‹ 返回全屋`（竖屏 `left:10pt, bottom:10pt`，横屏 `left:56pt, bottom:12pt`）；选中设备沿像素轮廓 `#FFB43A` 四阶暖色外发光；就近弹出宽度 ≤ `260pt` 紧凑操作卡（透明点外收起遮罩、右 → 左 → 下 → 上四向翻转避让、按品类紧凑控件、失败立即报错绝不自动重试、待确认只看不控）；统一顶部居中单槽位 3.5s 自动收起浮条（米家离线 / 电脑未开机 / 地图更新失败），绝不遮挡 `‹ 返回全屋`；「补拍房间」「重试更新地图」「设置（含精简动画总开关）」统一收进右上角「更多（···）」；**产品界面零英文**。
3. **iPhone 端地图包原子切换与异常恢复顺序**：
   - 每次冷启动或回前台检测到 Bonjour `homes_ver` 中当前家庭 `map_version` 更高时，按严格 5 步执行原子更新：
     1. **下载至暂存区**：完整下载至 `synced_maps/staging/<home_id>_v<N>/`；
     2. **逐文件强校验**：解析 `manifest.json`，逐项验证所有文件的 `path`、实际 `bytes`、实际 `sha256` 及无额外脏文件；任意失败立即删除 `staging/`，保留当前 `active/` 继续控制并弹 3.5s 浮条「地图更新失败，现在显示的是旧地图」；
     3. **备份上一可用版**：将当前 `active/<home_id>/` 复制/旋转至 `previous_good/<home_id>/`；
     4. **原子替换生效**：调用 iOS 原生 **`FileManager.default.replaceItemAt(activeURL, withItemAt: stagingURL)`** 原子切换地图包目录；
     5. **清理与热刷新**：清理残留临时目录，重新加载新地图包并弹出 `地图已更新`。
   - **异常恢复**：iPhone 每次冷启动先扫描 `synced_maps/staging/`，发现任何半写残留目录直接删除丢弃；随后校验 `active/<home_id>/manifest.json`，若损坏则自动回退加载 `previous_good/<home_id>/`。
4. **iPhone 离线 / 旧地图内存视图对账规则（本地地图包严格只读）**：
   - 当 PC 关机、局域网不可达或地图更新失败导致本地生效地图包落后于米家实时设备清单时，iPhone **仅在运行态内存视图层**按米家实时清单执行对账，保障正常查看与控制：
     1. **米家已删除的设备**：在内存视图层立即移除/隐藏对应的地图图标与设备列表项；
     2. **米家新增的设备**：在内存视图层放入其米家所属房间（若米家未分配房间则放入「未分配设备」分组），自动标记为 **`待确认` 且严格禁止控制**（点击仅展示实时状态并提示「先在电脑上确认位置，才能控制」）；
     3. **只读地图包死红线**：上述内存对账结果**绝不写回、绝不篡改**本地已生效的 `synced_maps/active/<home_id>/` 内任何文件（本地地图包保持只读，磁盘 SHA-256 恒定不变，直至与 PC 同步应用新 `map_version`）。

---

### 4.5 iPhone 纯采集模式（独立 `CaptureSessionState` 状态机与 RoomPlan 可行性定案）

1. **状态机完全独立建模（与查看控制 `ViewerControlState` 彻底解耦）**：
   - `CaptureSessionState` 独立维护全采集生命周期，严禁与查看控制页共享相机节点、设备选择态或操作卡状态：
   ```mermaid
   stateDiagram-v2
       [*] --> CAPABILITY_CHECK: 从空状态或更多菜单进入
       CAPABILITY_CHECK --> UNSUPPORTED_NOTICE: 无 LiDAR / 相机权限拒
       CAPABILITY_CHECK --> ROOM_LIST: 能力通过
       ROOM_LIST --> SCANNING: 点击拍摄 / 继续采集(重拍中断房)
       SCANNING --> INTERRUPTED: 用户暂停 / 来电或切后台中断
       INTERRUPTED --> ROOM_LIST: 保存房间级中断标记(该房需重拍，已完成房保留)
       SCANNING --> EXPORTING: 轮廓闭合后点完成
       EXPORTING --> UPLOADING: 生成 cm JSON + 完成 AVAssetWriter MP4 封包
       UPLOADING --> PREVIEW_CONFIRM: M2.5 服务回传单房像素预览
       PREVIEW_CONFIRM --> SCANNING: 点补拍
       PREVIEW_CONFIRM --> ROOM_LIST: 点这个房间拍好了(标记已拍好)
       ROOM_LIST --> ALL_DONE: 全部房间已拍好(提示去电脑核对)
   ```
2. **房间级断点续拍（定死策略）**：
   - 采集进度持久化以**房间**为最小原子单元：已确认拍好的房间永久保留在 `capture_queue/<home_id>/` 中；
   - 若正在扫描的某个房间中途点击暂停、来电或切后台中断，不强拼不完整点云网格，将该房间状态标为 `中断未完成`（保留已完成房间进度条 `已拍好 X / N 间`），用户在列表点击该房间的「继续采集」即**重新拍摄该房间**。
3. **多房间合并方案（二选一写死主路径 + 降级路径）**：
   - **主路径（iOS 17+ 自动合并）**：同一采集批次连续拍摄相邻房间时，复用同一个共享 `ARSession` 世界坐标系并收集各房 `CapturedRoom`，拍完后调用苹果原生 **`RoomPlan.StructureBuilder`** 自动合并生成全屋统一坐标系结构（导出全屋整数 cm JSON）。
   - **降级路径（PC 端门洞拼接）**：若发生跨会话中断（无法共享 `ARSession`）、`StructureBuilder` 抛出合并异常或闭环误差 > `15 cm`，自动无感降级为**逐房导出独立整数 cm JSON** 上传至 PC 端，由 PC 编辑器采集核对向导按**门洞配对引导人工微调拼接**（5cm 吸附对齐），绝不卡死采集流程。
4. **阶段性扫描状态文案（彻底取消不可测百分比估算）**：
   - 扫描画面不展示虚构的 `0%–100%` 百分比数字，改由 `RoomCaptureSessionDelegate` 实时回调的 `CapturedRoom` 几何数据驱动明确阶段性中文状态文案：
     - 阶段 1（刚启动，墙面 < 2）：`正在识别墙面，请环绕房间慢慢走一圈`
     - 阶段 2（识别中）：`已识别 N 面墙、M 处门窗，请继续扫完剩余角落`
     - 阶段 3（墙面多边形闭合且至少识别到 1 处门/开口或满足 360° 水平偏航覆盖）：`房间轮廓已闭合，可以点击「完成」`（此时解锁 `完成` 按钮）。
5. **同步录像防相机独占冲突技术路径（写死）**：
   - **严禁同时启动 `AVCaptureSession`**（会与 ARKit/RoomPlan 抢占后置摄像头导致黑屏或崩溃）；
   - 必须在 `RoomCaptureSession` 底层绑定的 `ARSessionDelegate.session(_:didUpdate frame:)` 回调中直接读取 **`ARFrame.capturedImage`（`CVPixelBuffer`）**，投递至低优先级后台串行队列，通过 **`AVAssetWriter` + `AVAssetWriterInputPixelBufferAdaptor`**（H.264 / 720p / 15fps 轻量化码率，供 PC 3DGS 或关键帧参考）异步编码落盘 MP4，结束扫描时优雅调用 `finishWriting`。

---

## 5. Godot 4 + 原生插件与渲染 / 光照 / 动画规范

### 5.1 Godot 4 引擎配置基线与标准分层场景树

严格锁定 `5b7b4fd` 验证过的引擎参数，全端零 C# / .NET：

| 配置项 | 锁定值 | 原因说明 |
|---|---|---|
| 引擎基线 | Godot 4.x（锁定 `5b7b4fd` 样板同款 Godot 4.8 精确 patch 号至 `godot-version.txt`） | 保证 PC 与 iOS 渲染与导出一致 |
| 渲染后端（PC & iOS） | `renderer/rendering_method = "gl_compatibility"` / `.mobile = "gl_compatibility"` | 确保双端 Shader 物理衰减公式与乘法提亮逐像素一致，满足 iPhone 省电稳定档 |
| 纹理默认过滤 | `default_texture_filter = 0` (`NEAREST`)，`use_nearest_mipmap_filter = false` | 杜绝像素边缘模糊与串色 |
| 缩放与字体 | `stretch/mode = "canvas_items"`，`default_font_multichannel_signed_distance_field = true` | 清晰中文 HUD + 像素完美场景分离缩放 |
| 美术参考 vs 运行时纹理 | `2720×1530`（`docs/art-sample/living-room-*.png`）**仅作美术定妆风格参考规格**；运行时由程序化烘焙按房间面积生成 `512×384`–`1024×640` 分块压缩纹理 | 严控 15 房间在 iPhone 13 Pro 上的显存预算 ≤ 180 MB |

**标准分层场景节点树（含 2.5D Room-ID Buffer 独立通道）**：
```text
MainRoot (Node)
├── RoomIDSubViewport (SubViewport, 与主视口尺寸/stretch/相机逐像素1:1一致, FORMAT_R8, FILTER_NEAREST, MSAA_DISABLED)
│   └── RoomIDMirrorWorld (Node2D, 相机平移/缩放或可见动态精灵位移/形变时逐帧更新；仅全静止时跳过渲染)
│       ├── FloorClipPolygons           # 由 polygon_cm/墙厚/层高在内存动态派生的各房封闭多边形(色值=room_mask_id/255)
│       └── Layer3_Occluders_YSort      # 与主场景完全同 y_sort 的墙体/家具/设备轮廓(逐精灵覆写各自 room_mask_id)
├── WorldViewport (Node2D)
│   ├── Camera2D                        # 0.35s 平滑缩放 / 平移 / 视口可见房间 AABB 剔除
│   ├── Layer0_Backdrop (z=0)           # 室外留白底色（昼 #E8DCC4 / 夜 #0C111C）
│   ├── Layer1_RoomBases (z=10)         # 每房间程序化烘焙 day_base + 全灭 night_base(按 dayness 0.65s 混合)
│   ├── Layer2_FloorDecals (z=20)       # 地毯、门槛、待确认琥珀虚线区、白天窗光投射
│   ├── Layer3_ArchitectureAndProps (z=30, y_sort_enabled=true)
│   │   ├── WallsAndOpenings            # 墙体、窗框、A4 窗帘逐帧开合层（每个节点携带 room_mask_id）
│   │   ├── StaticFurniture             # 静态家具（按物理中心 x_cm+y_cm Y-Sort，携带 room_mask_id）
│   │   ├── LightFixtures_Body          # light_fixtures[] 本体（sprite_off ↔ sprite_on 0.3s 同步混合）
│   │   └── DeviceBodies_And_FX         # A1/A2/A5/A6/A7/B1/C1 设备本体与 4-8fps 特效层
│   ├── Layer4_RoomLightingOverlay (ColorRect, z=50)
│   │   └── ShaderMaterial (room_lighting.gdshader)  # 采样 RoomIDSubViewport，cm 距离衰减，2.5D 遮挡零漏光
│   ├── Layer5_SelectedDeviceGlow (z=60)# 选中设备像素轮廓暖色外发光(#FFB43A)，独立于环境光
│   └── Layer6_WorldMarkers (z=70)      # 房间名、关键数值芯片、待确认虚线圈、设备热区
└── HUDLayer (CanvasLayer, z=100)
    ├── TopBar / SideList / BottomList
    ├── BackToOverviewButton            # 固定左下角「‹ 返回全屋」，绝不被遮挡
    ├── CompactControlCard              # 四向翻转就近操作卡
    ├── TopNoticeBar                    # 统一顶部居中 3.5s 单槽位浮条
    └── BlockingModals                  # PC 待确认阻塞窗 / 失败退出窗 / 异常恢复窗 / 配对窗
```

---

### 5.2 全灭夜景底图程序化合成、VRAM 预算与灯具三层独立拆分（一票否决红线）

> **问题溯源（必读）**：在 `5b7b4fd` 客厅样板实机体验中发现，关闭落地灯后底图里的灯罩依然亮着——根因是 `living-room-night.png` 直接把开灯发光状态烘焙进了底图。正式量产严格执行以下程序化全灭烘焙 + 三层拆分架构。

1. **像素底图程序化合成（Baking）机制**：
   - 每个房间的底图不是手绘单张巨图，而是由 `RoomBaseBaker` 基于 `house.json`（`polygon_cm`、墙厚、层高、地板/墙面材质）+ 像素材质瓦片集（Tile Atlas）+ 静态背景装饰，通过离屏 `SubViewport` **程序化合成**产出两张纹理：
     - `day_base`：明朗日间材质底图（含柔和自然窗光基底，不含任何灯具发光）；
     - `night_base`：**全灯关闭的纯粹冷蓝暗态底图**（仅对全灭地板/墙面施加统一冷蓝夜色调色，**严禁绘制任何灯具本体或亮灯暖光斑**）。
   - **脏房间增量重烘焙**：PC 编辑器保存后，仅对 `polygon_cm`、墙体/门窗或地板材质发生变更的脏房间异步重新烘焙其 `day_base` / `night_base`（单房耗时 < 80ms），未改动房间直接复用缓存，打包发布至 `published/`。
2. **资产分发边界与 15 房间 VRAM 量化算账表（锚定 iPhone 13 Pro < 180 MB）**：
   - **App 包 vs 地图包资产边界**：
     - **随 App 包发布（构建导出时预压缩为 ASTC 4×4，`1.0 byte/pixel`）**：全部公共地板/墙面瓦片、静态家具、三层灯具（`sprite_off`/`sprite_on`）、设备本体与 A1–A7/B1 像素动画图集全部随 App 安装包内置，**不再通过局域网地图包重复下发**；
     - **局域网地图包仅下发**：各房间的增量程序化烘焙底图（`day_base.png` + 全灭 `night_base.png`，移动端直接按 **RGBA8** 解码加载，不做运行时慢速 ASTC 编码）及纯 JSON 几何/资产 ID 引用。
   - **房间级按需流式常驻（`VramRoomStreamer`）**：运行时仅常驻**当前相机可见房间 + 拓扑相邻 1 跳预取房间**（15 房间户型单屏常驻上限 **6 间**），视野外 2 跳及以上房间异步释放其 RGBA8 烘焙底图纹理（切入 1 跳时后台预加载 < 25ms）。
   - **iPhone 13 Pro 全屏主视口（`2532×1170 px` @3x）精确显存算账表**（各项严格相加）：

   | 显存组成项 | 分辨率 / 数量规格 | 纹理格式 | 峰值显存估算（iPhone 13 Pro） |
   |---|---|---|---|
   | 地图包下发增量烘焙底图（`day_base` + 全灭 `night_base`，常驻上限 6 间） | 平均 `896×560`（小房 `512×384`、大客厅 `1024×640`）× 2 张 × 6 间 | **RGBA8** (`4 B/px`) | **`24.0 MB`** |
   | 随 App 包公共地板/墙面/家具/设备像素图集（Tile & Sprite Atlases） | `2048×2048` × 4 张 | **ASTC 4×4** (`1 B/px`) | **`16.0 MB`** |
   | 随 App 包三层灯具 `sprite_off` / `sprite_on` 图集 + A1–A7/B1 动画帧集 | `2048×2048` × 3 张 | **ASTC 4×4** (`1 B/px`) | **`12.0 MB`** |
   | 与主视口 1:1 同尺寸 Room-ID `SubViewport` | 与主视口逐像素 1:1 一致（iPhone 13 Pro 全屏 `2532×1170`） | **`R8`** (`1 B/px`，无 MSAA) | **`3.0 MB`**（驱动内部回退 RGBA8 最坏 `11.9 MB`） |
   | 主视口双缓冲与光照合成离屏帧缓冲 | `2532×1170` × 3 张 | RGBA8 (`4 B/px`) | **`35.6 MB`** |
   | MSDF 中文字体图集与 GL/Metal 驱动管线常驻缓冲 | `2048×1024` MSDF Atlas + 驱动开销 | RGBA8 / 系统默认 | **`20.0 MB`** |
   | **合计运行峰值 VRAM** | **15 房间 / 127 设备全量运行** | — | **`110.6 MB`**（最坏驱动扩展 RGBA8 口径 `119.5 MB`，严格 `< 180 MB` 红线） |

   - **单屏 Draw Call 预算（已全额计入 Room-ID 镜像世界动态帧开销）**：iPhone 13 Pro 静止帧 ≤ `90` / **动态更新帧（含 `RoomIDSubViewport` 镜像世界重绘）≤ `145`**；Windows PC 静止帧 ≤ `110` / **动态更新帧 ≤ `180`**。

3. **灯具三层独立拆分与 0.3s 同步明暗过渡（一票否决红线）**：
   - `light_fixtures[]` 中每盏灯具（无论由 A3 智能灯具 `fixture_id` 还是 C1 控灯墙壁开关 `bound_fixture_ids[]` 驱动）强制拆分为 3 个独立层：
     1. **`sprite_off`**：暗色/熄灭灯罩与熄灭灯带，无任何发光高亮像素；
     2. **`sprite_on`**：仅含灯罩/灯带本体自发光像素，禁止携带大面积泛光贴片；
     3. **`light_layer`**：由 `room_lighting.gdshader` 实时计算的室内裁剪柔和环境光晕。
   - **0.3s 同步驱动**：统一标量 `light_alpha ∈ [0.0, 1.0]`（关灯 `0.0`；开灯 `max(brightness/100.0, 0.18)`）通过单一 `Tween`（`0.3s`, `TRANS_CUBIC`, `EASE_OUT`）同步驱动 `sprite_on.modulate.a = light_alpha` 与 Shader 对应光源 `power = light_alpha`，**确保关灯瞬间灯罩本体与环境光 0.3s 内同步归暗，彻底杜绝“灯关了底图灯罩还亮”的错误**。

---

### 5.3 2.5D Room-ID Buffer 零漏光架构与 cm 光照参数换算对照

1. **彻底解决 2.5D 立体遮挡下的光照漏光（Room-ID Buffer 方案）**：
   - 仅用地板平面多边形裁剪在 2.5D 斜角视角下存在致命缺陷：当前排房间 B 的高墙、衣柜或沙发在屏幕投影上遮挡住后排房间 A 的地板区域时，若只按后排地板多边形裁剪，房间 A 开灯的暖光会直接穿模亮在前景房间 B 的柜子表面上！
   - **V1 根治架构**：
     1. **尺寸与相机 1:1 对齐**：`RoomIDSubViewport` 的像素尺寸、`stretch` 模式及相机变换矩阵与主视口**逐像素 1:1 一致**（确保 `SCREEN_UV` 采样零错位、零缩放漂移）。
     2. **内存派生 + 同 y-sort 立体覆写**：地图加载时由 `polygon_cm`、墙厚、层高经确定性 2.5D 投影公式在内存动态派生各房间的封闭底图多边形（**不落盘**），绘制至 `RoomIDSubViewport` 底层（色值 `room_mask_id / 255.0`，室外恒为 `0`）；`Layer3` 中每一面墙体、每一件家具和每一台设备精灵携带 `room_mask_id`，在 `RoomIDSubViewport` 中以**与主场景完全相同的 `y_sort` 排序**渲染像素轮廓并覆写对应像素的 `room_mask_id`（`FORMAT_R8`, `FILTER_NEAREST`, 禁用 MSAA）。
     3. **精确刷新时机**：在**相机缩放/平移期间**，以及**可见动态精灵发生位移或形变变化时**（如 A4 窗帘拉动、A5 扫地机巡航、编辑态拖拽家具），`RoomIDSubViewport` 必须**逐帧更新**（`UPDATE_ALWAYS` 或逐帧置脏重绘）；**仅当相机完全静止且当前视口内可见动态精灵均无几何位移/形变变化时**，才跳过渲染（`UPDATE_DISABLED`）以节省功耗。
     4. `room_lighting.gdshader` 逐像素采样 `pixel_room_id = int(round(texture(room_id_buffer, SCREEN_UV).r * 255.0))`：若 `pixel_room_id == 0` 或 `night_power <= 0.001` 直接输出原色；仅当视口内活跃光源（点光源上限 `16`、线段灯带上限 `8`）的 `source_room_id == pixel_room_id` 时累加光强。由此实现**跨房边界 + 2.5D 前后立体遮挡双重绝对零漏光**！
2. **地面平面 `cm` 光晕计算与 `5b7b4fd` 样板严格换算对照表**：
   - **地面平面 `cm` 距离 + 2:1 自然椭圆光晕**：Shader 片元阶段将 `SCREEN_UV` 经逆 2:1 等距投影反解至**地面平面物理坐标 $p = (x_{\text{cm}}, y_{\text{cm}})$**，在地面平面直接计算欧氏距离 $\|p - p_{\text{src}}\|_{\text{cm}}$（对带有离地高度偏移 $z_{\text{cm}}$ 的墙面近光源，按 2:1 投影等价关系 $z_{\text{cm}} \mapsto (-z_{\text{cm}}, -z_{\text{cm}})$ 折叠到地面等效投影点）；地面平面上的标准圆形衰减经过 2:1 等距投影到屏幕后，**天然呈现长短轴 2:1 的柔和椭圆光晕**，完美贴近 `5b7b4fd` 客厅样板质感，且缩放相机时光晕尺寸严格随房间等比缩放。
   - **物理衰减与乘法提亮公式**（继承 `5b7b4fd:godot-slice/lighting.gdshader`）：
     $$I_{\text{point}}(p) = w_{\text{wall}} \cdot e^{-\left(\frac{\|p - p_{\text{wall,eq}}\|_{\text{cm}}}{\sigma_{\text{wall,cm}}}\right)^2 \cdot k_{\text{wall}}} + w_{\text{floor}} \cdot e^{-\left(\frac{\|p - p_{\text{floor}}\|_{\text{cm}}}{\sigma_{\text{floor,cm}}}\right)^2 \cdot k_{\text{floor}}}$$
     $$I_{\text{band}}(p) = w_{\text{band}} \cdot e^{-\left(\frac{d_{\text{seg,cm}}(p, A, B)}{\sigma_{\text{band,cm}}}\right)^2 \cdot k_{\text{band}}}$$
     $$\text{RGB}_{\text{out}} = \text{RGB}_{\text{base}} \cdot \left(\mathbf{1} + \text{color}_{\text{amber}} \cdot \text{night\_power} \cdot \min\left(\sum I_i, 1.35\right)\right)$$
   - **`5b7b4fd` 客厅样板（基准客厅 `900 × 700 cm`）2:1 投影数学推导与对照表**：
     - **正/逆 2:1 投影关系**：$\Delta u = k_{\text{iso}}(\Delta x - \Delta y)$，$\Delta v = \frac{k_{\text{iso}}}{2}(\Delta x + \Delta y) - k_{\text{iso}}\Delta z$。对基准客厅 `900×700 cm`，地面菱形水平总跨度 $\Delta x - \Delta y = 1600\text{ cm}$ 对应 `5b7b4fd` 逻辑画幅（`2048×1152 px`）中客厅水平跨度 $1568 - 480 = 1088\text{ px}$，故 $k_{\text{iso}} = 1088 / 1600 = 0.68\text{ px/cm}$。
     - **地面偏移逆投影公式（$\Delta z = 0$）**：$\Delta x_{\text{cm}} = \frac{\Delta u + 2\Delta v}{2 k_{\text{iso}}}$，$\Delta y_{\text{cm}} = \frac{2\Delta v - \Delta u}{2 k_{\text{iso}}}$。
     - **地面圆形光晕半径换算公式**：地面半径 $R_{\text{cm}}$ 经 2:1 投影后的屏幕水平半轴 $a_{\text{px}} = \sqrt{2}\,k_{\text{iso}}\,R_{\text{cm}} \approx 0.9617\,R_{\text{cm}}$（竖向半轴 $b_{\text{px}} = a_{\text{px}}/2$）；以样板整图宽 `2048 px` 对齐 `1.0 UV_x` 得 $R_{\text{cm}} = \frac{2048\,\sigma_{\text{UV}}}{\sqrt{2}\,k_{\text{iso}}} \approx 2129.6\,\sigma_{\text{UV}}$。沿房间坐标轴延伸的天花灯带法向投影比例为 $\frac{2}{\sqrt{5}}\,k_{\text{iso}} \approx 0.6082\text{ px/cm}$，故 $R_{\text{band,cm}} = \frac{2048\,\sigma_{\text{UV}}}{0.6082} \approx 3367\,\sigma_{\text{UV}}$。

     | 光源项（来自 `5b7b4fd`） | 样板原始参数（UV / px） | 地面平面 `cm` 严谨换算与反算校验 | 正式工程 `cm` 锁定值 |
     |---|---|---|---|
     | 落地灯墙面近光半径 `wall_sigma_cm` | `0.095 UV`（水平半宽 `194.6 px`） | $0.095 \times 2129.6 = 202.3\text{ cm}$ → 取整 `200 cm`（反算 $a_{\text{px}}=192.3\text{ px} \approx 0.094\text{ UV}$） | **`200 cm`**（$k=1.65, w=0.54$） |
     | 落地灯墙面近光偏移 `wall_offset_cm` | `(575,700)→(575,610)`（$\Delta u=0,\Delta v=-90\text{ px}$） | $\Delta z = 90 / 0.68 = +132.4\text{ cm}$；等效地面投影点 `(-132, -132) cm`（反算 $\Delta u=0, \Delta v=-89.8\text{ px}$） | **`[0, 0, +132] cm`**（等效地面 `[-132, -132] cm`） |
     | 落地灯地面漫射半径 `floor_sigma_cm` | `0.16 UV`（水平半宽 `327.7 px`） | $0.16 \times 2129.6 = 340.7\text{ cm}$ → 取整 `340 cm`（反算 $a_{\text{px}}=327.0\text{ px} \approx 0.160\text{ UV}$，椭圆竖半轴 `163.5 px`） | **`340 cm`**（$k=1.75, w=0.22$） |
     | 落地灯地面光斑偏移 `floor_offset_cm` | `(575,700)→(630,770)`（$\Delta u=+55,\Delta v=+70\text{ px}$） | $\Delta x = \frac{55+140}{1.36} = +143.4\text{ cm}$、$\Delta y = \frac{140-55}{1.36} = +62.5\text{ cm}$（反算 $\Delta u=+54.4\text{ px}, \Delta v=+70.0\text{ px}$） | **`[+143, +63, 0] cm`**（灯座前侧地面） |
     | 天花灯带衰减宽度 `band_sigma_cm` | `0.021 UV`（法向半宽 `43.0 px`） | $43.0 / 0.6082 = 70.7\text{ cm}$ → 取整 `70 cm`（反算 $d_{\text{px}}=42.6\text{ px} \approx 0.0208\text{ UV}$） | **`70 cm`**（$k=1.35, w=0.24$） |
     | 天花灯带两段端点 `segments_local_cm` | `roof_left/right` 顶墙线段 | 直接绑定房间后侧两面顶墙交线（$z=280\text{ cm}$，折叠至等效投影线段） | **`[[0,0,0]→[900,0,0]], [[0,0,0]→[0,700,0]] cm`** |
     | 默认暖琥珀基准色 `color_rgb` | `vec3(1.0, 0.48, 0.16)` | 保持不变（色温灯线性插值至 `(0.95,0.88,0.76)`） | **`[1.0, 0.48, 0.16]`** |

---

### 5.4 设备专属像素动画全量规格表与品质一票否决红线

**全局动画约束**：
- **统一低帧美学**：所有序列帧像素特效锁定 **4–8fps** 步进切帧；仅 A3/C1 灯具开关的 0.3s 明暗过渡使用 Shader 连续插值。
- **视野外房间自动停帧**：`DeviceFXManager` 每帧比对 `Camera2D` 可见世界矩形与房间 AABB，视口外房间强制 `active_fx_nodes = 0`、`fx_cpu_ms = 0.0`。
- **「精简动画（纯静态模式）」总开关**：位于 PC/iPhone 设置页，默认关闭；开启后所有动态帧冻结为静态表征，A3/C1 控灯开关保留静态暖光晕，A7 告警保留高对比静态高亮徽标。
- **特效品质一票否决硬红线**：每一类设备特效必须达到 `5b7b4fd` 返工版柔和物理衰减与真实方向感水准，**严禁硬边缘几何块、假同心圆、廉价半透明贴片、敷衍占位效果**；验收须在 **iPhone 13 Pro 及 PC 实机逐类截图核验并签核归档（§7.3），任何一类未达标直接一票否决打回返工**。

| 类别 | 涵盖设备 | 触发条件（米家属性） | 像素动画表现与物理真实度要求 | 帧率 / 时长 | 静态降级 / 精简模式表现 | 明确禁止项（一票否决） |
|---|---|---|---|---|---|---|
| **A1** | 空调（壁挂 / 立式） | `on == true` | 沿出风口真实斜角方向（壁挂向下 30°–45°、立式扇形前吹）吹出细长像素风丝，随距离高斯衰减消散；按模式区分色温（制冷淡冰蓝、制热柔和暖橙、除湿浅青灰、送风素白） | 6fps 切帧 | 静态显示导风板打开 + 极淡出风口状态微光 | 禁止生硬矩形风块、禁止垂直乱飘、禁止不透明白条 |
| **A2** | 空气净化器 / 风扇 | `on == true` | 空净：底部微吸 + 顶部柔和上升洁净气流线自然消散；风扇：沿扇叶朝向吹出柔和弧形气流线自然消散（风速挡位对应 4/6/8fps） | 4–8fps 切帧 | 静态运行指示灯（绿/蓝）+ 顶部风口微亮 | 禁止假同心圆扩散、禁止廉价透明大箭头贴片 |
| **A3** | 智能吸顶灯 / 吊灯 / 落地灯 / 台灯 / 灯带 | `on == true`（经 `fixture_id` 驱动） | **三层独立拆分**：`sprite_off` ↔ `sprite_on` 同步 0.3s 平滑混合 + `room_lighting.gdshader` 经 Room-ID Buffer 裁剪的柔和物理衰减暖光晕，零溢出；关灯 0.3s 内灯罩与环境同步全暗 | 静态暖光 + 0.3s 平滑过渡 | 保留静态暖光晕，开关即时切换 | 禁止亮灯烘焙进 `night_base`、禁止跨房/遮挡漏光、禁止硬边圆盘与假同心圆 |
| **A4** | 电动窗帘 / 卷帘 | `current_position`（0–100%）变化或到位 | 按真实开合百分比从窗洞两侧向中间（或单向）逐帧平滑拉动窗帘褶皱，同步动态裁剪白天窗光投射面积 | 8fps 拉动切帧（到位静止） | 直接展示对应开合百分比的静态褶皱位置 | 禁止瞬移跳变、禁止脱离窗洞尺寸悬空绘制 |
| **A5** | 扫地机 / 热水器 / 洗衣机 / 加湿器等大家电 | `status == working / heating / cleaning` | 运行态克制微动画：扫地机在所属房间内小幅巡航+柔光指示点（回充归桩）；热水器加热时柔和温热微光脉冲（周期 1.5s）；加湿器出雾口轻柔上飘像素水雾自然消散 | 4–6fps 切帧 | 静态运行指示灯颜色区分（运行绿/待机琥珀/关灰） | 禁止夸张卡通气泡、禁止扫地机穿墙越出房间多边形 |
| **A6** | 智能电视 / 投影仪 | `on == true`（非熄屏待机） | 屏幕区域低频慢速像素画面柔和色彩变化，配合机身前方极微弱柔和屏幕反射微光（同样受 Room-ID Buffer 裁剪） | 4fps 慢速切帧 | 静态柔和暗屏微亮状态 | 禁止高频刺眼雪花屏、禁止纯色闪烁色块 |
| **A7** | 安防传感器 / 门锁异常 / 水浸 / 烟感 | 告警触发（未上锁告警 / 浸水 / 烟雾 / 异常闯入） | 柔和暖红/琥珀脉冲光晕（高斯衰减，呼吸周期 `1.4s`，峰值亮度增量 `≤ 0.45`，受 Room-ID Buffer 裁剪），配合设备顶部像素告警微标 | 6fps 呼吸脉冲 | 静态高对比红色轮廓与告警图标（绝不隐藏告警） | 禁止生硬红圆圈贴片、禁止告警溢到其他房间 |
| **B1** | 智能音箱 / 小爱音箱 | `playing_state == playing` | 音箱上方轻柔飘出 1–2 个小巧像素音符并随上升自然淡出；**强制降级红线：若米家无实时播放态属性上报或读回未知，自动降级为静态，严禁伪造假播放动画** | 5fps 切帧 | 静态外观 + 在线指示微点 | 禁止无法判断播放态时强行播音符、禁止大坨廉价贴图 |
| **C1** | 墙壁开关 / 普通插座 | `on == true`（含 14 台实测 `.sN` 多键子开关） | **双分支规则**：① 普通插座与非控灯开关：纯静态通断指示灯变色；② **标记 `controls_light=true` 的控灯墙壁开关：通过 `bound_fixture_ids[]` 路由按 A3 灯具特效处理**（支持单键控多灯与传统非智能灯，同样三层拆分 + 0.3s 同步明暗 + Room-ID 零漏光） | 普通：0fps 纯静态；控灯：同 A3（0.3s 过渡） | 普通纯静态；控灯保留静态暖光晕 | 禁止控灯开关缺失光晕、禁止普通插座乱加光晕 |

---

### 5.5 选中设备轮廓暖色外发光与层级隔离

在 `Layer5_SelectedDeviceGlow` 中对选中设备像素本体执行 8 邻域轮廓外扩 Shader，叠加 `#FFB43A` 暖色外发光（1–4 逻辑像素四阶透明度 `1.0 / 0.55 / 0.28 / 0.14`，完全对齐原型 v4），位于房间光照层（`Layer4`）之上、UI 标记层（`Layer6`）之下，绝不画圆圈框，也绝不与 A3 环境暖光混淆。

---

### 5.6 跨端原生插件规范（彻底锁定形态，排除 C# / .NET）

- **iOS 端原生插件形态**：固定采用 **`.gdip` 插件描述文件 + Swift 编译静态/动态框架 `.xcframework`**（`SmartHomeNative.gdip` + `SmartHomeNative.xcframework`），仅承接 RoomPlan / Keychain / Bonjour 三项薄能力，零业务逻辑。
- **Windows 端原生插件形态**：固定采用 **C++ GDExtension**（`win_platform.gdextension` + `libwin_platform.windows.x86_64.dll`），仅承接 Win32 `ReplaceFileW` / `FlushFileBuffers`、Windows Credential Manager 与原生 DNS-SD / mDNS 广播。
- **明确排除**：全项目（含 PC 与 iOS）**绝不引入 C# / .NET / Mono 运行时**。

#### (1) iOS 薄 Swift 插件接口契约（`SmartHomeNative.xcframework`）

| 模块 | 导出方法签名 | 异步回调信号 / 返回值 | 线程模型与错误码 |
|---|---|---|---|
| **RoomPlanBridge** | `check_capability() -> Dictionary`<br>`start_room_scan(home_id: String, room_id: String, share_ar_session: bool) -> int`<br>`pause_and_abort_room() -> int`<br>`finish_room_scan() -> Dictionary`<br>`build_merged_structure(room_ids: Array) -> Dictionary` | `scan_stage_changed(room_id, stage_code, wall_count, opening_count, closed_bool)`<br>`scan_interrupted(room_id, reason_code)`<br>`room_exported(room_id, cm_json_path, video_mp4_path)`<br>`merge_completed(merged_json_path)` / `merge_fallback_single_rooms(reason_code)` | `RoomCaptureSession` 在主线程视图层运行；`ARFrame.capturedImage` 投递至后台串行队列由 `AVAssetWriter` 异步编码 MP4；坐标转换与 JSON 写盘在后台队列完成后切主线程回调。<br>错误码：`ERR_NO_LIDAR(1001)`、`ERR_CAM_DENIED(1002)`、`ERR_SESSION_INTERRUPTED(1003)`、`ERR_MERGE_FALLBACK(1004)`、`ERR_VIDEO_WRITER(1005)` |
| **KeychainBridge** | `set_secret(service: String, account: String, value_utf8: String) -> int`<br>`get_secret(service: String, account: String) -> Dictionary`<br>`delete_secret(service: String, account: String) -> int` | 返回 `{ "ok": bool, "value": String, "err_code": int }`（`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`，分条存储，不进 iCloud 备份） | 线程安全快速调用。<br>错误码：`OK(0)`、`ERR_NOT_FOUND(2001)`、`ERR_KEYCHAIN_OS(2002)` |
| **BonjourBridge** | `start_browse(service_type: String) -> int`<br>`stop_browse() -> void`<br>`resolve_peer(peer_id: String) -> int` | `peer_found(peer_id, name, host, port, txt_dict)`<br>`peer_lost(peer_id)`<br>`local_net_denied(err_code)` | `Network.framework` (`NWBrowser`) 运行于独立 `DispatchQueue`，切后台自动停止、回前台自动重建。<br>错误码：`ERR_LOCAL_NET_DENIED(3001)`、`ERR_RESOLVE_TIMEOUT(3002)` |

**`Info.plist` 必配权限声明**：`NSCameraUsageDescription`（拍摄房间结构生成像素风户型图）、`NSLocalNetworkUsageDescription`（同家庭 Wi-Fi 连接电脑同步地图与上传采集数据）、`NSBonjourServices`（`["_smarthome._tcp"]`）。

#### (2) Windows C++ GDExtension 凭据与文件适配规范
- **Windows Credential Manager 强制规范**：
  - 持久作用域**唯一锁定 `CRED_PERSIST_LOCAL_MACHINE`**；
  - **强制按字段/Token 分条存储**，避免触发单条 `CRED_MAX_CREDENTIAL_BLOB_SIZE`（`2560` 字节）上限：
    - `SmartHomePixel/MiHome/user_meta`（`userId`、`cUserId`、`updated_at`）
    - `SmartHomePixel/MiHome/service_token`
    - `SmartHomePixel/MiHome/ssecurity`
    - `SmartHomePixel/MiHome/pass_token`
    - `SmartHomePixel/LanPair/<peer_id>`（`cert_der_b64`、`cert_fp`、`lan_bind_token`）
- **原子替换接口**：导出 `atomic_replace_file(target_path, staging_path)`（内含 `FlushFileBuffers`；目标文件尚不存在首次创建时调用 `MoveFileExW(tmp, dst, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)`，已有目标文件覆盖更新时调用 `ReplaceFileW(..., REPLACEFILE_WRITE_THROUGH)` + 3 次退避重试）。

---

## 6. 米家 `MiHomeGateway` 协议适配、分片轮询与异常处理规范（方案 A）

### 6.1 分层架构、放弃推送依据与合规红线

> **V1 放弃推送的明确技术依据**：经 SOP 第 5 步实测确认（详见 [MIJIA-API-SPIKE-REPORT.md](MIJIA-API-SPIKE-REPORT.md)），**方案 A 对接的 `mijiaAPI` 协议无官方 MQTT 推送接口**；而官方 Home Assistant 集成许可证仅限 HA 非商业使用且 OAuth 回调地址锁死 `homeassistant.local:8123`。因此 V1 明确放弃云端推送，采用「可见房间优先 + 20–30 条属性分片并发轮询」策略，并严格坚守**零 GPL 依赖、零 Home Assistant 源码**合规红线。

```mermaid
flowchart LR
    UI["PC / iPhone UI & DeviceRuntimeStore"] --> GW["MiHomeGateway（统一业务门面）"]
    GW --> Norm["DeviceNormalizer（14台.sN / 9台异常localip / 3台未分配 / 9类错误码）"]
    GW --> Poll["PollScheduler（可见房间优先 / 20-30条分片并发避6s超时）"]
    GW --> Spec["MiotSpecCache（83种 model 按哈希本地缓存）"]
    Poll --> Router["TransportRouter"]
    GW --> Router
    Router --> Cloud["CloudMiotTransport（V1 正式实现，纯原生 HTTP + RC4/SHA1）"]
    Router -.->|"V1 仅预留接口与钩子，二期实现"| Local["LocalMiioTransport（Stub）"]
    GW --> Auth["QrAuthFlow + 系统安全库分条存储（Win Cred / iOS Keychain）"]
```

- **二期预留接口**：抽象基类 `MiotTransportBase` 定义 `get_properties(items)`、`set_properties(items)`、`call_action(did, siid, aiid, in_params)`、`supports_device(device)`；V1 全部流量走 `CloudMiotTransport`，`LocalMiioTransport` 仅保留接口定义与 `supports_device() -> false` 占位类。

---

### 6.2 双端独立扫码登录与 RC4 / SHA1 请求加解密规范

1. **双端独立扫码登录与 200 天+ `passToken` 自动续期**：
   - PC 与 iPhone 各自独立发起二维码扫码登录，获取 `userId`、`cUserId`、`passToken`、`ssecurity`、`serviceToken` 后**按字段分条写入**本机系统安全库（绝不跨端传明文 Token）。
   - 依据实测数据：`passToken` 超过 200 天仍可在 **~748 ms** 内自动换取新 `serviceToken`。遇到 HTTP `401` 或 `-704010000` 时静默尝试续期 1 次；失败则清除会话并弹出「米家登录已过期，请重新扫码登录」。
2. **RC4 / SHA1 / Nonce 请求加解密精确口径（`MiotCrypto`）**：
   - **`nonce` 构成**：8 字节密码学安全随机字节 + 4 字节大端无符号整数分钟时间戳 `uint32_be(floor(unix_timestamp_sec / 60))`，拼接为 12 字节后编码为 `nonce_b64 = Base64(nonce_bytes)`。
   - **`signed_nonce` 生成**：`signed_nonce_bytes = SHA256(Base64Decode(ssecurity) || Base64Decode(nonce_b64))`，编码为 `signed_nonce_b64 = Base64(signed_nonce_bytes)`。
   - **RC4 密钥流规范**：以 `signed_nonce_bytes` 作为密钥初始化标准 RC4 256 字节 S-Box，**强制先生成并丢弃前 1024 字节 keystream**，再用后续密钥流对参数明文（加密）或响应密文（解密）逐字节异或。
   - **SHA1 签名拼接顺序（`rc4_hash__` 与 `signature`）**：
     1. 构造明文参数表 `params`（含 `data` JSON 字符串），按参数 key 字典序升序排列为 `k1=v1&k2=v2...`；
     2. 计算明文摘要 `rc4_hash__ = Base64(SHA1(join("&", [HTTP_METHOD, URI_PATH, sorted_plain_params, signed_nonce_b64])))`，并将其加入 `params`；
     3. 使用上述丢弃前 1024 字节后的 RC4 实例对 `params` 中除 `_nonce` 外的全部 value（含 `data` 与 `rc4_hash__`）加密并 Base64 编码，得到 `enc_params`；
     4. 对 `enc_params` 按 key 升序拼接，计算最终 `signature = Base64(SHA1(join("&", [HTTP_METHOD, URI_PATH, sorted_enc_params, signed_nonce_b64])))`；
     5. 请求表单提交 `{ "_nonce": nonce_b64, "signature": signature, ...enc_params }`；响应体使用同一 `signed_nonce_bytes` 初始化的新 RC4 实例（同样丢弃前 1024 字节）解密还原 UTF-8 JSON。
   - **离线测试向量强制门禁**：`app/tests/unit/m2/test_miot_crypto.gd` 内置 3 组固定 `(ssecurity, nonce_b64, method, uri_path, data_json)` 离线标准向量，验证 `signed_nonce_b64`、`rc4_hash__`、密文 `data`、`signature` 及响应解密结果在 Windows 与 iOS 上逐字节 100% 一致。

---

### 6.3 家庭 / 房间 / 设备同步与 MIoT Spec 本地缓存

- **全量清单同步**：调用 `v2/homeroom/gethome` 与分页 `home/device_list` 拉取全部家庭与设备（实测 4 家庭 / 127 设备全量约 **1,447 ms**）。拉取完成后走第 3.6 节云端对账不可撤销事务（双槽位原子提交 + `UNDO_BARRIER` + `PlacementMemory` 自动复原/换房检测）。
- **MIoT Spec 本地缓存（83 种真实 `model`）**：按 `model` 哈希缓存标准 `urn` 属性与动作定义至 `cache/miot_specs/<model_hash>.json`（TTL 14 天，支持手动刷新）；真实环境 127 台设备归并至 **83 种 `model`**，缓存命中后冷启动零重复拉取。

---

### 6.4 可见房间优先与 20–30 条分片并发读（规避实测 6s 超时上限）

依据 [MIJIA-API-SPIKE-REPORT.md](MIJIA-API-SPIKE-REPORT.md) 实测数据（10 条属性约 `~190 ms`，50–160 条直接撞米家云端 6s 服务端超时）：

1. **三级优先级队列**：
   - **P0（最高优先）**：当前屏幕可见房间内全部设备的展示属性（操作卡打开期间焦点设备按 `2.5s` 轮询）。
   - **P1（次优先）**：当前家庭其他非可见房间关键摘要属性（`12s–15s` 背景轮询）。
   - **P2（暂停/低频）**：非当前选中家庭不轮询；连续 3 轮无响应的离线设备降频至 `60s` 探活；**App 退至后台立即停止全部轮询**，切回前台瞬间触发 P0 可见房间快刷。
2. **分片大小、并发窗口与 6s 熔断**：
   - 每次 `miotspec/prop/get` 严格切分为 **`20–30` 条/批**（默认 **`24` 条/批**）；
   - 并发窗口：`PC = 4` 路、`iPhone = 3` 路；
   - 客户端软超时告警 `5.5s`、硬超时熔断 `6.0s`；触发超时后自动将批次动态降至 `20` 条，并将连续 2 次超时设备隔离至独立慢速批次。

---

### 6.5 真实环境边界数据兼容与统一 `code=1` 写路径状态机

1. **4 类实测边界数据兼容规范**：
   - **14 台 `.sN` 子设备**：统一字符串主键 `did:<mijia_did>`，拆出 `parent_did` 与 `sub_index`，支持每键独立摆位与独立配置 `controls_light` + `bound_fixture_ids[]`。
   - **9 台异常 `localip`（8 台 IPv6 + 1 台公网 IPv4）**：V1 纯云端通信不做私网 IPv4 校验与建连，仅清洗后存 `last_localip_readonly` 留作二期参考。
   - **3 台未分配房间设备**：标记 `unassigned = true` 收敛至家庭级「未分配设备」分组，PC 端放置前先选目标房间再落位（见 §4.2）。
   - **83 种 `model` 异构 Spec**：对缺失扩展属性的型号按 Spec 动态裁剪控件，缺失播放态的 B1 音箱自动降级静态。
2. **统一 `code=0` / `code=1` 写路径状态机（严格规范）**：
   - **`code == 0`（明确成功）**：立即结束 `busy`、判定控制成功并更新 UI 状态；800ms 后发起 1 次静默只读查询用于校准界面细节数值，**绝不因本次读回滞后而反向报错或回滚已成功的 UI 状态**；**后续正常周期轮询仍会按设备实时上报状态覆盖界面显示**。
   - **`code == 1`（已受理未确认）**：严禁当硬失败也严禁盲目当成功！操作卡保持状态反馈并展示中性提示 **`已发送，等待设备响应`**，按设备品类启用差异化只读核验窗口：
     - **灯具 / 墙壁开关 / 插座（A3 / C1）**：`1.2 s` 后发起只读核验；
     - **窗帘 / 扫地机（A4 / A5 移动机构）**：`5–8 s` 核验窗口（第 `3.0 s` 预读 1 次，若未到位则第 `8.0 s` 终读 1 次）；
     - **其他品类（A1 空调 / A2 空净风扇 / A5 热水器等 / A6 电视 / B1 音箱）**：`2.5 s` 后发起只读核验。
     - 窗口内读回已达目标态 → 切换为成功态并清除提示；**超时仍未确认 → 结束等待，操作卡展示中性提示 `设备没确认，请查看实际状态`，严禁提示「请再点一次」，且绝不自动重发写指令**。
   - **读路径遇到单项 `code == 1`**：保留该属性上一次有效值并标 `stale_prop = true`，不报错、不拖垮同批其他属性。

---

### 6.6 完整实测错误码映射表与 UI 降级行为

| 场景 / 实测错误码 | 语义说明 | 日志级别 | UI 反馈行为（纯中文，对齐原型 v4） | 自动重试策略 |
|---|---|---|---|---|
| `ERR_NET_OFFLINE` | 无网络连接 / DNS 失败 | `WARN` | 顶部居中 3.5s 浮条「米家离线，当前是 HH:MM 的状态」；操作卡红条「米家离线，暂时不能控制」并禁控 | 否（网络恢复/回前台重连） |
| HTTP `401` / **`-704010000`** | 未授权 / Token 过期或权限拒绝 | `ERROR` | 先用 `passToken` 静默续期 1 次（实测 ~748ms）；仍失败弹「米家登录已过期，请重新扫码登录」并禁控 | 续期仅 1 次，写指令不重试 |
| **`-704090001`** / `isOnline=false` | 设备离线或不可达 | `INFO` | 地图图标与列表呈现离线灰态；操作卡提示「设备已离线，暂时不能控制」并禁控 | 否 |
| **`-704083036`** / `ERR_TIMEOUT_6S` | 设备端操作超时 / 云端 6s 熔断 | `WARN` | 读：自动降批至 20 条/隔离慢设备不弹打扰；写：立即报错「设备响应超时，请再点一次」 | 读下轮调度；**写绝不重试** |
| **`-704030013`** | 属性不可读 | `INFO` | 从该设备轮询白名单剔除该属性，不影响其他属性正常展示 | 否 |
| **`-704040002`** / **`-704040003`** | 服务不存在 / 属性不存在 | `WARN` | 标记本地 Spec 缓存需刷新，降级隐藏不兼容控件 | 否 |
| **`-704040999`** | 特性不支持 / 固件未实现 | `WARN` | 读：忽略该属性；写：操作卡提示「该设备不支持此调节」 | **写绝不重试** |
| **`-704220008`** | 参数值无效（越界/类型不符） | `WARN` | 操作卡提示「参数超出设备支持范围」 | **写绝不重试** |
| **`-704220043`** | 当前模式下属性值不可设置 | `WARN` | 操作卡提示「当前模式下无法执行该调节」 | **写绝不重试** |
| HTTP `429` | 云端限流 | `WARN` | 轮询周期临时退避（×2，上限 60s）并降并发至 1；写报错「操作太快了，请稍后再试」 | **写绝不重试** |
| **`code = 1`** | 已受理未确认 | `INFO` | 读：保旧值不报错；写：显示「已发送，等待设备响应」，按品类读回窗口（1.2s / 2.5s / 5–8s）核验，超时显示「设备没确认，请查看实际状态」（**严禁提示「请再点一次」**） | **绝不重发写指令** |
| PC 不可达 / 地图校验失败 | Bonjour 未发现 PC / `manifest.json` 校验失败 | `INFO`/`WARN` | 分别弹 3.5s 浮条「电脑未开机，地图暂不更新，设备仍可控制」或「地图更新失败，现在显示的是旧地图」（后者在「更多」提供「重试更新地图」） | 仅手动重试或下次切回前台 |

---

## 7. 性能预算与逐项验收标准

### 7.1 真实规模量化性能预算表（全部可测量、可复现）

> **测试基线环境**：**iPhone 13 Pro（iOS 27.2.1+，省电稳定档，关闭低电量模式，家庭 Wi-Fi 6 局域网 RTT ≤ 30ms）** + **Windows 10/11 PC（基准核显 16GB RAM 及独显对照机）**，加载真实规模 **4 家庭 / 15 房间 / 127 台设备 / 83 种 `model`**，按日常间歇使用口径采样。

| 指标维度 | 指标项 | iPhone 13 Pro 硬阈值 | Windows PC 硬阈值 | 精确工具与可复现测量方式 |
|---|---|---|---|---|
| **启动与切换** | 冷启动至首屏像素地图可交互 | ≤ `2.0 s`（5 次均值，P95 ≤ `2.3 s`） | ≤ `1.8 s`（P95 ≤ `2.0 s`） | 系统启动时钟至首帧 `WorldRenderer.map_ready` 信号埋点时间戳差（加载本地地图包，不阻塞等云端全量返回） |
| **启动与切换** | 切换家庭（4 家庭互切 20 次）耗时 | ≤ `400 ms`（P95） | ≤ `250 ms`（P95） | 点击家庭切换至新家庭首帧 `RenderingServer.frame_post_draw` 埋点差 |
| **渲染帧率** | 全屋平移、0.35s 房间放大与开关灯过渡 | `60 fps`（P99 帧时间 ≤ `16.6 ms`，单帧 GPU ≤ `10.0 ms`，掉帧率 < `1.0%`） | `60 fps`（P99 ≤ `16.6 ms`） | Xcode Instruments Core Animation / Metal System Trace & Godot Profiler 采样 60 秒 |
| **内存与显存** | 运行峰值物理内存（Dirty Memory / RSS） | ≤ `380 MB` | ≤ `650 MB`（不含独立 3DGS 子进程） | Xcode Instruments Allocations / VM Tracker（15 房间 + 127 设备运行态） |
| **内存与显存** | 纹理显存（VRAM）与单屏 Draw Call | VRAM < `180 MB`（按 §5.2 算账约 `110.6 MB`）；静止帧 Draw Call ≤ `90` / **动态帧（含 Room-ID 镜像世界）≤ `145`** | VRAM ≤ `300 MB`；静止帧 ≤ `110` / **动态帧 ≤ `180`** | Godot `Performance.RENDER_VIDEO_MEM_USED` & `RENDER_TOTAL_DRAW_CALLS_IN_FRAME`（区分相机/动态精灵静止帧与动态更新帧分别采样） |
| **动画开销** | 正常模式（4–8fps + 视野外停帧）单帧动画 CPU | ≤ `1.2 ms / frame`（视野外房间 `0.0 ms`） | ≤ `0.8 ms / frame` | `DeviceFXManager` 内置微秒级埋点采样 1000 帧 P95 |
| **动画开销** | 开启「精简动画（纯静态模式）」后 CPU 与功耗 | 动画 CPU ≤ `0.1 ms / frame`；10 分钟均值整机功耗降幅 ≥ `15%` | 动画 CPU ≤ `0.1 ms / frame` | Xcode Instruments Energy Log 同场景 10 分钟 A/B 对比（亮度固定 50%，关闭其他后台 App） |
| **米家网络** | 127 设备中可见房间首轮全量状态刷新耗时 | ≤ `2.5 s`（P95；20–30 条分片，6s 超时率 `0%`） | ≤ `2.5 s`（P95） | Wi-Fi 6（RTT ≤ 30ms）真实账号 10 轮冷刷抓包与网关时间戳统计 |
| **米家网络** | 单次控制端到端 UI 反馈（`code=0` 路径） | ≤ `1.5 s`（P95，Wi-Fi 6 RTT ≤ 30ms） | ≤ `1.5 s`（P95） | 操作卡点击至收到 `code=0` 并更新 UI 埋点统计 30 次 |
| **存储与同步** | 单家庭地图包体积与 PC 双槽位原子保存耗时 | 地图包 ≤ `60 MB`；`replaceItemAt` 切换 ≤ `80 ms` | 地图包 ≤ `60 MB`；双槽位保存 ≤ `120 ms`（P95） | `du`/文件总字节统计；PC 连续 100 次编辑提交 `dual_slot_store` 耗时分布 |
| **长稳与温控** | 30 分钟连续日常间歇交互（每分钟切房/控灯/切昼夜 ≥ 10 次） | `0` 崩溃、`0` OOM、30 分钟均值帧率 ≥ `55 fps`、iOS 热状态 `ProcessInfo.thermalState <= .fair` | `0` 崩溃、30 分钟内存净增长 < `10 MB` | Xcode Instruments 30 分钟自动化交互轨迹 + `ProcessInfo.thermalState` 日志采样 |

---

### 7.2 逐项可运行 / 可核验验收清单（Exit Criteria）

全部 **9 大类门禁** 100% 达标方可放行 V1；其中 **`V1-ACC-04` 与 `V1-ACC-05` 为硬性一票否决项**，必须完成真机截图审查并签署归档表（§7.3）。

| 验收编号 | 验收类别 | 具体核验项与定量通过线 | 可运行验证命令 / 实机操作步骤 |
|---|---|---|---|
| **V1-ACC-01** | **原型 v4 交互与 94 项对齐** | 完整覆盖 `0156687` 全部 29 态与 94 项行为 + 首次无地图空状态引导；顶部居中 3.5s 单槽位浮条与左下角 `‹ 返回全屋` 矩形交集面积 `== 0`；**产品界面英文字符匹配数 `== 0`**。 | 真渲染器跑 GUT UI 全量套：`godot --path app --rendering-driver opengl3 -s addons/gut/gut_cmdln.gd -gdir=res://tests/ui -gexit -gjunit_xml_file=artifacts/verify/m7_ui_junit.xml`（`0 failures`）+ 对照 29 态截图复核。 |
| **V1-ACC-02** | **数据 Schema、多家庭隔离与双槽位安全** | 持久化文件 0 像素裁剪字段；4 家庭工作区完全隔离；50 次强杀注入双槽位恢复率 `100%`（含首次 `MoveFileExW` 创建与后续 `ReplaceFileW` 覆盖）；云端对账压入 `UNDO_BARRIER` 且 0 幽灵设备回滚；放置确认不进 Undo；未分配设备先选房再确认；**防半成品发布专项用例**：存在 `has_unpublished_user_edits == true` 未发布用户编辑草稿时，清空待确认设备不触发发布，待用户点击「完成编辑」或「主动退出编辑模式」后再一次性合并递增对应 `home_id` 的 `map_version` 并发布。 | `godot --headless --path app -s addons/gut/gut_cmdln.gd -gdir=res://tests/unit/m1 -gexit` + `python tools/fault_inject_dual_slot.py --runs=50`（50/50 通过）。 |
| **V1-ACC-03** | **室内光照零溢出（含 2.5D 遮挡专项）** | ① 15 房间（含 L 形凹多边形）单房全开灯时，相邻关灯房与室外留白 `leak_pixels == 0`（`ΔRGB == 0`）；② **前后房间存在 2.5D 立体遮挡专项用例**：后排房间 A 全开灯、前排房间 B 关灯且 B 的高墙/高柜遮挡 A 的部分投影区域时，前排遮挡物与房间 B 像素暖光增量严格为 `0`（`occluder_leak_pixels == 0`）。 | 真渲染器执行：`godot --path app --rendering-driver opengl3 --script res://tools/verify_render_lighting.gd -- --case=all_including_25d_occlusion --out=artifacts/verify/m7_lighting`（自动落盘 `Viewport.get_texture().get_image()` 对比 PNG 与 `report.json`，断言 `leak_pixels == 0 && occluder_leak_pixels == 0`）。 |
| **V1-ACC-04** | **【一票否决】全灭夜景底图与逐灯关灯全暗核验** | ① `asset_validator.py` 返回 `0`（所有 `night_base` 零烘焙亮灯、所有 `light_fixtures[]` 三层资产齐全）；② **在 iPhone 13 Pro 与 PC 实机对每盏灯具（含 C1 控灯开关关联灯体）逐盏执行「开灯 → 关灯」截屏对比**，确认 0.3s 内灯罩本体与周围环境光完全同步归暗至全灭冷蓝基调，`max_delta_rgb == 0`，**绝无任何“灯关了底图灯罩还亮”残留**。 | `python app/tools/asset_validator.py --assets=app/assets` + 真机逐灯全灭态对比截图审查并签署归档至 `docs/qa/v1-signoff-<YYYYMMDD>-<sha>.md`；**任意 1 盏灯未达标直接一票否决打回返工**。 |
| **V1-ACC-05** | **【一票否决】设备特效真实度真机逐项截图核验** | 在 **iPhone 13 Pro 与 PC 实机**对 **A1（冷/暖/除湿）、A2（空净/风扇）、A3（灯具）、A4（窗帘）、A5（扫地机/热水器等）、A6（电视）、A7（安防告警）、B1（音箱有播放态 & 无播放态静态降级）、C1（普通插座纯静态 & 控灯开关多灯转 A3）** 逐项截屏与录屏核验：必须达到 `5b7b4fd` 柔和物理衰减与真实方向感水准，**0 处硬边几何块、0 处假同心圆、0 处廉价半透明贴片、0 处敷衍占位**；视野外 `active_fx_nodes == 0`；精简模式 0 动态切帧。 | 真渲染器输出基线帧序列 `godot --path app --rendering-driver opengl3 --script res://tools/verify_render_fx.gd -- --out=artifacts/verify/m7_fx` + **iPhone 13 Pro & PC 真机逐类截图审查并签署归档至 `docs/qa/v1-signoff-<YYYYMMDD>-<sha>.md`**；**任何 1 类未达标直接一票否决打回返工**。 |
| **V1-ACC-06** | **米家协议与 127 设备边界实测** | 双端独立扫码登录且分条存安全库（磁盘/日志 Token 扫描命中数为 `0`）；离线 3 组 RC4/SHA1 向量全过；拉取真实 4 家庭 / 15 房间 / 127 设备 / 83 种 `model` 零崩溃；14 台 `.sN`、8 台 IPv6 + 1 台公网 IPv4 `localip`、3 台未分配、9 类实测错误码全部通过；单批 `prop/get` 严格 20–30 条且 0 次 6s 超时；`code=0` 不因读回滞后报错、`code=1` 按品类核验窗口（1.2s / 2.5s / 5–8s）并超时提示「设备没确认，请查看实际状态」（无「请再点一次」）；控制失败 0 次后台重试。 | `godot --headless --path app -s addons/gut/gut_cmdln.gd -gdir=res://tests/unit/m2 -gexit` + 真实账号抓包与 `verify_mijia_live.gd` 实测日志归档。 |
| **V1-ACC-07** | **iOS 薄插件、纯 TLS 同步、离线内存对账与采集闭环真机测试** | iPhone 13 Pro 完成首次配对（二维码自签 P-256 证书 + `TLSOptions.client(cert)` + 确定性 6 位短码核对 + HMAC-SHA256，伪造证书被拒）、`manifest.json` 篡改整包拒收、`replaceItemAt` 原子切换与半写 `staging/` 恢复；**iPhone 离线内存对账专项用例**：PC 关机/旧地图下，米家删设备内存隐藏、增设备归所属房或「未分配设备」且标待确认禁控、对账前后本地磁盘地图包全部文件 SHA-256 严格不变；完成 2 房间扫描（含房间级中断重拍、阶段性状态文案、`ARFrame.capturedImage` + `AVAssetWriter` 录像无相机冲突、`StructureBuilder` 合并 & 单房降级 PC 门洞拼接双路径全测）；非 LiDAR 设备优雅退化。 | iPhone 13 Pro + Windows PC 真机端到端实测录屏与 M2.5/M5/M6 日志归档（含离线对账前后本地地图包 SHA-256 校验输出）。 |
| **V1-ACC-08** | **真实规模性能压测** | 第 7.1 节全部 11 项硬阈值 100% 达标（60fps、VRAM ≤ 180MB、RAM ≤ 380MB、30 分钟 `thermalState <= .fair`）。 | Xcode Instruments 导出 `.trace` 摘要报告 + Windows Profiler CSV 报告归档。 |
| **V1-ACC-09** | **许可证、原生形态与合规审计** | 全仓库与导出包 **0 个 GPL/AGPL/LGPL 传染库、0 行 Home Assistant 源码、0 个 C# / .NET 依赖**；iOS `.gdip` + `.xcframework` 与 Windows C++ GDExtension 形态合规；`Info.plist` 权限完整。 | `python tools/audit_licenses.py --strict --out=artifacts/verify/m7_license.json`（Exit Code `0`）。 |

---

### 7.3 一票否决项（`V1-ACC-04` / `V1-ACC-05`）人工签核归档规范与标准模板

每次发布候选版本执行真机终验时，质量经理与主人须将截屏核验结论归档至仓库路径：  
**`docs/qa/v1-signoff-<YYYYMMDD>-<short_sha>.md`**（对应真机截图存放于同目录子文件夹 `docs/qa/assets/<YYYYMMDD>-<short_sha>/`，并在 `docs/README.md` 登记）。

标准 Markdown 签核模板如下：

```markdown
# 智能家居像素风 V1 真机一票否决项人工签核表

- **被测提交 SHA**：`<git_sha>`
- **测试设备**：iPhone 13 Pro（iOS 27.2.1+） / Windows PC（<GPU型号>）
- **测试环境规模**：4 家庭 / 15 房间 / 127 台设备 / 83 种 model
- **签核结论**：`PASS` / `VETOED（打回返工）`

## 一、`V1-ACC-04` 全灭夜景底图与逐灯关灯全暗核验（一票否决）
| 房间 | 灯具 / 控灯开关（`fixture_id`） | 测试端 | 开灯截图路径 | 关灯 0.3s 后全灭截图路径 | 底图无亮斑残留 | 灯体与环境同步全暗 | 结论 |
|---|---|---|---|---|---|---|---|
| 客厅 | `fix_living_floor_01`（落地灯） | iPhone 13 Pro / PC | `assets/.../living_floor_on.png` | `assets/.../living_floor_off.png` | 是/否 | 是/否 | PASS/VETO |

## 二、`V1-ACC-05` 设备特效真实度逐类核验（一票否决）
| 类别 | 测试设备名与场景 | 测试端 | 截图/录屏路径 | 物理衰减与方向感达标（看齐 `5b7b4fd`） | 无硬边/假同心圆/廉价贴片/跨房漏光 | 结论 |
|---|---|---|---|---|---|---|
| A1 | 客厅空调（制冷/制热/除湿） | iPhone 13 Pro / PC | `assets/.../fx_a1.png` | 是/否 | 是/否 | PASS/VETO |
| A2 | 空气净化器 / 风扇 | iPhone 13 Pro / PC | `assets/.../fx_a2.png` | 是/否 | 是/否 | PASS/VETO |
| A3 | 吸顶灯 / 落地灯 / 灯带（含 2.5D 遮挡） | iPhone 13 Pro / PC | `assets/.../fx_a3.png` | 是/否 | 是/否 | PASS/VETO |
| A4 | 客厅窗帘（0%→70%→100%） | iPhone 13 Pro / PC | `assets/.../fx_a4.png` | 是/否 | 是/否 | PASS/VETO |
| A5 | 扫地机 / 热水器 / 加湿器 | iPhone 13 Pro / PC | `assets/.../fx_a5.png` | 是/否 | 是/否 | PASS/VETO |
| A6 | 客厅电视（播放微光） | iPhone 13 Pro / PC | `assets/.../fx_a6.png` | 是/否 | 是/否 | PASS/VETO |
| A7 | 门锁异常 / 水浸告警脉冲 | iPhone 13 Pro / PC | `assets/.../fx_a7.png` | 是/否 | 是/否 | PASS/VETO |
| B1 | 小爱音箱（播放态 & 无播放态降级静态） | iPhone 13 Pro / PC | `assets/.../fx_b1.png` | 是/否 | 是/否 | PASS/VETO |
| C1 | 普通插座（纯静态） & 控灯开关（多灯转 A3） | iPhone 13 Pro / PC | `assets/.../fx_c1.png` | 是/否 | 是/否 | PASS/VETO |

## 三、签核栏
- **质量经理签核**：`<姓名>` ｜ 日期：`<YYYY-MM-DD>`
- **主人终审签核**：`<姓名>` ｜ 日期：`<YYYY-MM-DD>`
```

---

## 8. 边界防坑清单与工程风险登记簿

| 编号 | 高发工程坑位 | 触发场景 | 后果 | 代码级防坑方案 |
|---|---|---|---|---|
| **PIT-01** | **夜景底图烘焙亮灯（已实机踩坑）** | 美术或烘焙管线把亮灯灯罩画进 `night_base` | 关灯后环境暗了，但画里灯罩依旧发亮 | 程序化烘焙仅生成全灭冷蓝 `night_base`；灯具全部拆进 `light_fixtures[]` 三层资产；CI 接入 `asset_validator.py` 阻断亮斑像素 |
| **PIT-02** | **2.5D 立体遮挡跨房漏光** | 前排关灯房间 B 的高墙/高柜在斜角投影上遮住后排开灯房间 A 的地板 | 仅用地板多边形裁剪会导致后排 A 的暖光穿模照亮前景 B 的家具表面 | 引入与主场景同 `y_sort` 的 `RoomIDSubViewport`（`FORMAT_R8`、`FILTER_NEAREST`），Layer3 立体精灵逐像素覆写 `room_mask_id`；`V1-ACC-03` 专项像素差分拦截 |
| **PIT-03** | **光照单位混用与缩放畸变** | Shader 按屏幕 UV 固定半径算光晕，且落盘像素裁剪多边形 | 相机放大或跨屏分辨率切换时，灯光物理半径畸变且像素裁剪脱节 | 持久化 Schema 严禁出现任何像素裁剪多边形字段；所有 `sigma`/`offset` 统一以 `cm` 存储并在世界逻辑坐标算距；裁剪多边形由 `polygon_cm`/墙厚/层高在内存确定性派生 |
| **PIT-04** | **15 房间超大底图撑爆 iPhone 显存** | 把 `2720×1530` 定妆参考图当成单房运行时纹理直接常驻 15 间 | iPhone 13 Pro 显存暴涨触发 OOM 闪退 | `2720×1530` 仅作定妆参考；公共图集随 App 包预压缩 ASTC 4×4，地图包仅下发增量烘焙底图（常驻可见+相邻 6 间 RGBA8 约 `24.0 MB`），计入主视口与同尺寸 Room-ID Buffer 后峰值约 `110.6 MB < 180 MB` |
| **PIT-05** | **多键墙壁开关 `.sN` 与单键控多灯** | 实测 14 台 `.sN` 子开关中单键需控制多盏筒灯或传统非智能灯 | 无法表达一对多控灯，或把多键合并错乱 | 独立建模 `light_fixtures[]`；每个 `.sN` 独立成条，C1 控灯开关通过 `bound_fixture_ids[]` 多选绑定任意智能/非智能灯体 |
| **PIT-06** | **米家 6s 超时与 `code=1` 误导重复点击** | 实测 50–160 条属性必撞 6s 上限；慢设备（窗帘/扫地机）写指令返回 `code=1` | 整批超时全变离线，或提示「请再点一次」导致用户连点两次反而关掉设备 | 严格 20–30 条分片并发（默认 24）；`code=0` 直接成功不因读回滞后报错；`code=1` 显示「已发送，等待设备响应」，按品类读回窗口（1.2s / 2.5s / 5–8s）核验，超时仅提示「设备没确认，请查看实际状态」且绝不提示「请再点一次」 |
| **PIT-07** | **云端对账撕裂撤销栈吐出幽灵设备** | 米家远端删了一台设备后，用户在 PC 编辑器里连续按 `Ctrl+Z` | 撤销补丁把远端已删除设备重新塞回地图变成幽灵设备 | 云端对账作为不可撤销系统事务同双槽位落盘，在 `undo_stack.json` 压入不可跨越 `UNDO_BARRIER`；常规补丁遇失效引用自动跳过并弹 3.5s 顶部提示 |
| **PIT-08** | **Windows 文件句柄占用与崩溃半写损坏** | Defender 短暂锁文件、首次创建目标文件不存在，或写草稿中途断电 | JSON 写到一半截断，地图与撤销栈永久损坏 | 锁定唯一按 `home_id` 隔离的双槽位法（`slot_A`/`slot_B`），写满非活动槽位逐文件 `FlushFileBuffers` 后首次创建用 `MoveFileExW(MOVEFILE_REPLACE_EXISTING\|MOVEFILE_WRITE_THROUGH)`、已有指针覆盖用 `ReplaceFileW`（带 3 次退避重试）原子切换 `active_pointer.json`；启动哈希校验失败自动回退另一健康槽位 |
| **PIT-09** | **Windows Credential Manager 单条 Blob 超限** | 把全部米家 JSON 与所有配对密钥塞进同一条凭证 | 超过 `2560` 字节 `CRED_MAX_CREDENTIAL_BLOB_SIZE` 导致写入失败 | 写死 `CRED_PERSIST_LOCAL_MACHINE`，按字段/Token 分条写入独立 TargetName |
| **PIT-10** | **RoomPlan 同步录像抢占相机 & 多房合并漂移** | 扫描时另启 `AVCaptureSession` 录视频，或跨会话强拼不连续扫描 | ARKit 相机冲突黑屏闪退，或合并出重影歪斜户型 | 写死通过 `ARFrame.capturedImage` + `AVAssetWriter` 后台异步写盘；房间级断点续拍（中断房重拍）；优先 iOS 17+ 共享 `ARSession` + `StructureBuilder`，失败/超差自动降级导出单房 cm JSON 由 PC 门洞配对引导拼接 |
| **PIT-11** | **待确认设备状态机死循环与漏同步** | 放置确认进了撤销栈导致 Ctrl+Z 反复弹阻塞框，或未分配设备找不到房间 | 编辑流程死锁，或确认完毕后手机一直拿不到新地图 | 未分配设备放置前强制先选目标房间；放置确认严禁进撤销栈；待确认全清后系统自动递增该家庭 `map_version` 并触发发布同步 |
| **PIT-12** | **iOS 切后台导致 Bonjour 假死** | App 切回桌面再切回前台，原 `NWBrowser` 句柄已失效 | 误报「电脑未开机」，长期不更新地图 | Swift 插件在 `didEnterBackground` 主动停浏览、`willEnterForeground` 重建新 `NWBrowser` 实例并比对 TXT `homes_ver` |
| **PIT-13** | **PC 3DGS 预览撑爆核显机器** | 低配笔记本核显打开采集核对加载 3DGS | 主编辑器卡死或显卡驱动重置 | 独立子进程运行并在启动前检测 VRAM；VRAM < 4GB 或集显直接自动降级为视频关键帧预览 |
| **PIT-14** | **B1 音箱无播放态上报伪造动画** | 部分小爱音箱 Spec 无可读 `playing-state` | 没放歌时画面乱飘音符 | 仅当 Spec 存在可读播放态且明确返回 `playing` 时播音符，否则强制自动降级静态 |

---

## 附录：术语与命名规范速查

- **`MiHomeGateway`**：方案 A 统一米家接入网关门面（参考 `Do1e/mijia-api` 公开协议纯原生实现，零 GPL / 零 HA）。
- **`CloudMiotTransport` / `LocalMiioTransport`**：V1 云端传输实现 / 二期局域网直连预留传输接口。
- **`light_fixtures[]` / `fixture_id` / `bound_fixture_ids[]`**：独立物理灯具实例层；A3 智能灯通过 `fixture_id` 绑定，C1 控灯墙壁开关通过 `bound_fixture_ids[]` 支持单键控多灯与传统非智能灯。
- **`night_base` / `sprite_off` / `sprite_on` / `light_layer`**：程序化烘焙的全灭夜景底图与灯具三层独立拆分资产及渲染层命名。
- **`RoomIDSubViewport`（Room-ID Buffer）**：由 `polygon_cm` 动态派生底图多边形 + Layer3 同 y-sort 立体精灵输出的 `FORMAT_R8` 逐像素房间 ID 缓冲，保障跨房与 2.5D 遮挡绝对零漏光。
- **`slot_A` / `slot_B` / `active_pointer.json`**：按 `home_id` 隔离的 PC 唯一双槽位同事务原子落盘协议（Windows `ReplaceFileW`）。
- **`UNDO_BARRIER`**：云端设备对账事务压入 `undo_stack.json` 的不可跨越撤销屏障，防止撤销回滚出幽灵设备。
- **`CaptureSessionState` / `ViewerControlState`**：iPhone 端完全解耦的纯采集状态机与查看控制状态机。
- **A1–A7 / B1 / C1**：V1 设备专属像素动画分类编码（A1 空调、A2 空净/风扇、A3 灯具、A4 窗帘、A5 大家电、A6 电视、A7 安防告警、B1 音箱/小爱、C1 插座/开关，其中控灯墙壁开关通过 `bound_fixture_ids[]` 路由至 A3）。
