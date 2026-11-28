# K01 筛选后的范围多选

目标：在游戏、收藏、已玩、通关及标签子列表里，批量动作只收到用户实际选择的游戏。[计划与 D1](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#决策与保守边界) · [Kubai 020](https://vibedesign.tips/020-choice-controls/)。

**实施记录（2026-11-26，已随 `6f5eeb6` 合入 `master`）。** 已在 [GameListWidget](../lib/ui/widgets/game_list_widget.dart) 统一列表/海报的鼠标和键盘范围选择为当前过滤排序集，按 D1 保留跨页选择并在危险操作确认中明确提示。验证见[列表回归](../test/ui/widgets/library_motion_test.dart)与[Windows 批删专项](../integration_test/bulk_selection_files_windows_test.dart)。以下为改造前依据与验收要求。

**依据。** 组件观察：A、B、C 按标题排序，条件只匹配 A/C。列表与海报的[鼠标分支](../lib/ui/widgets/game_list_widget.dart#L1569)和[海报分支](../lib/ui/widgets/game_list_widget.dart#L1894)仍传原始全集排序；[键盘分支](../lib/ui/widgets/game_list_widget.dart#L1429)传过滤排序结果。[范围累加](../lib/ui/widgets/multi_select_controller.dart#L56)后，[右键处理](../lib/ui/widgets/game_list_widget.dart#L2663)读取该选择集合。

**实施顺序。** 两种视图先构造同一组 A/C 可见的失败用例；让 Shift+鼠标与 Shift+Enter 共享同一顺序来源。分别核对「范围选择」「全选本页」「反选本页」「无限滚动」的现有范围，不把四者改成一种。打开危险操作确认时固定目标 ID，刷新重排不替换为别的条目。

**决定。** 新选区不纳入被搜索隐藏的项，这是确定的。对于用户此前主动跨页选过、后来才被过滤掉的项，按 D1 单独说明/确认，不悄悄清掉或执行。

**验收。** 两视图 × 两种输入均回调 `[A,C]`；用可逆的仓库替身断言 B 从未收到写入，确认取消时调用数为 0。再测先换页、清搜索、刷新同 ID、新列表移除一项、收藏页项消失后的焦点与选择。扩展[现有列表测试](../test/ui/widgets/library_motion_test.dart)，危险目标跑 V01。
