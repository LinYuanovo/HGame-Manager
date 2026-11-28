# Kubai 界面与操作链：Windows 实机验收（`codex/kubai-design-review`）

> **合入说明（2026-11-28）：** `codex/kubai-design-review` 已于 `6f5eeb6` 合入 `master`（随后 `f24e641` 修正名称恢复按钮同排布局、`72e4ce1` 移除详情页「移动文件夹」按钮），已纳入 `v1.5.9`。下文保留当时打包抽查方法与仍待实体设备/外部环境复核的边界。

适用范围：当前 `master` / `v1.5.9` 中已合入的 K01–K15 及 V01–V06 改造。组件与 Windows 原生集成测试已运行；下列真实显示器、系统级输入与外部环境项目供人工实机抽查。

## 准备与隔离约束

1. **隔离程序与数据目录**：
   - 验收程序已打包到 `build/qa/kubai-design-review-20261127/app/hgame_manager.exe`（Release 构建，独立包含所有 DLL、`data/` 与 `hgame_manager_data/`）。
   - 已预置 `.app_data_migration_v1.json` 跳过旧版安装数据迁移，并在 `settings.json` 中关闭了自动更新检查与全局攻略热键（避免与本机常用实例冲突）。
   - 预置测试样本位于 `build/qa/kubai-design-review-20261127/samples/`：
     - `library/`：`QA-样本A`、`QA-样本B`、`QA-样本C`（含 `HGMDatas/metadata.json` 与占位 `game.exe`）
     - `sorted/`、`cleared/`：预配置的隔离整理目录与通关目录
     - `tools/`：`ok_tool.cmd`（正常退出 0）与 `fail_tool.cmd`（异常退出码 23）
2. **窗口与字号**：按项目最小主窗 **1200 × 700** 与常用窗口分别抽查；在浅色、深色主题及 Windows「辅助功能 → 文本大小」150% / 200% 下核对弹窗、按钮与长中文名称不裁切、不溢出。
3. **前后截图对照**：所有界面改动的 Windows 实机前后对比集中在 [ui-before-after-compare.html](ui-before-after-compare.html)（浏览器直接打开即可点击放大查看）。

## 人工实机抽查清单

以下是操作步骤，不是签收结果。V04 的物理多屏跨 DPI、Windows 读屏器朗读，V06 的真实安装覆盖与重启、移动 Safari 真机仍为**未执行**。分别需要多屏设备、读屏人工核听、获授权的一次性安装环境及 Apple 真机；安装交接替身、模拟字号和桌面移动视口不能代验。

| 编号 | 对应任务 | 从哪里、怎么操作 | 通过标准 |
| --- | --- | --- | --- |
| M1 多选与删除 | K01 / K02 / V01 | 游戏库搜索过滤出部分游戏 → 用 `Shift` 点击或 `Shift+Enter` 跨页多选 → 右键批量删除（先取消一次，再确认删除或测试失败项）。 | 范围选择仅包含过滤后列表的起止区间，不波及隐藏项；取消后文件与记录均在；确认后仅删除选中目标，失败项保留原因。 |
| M2 五入口刮削 | K05 / K06 / V06 | 在「设置 → 刮削」分别切换「刮削结果确认」开/关，依次抽查：详情快速刮削、详情重新刮削（含修改来源后「立即刮削」）、刮削中心（开始后切到工具页再返回）、单个添加、批量添加。 | 确认开时放弃不覆盖原资料；确认关时自动保存且保留收藏、评分、游玩时长；刮削中心切页继续运行，结束后提示可点击「查看结果」回到原批次与日志。 |
| M3 草稿与图库 | K09 / K10 / K13 | 详情编辑未改动直接点关闭/Esc；修改标题或正文后点遮罩/Esc；图库新增/拖排图片后点取消与保存；设置页区分切换即时开关（如双击启动）与待保存表单（翻译/代理）。 | 未改直接退出；有未保存草稿时拦截并允许继续编辑；取消图库不残留新增托管图；拖排目标格插入线清晰，Esc/拖出不提交。 |
| M4 评论与浮窗 | K12 / K15 | 详情页鼠标悬停评论按钮 400 ms 以上、移到卡片内复制、按 Esc 关闭；打开攻略浮窗，检查正常配图与断网/坏图位置。 | 评论浮层锚定在评论按钮旁并避让窗口边缘；坏图在原位提示原因与重试，不影响邻近正文与阅读位置。 |
| M5 工具与更新 | K14 / K07 | 工具页确认工具卡**无常驻启动按钮**；双击卡面 / Tab 聚焦按回车 / 右键「启动该工具」；运行中再次启动；用缺失或非零退出脚本测试失败反馈；触发应用更新下载并切页。 | 运行中显示状态且互斥不重入；失败/异常退出在卡内显示退出码与「重试启动」「修改工具路径」；更新下载跨页常驻顶部通知，校验通过后自动交接安装。 |
| M6 通关与还原 | K03 / K04 / V02 / V03 | 通关页不勾选直接扫描、勾选扫描、对本体缺失但有备份的记录右键「重新定位」；单游戏本地/WebDAV 存档还原；跨卷移动目录与取消。 | 仅备份记录不被错标为可扫描或可移动；重新定位误选备份目录时拒绝并提示选择本体；单游戏还原前创建保护备份；跨卷搬运取消/失败不破坏源目录。 |
| M7 系统辅助与文档 | V04 / V06 | 物理多屏 DPI 切换、仅键盘 `Tab` / `Enter` / `Esc` 走焦、Windows 读屏器朗读状态；打开文档站桌面与移动视口。 | 键盘焦点顺序完整可达；减弱动效开启时去掉非必要位移并保留状态反馈；文档站 `npm run docs:build` 构建正常。 |

## 本分支自动化复跑命令

在项目根目录按顺序执行（每次只运行一个 Flutter 进程）：

```powershell
# 1. 核心组件、主题 token 与工具/刮削回归
flutter test --no-pub --concurrency=1 test/ui/theme/design_token_usage_test.dart test/ui/theme/theme_test.dart test/ui/theme/app_motion_test.dart test/ui/pages/tools/tool_launch_test.dart test/ui/pages/scraper/scrape_review_naming_test.dart test/ui/pages/games/batch_import_duplicate_path_test.dart

# 2. Windows 原生：五入口矩阵与 1200x700 大字号键盘可访问性
flutter test --no-pub -d windows integration_test/five_scrape_entries_windows_test.dart

# 3. Windows 原生：工具启动、退出码、重入互斥与无按钮卡面
flutter test --no-pub -d windows integration_test/tool_launch_windows_test.dart

# 4. 文档站构建校验
npm run docs:build
```

完整逐项凭据与历史轮次记录见 [kubai-ui-implementation-handoff-2026-11-26.md](../reviews/kubai-ui-implementation-handoff-2026-11-26.md) 与 [kubai-ui-implementation-plan-2026-11-26.md](../reviews/kubai-ui-implementation-plan-2026-11-26.md)。
