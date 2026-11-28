# 手动排障工具

这些工具用于主动检查本地样本或指定站点，自动回归位于 `test/` 和 `integration_test/`。请从仓库根目录运行。网络响应可能包含个人内容，结果保存在本地 `build/manual-output/`，分享前先脱敏。

## 页面抓取

`filter_test.dart`、`full_content_test.dart` 和 `live_url_test.dart` 从当前进程读取 `HGM_SCRAPE_URL` 和可选的 `HGM_SCRAPE_COOKIE`；未指定 URL 会退出。凭据请通过本地进程环境提供，不写入脚本或命令历史。

```powershell
dart run tools/manual/filter_test.dart
dart run tools/manual/full_content_test.dart
dart run tools/manual/live_url_test.dart
```

## XPath 本地样本

样本放在已忽略的 `web/`，具体文件名由各脚本列出。包含本地业务内容的样本仅在本机使用。结果输出到 `build/manual-output/`。

```powershell
flutter test --concurrency=1 tools/manual/xpath_test.dart
flutter test --concurrency=1 tools/manual/xpath_parse_test.dart
```

Flutter/Dart 命令遵循项目的串行和沙箱外执行规则。持续回归使用匿名 fixture 与 `test/dynamic_xpath_test.dart` 等自动测试。

## 专栏接口

`bili_article_view.py`、`bili_web_search.py` 从 `HGM_BILI_COOKIE` 读取可选认证信息；需要 Python 和 `requests`。查询由使用者主动发起，输出 JSON 写到本地输出目录。`bili_ticket.py` 用于检查接口签名参数。

运行 Python 工具前核对目标与输入，避免把采集结果当作自动测试 fixture 直接提交。
