# K11 短提示、操作按钮与错误恢复

目标：提示的呈现位置和持续时间由用户是否需要采取动作决定。[计划](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md) · [Kubai 016](https://vibedesign.tips/016-toast-or-notification/)。

**实施记录（2026-11-26）。** [提示队列](../lib/ui/theme/glass_toast.dart)按浮层显示一条，带操作的提示可用键盘、关闭或暂停计时。代表性失败留在列表、存档或编辑区：草稿未提交与资料已写入但回读失败分开提示；翻译和代理测试不回显远端正文或请求地址。见[交接与验收](../docs/reviews/kubai-ui-implementation-handoff-2026-11-26.md#实施状态与交付凭据)。以下是修改前的发现和验收要求。

**源码边界。** [共享 Toast](../lib/ui/theme/app_theme.dart#L984)支持自定义时长和操作按钮，**默认** 2 秒；每次插入独立浮层，在同一位置用 `Timer` 移除，没有悬停/聚焦暂停机制。[确认窗「前往设置」](../lib/ui/pages/scraper/scrape_review_dialog.dart#L223)实际指定 8 秒。必要的表单校验、[详情保存失败](../lib/ui/pages/games/game_detail_page.dart#L4677)以及若干列表的加载错误直接展示异常文本。[AppLoadError](../lib/ui/widgets/app_loading.dart#L9)本已有重试按钮。

**实施顺序。** 短成功结果沿用 Toast；需要修正的错误留在项/字段上，长任务的阶段和进度留在任务界面。技术详情保留在脱敏日志或用户主动展开的详情。不要因为只有提示文案含「失败」就依赖默认绿色对勾；例如[图库下载失败](../lib/ui/widgets/image_manager_dialog.dart#L108)未显式传错误类型。对带按钮的提示提供可达的关闭、悬停/焦点暂停及恢复；同一层连续提示有替换/排队规则，不把仍待用户操作的按钮盖在下面。状态可读但普通提示不抢焦点。

**边界决定。** 优先复用现存入口，不为一条消息增加全局通知中心；刮削完成是否需跨页提示取决于 D3。不可恢复的删除用 K02 的事前确认，可恢复且安全的动作才有资格提供撤销。

**验收。** 连续成功与失败、按钮聚焦越过原超时仍可点击、关闭后焦点回原处、父路由退出释放计时器；同一错误在用户处理前仍可找到。LLM/代理/存档失败等代表项不把 URL 凭据、Cookie 或密钥送入 UI 与工单。沿[确认提示基线](../test/ui/pages/scraper/scrape_review_naming_test.dart)和[异步动作](../test/ui/widgets/motion_async_actions_test.dart)各验一条。
