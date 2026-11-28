import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html_parser;

import '../../../core/utils/cloudflare_challenge.dart';
import '../../../core/utils/dynamic_page_detector.dart';
import '../../../core/utils/proxy_client.dart';
import '../../../scraper/html_parser.dart';
import '../../../scraper/parse_utils.dart';
import '../../../scraper/xpath_evaluator.dart';
import '../../theme/app_theme.dart';
import '../../widgets/cloudflare_browser_dialog.dart';

class XpathConfigDialog extends StatefulWidget {
  final Map<String, String>? initialConfig;
  final void Function(Map<String, String>) onSave;

  const XpathConfigDialog(
      {super.key, this.initialConfig, required this.onSave});

  @override
  State<XpathConfigDialog> createState() => _XpathConfigDialogState();
}

class _XpathConfigDialogState extends State<XpathConfigDialog> {
  late final TextEditingController _domainController;
  late final TextEditingController _nameController;
  late final TextEditingController _cookieController;
  late final TextEditingController _userAgentController;
  late final TextEditingController _previewUrlController;
  late final Map<String, TextEditingController> _fieldControllers;
  bool _isTestingParser = false;
  _XpathPreviewResult? _previewResult;

  static const _fieldDefs = [
    MapEntry('title', '标题 XPath *'),
    MapEntry('description', '内容/介绍 XPath'),
    MapEntry('images', '图片 XPath (/@src)'),
    MapEntry('downloadLinks', '下载链接区域 XPath'),
    MapEntry('tags', '标签 XPath'),
    MapEntry('signUnzipCode', '签名/解压码区域 XPath'),
    MapEntry('version', '版本 XPath'),
    MapEntry('changelog', '更新日志 XPath'),
    MapEntry('features', '游戏特点 XPath'),
  ];

  @override
  void initState() {
    super.initState();
    final cfg = widget.initialConfig ?? {};
    _domainController = TextEditingController(text: cfg['domain'] ?? '');
    _nameController = TextEditingController(text: cfg['name'] ?? '');
    _cookieController = TextEditingController(text: cfg['cookie'] ?? '');
    _userAgentController = TextEditingController(text: cfg['userAgent'] ?? '');
    _previewUrlController = TextEditingController();
    _fieldControllers = {
      for (final def in _fieldDefs)
        def.key: TextEditingController(text: cfg[def.key] ?? ''),
    };
  }

  @override
  void dispose() {
    _domainController.dispose();
    _nameController.dispose();
    _cookieController.dispose();
    _userAgentController.dispose();
    _previewUrlController.dispose();
    for (final c in _fieldControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final domain = _domainController.text.trim();
    if (domain.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请填写域名',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }
    final titleXpath = _fieldControllers['title']!.text.trim();
    if (titleXpath.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请填写标题 XPath',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }

    final xpathError = _validateXpaths();
    if (xpathError != null) {
      AppTheme.showGlassToast(
        context,
        message: xpathError,
        icon: Icons.error_outline,
        iconColor: AppTheme.errorColor,
      );
      return;
    }

    final config = _buildCurrentConfig(domain);
    if (config == null) return;

    widget.onSave(config);
    Navigator.of(context).pop();
  }

  Map<String, String>? _buildCurrentConfig([String? domainOverride]) {
    final domain = domainOverride ?? _domainController.text.trim();
    if (domain.isEmpty) return null;
    final config = <String, String>{
      'domain': domain,
      'name': _nameController.text.trim(),
    };
    for (final def in _fieldDefs) {
      final val = _fieldControllers[def.key]!.text.trim();
      if (val.isNotEmpty) {
        config[def.key] = val;
      }
    }

    final cookieVal = _cookieController.text.trim();
    if (cookieVal.isNotEmpty) {
      config['cookie'] = cookieVal;
    }

    final userAgentVal = _userAgentController.text.trim();
    if (userAgentVal.isNotEmpty) {
      config['userAgent'] = userAgentVal;
    }
    return config;
  }

  String? _validateXpaths() {
    final invalidField = XPathEvaluator.validateFields([
      for (final def in _fieldDefs)
        MapEntry(
          def.value.replaceAll(' XPath', ''),
          _fieldControllers[def.key]!.text,
        ),
    ]);
    return invalidField == null
        ? null
        : '${invalidField.field}语法错误：${invalidField.error.reason}。请修正后重试。';
  }

  Future<void> _testParser() async {
    var testUrl = _previewUrlController.text.trim();
    if (testUrl.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请填写测试 URL',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }
    if (!testUrl.startsWith('http://') && !testUrl.startsWith('https://')) {
      testUrl = 'https://$testUrl';
    }
    final uri = Uri.tryParse(testUrl);
    if (uri == null || uri.host.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '测试 URL 格式不正确',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }
    if (_fieldControllers['title']!.text.trim().isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请填写标题 XPath',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }

    final xpathError = _validateXpaths();
    if (xpathError != null) {
      setState(() {
        _previewResult = _XpathPreviewResult(
          elapsedMs: 0,
          error: xpathError,
        );
      });
      return;
    }

    setState(() {
      _isTestingParser = true;
      _previewResult = null;
    });

    final stopwatch = Stopwatch()..start();
    final client = await createProxyClientFromPrefs(domain: uri.host);
    try {
      final headers = await buildScrapeHeaders(
        testUrl,
        userAgentOverride: _userAgentController.text.trim(),
        cookieOverride: _cookieController.text.trim(),
      );
      final response = await httpGetWithRetry(
        uri,
        headers: headers,
        maxRetries: 0,
        client: client,
      );

      if (response.statusCode != 200) {
        if (isCloudflareChallengeResponse(response.statusCode, response.body)) {
          if (!mounted) return;
          final browserResult = await resolveCloudflareBrowserPage(
            context: context,
            url: testUrl,
            headers: headers,
            isHtmlReady: (html) =>
                _parsePreviewInfo(testUrl: testUrl, html: html)
                    ?.title
                    ?.trim()
                    .isNotEmpty ==
                true,
          );
          stopwatch.stop();
          if (browserResult == null) {
            if (!mounted) return;
            setState(() {
              _previewResult = _XpathPreviewResult(
                statusCode: response.statusCode,
                elapsedMs: stopwatch.elapsedMilliseconds,
                error: 'Cloudflare 验证未完成：已取消内置浏览器验证',
              );
            });
            return;
          }
          _parsePreviewHtml(
            testUrl: browserResult.finalUrl,
            html: browserResult.html,
            statusCode: response.statusCode,
            elapsedMs: stopwatch.elapsedMilliseconds,
            usedBrowserMode: true,
            usedSilentBrowserMode: browserResult.usedSilentMode,
          );
          return;
        }
        stopwatch.stop();
        if (!mounted) return;
        setState(() {
          _previewResult = _XpathPreviewResult(
            statusCode: response.statusCode,
            elapsedMs: stopwatch.elapsedMilliseconds,
            error: _buildRequestError(response.statusCode, response.body),
          );
        });
        return;
      }

      final initialInfo =
          _parsePreviewInfo(testUrl: testUrl, html: response.body);
      final titleAvailable = initialInfo?.title?.trim().isNotEmpty == true;
      if (!titleAvailable || looksLikeClientRenderedPage(response.body)) {
        if (!mounted) return;
        final browserResult = await resolveCloudflareBrowserPage(
          context: context,
          url: testUrl,
          headers: headers,
          isHtmlReady: (html) =>
              _parsePreviewInfo(testUrl: testUrl, html: html)
                  ?.title
                  ?.trim()
                  .isNotEmpty ==
              true,
        );
        stopwatch.stop();
        if (browserResult == null) {
          _parsePreviewHtml(
            testUrl: testUrl,
            html: response.body,
            statusCode: response.statusCode,
            elapsedMs: stopwatch.elapsedMilliseconds,
          );
          return;
        }
        _parsePreviewHtml(
          testUrl: browserResult.finalUrl,
          html: browserResult.html,
          statusCode: response.statusCode,
          elapsedMs: stopwatch.elapsedMilliseconds,
          usedBrowserMode: true,
          usedSilentBrowserMode: browserResult.usedSilentMode,
        );
        return;
      }

      stopwatch.stop();
      _parsePreviewHtml(
        testUrl: testUrl,
        html: response.body,
        statusCode: response.statusCode,
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    } catch (e) {
      stopwatch.stop();
      if (!mounted) return;
      setState(() {
        _previewResult = _XpathPreviewResult(
          elapsedMs: stopwatch.elapsedMilliseconds,
          error: '测试失败：$e',
        );
      });
    } finally {
      client.close();
      if (mounted) {
        setState(() => _isTestingParser = false);
      }
    }
  }

  GameInfo? _parsePreviewInfo({
    required String testUrl,
    required String html,
  }) {
    final uri = Uri.tryParse(testUrl);
    final config = _buildCurrentConfig(_domainController.text.trim().isEmpty
        ? uri?.host
        : _domainController.text.trim());
    if (config == null) return null;
    final xpathMap = {
      for (final def in _fieldDefs)
        if ((config[def.key] ?? '').isNotEmpty) def.key: config[def.key]!,
    };
    final parser =
        XpathParser(config['domain']!, xpathMap, cookie: config['cookie']);
    return parser.parseGameInfo(html_parser.parse(html), testUrl);
  }

  void _parsePreviewHtml({
    required String testUrl,
    required String html,
    required int statusCode,
    required int elapsedMs,
    bool usedBrowserMode = false,
    bool usedSilentBrowserMode = false,
  }) {
    final info = _parsePreviewInfo(testUrl: testUrl, html: html);

    if (!mounted) return;
    setState(() {
      _previewResult = _XpathPreviewResult(
        statusCode: statusCode,
        elapsedMs: elapsedMs,
        usedBrowserMode: usedBrowserMode,
        usedSilentBrowserMode: usedSilentBrowserMode,
        title: info?.title,
        version: info?.version,
        summary: _buildDescriptionSummary(info?.description),
        descriptionLength: info?.description?.length ?? 0,
        descriptionHtmlLength: info?.descriptionHtml?.length ?? 0,
        imageCount: info?.screenshots.length ?? 0,
        downloadCount: info?.downloads.length ?? 0,
        tagCount: info?.tags.length ?? 0,
        error: info == null ? '解析失败：未提取到标题或页面结构不匹配' : null,
      );
    });
  }

  String _buildDescriptionSummary(String? description) {
    final text = (description ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.length <= 200) return text;
    return text.substring(0, 200);
  }

  String _buildRequestError(int statusCode, String body) {
    if (isCloudflareChallengeResponse(statusCode, body)) {
      return '请求失败：HTTP 403。站点返回 Cloudflare 浏览器验证页面，可使用内置浏览器完成验证后再解析。';
    }
    return '请求失败：HTTP $statusCode';
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialConfig != null;
    return Padding(
      padding: const EdgeInsets.all(GlassConstants.spacingDialog),
      child: SizedBox(
        width: 720,
        height: 680,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.code_outlined,
                    color: AppTheme.getPrimaryColor(context),
                    size: GlassConstants.iconSection),
                const SizedBox(width: GlassConstants.spacingCompact),
                Text(
                  isEdit ? '编辑解析器配置' : '添加解析器配置',
                  style: TextStyle(
                    fontSize: GlassConstants.fontHeading,
                    fontWeight: AppTypography.bold,
                    color: AppTheme.getTextPrimary(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            Text(
              '填写站点域名和各字段的 XPath 表达式。带 * 的为必填项。',
              style: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.6),
                fontSize: GlassConstants.fontSmall,
              ),
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            _buildPreviewSection(),
            const SizedBox(height: GlassConstants.spacingMedium),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildTextField(
                        '域名 *', _domainController, '例如: newgameforum.com'),
                    const SizedBox(height: GlassConstants.spacingCompact),
                    _buildTextField('站点名称', _nameController, '例如: 新游戏论坛 (可选)'),
                    const SizedBox(height: GlassConstants.spacingCompact),
                    _buildTextField(
                        'Cookie (可选)', _cookieController, '粘贴浏览器 Cookie，刮削时携带'),
                    const SizedBox(height: GlassConstants.spacingCompact),
                    _buildTextField('User-Agent (可选)', _userAgentController,
                        '为空时使用默认浏览器 User-Agent'),
                    const SizedBox(height: GlassConstants.spacingMedium),
                    ..._fieldDefs.map((def) => Padding(
                          padding: const EdgeInsets.only(
                              bottom: GlassConstants.spacingCompact),
                          child: _buildTextField(def.value,
                              _fieldControllers[def.key]!, 'XPath 表达式'),
                        )),
                  ],
                ),
              ),
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                const SizedBox(width: GlassConstants.spacingCompact),
                ElevatedButton(
                  onPressed: _save,
                  style: AppButtonStyles.tinted(context),
                  child: Text(isEdit ? '保存' : '添加'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField(
      String label, TextEditingController controller, String hint) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                color: AppTheme.getTextPrimary(context),
                fontSize: GlassConstants.fontBody,
                fontWeight: AppTypography.medium)),
        const SizedBox(height: GlassConstants.spacingTight),
        TextField(
          controller: controller,
          style: TextStyle(
              fontSize: GlassConstants.fontSmall,
              color: AppTheme.getTextPrimary(context)),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.4),
                fontSize: GlassConstants.fontCaption),
            filled: true,
            fillColor: AppTheme.getInputFillColor(context),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              borderSide: BorderSide(
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.2)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              borderSide: BorderSide(
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.2)),
            ),
            contentPadding: const EdgeInsets.symmetric(
                horizontal: GlassConstants.spacingMedium,
                vertical: GlassConstants.spacingInline),
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewSection() {
    return Container(
      padding: const EdgeInsets.all(GlassConstants.spacingControl),
      decoration: BoxDecoration(
        color: AppTheme.getInputFillColor(context),
        borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
        border: Border.all(
          color: AppTheme.getBorderColor(context).withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.preview_outlined,
                  size: GlassConstants.iconSmall,
                  color: AppTheme.getPrimaryColor(context)),
              const SizedBox(width: GlassConstants.spacingSmall),
              Text(
                '实时预览',
                style: TextStyle(
                  color: AppTheme.getTextPrimary(context),
                  fontSize: GlassConstants.fontBody,
                  fontWeight: AppTypography.semibold,
                ),
              ),
            ],
          ),
          const SizedBox(height: GlassConstants.spacingInline),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _previewUrlController,
                  enabled: !_isTestingParser,
                  style: TextStyle(
                      fontSize: GlassConstants.fontSmall,
                      color: AppTheme.getTextPrimary(context)),
                  decoration: InputDecoration(
                    hintText: '输入测试页面 URL',
                    hintStyle: TextStyle(
                      color: AppTheme.getTextSecondary(context)
                          .withValues(alpha: 0.4),
                      fontSize: GlassConstants.fontCaption,
                    ),
                    filled: true,
                    fillColor: AppTheme.getSurfaceColor(context)
                        .withValues(alpha: 0.35),
                    border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusMedium),
                      borderSide: BorderSide(
                        color: AppTheme.getBorderColor(context)
                            .withValues(alpha: 0.3),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusMedium),
                      borderSide: BorderSide(
                        color: AppTheme.getBorderColor(context)
                            .withValues(alpha: 0.3),
                      ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: GlassConstants.spacingControl,
                        vertical: GlassConstants.spacingInline),
                  ),
                ),
              ),
              const SizedBox(width: GlassConstants.spacingInline),
              ElevatedButton.icon(
                onPressed: _isTestingParser ? null : _testParser,
                icon: _isTestingParser
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: AppProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.getPrimaryColor(context),
                        ),
                      )
                    : const Icon(Icons.play_arrow_outlined,
                        size: GlassConstants.iconSmall),
                label: Text(_isTestingParser ? '测试中' : '测试解析'),
                style: AppButtonStyles.tinted(context),
              ),
            ],
          ),
          if (_previewResult != null) ...[
            const SizedBox(height: GlassConstants.spacingCompact),
            _buildPreviewResult(_previewResult!),
          ],
        ],
      ),
    );
  }

  Widget _buildPreviewResult(_XpathPreviewResult result) {
    final hasError = result.error != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(GlassConstants.spacingCompact),
      decoration: BoxDecoration(
        color: AppTheme.getSurfaceColor(context).withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(GlassConstants.radiusSmall),
        border: Border.all(
          color: (hasError ? AppTheme.errorColor : AppTheme.successColor)
              .withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPreviewLine(
              '状态',
              [
                if (result.statusCode != null) 'HTTP ${result.statusCode}',
                if (result.usedBrowserMode)
                  result.usedSilentBrowserMode ? '内置浏览器静默' : '内置浏览器',
                '${result.elapsedMs}ms',
              ].join(' / '),
              valueColor:
                  hasError ? AppTheme.errorColor : AppTheme.successColor),
          if (result.error != null)
            _buildPreviewLine('错误', result.error!,
                valueColor: AppTheme.errorColor),
          if (result.error == null) ...[
            _buildPreviewLine('标题', result.title ?? '未提取'),
            _buildPreviewLine('版本', result.version ?? '未提取'),
            _buildPreviewLine('简介摘要(200字)',
                result.summary.isNotEmpty ? result.summary : '未提取'),
            _buildPreviewLine('简介长度', '${result.descriptionLength} 字'),
            _buildPreviewLine('HTML简介长度', '${result.descriptionHtmlLength} 字'),
            _buildPreviewLine('图片数', '${result.imageCount}'),
            _buildPreviewLine('下载链接数', '${result.downloadCount}'),
            _buildPreviewLine('标签数', '${result.tagCount}'),
          ],
        ],
      ),
    );
  }

  Widget _buildPreviewLine(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: GlassConstants.spacingTrim),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.8),
                fontSize: GlassConstants.fontSmall,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                color: valueColor ?? AppTheme.getTextPrimary(context),
                fontSize: GlassConstants.fontSmall,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _XpathPreviewResult {
  final int? statusCode;
  final int elapsedMs;
  final String? title;
  final String? version;
  final String summary;
  final int descriptionLength;
  final int descriptionHtmlLength;
  final int imageCount;
  final int downloadCount;
  final int tagCount;
  final String? error;
  final bool usedBrowserMode;
  final bool usedSilentBrowserMode;

  const _XpathPreviewResult({
    this.statusCode,
    required this.elapsedMs,
    this.title,
    this.version,
    this.summary = '',
    this.descriptionLength = 0,
    this.descriptionHtmlLength = 0,
    this.imageCount = 0,
    this.downloadCount = 0,
    this.tagCount = 0,
    this.error,
    this.usedBrowserMode = false,
    this.usedSilentBrowserMode = false,
  });
}
