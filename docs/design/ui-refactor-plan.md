# HGame-Manager UI 重构方案：沉浸式游戏收藏馆（原版骨架精修）

> **设计定位**：**沉浸式游戏收藏馆（Immersion-First Game Archive）× 原版骨架精修**  
> **核心理念**：保留原版高屏效的窄图标侧边栏与用户熟悉的操作路径，彻底剥离廉价蓝紫 AI 渐变、混乱的同排控件几何与粗糙伪毛玻璃；以 **封面艺术绝对主导 + 动态氛围光晕 + 电影级详情 Hero 横幅 + 严格 36px/28px 像素齐平控件基座** 重塑桌面级质感。  
> **交互式成品预览**：在浏览器中打开 `docs/design/ui-refactor-showcase.html`（配合本地 `docs/design/assets/` 高清封面与 Hero 素材），支持在 **精修新版 / 原版现状**、**深色影院 / 浅色画廊**、**游戏库 / 详情页 / 刮削中心 / 控件规范** 之间实时一键切换。

---

## 一、保留什么 vs 彻底改掉什么

### 1. 保留原版已被验证的好骨架
- **76px 极简窄侧边栏**（图标 + 短标签）：最大化把窗口宽度让给游戏封面网格与详情阅读区，同时保留「刮削 / 游戏 / 分类 / 收藏 / 已玩 / 通关 / 工具 + 底部设置」的肌肉记忆。
- **游戏库核心交互动线**：顶栏快速扫描/批量导入/添加、实时搜索、海报/列表双视图、自定义列数、多维度排序、多选批量操作。
- **详情页高频操作习惯**：顶部快速刮削输入、左侧一键启动/收藏/存档/攻略浮窗/目录定位、右侧「简介 / 画廊 / 攻略 / 评价」分栏与原文快照切换。

### 2. 集中根治的四大视觉病灶
1. **去掉廉价「蓝紫渐变 + 发光」AI 味**：移除 `#2563EB → #7C3AED` 渐变文字（`ShaderMask`）、紫色荧光描边、呼吸边框（`enableBorderBreathing`）与 10 色彩虹工具卡片；改用 **从当前焦点封面提取的微弱环境氛围光（Ambient Glow）** + 中性深浅双色体系（深色暗房画廊 / 浅色通透云母纸），让每部作品自己的画面色温撑起氛围。
2. **根治「同排控件高低不齐、圆角打架」**：原版工具栏单行混用 44px / 40px / 34px / 28px / 26px 五种高度与胶囊/方角混排。新版通过 `lib/ui/widgets/primitives/` 强制收敛为 **仅 2 档高度**：
   - `md = 36px`（工具栏、详情顶栏、设置/弹窗表单行主力高度，支持字体缩放动态增高）
   - `sm = 28px`（卡片/列表行内操作、次级快捷按钮）
   - 圆角收敛为 **4 档**：`xs: 4px`（微标签）/ `sm: 8px`（全部同排控件）/ `md: 12px`（卡片与面板）/ `lg: 16px`（弹窗与 Hero 容器）。
3. **升级海报卡片质感（从“粗糙灰框”到“画廊陈列”）**：
   - 画面占比拉满，封面边缘增加 `1px` 内高光描边（`inset 0 0 0 1px`）消除黑底融边；
   - 悬停时柔和微抬升 + 封面轻推近（`scale 1.035`）+ 浮现克制的快捷启动/收藏胶囊；
   - 底部信息区收束为清晰的视觉层级（标题 + 评分 + 社团/时长），彻底告别拥挤杂乱的角标堆砌。
4. **重塑详情页第一眼冲击力（电影级 Hero 横幅）**：
   - 顶部铺开宽幅背景图（优先宽屏 Hero / 封面图 + 微妙模糊与底部无缝羽化渐隐），自然过渡到正文画布；
   - 左侧高质感封面卡跨界浮起衔接 Hero 与主操作区，主次操作层级一眼分明。

---

## 二、分阶段落地计划（定稿后切独立分支实施）

> 当前 `codex/kubai-design-review` 分支存在其他并行任务改动，本提案阶段仅产出 `docs/design/` 文档与交互原型，**不修改 `lib/` 与 `test/`**。

- **Phase 1 · 语义化 Design Token 与主题层（`lib/ui/theme/`）**：拆分 `app_tokens.dart` / `app_scale.dart` / `app_theme.dart`，接入 `ThemeExtension<AppSemanticColors>`，支持深色影院与浅色画廊双模式及动态封面主色提取（`ColorScheme` / 氛围底色层）。
- **Phase 2 · 统一控件基座（`lib/ui/widgets/primitives/`）**：落地 `AppButton`、`AppIconButton`、`AppSearchField`、`AppSegmentedControl`、`AppStepper`、`AppCompositeInput`、`AppDialogShell`，并与现有 `AppDropdown` / `AppControlRow` 统一到 `36px / 28px` 标尺。
- **Phase 3 · 核心壳层与游戏库升级**：精修 `TitleBarWidget`、`SidebarWidget`（保留窄栏）、`GamesPage` / `GameListWidget`（新增可折叠「最近游玩焦点 Hero」+ 36px 齐平工具栏 + 画廊级海报/列表卡片）。
- **Phase 4 · 详情页拆解与沉浸式重构**：将 6460 行 `game_detail_page.dart` 拆分为 `detail_hero_header.dart`、`detail_left_rail.dart`、`detail_content_pane.dart`、`detail_edit_form.dart`，接入 Hero 氛围横幅与复合快速刮削条。
- **Phase 5 · 刮削中心、分类/工具/设置与全量验收**：统一 `ScraperPage`、`CategoriesPage`、`ToolsPage`、`SettingsPage` 及全部对话框；补充 `control_layout_test.dart` 0px 高度差断言，串行运行 `flutter test`、`dart analyze`、`dart format` 与 Windows 实机截图验收。
