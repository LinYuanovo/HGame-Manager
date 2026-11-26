# K15 攻略浮窗的缺失配图与恢复

目标：在攻略里读到两段文字之间的图时，能分辨原稿没有图，还是图没有载入。[计划](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md) · [Kubai 022](https://vibedesign.tips/022-empty-states/)。

**修改前。** 本地文件缺失、解码失败和远程加载失败都直接收起图片；父窗的攻略获取已有过时响应保护，但不能证明子窗图片也受保护。

**交付。** [攻略浮窗](../lib/ui/windows/guide_window.dart)保留原有正常图片布局和预览入口，[内联配图](../lib/ui/windows/guide_inline_image.dart)在对应图位提示恢复操作。[Windows 专项](../integration_test/guide_inline_image_windows_test.dart)检查同路径修复、回环请求次数、切换游戏及旧图迟到。

**实施顺序。** 仅失败图位显示小尺寸说明：本地缺失提示到详情检查配图，文件修复后可重新读取；暂时性网络失败可就地重试。保留正文、阅读顺序、滚动位置和焦点；访问失败不反复自动请求。详情图片查看器、确认窗的候选图已有各自失败表现，抽查一致性，不把整页替换成错误。

**验收。** 隔离目录中“正文—图—正文”：本地缺失、文件损坏、回环服务先失败后成功及切到另一游戏时迟到响应。应能读到图位状态并继续阅读；重试只影响该图。通过[主窗服务](../lib/core/services/guide_window_service.dart)打开原生子窗口，复查置顶、透明度、字号、各游戏滚动位置和全局快捷键；关闭子窗不退出主程序。对照[攻略搜索专项](../test/ui/pages/games/guide_search_loading_test.dart)。
