# K13 图库与分类拖排的落点、取消和键盘操作

目标：可看出将放在哪里、能撤回尚未确认的拖动，不破坏封面及未显示的分类。[计划与 V05](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#专项验证与退出条件) · [Kubai 005](https://vibedesign.tips/005-drag-ripple/) · [004](https://vibedesign.tips/004-continuous-corners/)。

**修改前。** 图库指针移动时实时改父弹窗草稿，直到保存才登记图集；分类在拖动结束时把可见顺序合回全量，但不区分有效落点与外部释放。两者已有让位动画，都缺少独立插入线及键盘排序。

**实施顺序。** 每次抬起时记下本次拖前顺序和选中封面身份；移动只提供预览、抓取光标和明确插入位置。有效放下才接受该次顺序；Esc/拖出恢复到本次拖前，图库不抹去同一草稿里更早的修改。给键盘一个能发现的移位操作及落位反馈，浮起时保持焦点。设置中的侧栏、菜单、命名规则等已有重排控件只抽查同类问题，再决定是否复用。

**验收。** 首/尾、跨行、滚动到末项、拖出、Esc、键盘移动与保存/放弃；封面随图的稳定身份，隐藏标签保持相对位置。减弱动效保留插入线和结果。另对比[封面边框与内裁切](../lib/ui/widgets/draggable_image_grid.dart)的 1/2 像素边宽和焦点/选中状态。沿[Windows 图片与排序基线](../integration_test/fluxdo_motion_flow_test.dart)验收。

**实施记录（2026-11-27，已随 `6f5eeb6` 合入 `master`）。** [共享网格](../lib/ui/widgets/app_reorder_grid.dart)处理目标格、取消、边缘滚动和键盘移位；[图库](../lib/ui/widgets/image_manager_dialog.dart)接受草稿，[分类](../lib/ui/pages/categories/categories_page.dart)接受排序偏好。两档边框均按「外圆角减当前边宽」内裁切。测试结果和同尺度实机图见[交接记录](../docs/reviews/kubai-ui-implementation-handoff-2026-11-26.md#k13-reorder)。
