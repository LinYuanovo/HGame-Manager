import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import '../../../core/models/models.dart';
import '../../../core/models/scrape_review_item.dart';
import '../../../core/providers/providers.dart';
import '../../../core/providers/scrape_review_provider.dart';
import '../../../core/utils/cloudflare_challenge.dart';
import '../../../core/utils/dynamic_page_detector.dart';
import '../../../core/utils/forum_domain_utils.dart';
import '../../../core/utils/game_data_paths.dart';
import '../../../core/utils/game_path_utils.dart';
import '../../../core/utils/proxy_client.dart';
import '../../../scraper/html_parser.dart';
import '../../../scraper/parse_utils.dart';
import '../../../core/services/scrape_apply_service.dart';
import '../../../core/services/dlsite_service.dart';
import '../../../core/services/vikacg_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/cloudflare_browser_dialog.dart';
import '../settings/settings_page.dart';
import 'scrape_review_dialog.dart';

class ScraperLibraryScanResult {
  final List<Game> games;
  final int skippedScraped;
  final bool failed;

  const ScraperLibraryScanResult({
    this.games = const [],
    this.skippedScraped = 0,
    this.failed = false,
  });
}

class ScraperPage extends ConsumerStatefulWidget {
  const ScraperPage(
      {super.key, this.scanLibrary, this.active = true, this.onShowResults});

  final bool active;
  final VoidCallback? onShowResults;

  @visibleForTesting
  final Future<ScraperLibraryScanResult> Function(
          String libraryPath, List<String> ignoreFolders, bool includeScraped)?
      scanLibrary;

  @override
  ConsumerState<ScraperPage> createState() => _ScraperPageState();
}

class _ScrapeStats {
  int total = 0;
  int pending = 0;
  int success = 0;
  int failed = 0;

  double get successRate => total > 0 ? (success / total) * 100 : 0;
}

class _GameScrapeItem {
  Game game;
  double progress;
  String status;
  String? error;
  ScrapeReviewItem? review;
  final List<String> translationNotices = [];

  _GameScrapeItem({
    required this.game,
    this.progress = 0,
    this.status = '待处理',
    this.error,
  });
}

class _ScraperPageState extends ConsumerState<ScraperPage> {
  final _scraper = HtmlScraper();
  final _vikAcgService = VikAcgService();
  final ScrollController _logScrollController = ScrollController();
  final ScrollController _taskScrollController = ScrollController();
  _GameScrapeItem? _locatedFailure;
  Timer? _failureEmphasis;
  bool _followLog = true;
  bool _isProcessing = false;
  bool _cancelRequested = false;
  bool _reviewOpen = false;
  String _processStatus = '空闲';
  final List<String> _logs = [];
  final _ScrapeStats _stats = _ScrapeStats();
  final List<_GameScrapeItem> _gameItems = [];
  int _threadCount = 3;
  Future<void> _browserFallbackTail = Future.value();
  bool _logScrollScheduled = false;
  bool _includeScraped = false;
  int _skippedScraped = 0;
  bool _hasScanned = false;
  bool _scanFailed = false;
  bool _missingLibrary = false;
  bool _lastScanIncludedScraped = false;
  Completer<void>? _foregroundWait;
  VoidCallback? _pendingNotice;
  VoidCallback? _dismissNotice;

  bool get _canPresent =>
      mounted && widget.active && (ModalRoute.isCurrentOf(context) ?? true);

  void _notifyResult(String message, {bool warning = false}) {
    if (!mounted) return;
    if (ModalRoute.isCurrentOf(context) == false) {
      _pendingNotice = () => _notifyResult(message, warning: warning);
      return;
    }
    _dismissNotice?.call();
    _dismissNotice = AppTheme.showGlassToast(context,
        message: message,
        iconColor: warning ? AppTheme.warningColor : AppTheme.successColor,
        actionLabel: '查看结果',
        onAction: widget.onShowResults);
  }

  Future<bool> _waitForForeground(String reason) async {
    while (mounted && !_cancelRequested && !_canPresent) {
      if (_foregroundWait == null) {
        _foregroundWait = Completer<void>();
        _notifyResult(reason, warning: true);
      }
      await _foregroundWait!.future;
    }
    return mounted && !_cancelRequested;
  }

  void _resumeForegroundWait() {
    _foregroundWait?.complete();
    _foregroundWait = null;
  }

  @override
  void didUpdateWidget(covariant ScraperPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _scheduleLogScrollToBottom();
  }

  @override
  void dispose() {
    _cancelRequested = true;
    _resumeForegroundWait();
    _pendingNotice = null;
    _logScrollController.dispose();
    _taskScrollController.dispose();
    _failureEmphasis?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (ModalRoute.isCurrentOf(context) != false && _pendingNotice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final notify = _pendingNotice;
        _pendingNotice = null;
        notify?.call();
      });
    }
    if (_canPresent && _foregroundWait != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _canPresent) _resumeForegroundWait();
      });
    }
    return Row(
      children: [
        _buildControlPanel(),
        const SizedBox(width: GlassConstants.spacingMedium),
        Expanded(child: _buildRightPanel()),
      ],
    );
  }

  Widget _buildControlPanel() {
    return GlassContainer(
      key: const ValueKey('scraper-control-panel'),
      width: LayoutConstants.scraperControlPanelWidth,
      padding: const EdgeInsets.all(GlassConstants.spacingLarge),
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _buildControls()),
          SliverFillRemaining(
            hasScrollBody: false,
            child: Align(
                alignment: Alignment.bottomCenter, child: _buildStatsPanel()),
          ),
        ],
      ),
    );
  }

  Widget _buildControls() {
    final reviewItems = ref.watch(scrapeReviewItemsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Row(
          children: [
            Icon(Icons.cloud_download_outlined,
                color: AppTheme.getPrimaryColor(context),
                size: GlassConstants.iconSection),
            const SizedBox(width: GlassConstants.spacingCompact),
            ShaderMask(
              shaderCallback: (bounds) =>
                  AppTheme.getPrimaryGradient(context).createShader(bounds),
              child: const Text(
                '刮削中心',
                style: TextStyle(
                  color: AppTheme.lightForegroundColor,
                  fontSize: GlassConstants.fontSection,
                  fontWeight: AppTypography.bold,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: GlassConstants.spacingLarge),
        _buildProcessStatus(),
        const SizedBox(height: GlassConstants.spacingComfortable),
        _buildActionButton(
          key: const ValueKey('scraper-scan-button'),
          icon: Icons.search,
          label: '扫描游戏库',
          color: AppTheme.getPrimaryColor(context),
          isEnabled: !_isProcessing && !_reviewOpen,
          onPressed: _startScan,
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildActionButton(
          key: const ValueKey('scraper-scrape-button'),
          icon: Icons.description_outlined,
          label: '刮削元数据',
          color: AppTheme.successColor,
          isEnabled: !_isProcessing && !_reviewOpen && _gameItems.isNotEmpty,
          onPressed: _startScrape,
        ),
        if (reviewItems.isNotEmpty) ...[
          const SizedBox(height: GlassConstants.spacingCompact),
          _buildActionButton(
            key: const ValueKey('scraper-review-entry'),
            icon: Icons.fact_check_outlined,
            label: '确认刮削结果（${reviewItems.length}）',
            color: AppTheme.getPrimaryColor(context),
            isEnabled: !_isProcessing && !_reviewOpen,
            onPressed: _openReview,
          ),
        ],
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildThreadCountSelector(),
        const SizedBox(height: GlassConstants.spacingSmall),
        _buildIncludeScrapedToggle(),
        if (_isProcessing) ...[
          const SizedBox(height: GlassConstants.spacingCompact),
          _buildActionButton(
            icon: Icons.stop,
            label: '取消',
            color: AppTheme.errorColor,
            isEnabled: true,
            onPressed: _cancelProcess,
          ),
        ],
        const SizedBox(height: GlassConstants.spacingCompact),
      ],
    );
  }

  Widget _buildProcessStatus() {
    final isRunning = _isProcessing;
    return SizedBox(
      key: const ValueKey('scraper-process-status'),
      width: _controlSize.width,
      height: _controlSize.height,
      child: GlassContainer(
        padding: const EdgeInsets.symmetric(
            horizontal: GlassConstants.spacingCompact),
        color: isRunning
            ? AppTheme.successColor.withValues(alpha: 0.15)
            : AppTheme.getDisabledColor(context).withValues(alpha: 0.1),
        border: Border.all(
          color: isRunning
              ? AppTheme.successColor.withValues(alpha: 0.3)
              : AppTheme.getDisabledColor(context).withValues(alpha: 0.3),
        ),
        enableBlur: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (isRunning)
              const SizedBox(
                  width: GlassConstants.iconAction,
                  height: GlassConstants.iconAction,
                  child: AppProgressIndicator(
                      strokeWidth: 2, color: AppTheme.successColor))
            else
              Icon(
                isRunning ? Icons.sync : Icons.circle_outlined,
                size: GlassConstants.iconAction,
                color: isRunning
                    ? AppTheme.successColor
                    : AppTheme.getDisabledColor(context),
              ),
            const SizedBox(width: GlassConstants.spacingSmall),
            Flexible(
                child: Text(
              _processStatus,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isRunning
                    ? AppTheme.successColor
                    : AppTheme.getDisabledColor(context),
                fontSize: GlassConstants.fontControl,
                fontWeight: AppTypography.medium,
              ),
            )),
          ],
        ),
      ),
    );
  }

  Size get _controlSize {
    final extra =
        (MediaQuery.textScalerOf(context).scale(GlassConstants.fontControl) -
                GlassConstants.fontControl)
            .clamp(0.0, double.infinity);
    return Size(LayoutConstants.panelControlWidth + extra * 2,
        LayoutConstants.panelControlHeight + extra);
  }

  Widget _buildActionButton({
    Key? key,
    required IconData icon,
    required String label,
    required Color color,
    bool isEnabled = true,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      key: key,
      width: _controlSize.width,
      height: _controlSize.height,
      child: Tooltip(
        message: label,
        child: ElevatedButton.icon(
          onPressed: isEnabled ? onPressed : null,
          style: AppButtonStyles.tinted(context, color: color),
          icon: Icon(icon, size: GlassConstants.iconAction),
          label: Text(label),
        ),
      ),
    );
  }

  Widget _buildThreadCountSelector() {
    return SizedBox(
      key: const ValueKey('scraper-thread-selector'),
      width: _controlSize.width,
      height: _controlSize.height,
      child: GlassContainer(
        padding: const EdgeInsets.symmetric(
            horizontal: GlassConstants.spacingCompact),
        color: AppTheme.getGlassFillColor(context),
        border: Border.all(
            color: AppTheme.getBorderColor(context).withValues(alpha: 0.15)),
        enableBlur: false,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('线程数',
                style: TextStyle(
                    color: AppTheme.getTextSecondary(context),
                    fontSize: GlassConstants.fontBody,
                    fontWeight: AppTypography.medium)),
            Row(
              children: [
                _buildThreadButton(-1),
                const SizedBox(width: GlassConstants.spacingSmall),
                Text('$_threadCount',
                    style: TextStyle(
                        color: AppTheme.getPrimaryColor(context),
                        fontSize: GlassConstants.fontBodyLarge,
                        fontWeight: AppTypography.bold)),
                const SizedBox(width: GlassConstants.spacingSmall),
                _buildThreadButton(1),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThreadButton(int delta) {
    final next = (_threadCount + delta).clamp(1, 8);
    return AppMiniIconButton(
      icon: delta > 0 ? Icons.add : Icons.remove,
      tooltip: delta > 0 ? '增加线程数' : '减少线程数',
      color: AppTheme.getPrimaryColor(context),
      onTap: _isProcessing || next == _threadCount
          ? null
          : () => setState(() => _threadCount = next),
    );
  }

  Widget _buildIncludeScrapedToggle() {
    return SizedBox(
      key: const ValueKey('scraper-include-scraped'),
      width: _controlSize.width,
      child: InkWell(
        borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
        onTap: _isProcessing
            ? null
            : () => setState(() => _includeScraped = !_includeScraped),
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: GlassConstants.spacingTiny,
              vertical: GlassConstants.spacingMicro),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: GlassConstants.iconControl,
                height: GlassConstants.iconControl,
                child: Checkbox(
                  value: _includeScraped,
                  onChanged: _isProcessing
                      ? null
                      : (v) => setState(() => _includeScraped = v ?? false),
                ),
              ),
              const SizedBox(width: GlassConstants.spacingSmall),
              Flexible(
                  child: Tooltip(
                message: 'metadata.json 含 scraped_at 标识的游戏视为已刮削',
                child: Text(
                  '包含已刮削的游戏',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.getTextSecondary(context),
                    fontSize: GlassConstants.fontBody,
                    fontWeight: AppTypography.medium,
                  ),
                ),
              )),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatsPanel() {
    return SizedBox(
      width: LayoutConstants.scraperControlWidth,
      child: GlassContainer(
        padding: const EdgeInsets.all(GlassConstants.spacingMedium),
        color: AppTheme.getGlassFillColor(context),
        border: Border.all(
            color: AppTheme.getBorderColor(context).withValues(alpha: 0.15)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('统计信息',
                style: TextStyle(
                    color: AppTheme.getTextSecondary(context),
                    fontSize: GlassConstants.fontBody,
                    fontWeight: AppTypography.semibold)),
            const SizedBox(height: GlassConstants.spacingCompact),
            _StatRow(
                key: const ValueKey('scraper-stat-scanned'),
                label: '已扫描',
                value: '${_stats.total}',
                color: AppTheme.getTextPrimary(context)),
            const SizedBox(height: GlassConstants.spacingSmall),
            _StatRow(
                key: const ValueKey('scraper-stat-pending'),
                label: '待处理',
                value: '${_stats.pending}',
                color: AppTheme.warningOrange),
            const SizedBox(height: GlassConstants.spacingSmall),
            _StatRow(
                label: '已获取',
                value: '${_stats.success}',
                color: AppTheme.successColor),
            const SizedBox(height: GlassConstants.spacingSmall),
            _StatRow(
                label: '失败',
                value: '${_stats.failed}',
                color: AppTheme.errorColor),
            if (_stats.failed > 0)
              TextButton.icon(
                onPressed: _locateNextFailure,
                icon: const Icon(Icons.my_location,
                    size: GlassConstants.iconSmall),
                label: Text(_locatedFailure == null || _stats.failed == 1
                    ? '查看失败项'
                    : '下一项失败'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRightPanel() {
    return Column(
      children: [
        Expanded(
          flex: 4,
          child: _buildGameListPanel(),
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        Expanded(
          flex: 6,
          child: _buildLogPanel(),
        ),
      ],
    );
  }

  Widget _buildGameListPanel() {
    final failure = _locatedFailure;
    return GlassContainer(
      padding: const EdgeInsets.all(GlassConstants.spacingComfortable),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.list_alt_outlined,
                  color: AppTheme.getPrimaryColor(context),
                  size: GlassConstants.iconControl),
              const SizedBox(width: GlassConstants.spacingSmall),
              Text(
                '待刮削游戏',
                style: TextStyle(
                  color: AppTheme.getTextPrimary(context),
                  fontSize: GlassConstants.fontBodyLarge,
                  fontWeight: AppTypography.semibold,
                ),
              ),
              const Spacer(),
              Text(
                '共 ${_gameItems.length} 个',
                style: TextStyle(
                  color: AppTheme.getTextSecondary(context),
                  fontSize: GlassConstants.fontBody,
                ),
              ),
              if (_stats.total > 0) ...[
                const SizedBox(width: GlassConstants.spacingMedium),
                Text(
                  '成功率: ${_stats.successRate.toStringAsFixed(1)}%',
                  style: TextStyle(
                    color: AppTheme.successColor,
                    fontSize: GlassConstants.fontSmall,
                    fontWeight: AppTypography.medium,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: GlassConstants.spacingMedium),
          if (_isProcessing) ...[
            ClipRRect(
              borderRadius:
                  BorderRadius.circular(GlassConstants.radiusIndicator),
              child: AppLinearProgress(
                value: _gameItems.isEmpty
                    ? null
                    : _gameItems.where((i) => i.progress >= 1).length /
                        _gameItems.length,
                backgroundColor:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.1),
                valueColor:
                    AlwaysStoppedAnimation(AppTheme.getPrimaryColor(context)),
                minHeight: 6,
              ),
            ),
            const SizedBox(height: GlassConstants.spacingCompact),
          ],
          if (failure != null)
            Semantics(
                liveRegion: true,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('${failure.game.path} · ${failure.error}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppTheme.errorColor)),
                )),
          if (_scanFailed && _gameItems.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Row(children: [
                Expanded(
                    child: Text('部分游戏库扫描失败，已保留可刮削清单',
                        style: TextStyle(color: AppTheme.errorColor))),
                TextButton.icon(
                  key: const ValueKey('scraper-partial-scan-retry'),
                  onPressed: _startScan,
                  icon: const Icon(Icons.refresh),
                  label: const Text('重试扫描'),
                ),
              ]),
            ),
          Expanded(
            child: _isProcessing && _gameItems.isEmpty
                ? const AppSkeleton(label: '正在扫描游戏库')
                : _gameItems.isEmpty
                    ? _buildScanEmptyState()
                    : ListView.builder(
                        controller: _taskScrollController,
                        padding: EdgeInsets.zero,
                        prototypeItem: _taskRow(_gameItems.first),
                        itemCount: _gameItems.length,
                        itemBuilder: (_, index) => _taskRow(_gameItems[index]),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildScanEmptyState() {
    if (_scanFailed) {
      return EmptyStateWidget(
        icon: Icons.error_outline,
        message: '游戏库扫描失败',
        subMessage: '请检查目录权限或稍后重试',
        action: OutlinedButton.icon(
          key: const ValueKey('scraper-scan-retry'),
          onPressed: _startScan,
          icon: const Icon(Icons.refresh),
          label: const Text('重试扫描'),
        ),
      );
    }
    if (_missingLibrary) {
      return EmptyStateWidget(
        icon: Icons.folder_off_outlined,
        message: '尚未配置游戏库',
        subMessage: '请先在设置中添加游戏库目录',
        action: OutlinedButton.icon(
          key: const ValueKey('scraper-open-library-settings'),
          onPressed: () =>
              showSettingsDialog(context, ref, targetItem: '游戏库设置'),
          icon: const Icon(Icons.settings_outlined),
          label: const Text('配置游戏库'),
        ),
      );
    }
    if (!_hasScanned) {
      return const EmptyStateWidget(
        icon: Icons.manage_search,
        message: '尚未扫描游戏库',
        subMessage: '点击左侧“扫描游戏库”开始',
      );
    }
    if (_skippedScraped > 0 && !_lastScanIncludedScraped) {
      return EmptyStateWidget(
        icon: Icons.playlist_add_check_outlined,
        message: '发现的游戏均已刮削',
        subMessage: '勾选“包含已刮削的游戏”后重新扫描可再次刮削',
        action: OutlinedButton.icon(
          key: const ValueKey('scraper-rescan-include-scraped'),
          onPressed: _rescanIncludingScraped,
          icon: const Icon(Icons.refresh),
          label: const Text('包含已刮削并重新扫描'),
        ),
      );
    }
    return const EmptyStateWidget(
      icon: Icons.link_off_outlined,
      message: '未发现可刮削的来源',
      subMessage: '请检查游戏的来源链接后重新扫描',
    );
  }

  Future<void> _rescanIncludingScraped() async {
    setState(() => _includeScraped = true);
    await _startScan();
  }

  void _locateNextFailure() {
    final failed = _gameItems.where((item) => item.error != null).toList();
    if (failed.isEmpty) return;
    final previous =
        failed.indexWhere((item) => identical(item, _locatedFailure));
    final item = failed[(previous + 1) % failed.length];
    _failureEmphasis?.cancel();
    _failureEmphasis = Timer(const Duration(seconds: 1), () {
      if (mounted && identical(_locatedFailure, item)) setState(() {});
    });
    setState(() => _locatedFailure = item);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _locatedFailure != item ||
          !_taskScrollController.hasClients) return;
      final position = _taskScrollController.position;
      if (position.maxScrollExtent == 0) return;
      final rowHeight =
          (position.maxScrollExtent + position.viewportDimension) /
              _gameItems.length;
      final index = _gameItems.indexOf(item);
      final target =
          ((index + 0.5) * rowHeight - position.viewportDimension / 2)
              .clamp(0.0, position.maxScrollExtent);
      AppMotion.scrollTo(context, _taskScrollController, target);
    });
  }

  Widget _taskRow(_GameScrapeItem item) => AnimatedContainer(
        key: ValueKey('scraper-task-${item.game.path}'),
        duration: AppMotion.duration(context, AppMotion.fast),
        color: identical(_locatedFailure, item) &&
                (AppMotion.reduced(context) ||
                    (_failureEmphasis?.isActive ?? false))
            ? AppTheme.errorColor.withValues(alpha: 0.12)
            : Colors.transparent,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _buildGameListItem(item),
          Divider(
              height: 1,
              color: AppTheme.getBorderColor(context).withValues(alpha: 0.3)),
        ]),
      );

  Widget _buildGameListItem(_GameScrapeItem item) {
    final status = item.review?.status ?? item.status;
    final statusColor = item.error != null
        ? AppTheme.errorColor
        : switch (status) {
            '成功' || '已保存' => AppTheme.successColor,
            '失败' || '刮削失败' => AppTheme.errorColor,
            '刮削中' => AppTheme.getPrimaryColor(context),
            _ => AppTheme.getTextSecondary(context),
          };

    return Padding(
      padding: const EdgeInsets.symmetric(
          vertical: GlassConstants.spacingTight,
          horizontal: GlassConstants.spacingTiny),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.game.customTitle ??
                      ScrapeApplyService.stripVersionFromTitle(
                          item.game.title ?? path.basename(item.game.path),
                          item.game.version),
                  style: TextStyle(
                      fontSize: GlassConstants.fontBody,
                      fontWeight: AppTypography.semibold,
                      color: AppTheme.getTextPrimary(context)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: GlassConstants.spacingMicro),
                Text(
                  item.game.sourceUrl ?? '',
                  style: TextStyle(
                      fontSize: GlassConstants.fontCaption,
                      color: AppTheme.getTextSecondary(context)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: GlassConstants.spacingCompact),
              child: ClipRRect(
                borderRadius:
                    BorderRadius.circular(GlassConstants.radiusIndicator),
                child: AppLinearProgress(
                  value: item.progress,
                  backgroundColor:
                      AppTheme.getTextSecondary(context).withValues(alpha: 0.1),
                  valueColor: AlwaysStoppedAnimation(statusColor),
                  minHeight: 6,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 80,
            child: Center(
              child: AnimatedContainer(
                duration: AppMotion.duration(context, AppMotion.fast),
                curve: AppMotion.curve,
                padding: const EdgeInsets.symmetric(
                    horizontal: GlassConstants.spacingTight,
                    vertical: GlassConstants.spacingFine),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusControl),
                ),
                child: Text(
                  status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: GlassConstants.fontCaption,
                      color: statusColor,
                      fontWeight: AppTypography.medium),
                ),
              ),
            ),
          ),
          if (item.translationNotices.isNotEmpty)
            Tooltip(
              message: item.translationNotices.join('\n'),
              child: const Icon(Icons.translate, color: AppTheme.warningColor),
            ),
          SizedBox(
            width: 32,
            child: IconButton(
              icon: const Icon(Icons.edit_outlined,
                  size: GlassConstants.iconCompact),
              color: AppTheme.getTextSecondary(context),
              tooltip: '编辑来源',
              onPressed: _isProcessing ||
                      (item.review?.hasCandidate == true &&
                          item.review?.decision != ScrapeReviewDecision.discard)
                  ? null
                  : () => _editSourceUrl(item),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLogPanel() {
    return GlassContainer(
      padding: const EdgeInsets.all(GlassConstants.spacingComfortable),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.terminal_outlined,
                  color: AppTheme.getPrimaryColor(context),
                  size: GlassConstants.iconControl),
              const SizedBox(width: GlassConstants.spacingSmall),
              Text(
                '运行日志',
                style: TextStyle(
                  color: AppTheme.getTextPrimary(context),
                  fontSize: GlassConstants.fontBodyLarge,
                  fontWeight: AppTypography.semibold,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: _followLog ? '暂停跟随日志' : '跟随最新日志',
                isSelected: _followLog,
                icon: const Icon(Icons.vertical_align_bottom,
                    size: GlassConstants.iconSmall),
                onPressed: () {
                  setState(() => _followLog = !_followLog);
                  if (_followLog) _scheduleLogScrollToBottom();
                },
              ),
              TextButton.icon(
                onPressed: () => setState(() => _logs.clear()),
                icon: const Icon(Icons.delete_sweep,
                    size: GlassConstants.iconSmall),
                label: const Text('清空'),
                style: AppButtonStyles.muted(context),
              ),
            ],
          ),
          const SizedBox(height: GlassConstants.spacingCompact),
          Expanded(
            child: GlassContainer(
              color: AppTheme.getInputFillColor(context),
              border: Border.all(
                  color:
                      AppTheme.getBorderColor(context).withValues(alpha: 0.3)),
              enableBlur: false,
              padding: const EdgeInsets.all(GlassConstants.spacingCompact),
              child: _logs.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.nights_stay_outlined,
                              size: GlassConstants.iconHero,
                              color: AppTheme.getTextSecondary(context)
                                  .withValues(alpha: 0.25)),
                          const SizedBox(height: GlassConstants.spacingSmall),
                          Text('暂无日志',
                              style: TextStyle(
                                  color: AppTheme.getTextSecondary(context)
                                      .withValues(alpha: 0.4),
                                  fontSize: GlassConstants.fontBody)),
                        ],
                      ),
                    )
                  : NotificationListener<ScrollMetricsNotification>(
                      onNotification: (event) {
                        if (event.metrics.extentAfter > 1)
                          _scheduleLogScrollToBottom();
                        return false;
                      },
                      child: NotificationListener<UserScrollNotification>(
                          onNotification: (event) {
                            if (_followLog &&
                                event.direction == ScrollDirection.forward) {
                              setState(() => _followLog = false);
                            }
                            return false;
                          },
                          child: ListView.builder(
                            controller: _logScrollController,
                            itemCount: _logs.length,
                            itemBuilder: (_, i) {
                              final log = _logs[i];
                              final isError =
                                  log.contains('失败') || log.contains('错误');
                              final isSuccess =
                                  log.contains('成功') && !log.contains('失败');
                              return Padding(
                                padding: const EdgeInsets.only(
                                    bottom: GlassConstants.spacingHairline),
                                child: SelectableText(
                                  log,
                                  style: TextStyle(
                                    fontSize: GlassConstants.fontLog,
                                    color: isError
                                        ? AppTheme.errorColor
                                        : isSuccess
                                            ? AppTheme.successColor
                                            : AppTheme.getTextPrimary(context),
                                  ),
                                ),
                              );
                            },
                          ))),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _startScan() async {
    if (_isProcessing || _reviewOpen) return;
    setState(() {
      _cancelRequested = false;
      _isProcessing = true;
      _processStatus = '扫描中';
      _gameItems.clear();
      _locatedFailure = null;
      _stats.total = 0;
      _stats.pending = 0;
      _stats.success = 0;
      _stats.failed = 0;
      _logs.clear();
      _skippedScraped = 0;
      _scanFailed = false;
      _missingLibrary = false;
    });

    try {
      final prefs = ref.read(sharedPreferencesProvider);
      final rawLib = prefs.getString('library_path') ?? '';

      List<String> libraryPaths;
      if (rawLib.startsWith('[')) {
        try {
          libraryPaths = (jsonDecode(rawLib) as List)
              .whereType<String>()
              .where((s) => s.isNotEmpty)
              .toList();
        } catch (_) {
          libraryPaths = rawLib.isNotEmpty ? [rawLib] : [];
        }
      } else {
        libraryPaths = rawLib.isNotEmpty ? [rawLib] : [];
      }

      if (libraryPaths.isEmpty) {
        _addLog('错误: 未设置游戏库路径，请先在设置中配置');
        setState(() {
          _isProcessing = false;
          _processStatus = '空闲';
          _hasScanned = true;
          _missingLibrary = true;
        });
        return;
      }

      final scrapeIgnoreStr = prefs.getString('scrape_ignore_folders') ?? '';
      final scrapeIgnoreFolders =
          scrapeIgnoreStr.split(',').where((s) => s.trim().isNotEmpty).toList();

      if (scrapeIgnoreFolders.isNotEmpty) {
        _addLog('刮削忽略文件夹: ${scrapeIgnoreFolders.join(", ")}');
      }

      _addLog('开始扫描游戏库: ${libraryPaths.join(", ")}');

      final gamesToScrape = <Game>[];
      final includeScraped = _includeScraped;
      var scanFailed = false;
      for (final libraryPath in libraryPaths) {
        if (_cancelRequested || !mounted) break;
        final result = await (widget.scanLibrary ?? _scanForSourceUrlFiles)(
            libraryPath, scrapeIgnoreFolders, includeScraped);
        gamesToScrape.addAll(result.games);
        _skippedScraped += result.skippedScraped;
        scanFailed |= result.failed;
      }

      _addLog('========== 扫描完成 ==========');
      _addLog('共发现 ${gamesToScrape.length} 个有源URL的游戏可刮削');
      if (_skippedScraped > 0) {
        _addLog('已跳过 $_skippedScraped 个已刮削游戏'
            '${includeScraped ? '' : '（勾选"包含已刮削的游戏"可重新刮削）'}');
      }

      if (!mounted) return;
      setState(() {
        _gameItems.addAll(gamesToScrape.map((g) => _GameScrapeItem(game: g)));
        _stats.total = gamesToScrape.length;
        _stats.pending = gamesToScrape.length;
        _hasScanned = true;
        _scanFailed = scanFailed;
        _lastScanIncludedScraped = includeScraped;
        _processStatus = '空闲';
        _isProcessing = false;
      });
      if (!_canPresent) {
        _notifyResult(
            '${_cancelRequested ? '扫描已停止' : '扫描结束'}，发现 ${gamesToScrape.length} 项${scanFailed ? '，部分目录读取失败' : ''}',
            warning: scanFailed);
      }
    } catch (e) {
      _addLog('扫描失败: $e');
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _processStatus = '空闲';
          _hasScanned = true;
          _scanFailed = true;
        });
        if (!_canPresent) _notifyResult('扫描失败，请查看日志', warning: true);
      }
    }
  }

  Future<ScraperLibraryScanResult> _scanForSourceUrlFiles(
      String rootPath, List<String> ignoreFolders, bool includeScraped) async {
    final games = <Game>[];
    var skippedScraped = 0;
    var failed = false;
    final dir = Directory(rootPath);
    if (!await dir.exists()) {
      _addLog('扫描目录失败: $rootPath（目录不存在）');
      return const ScraperLibraryScanResult(failed: true);
    }

    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (_cancelRequested || !mounted) break;
        if (entity is Directory) {
          final folderName = path.basename(entity.path);

          if (ignoreFolders
              .any((ig) => ig.toLowerCase() == folderName.toLowerCase())) {
            _addLog('忽略文件夹: $folderName');
            continue;
          }
          if (folderName.toLowerCase() ==
              GameDataPaths.dataDirName.toLowerCase()) {
            continue;
          }

          final sourceUrlFile =
              await GameDataPaths.existingSourceUrlFile(entity.path);
          if (await sourceUrlFile.exists()) {
            if (!includeScraped &&
                await ScrapeApplyService.isGameScraped(entity.path)) {
              skippedScraped++;
              continue;
            }
            try {
              final sourceUrl = (await sourceUrlFile.readAsString()).trim();
              if (sourceUrl.isNotEmpty) {
                final existing = await ref
                    .read(gameRepositoryProvider)
                    .getStoredGameByPath(entity.path);
                var game =
                    existing ?? Game(path: entity.path, title: folderName);
                if (existing == null) {
                  final metadata =
                      await GameDataPaths.existingMetadataFile(entity.path);
                  if (await metadata.exists()) {
                    game = ScrapeApplyService.gameWithMetadata(
                        game,
                        jsonDecode(await metadata.readAsString())
                            as Map<String, dynamic>);
                  }
                }
                games.add(game.copyWith(sourceUrl: sourceUrl));
                _addLog('发现游戏: $folderName -> $sourceUrl');
              }
            } catch (e) {
              failed = true;
              _addLog('读取source_url.txt失败: ${entity.path} - $e');
            }
          } else {
            final nested = await _scanForSourceUrlFiles(
                entity.path, ignoreFolders, includeScraped);
            games.addAll(nested.games);
            skippedScraped += nested.skippedScraped;
            failed |= nested.failed;
          }
        }
      }
    } catch (e) {
      failed = true;
      _addLog('扫描目录失败: $rootPath - $e');
    }

    return ScraperLibraryScanResult(
        games: games, skippedScraped: skippedScraped, failed: failed);
  }

  Future<void> _startScrape() async {
    if (_isProcessing || _reviewOpen) return;
    final confirmationRequired = ref.read(scrapeReviewEnabledProvider);
    _cancelRequested = false;
    if (_gameItems.isEmpty) {
      _addLog('错误: 没有待刮削的游戏，请先扫描');
      return;
    }

    final pending = {
      for (final review in ref.read(scrapeReviewItemsProvider))
        if (review.recoveryRequired ||
            (!review.applied &&
                review.hasCandidate &&
                review.decision != ScrapeReviewDecision.discard))
          GamePathUtils.comparisonKey(review.game.path): review
    };
    bool hasPending = false;
    for (final item in _gameItems) {
      final saved = pending[GamePathUtils.comparisonKey(item.game.path)];
      if (saved != null) {
        hasPending = true;
        item.review = saved;
      }
    }
    List<ScrapeReviewItem> currentBatch() => _gameItems
        .map((item) => item.review)
        .whereType<ScrapeReviewItem>()
        .toList();
    if (hasPending) {
      final retryIndexes = <int>[
        for (var index = 0; index < _gameItems.length; index++)
          if (_gameItems[index].review == null ||
              (_gameItems[index].review!.hasCandidate == false &&
                  !_gameItems[index].review!.recoveryRequired &&
                  _gameItems[index].review!.decision !=
                      ScrapeReviewDecision.discard))
            index,
      ];
      if (retryIndexes.isNotEmpty) {
        setState(() {
          _isProcessing = true;
          _cancelRequested = false;
          _processStatus = '重试失败项';
          _stats.pending = retryIndexes.length;
          _stats.failed = 0;
        });
        try {
          await _scraper.ensureLoaded();
          for (final index in retryIndexes) {
            if (!mounted || _cancelRequested) break;
            await _scrapeSingleGame(index);
          }
        } finally {
          if (mounted) {
            setState(() {
              _isProcessing = false;
              _processStatus = '空闲';
            });
          }
        }
        await _finishBatch(confirmationRequired);
        return;
      }
      _addLog('已有待确认结果，请先完成本批确认');
      await _openReview(
          confirmationRequired: confirmationRequired,
          reviewItems: currentBatch());
      return;
    }

    setState(() {
      _cancelRequested = false;
      _isProcessing = true;
      _processStatus = '刮削中';
      _stats.pending = _gameItems.length;
      _stats.success = 0;
      _stats.failed = 0;
      _locatedFailure = null;
      for (final item in _gameItems) {
        item.progress = 0;
        item.status = '待处理';
        item.error = null;
        item.review = null;
        item.translationNotices.clear();
      }
    });

    _addLog(
        '========== 开始刮削 ${_gameItems.length} 个游戏 (线程数: $_threadCount) ==========');

    try {
      await _scraper.ensureLoaded();
      final queue = List.generate(_gameItems.length, (i) => i);
      Future<void> worker() async {
        while (mounted && !_cancelRequested && queue.isNotEmpty) {
          await _scrapeSingleGame(queue.removeAt(0));
        }
      }

      await Future.wait(List.generate(
          _threadCount.clamp(1, _gameItems.length), (_) => worker()));
      if (!mounted) return;
      _addLog(_cancelRequested
          ? '========== 抓取已停止 =========='
          : '========== 抓取完成 ==========');
      _addLog(
          '总计: ${_gameItems.length}, 已获取: ${_stats.success}, 失败: ${_stats.failed}');
    } catch (e) {
      _addLog('刮削出错: $e');
      if (mounted) _notifyResult('刮削出错，请查看日志', warning: true);
      return;
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _processStatus = '空闲';
        });
      }
    }
    await _finishBatch(confirmationRequired);
  }

  Future<void> _finishBatch(bool confirmationRequired) async {
    if (!mounted) return;
    final items = _gameItems
        .map((item) => item.review)
        .whereType<ScrapeReviewItem>()
        .toList();
    if (!_cancelRequested) {
      await _openReview(
          confirmationRequired: confirmationRequired, reviewItems: items);
    }
    if (!mounted || (_canPresent && !_cancelRequested)) return;
    final failed = items
        .where((item) =>
            !item.hasCandidate ||
            item.applyError != null ||
            item.recoveryRequired)
        .length;
    final saved = items.where((item) => item.applied).length;
    final pending = items
        .where((item) =>
            item.hasCandidate &&
            !item.applied &&
            item.applyError == null &&
            !item.recoveryRequired &&
            item.decision != ScrapeReviewDecision.discard)
        .length;
    _notifyResult(
        [
          _cancelRequested ? '刮削已停止' : '刮削完成',
          if (pending > 0) '$pending 项待确认',
          if (saved > 0) '已保存 $saved 项',
          if (failed > 0) '$failed 项失败',
        ].join('，'),
        warning: failed > 0 || _cancelRequested);
  }

  Future<void> _openReview(
      {bool confirmationRequired = true,
      List<ScrapeReviewItem>? reviewItems}) async {
    if (_isProcessing || _reviewOpen) return;
    final List<ScrapeReviewItem> items = reviewItems ??
        ref.read<List<ScrapeReviewItem>>(scrapeReviewItemsProvider);
    if (items.isEmpty) return;
    setState(() => _reviewOpen = true);
    try {
      await showScrapeReviewDialog(
        context: context,
        items: items,
        mode: ScrapeMode.scraperCenter,
        configs: ref.read(scrapeModeConfigsProvider),
        repository: ref.read(gameRepositoryProvider),
        tagRepository: ref.read(tagRepositoryProvider),
        confirmationRequired: confirmationRequired,
        canPresent: () => _canPresent,
        beforeImageCleanup: () => _waitForForeground('刮削需要确认旧配图，请返回处理'),
        onChanged: () {
          if (!mounted) return;
          ref.read(scrapeReviewItemsProvider.notifier).state =
              List.of(ref.read(scrapeReviewItemsProvider));
          ref.invalidate(allGamesProvider);
          ref.invalidate(favoriteGamesProvider);
          ref.invalidate(playedGamesProvider);
          ref.invalidate(allTagsProvider);
          ref.invalidate(allSeriesProvider);
          ref.invalidate(gamesByTagProvider);
          setState(() {
            for (final item in _gameItems) {
              if (item.review != null) item.game = item.review!.game;
            }
          });
        },
      );
    } finally {
      if (mounted) setState(() => _reviewOpen = false);
    }
  }

  void _storeReview(_GameScrapeItem item,
      {GameInfo? candidate, String? error}) {
    if (!mounted) return;
    final review = ScrapeReviewItem(
        game: item.game, candidate: candidate, fetchError: error);
    item.review = review;
    final previous = ref.read(scrapeReviewItemsProvider);
    for (final entry in previous) {
      if (path.equals(entry.game.path, item.game.path) &&
          (entry.recoveryRequired ||
              (!entry.applied &&
                  entry.hasCandidate &&
                  entry.decision != ScrapeReviewDecision.discard))) {
        item.review = entry;
        return;
      }
    }
    ref.read(scrapeReviewItemsProvider.notifier).state = [
      ...previous
          .where((entry) => !path.equals(entry.game.path, item.game.path)),
      review,
    ];
  }

  Future<CloudflareBrowserResult?> _showQueuedCloudflareBrowser(
    String url, {
    Map<String, String>? headers,
    bool Function(String html)? isHtmlReady,
  }) {
    final task = _browserFallbackTail.then((_) async {
      if (!await _waitForForeground('刮削需要打开站点验证，请返回处理') || !mounted) {
        return null;
      }
      return resolveCloudflareBrowserPage(
        context: context,
        url: url,
        headers: headers,
        isHtmlReady: isHtmlReady,
      );
    });
    _browserFallbackTail = task.then<void>((_) {}, onError: (_) {});
    return task;
  }

  Future<void> _scrapeSingleGame(int i) async {
    if (!mounted || _cancelRequested) return;
    final item = _gameItems[i];
    final game = item.game;

    setState(() {
      item.status = '刮削中';
      item.progress = 0.1;
    });

    _addLog(
        '[${i + 1}/${_gameItems.length}] 刮削: ${game.title ?? path.basename(game.path)}');
    _addLog('  URL: ${game.sourceUrl}');

    // 自定义域名替换：旧域名来源链接自动重写为已配置的论坛自定义域名
    try {
      final sourceUrl =
          await ForumDomainUtils.resolveWithCustomDomain(game.sourceUrl!);
      if (!mounted || _cancelRequested) return;
      if (sourceUrl != game.sourceUrl) {
        _addLog('  -> 已按自定义域名替换来源: $sourceUrl');
      }

      final parser = ParserRegistry.getParserForUrl(sourceUrl);
      _addLog(
          '  解析器: ${parser?.runtimeType.toString().replaceAll("Parser", "") ?? "无匹配"}');

      GameInfo? gameInfo;
      final isDlsite = DlsiteService.isDlsiteUrl(sourceUrl);
      final isSteam = sourceUrl.contains('steam');
      if (isDlsite) {
        final dlsiteService = ref.read(dlsiteServiceProvider);
        final id = dlsiteService.normalizeId(sourceUrl);
        if (id != null) {
          gameInfo = await dlsiteService.fetchById(id);
        }
      } else if (await VikAcgService.supportsUrl(sourceUrl)) {
        gameInfo = await _vikAcgService.fetchByUrl(sourceUrl);
        if (gameInfo != null) _addLog('  -> 维咔 API 获取成功');
      }
      http.Response? response;
      Map<String, String> headers = {};
      if (gameInfo == null && !isDlsite) {
        final client =
            await createProxyClientFromPrefs(domain: Uri.parse(sourceUrl).host);
        try {
          headers = await buildScrapeHeaders(sourceUrl);
          response = await httpGetWithRetry(Uri.parse(sourceUrl),
              headers: headers, client: client);
        } finally {
          client.close();
        }
      }
      String? html = response?.statusCode == 200 ? response?.body : null;
      if (html == null &&
          !isDlsite &&
          !isSteam &&
          response != null &&
          isCloudflareChallengeResponse(response.statusCode, response.body)) {
        _addLog('  -> 遇到 Cloudflare 403，尝试内置浏览器静默加载...');
        final browserResult = await _showQueuedCloudflareBrowser(
          sourceUrl,
          headers: headers,
          isHtmlReady: parser is XpathParser
              ? (renderedHtml) =>
                  _scraper
                      .scrapeGameInfo(renderedHtml, sourceUrl)
                      ?.title
                      ?.trim()
                      .isNotEmpty ==
                  true
              : null,
        );
        html = browserResult?.html;
        if (html != null) {
          _addLog(browserResult!.usedSilentMode
              ? '  -> 已使用内置浏览器静默页面继续解析'
              : '  -> 已使用内置浏览器页面继续解析');
        } else {
          _addLog('  -> 内置浏览器验证已取消');
        }
      }

      if (html != null || gameInfo != null) {
        if (gameInfo == null && isSteam) {
          final steamService = ref.read(steamServiceProvider);
          final appidMatch = RegExp(r'/app/(\d+)').firstMatch(sourceUrl);
          if (appidMatch != null) {
            final id = appidMatch.group(1)!;
            final steamInfo = await steamService.fetchById(id);
            if (steamInfo != null) {
              gameInfo = GameInfo(
                title: steamInfo.title,
                description: steamInfo.description,
                tags: steamInfo.tags,
                screenshots: steamInfo.screenshots,
                sourceUrl: steamInfo.sourceUrl,
                maker: steamInfo.developers.isNotEmpty
                    ? steamInfo.developers.join(', ')
                    : null,
              );
            }
          }
        } else if (gameInfo == null) {
          // API 不可用时继续使用原有 HTML 解析兜底。
          gameInfo = _scraper.scrapeGameInfo(html!, sourceUrl);
          final hasTitle = gameInfo?.title?.trim().isNotEmpty == true;
          if (parser is XpathParser &&
              (!hasTitle || looksLikeClientRenderedPage(html))) {
            _addLog('  -> XPath 未提取到标题，尝试内置浏览器渲染页面...');
            final browserResult = await _showQueuedCloudflareBrowser(
              sourceUrl,
              headers: headers,
              isHtmlReady: (renderedHtml) =>
                  _scraper
                      .scrapeGameInfo(renderedHtml, sourceUrl)
                      ?.title
                      ?.trim()
                      .isNotEmpty ==
                  true,
            );
            if (browserResult != null) {
              _addLog(browserResult.usedSilentMode
                  ? '  -> 已使用内置浏览器静默页面重新解析'
                  : '  -> 已使用内置浏览器页面重新解析');
              gameInfo = _scraper.scrapeGameInfo(
                  browserResult.html, browserResult.finalUrl);
            } else {
              _addLog('  -> 内置浏览器渲染已取消或超时');
            }
          }
        }
        if (gameInfo?.title?.trim().isNotEmpty == true) {
          gameInfo!.sourceUrl = sourceUrl;
          _storeReview(item, candidate: gameInfo);
          _addLog('  -> 待确认: ${gameInfo.title}');
          if (gameInfo.isDlsiteUserOnly) {
            _addLog('  -> ${GameInfo.dlsiteUserOnlyNotice}');
          }
          if (mounted) {
            setState(() {
              item.progress = 1.0;
              item.status = '待确认';
              _stats.success++;
              _stats.pending--;
            });
          }
        } else {
          _addLog('  -> 无匹配的解析器 (HTML已获取但无法解析)');
          _storeReview(item, error: '未能从来源页面提取游戏标题，请检查来源链接');
          if (mounted) {
            setState(() {
              item.progress = 1.0;
              item.status = '无解析器';
              item.error = '已获取页面，但没有匹配的解析器';
              _stats.failed++;
              _stats.pending--;
            });
          }
        }
      } else {
        _addLog(isDlsite
            ? '  -> DLsite 未取得可保存资料'
            : '  -> HTTP ${response?.statusCode ?? 'API无结果'}');
        _storeReview(item,
            error: isDlsite
                ? 'DLsite 获取资料失败，请检查网络或稍后重试'
                : '来源访问失败：HTTP ${response?.statusCode ?? '无结果'}');
        if (mounted) {
          setState(() {
            item.progress = 1.0;
            item.status =
                isDlsite ? '获取失败' : 'HTTP${response?.statusCode ?? '失败'}';
            item.error = response == null
                ? '来源未返回可用结果'
                : '来源返回 HTTP ${response.statusCode}';
            _stats.failed++;
            _stats.pending--;
          });
        }
      }
    } catch (e) {
      _addLog('  -> 失败: $e');
      _storeReview(item, error: e.toString());
      if (mounted) {
        setState(() {
          item.progress = 1.0;
          item.status = '失败';
          item.error = e.toString();
          _stats.failed++;
          _stats.pending--;
        });
      }
    }
  }

  void _cancelProcess() {
    _cancelRequested = true;
    _resumeForegroundWait();
    ref.read(scanCancelProvider.notifier).state = true;
    setState(() {
      _processStatus = '正在停止';
    });
    _addLog('正在停止，已发出的请求完成后可确认取得的结果');
  }

  Future<void> _editSourceUrl(_GameScrapeItem item) async {
    final newUrl = await showGlassDialog<String>(
      context: context,
      child: StatefulBuilder(
        builder: (context, setDialogState) {
          final controller =
              TextEditingController(text: item.game.sourceUrl ?? '');
          return SizedBox(
            width: GlassConstants.dialogWidth,
            child: Padding(
              padding: const EdgeInsets.all(GlassConstants.spacingLarge),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('编辑来源链接', style: AppTypography.dialogTitle(context)),
                  const SizedBox(height: GlassConstants.spacingMedium),
                  TextField(
                    controller: controller,
                    decoration: const InputDecoration(hintText: '输入来源URL'),
                    autofocus: true,
                  ),
                  const SizedBox(height: GlassConstants.spacingComfortable),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () {
                          controller.dispose();
                          Navigator.pop(context);
                        },
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: GlassConstants.spacingSmall),
                      ElevatedButton(
                        onPressed: () {
                          final result = controller.text.trim();
                          controller.dispose();
                          Navigator.pop(context, result);
                        },
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (newUrl != null && newUrl.isNotEmpty) {
      if (!mounted) return;
      setState(() {
        item.game = item.game.copyWith(sourceUrl: newUrl);
      });
      try {
        final sourceUrlFile = GameDataPaths.sourceUrlFile(item.game.path);
        await GameDataPaths.ensureDataDir(item.game.path);
        await sourceUrlFile.writeAsString(newUrl, flush: true);
      } catch (e) {
        debugPrint('[Scraper] 写入source_url.txt失败: $e');
      }
    }
  }

  void _addLog(String message) {
    if (!mounted) return;
    setState(() {
      _logs.add('[${DateTime.now().toString().substring(11, 19)}] $message');
      if (_logs.length > 1000) _logs.removeRange(0, _logs.length - 1000);
    });
    _scheduleLogScrollToBottom();
  }

  void _scheduleLogScrollToBottom() {
    if (!widget.active || _logScrollScheduled || !_followLog) return;
    _logScrollScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _logScrollScheduled = false;
      if (!mounted || !_followLog || !_logScrollController.hasClients) return;
      final position = _logScrollController.position;
      if (position.extentAfter > 1) {
        _logScrollController.jumpTo(position.maxScrollExtent);
      }
    });
  }
}

class _StatRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? color;

  const _StatRow(
      {super.key, required this.label, required this.value, this.color});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style: TextStyle(
                color: AppTheme.getTextSecondary(context),
                fontSize: GlassConstants.fontSmall)),
        Text(value,
            style: TextStyle(
                color: color ?? AppTheme.getTextPrimary(context),
                fontSize: GlassConstants.fontControl,
                fontWeight: AppTypography.bold)),
      ],
    );
  }
}
