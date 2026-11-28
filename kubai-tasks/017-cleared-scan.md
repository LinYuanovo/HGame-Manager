# K04 通关页的存档扫描范围

目标：未勾选时处理通关页面所属的候选，显式勾选时只处理选项；进度分母解释得通。[计划](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md) · [Kubai 017](https://vibedesign.tips/017-loading-states/)。

**实施记录（2026-11-26，已随 `6f5eeb6` 合入 `master`）。** 已通过 [SavePathScanController](../lib/ui/pages/played/save_path_scan_controller.dart) 统一已玩/通关页候选筛选与仅备份跳过规则，并修正普通库 `Backup` 目录误标逻辑。验证见[页面扫描专项](../test/ui/pages/played/save_path_scan_test.dart)与[Windows 通关扫描](../integration_test/cleared_scan_windows_test.dart)。以下为改造前依据与验收要求。

**依据。** Windows 观察：普通目录中有一条已玩且已通关的游戏，未选扫描 `0/0`，选中再扫可进入扫描器。[页面](../lib/ui/pages/played/cleared_page.dart#L30)读取通关 Provider，其[状态与路径解析](../lib/core/providers/providers.dart#L210)不等于“已玩且路径有 Cleared”；[未选扫描](../lib/ui/pages/played/cleared_page.dart#L87)却用后者。

**实施顺序。** 在操作启动时固定属于这一页的游戏或显式选择集；两条路径共用可扫描资格。明确区分已有存档位置、仅备份、本体缺失、确实送入扫描服务和未找到；用现有路径识别与通关状态，避免重新创造路径段约定。对照[已玩页的扫描入口](../lib/ui/pages/played/played_page.dart#L112)，保留两页各自的业务范围。

**验收。** 隔离库放普通目录与自定义通关目录各一条、仅备份一条、一个不属于通关的游戏；另测未配置通关移动目录、已有存档与无存档。对照扫描器收到的路径、写库 ID、总数/处理/跳过/新找到的含义。未选不漏前两条，显式选一项不扩大，不能把仅备份解释成已有存档。页面刷新、取消勾选后再扫结果仍一致。真实目录用 Windows 集成测试。
