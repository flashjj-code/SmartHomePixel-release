# 智能家居本地交付

## 本地启动

PC 编辑器（Windows）：`godot --path app`

iPhone 纯采集模拟（桌面 Godot 入口）：`godot --path app -- --capture`

Godot 版本见 `godot-version.txt`（`Godot 4.8.stable`）。

## 本地数据与双槽备份

Godot 用户数据目录下，采集队列为 `capture_queue/<home_id>/<room_id>/`，连接设置为 `capture_connection.json`；PC 双槽地图位于 `pc/workspace/homes/<home_id>/slot_A` 与 `slot_B`，由 `active_pointer.json` 指向当前槽。

## 回滚

合流前 master：`701dd29dd07dba148abdb356f8a431dc24bdeeb4`。在本地仓库执行 `git reset --hard 701dd29dd07dba148abdb356f8a431dc24bdeeb4` 可回到该点（会丢弃其后的本地提交及未提交改动）。
