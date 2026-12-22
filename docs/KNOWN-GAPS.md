# 已知缺口

## M2 收口延期登记

`MiCredentialStore` 当前为内存替身实现，系统安全库实编在打包阶段接入。R4 按主人拍板延期至二期性能优化，包含 5.5 秒预警、6 秒超时自动降批至 20 条和慢设备隔离。本次收口未实现 R4。

| 缺口 | 当前状态 | 计划 |
|---|---|---|
| Windows 原生 DLL 实际编译加载 | 当前仓库保留 Godot ClassDB 绑定契约、Win32 原子替换和 Credential Manager 源码，没有 `godot-cpp` 构建链或 DLL | 打包阶段统一构建并加载真实 DLL |
| 真实 DLL 的 50 次强杀故障注入 | 当前已用 Godot 4.8 headless + 测试原子适配器完成 50 次真实进程强杀恢复 | 打包阶段切换真实 WinPlatform DLL 后重复 50 次 |
| GUT v9.x 二进制框架 | 当前使用自定义防假绿 GUT 运行器，逐测试启动子进程并把 `SCRIPT ERROR`、`ERROR:`、解析错误计为非零 | 引入正式 GUT v9.x 后保留同等 stderr 和退出码门禁 |

### M3

按主人批准的选项 1，M3 引擎与完整真实家具美术解耦。基础测试件包括双色地面瓦片、静态家具轮廓、前排高柜、点灯和灯带。截图不代表最终美术。撤销 1ccea60 的零漏光结论，当时报告将两个计数写成常量。

使用 Godot 4.8 控制台执行以下命令。相对输出路径以仓库根为准。使用 Python 和 Pillow 扫描本次生成的全灭底图，可见像素任一通道达到 192，或红通道达到 144 且高于蓝通道，均判为亮斑。

```powershell
& $g --path app --rendering-driver opengl3 -s addons/gut/gut_cmdln.gd -- -gdir res://tests/unit -gexit -gjunit_xml_file ../artifacts/verify/r3/all.xml
& $g --path app --rendering-driver opengl3 --script res://tools/verify_render_lighting.gd -- --out=artifacts/verify/r3/relative
python app/tools/asset_validator.py --mode basic --assets app/assets --night-base artifacts/verify/r3/relative/night_base.png --out artifacts/verify/r3/night_base.json
```

报告的 samples 按室外、客厅、邻房、前房、可见高柜排序。overlap_samples 只计高柜与客厅投影重叠部分。顶层 changed_pixels 和 max_delta_rgb 取 home 开关灯对照，两个漏光数累计所有场景，逐灯关灯残差见 off_max_delta。OpenGL3 的 RoomID 读回为 RGBA8，使用红通道编码 8 位 ID。独立几何判定不读取该通道。尚未覆盖真机、完整家具图集或原生单通道渲染目标。
