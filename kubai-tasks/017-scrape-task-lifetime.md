# K06 刮削任务的离页与返回

目标：用户知道离开页面会发生什么，回来能找到队列的去向，而已取得的候选可以继续确认。[计划与 D3](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#决策与保守边界) · [Kubai 017](https://vibedesign.tips/017-loading-states/) · [016](https://vibedesign.tips/016-toast-or-notification/)。

**证据边界。** Windows 实测扫描后有 1 项，切到工具再返回，任务列表和日志清空；预置的 1 个确认候选仍在。[路由](../lib/ui/pages/app_router.dart#L139)替换内容页，[销毁](../lib/ui/pages/scraper/scraper_page.dart#L81)及[工作循环](../lib/ui/pages/scraper/scraper_page.dart#L1049)停止领新项；[候选 Provider](../lib/core/providers/scrape_review_provider.dart#L27)独立。没有证据认为离页撤销了在途 HTTP，也不要求跨应用重启恢复。

**决策后实施。** 若选后台：让队列、日志、统计和取消意图由当前运行期的任务持有，页面订阅；切换页面不重启任务。需要用户确认、旧图清理或人工站点验证时给返回入口，不在无关页面抢焦点。若选前台：在真实导航变更前询问，留下则无副作用，明确停止则停止领新项并交代在途处理。保留现有任务开始快照、失败定位、重试和共享候选来源。两种方案均区分「没扫描」「没有来源」「全部已刮削而跳过」「有待确认」。

**验收。** 通过真实 `AppRouter`，用临时库和可控迟到响应分别在扫描中、抓取中、有候选、部分失败和结束后切页；核对领任务次数、实际请求、统计、日志、候选及落盘次数。点停止后再返回不重复提交；打开设置弹窗不等同离开内容页。按 D3 明确应用退出分支。参考[刮削页专项](../integration_test/scraper_result_motion_test.dart)，不把模拟候选当真实在途请求证明。
