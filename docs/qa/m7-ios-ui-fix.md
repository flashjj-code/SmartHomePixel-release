# M7 iPhone 房间采集 UI 返工与 1.0.4 验收记录

> 基线：正式电脑端 master `6f27aa4`（本分支已合入，合并提交 `7a74cbd`；未改电脑端、未合并 master）。  
> 分支：`feat/m7-ios-ui-fix`；代码状态 `367bca0`（本文件提交随后的 docs 提交）。  
> 版本：`1.0.4`（项目版本、导出配置、IPA、artifact 全改为 1.0.4；旧 1.0.0/1.0.1/1.0.2/1.0.3 包保留未覆盖）。

## 0. 1.0.8（中断提示不再碰 ARSession.delegate，当前版本）

1.0.7 为收中断回调套了一层 `ARSession.delegate` 转发代理。RoomPlan 靠这个 delegate 收数据，转发是否完整模拟器验证不了，一旦出错整个拍摄功能失效。派活方更正了上轮要求，**下面 1.0.7 的「第 4 项依据与取舍」作废**。

- 删掉 `InterruptionProxy` 和 `watchInterruptions`，原生代码全程不读写 `ARSession.delegate`；`tools/test_m5_native_contract.py` 见到就失败。
- 中断只按「超过 4 秒没有新画面」判断（读 [`ARSession.currentFrame`](https://developer.apple.com/documentation/arkit/arsession/currentframe)），画面恢复后提示自动消失。没有加系统通知等旁路：没找到足以说明它们不影响 RoomPlan 会话的文档依据。期间不 `pause()`，依据是 [`sessionInterruptionEnded`](https://developer.apple.com/documentation/arkit/arsessionobserver/sessioninterruptionended(_:))（条件恢复后会话自动继续）。
- 诊断页去掉「原会话代理」；「相机中断次数」按画面停顿计数；新增「结束数据来源」。
- `SkipPostProcessing`：苹果文档**没有明说**返回 `false` 后 `captureSession(_:didEndWith:error:)` 仍会调用。[`captureView(shouldPresent:error:)`](https://developer.apple.com/documentation/roomplan/roomcaptureviewdelegate/captureview(shouldpresent:error:)) 只说 `false` 跳过处理、原始数据可以保存使用；[`didEndWith`](https://developer.apple.com/documentation/roomplan/roomcapturesessiondelegate/capturesession(_:didendwith:error:))、[RoomBuilder](https://developer.apple.com/documentation/roomplan/roombuilder) 把两者写成并列的取数途径。所以视图代理收到数据时也保存，谁先到用谁，只存一次。
- 拼合：`StructureBuilder` 实现 1.0.7 已删。`build_merged_structure` 空实现仍被 `capture_flow.gd` 的 `_confirm` 调用，保留；两个没人连接的信号 `merge_completed`、`merge_fallback_single_rooms` 删除。

**验证**
- 修复前失败：`scan_overlay_check.gd` 3 项、原生契约脚本（delegate 赋值）。修复后全过；单元测试 78 项。原生的停顿判断只在云端模拟器验证（替身冻结画面），本地没有对应的失败用例。
- 云端同一公开提交 `85b88cb`（私有 `49c02c2`）连续 2 次通过：<https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51494777899>、<https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51575590002>（中间的 51494757979、51503583478 是 GitHub 未分配到 macOS 机器，0 步失败）。
- 产物（取自 51494777899）：`Downloads/smarthome-v1-ipa/SmartHomePixel-unsigned-1.0.8.ipa`（SHA-256 `E723632E9AEAEA7B63659D9C80524A144FF129F7E07693CAA2561169DB6FD40E`）；截图 `Downloads/smarthome-v1-ipa/simulator-smoke-1.0.8/`（28 中断提示、26 诊断页）。

**只能真机确认**：相机画面与墙数增长；来电/Siri/别的应用占用相机时是否真的停帧并提示、恢复后能否接着扫（长时间中断后坐标可能偏移）；结束后数据从哪条路到达（看诊断页「结束数据来源」）。

## 0.1 1.0.7（1.0.6 独立复测返工）

| 项 | 改动 |
| --- | --- |
| 1 成品闭合 | 手机拿结束后生成的 `room.json`，直接调用电脑端 `capture_review_wizard.gd` 的 `convert_m5` / `valid_room`（只读复用，电脑端未改）判断闭合；预览提示、清单「轮廓未闭合」都按它。 |
| 2 补拍 | 所有「已拍好」房间有「补拍」，先确认。开始补拍不改旧记录；本地存档先写 `.new`，上传成功才替换。新结果未闭合而原来是好的，先问「保留原来的结果 / 仍然上传」。补拍上传成功后手机记录立即跟着电脑更新。 |
| 3 保存超时 | 「正在保存房间」有说明和「不等了，返回清单」，120 秒超时（按帧累计，挂起时间不算）。离开即让原生层丢弃该次，迟到结果不进下一次。 |
| 4 中断 | 见下。 |
| 5 字号 | 拍摄提示 17 号，高度随文字，横竖屏验证不截断、不压按钮。 |
| 6 确认框 | 轮廓恰好闭合时确认框自动收起、文字更新。 |
| 7 二次处理 | `RoomCaptureViewDelegate` 的 [`captureView(shouldPresent:error:)`](https://developer.apple.com/documentation/roomplan/roomcaptureviewdelegate/captureview(shouldpresent:error:)) 返回 `false`（默认 `true` 会再处理一遍）。保存走 `RoomCaptureSessionDelegate` 的原始数据，不受影响。 |
| 8 相机停止 | 见下。 |

**第 4 项依据与取舍**
- Godot 4.8 `os_apple_embedded.mm`：失去焦点只发 `FOCUS_OUT`，真进后台才发 `APPLICATION_PAUSED`。原生层由 `willResignActive` 改为 `didEnterBackground` 中断；已在保存的让它存完。
- [`sessionWasInterrupted`](https://developer.apple.com/documentation/arkit/arsessionobserver/sessionwasinterrupted(_:))：相机暂时拿不到数据，不要自己 `pause()`，否则收不到结束通知。[`sessionInterruptionEnded`](https://developer.apple.com/documentation/arkit/arsessionobserver/sessioninterruptionended(_:))：自动继续。[`sessionShouldAttemptRelocalization`](https://developer.apple.com/documentation/arkit/arsessionobserver/sessionshouldattemptrelocalization(_:)) 返回 `true`，对不上时提示用户回到原处或点「暂停」重拍。
- 这些回调只能经 `ARSession.delegate` 收到。做法：出第一帧后套一层转发代理，其余回调原样交给原来的 delegate；`delegateQueue` 不动。诊断页记录原代理类型和中断次数。**真机上代理是否影响 RoomPlan 未验证。**

**第 8 项取舍（单间可靠优先）**
- 每间房新建 `RoomCaptureView` 和它自带的会话，结束时 `stop()`（默认暂停 ARSession）。清单页相机停止。
- 因此各房间坐标系不相通，不再做 `StructureBuilder` 拼合（苹果[要求共享坐标空间](https://developer.apple.com/documentation/roomplan/scanning-the-rooms-of-a-single-structure)：会话不暂停或用 ARWorldMap 重定位）。原先生成的 `merged.json` 没有任何代码读取或上传，用户看到的结果不变。以后要拼合，需另做 ARWorldMap 重定位。

**上传格式**：没有加字段。

**已知限制（电脑端，未改）**：`capture_review_wizard.scan()` 会跳过电脑上已核对过的房间，这类房间手机补拍后电脑不会再提示新结果。上传响应丢失但电脑已收下时，手机会显示上传失败而电脑已是新结果。

**验证**
- 修复前失败：`scan_overlay_check.gd` 10 项（第 6 项另行去掉修复行确认会失败）、原生契约脚本（第 4、7、8 项的源码约束）。修复后全过；单元测试 78 项（原「已拍好不能再拍」断言按第 2 项改为可补拍且保留旧结果）。
- 云端同一公开提交 `8746591`（私有 `eea3f3a`）两轮一次通过：<https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51487164529>、<https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51487187306>。
- 产物（取自 51487187306）：`Downloads/smarthome-v1-ipa/SmartHomePixel-unsigned-1.0.7.ipa`（38,376,082 B，SHA-256 `1617DE911880C8057BB7714067A28DDF1E976014454851ECEB5C63E67033623E`）；截图 `Downloads/smarthome-v1-ipa/simulator-smoke-1.0.7/`。

**只能真机确认**：相机画面与墙数增长；来电/控制中心/Siri 后扫描能否继续和重定位；代理转发后 RoomPlan 是否正常；结束后是否真的不再二次处理、相机指示灯熄灭、随后扫码正常；真实房间生成耗时是否在 120 秒内；成品闭合判断与电脑实际结果；系统提示是否中文、是否被 17 号提示框挡住。

## 0.3 1.0.6（真机拍房间没有相机画面）

### 根因
- **已确认（读代码）**：只跑了 `RoomCaptureSession`，全仓没有 `RoomCaptureView`，所以拍摄页没有任何画面。
- **推断（模拟器无法验证）**：两张截图停在「正在识别墙面」最可能是看不到画面、没对准墙。另有两处可能让回调收不到的写法，已一并去掉：覆盖了 `arSession.delegate` / `delegateQueue`；iOS 17 分支把没有 `run` 过的 ARSession 交给 RoomPlan（[苹果对 `RoomCaptureView(frame:arSession:)` 要求会话已在跑](https://developer.apple.com/documentation/roomplan/roomcaptureview/init(frame:arsession:))）。
- 录像：最多一帧在途、后台队列编码，读代码未见会拖住 RoomPlan；真机以「诊断」页的回调次数为准。

### 改动
- 拍摄时全屏 `RoomCaptureView`（墙门窗描边、小模型、系统提示由苹果提供）；录像改为从同一个 `ARSession` 按帧读 `currentFrame`。每间房新建视图，iOS 17 起多房间共用一个 ARSession。
- 「暂停」「完成」和状态文字是原生控件，贴安全区顶部，底部留给小模型；沿用现有配色和文案。应用声明 `zh-Hans`，让系统提示用中文。
- 提示：离墙远/近、走太快、光线暗、纹理少、跟踪丢失、画面停住、会话出错（过热、范围超限、跟踪失败等）；25 秒认不出两面墙时给出做法和退出办法。
- 「诊断」入口在房间清单底部：iOS、机型、会话状态、帧数、回调次数、墙数、最近错误；不含房间名、家庭编号和地址。
- 顺带修复：上传途中后台检查清空地址表导致越界；扫码时左右横屏直接互翻不更新画面方向。

### 「完成」条件
- 原条件：所有墙必须首尾相接（15 cm 内）且有门洞或转满一圈。家具遮挡、开门、多出一段内墙都会让链断开，可能永远点不了。
- 现在：闭合时直接结束；未闭合但认出 ≥2 面墙时可点，先说明「电脑上可能要求补拍」，确认后才结束。少于 2 面墙没有轮廓意义，仍禁用。
- 电脑端 `capture_review_wizard.gd` 用同样的首尾相接规则（且需 ≥3 面墙），不满足会显示「轮廓未闭合，请补拍」。所以这类房间在手机上确认后仍保留「补拍」按钮。

### 苹果文档
- [RoomCaptureView](https://developer.apple.com/documentation/roomplan/roomcaptureview)（iOS 16.0+）、[`init(frame:arSession:)`](https://developer.apple.com/documentation/roomplan/roomcaptureview/init(frame:arsession:))（iOS 17.0+）
- [RoomCaptureSession.Instruction](https://developer.apple.com/documentation/roomplan/roomcapturesession/instruction)、[CaptureError](https://developer.apple.com/documentation/roomplan/roomcapturesession/captureerror)、[stop(pauseARSession:)](https://developer.apple.com/documentation/roomplan/roomcapturesession/stop(pausearsession:))（iOS 17.0+）
- [示例：引导用户完成房间扫描](https://developer.apple.com/documentation/roomplan/create-a-3d-model-of-an-interior-room-by-guiding-the-user-through-an-ar-experience)

### 验证
- 本地：`scan_overlay_check.gd`（修复前 12 项失败，含上传越界；修复后全过）、单元测试 78 项、手机首屏/旧结果/采集流程脚本通过。
- 云端模拟器 `scan` 模式：真实原生桥接与叠层，只有相机画面换成**仅模拟器编译**的替身（打包步骤检查真机二进制不含它）。按钮用命中测试确认在最上层后触发；覆盖提示切换、确认、横竖屏、暂停/后台/出错关闭与重开、连拍两间、诊断页。
- 公开提交 `19a2042`（私有 `b8fdd45`）连续 2 次完整通过：<https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51454940253>、<https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51454918442>（后者首次 GitHub 未分配到 macOS 机器，0 步，重跑通过）。之前几轮的失败：截屏等待太短、打包检查写错、CI 机器慢导致电脑端替身超时，前两项已修。
- 产物（取自 51454940253）：`Downloads/smarthome-v1-ipa/SmartHomePixel-unsigned-1.0.6.ipa`（38,367,009 B，SHA-256 `5AE6B343EC602450C15192647CBFBE6B080C239C638DDBE4A6E379855E119AC2`）；截图 `Downloads/smarthome-v1-ipa/simulator-smoke-1.0.6/`（18–26 为拍摄界面与诊断页）。

### 只能真机确认
- 相机画面与描边是否出现、墙数是否增长、五种系统提示是否触发。
- 我们的顶部控件是否挡住 RoomPlan 的系统提示，系统提示是否显示中文。
- 录像是否正常、是否拖慢识别、长时间扫描发热。
- 真实来电/切后台、连续多房间（iOS 17 共享 ARSession）不黑屏、合并结果。
- 扫码左右横屏互翻的画面方向。

## 0.5 1.0.5（第 2 轮复测返工）

> 代码与验收脚本提交 `181ea98`（公开快照 `5a33886`）；下文 1.0.4 各节为历史记录。

- 旧结果丢弃：扫码配对用独立客户端，流程换号后旧结果不再改页面；「正在连接电脑」页有「取消」。
- 删除界面线程同步解析；解析为空或全部地址不通时不缓存，下次重新解析并清 DNS 缓存；上传超时 15 秒。
- 扫码预览随界面方向旋转；只认本次扫码输出的识别结果。
- 随包字体只用于手机，电脑端 `wood.gd`、`controls.gd` 与 `6f27aa4` 一致。
- 公开仓测试脚本里的真实内网 / Tailscale 地址已换成示例地址；推送前跑 `tools/scan_public_snapshot.py`。公开仓历史未改写。
- 回归测试 `app/tests/ui/phone/stale_session_check.gd`：修复前 11 项失败，修复后全过。
- 验收脚本：有效码临扫码前才出码，记录出码、扫码时间与电脑返回。
- 云端同一提交连续 2 次通过：<https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51250872992>、<https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51250889482>（各重跑过 1 次：首次 GitHub 未分配到 macOS 机器，0 步）。
- 产物：`Downloads/smarthome-v1-ipa/SmartHomePixel-unsigned-1.0.5.ipa`（SHA-256 `7E3095EF5B71F5A9170616723F33707C45E57BFFF99F3007849795FAA3B2F019`）；截图 `Downloads/smarthome-v1-ipa/simulator-smoke-1.0.5/`。
- 未验证：真机相机与横屏画面方向、真机 Bonjour / Wi-Fi、签名安装后的钥匙串。

## 1. 1.0.4 返工逐项

### 1.1 正式电脑端包装二维码与解析
- 正式电脑端 `begin(home_id, rooms)` 生成的二维码外层是包装载荷 `{home_id, rooms, qr:{v, pc_id, port, challenge, sid, cert_der_b64}, host}`（无主机名时 host 可缺省）；手机端 `CaptureFlow._handle_scanned_payload` 先识别外层 `qr`，优先直接采用外层的 `home_id` 与 `rooms`，不再为了判断家庭/房间去调用 `/homes`、`/homes/<id>/map`。
- `CaptureSync.configure_hosts(hosts, qr, device)` 支持多个主机候选（Bonjour 发现主机 + 外层 payload `host`）；`configure` 保留单主机入口。
- 回归测试改用正式电脑端真实 `pc.tscn` + `begin(home_id, rooms)` 生成的二维码：本地 Windows 隔离真 PC 测试 `real_pc_pairing_check.gd` 与云端 macOS 隔离 `pc_fixture_service.gd` 均使用真实 PC 生成/返回的 15 房间二维码，不再用最小同步服务代替。

### 1.2 15 房间清单拖动滚动与安全区
- 房间清单改为滚动区域整体位于安全区 `MarginContainer` 内，`ScrollContainer` 铺满安全区；房间名、空白处、`拍摄`/`连接电脑` 按钮、底部区域都可拖动。自定义 `_input` 处理 `InputEventScreenTouch` / `InputEventScreenDrag`，拖动阈值 10 逻辑像素，拖动只滚动、不触发按钮 `pressed`。
- 竖屏和横屏下 15 个房间均可滚动到最后，底部按钮与最后房间位于安全区；旋转后重新布局。
- 模拟器自测截图：`13pro-11-room-list-top.png`、`13pro-12-room-list-bottom.png`、`13pro-14-room-list-landscape-bottom.png`；断言 `ok_15_rooms=true`、`ok_portrait_drag_scroll=true`、`ok_portrait_drag_no_shoot=true`、`ok_room_list_bottom=true`、`ok_landscape_drag_scroll=true`、`ok_landscape_drag_no_shoot=true`、`ok_landscape_room_list=true`。

### 1.3 多地址解析、同网段优先与超时
- `CaptureSync._ensure_endpoints` 改为异步解析全部 IPv4 地址（`IP.resolve_hostname_queue_item`；超时/失败时在后台 `Thread` 兜底 `IP.resolve_hostname_addresses`，不阻塞界面），`localhost` 直接映射 `127.0.0.1`（并修复 iOS 上队列解析状态初始为 NONE 时被误判的问题）。
- `order_addresses` / `_address_score`：同网段（按本地地址 /24 比较）优先，其后按 RFC1918、回环、链路本地、其他排序。
- 每个地址短超时尝试（`ATTEMPT_TIMEOUT = 4.0` 秒），一次请求逐地址 fallback；每次尝试重建签名头。本地真 PC 多地址测试：首地址 `192.168.250.250` 不可达、次地址 `127.0.0.1` 成功，`attempts=2`、有界面帧推进；云端真实 PC 也通过配对/恢复。
- 对于已保存但无法解析的主机，离线时保留房间清单并允许重试；`peer_resolve_failed` 记录错误码，`重试连接`/`重试查找` 会真正重启发现/重新解析，而不是只重绘页面。

### 1.4 去除手动粘贴入口
- 首屏仅保留「扫码连接电脑」入口；错误页、过期页、短码失败页、钥匙串失败页都不再出现「手动粘贴」按钮或文字；`check_ios_entry.gd` 与模拟器 `ok_*`/manual 检查覆盖。

### 1.5 死路修复
- 房间清单底部「连接电脑」进入扫码；扫码页「返回」/相机拒绝/取消后回到房间清单，不回发现层死路。
- 电脑已配对但关闭：应用重开恢复房间清单（15 间）并显示「暂时没连上电脑…」+「重试连接」，不踢回首屏；重试失败继续保留清单；本地测试覆盖，云端 `restore_offline` 覆盖。
- 「全部拍好了，去电脑上核对」页面新增「返回房间清单」按钮，可回到 `ROOM_LIST`。
- 同一二维码重扫时电脑返回 400：提示「需要重新生成二维码」，要求重新点「配对手机」，不出现 Wi‑Fi 误导文字；`ok_rescan_400_pair_again=true`。
- 过期二维码（电脑返回 403）：提示「二维码已过期或已使用」，要求重新点「配对手机」；`ok_qr_expired=true`。
- 错误短码（PC 拒绝 403）：提示「短码核对失败」；`ok_wrong_short_code=true`。

### 1.6 钥匙串保存失败
- `KeychainBridge.swift` 的 `setSecret` 失败返回真实 `OSStatus`（不再固定 2002）；`CaptureFlow._save_connection` 遇到非 0 时显示「无法保存配对信息」页，包含错误码、重新签名提示，以及按钮：「本次先用，不保存」「重试保存」「重新扫码」「返回」。
- 点「本次先用，不保存」后进入当前会话（保留 15 房间清单、不写设置、不保存令牌）；下次打开需重新扫码。模拟器无签名安装实测返回 `-34018`，`13pro-10-keychain-failure.png` 与 `ok_keychain_failure_page=true`、`ok_walkthrough=true` 覆盖；本地测试验证未写设置文件。

### 1.7 相机队列、扫码启动/取消与横竖屏取景框
- `QRScannerBridge.swift` 重写：`sessionQueue` 串行执行相机 input/output 配置、启动/停止；generation 计数忽略取消后的旧回调；`startScan` 同队列启动，取消后立即重扫不冲突；相机权限拒绝返回 1002，无可用相机返回 1003，启动失败/被占用返回 1005，运行错误/被中断发 1005 并提示。
- 横屏/竖屏取景框、标题、取消按钮随安全区与旋转重新计算，不超出屏幕；`viewDidLayoutSubviews` / `viewWillTransition` 跟随更新；原生 `scanImage` 保留供模拟器夹具注入二维码。
- 模拟器走查覆盖相机拒绝页（`13pro-03-camera-denied.png`）、横屏首屏（`13pro-02-landscape-entry.png`）、取景/横屏房间清单安全区；未做真机实时取景拍摄（见边界）。

### 1.8 其他
- 本地网络权限被拒：短码页优先保留当前短码页并追加提示，不踢回首屏；`13pro-09-code-local-net.png`、`ok_local_net_code_page=true`。
- 选择家庭：名称来自正式电脑端 `/homes/<home>/map` 的 `house.json.home_name`；缺失时显示「未命名家庭」，不显示 `h1/h2` 之类编号；`ok_home_selection_names=true`，电脑端未改。
- 原生契约脚本 `tools/test_m5_native_contract.py`：适配 Godot 4.8 生成的 `void init_smart_home_native()`（拒绝 `extern "C"`），加入 `QRScannerBridge` 等 Swift 桥接契约，相机用途说明在三处（gdip/export_presets/Info.plist）校验；`PASS: .gdip placement, iOS permissions, linkage symbols and three Swift bridge source contracts`。
- 模拟器支持注入仅用于测试的替身：`main.gd` 在 phone 模式且环境变量 `SMARTHOME_UI_SMOKE_SUPPORTED=1` / `SMARTHOME_UI_SMOKE_KEYCHAIN=1` 时分别注入 `smoke_bridge.gd`（模拟器无 LiDAR）与 `smoke_keychain.gd`（钥匙串持久化替身），仅用于恢复重开、滚动、能力不支持场景；生产默认不注入。真实 `KeychainBridge` 用于无签名失败页实测；真实 `QRScannerBridge` / `BonjourBridge` / 正式 PC 服务用于配对走查。

## 2. 本地自测证据

- 原生契约：`tools/test_m5_native_contract.py` 通过（exit 0）。
- 首屏/字体/布局/触摸：`check_ios_entry.gd` 通过（`PASS: phone entry font/layout/touch checks`）。
- 既有采集流程回归：`run_capture_ui.gd` 在 OpenGL3 隐窗通过（`PASS: official entry, pause/restart, preview, retake, completion and unsupported capability on opengl3`）。
- 隔离真实电脑端综合验收：`real_pc_pairing_check.gd` 本地通过（`REAL_PC_RESULT: PASS`），覆盖：真实 PC `pc.tscn` 15 房间 + 正式包装 QR 解析、短码一致/不一致、同码重扫 400、过期 403、钥匙串失败错误码与「本次先用，不保存」、15 房间竖横屏拖动/底部可见、全拍好返回、家庭名称/未命名、本地网络拒绝保留短码页、多地址首个不可达（4 秒超时、2 次尝试、帧推进）、`peer_resolve_failed` 与重试重新解析、电脑关闭保留房间清单并重试。最新本地证据目录：`Downloads/smarthome-v1-ipa/real-pc-6f27/rework-9/`（报告 `report-real-pc-6f27.txt` 等）。

## 3. 云端真实电脑端 + iPhone 13 Pro 模拟器验收

- 运行：<https://github.com/flashjj-code/SmartHomePixel-release/actions/runs/51239752028>（`conclusion: success`，2026-12-23）。
- 工作流 `.github/workflows/ios-unsigned-ipa.yml`：macOS 上构建 `SmartHomeNative.xcframework`、导出无签名 app、`Run phone entry checks`、构建 arm64 simulator engine、启动 4 个真实电脑端 6f27aa4 `pc.tscn` 隔离测试模式服务（`valid` / `wrong` / `rescan` / `restore`，均 `test=true`、`connection_null=true`），由真实 PC 的 `begin(home_id, rooms)` 生成 15 房间包装二维码并派生出损坏短码二维码；iPhone 13 Pro 模拟器（iOS 26.x）完成：
  - 冷启动 3 次（`13pro-launch-1/2/3.png`，`cold_launch_ok=true`，`font_has_cjk=true`、`font_is_sans=true`、`ok_entry_scan_button=true`、无手动粘贴）。
  - 完整走查 16 张截图 + 不支持设备 1 张：`13pro-01-entry.png`、`02-landscape-entry.png`、`03-camera-denied.png`、`04-qr-invalid.png`、`05-qr-expired.png`、`06-short-code-failed.png`、`07-repair-qr.png`、`08-short-code.png`、`09-code-local-net.png`、`10-keychain-failure.png`、`11-room-list-top.png`、`12-room-list-bottom.png`、`13-scanning.png`、`14-room-list-landscape-bottom.png`、`15-all-done.png`、`16-home-selection.png`、`17-unsupported.png`。
  - 真实 PC 数据对账：`short_code=657634` = `valid` PC pin `657634`；`rescan_code=672621` = `rescan` PC pin `672621`；`wrong_phone=903778` ≠ `wrong` PC pin `789156`；四项走查/不支持/恢复报告全部 `SMOKE_RESULT: PASS`。
  - `restore_pair`：清设置/钥匙串/队列后，环境变量注入持久化替身，扫描真实 PC `restore` 新生成二维码，保存设置并进入 15 房间清单；`restore_short_code=276650` = restore pin；`13pro-restore-pair-room-list.png`。
  - `restore_online`：重启应用从持久化钥匙串恢复令牌，`/homes` 签名请求成功（`status=200`，`body={"local":0.0}`），保持 15 房间清单、无离线提示；`13pro-restore-online-room-list.png`。
  - 停止电脑端进程后 `restore_offline`：重启仍保留 15 房间清单 + 离线提示 + 「重试连接」；点重试仍保留清单与重试按钮；`13pro-restore-offline-room-list.png`。
  - 不支持设备（模拟器真实无 LiDAR，先授权相机）：`capability_code=1001`，`没有激光雷达` 提示，`13pro-17-unsupported.png`。
- 产物：
  - `SmartHomePixel-unsigned-ipa-1.0.4` artifact → 已保存为 `Downloads/smarthome-v1-ipa/SmartHomePixel-unsigned-1.0.4.ipa`，**38,328,832 B**，SHA-256 `E193954D55F0CF1E546309FE1EA1EA66F3410B005A110303E57355CD83F683AD`。
  - `ios-simulator-smoke-1.0.4` artifact → 已保存到 `Downloads/smarthome-v1-ipa/simulator-smoke-1.0.4/`（含 27 张模拟器/宿主截图、报告、真实 PC pin/心跳/日志与派生二维码）。
- IPA 本地校验：`CFBundleShortVersionString=1.0.4`、`CFBundleVersion=1.0.4`；`UISupportedInterfaceOrientations` 四向齐全；arm64 单架构 Mach-O（`0xfeedfacf`）；未签名（无 `_CodeSignature` / `embedded.mobileprovision`）；PCK 含 `NotoSansSC-Regular`（无 `NotoSerifSC`）、`ui/capture/capture_flow.gdc`、`capture_sync.gdc`、`tests/ui/phone/pc_fixture_service.gdc`、`smoke_keychain.gdc`、`smoke_bridge.gdc`、`real_pc_pairing_check.gdc`、`ui/pc/mijia_connection.gdc`、`pc_sync.gdc`、`pc_use_mode.gdc`、`core/gateway/cloud_miot_transport.gdc`；无旧 1.0.3 字符串。

## 4. 未验证边界与替代说明

- 真机 iPhone 实时相机预览/实时扫码、签字安装后的真机钥匙串成功路径、真机横竖屏实时取景框体验：本机无 iPhone 真机连接与 Apple 签名，**未验证**。模拟器使用无签名 app，真实 `KeychainBridge` 保存失败返回 `-34018`，已验证失败页与「本次先用，不保存」继续路径。
- 真实跨设备 Wi‑Fi / Bonjour mDNS 发现、真实家庭路由器下的同网段优选与多地址 fallback：本地与云端均用回环地址（`localhost`/`127.0.0.1`）运行；多地址顺序/超时/回退用模拟不可达首地址本地验证，云端只验证本机回环真实 PC 服务。未在真实家庭 Wi‑Fi 上做双设备长期稳定性验证。
- 云端正式电脑端验证使用 macOS 上真实 `pc.tscn`（master 6f27aa4）的隔离测试模式：`link.test=true`、`connection_null=true`、独立 `user://pc-iso-*`，不读写系统凭据库/真实米家账号；由真实 PC `begin(home_id, rooms)` 生成包装二维码，真实 PC `pc_sync`/`pc_use_mode` 处理配对；iOS 模拟器连接宿主机回环端口。这不是 Windows 正式电脑端与真机跨设备实网，但也不是最小同步服务替代。
- `restore_online`/`restore_offline` 及滚动/不支持设备测试通过 `SMARTHOME_UI_SMOKE_SUPPORTED=1`/`SMARTHOME_UI_SMOKE_KEYCHAIN=1` 注入测试替身；正式配对/短码/错误路径未注入替身（`KeychainBridge` 为真实原生实现）。`smoke_bridge.gd` 仅提供“支持采集”能力返回，不模拟二维码或电脑端逻辑。
- 相机启动失败（被占用）1005、权限拒绝 1002、无相机 1003 的错误页与队列逻辑已在 Swift/代码与模拟器权限路径验证；模拟器真实相机被占用场景未独立构造验证。
- 未合并 `master`；未改写正式电脑端；未触碰真实米家/主人凭据或系统主目录配置；未设开机自启；未部署到真机。
