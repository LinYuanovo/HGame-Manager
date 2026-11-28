# K02 删除对象、确认与部分失败

目标：用户能从最终结果判断**哪些东西真的删了、哪些仍在、哪些需恢复**。[计划与 D2](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#决策与保守边界) · [Kubai 016](https://vibedesign.tips/016-toast-or-notification/) · [009](https://vibedesign.tips/009-overlays/)。

**实施记录（2026-11-26，已随 `6f5eeb6` 合入 `master`）。** [游戏批删服务](../lib/core/services/game_batch_delete_service.dart)、[存档管理](../lib/ui/pages/games/save_management_dialog.dart)与[分类页](../lib/ui/pages/categories/categories_page.dart)已统一目标快照、预设系列保护与逐项结果反馈；测试见[游戏批删](../test/ui/widgets/game_batch_delete_test.dart)、[存档删除](../test/ui/pages/games/save_management_delete_test.dart)、[分类删除](../test/ui/pages/categories/categories_delete_test.dart)与[Windows 批删](../integration_test/bulk_selection_files_windows_test.dart)。以下为改造前证据与实施边界。

| 操作 | 证据 | 实施边界 |
|---|---|---|
| 单个存档备份 | [服务](../lib/core/services/backup_service.dart#L296)可返回 `false`；[单删](../lib/ui/pages/games/save_management_dialog.dart#L1446)忽略返回值。界面观察：文件条目仍在却报成功。 | 已确认不可撤销时才执行一次。`false` 不能宣传成功；若确需区分已不存在与写删失败，在服务边界区分，不猜测。 |
| 多个存档备份 | [批删](../lib/ui/pages/games/save_management_dialog.dart#L1121)计成功数后清选择，界面观察全失败时显示绿色的 0；批量按钮会直接开始实际删除。 | 确认列出对象/数目和不可恢复的影响；忙时屏蔽重复触发，快照而非遍历可变选择。成功移除，失败显示在对应行并保留可操作状态。 |
| 游戏记录/实体目录 | [删记录](../lib/ui/widgets/game_list_widget.dart#L2734)与[删本地文件夹](../lib/ui/widgets/game_list_widget.dart#L2785)语义不同；后者逐项捕获异常后继续，只提示成功数。 | 承接 K01。区分普通本体、通关本体/备份、仅删记录含黑名单；确认对得上实际路径。目录已删但后续数据库更新失败时，应报告两者实际状态，不给无条件再次删除按钮。 |
| 分类标签/系列 | [删除循环与提示](../lib/ui/pages/categories/categories_page.dart#L665)在清空选择后读长度；[右键预设保护](../lib/ui/pages/categories/categories_page.dart#L684)与多选入口不同。 | 用完成结果生成计数；按 D2 对齐单项与批量的受保护项。已存在的[云端逐项失败提示](../lib/ui/pages/games/cloud_backup_dialog.dart#L480)作为对照；移除工具快捷记录不等于删除工具文件。 |

**实施与验收。** 各服务保留自身返回契约或细化必要结果；页面根据每项目标与实际副作用展示「成功／失败／跳过／需恢复」。分别注入全成功、`false`、异常、1 成功 1 失败、快速双击及取消。只重试可安全重试的失败项，不重复成功项；两个分类删成功就提示 2。组件用替身；文件和数据库对账只在隔离目录和库中走真实路径。参考[备份服务测试](../test/services/backup_service_test.dart)，不可把“成功提示出现”作为唯一断言。
