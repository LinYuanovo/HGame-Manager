# HGame-Manager 界面与操作链交接

**接手位置：K01–K15 已全部实施并合入 `master`（`6f5eeb6`、`f24e641`、`72e4ce1`），已纳入 `v1.5.9`。** 最近一轮对账见[五入口与备份回滚](#acceptance-1128)及[收尾整合](#merge-1128)，尚需设备或外部环境的项目见[人工实机清单](../validation/kubai-ui-windows-2026-11-27.md#人工实机抽查清单)。[实施状态与交付凭据](#实施状态与交付凭据)与[实施计划](kubai-ui-implementation-plan-2026-11-26.md#任务清单与批次)保留各批次和交付证据。

## 工作区与最短接手路径

- 仓库为 `E:\Programs\Trae Projects\HGame-Manager`。首轮提交 `4b7aaf2` 位于本地 `codex/kubai-design-review`；父提交 `1447e51` 提供刮削确认、自定义名称与重新定位；最终于 2026-11-28 经 `6f5eeb6` 合入 `master`，随后 `f24e641` 与 `72e4ce1` 完成按钮布局与入口收口。`git diff 1447e51..4b7aaf2` 只看首批改动，包含三份总文档及 `kubai-tasks/`。审查时同目录已有其他未提交修改，仍应单独保留。
- 进仓先执行 `git status --short --branch`、`git rev-parse --short HEAD`，阅读[项目约束](../../AGENTS.md)和[架构](../../ARCHITECTURE.md)。若有 `.codegraph/`，先定位符号；索引提示已变更时以当前文件为准。不要用清理、切分支或全量暂存来制造“干净基线”。
- 本轮沿用两条既有行为（不是新的产品审批）：D1 保留主动跨页选择，危险操作显示筛选外数量并可取消调整；D2 以右键已有的「预设系列不可修改」对齐批量入口，同名普通标签仍可删。K06、K07 分别依赖 D3、D4；其他独立项可按计划先做。
- 每完成一项，在下方对应行补「日期、采用的决定、实际改动、专项命令/结果、未跑项及原因」，保留审查报告原意。真实行为落地后按项目约定更新 README/指南/FAQ、架构和必要的开发约束。提交边界在每轮验收中单列。

## 已有证据如何使用

| 审查记录 | 它证明什么 | 它不证明什么 |
|---|---|---|
| 27 个既有专项：列表 8、移动进度 4、批量导入 5、攻略搜索 4、确认/名称/重新定位 6 | 这些既有场景在当时工作区通过，是改动后需维持的基线 | 未覆盖所有主题、入口、站点或文件异常 |
| 10 个临时观察：选择 4、更新浮层 1、存档删除 2、WebDAV 3 | 选择回调会含隐藏项；Esc 可关闭进度窗；存档服务拒绝也能显示成功；`207` 空、`401`、`503` 三组真实回环共 9 次 `PROPFIND` 被处理为空 | 观察断言有意匹配当时的错误表现，不是修复后的通过标准；未删除真实文件、未下载真实更新 |
| 2 个 Windows 专项：已有布局验收 + 临时跨页/扫描样例 | 选定控件在浅深色/文字倍率下的可见边界；真实路由切回后队列/日志清空而预置候选尚在；通关页同一游戏未选时 `0/0`、显式选中才收到扫描调用 | 预置候选不证明完整站点抓取；通关样例使用临时目录和可记录调用的扫描器，不证明真实存档发现率 |
| 网页与对比取样 | 文档站已构建；桌面指南侧栏、移动视口菜单到存档章节锚点走通；Windows 样例搜索占位字约 2.25:1/3.11:1 | 构建不等于全部正文与真机 Safari 验收；一次取样不外推整套主题 |

合计 **39 个历史 Flutter 检查 = 27 + 10 + 2**，不计入本轮通过数。实施使用保留在仓库内的正式回归；诊断只记录虚构 ID、计数、状态码和占位路径，不将实际游戏内容、令牌或个人存档随交接转发。

## 三轮发现对账

| 审查来源 | 逐项去向 | 复核结论 |
|---|---|---|
| 第一轮 1–3 | ① 搜索空态 → K08；② 评论悬停 → K12；③ Toast → K11，表单错误 → K10 | 游戏搜索用过滤后的数量判断首次空库；评论浮层确实即时开关且固定在窗口顶部；Toast 有独立计时器，但**支持覆盖默认 2 秒**。需要暂停的是可操作提示，需要持久显示的是仍待处理的错误。 |
| 第一轮 4–6 | ④ 设置开关 → K10/K09；⑤ 拖排 → K13；⑥ 嵌套圆角 → V05/K13 | 翻译与刮削确认等待提交，其他代表开关即时落盘；图库预览顺序先改草稿，分类有让位动画。封面 2px 选中边框和内裁切可做几何对照；仅凭 token 多，没有证据支持全局收敛。 |
| 第二轮 1–3 | ① 刮削生命周期 → K06；② 搜索恢复 → K08；③ 批删反馈 → K02/K01 | 页面销毁停止领新项，已发请求不等同撤销，同次运行已取得的候选独立保留；两种空态、吞掉单项异常及只报成功数均能追到调用方。 |
| 第二轮 4–6 | ④ 详情/设置草稿 → K09；⑤ 分类搜索/删后计数 → K08/K02；⑥ 设置提交语义 → K10 | 只拦确实改过的待保存项；详情编辑头部部分按钮本就隐藏，重点验实际取消、Esc、遮罩等可达出口。分类删后 0 与预设系列批删保护是两个问题，后者需 D2。 |
| 第二轮 7 | 错误信息分层 → K11；工具启动 → K14；攻略浮窗坏图 → K15 | 确有页面直接插值异常；工具已有双击、右键启动和行内错误，缺的是发现与运行反馈；浮窗确实隐藏本地缺失、解码失败和远程错误。 |
| 覆盖审查八项 | ① K01；② K02；③ K03；④ K04；⑤ K05；⑥ K06；⑦ K07；⑧ K08 | 八项逐一保留；另追到 WebDAV 上传前查重、图库取消产生的文件、设置页翻译草稿。九条操作链及尚未实跑的组合在计划中另有登记。 |

## 实施状态与交付凭据

| 项 | 当前状态 | 已取得的证据／待签收条件 |
|---|---|---|
| K01 | 已实施并合入 `master`（`4b7aaf2` → `6f5eeb6`） | 列表/海报 × Shift 点击/Shift+Enter 采用筛选后的顺序；刷新按 ID 保留，页内全选/反选不抹掉其他页的主动选择。[列表回归](../../test/ui/widgets/library_motion_test.dart)与[Windows 实际批删](../../integration_test/bulk_selection_files_windows_test.dart)：取消后 A/B/C 的文件和记录均在；确认后只删除 A/C，B 的内容与 ID 不变。 |
| K02 | 已实施并合入 `master`（`4b7aaf2` → `6f5eeb6`） | [游戏批删](../../test/ui/widgets/game_batch_delete_test.dart)分开处理删记录、删目录和部分失败；原路径失效保留记录，备份嵌套阻止递归删除。另验[存档单/批删](../../test/ui/pages/games/save_management_delete_test.dart)返回 `false`、异常、连续触发与仅重试失败项；[分类](../../test/ui/pages/categories/categories_delete_test.dart)核对实际删除数、预设系列和普通同名标签。黑名单验证至设置读写契约，未模拟整机断电。 |
| K03 | 已实施并合入 `master`（`4b7aaf2` → `6f5eeb6`） | [真实 HTTP 列表](../../test/services/webdav_listing_test.dart)验证三种 PROPFIND、207/401/403/503、超时及并发建目录；[界面](../../test/ui/pages/games/webdav_listing_ui_test.dart)核对失败、重试、同配置旧列表以及账号/游戏切换时的迟到响应。[Windows 上传](../../integration_test/webdav_upload_preflight_windows_test.dart)：不可用和同名均为零 PUT，真实空目录才上传，服务端收到的字节相同；原生下载四项回归通过。 |
| K04 | 已实施并合入 `master`（`4b7aaf2` → `6f5eeb6`） | [真实目录与 SQLite](../../integration_test/cleared_scan_windows_test.dart)：普通与自定义通关位置各写一项，仅备份不写，普通库 `Backup` 子目录只在已玩页扫描，已有路径不再探测。定位并修正升级与页面读取两处把普通 `Backup` 错标通关的规则；不擅自撤销历史已标记记录。另测[页面选择、刷新、迟到写入和卸载](../../test/ui/pages/played/save_path_scan_test.dart)。 |
| K05 | 已实施并合入 `master`（`4b7aaf2` → `6f5eeb6`） | [详情页实际保存、回环 HTTP 与 SQLite](../../integration_test/detail_rescrape_after_save_windows_test.dart)：立即使用新 URL 抓当前 ID 一次，确认/自动保存均生效；忙时不重入。稍后、未改、清空和保存失败均零请求；抓取失败保留资料，手动再试成功，手动名称未被覆盖。 |
| K06 | 已实施并合入 `master`（`77cfb29` → `6f5eeb6`） | 切页继续；返回保留原批次，后台完成可点「查看结果」。只保留本次运行内的刮削页；主动停止和退出应用是独立边界。详见 [K06 验收](#k06-crosspage)。 |
| K07 | 已实施并合入 `master`（`a1668d2` → `6f5eeb6`） | D4 已确认：常驻进度通知，校验通过才交接安装。自动、恢复及手动更新使用同一[进度通知](../../lib/ui/widgets/app_update_progress_toast.dart)。[Windows 原生用例](../../integration_test/app_update_toast_windows_test.dart)验证切页和安装交接提示；未运行真实安装器。 |
| K08 | 已实施并合入 `master`（`3d4cfa2` → `6f5eeb6`） | [游戏及复用列表](../../test/ui/widgets/library_search_states_test.dart)、[分类](../../test/ui/pages/categories/categories_search_states_test.dart)、[攻略](../../test/ui/pages/games/guide_search_loading_test.dart)、[刮削清单](../../test/ui/pages/scraper/scraper_scan_states_test.dart)均有经实际控件触发的回归；详情见第二轮验收。 |
| K09 | 已实施并合入 `master`（`93f9d8c` → `a8f1c6e` → `6f5eeb6`） | [退出守卫](../../test/ui/widgets/draft_exit_guard_test.dart)验证遮罩、Esc、返回及嵌套关窗；[详情](../../integration_test/detail_draft_windows_test.dart)与[图库](../../integration_test/gallery_draft_windows_test.dart)比对真实 SQLite、临时游戏目录和元数据。 |
| K10 | 已实施并合入 `master`（`93f9d8c` → `6f5eeb6`） | [设置表单](../../test/ui/pages/settings/settings_commit_draft_test.dart)区分即时与待保存项、校验首错、失败重试；[Windows 设置](../../integration_test/settings_draft_windows_test.dart)验证关窗保稿、重开配置与回环代理测试。见六组[设置说明](../guide/settings.md)。 |
| K11 | 已实施并合入 `master`（`756f306` → `6f5eeb6`） | [操作提示专项](../../test/ui/widgets/glass_toast_test.dart)与[Windows 主题和键盘验收](../../integration_test/feedback_style_windows_test.dart)；列表和详情保留就地结果，存档快照过期时先重新读取。 |
| K12 | 已实施并合入 `master`（`da0b2d5` → `a8f1c6e` → `6f5eeb6`） | [评论预览组件](../../test/ui/widgets/review_preview_button_test.dart)与[Windows 真实详情](../../integration_test/review_preview_windows_test.dart)覆盖停留、键盘、窄窗、主题、复制与保存回读（开启延时现为 400 ms）。 |
| K13 | 已实施并合入 `master`（`709af7b` → `6f5eeb6`） | [共享网格](../../test/ui/widgets/app_reorder_grid_test.dart)、[分类偏好](../../test/ui/pages/categories/categories_reorder_test.dart)与[Windows 图库和分类](../../integration_test/reorder_windows_test.dart)分别验证插入线位置、提交次数、封面身份及实际回读。 |
| K14 | 已实施并合入 `master`（`d793ab3` → `a8f1c6e` → `6f5eeb6`） | 保留同工具互斥并移除常驻启动按钮；[按钮、双击、右键与键盘专项](../../test/ui/pages/tools/tool_launch_test.dart)、[Windows 进程回归](../../integration_test/tool_launch_windows_test.dart)。 |
| K15 | 已实施并合入 `master`（`dd571a6` → `6f5eeb6`） | [图片状态](../../test/ui/windows/guide_inline_image_test.dart)、[文件与回环请求](../../integration_test/guide_inline_image_windows_test.dart)、[主窗调用真实子窗](../../test/native/guide_window_smoke.dart)分层验收。 |

### 2026-11-26 首轮独立验收

- **单元、组件与服务：17 个文件、153 项通过。** 用 `flutter test --no-pub --concurrency=1` 串行执行。列表 15、游戏删除 19、分类 7、本地存档删除 4、WebDAV 服务 43、WebDAV 界面 9、两页扫描 10，共 107 项；另 46 项为主题 token、备份、异步动作、升级迁移、路径规则、刮削确认与导入等相关回归。含可选属性失败、多个成功属性分组、无尾斜杠的集合和读取不确定时零上传。
- **Windows 原生：6 个文件、17 项通过。** 每个文件分别执行 `flutter test --no-pub -d windows integration_test/<文件名>`：批删 1、上传预检 1、通关/已玩扫描 1、详情重刮 8、[确认窗浅深色与宽窄布局](../../integration_test/scrape_review_windows_test.dart) 2、[WebDAV 下载](../../integration_test/webdav_download_windows_test.dart) 4。批删比对 SQLite 与磁盘标记；上传比对请求方法和字节；扫描使用临时用户目录；重刮比对请求路径、次数、游戏 ID 和元数据。这 17 项不计入前述 153 项。
- **文档与静态检查：** 使用指南与架构已同步，`npm run docs:build` 通过；交接表中的 K01–K15 各出现一次，两份总文档的相对文件链接有效。30 个改动 Dart 文件通过 3.11.5 格式检查。定向 `dart analyze` 为 0 错误、4 警告、129 条提示，退出码 2；4 条警告都在本轮前的代码中（详情与列表各一处图片非空断言、详情未使用的 `isLink` 参数、列表未引用的 `_formatPath`），未作为本轮清理范围。
- **适用边界：** 未操作真实游戏库、外部 WebDAV 账号或真实刮削站点。这轮没有验证跨卷搬运、系统断电、整库灾难恢复、读屏或其他十张任务卡；原有 V01–V06 及五入口矩阵仍是后续验收范围。旧版本若已把某条记录标成通关，不能仅凭路径判断是否误标，本轮不自动清除它。
- **提交边界：** `4b7aaf2` 只在本地；主分支、远程分支与版本号未变。D3（刮削切页是否继续）和 D4（更新进度能否隐藏）仍待确认。K09 与 K10 共用草稿/即时生效边界，需协调；工具多实例 D5 亦待决定。

### 2026-11-26 第二轮：K08 搜索与扫描

- **首批提交复核：** 从 `4b7aaf2` 对应树独立检出了 8 组组件、服务与迁移专项；分组复核共 110 项通过。该树的[详情重刮 Windows 专项](../../integration_test/detail_rescrape_after_save_windows_test.dart)另有 8 项通过。第二轮的工作区改动没有混入这笔提交。
- **第二轮：11 个专项文件共 98 项通过。** 其中游戏库及复用列表 6、分类 5、攻略界面 9、[2DFan 回环 HTTP](../../test/services/guide_search_response_test.dart) 1、刮削清单 5；另外 72 项为列表、分类删除、主题与下拉控件回归。清词恢复页码和输入焦点，真空分类可创建首项；攻略以已提交上下文重试，晚到结果不覆盖新查询；来源页拒绝访问与成功零结果分别验证。
- **Windows 原生另有 3 项通过。** [扫描](../../integration_test/scraper_scan_states_windows_test.dart)使用临时游戏库的真实来源与元数据，验证一键包含已刮削游戏、目录缺失和恢复；[对齐回归](../../integration_test/dropdown_control_exe_test.dart)覆盖设置和游戏工具栏；[搜索提示像素测试](../../integration_test/search_hint_contrast_windows_test.dart)渲染真实游戏列表。1280×800 的浅色工具栏，背景 `#EFEFF4`、字形 `#A0A3AF` → `#374244`，对比度 **2.19 → 9.05:1**；深色背景 `#202230`、字形 `#6B707D` → `#E0E0E0`，**3.18 → 11.93:1**。此结果是该玻璃表面的实际取样，不是所有平台或字体的保证。
- **提交复核：** 本地 `3d4cfa2` 的父提交为 `4b7aaf2`。独立候选树复验 48 项组件/服务，以及 Windows 搜索提示像素和刮削扫描各 1 项；扫描仍能从已有元数据恢复游戏资料。此复验和工作区的 98＋3 分开记录。未使用真实账号或游戏库。

### 2026-11-26 第三轮：K09/K10 草稿与设置

- **详情 → 编辑 → 退出。** [Windows 详情专项](../../integration_test/detail_draft_windows_test.dart) 14 项：资料、标签、正文和攻略的保留／放弃、恢复原值、保存失败再试；旧目录迁移迟到不会改写已开始编辑的正文。全屏预览优先返回；再次 Esc 才处理详情草稿。保存、回读使用隔离目录和 SQLite。
- **图库 → 暂存 → 发布。** [Windows 图库专项](../../integration_test/gallery_draft_windows_test.dart) 10 项：实走文件选择结果和回环 HTTP；比对取消、继续编辑、迟到下载、写库失败重试、实际拖排后的封面、成功后清理失败。普通托管图保存移除后，扫描日志确认处理 1/1、跳过 0，图未复活；仍被另一游戏以不同大小写／斜杠登记，或本游戏元数据仍引用的原文件保留。盘上仍有的被引用图片可能随以后重扫再列入图库。
- **设置 → 测试／保存 → 重开。** [Windows 设置专项](../../integration_test/settings_draft_windows_test.dart) 1 项跨流程：弃稿后原设置未改，保存后从 JSON 重读；系统发送真实关闭请求，选择继续后窗口和草稿仍在；回环服务实际收到请求，测试本身不写入代理偏好。原生关窗测试有独立保护，未执行系统进程终止。[设置说明](../guide/settings.md)已对照注册表六组 30 项，代表路径做了交互验证，并非 30 项逐项原生实测。
- **专项与回归。** `flutter test --no-pub --concurrency=1` 串行验证 12 个文件、120 项：含共享退出、设置写盘故障与并发、翻译校验、浅深色确认、控件对齐、WebDAV 列表和代理。另有 [命名与重新定位](../../integration_test/game_naming_windows_test.dart) 2 项、[图片刷新](../../integration_test/image_refresh_windows_test.dart) 4 项和[保存新来源后重刮](../../integration_test/detail_rescrape_after_save_windows_test.dart) 8 项 Windows 回归。不同轮次的重跑不重复计数。
- **静态与文档。** Dart 3.11.5 对本批 21 个文件的格式复检通过；定向 `dart analyze` 为 0 错误、2 条基线警告（详情图片多余非空断言、未传值的 `isLink` 参数）和 88 条提示。`npm run docs:build` 通过，计划、交接和两张任务卡的 89 个相对文件链接有效。
- **独立提交验收。** `93f9d8c` 的父提交为 `3d4cfa2`，共 32 个文件。草稿确认和图库地址输入使用玻璃表面；设置中两个待保存布尔项复用带主题字色、圆角和焦点反馈的表单复选框。候选树通过 30 项组件／服务和 Windows 详情 14、图库 10、设置 1 项；候选文档站构建通过。以上是提交复核，不与上段开发回归累加。仍未验断电、跨屏 DPI、读屏器或实际字体重启。

### 2026-11-26 第四轮：K11 消息与错误恢复

- **提示与输入焦点。** [共享队列](../../lib/ui/theme/glass_toast.dart)在同一浮层只显示一条：短状态取最新值，操作提示按顺序展示。鼠标停留或按钮有焦点时暂停；键盘可执行、关闭并回到触发控件。父路由退出会清理未执行的操作，弹窗关闭后产生的普通成功提示仍可见。玻璃表面、按钮、图标、字号和动效复用项目主题；显式错误色不会再默认为成功对勾。
- **恢复路径。** 列表保留所属页面的重试入口；单游戏存档刷新失败时保留旧列表，限制单项和批量写操作，重试成功才恢复。详情保存失败保稿；真实 SQLite 已提交、随后回读失败时切回浏览态并提示核对，不引导重复提交。目录搬移或还原可能部分写入时提示先核对。LLM 测试不回显远端正文；代理改动模式、地址或测试目标后，旧结果不当成新配置的结果。
- **专项验收。** `flutter test --no-pub --concurrency=1` 串行 12 个文件、**85 项通过**，含[提示队列](../../test/ui/widgets/glass_toast_test.dart)、[列表错误](../../test/ui/widgets/load_error_context_test.dart)、[存档及失败重试](../../test/ui/widgets/app_loading_test.dart)、翻译、代理、WebDAV、刮削确认及草稿相关回归。Windows 分文件运行 `flutter test --no-pub -d windows`，**22 项通过**：浅／深色、放大文字、键盘与真实弹窗操作 [4 项](../../integration_test/feedback_style_windows_test.dart)，详情／落盘／读回故障 [15 项](../../integration_test/detail_draft_windows_test.dart)，设置／真实主窗关闭／延迟回环代理 [1 项](../../integration_test/settings_draft_windows_test.dart)，[刮削确认浅深色回归](../../integration_test/scrape_review_windows_test.dart) 2 项。未把开发过程中的重跑计入总数。
- **独立提交验收。** `756f306` 的父提交为 `93f9d8c`，共 33 个文件。独立候选树另验 85 项组件／服务、Windows 反馈 4 项、设置 1 项及详情 15 项；候选文档站构建通过。保留了该分支既有的代理默认测试地址，未混入其他工作区的设置布局与文档。定向分析无错误、3 条既有警告。未验真人读屏、多屏 DPI、真实账号或整库灾难恢复。

### 2026-11-27 第五轮：K12 评论预览

- **交互。** 单个按钮同时支持悬停、键盘、查看全文和复制；该轮实现为停留 800 ms 显示、移出有 350 ms 宽限（后续 `a8f1c6e` 将开启延时调整为 400 ms）。指针可以移到卡片继续阅读，Esc 只关当前预览。按钮滚出实际可见区或详情被其他弹窗覆盖时不留下悬浮层。减弱动效保留停留判断，不迫使用户等待入场动画。
- **写入。** 详情评论窗使用项目玻璃表面与共享控件。只有数据库确认写入才更新详情；SQLite 写入失败时保留输入并允许重试。删除后移除评论入口。剪贴板失败不提示复制成功。
- **Windows 实测。** [详情专项](../../integration_test/review_preview_windows_test.dart)验证浅、深色 × 常用窗口 1400×900 与窄窗口 1200×700（窄窗 1.5 倍文字），以及截断的十行内容、真实 SQLite 失败后重试和删除、模拟剪贴板失败后复制；共 7 项。下图来自同一合成样例、同一窗口尺寸和区域，分别渲染修改前与修改后，而非设计稿。

| 修改前：窗口顶部 | 修改后：评论按钮旁 |
| --- | --- |
| ![修改前的评论预览](../validation/images/k12-review-before.png) | ![修改后的评论预览](../validation/images/k12-review-after.png) |

- **回归与静态检查。** 评论预览、共享提示、草稿退出、媒体与主题动效共 5 个文件、45 项组件检查通过；另有 15 项 Windows 详情草稿／媒体回归通过，连同上述 7 项评论专项共 22 项 Windows 检查。截图采集不计入通过数。5 个改动 Dart 文件通过 3.11.5 格式复检；定向分析无错误，详情页保留 2 条既有警告。文档站构建通过。
- **独立提交验收。** `da0b2d5` 的父提交为 `756f306`，12 个文件只包含本批增量。独立候选树重新通过 45 项组件、Windows 评论 7 项与详情草稿 15 项；5 个 Dart 文件的格式检查与文档站构建通过。未测试真人读屏、实际跨屏 DPI 或个人剪贴板内容。

### 第六轮：K13 图库与分类拖排 {#k13-reorder}

- **图库。** 拖起时保留上一次确认的草稿；有效放下才改父弹窗顺序。拖中按 Esc、在网格外松开、指针取消或回到原位均不提交。焦点跟随图片路径，Ctrl + 方向键可换位，回车或空格可设封面；移除另一张图后仍以原封面身份写库。内裁切按实际边宽计算：普通卡外／内半径 12／11，封面为 12／10。
- **分类。** 标签和系列复用同一网格；拖动、键盘或右键「前移／后移」都只在顺序改变时保存。搜索时只替换匹配项占用的槽位，其他分类连位置也不变。卡片和悬浮副本不共享焦点或标题转场。落点线直接绘在目标格，邻居沿用项目让位动效；减弱动效时仍显示落点。
- **设置抽查。** 侧栏、两类右键菜单共用的列表原本同时显示左侧项目手柄和右侧系统手柄；Windows 红绿对照复现并修正。命名规则在当时共享工作区已是单手柄，但独立分支缺少关闭系统手柄的选项，提交时单独补齐。[三个原生用例](../../integration_test/settings_reorder_handles_windows_test.dart)检查同一行只有左侧手柄，并实际点动右侧开关。
- **实机证据。** 同一 1200×800 逻辑窗口、同一批虚构素材和相同卡片位置。左栏为 K12 独立提交，右栏为 K13 工作区，均在按住鼠标、卡片让位后采集；不是保存后的静态列表。图库截图裁切为 610×590，分类为 1200×530。

| 修改前 | 修改后 |
| --- | --- |
| ![浅色图库拖动前的反馈](../validation/images/k13-gallery-before.png) | ![浅色图库跨行时的目标格与悬浮图片](../validation/images/k13-gallery-after.png) |
| ![深色分类原有的拖动代理](../validation/images/k13-categories-before.png) | ![深色分类跨行时的目标格与悬浮卡片](../validation/images/k13-categories-after.png) |

- **原生回读。** 图库与分类专项 7 项通过。图库在临时目录和 SQLite 中检查连续重排、放弃、按键移位、删除后的封面、从 40 张图中滚到最后一张后换位；分类用 SQLite 标签和临时设置文件，写盘后卸载页面、新开配置回读。另有图库草稿 10 项、[图片与返回定位链](../../integration_test/fluxdo_motion_flow_test.dart) 2 项通过；连同设置手柄 3 项，共 **22 项 Windows 检查通过**。截图采集与重复运行不计入功能测试数。
- **组件与静态检查。** `flutter test --no-pub --concurrency=1` 串行运行 7 个相关文件，49 项通过。覆盖目标格几何位置、原位／拖出／Esc／指针取消零提交、分类键盘与右键写入次数、焦点、草稿退出、原有动效与搜索／删除。13 个 Dart 文件通过 3.11.5 格式检查；定向分析无错误或警告。使用指南的 VitePress 构建通过，内部任务卡、计划及交接的相对文件链接另行检查。
- **接手边界。** 起始工作区树为 `9d36daa316ea1a32f9163d244629255ce044b33e`，下次提交按本批文件增量独立验收，保留其他会话既有改动。未验真人读屏、多指同时拖动、跨屏 DPI 或超大图库性能。[K14](../../kubai-tasks/017-tool-launch.md)可在保留同工具互斥的前提下补反馈；D3、D4、D5 仍待产品决定。

### 第七轮：工具启动

工具卡默认不常驻启动按钮，保持卡片简洁；双击卡面、键盘聚焦卡面按回车/空格与右键「启动该工具」共用同一入口。进程实际创建后在卡面显示「运行中」；无法启动或非零退出时显示真实退出码及原位「重试启动」「修改工具路径」入口。按工具标识跟踪，旧任务退出不会改写新状态。

| 修改前（曾带常驻启动按钮） | 修改后（移除常驻按钮，保留状态与失败重试） |
| --- | --- |
| ![原工具卡](../validation/images/k14-tools-before.png) | ![移除启动按钮后的工具卡](../validation/images/k14-tools-after.png) |

### 第八轮：攻略浮窗配图

工具启动（`d793ab3`）之后，配图加载失败只占用原图的位置。Windows 测试使用临时目录和回环图片服务：文件缺失、文件损坏后在原路径修复、503 后手动重试，以及切换游戏后旧响应迟到均已验证。正常图片仍按自身比例显示，并沿用原预览入口。深色窗口在同一尺寸和同一段正文下实测如下。

| 修改前 | 修改后 |
| --- | --- |
| ![原先直接略过配图](../validation/images/k15-guide-before.png) | ![缺失配图在原位置提示并提供重试](../validation/images/k15-guide-after.png) |

独立候选通过 13 项图片状态和攻略搜索组件回归、3 项 Windows 图片回归。另以 `flutter build windows --debug --no-pub -t test/native/guide_window_smoke.dart` 构建双引擎用例：将 `HGM_GUIDE_SMOKE_DIR` 指向系统临时目录中以 `hgm-guide-smoke-` 开头的新目录，运行生成的 EXE，检查该目录的 `result.json`。主窗创建子窗、切换两份攻略后仍为同一窗口，两个滚动比例分别约为 0.086、0.172；首次图、次图、再访首图共请求三次。置顶状态、预设透明度 0.9 和字号 19 均保留，关闭子窗后主窗仍响应。该用例禁用系统全局热键注册；未验证实体键盘的系统热键冲突、多屏 DPI 或读屏器。

## 验证指引

`8a1d6b3` 修正的是旧版进度窗结束时关闭的路由；该批 11 项定向测试针对旧实现。后续 D4 已选定常驻进度通知，当前行为以 K07 验收记录为准。

仓库根用 PowerShell；Flutter/Dart 依照项目要求使用可写 Flutter 缓存的环境，固定格式基线 Flutter 3.41.9 / Dart 3.11.5。**下列是未来按卡选取的命令，不是本次实施结果。一次只启动一个 Flutter/Dart 进程**，组件测试显式 `--concurrency=1`。原生用例一次一个文件；先读其数据目录、环境变量、样例服务及清理约束。

| 任务 | 可复用的相关基线（首轮正式回归链接见实施状态表） |
|---|---|
| K01/K02/K04 | `flutter test --concurrency=1 test/ui/widgets/library_motion_test.dart test/ui/widgets/motion_async_actions_test.dart test/services/backup_service_test.dart`；另补菜单接收到的 ID、删除 `false` 与通关页面扫描路径断言。 |
| K03 | `flutter test --concurrency=1 test/services/webdav_incremental_image_test.dart`；另补列举回环测试，确认服务器收到了真实 `PROPFIND`；下载基线 `flutter test -d windows integration_test/webdav_download_windows_test.dart` 单独运行。 |
| K05/K06/K09/K10 | `flutter test --concurrency=1 test/core/services/scrape_review_merge_test.dart test/ui/pages/scraper/scrape_review_naming_test.dart test/ui/pages/settings/metadata_translation_settings_test.dart test/ui/pages/games/batch_import_duplicate_path_test.dart`；按卡单跑 `integration_test/scrape_review_windows_test.dart` 或 `integration_test/game_naming_windows_test.dart`。 |
| K07/K08/K11–K15 | `flutter test --concurrency=1 test/services/app_update_service_test.dart test/ui/pages/games/guide_search_loading_test.dart test/ui/theme/theme_test.dart test/ui/widgets/app_dropdown_test.dart`；原生布局用 `flutter test -d windows integration_test/dropdown_control_exe_test.dart`。这些基线不替代 Toast、真实焦点、坏图、拖排、工具和进度关闭的新用例。 |
| 目录、还原与使用说明 | `flutter test --concurrency=1 test/services/folder_transfer_service_test.dart test/services/game_move_service_test.dart test/ui/widgets/folder_move_progress_dialog_test.dart`。单游戏与整库的保护/失败注入按 V03 单独验。使用指南更新后执行 `npm run docs:build`；网页交互用 `playwright-cli`。 |

组件测试使用替身与虚构数据；真实文件读写/系统窗口用 `integration_test` 和独立临时目录/数据库。网络验证在回环地址运行，实际收到的请求数也是断言；不要把 Widget 默认 HTTP 返回值当服务端证据。执行跨卷、权限失败、恢复或安装之前先核对目标是隔离目录/一次性环境，禁止对使用中的库、存档或当前安装做破坏性试验。不要为此任务运行整套测试。

### K06 · 跨页刮削验收（2026-11-27） {#k06-crosspage}

隔离候选上，扫描、审核和动效组件回归 **22 项**通过。[Windows 跨页测试](../../integration_test/scraper_background_windows_test.dart)分别验证人工确认、自动保存和主动停止：前三个回环请求等待切页后才释放，继续时服务器收到第四个不同请求，停止时只收到三个；数据库与元数据均按实际保存模式回读。另有 1 项 Windows 失败定位与日志跟随回归，共 **4 项原生测试**。覆盖普通应用内导航；未验证第三方站点的真人验证、跨进程恢复或系统通知。

[游戏库收到通知](../validation/images/k06-library-notice.png) · [点击后返回同一批次与日志](../validation/images/k06-scraper-queue.png)。截图来自同一 Windows 窗口、同一批虚构游戏。

### K07 · 更新进度与安装交接验收（2026-11-27）

隔离候选通过 **18 项专项测试**：11 项更新服务、2 项进度通知、5 项草稿退出保护。损坏包即使已下载 100%，或缓存带旧解压标记，也不会交接安装。有效合成包通过解压及校验后，先显示完成提示，再启动安装；失败通知可重试。安装脚本等待原进程正常退出，用户保留草稿时不强制关闭。

[Windows 窗口测试](../../integration_test/app_update_toast_windows_test.dart)实走下载中切页、进度与完成提示、一次安装交接，以及主窗仍存在时拦截再次启动。验证使用安装替身，没有替换当前程序或实跑安装重启。[旧进度窗](../validation/images/k07-update-before.png) · [跨页下载通知](../validation/images/k07-update-download.png) · [校验通过](../validation/images/k07-update-ready.png)。

**通知排版复核。** [刮削完成](../validation/images/k06-library-notice.png)的消息、操作和关闭按钮同排垂直居中。[更新通知](../validation/images/k07-update-download.png)单独显示在标题栏下方中央；与普通提示同时出现时，两者沿窗口中线排列，进度卡按上方提示的实际高度避让。

### V03 · 两类还原（2026-11-27） {#v03-restore}

- **单游戏。** [服务专项](../../test/services/backup_service_test.dart)在修改前复现了无 ZIP 结束记录却返回成功。修复后，损坏文件不生成保护备份、不改现有存档；保护备份创建失败时也不覆盖。模拟第二项写盘失败时，第一项确已替换，再从保护包恢复到另一临时目录，能读回两份原文件。合法空 ZIP 和无路径元数据的旧包继续可读。
- **整库。** [回滚专项](../../test/services/database_backup_service_test.dart)用临时 SQLite 文件和设置验证：缺少核心表或来自更高版本时，在关闭原库前拒绝；替换后的处理失败时，重新打开原库可读取原记录、图片引用和设置；故意使回滚无法继续时，错误给出的恢复目录中可读 `previous.db` 和 `settings.json`。整库服务原有行为无需修改。
- **验收边界。** 隔离候选上 7 项单游戏、4 项整库、5 项图片/引用测试通过。未模拟断电或磁盘耗尽；没有把原图片仍在当作导入回调已清理所有新建图片的证据。
- **界面与实机。** 本地与云端共用玻璃确认框，展示备份与目标路径。[Windows 用例](../../integration_test/save_restore_windows_test.dart)用回环 WebDAV 操作临时存档：取消发出 0 次下载请求；确认后下载 1 次，模拟第二项写盘失败，返回本地列表可看到下载包和保护包。修改前同一断言失败。云端确认框：[修改前](../validation/images/v03-cloud-restore-before.png) · [修改后](../validation/images/v03-cloud-restore-after.png)。
- **界面回归。** 16 项组件和 1 项 Windows 测试通过。暗色、1200×700、两倍文字缩放时，长路径正文可滚动，两枚操作按钮保持可点击。

### V02 · 普通游戏目录搬运（2026-11-27） {#v02-move}

- **文件与数据库。** [跨卷专项](../../test/services/game_move_cross_volume_test.dart)以 C 盘系统临时目录为源、E 盘工作区的临时父目录为目标，使用不同的 NTFS 卷，未强制选择复制分支。成功后逐文件回读并核对元数据、图库、启动器、存档、标签、收藏、评分与游玩记录；复制中取消和 SQLite 提交失败后，源文件、库记录均不变，目标已清理。复跑时将 `HGM_SECOND_VOLUME_TEMP` 指向 E 盘已存在的临时父目录；未指定时这三项跳过。
- **异常位置。** 删除目标副本失败并不表示原文件已经搬走；同卷改名无法回滚时则必须显示原文件现在所在的目标位置。先在旧版复现了错误状态和弹窗漏掉路径，再验证修复。文件传输与记录更新 30 项、实际跨卷 3 项、进度弹窗 6 项、Windows 界面 1 项通过。未将本批计作自定义通关目录、仅备份、SMB 断线或系统断电验收。
- **实机对照。** 同一暗色窗口和同一组合成输入，分别捕获复制中与回滚失败两种状态：[复制前](../validation/images/v02-move-progress-before.png) / [复制后](../validation/images/v02-move-progress-after.png)，[结果前](../validation/images/v02-move-result-before.png) / [结果后](../validation/images/v02-move-result-after.png)。长文件名可换行，详情可滚动，底部操作不随正文滚动。
- **回滚失败快捷入口。** 只有服务能确认原文件实际位置时，才在「关闭」左侧显示「打开所在文件夹」。点击后保留弹窗；目录不存在或系统无法打开时，提示核对路径。[增加入口前](../validation/images/v02-move-result-after.png) / [增加入口后](../validation/images/v02-move-open-folder.png)。
- **快捷入口验收。** 20 项服务与组件测试、4 项 Windows 界面测试通过。使用含空格和 `#` 的临时目录核对传给系统的目录 URI 与外部打开模式；系统启动器由替身接收，未实际启动资源管理器。
- **通关与仅备份路径。** 实测发现普通库内 `Backup` 文件夹会把游戏误判成仅备份，取消通关确认会提示并删除本体与记录；配置通关目录的上级路径也含 `Backup` 时，游戏无法反查原整理目录。修复后按配置的 `通关目录/Backup` 精确识别，仅备份备份仍显示原状态，普通本体取消通关不会删除目录或记录，配置通关目录内游戏按所属库移回整理目录并保留文件与数据库状态。
- **验证与截图。** 8 项临时配置测试覆盖多库、缺配、前缀边界、共享目标、嵌套路径、源根冲突及跨字段目标歧义；Windows 集成测试以临时 SQLite 和临时目录验证错误分流、取消通关恢复及存档手动扫描。修改前同一窗口将普通 `Backup` 游戏也标为「仅备份」，修改后只有配置通关目录的备份保留该状态：[修改前](../validation/images/v02-backup-path-before.png) · [修改后](../validation/images/v02-backup-path-after.png)。

### V02 · 标记通关与备份冲突

- **复现与修复。** 两条虚构记录生成同名备份。旧版即使发现搬运目标已占用，也已覆盖原备份的元数据与来源；移除目标冲突后还会提示成功。现在写入前检查目标和备份归属，遇到冲突不会合并目录。Windows 同尺度截图：[旧版成功提示](../validation/images/v02-cleared-backup-owner-before.png) · [修复后说明冲突](../validation/images/v02-cleared-backup-owner-after.png)。
- **验收。** 43 项仓库、搬运与传输回归通过；[备份生命周期](../../integration_test/cleared_backup_lifecycle_windows_test.dart)和[归档保护](../../integration_test/cleared_archive_guard_windows_test.dart)共 4 项 Windows 用例通过。覆盖原备份字节不变、复制失败后清理、重试只包含新图片、占锁拒绝与释放后重试、拒绝在源目录内归档。数据库提交前注入失败时，旧路径、通关状态和备份引用一起保留。未模拟断电、远端文件系统或失败清理时遭遇第二次故障。

### V02 · 通关记录重新定位 {#v02-relocate}

- **旧版复现。** 把虚构游戏本体移到库外，原位只剩独立元数据备份。打开通关页后，旧版已经将 SQLite 中的本体路径改成备份路径，右键菜单因此显示「移动文件夹」。现在旧式和自定义通关目录扫描备份时只匹配展示记录，明确关联的备份优先；不借此改写原路径或合并记录。[修改前：移动文件夹](../validation/images/v02-cleared-relocate-before.png) / [修改后：重新定位](../validation/images/v02-cleared-relocate-after.png)，同一 1100×760 暗色窗口、同一记录与右键位置。
- **重新关联。** [服务专项](../../test/services/game_relocation_service_test.dart)验证拒绝自己和其他游戏已登记的备份，拒绝不匹配的旧路径与 ID，也允许普通 `Backup` 命名目录下的独立本体。44 项服务、命名和路径回归通过。[Windows 重新定位](../../integration_test/cleared_relocate_windows_test.dart)与[通关扫描](../../integration_test/cleared_scan_windows_test.dart)共 2 项通过。重新关联后逐项核对 SQLite 原 ID、游玩数据、配图身份、启动器、存档路径与独立备份文件。不根据备份名称猜测或批量修复旧版已写错的本体路径。

- **旧配置回归。** 一条未登记 `cleared_backup_path` 的虚构记录，从旧式 `sorted_path/Cleared/Backup` 读取备份。误选备份时曾提示成功，修复后保留「仅备份」并提示选择本体：[原提示](../validation/images/v02-legacy-relocate-before.png) / [修复后的提示](../validation/images/v02-legacy-relocate-after.png)。同一 Windows 用例随后选中真正本体，核对原记录与文件。自定义通关根、多库整理根和旧式单根的三项服务用例在修复前失败，修复后同批 36 项专项与回归、2 项 Windows 用例通过。卷挂载别名、目录联接和网络共享未实测。

### V05 · 封面状态徽标

相同的 1100×760 暗色 Windows 窗口、相同的三条虚构记录：列表中「仅备份」和「通关」按文字宽度并排；六列海报空间不足时整枚徽标换行，右上角仍留给收藏。颜色、图标、间距和圆角沿用项目主题。

| 视图 | 修改前 | 修改后 |
| --- | --- | --- |
| 列表 | ![末字被通关徽标覆盖](../validation/images/v02-cleared-badges-list-before.png) | ![两枚徽标之间保留间距](../validation/images/v02-cleared-badges-list.png) |
| 六列海报 | ![通关徽标被裁切并与收藏重叠](../validation/images/v02-cleared-badges-poster-before.png) | ![徽标换行并避开收藏按钮](../validation/images/v02-cleared-badges-poster.png) |

[Windows 专项](../../integration_test/cleared_backup_path_windows_test.dart)检查徽标的可见表面：旧版未通过海报边界断言，修改后列表两枚徽标不重叠，海报两枚徽标均位于封面内且避开收藏按钮。本次截图未覆盖多屏 DPI 或系统高对比度模式。

### 五入口与最小窗口验收（2026-11-27）

- **当日覆盖。** 1200×700 原生专项实走回环 HTTP 与临时 SQLite：详情快速刮削（确认开点「稍后继续」后原资料不变；确认关自动保存并保留收藏、评分与游玩时长）、详情重新刮削（确认关自动更新）、刮削中心（扫描并自动保存）、单个添加（DLsite 确认开保存到库）、批量添加（按 Esc 未抛异常）。当日未通过批量入口实际导入，也未验证明确放弃。
- **横排控件与下拉对齐。** `test/ui/widgets/app_dropdown_test.dart` 与 `test/ui/widgets/control_alignment_test.dart` 共 41 项通过；[下拉与控件对齐](../../integration_test/dropdown_control_exe_test.dart)（1 项）及[刮削与存档布局](../../integration_test/control_layout_test.dart)（1 项）Windows 原生验证通过；`test/ui/theme/design_token_usage_test.dart`、`theme_test.dart`、`app_motion_test.dart` 等主题令牌校验通过；`npm run docs:build` 构建通过。

### 五入口与备份回滚补验（2026-11-28） {#acceptance-1128}

| 入口 | 确认开 | 确认关 |
| --- | --- | --- |
| 详情快速刮削 | 点「稍后继续」后在刮削中心找回同一候选，明确放弃；保存不可用，原 SQLite 资料与元数据字节不变，没有新增来源文件 | 自动更新标题，原收藏、评分、游玩时长保留 |
| 详情重新刮削 | [保存新来源后立即重刮专项](../../integration_test/detail_rescrape_after_save_windows_test.dart)：经确认保存一次，保留手动名 | 从刷新按钮实走本机回环，自动更新详情 |
| 刮削中心 | [后台专项](../../integration_test/scraper_background_windows_test.dart)：切页继续，返回原队列和待确认候选 | 从扫描按钮开始，实际发起请求，SQLite 回读抓取结果 |
| 单个添加 | Steam、DLsite 分别选择结果；出现确认窗时数据库与元数据尚未发布，点保存后回读 | 两个来源分别走真实导入按钮，自动保存，回读记录和来源 |
| 批量添加 | Steam、DLsite 混合，同批保留一项、放弃一项、跳过已入库目录；仅保留项写入 | 同批成功项自动入库；重复目录原元数据不变。写入故障验证与命令见下文 |

[五入口 Windows 用例](../../integration_test/five_scrape_entries_windows_test.dart)用临时目录、SQLite 和回环 HTTP 验证；Steam/DLsite 的候选资料来自测试替身，导入、图片下载、确认及本地保存走生产代码。成功导入逐项比对 SQLite、`metadata.json` 的 `scraped_at` 与来源，以及 `source_url.txt`；不代表外站在线验收。

**V02 备份改名：通过。** 在有、无独立备份记录两种情况下，SQLite 触发器拒绝写入本体备份路径，修复前两例均丢失旧目录。修复后旧目录、原始元数据字节、数据库引用保持一致；移除故障重试成功。`flutter test --no-pub --concurrency=1 test/core/services/game_naming_test.dart test/services/game_move_service_test.dart` 共 35 项通过。未模拟断电或卷脱机。

**五入口：通过本轮补验。** `flutter test --no-pub -d windows integration_test/five_scrape_entries_windows_test.dart` 通过 1 个跨入口用例：关闭确认时给混合批次的一项注入 SQLite 写入错误，结果为保存 2、跳过 1、保存失败 1、待确认 0；失败项没有记录、元数据或来源文件，重复项元数据保持原样。另验证从游戏页打开批量添加后按 Esc 确实关窗。`flutter test --no-pub --concurrency=1 test/ui/pages/games/batch_import_duplicate_path_test.dart test/ui/pages/scraper/scrape_review_naming_test.dart` 通过 11 项。上表中详情重刮与刮削中心的确认开路径引用各自既有 Windows 专项，不计入本轮 1 项。

### 2026-11-28 收尾整合与版本同步 {#merge-1128}

- `a8f1c6e` 统一玻璃弹窗与设计令牌，补充草稿「保存并关闭」、工具卡无常驻按钮与 `400 ms` 评论预览开启延时。
- `7f23493` 修复通关备份改名回滚与批量导入失败计数；`cbc5a55` 修复扫描与通关恢复流并完成审阅；`6f5eeb6` 将整套改造正式合入 `master`。
- 合入后 `f24e641` 修复了名称输入框与恢复按钮的同排可见边框对齐，`72e4ce1` 移除了详情页重复的「移动文件夹」按钮，统一为列表右键「移动文件夹 / 重新定位」和详情编辑「同步重命名文件夹」。
- 上述改动连同 `v1.5.8` 之后的刮削确认、自定义命名、重新定位与 DLsite 缺图/旧配图处理一并归入 `v1.5.9` 更新日志（`pubspec.yaml` 保持 `1.5.9+40`）；V04 物理多屏 DPI / 读屏器、V06 真实安装重启 / 真机 Safari 仍保留为待设备人工抽查边界。

## 资料索引

实施计划、本交接和 15 张任务卡共同追踪 K01–K15、D1–D5、V01–V06 及三轮发现；原 `docs/design/` 视觉重构提案已于 2026-11-28 确认废弃并从仓库移除。讨论中的方案只有在选定并验证后才更新为当前行为。
