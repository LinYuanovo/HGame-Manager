# K07 软件更新进度与退出政策

目标：同一更新阶段，鼠标、键盘和两个更新入口给出相同且诚实的反馈。[计划与 D4](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#决策与保守边界) · [Kubai 009](https://vibedesign.tips/009-overlays/) · [017](https://vibedesign.tips/017-loading-states/)。

**修改前的证据。** 下载进度窗禁用遮罩关闭；原始审查实测点外部保留、Esc 消失。自动／恢复和手动更新各自等待下载与安装，结束时按栈顶关闭，可能关错后来打开的弹窗。

**已实施。** [自动／恢复](../lib/main.dart)与[手动](../lib/ui/pages/settings/settings_page.dart)共用 `runAppUpdateWithProgress`。成功或失败只移除本次更新创建的路由；其他对话框与底层页面不动。交互退出政策仍待 D4，不把关闭界面视为下载已取消。[定向回归](../test/ui/widgets/app_update_progress_route_test.dart)。

**实施顺序。** 根据 D4 在更新专属调用和共享对话框关闭入口明确区分可关闭、隐藏、可取消的阶段。程序完成只关闭自己打开的进度路由，不误关后续弹层；切换阶段保留已下载字节、已知/未知总量。不要因修进度窗而破坏普通弹窗 Esc、文件夹移动的显式取消或确认表单的忙碌锁。

**验收。** 以 `ValueNotifier` 和替身下载器持续推送进度，分别从自动/手动入口触发，按 Esc、点遮罩、连续返回、下载失败、重试和完成；窗口状态、调用计数与真实任务状态一致。另测上次未完成的恢复提示及手动下载出口。补充[更新服务回归](../test/services/app_update_service_test.dart)；常规验收不替换当前安装，真实安装重启单列 V06。
