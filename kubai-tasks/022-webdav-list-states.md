# K03 WebDAV 的空目录、读取失败和上传查重

目标：用户在设置与单游戏存档看到可信的云端状态；列表读失败时，不依据“空”继续写远端。[计划](../docs/reviews/kubai-ui-implementation-plan-2026-11-26.md) · [Kubai 022](https://vibedesign.tips/022-empty-states/)。

**实施记录（2026-11-26，已随 `6f5eeb6` 合入 `master`）。** 已在 [WebdavService](../lib/core/services/webdav_service.dart)、[设置页](../lib/ui/pages/settings/settings_page.dart)、[云存档弹窗](../lib/ui/pages/games/cloud_backup_dialog.dart)与[存档管理](../lib/ui/pages/games/save_management_dialog.dart)拆分空目录与列举失败，并阻止查重失败时上传。验证见[列表测试](../test/services/webdav_listing_test.dart)、[界面测试](../test/ui/pages/games/webdav_listing_ui_test.dart)与[Windows 上传预检](../integration_test/webdav_upload_preflight_windows_test.dart)。以下为改造前依据与验收要求。

**依据。** [应用备份列表](../lib/core/services/webdav_service.dart#L58)、[游戏文件夹](../lib/core/services/webdav_service.dart#L408)、[游戏备份列表](../lib/core/services/webdav_service.dart#L443)在已测 `207` 空、`401`、`503` 下均返回空。除了[设置](../lib/ui/pages/settings/settings_page.dart#L4033)与[云存档弹窗](../lib/ui/pages/games/cloud_backup_dialog.dart#L86)，[上传前检查同名文件](../lib/ui/pages/games/save_management_dialog.dart#L1261)也消费同一结果。

**实施顺序。** 从服务边界区分「已成功列出」和「列举失败」；给认证/权限、暂时不可用和无效响应可辨认的结果。两个列表界面显示检查账号或重试按钮；有上次成功数据时明确这是旧列表。上传预检无法确认同名时停在当前项，不自动走 `PUT`。保留正常成功空目录及同名跳过；`404` 须按资源层级处理，核对现有根目录创建逻辑与服务器返回值，不能一概当成功或一概报故障。共享 XML 解析如果改变，检查增量图片清单调用方。

**验收。** 用本机 HTTP 服务记录方法和计数，至少包括 `207` 空/非空、`401`、`403`、`503`、损坏响应、超时，以及相应目录的 `404`。列表失败/重试、重新鉴权后恢复、同名存在/不存在均跑到两个界面或其真实消费方；查重失败 `PUT=0`。沿用[本机 HTTP 样例](../test/services/webdav_incremental_image_test.dart)与[Windows 下载回归](../integration_test/webdav_download_windows_test.dart)。UI、日志和测试证据均不用真实地址或凭据。
