# K05 更新来源后立即重新刮削

目标：详情保存新来源后，确认按钮所说的动作在当前游戏上实际发生。[计划与五入口表](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#五入口验收矩阵) · [Kubai 009](https://vibedesign.tips/009-overlays/)。

**实施记录（2026-11-26，已随 `6f5eeb6` 合入 `master`）。** 已在 `game_detail_page.dart` 打通保存新非空来源后选择「立即刮削」复用 `_rescrapeGame`；「稍后」零请求、保留手动名称。专项回归见[详情重刮 Windows 专项](../integration_test/detail_rescrape_after_save_windows_test.dart)与[交接状态](../docs/reviews/kubai-ui-implementation-handoff-2026-11-26.md#实施状态与交付凭据)。以下为修改前的依据与验收要求。

**依据。** [保存与重读](../lib/ui/pages/games/game_detail_page.dart#L4484)后，来源变为非空新值会询问；[「立即」分支](../lib/ui/pages/games/game_detail_page.dart#L4660)关闭详情并提示手动扫描，并未调用[已有 `_rescrapeGame`](../lib/ui/pages/games/game_detail_page.dart#L4960)。静态确认，不代表已用真实站点复现。

**实施顺序。** 保持 `GameTagEditService` 的资料/标签/改名提交在先；只在成功取得新记录、用户确认且详情仍有效时调用已有重刮流程。处理保存锁释放、二次点击和弹窗层级。复用域名解析、`reviewSingleScrapeResult` 和 [ScrapeReviewService](../lib/core/services/scrape_review_service.dart)；在重刮任务开始时读取确认偏好。抓取失败不能把刚成功保存的字段误报成保存失败。

**验收。** 用可记录调用的本机来源：旧→新并选立即，目标 ID 为当前 ID、使用新来源、请求仅一次；另核对共享确认与自动保存两种结果。「稍后」、来源未变或清空、资料保存失败均零次。覆盖卡片详情返回、手动名称优先、不同来源失败后能重试。与[命名专项](../test/ui/pages/scraper/scrape_review_naming_test.dart)及[原生确认基线](../integration_test/scrape_review_windows_test.dart)一起验证。
