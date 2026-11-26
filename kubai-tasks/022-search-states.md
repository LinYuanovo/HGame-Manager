# K08 搜索状态和提示文字的可读性

目标：从游戏、分类或攻略搜索的结果区能判断「还没搜」「没有匹配」「没有任何条目」或「读失败了」，并能直接采取下一步。[计划与 V05](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#专项验证与退出条件) · [Kubai 022](https://vibedesign.tips/022-empty-states/)。

| 入口 | 核实到的问题 | 实施与期望 |
|---|---|---|
| 游戏及复用列表 | [过滤](../lib/ui/widgets/game_list_widget.dart#L435)后数量为零走[首次用库的提示](../lib/ui/widgets/game_list_widget.dart#L1346)。 | 有原始数据但无匹配时，保留搜索框和词，提供「清除搜索」；首次真空库才给设置/扫描入口。收藏、已玩、通关、标签子页保留各自的空态；清词遵循原来的页码恢复。 |
| 分类 → 标签/系列 | [原始集合为空](../lib/ui/pages/categories/categories_page.dart#L280)会提前返回，添加按钮在非空分支；过滤后为零却只画空网格。 | 真为空且允许手动添加时复用现有添加动作；过滤为空时保留工具栏，说明搜了什么并可清除。不要要求用户重新刮削才能创建首个自定义标签。 |
| 攻略搜索与刮削任务 | [攻略](../lib/ui/pages/games/guide_search_dialog.dart#L38)初始只有关键词，[空结果分支](../lib/ui/pages/games/guide_search_dialog.dart#L529)却直接写「无搜索结果」；抓取失败的短提示消失后可能回到相同样式。刮削中心[空清单](../lib/ui/pages/scraper/scraper_page.dart#L520)未区分尚未扫描和已扫描但全部跳过。 | 攻略区按未提交/加载/成功空/成功有数据/失败显示，失败保留词和重试；保留现有迟到响应保护。刮削空态与 K06 对齐：缺库、全部跳过分别指向正确操作。 |

**视觉依据与默认。** 游戏工具栏样例浅色/深色占位文字对比约 2.25:1 / 3.11:1；[共享搜索框](../lib/ui/theme/app_theme.dart#L1948)在次要文字上再叠 60% 透明度。使用可读的主题角色和已有 `EmptyStateWidget`，不硬编码页面颜色。默认先修已有证据的可编辑搜索框；不将结果外推到所有控件。

**验收。** 两主题、长词、输入焦点、无匹配后清词、离线后重试；用线上组件的渲染表面测普通提示文字 ≥4.5:1，并记录前景/背景与采样区域。复查[攻略搜索](../test/ui/pages/games/guide_search_loading_test.dart)、[主题](../test/ui/theme/theme_test.dart)和[Windows 工具栏](../integration_test/dropdown_control_exe_test.dart)。

**实施结果（2026-11-26）。** 四个入口的专项与 Windows 验收已通过；共用搜索框在实测浅/深色玻璃表面的提示字对比度为 9.05:1 / 11.93:1。[复验方式与边界](../docs/reviews/kubai-ui-implementation-handoff-2026-11-26.md#实施状态与交付凭据)。
