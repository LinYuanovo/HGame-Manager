# K06 刮削任务的离页与返回

目标：用户知道离开页面会发生什么，回来能找到队列的去向，而已取得的候选可以继续确认。[计划与 D3](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#决策与保守边界) · [Kubai 017](https://vibedesign.tips/017-loading-states/) · [016](https://vibedesign.tips/016-toast-or-notification/)。

**实施记录（2026-11-27，已随 `6f5eeb6` 合入 `master`）。** [路由](../lib/ui/pages/app_router.dart)在首次访问后保留本次运行的[刮削页面](../lib/ui/pages/scraper/scraper_page.dart)并支持切页后台继续，完成后通过应用内通知返回队列与日志。验证见[Windows 跨页刮削专项](../integration_test/scraper_background_windows_test.dart)。以下为原始背景与验收要求。

**证据边界。** Windows 实测扫描后有 1 项，切到工具再返回，任务列表和日志清空；预置的 1 个确认候选仍在。[路由](../lib/ui/pages/app_router.dart#L139)替换内容页，[销毁](../lib/ui/pages/scraper/scraper_page.dart#L81)及[工作循环](../lib/ui/pages/scraper/scraper_page.dart#L1049)停止领新项；[候选 Provider](../lib/core/providers/scrape_review_provider.dart#L27)独立。没有证据认为离页撤销了在途 HTTP，也不要求跨应用重启恢复。

**已确认的行为。** 切页不中断本次扫描或抓取，返回时保留队列、日志和统计。后台完成后提供「查看结果」；抓到候选与已经保存分别计数。开启确认时返回后再审阅，关闭确认时沿用原自动保存链；需要站点验证或旧图处理时通知返回。只有主动停止才停止领取新项，退出应用不续跑。

**验收。** 通过真实 `AppRouter`，用临时库和可控迟到响应分别在扫描中、抓取中、有候选、部分失败和结束后切页；核对领任务次数、实际请求、统计、日志、候选及落盘次数。点停止后再返回不重复提交；打开设置弹窗不等同离开内容页。按 D3 明确应用退出分支。参考[刮削页专项](../integration_test/scraper_result_motion_test.dart)，不把模拟候选当真实在途请求证明。
