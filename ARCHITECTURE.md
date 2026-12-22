# HGame-Manager 架构文档

## 项目概述

**黄油仓库** - 基于 Flutter 开发的 Windows 本地 HGame 管理器

- **源码版本**: 以 `pubspec.yaml` 的 `version` 字段为唯一来源；应用包和文档站读取该值，README 徽章显示最新 GitHub Release，未发布时可能不同
- **平台**: Windows 10/11 (64位)
- **Flutter SDK**: >= 3.41.9
- **Dart SDK**: >= 3.11.5

## 技术栈

| 技术 | 用途 |
|------|------|
| Flutter | 跨平台 UI 框架 |
| Riverpod | 手写 Provider / StateNotifier 状态管理（当前未使用代码生成） |
| SQLite (sqflite_common_ffi) | 本地数据存储 |
| window_manager | 窗口管理 |
| desktop_multi_window | 攻略浮窗（独立系统子窗口） |
| hotkey_manager | 攻略浮窗全局快捷键 |
| html | HTML 解析 |
| http | HTTP 客户端（代理支持） |

## 目录结构

```
lib/
├── main.dart                    # 应用入口
├── core/                        # 核心业务层
│   ├── database/                # 数据库层
│   │   └── database_helper.dart # SQLite 数据库初始化和管理
│   ├── models/                  # 数据模型
│   │   └── models.dart          # Game, Tag, GameImage 等模型定义
│   ├── providers/               # Riverpod 状态管理
│   │   ├── providers.dart       # 数据与业务 Provider
│   │   ├── scrape_review_provider.dart # 刮削确认开关与候选队列状态
│   │   └── theme_provider.dart  # 主题状态
│   ├── repositories/            # 数据访问层
│   │   ├── game_repository.dart # 游戏数据 CRUD 操作
│   │   ├── play_time_repository.dart # 游玩时长数据操作
│   │   ├── tag_repository.dart  # 标签数据 CRUD 操作
│   │   └── tool_repository.dart # 工具数据 CRUD 操作
│   ├── services/                # 业务服务层
│   │   ├── app_logger.dart      # 日志服务
│   │   ├── app_update_service.dart # 应用更新检查、下载与安装
│   │   ├── game_count_service.dart # 游戏计数服务
│   │   ├── game_scanner_service.dart # 游戏扫描服务
│   │   ├── game_move_service.dart # 目录搬运、重新定位与数据库路径同步
│   │   ├── game_batch_delete_service.dart # 游戏批量删记录与删目录
│   │   ├── folder_rename_service.dart # 游戏与通关备份重命名
│   │   ├── folder_transfer_service.dart # 同卷/跨卷目录搬运与校验回滚
│   │   ├── cleared_metadata_backup_service.dart # 通关元数据备份
│   │   ├── scrape_apply_service.dart # 共享刮削处理
│   │   ├── scrape_review_service.dart # 候选确认、自动保存与集中移动
│   │   ├── game_tag_edit_service.dart # 资料、标签和同步改名
│   │   ├── metadata_translation_service.dart # 元信息翻译与原文快照
│   │   ├── gallery_draft_service.dart # 图库新增图片暂存与提交
│   │   ├── database_backup_service.dart # 数据库快照与还原
│   │   ├── database_backup_workflow_service.dart # 整库备份归档与恢复编排
│   │   ├── backup_service.dart  # 游戏存档备份与还原
│   │   ├── save_path_service.dart # 存档路径扫描服务
│   │   ├── app_data_migration_service.dart # 应用数据迁移
│   │   ├── webdav_service.dart  # WebDAV 同步服务
│   │   ├── tool_launch_service.dart # 工具进程启动与退出跟踪
│   │   ├── guide_window_service.dart # 攻略浮窗主窗口侧管理
│   │   ├── dlsite_service.dart  # DLsite 搜索服务
│   │   ├── steam_service.dart   # Steam API 服务
│   │   ├── fan2d_service.dart   # 2DFan 搜索和下载服务
│   │   ├── pilipili_service.dart # bilibili 攻略搜索服务
│   │   ├── version_check_service.dart # 游戏版本检查服务
│   │   └── vikacg_service.dart  # 维咔 API 服务
│   └── utils/                   # 工具类
│       ├── app_paths.dart       # 应用路径管理
│       ├── app_settings.dart    # 配置文件管理
│       ├── app_version.dart     # 统一应用版本读取
│       ├── changelog_parser.dart # 更新日志解析
│       ├── cleared_game_path_utils.dart # 通关与备份目录识别
│       ├── forum_domain_utils.dart # 论坛自定义域名重写
│       ├── game_data_paths.dart # 游戏附属数据目录解析
│       ├── guide_window_state.dart # 攻略浮窗状态存储（独立 JSON 文件）
│       ├── path_reference_rewriter.dart # 路径变更引用重写
│       ├── performance_monitor.dart # 性能监控
│       ├── proxy_client.dart    # HTTP 代理客户端
│       └── scraped_image_file_cleaner.dart # 刮削旧编号配图清理
├── ui/                          # UI 层
│   ├── controllers/             # UI 控制器
│   │   ├── sidebar_controller.dart # 侧边栏控制器
│   │   └── window_controller.dart # 窗口控制器
│   ├── windows/                 # 独立子窗口
│   │   ├── guide_inline_image.dart # 攻略浮窗内联配图与重试
│   │   └── guide_window.dart    # 攻略浮窗子窗口（desktop_multi_window 新引擎入口）
│   ├── pages/                   # 页面模块
│   │   ├── home_page.dart       # 主页面
│   │   ├── app_router.dart      # 路由管理
│   │   ├── games/               # 游戏页面
│   │   ├── categories/          # 分类页面
│   │   ├── favorites/           # 收藏页面
│   │   ├── played/              # 已玩/通关游戏页面
│   │   ├── tools/               # 工具页面
│   │   ├── scraper/             # 刮削页面
│   │   └── settings/            # 设置页面
│   ├── theme/                   # 主题配置
│   │   ├── app_motion.dart      # 动效时长与曲线令牌
│   │   ├── app_theme.dart       # 玻璃拟态主题和组件
│   │   └── glass_toast.dart     # 应用内提示队列
│   └── widgets/                 # 共享组件
│       ├── app_control_row.dart # 表单横排控件等高对齐
│       ├── app_dropdown.dart    # 统一宽自适应下拉菜单
│       ├── app_reorder_grid.dart # 图库与分类拖排/键盘移位网格
│       ├── app_update_progress_toast.dart # 常驻应用更新进度通知
│       ├── draft_exit_guard.dart # 草稿退出确认守卫
│       ├── game_batch_delete_dialog.dart # 批量删除确认与逐项结果
│       ├── game_list_widget.dart # 游戏列表组件
│       ├── game_path_dialog.dart # 游戏移动与重新定位输入
│       ├── game_title_editor.dart # 游戏名称输入与恢复抓取名控件
│       ├── review_preview_button.dart # 评论按钮与悬停/键盘预览浮层
│       ├── scraped_image_cleanup_dialog.dart # 重刮旧配图保留/删除确认弹窗
│       ├── sidebar_widget.dart  # 侧边栏组件
│       └── title_bar_widget.dart # 标题栏组件
└── scraper/                     # 网页抓取器
    ├── dlsite_parser.dart       # DLsite 专用解析器
    ├── html_parser.dart         # HTML 解析器
    ├── parse_utils.dart         # 解析工具函数
    ├── rich_text_extractor.dart # 富文本与内联图片提取
    ├── scraper_init.dart        # 抓取器初始化
    ├── site_parsers.dart        # 站点解析器注册
    ├── xpath_evaluator.dart     # XPath 评估器
    └── steam_html_converter.dart # Steam HTML转纯文本
```

## 架构模式

### 分层架构

```
┌─────────────────────────────────────┐
│           UI Layer (ui/)            │
│  Pages → Widgets → Controllers      │
├─────────────────────────────────────┤
│     State Management (providers/)   │
│         Riverpod Providers          │
├─────────────────────────────────────┤
│    Business Logic (services/)       │
│  Scanner, Logger, WebDAV, Count     │
├─────────────────────────────────────┤
│    Data Access (repositories/)      │
│    GameRepository, TagRepository    │
├─────────────────────────────────────┤
│      Data Layer (database/)         │
│      SQLite DatabaseHelper          │
├─────────────────────────────────────┤
│       Models (models/)              │
│      Game, Tag, GameImage           │
└─────────────────────────────────────┘
```

### 数据流

```
UI (Pages/Widgets)
    ↓ ↑
Riverpod Providers (providers.dart)
    ↓ ↑
Services (services/)
    ↓ ↑
Repositories (repositories/)
    ↓ ↑
Database (database/)
    ↓ ↑
Models (models/)
```

## 核心模型

完整字段与序列化以 `lib/core/models/models.dart`、`backup_entry.dart` 和 `tool.dart` 为准。

### Game 模型
```dart
class Game {
  final int? id;
  final String path;           // 游戏路径
  final String? title;         // 最终显示名称
  final String? customTitle;   // 手动名称，优先于自动结果
  final String? scrapedTitle;  // 最新自动名称，供恢复自动命名
  final bool pathMissing;      // 读取时检查的目录失效状态，不落库
  final String? version;       // 版本号
  final String? intro;         // 简介
  final String? features;      // 特点
  final String? changelog;     // 更新日志
  final String? downloadUrl;   // 下载链接
  final String? sourceUrl;     // 来源URL
  final int playCount;         // 游玩次数
  final DateTime? lastPlayedTime; // 最后游玩时间
  final DateTime? addedTime;   // 添加时间
  final bool isFavorite;       // 是否收藏
  final bool isPlayed;         // 是否已玩
  final bool isCleared;        // 是否通关
  final String? clearedBackupPath; // 通关备份路径
  final List<Tag> tags;        // 标签列表
  final List<GameImage> images; // 图片列表
  final int coverIndex;        // 封面图片索引
  final double rating;         // 评分 (0-5，支持半星)
  final String? review;        // 评论内容
  final String? savePath;      // 存档路径
  final String? guide;         // 攻略内容（Markdown格式）
  final int playDuration;      // 总游玩秒数
  final String? maker;         // 厂商
  final String? makerUrl;      // 厂商链接
  final String? gameLauncher;  // 启动程序
  final bool launcherLocked;   // 是否固定启动程序
  final bool useLocaleEmulator; // 是否转区启动
  final double introScrollPosition; // 简介滚动位置
  final double guideScrollPosition; // 攻略滚动位置
}
```

### Tag 模型
```dart
class Tag {
  final int? id;
  final String name;           // 标签名
  final String type;           // 类型: 'custom' | 'series'
  final String? displayName;   // 显示名称
  final bool isFavorite;       // 是否收藏
  final DateTime? createdAt;   // 创建时间
  final int gameCount;         // 关联游戏数量
}
```

### GameImage 模型
```dart
class GameImage {
  final int? id;
  final int gameId;            // 关联游戏ID
  final String imagePath;      // 图片路径
  final int sortOrder;         // 排序顺序
}
```

### BackupEntry 模型
```dart
class BackupEntry {
  final String name;          // 显示名称
  final String fileName;      // 文件名（含 .zip）
  final int sizeBytes;        // 文件大小
  final DateTime? date;       // 备份日期
  final BackupSource source;  // 来源：manual/preRestore/imported
  final String filePath;      // 完整路径
}
```

## 数据库表结构

当前 schema 版本为 **14**，建表与升级逻辑在 `lib/core/database/database_helper.dart`。数据库位于 `AppPaths.rootDir` 下的 `hgame_manager.db`，启用外键和 WAL。除下列游戏与标签表外，还有 `tools`（工具记录）和 `settings`（保留表）；应用设置实际由 `AppSettings` 写入 JSON 文件。

### games 表
```sql
CREATE TABLE games (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  path TEXT UNIQUE NOT NULL,
  title TEXT,
  custom_title TEXT,
  scraped_title TEXT,
  version TEXT,
  intro TEXT,
  features TEXT,
  changelog TEXT,
  download_url TEXT,
  source_url TEXT,
  play_count INTEGER DEFAULT 0,
  last_played_time DATETIME,
  added_time DATETIME DEFAULT CURRENT_TIMESTAMP,
  is_favorite INTEGER DEFAULT 0,
  is_played INTEGER DEFAULT 0,
  is_cleared INTEGER NOT NULL DEFAULT 0,
  cleared_backup_path TEXT,
  cover_index INTEGER DEFAULT 0,
  rating REAL DEFAULT 0,
  review TEXT,
  save_path TEXT,
  game_launcher TEXT,
  launcher_locked INTEGER NOT NULL DEFAULT 0,
  use_locale_emulator INTEGER NOT NULL DEFAULT 0,
  maker TEXT,
  maker_url TEXT,
  play_duration INTEGER DEFAULT 0,
  guide TEXT,
  intro_scroll_position REAL DEFAULT 0,
  guide_scroll_position REAL DEFAULT 0
);
```

### tags 表
```sql
CREATE TABLE tags (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  type TEXT NOT NULL,  -- 'custom' | 'series'
  display_name TEXT,
  is_favorite INTEGER DEFAULT 0,
  created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
  UNIQUE(type, name)
);
```

### game_images 表
```sql
CREATE TABLE game_images (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  game_id INTEGER NOT NULL,
  image_path TEXT NOT NULL,
  sort_order INTEGER DEFAULT 0,
  FOREIGN KEY (game_id) REFERENCES games (id) ON DELETE CASCADE
);
```

### game_tag_relation 表
```sql
CREATE TABLE game_tag_relation (
  game_id INTEGER NOT NULL,
  tag_id INTEGER NOT NULL,
  PRIMARY KEY (game_id, tag_id),
  FOREIGN KEY (game_id) REFERENCES games (id) ON DELETE CASCADE,
  FOREIGN KEY (tag_id) REFERENCES tags (id) ON DELETE CASCADE
);
```

## 核心 Provider

### 数据 Provider
- `sharedPreferencesProvider` - AppSettings 配置文件
- `gameRepositoryProvider` - 游戏数据仓库
- `tagRepositoryProvider` - 标签数据仓库
- `allGamesProvider` - 游戏库页面列表，排除通关记录；是否保留已玩游戏由设置控制
- `playedGamesProvider` - 已玩游戏列表
- `clearedGamesProvider` - 通关列表，支持本体缺失时保留记录和备份引用
- `favoriteGamesProvider` - 收藏游戏列表
- `allTagsProvider` - 所有标签
- `allSeriesProvider` - 所有系列
- `favoriteTagsProvider` - 收藏标签列表
- `gamesByTagProvider` - 按标签筛选游戏
- `searchGamesProvider` - 搜索游戏
- `allToolsProvider` - 工具列表

### 状态 Provider
- `selectedNavIndexProvider` - 当前导航索引
- `viewModeProvider` - 视图模式（列表/海报）
- `sortModeProvider` - 排序模式
- `fontSizeProvider` / `detailFontSizeProvider` - 界面与详情正文字体大小
- `noImageModeProvider` / `coverMemorySavingProvider` / `reduceMotionProvider` - 无图、省内存封面与减弱动效偏好
- `scrapeReviewEnabledProvider` / `scrapeReviewSessionProvider` / `scrapeReviewItemsProvider` - 刮削确认配置、会话提示与候选列表
- `isScanningProvider` - 扫描状态
- `scanProcessedProvider` - 扫描进度
- `pageSizeProvider` - 分页大小
- `savePathServiceProvider` - 存档路径扫描服务
- `saveScanProgressProvider` - 存档扫描进度
- `isSaveScanningProvider` - 存档扫描状态

## 页面路由

```dart
enum NavRoute {
  scraper(0, '刮削'),    // 刮削页面
  games(1, '游戏'),      // 游戏列表页面
  categories(2, '分类'), // 分类管理页面
  favorites(3, '收藏'),  // 收藏游戏页面
  played(4, '已玩'),     // 已玩游戏页面
  cleared(5, '通关'),    // 通关游戏页面
  tools(6, '工具'),     // 工具页面
  settings(7, '设置');   // 设置页面
}
```

路由枚举还包含图标。七个内容页由 `AppRouter` 切换；「设置」通过侧边栏打开弹窗，游戏详情也是弹窗。

启动检查、恢复更新与设置页手动更新共用应用级进度通知，其生命周期独立于页面和弹窗。`AppUpdateService` 先下载并检查解压后的程序文件，再通知界面、启动安装脚本；下载字节达到总量不触发安装。

详情、图库和设置通过 `DraftExitGuard` 处理关闭、返回和遮罩：以各自的待提交值判断是否询问。`WindowController.runCloseIfAllowed` 先从内到外收集所有草稿的决定，再清理并关闭主窗；任一层选择继续编辑时保留所有草稿。整库导入和正在提交的表单会阻止关闭。

`AppReorderGrid` 按图片路径或分类 ID 跟踪卡片。指针移动只更新网格预览；有效放下或键盘移位才把新顺序交给调用方。`ImageManagerDialog` 保持封面路径不变，在「保存」时才写图库；`CategoriesPage` 只替换完整序列中的可见槽位，并通过 `AppSettings.tagOrderKey` 保存对应类型的自定义顺序。取消、原位放下和越界按键不改变设置。

`AppTheme.showGlassToast` 按 Flutter `Overlay` 维护一条当前提示。短状态保留最新一条，操作提示按到达顺序展示；排队时不计时。鼠标悬停或按钮聚焦会暂停计时，离开后重新计时。操作所属路由退出时移除提示，保存后产生的普通状态不会被弹窗关闭吞掉。列表加载失败用 `AppLoadError` 在原位置提供重试，不能用会消失的提示代替仍待处理的错误。

## 核心服务

### GameScannerService
- 扫描游戏库目录
- 解析 metadata.json 文件
- 批量写入数据库
- 支持取消扫描
- 增量扫描（跳过未修改游戏）
- 扫描写库时在事务内比对快照与当前路径所属的记录 ID，跳过已经移动或被占用的路径。普通游戏路径失效时保留原记录并提示重新定位；通关本体缺失时按登记路径维护元数据快照，展示用备份不回写为本体。游戏库刷新扫描元数据，刮削中心另行扫描来源链接。

### AppDataMigrationService / GameDataMigrationService
- 主窗在读取配置和打开业务数据库前解析 `AppPaths.rootDir`。可写便携安装使用 `<exe_dir>/hgame_manager_data`；首次从受限目录启动时使用 `%LOCALAPPDATA%/HGame-Manager/hgame_manager_data`。双库冲突由用户选定。选择或迁移失败时进入恢复页，成功后才继续启动。
- `AppDataMigrationService` 检查本安装的旧便携库，在目标侧暂存并验证后发布，保留源目录。攻略浮窗的新引擎接收主窗传入的 `dataRoot`；两个引擎各写日志到所选数据目录旁的 `logs/`。程序更新另行检查 EXE 所在目录的写权限；无法自动替换时转手动更新。
- 主设置丢失或损坏时先恢复有效的 `settings.json.bak`；两者均不可用且有损坏文件时停在恢复页。迁移同时更新本数据目录内的字体、图库和游戏正文配图引用，外部路径保持不变。
- 后者迁移游戏目录中的管理器元数据和有明确引用的配图到 `HGMDatas`，保留游戏自带资源

### AppLogger
- 统一日志管理
- 支持文件日志
- 错误捕获和记录

### SavePathService
- 自动扫描游戏存档位置
- 已玩、通关页分别快照自己的 Provider 候选；`scanGameSavePaths` 将显式选择限制为候选交集，区分本体、仅备份、已有位置和新发现，按游戏 ID 写回。扫描过程中目录或已保存位置改变时，不用先前的探测结果覆盖它。
- `ClearedStateMigrationService` 在主窗启动及保存通关根目录变化后检查旧状态；迁移完成后记录版本与根目录集合，重复执行不再写入。`clearedGamesProvider` 只读取记录与本地目录，以记录 ID 区分同名游戏，展示备份不会改写本体路径。旧 `Cleared` 路径段或已配置的通关根目录用于识别待迁移记录；迁移不反向清除已有通关标记。
- 基于 AppData\LocalLow 和 AppData\Local 目录
- 智能识别游戏名（排除引擎 EXE）
- 置信度评分排序

### BackupService
- 本地存档备份/还原（zip 压缩）
- 路径占位符编码（%USERPROFILE%、%GameDir%）实现跨设备迁移
- 自定义备份导入（zip/文件夹，智能文件匹配还原）
- 自动检测并导入"存档"文件夹
- 备份重命名和批量删除
- 还原前先读取并校验 ZIP，再创建「还原前备份」；保护备份失败时停止覆盖
- 检查 ZIP 路径、本地成员头、链接、CRC、条目数及压缩/展开大小；解码和编码在后台 isolate 中分块处理，单条目不整块驻留内存
- 存档恢复按文件暂存原内容并安装；中途失败会逆序恢复已覆盖文件、删除新增文件和新建目录。回滚本身失败时保留恢复目录并记录位置；成功恢复仍保留未列出的现有文件

### FolderRenameService / ClearedMetadataBackupService
- 前者按可配置规则组合游戏 ID、厂商、系列、标题和版本，过滤非法目录名，并调用共享搬运服务
- 后者保存通关游戏元数据，支持本体删除后的记录保留。`GameRepository.findBackupPathForGame` 的读路径允许旧备份近似匹配；修改路径要求备份有明确登记，或旧备份元数据标题精确匹配且没有其他记录占用。详情页保存标题后，`FolderRenameService.syncRelatedBackupName` 单独同步关联备份；即使文件夹名未变，也更新其名称元数据。`GameMoveService` 在事务内更新备份记录（如有）、本体的备份引用及元数据，写库失败时回滚该次备份搬运。

### Fan2dService
- 2DFan 论坛存档搜索和下载
- 域名自动检测（访问 /domain 页面获取可用域名列表）
- RAR 解压（调用系统 WinRAR）并重打包为 ZIP
- 临时文件自动清理
- 2DFan 攻略搜索和抓取，支持多个 walkthrough 页面及 XPath / CSS 选择器回退

### FolderTransferService
- 游戏目录搬运（同卷 rename 快路径 / 跨卷 1MB 分块复制）
- 跨卷进度依次报告扫描、复制、校验、提交变更（有写库回调时）、清理和完成；同卷直接改名在改名前进入提交阶段。提交及清理不再接受取消。每文件复制失败仍按 3 次退避重试。
- 完整性校验（文件数量 + 每文件大小 + 目录结构），失败或取消时清理目标、保留源
- 目标目录已存在、与源互相包含、含符号链接时直接拒绝
- 两阶段提交：校验通过后先调 `commit`（写库），再删除源；`commit` 失败时跨卷删除目标副本、同卷尝试 rename 回原名，回滚失败会报告文件实际位置

### GameMoveService
- 移动游戏文件夹共享入口（列表右键移动、详情编辑同步改名、自动重命名、刮削整理、通关移入/移回共用）
- 委托 FolderTransferService 完成搬运，写库作为 `commit` 在两阶段提交中执行：`GameRepository.moveGameRecords` 在同一 SQLite 事务中更新数据库路径、图片引用、启动器、存档路径与正文引用；metadata 写入或事务提交失败时回滚并还原原文件
- 写库失败时尝试回滚，瞬时锁冲突自动重试 2 次；回滚未完成时报告文件实际位置和清理提示
- 搬运失败/取消时数据库保持不变

### DatabaseBackupWorkflowService / DatabaseBackupService
- 本地与 WebDAV 备份共用归档流程；本地包可嵌入完整图片，WebDAV 包写增量清单并由传输层上传缺失图片
- 支持纯数据库文件及含 `database.db`、可选 `settings.json` 和图片清单的 ZIP；核心成员重复、数据库缺失或格式异常时拒绝导入
- `DatabaseBackupService` 使用 `VACUUM INTO` 取得包含已提交 WAL 记录的一致快照，替换前校验 SQLite 完整性、核心表、版本和设置格式
- `DatabaseHelper.runMaintenance` 覆盖还原、设置重载、数据库重开与图片后处理；失败时恢复原数据库和设置，回滚失败保留恢复目录并报告位置
- `BackupImageRecordService` 在数据库事务中替换图片路径与正文引用，并在旧备份未包含完整图片时合并仍存在的本地图片；数据库文件替换与图片文件系统操作仍不具备断电级跨资源原子性

### 列表封面

详情的「管理图片」以路径标识封面。`GalleryDraftStore` 把本地或网络新增图片暂存在系统临时目录，确认时独占创建目标并复制；`GameRepository.setGameImages` 在同一 SQLite 事务提交顺序和封面索引。事务失败只回收本次发布的文件，草稿可重试；成功后才清理已移出的托管文件，保留外部图片、其他已登记图片和正文／本游戏元数据仍可能引用的图片。清理出错单独报告，不回滚已提交图集。
- ListView/GridView 按需构建 `Image`，使用 Flutter 图片缓存管理生命周期
- `GameListWidget` 的列表和海报共用版本角标，读取 `Game.version`，去除首尾空白后有内容才显示在封面右下角；海报视图与左下评分共享底部一行避免重叠。
- 默认保留原始分辨率；启用「节省封面内存」后按宽度 768 解码，原文件保持不变，详情媒体独立处理
- 下载器写入及共享刮削发布同路径图片后同时失效原图和省内存缓存；列表以图片路径、图片记录 ID 和刷新状态更新组件

### ScrapeApplyService
- 三个内置论坛解析器以 `GameInfo` 提取字段，旧接口投影为 `GameMetadata`。有可用片段但无标题时，详情入口可接收部分结果，刮削中心要求非空标题；旧接口的未知域 Generic 行为独立保留。
- 五种刮削入口均调用 `applyScrapeResult` 完成字段合并、元数据写入、标签、配图和目录整理；Steam 单个/批量添加保留简介视频本地化
- 手动名称同步保存到数据库和元数据，优先于重刮与翻译结果；自动名称单独保留供恢复，目录整理使用最终名称
- 纯函数：stripVersionFromTitle、resolveCategoryName、mergeGameInfo、buildMetadataJson、buildNumberedUrlMapping
- 流程：syncTags 标签同步、downloadAndApplyImages 图片下载与引用重写、fixImageUrlsInMetadata 元数据修复、moveGameToSorted/organizeFolder 目录整理、applyScrapeResult 总编排
- 共享图片处理通过 `confirmImageCleanup` 请求旧配图保留或删除选择；默认保留，保留时同步图库记录。五种适用入口复用旧配图确认弹窗，正文引用映射使用本次刮削的图片集合。
- 图片默认并发 3；刮削中心抓取线程数可选 1–8；停止抓取后保留已取得的候选，确认前不写入刮削资料
- `AppRouter` 首次访问后保留本次运行的 `ScraperPage`。切页禁用其焦点和动效，不销毁队列、日志或统计。需人工确认的批次留在结果入口；自动保存沿用共享保存链，只有站点验证和旧配图询问需要回到前台。后台完成通知通过同一侧栏路由返回。
- `translateGameMetadata` 在图片本地化后、目录整理前统一翻译并持久化，URL 三入口与 Steam/DLsite 导入共用。
- `requirePersistence` 用于批量确认：元数据或图片失败时恢复本次刮削字段、标签、图片及原文件；游玩时长等运行数据独立保留。

### ScrapeReviewService
- 五种刮削入口先产生 `ScrapeReviewItem`。默认展示可编辑名称的确认表单；关闭确认开关后自动保存成功项，失败原因保留在候选中。设置在任务开始时读取，已进入确认的候选仍需确认。
- 单条确认使用紧凑布局；确认提示通过 `scrapeReviewSessionProvider` 在每次应用运行中展示一次，可直达设置项并沿用现有定位动效。
- `scrapeReviewItemsProvider` 在当前应用运行期间保留候选，支持关闭表单、切换页面后继续确认。
- 目录移动统一经 `GameMoveService` 和底层 `FolderTransferService`；尚未入库的文件夹保持未入库，同名目标与陈旧记录均拒绝覆盖。

### GameTagEditService
- 详情页「保存并重命名」用当前草稿和 `FolderRenameService.buildNameFromRules` 计算同级目标路径，传给 `saveDetails` 的 `destinationPath`。普通保存只在标题变化且勾选同步改名时传入目标路径。
- 详情保存成功后同步关联备份名和来源文件；清空来源时同时清理新旧位置的 `source_url.txt` 并清空元数据来源，避免重扫时带回旧地址。后处理失败会区分资料已保存与文件未同步。
- 详情页直接编辑标签和全局资料编辑共用，数据库资料与标签在一个事务内保存，并同步游戏元数据。
- 同步改名通过 `FolderTransferService` 搬运，在一次数据库事务内提交名称、标签及路径引用，失败还原元数据和目录；扫描服务同步普通标签的新增与移除。
- 本体已删除时，标签未变的通关资料仍可编辑，并同步现有通关备份。

### MetadataTranslationService
- 将标题、简介、特点、更新日志、标签和系列翻译为简体中文；富文本按文字节点处理，保留图片、链接和布局。
- 支持免密钥 Google 翻译及 OpenAI 兼容 Chat Completions；LLM 失败时尝试 Google 并发出提示，全部失败时保留原文。
- 完整翻译成功后在 `metadata.json` 的 `translation.original` 保存原文，附带服务名称、目标语言和完成时间；API Key 仅保存在应用设置。
- LLM 支持自定义 Prompt；空值采用设置框内显示的默认提示词，返回 JSON 的条目和顺序约束由共享请求层补充。
- 翻译配置内嵌在设置页，按开关和服务展开，草稿随设置页保存；`testConnection` 仅测试所选服务，含客户端创建在内的总时限为 20 秒，取消或超时关闭客户端。正式翻译的超时与兜底策略独立保留。
- 译文的数据库字段与标签在同一事务更新，文件替换失败会撤销事务，事务失败会恢复原文件；已有快照可直接补齐数据库。通关元数据备份保留完整元数据，详情页在源文件缺失时回退读取。
- 详情页按保存的原文切换显示，数据库维持译文；目录整理沿用已有路径引用重写。

### ForumDomainUtils
- 论坛自定义域名对旧 source_url 的自动重写（`resolveWithCustomDomain`）
- 宽松但有限制的同站匹配：仅比较主域名（host 最后两段）首标签是否含站点品牌词
- 访问来源/快速刮削/重新刮削/刮削中心入口统一调用
- 详情成功保存新的非空来源并重读记录后，「立即刮削」复用 `_rescrapeGame`，不会关闭详情或另起批量扫描；确认/自动保存仍取该次任务的偏好。保存资料与后续抓取分别反馈。

### WebdavService
- 单次列表或传输操作从应用设置创建代理客户端；该操作内复用客户端并在流消费结束后关闭。下载保留手动 gzip 解码与长度校验。
- 游戏级 WebDAV 备份文件夹管理
- `listBackups`、`listGameFolders`、`listGameBackups` 共享 PROPFIND 状态判断；正常空目录返回空集合，失败以分类错误传给设置页、单游戏云备份页或上传预检。单游戏子目录不存在和备份根目录首次创建分别处理。
- 模糊匹配云端游戏文件夹（双向近似匹配+置信度）
- 单独游戏存档的上传/下载/删除
- 游戏库数据库、设置和可选图片备份，支持增量图片上传
- 文件名按 URI 路径段编码；下载写入暂存文件，验证传输长度后再替换目标，gzip 响应按流解压

### ImageService
- 图片文件管理（复制、删除）
- 本地文件选择
- URL图片下载
- 图片存储目录管理
- `invalidateFileCache` 供共享下载和刮削层失效 `FileImage` 缓存

### SteamService
- Steam API 游戏搜索和详情获取
- 智能名称构建回退搜索
- steam_appid.txt 自动识别
- Steam HTML 描述转纯文本
- 图片批量下载

### VersionCheckService
- 从游戏标题提取搜索关键词
- 在维咔/飞雪/嘤嘤怪三个站点搜索
- 版本号对比取最大值
- 支持自定义域名

### PilipiliService
- pilipili专栏文章搜索（WBI签名）
- 文章内容刮削（HTML/JSON转Markdown）
- 关键词智能提取（过滤版本号、官中等）

### GuideWindowService
- 攻略浮窗主窗口侧管理（详情页右侧悬浮按钮栏「浮窗显示攻略」触发）
- 基于 desktop_multi_window 创建独立系统子窗口（同进程新引擎，入口参数 `multi_window <id> <json>`）
- **子窗口引擎注册 window_manager 与 screen_retriever 插件**（`flutter_window.cpp` 的 `DesktopMultiWindowSetWindowCreatedCallback`）：前者负责窗口控制，后者供首次居中读取屏幕信息；media_kit / flutter_inappwebview 等重型插件在子窗口注册会导致主窗口输入被冻结。跨窗口通信通道由插件内部自行注册。
- 浮窗状态记忆（位置/大小/置顶/透明度/字号/各游戏滚动位置）存于独立文件 `guide_window_state.json`，避免与 settings.json 并发写
- 关闭浮窗必须走 `setPreventClose(false)` + `close()` 系统 WM_CLOSE 流程；**禁止** `windowManager.destroy()`（其 Windows 实现是 PostQuitMessage，会退出整个进程）
- 全局快捷键（hotkey_manager，可在 设置→管理→攻略浮窗快捷键 自定义）：
  - 开启/关闭：默认 CTRL+1（重开显示最后一次的内容）
  - 置顶：默认 CTRL+2
  - 上滑/下滑：默认 CTRL+↑/↓（步长 300px）
- 主窗口通过 `WindowController.invokeMethod` 转发 updateContent/scroll/togglePin/closeWindow/focus；子窗口关闭时回调 `guideWindowClosed`
- `GuideInlineImage` 按游戏、图位和路径识别请求。可读取的图保留原比例和预览入口；失败仅影响该图位，用户重试时清除相应图片缓存，切换游戏后丢弃旧请求结果。

## UI 组件

游玩计时由 `WindowsProcessProbe` 在后台 isolate 中调用 Windows Toolhelp，枚举进程、父 PID 和名称，并在权限允许时读取完整路径。绑定与运行时沿用 `PlayTimeTracker` 的轮询节奏；某个进程路径不可读不影响其他候选，一次快照失败也不会被当成游戏正常退出。

工具页通过 `ToolLaunchService` 按记录标识跟踪启动请求与实际进程退出码。服务在页面切换时保留，启动中和运行中的同一记录不会重复启动，其他工具可独立运行。修改路径或移除记录不终止外部进程；过期的退出回调不覆盖新的启动状态。

### 玻璃拟态组件
- `GlassContainer` - 毛玻璃容器
- `GlassCard` - 毛玻璃卡片（支持悬停动画）
- `GlassButton` - 毛玻璃按钮
- `GlassChip` - 标签芯片
- `GlassAppBar` - 毛玻璃应用栏
- `GlassSearchBar` - 搜索栏
- `ReviewPreviewButton` - 详情评论入口。预览通过 `OverlayPortal` 相对按钮布局，避开窗口边缘；停留和移出宽限独立于进场动效。关闭预览、路由失活或组件卸载会释放计时器，评论保存或删除成功后同步当前详情记录。
- `GlassTabBar` - 标签栏
- `AppDropdown<T>` - 按选项实际内容定宽的选择菜单；鼠标点击定位，没有点击位置时菜单右边缘对齐选择框右边缘；支持键盘选择、滚动、窗口边界约束及圆角状态反馈
- `AppControlRow` - 单行表单中输入框、选择框与按钮共用可见高度；紧凑行和普通行由 `AppControlMetrics` 按当前字体与文字缩放计算尺寸
- `showGlassDialog` - 对话框函数

### 多选控制器
- `MultiSelectController<T>` - 通用多选状态管理（支持全选、范围选择）
- 游戏列表/海报的范围选择按过滤、排序后的同一集合计算；页内全选/反选与主动跨页选择分别保留。删除前快照目标，`GameBatchDeleteService` 区分文件、记录与黑名单的结果，页面逐项呈现；本地存档用 `BackupService.deleteBackup` 的返回值，分类按 SQLite 实际删除行数汇总。
- 游戏与分类列表用原集合判断「库为空」，用过滤后的集合判断「无匹配」。清除过滤后把焦点还给对应的 `GlassSearchBar`。攻略搜索以已提交的「来源＋关键词」标识结果，草稿独立；旧请求不能覆盖较新的提交。刮削中心逐库汇总 `ScraperLibraryScanResult` 的条目、跳过数和读取失败，不从空列表反推扫描结果。

### 动画组件
- `StaggeredItem` - 交错动画列表项
- `BreathingBorder` - 边框呼吸动画
- `GradientBackground` - 渐变背景

## 主题配置

UI 使用 `AppTheme` 的动态取色接口和 `GlassConstants` 的字号、图标、间距及圆角档位。固定语义色与媒体遮罩前景也由主题层提供。`test/ui/theme/design_token_usage_test.dart` 检查各页面、共享组件和主错误页面的使用规则；新增视觉值先扩展主题定义，再引用到使用处。

表单的同一操作行以可见表面的上下边缘对齐为准。`AppControlRow` 只约束该行高度，按钮宽度由内容和原有横向内边距决定；普通、紧凑行分别以 `LayoutConstants.controlHeight`（44）和 `compactControlHeight`（36）为基准，`AppControlMetrics.height` 在字体需要时增高。刮削操作区沿用自身的 52 基准。验收测量按钮 `Material` 和输入框 `InputDecorator` 的可见边界。

游戏列表工具栏由 `Wrap` 逐行垂直居中。纯图标按钮使用方形图标和四边等距的主题内边距，搜索框、排序标签及数量控件按各自内容取高。相同布局用于游戏、收藏、已玩和通关列表。

下拉菜单内部使用 `PopupRoute` 与内容固有宽度布局，菜单和选项分别裁切。父页面重建时，选项值、顺序和可用状态不变就保留菜单与键盘焦点，并更新显示内容和回调；选择值或选项结构改变、窗口尺寸改变、来源组件退出时关闭。当前项、悬停和焦点样式由共享主题绘制，焦点随键盘导航滚入可见区域。进场和退场分别使用 `AppMotion.overlayStyle` 对应的时长和曲线，减弱动效时直接切换。

### 颜色系统
- 支持浅色和暗色模式，UI 通过 `AppTheme.get…(context)` 读取动态颜色；以下为浅色主题示例，常量定义以 `app_theme.dart` 为准
- **主色调**: 蓝紫渐变 (#2563EB → #7C3AED)
- **背景色**: 浅灰渐变 (#F0F4F8)
- **表面色**: 半透明白 (#FFFFFF 80%)
- **文字色**: 深灰 (#374244)

### 玻璃拟态常量
```dart
class GlassConstants {
  // 圆角
  static const double radiusSmall = 12.0;
  static const double radiusMedium = 16.0;
  static const double radiusLarge = 20.0;
  static const double radiusXLarge = 24.0;

  // 模糊
  static const double blurSmall = 10.0;
  static const double blurMedium = 18.0;
  static const double blurLarge = 30.0;

  // 动画
  static const Duration animFast = AppMotion.fast;
  static const Duration animMedium = AppMotion.medium;
  static const Duration animSlow = AppMotion.slow;
}
```

## 配置管理

### AppSettings
- 基于 JSON 文件的配置存储
- `scan_metadata_cache_v2.json` 是同目录的可重建扫描缓存。指纹关联记录和元数据状态；只登记已提交或能确认跳过的结果，整库还原成功后使缓存和恢复前的扫描实例失效。旧指纹键在读取配置时移除。
- 存储位置：`AppPaths.rootDir` 下的 `settings.json`
- 替代 SharedPreferences，保持数据本地化
- 设置表单比较打开时的基线，只把更改过的键交给 `commitValues`。它与去抖自动保存、`flush`、窗口状态保存共用写入队列；先写同目录临时文件并替换原文件，成功才在内存发布表单值。写入失败向调用者报告，其他即时偏好仍保留。
- 整理目录与通关目录按库配对。嵌套源库取最具体的根；源库和目标目录重叠时，只有所有候选都指向同一目标才搬运。
- 标记通关通过通关根目录的 Windows 排他文件锁串行发布备份。`GameMoveService` 在同一数据库事务提交本体路径、通关状态和备份引用；提交前失败会回收本次创建的副本。
- `GameMoveService.relocateGame` 使用数据库中的原本体路径核对游戏 ID；目标与任一记录明确关联的 `cleared_backup_path` 相同时，仍保留备份作为展示来源，不把它登记为游戏本体。
- 对未登记备份路径的旧记录，重新定位也排除 `cleared_paths` 中的 `Backup` 和 `sorted_paths` 中的 `Cleared/Backup` 子树。没有有效的多库整理目录时才读取旧的 `sorted_path`。

### 配置项
- `cover_memory_saving` - 封面节省内存模式，默认 false 使用原图分辨率；true 按 768px 宽解码，列表与海报共用。
- `font_family` - 字体
- `font_size` - 字体大小
- `view_mode` / `sort_mode` - 通用 Provider 的视图/排序配置；主游戏列表使用下述 `game_list_*` 配置
- `page_size` - 分页大小
- `sorted_path` - 旧版单整理目录配置，兼容回退使用
- `library_path` - 游戏库路径（JSON 数组格式，支持多目录）
- `sorted_paths` - 各游戏库对应的整理目录（JSON 对象格式，键为库路径，值为整理路径）
- `cleared_paths` - 各游戏库对应的通关目录（JSON 对象格式）
- `domain_2dfan` - 2DFan 自定义域名
- `scrape_review_enabled` - 刮削结果确认开关，默认 true；保存设置后对新任务生效。
- `metadata_translation` - 自动翻译 JSON 配置：开关、服务、LLM 接口地址、模型和密钥
- `fixed_column_count` - 海报视图是否固定列数 (bool)
- `column_count` - 海报视图每行列数 (int, 2-8, 默认3)
- `game_list_view_mode` - 游戏列表视图模式 ('poster' | 'list')
- `game_list_sort_mode` - 游戏列表排序模式
- `game_list_sort_mode_games` / `game_list_sort_mode_played` / `game_list_sort_mode_cleared` - 游戏、已玩、通关页面各自的排序模式
- `game_list_pagination_mode` - 游戏列表分页模式 ('paginated' | 'infiniteScroll')
- `game_list_items_per_page` - 列表视图每页显示数量 (int, 3-20, 默认5)
- `theme_mode` - 浅色或深色；`reduce_motion` - 减弱页面、弹窗及图片动效
- `no_image_mode` - 无图模式；`double_click_launch` - 双击卡片启动游戏
- `keep_played_in_games` / `favorite_first` - 已玩游戏保留在游戏库 / 收藏游戏优先
- `scrape_mode_configs` / `rename_rules` - 五种入口的整理行为与文件夹命名规则
- `scan_ignore_folders` / `game_blacklist` - 扫描忽略目录与游戏黑名单
- `backup_images` / `poster_cover_aspect_ratio` - 备份包含图片 / 海报封面比例
- `sidebar_config` / `context_menu_games` / `context_menu_played` - 侧边栏和两类游戏右键菜单
- `auto_update_enabled` / `auto_update_frequency` / `last_successful_update_check` - 应用更新检查配置
- `xpath_parsers` / `metadata_translation` - 自定义站点解析器与元信息翻译配置
- `proxy_mode` / `proxy_url` / `proxy_test_url` - 网络代理模式、地址及测试目标；测试目标留空时使用 `https://www.google.com/`
- 共享 HTTP 工厂按上述模式选择路由，HTTPS 的证书验证始终遵循客户端的受信任证书配置。系统代理查找失败而回退到环境变量时也适用。
- `cookie_*` / `domain_*` / `webdav_*` - 站点凭据、自定义域名及 WebDAV 配置
- `guide_window_hotkey_toggle` / `guide_window_hotkey_pin` / `guide_window_hotkey_scroll_up` / `guide_window_hotkey_scroll_down` - 攻略浮窗全局快捷键（HotKey JSON 格式）
- `guide_window_hotkeys_enabled` / `guide_window_last_game_id` - 全局攻略快捷键开关及上次打开的攻略游戏 ID
- `vikacg_device_code` / `vikacg_client_code` - 维咔设备标识（按需生成持久化）

设置分为「通用、管理、刮削、网络、备份、关于」。外观和部分通用开关立即保存；目录、刮削、网络与备份表单按页面底部「保存」提交。密钥、Cookie 等以本地 JSON 保存，不纳入源码或公开文档。

## 网页抓取器

### 支持站点
- ACG嘤嘤怪
- 飞雪ACG
- 维咔ACG
- DLsite
- Steam

### 抓取流程

自定义 XPath 由 `XPathEvaluator` 解析。对支持的路径、位置及属性谓词做精确匹配；语法错误交给预览显示，位置未命中时不使用相邻下标替代。
1. 根据入口调用站点 API 或 HTTP 获取页面，必要时经内置浏览器完成验证或渲染
2. 解析为游戏信息；五种入口根据任务开始时的设置进入确认或自动保存，再交给 `applyScrapeResult`
3. 保存游戏信息、元数据、来源和已刮削标记，更新标签与配图
4. 按入口对应的 `ScrapeModeConfigs` 决定是否重命名和移动目录

管理器元数据位于 `<game>/HGMDatas/`，存档备份位于其 `backup/` 子目录。兼容旧版游戏根目录的元数据；游戏自带 `image/`、`images/` 不作为可整体搬走的管理器资源。

## 构建和运行

Windows 构建需要 Visual Studio 2022 / Build Tools 的 C++ 桌面工作负载、Windows SDK 和 PATH 中可用的 NuGet CLI。完整说明与串行测试命令见 `docs/development/build.md`。

```bash
# 安装依赖
flutter pub get

# 运行应用
flutter run -d windows

# 构建发布版本
flutter build windows --release
```

## 文档站（VitePress + GitHub Pages）

项目文档站基于 [VitePress](https://vitepress.dev) 构建，源码位于 `docs/`，通过 GitHub Actions 自动部署到 GitHub Pages。

```
docs/
├── .vitepress/
│   ├── config.mts           # 站点配置（base 为 /HGame-Manager/，与仓库名一致）
│   ├── theme/               # 专属主题（蓝紫渐变 + 玻璃拟态）
│   │   ├── index.ts
│   │   └── custom.css
│   └── dist/                # 构建产物（已 gitignore）
├── public/logo.png          # 站点 Logo
├── index.md                 # 首页（Hero + 特性卡片）
├── guide/                   # 使用指南（含 images/ 教程截图）
├── faq.md                   # 常见问题
└── development/build.md     # 从源码构建
```

```bash
# 本地预览文档站（需 Node.js）
npm install
npm run docs:dev       # 开发模式，默认 http://localhost:5173

# 构建静态产物
npm run docs:build     # 输出到 docs/.vitepress/dist
```

- 部署工作流：`.github/workflows/deploy-docs.yml`（push 到 master 且文档、`pubspec.yaml`、Node 依赖或工作流变更时自动构建部署，也支持手动触发）
- 线上地址：`https://linyuanovo.github.io/HGame-Manager/`
- 本地提交和构建不会修改线上站点，相关提交推送后由工作流部署；导航版本取构建时的源码版本
- `docs/work/`、`docs/reviews/`、`docs/validation/`、`docs/design/`、`docs/superpowers/` 为本地工作资料，不纳入 Git。文档站通过 `srcExclude` 排除这些目录和开发计划、交接稿；历史审阅记录可按提交和原路径恢复。
- 首次部署需在仓库 **Settings → Pages → Source** 选择 **GitHub Actions**

## 文件路径

```
build/windows/x64/runner/Release/hgame_manager.exe
```

## 注意事项

1. **数据库**: 使用 sqflite_common_ffi 支持桌面平台
2. **窗口管理**: 使用 window_manager 实现自定义标题栏
3. **状态管理**: 使用 Riverpod 2.x 手写 Provider / StateNotifier
4. **主题**: 玻璃拟态设计风格
5. **平台**: 仅支持 Windows 桌面
