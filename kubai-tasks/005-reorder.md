# K13 图库与分类拖排的落点、取消和键盘操作

目标：可看出将放在哪里、能撤回尚未确认的拖动，不破坏封面及未显示的分类。[计划与 V05](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#专项验证与退出条件) · [Kubai 005](https://vibedesign.tips/005-drag-ripple/) · [004](https://vibedesign.tips/004-continuous-corners/)。

**依据。** 图库[指针移动](../lib/ui/widgets/draggable_image_grid.dart#L49)实时更新**父弹窗内的草稿顺序**；有占位、着色和 `LayoutReflow`，但没有独立插入线或键盘排序分支，拖动结束只清标记。直到[保存](../lib/ui/widgets/image_manager_dialog.dart#L139)才登记图集。[分类](../lib/ui/pages/categories/categories_page.dart#L101)有预览与 FLIP 让位；[结束](../lib/ui/pages/categories/categories_page.dart#L185)将可见项顺序合回全量并在发生变化时保存，目前结束回调不区分有效落点与外部释放。两种提交边界不可混用。

**实施顺序。** 每次抬起时记下本次拖前顺序和选中封面身份；移动只提供预览、抓取光标和明确插入位置。有效放下才接受该次顺序；Esc/拖出恢复到本次拖前，图库不抹去同一草稿里更早的修改。给键盘一个能发现的移位操作及落位反馈，浮起时保持焦点。设置中的侧栏、菜单、命名规则等已有重排控件只抽查同类问题，再决定是否复用。

**验收。** 首/尾、跨行、滚动到末项、拖出、Esc、键盘移动与保存/放弃；封面随图的稳定身份，隐藏标签保持相对位置。减弱动效保留插入线和结果。另对比[封面边框与内裁切](../lib/ui/widgets/draggable_image_grid.dart#L194)的 1/2 像素边宽和焦点/选中状态；若证实边缘不同心再局部修，不全局替换圆角档位。沿[Windows 图片与排序基线](../integration_test/fluxdo_motion_flow_test.dart)验收。
