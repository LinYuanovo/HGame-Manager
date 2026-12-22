<h1 align="center">黄油仓库</h1>

<p align="center">
  <b>HGame-Manager</b>
</p>

<p align="center">
  <nobr>
    <img src="https://img.shields.io/badge/Flutter-3.41+-02569B?style=flat-square&logo=flutter" alt="Flutter">
    <img src="https://img.shields.io/badge/Dart-3.11+-0175C2?style=flat-square&logo=dart" alt="Dart">
    <img src="https://img.shields.io/badge/Platform-Windows-0078D6?style=flat-square&logo=windows" alt="Windows">
    <img src="https://img.shields.io/badge/License-AGPL--3.0-green?style=flat-square" alt="License">
    <img src="https://img.shields.io/github/v/release/LinYuanovo/HGame-Manager?style=flat-square&label=Version&color=blue" alt="Version">
  </nobr>
</p>

<p align="center">
  <b>一款基于 Flutter 开发的 Windows 本地 HGame 管理器</b><br>
  <i>玻璃拟态设计 · 智能刮削 · 存档管理 · 转区启动 · 分类存放</i>
</p>

***

## 快速开始

### 环境要求

<details>
<summary>点击展开查看环境要求</summary>

#### 用户使用（直接下载）
- **操作系统**: Windows 10/11 (64位)
- **内存**: 建议 4GB+
- **磁盘空间**: 200MB+（解压后）

#### 开发构建
- **Flutter SDK**: >= 3.41.9
- **Dart SDK**: >= 3.11.5
- **操作系统**: Windows 10/11 (64位)
- **构建工具**: Visual Studio 2022 / Build Tools（安装「使用 C++ 的桌面开发」及 Windows SDK），并将 NuGet CLI 加入 PATH
- **内存**: 建议 8GB+
- **磁盘空间**: 2GB+（含构建缓存）

</details>

### 安装步骤

已安装的用户可以在「设置 → 关于」里检查软件更新，下载支持后台进行，校验通过后会自动进入安装。详见[软件更新](docs/guide/update-app.md)。

#### 直接使用

Windows 系统在 [releases](https://github.com/LinYuanovo/HGame-Manager/releases) 页面直接下载 zip 压缩包后**解压**即可使用([网盘](https://docs.qq.com/sheet/DVXZ6U2xmbFZuVGtQ?tab=BB08J2))

#### 使用教程

- [在线文档站](https://linyuanovo.github.io/HGame-Manager/)

- [图文教程](https://github.com/LinYuanovo/HGame-Manager/blob/master/%E4%BD%BF%E7%94%A8%E6%95%99%E7%A8%8B.md)

- [视频教程在网盘内](https://docs.qq.com/sheet/DVXZ6U2xmbFZuVGtQ?tab=BB08J2)

#### 自行构建

<details>
<summary>点击展开查看自行构建方式</summary>

```bash
# 克隆仓库
git clone https://github.com/LinYuanovo/HGame-Manager.git
cd HGame-Manager

# 安装依赖
flutter pub get

# 运行应用（开发模式）
flutter run -d windows

# 构建发布版本
flutter build windows --release
```

可执行文件位于：
```
build/windows/x64/runner/Release/hgame_manager.exe
```

</details>

## 游戏库目录结构

每个游戏放在独立的文件夹里，也可以按分类套一层子目录。直接添加本地游戏不需要额外文件；如果打算用刮削中心抓取帖子信息，在目录里放一个 `source_url.txt` 即可：

```
游戏库根目录/
├── SLG/                        # 按系列分类
│   └── GameName/
│       ├── Game.exe            # 游戏启动程序（示例）
│       └── HGMDatas/           # 管理器数据目录
│           ├── source_url.txt  # 来源链接（按需）
│           ├── metadata.json   # 游戏信息
│           ├── images/         # 管理器配图
│           └── backup/         # 存档备份
├── RPG/
│   └── ...
└── 未分类/
    └── ...
```

### 关键文件说明

| 文件 | 说明 | 是否必需 |
| --- | --- | --- |
| `HGMDatas/source_url.txt` | 来源页面链接；刮削中心按此文件发现待刮削游戏 | 本地添加不需要，帖子刮削时需要 |
| `HGMDatas/metadata.json` | 游戏信息；刮削成功后含 `scraped_at` 已刮削标识，游戏库刷新按此文件扫描 | 导入或刮削时生成 |
| `HGMDatas/images/` | 管理器保存的封面、截图和攻略图片 | 按需生成 |
| `HGMDatas/backup/` | 游戏存档的 ZIP 备份 | 备份或导入存档时生成 |

兼容旧版放在游戏根目录的 `source_url.txt`、`metadata.json` 和配图；手动准备 `source_url.txt` 时，直接放在游戏启动程序同级目录也行。注意别把游戏自带的 `image/`、`images/` 移进 `HGMDatas`。

便携安装的数据库和设置保存在 EXE 同级的 `hgame_manager_data/`；首次从受限目录启动时，使用 `%LOCALAPPDATA%\HGame-Manager\hgame_manager_data`。它们与各游戏的 `HGMDatas/` 分开存放。已有两份数据时，按[启动提示](docs/guide/getting-started.md)选择要使用的库。

### 刮削整理后的目录

配置整理目录并在「设置 → 管理 → 刮削行为管理」中为相应入口启用移动后，游戏会按系列分类移入整理目录：

```
整理目录/
├── SLG/
│   └── GameName/
│       └── HGMDatas/
│         ├── source_url.txt
│         ├── metadata.json
│         └── images/
├── RPG/
│   └── ...
└── Unclassified/                     # 无系列标签的游戏
    └── ...
```

## 功能特性

### 🔍 刮削中心

- **多站点支持**：内置 [ACG嘤嘤怪](https://acgyyg.ru/)、[飞雪ACG](https://feixueacg.org/)、[维咔ACG](https://www.vikacg.com/) 解析
- **自定义解析器**：支持通过 XPath 规则适配其他站点
- **云端导入**：支持从 DLsite（RJ 号 / 名称）或 Steam（App ID / 名称）搜索导入资料和封面
- **自动整理**：刮削后可按配置自动重命名，并移入整理目录
- **保存前确认**：抓取完成后可以先核对信息、改名或筛选保留项；也可以在设置里关掉确认，改为自动保存
- **元信息翻译**：可将标题、简介、标签等翻译成简体中文（支持 Google 和 OpenAI 兼容接口），随时切回原文查看
- **智能标签**：自动归并相近标签（比如「互动SLG」→「SLG」）
- **批量导入与随时取消**：支持一次导入多个游戏，任务中途随时可停

![刮削页面](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/scraper_page.png)

![多渠道刮削页面](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/game_scraper.jpg)

### 🎮 游戏管理

- **多种视图与浏览模式**：支持列表 / 海报墙切换，提供分页和瀑布流两种浏览方式。有版本号的游戏会在封面右下角显示版本
- **灵活排序与收藏**：按标题、添加时间或最近游玩排序，收藏的游戏可置顶显示
- **游玩追踪**：自动记录游玩次数、最后游玩时间和累计时长
- **富文本编辑**：内置 Markdown 编辑器，支持直接插入和预览图片
- **多种添加方式**：支持单个添加、批量导入，或直接把文件夹 / EXE 拖进窗口，按需选择 Steam、DLsite 或不刮削
- **通关归档**：同名游戏的不同版本保留独立记录；移走或删除本体后仍可查看资料与备份。已玩页和通关页可分别扫描本页游戏的存档位置

![游戏页面](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/games_page.png)

### 📁 分类系统

- **标签 / 系列管理**：右键即可修改或删除，空标签会保留到手动清理
- **收藏分类**：常用标签和系列支持收藏置顶
- **自定义排序**：支持连续添加标签，卡片可直接拖拽或用键盘调整顺序

![分类页面](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/categories_page.png)

![分类详情页面](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/category_detail_page.png)

### 🖼️ 游戏详情

- **大图查看**：支持鼠标滚轮缩放（20%–500%）、拖拽和键盘切换
- **图片管理**：支持本地或网络加图、拖拽或键盘排序、删图和设封面，点击保存后生效
- **信息快捷复制**：网盘链接、解压码支持双击复制
- **编辑与检查更新**：可修改名称、版本、厂商、标签、启动器等资料，并按版本号检查更新
- **保存并重命名**：只修改版本号时，也可以按当前命名规则重命名游戏文件夹
- **攻略浮窗**：独立小窗口置顶看攻略，支持调字号、透明度和全局快捷键；配图加载失败时可在原位置单张重试

![游戏详情页面](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/game_detail_page.png)

![游戏更新弹窗](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/game_update_window.png)

![已玩游戏评论弹窗](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/played_comment_window.png)

![游戏攻略页面](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/game_guide_page.png)

### 💾 存档管理

- **下载存档**：从 2DFan 搜索并下载全 CG / 全图鉴存档
- **导入自定义存档**：支持导入外部压缩包或文件夹，自动识别游戏根目录下的「存档」文件夹
- **备份与还原保护**：一键备份当前存档；还原覆盖前会自动先做一份保护备份，避免出错丢失进度
- **云端同步**：配置 WebDAV 后，可将存档上传到云端，跨设备下载恢复

![存档管理页面](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/game_save_manager_page.png)

![查看云端备份](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/game_save_cloud.png)

### 🔧 工具导入

- **导入工具**：导入常用工具后可直接启动，卡片显示运行状态，启动失败时可一键重试
- **转区启动**：导入 [LEProc.exe](https://github.com/xupefei/Locale-Emulator/releases) 后即可联动转区启动游戏

![导入工具](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/import_tools.png)

![转区启动](https://raw.githubusercontent.com/LinYuanovo/pic_bed/refs/heads/main/HGame-Manager/LE_launch.png)

## 技术栈

| 技术 | 版本 | 用途 |
| --- | --- | --- |
| [Flutter](https://flutter.dev) | 3.41.9 | 跨平台 UI 框架 |
| [Dart](https://dart.dev) | 3.11.5 | 编程语言 |
| [Riverpod](https://riverpod.dev) | ^2.4.9 | 状态管理 |
| [SQLite](https://www.sqlite.org) | via sqflite_common_ffi ^2.3.1 | 本地数据存储 |

## 项目结构

<details>
<summary>点击展开查看主要目录结构</summary>

```
HGame-Manager/
├── lib/                          # 应用源代码
│   ├── main.dart                 # 应用入口
│   ├── core/                     # 核心业务逻辑
│   │   ├── database/             # 数据库层
│   │   ├── models/               # 数据模型
│   │   ├── providers/            # Riverpod 状态管理
│   │   ├── repositories/         # 数据访问层
│   │   ├── services/             # 业务服务
│   │   └── utils/                # 工具类
│   ├── ui/                       # 用户界面
│   │   ├── controllers/          # UI 控制器
│   │   ├── windows/              # 攻略浮窗
│   │   ├── theme/                # 主题配置（玻璃拟态）
│   │   ├── widgets/              # 共享组件
│   │   └── pages/                # 页面模块
│   └── scraper/                  # 网页抓取器
│       ├── html_parser.dart      # HTML 解析器
│       ├── dlsite_parser.dart    # DLsite 解析器
│       ├── site_parsers.dart     # 站点解析器注册
│       ├── xpath_evaluator.dart  # XPath 评估器
│       ├── rich_text_extractor.dart # 富文本提取
│       ├── steam_html_converter.dart # Steam HTML 转纯文本
│       ├── parse_utils.dart      # 解析工具函数
│       └── scraper_init.dart     # 抓取器初始化
├── docs/                         # VitePress 文档站（自动部署至 GitHub Pages）
├── kubai-tasks/                  # 界面与操作链改造任务卡
├── test/                         # 单元和组件测试
├── integration_test/             # Windows 原生集成测试
├── windows/                      # Windows 平台代码
└── pubspec.yaml                  # 项目配置
```

</details>

架构说明见 [ARCHITECTURE.md](ARCHITECTURE.md)，构建与测试方式见[开发指南](docs/development/build.md)。顶部徽章显示的是最新 GitHub Release 版本，本地源码版本以 `pubspec.yaml` 为准；未发布的功能请以对应 Release 和更新日志为准。

## 赞助

如果你喜欢这个项目，可以赞助支持

![赞助](https://raw.githubusercontent.com/LinYuanovo/HGame-Manager/refs/heads/master/docs/guide/images/image53.webp)
