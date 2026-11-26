# K09 详情、设置和图库的草稿边界

目标：用户能继续编辑或明确放弃；“取消”的实际文件、数据库和设置后果与界面一致。[计划](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md) · [Kubai 009](https://vibedesign.tips/009-overlays/)。

**实施记录（2026-11-26）。** [退出守卫](../lib/ui/widgets/draft_exit_guard.dart)接入详情、设置与图库；主窗先汇总所有草稿决定，再清理。详情只比较待保存字段和标签；图库把新增文件暂存，确认后才发布并写库；设置不撤销即时偏好。原生专项：[详情](../integration_test/detail_draft_windows_test.dart)、[图库](../integration_test/gallery_draft_windows_test.dart)、[设置](../integration_test/settings_draft_windows_test.dart)。[交接](../docs/reviews/kubai-ui-implementation-handoff-2026-11-26.md#实施状态与交付凭据)区分实际通过与待验组合。以下为修改前的发现和实施要求。

**已核实的三种边界。** 详情[进入编辑](../lib/ui/pages/games/game_detail_page.dart#L155)重置控制器，[取消](../lib/ui/pages/games/game_detail_page.dart#L4331)直接退编辑，[PopScope](../lib/ui/pages/games/game_detail_page.dart#L677)仅考虑图片查看器。设置[底部取消](../lib/ui/pages/settings/settings_page.dart#L635)直接退弹窗；字段分为即时与待保存。图库[添加本地/URL 图片](../lib/ui/widgets/image_manager_dialog.dart#L33)会先[写入游戏图片目录](../lib/core/services/image_service.dart#L89)，图集/封面直到[保存](../lib/ui/widgets/image_manager_dialog.dart#L139)才写库。重新排序不是立即写库；新增图取消后留下未登记文件是可由源码推出的风险，尚待隔离目录验证。

**实施顺序。** 为各表单记录真正待提交的初值与草稿，保存成功才刷新基线；修改后再改回原值不算脏。底部取消、实际可见的关闭入口、遮罩、Esc/返回统一经过本表单的退出决定，先关最上层预览。只在有未保存修改时提供「继续编辑／放弃修改」。即时生效的子操作（如设置偏好或明确单独保存的子窗动作）不随父窗回滚。核查系统关主窗的独立路径，不能以弹窗 `PopScope` 代替；与整库导入的关闭锁协调。

**图库特别处理。** 首选将新文件暂存到可追踪位置再发布；若用本次新建清单，则只清理本操作拥有且仍未引用的文件。写库或文件发布失败保留可恢复状态；目录内原图、外部引用、原封面不因取消受损。已有图片移除是在确认发布后才处理，不应在拖动/预览时删原件。

**验收。** 原生临时库分别改名/正文/攻略/标签/设置字段，验证继续、放弃、改回、保存失败再试；无修改退出不多一次弹窗。添加两张同名来源图片、移除/重排并取消、保存失败、正在下载时关闭或请求迟到：比较操作前后的文件、DB 图集/封面与 metadata。沿用[命名基线](../integration_test/game_naming_windows_test.dart)与[图片刷新基线](../integration_test/image_refresh_windows_test.dart)，不在普通 widget 测试做真实文件 IO。
