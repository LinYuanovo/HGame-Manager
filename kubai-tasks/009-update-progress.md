# K07 软件更新进度与退出政策

目标：同一更新阶段，鼠标、键盘和两个更新入口给出相同且诚实的反馈。[计划与 D4](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#决策与保守边界) · [Kubai 009](https://vibedesign.tips/009-overlays/) · [017](https://vibedesign.tips/017-loading-states/)。

**实施记录（2026-11-27，已随 `6f5eeb6` 合入 `master`）。** [进度通知](../lib/ui/widgets/app_update_progress_toast.dart)在标题栏下方居中常驻展示下载进度，校验通过后自动进入安装；跨页及安装交接见[更新服务测试](../test/services/app_update_service_test.dart)与[Windows 专项](../integration_test/app_update_toast_windows_test.dart)。以下为改造背景与验收要求。

**修改前的证据。** 下载进度窗禁用遮罩关闭；原始审查实测点外部保留、Esc 消失。自动／恢复和手动更新各自等待下载与安装，结束时按栈顶关闭，可能关错后来打开的弹窗。

**应用入口。** [自动／恢复](../lib/main.dart)与[手动](../lib/ui/pages/settings/settings_page.dart)共用 `installAppUpdate`。任务进度由应用级玻璃通知展示，可以继续使用其他页面。失败允许重试，不关闭主窗。

**D4 已确认。** 下载时常驻显示进度，直到校验完成。已知总量显示百分比，未知总量显示字节数；只在包校验通过后提示并自动进入安装。关闭设置、普通弹窗的 Esc 和遮罩操作不结束下载。

**验收。** 以 `ValueNotifier` 和替身下载器持续推送进度，分别从自动/手动入口触发，按 Esc、点遮罩、连续返回、下载失败、重试和完成；窗口状态、调用计数与真实任务状态一致。另测上次未完成的恢复提示及手动下载出口。补充[更新服务回归](../test/services/app_update_service_test.dart)；常规验收不替换当前安装，真实安装重启单列 V06。
