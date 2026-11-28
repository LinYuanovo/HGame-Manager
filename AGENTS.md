# Git 提交规则

## 默认行为
- 所有 `git commit` 操作仅限本地提交
- **禁止**自动执行 `git push` 推送到远程仓库
- **禁止**自行变更版本号
- 只有当用户明确说"提交到 GitHub"或"推送到远程"时，才执行 `git push`

## 示例
- ✅ `git add -A && git commit -m "xxx"` — 允许
- ❌ `git push origin master` — 禁止（除非用户明确要求）
- ❌ `git push` — 禁止（除非用户明确要求）
- ❌ `自行变更版本号` — 禁止（除非用户明确要求）

# 项目了解规则

## 新任务启动
- 开始新任务前，先读取 `ARCHITECTURE.md` 了解项目结构和技术栈
- 快速掌握项目整体架构后再进行具体开发

# GitHub CLI

- 本机已安装 `gh`（GitHub CLI）
- 查询 CI 状态、失败日志、管理 Release 时优先使用 `gh run list` / `gh run view --log-failed` / `gh release`，不要裸调匿名 GitHub API（有速率限制）
- `gh` 命令涉及网络访问，需在沙箱外（提权）运行

# 交流规则

## 讨论
- 回答或编写文档和注释时，必须使用中文

# 暗黑模式开发规范

- 新增或改动 UI 时，先复用项目的玻璃表面、按钮、表单与反馈组件。可保留 Flutter Material 的键盘、焦点和无障碍交互，但可见外观须使用项目主题；颜色、字体、间距、圆角、尺寸与动效取共享 token，别在页面另写一套数值。

## 禁止硬编码颜色

在 UI 代码中，**禁止**直接使用以下硬编码方式：

```dart
// ❌ 错误示例
Color(0xFFFFFFFF)
Colors.white
Color(0xFF374244)
Colors.grey
```

## 正确做法

使用 `AppTheme` 提供的动态获取方法：

```dart
// ✅ 正确示例
AppTheme.getSurfaceColor(context)      // 表面色（白/深灰）
AppTheme.getTextPrimary(context)       // 主文字色
AppTheme.getTextSecondary(context)     // 次要文字色
AppTheme.getBorderColor(context)       // 边框色
AppTheme.getBackgroundColor(context)   // 背景色
AppTheme.getCardColor(context)         // 卡片色
AppTheme.getPrimaryColor(context)      // 主题色
AppTheme.getFavoriteColor(context)     // 收藏红
AppTheme.getStarColor(context)         // 星级金
```

## 特殊颜色

对于语义颜色（成功、警告、错误），直接使用 AppTheme 常量：

```dart
AppTheme.successColor   // 绿色
AppTheme.warningColor   // 黄色
AppTheme.errorColor     // 红色
AppTheme.warningOrange  // 橙色
```

## 透明色

`Colors.transparent` 不需要主题适配，可以直接使用。

## 白色前景色

按钮、图标等白色前景色（如 `Colors.white`）通常保持不变，因为：
- 浅色模式：白色按钮上的白色文字
- 深色模式：深色按钮上的白色文字

但如果背景色是动态的，需要确保对比度足够。

## Flutter 测试执行规则

- Flutter 测试必须串行执行，禁止并行启动多个 `flutter test`、`flutter analyze` 或 Dart 测试进程，避免工具链互相等待导致卡住超时。
- 多组测试需要按顺序逐条执行；上一条命令结束后再执行下一条。
- 所有 `flutter` / `dart` 命令必须在沙箱外（提权）运行：Flutter 工具启动时需读写 `C:\flutter\bin\cache\lockfile`，沙箱内无写权限，`flutter.bat` 会静默无限重试导致命令永久挂起且无任何输出。若命令超过 1 分钟无输出，不要等待，直接提权重跑。

## Dart 格式化规则

- 格式化基线固定为 Flutter 3.41.9（Dart 3.11.5）。新增或修改 Dart 文件时，只对本次涉及的文件运行 `dart format <文件...>`，不要全仓库格式化。
- Dart 文件统一使用 LF 行尾，由 `.gitattributes` 声明；不要手动转换源码行尾。
- 全量格式检查由 CI 执行：`dart format --output=none --set-exit-if-changed lib test integration_test`。
- 纯格式化改动提交前运行 `git diff -w` 检查；格式器跨行重排时，确认变更仅为空白与换行。

### 长任务输出与超时

- 禁止把长命令的输出接到 `Select-Object -Last N`、`Sort-Object` 等会聚合流的管道：它们会缓冲全部输出直到进程退出，看起来像卡死。要么直接输出到日志文件（`*> file.log`），要么用 `Tee-Object` 后自行截取文件末尾。
- 长时间运行的命令用后台方式启动（`Start-Process ... -NoNewWindow`）并轮询日志文件；每 30-60 秒检查一次进度，不要用一个超大 timeout 干等。

### 两类"假死"的真实原因

1. `flutter test integration_test/... -d windows` 在用例失败后不会自动关闭应用窗口，测试进程会一直等待，表现为永久挂起，且不产生新输出。此时任务已经结束，应读取日志确认结果，然后结束残留的 `hgame_manager.exe` / `flutter` 进程，不要重复等待。
2. `flutter test`（widget test）运行在 flutter_tester 的 `FakeAsync` 时区里，真实文件 IO 的 Future 永远不会完成，`pumpAndSettle` 会一直等到 10 分钟超时。widget 测试里只做假数据；需要真实 IO 时用 `integration_test`（真实 exe 进程，真实异步）。

# 刮削入口一致性规范

## 五种刮削方式
- **快速刮削**：`game_detail_page.dart` `_quickScrape`（详情页顶部输入 URL/ID 回车）
- **重新刮削**：`game_detail_page.dart` `_rescrapeGame`（详情页刷新按钮，用已有来源重抓）
- **刮削中心**：`scraper_page.dart` `_scrapeSingleGame`（刮削页批量刮削）
- **单个添加**：`games_page.dart` `_CloudImportDialog`（Steam/DLsite 搜索导入）
- **批量添加**：`games_page.dart` `_BatchImportDialog`（Steam/DLsite 搜索导入）

## 五种入口共享处理管线
- 获取 html/GameInfo 由各入口自行负责（维咔 API 优先 → `httpGetWithRetry` → Cloudflare 挑战回退内置浏览器 → XpathParser 客户端渲染二次渲染）
- 论坛自定义域名对旧 source_url 的自动重写由 `ForumDomainUtils.resolveWithCustomDomain`（`lib/core/utils/forum_domain_utils.dart`）承担，访问来源/刮削前均需调用
- 拿到 GameInfo 后先产生 `ScrapeReviewItem`；按任务开始时的 `scrape_review_enabled` 设置，经 `ScrapeReviewService` 确认或自动保存，最终调用 `ScrapeApplyService.applyScrapeResult(...)` 完成：字段合并（含标题去版本）→ 写 metadata.json（含 `scraped_at` 已刮削标识）与 source_url.txt → `syncTags` → `downloadAndApplyImages`（下载/重写/修复/清理）→ 翻译 → `organizeFolder`（按 `ScrapeModeConfigs` 重命名/移动）
- 手动名称与自动名称分别存入 `custom_title` 和 `scraped_title`；最终显示名优先采用手动名称。恢复自动命名、翻译和重新扫描必须保留这一优先级，不能互相覆盖。
- 「已刮削」标识（metadata.json 的 `scraped_at`）只能由共享层写入（`ScrapeApplyService.markScraped`）；刮削中心扫描默认跳过带标识的游戏，勾选「包含已刮削的游戏」可重刮
- **禁止**在入口内私写字段合并、标签循环、图片下载重写、目录移动代码；单个/批量添加的整理也必须走 `organizeFolder`
- 新增刮削处理时：先扩展 `ScrapeApplyService`（或 `lib/scraper/`），再在同一次改动中让所有适用入口经由共享层生效
- 提交前对照本清单自检五种入口行为一致性

## 游戏改名与路径操作

- 详情编辑同时修改资料与标签时使用 `GameTagEditService`；需要同步重命名文件夹时传入目标路径，不在页面中直接搬运目录或逐表更新路径。
- 「移动文件夹」「重新定位」分别走 `GameMoveService.moveGameFolderCrossDrive` 和 `GameMoveService.relocateGame`；后者只关联已存在的目录，不复制或移动文件。
- 普通游戏的目录失效记录必须保留；重新定位要检查目标存在及记录冲突，并同步元数据、图片、启动器与目录内存档路径。
- 路径变更统一保留收藏、评分、评论、游玩次数和时长；事务或文件替换失败按现有服务回滚，不能只更新部分引用。

## 开发规则
- 新增或修改任何刮削处理（字段映射、标签、图片、兜底、重试等）时，先落到共享层（`ScrapeApplyService` 或 `lib/scraper/`），再在同一次改动中对齐所有适用入口；**禁止**只改单个入口造成"有的地方有、有的地方没有"
- 单个/批量添加目前仅 Steam/DLsite 通道；若未来支持站点 URL 刮削，必须复用上述共享管线
- 提交前对照本清单自检五种入口行为一致性

# 横排控件与下拉菜单

- 下拉选择复用 `AppDropdown`；选项只提供内容和业务值，选中、悬停、焦点的圆角反馈由共享组件绘制。
- 表单同一操作行优先复用 `AppControlRow` 与 `AppControlMetrics.height` 对齐可见高度；宽度按内容，独立控件沿用自身主题尺寸。普通、紧凑和刮削操作区可采用不同语义尺寸，必要的调整落到主题 token。
- 游戏列表工具栏逐行垂直居中，纯图标按钮的可见表面和点击范围保持方形，文字控件保留各自的内容尺寸。
- 等高验收测量按钮 `Material` 和输入框 `InputDecorator.containerOf` 的可见边界；单测外层 `SizedBox` 的高度不足以确认视觉一致。
- 修改共享尺寸时检查文字缩放、窄窗口、浅深色以及禁用/忙碌状态；只运行相关专项和回归测试。

# 文档维护规则

- 当前行为以实际代码为准：功能与使用说明更新到 `README.md`、`docs/guide/` 和 `docs/faq.md`；架构、配置键、数据库及调用链同步更新 `ARCHITECTURE.md`；开发约束同步更新本文件。
- 文档站新增指南时，在 `docs/.vitepress/config.mts` 添加侧边栏入口。新页面须有实际内容，不留空导航项。
- `CHANGELOG.md` 只记录已经明确归入对应版本的内容，未提交、未发布的功能不能写成已发布。历史条目保留原意，不因后续重构而改写。
- 任务计划、交接、审阅与验收材料存放在本地 `docs/work/`；`docs/reviews/`、`docs/superpowers/`、`docs/validation/`、`docs/design/`、`kubai-tasks/` 也受忽略。当前行为维护在正式指南、架构和开发文档，不另提交过程任务卡。
- 手动排障工具放在 `tools/manual/`，生成内容写入 `build/manual-output/`；自动回归样本放在 `test/fixtures/` 并最小化、匿名化。截图与运行数据库写入 `build/test-artifacts/` 或隔离临时目录。
- 提交前运行 `pwsh -NoProfile -File tools/check_repository_hygiene.ps1`，检查追踪内容和新增候选；凭据只能从本地配置或环境读取，检查结果不得输出凭据原值。
- 部分教程截图来自旧版本；界面变更先更新正文，并在仍以旧图为主时保留提示。纯文档改动运行 `npm run docs:build` 验证，不必运行 Flutter 测试。
