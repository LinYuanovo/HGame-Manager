# K10 设置控件与保存时机

目标：用户从控件和操作行能判断一项更改何时生效；提交失败能定位到具体字段。[计划的设置清单](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md#九条操作链的签收范围) · [Kubai 020](https://vibedesign.tips/020-choice-controls/) · [016](https://vibedesign.tips/016-toast-or-notification/)。

**实施记录（2026-11-26）。** [设置指南](../docs/guide/settings.md)列出全部六组的生效时机；待保存的布尔项使用复选框，分组内说明即时偏好和独立操作。LLM 地址、模型错误分别保留并聚焦首错；代理测试使用草稿客户端；保存只提交有变更的键。专项见[表单](../test/ui/pages/settings/settings_commit_draft_test.dart)、[Windows 重开和关窗](../integration_test/settings_draft_windows_test.dart)、[写入失败与重试](../test/unit/app_settings_test.dart)。以下为修改前的证据和验收要求。

**依据。** [双击启动](../lib/ui/pages/settings/settings_page.dart#L1241)立即写偏好；[刮削后确认](../lib/ui/pages/settings/settings_page.dart#L580)只更新草稿；[翻译开关](../lib/ui/pages/settings/metadata_translation_settings.dart#L165)回调至[父表单](../lib/ui/pages/settings/settings_page.dart#L605)，在[保存](../lib/ui/pages/settings/settings_page.dart#L3489)中校验、写入。三者都用开关样式。无效的 LLM 地址或空模型目前跳到刮削分组并短提示，未直接指向出错字段。

**实施顺序。** 依次核对 30 个设置项的读取、即时副作用、提交入口（含「扫描游戏库」）、持久化和重启需求。按分组区分「立即生效」与「保存后生效」：前者继续用 Switch，后者的布尔项默认用 Checkbox。子弹窗单独保存/取消，外层关闭不误承诺撤回已生效项。以[现有配置校验](../lib/core/models/metadata_translation_config.dart#L49)为标准，错误定位到地址或模型，字段附近保留提示，首次错误获焦，修正后清除；代理等确实已有就地结果的项保留。

**验收。** 每类各取代表项，逐步断言页面值、Provider 和重开配置：即时项不依赖保存；草稿项取消不落盘、保存才生效；确认开关改变不影响已开始的任务。若地址和模型均错，定位具体字段；修正一项时保留另一项的错误。只含即时改动时不触发 K09 的弃稿确认。覆盖浅深色、大字体、Tab/Space 和测试连接忙碌状态；参考[翻译设置](../test/ui/pages/settings/metadata_translation_settings_test.dart)、[确认开关](../test/ui/pages/scraper/scrape_review_naming_test.dart)。
