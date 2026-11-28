import 'dart:io';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../core/models/models.dart';
import '../../../core/providers/providers.dart';
import '../../../core/services/app_logger.dart';
import '../../../core/services/pilipili_service.dart';
import '../../../core/services/fan2d_service.dart';
import '../../../core/utils/game_data_paths.dart';
import '../../../core/utils/proxy_client.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_dropdown.dart';
import '../../widgets/app_control_row.dart';

enum GuideSource { pilipili, fan2d }

class GuideSearchDialog extends ConsumerStatefulWidget {
  final Game game;
  final String initialKeyword;

  const GuideSearchDialog(
      {super.key, required this.game, required this.initialKeyword});

  @override
  ConsumerState<GuideSearchDialog> createState() => _GuideSearchDialogState();
}

class _GuideSearchDialogState extends ConsumerState<GuideSearchDialog> {
  late TextEditingController _searchController;
  GuideSource _selectedSource = GuideSource.pilipili;
  bool _isSearching = false;
  bool _isLoadingContent = false;
  Object? _activeResult;
  int _contentGeneration = 0;
  int _searchGeneration = 0;
  List<dynamic> _results = [];
  bool _hasSearched = false;
  String? _searchError;
  String _submittedKeyword = '';
  GuideSource _submittedSource = GuideSource.pilipili;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(text: widget.initialKeyword);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_isLoadingContent) return;
    final keyword = _searchController.text.trim();
    if (keyword.isEmpty) return;
    if (_isSearching &&
        keyword == _submittedKeyword &&
        _selectedSource == _submittedSource) {
      return;
    }
    await _searchSubmitted(keyword, _selectedSource);
  }

  Future<void> _retrySearch() async {
    if (_isLoadingContent || _searchError == null || _isSearching) return;
    await _searchSubmitted(_submittedKeyword, _submittedSource);
  }

  Future<void> _searchSubmitted(String keyword, GuideSource source) async {
    final generation = ++_searchGeneration;
    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _searchError = null;
      _submittedKeyword = keyword;
      _submittedSource = source;
      _results = [];
    });
    try {
      if (source == GuideSource.pilipili) {
        final service = ref.read(pilipiliServiceProvider);
        final results = await service.searchArticles(keyword);
        if (mounted && generation == _searchGeneration) {
          _isSearching = false;
          setState(() => _results = results);
        }
      } else {
        final service = ref.read(fan2dServiceProvider);
        final results = await service.searchGuides(keyword);
        if (mounted && generation == _searchGeneration) {
          _isSearching = false;
          setState(() => _results = results);
        }
      }
    } catch (error) {
      AppLogger.instance.warning(
          'GuideSearch', '攻略搜索失败（来源：${source.name}，类型：${error.runtimeType}）');
      if (mounted && generation == _searchGeneration) {
        setState(() => _searchError = '搜索失败，请检查网络或稍后重试。');
      }
    } finally {
      if (mounted && generation == _searchGeneration) {
        setState(() => _isSearching = false);
      }
    }
  }

  Future<void> _selectResult(dynamic result) async {
    if (_isSearching ||
        (_isLoadingContent && identical(result, _activeResult)) ||
        ModalRoute.of(context)?.isCurrent == false) return;
    final generation = ++_contentGeneration;
    setState(() {
      _isLoadingContent = true;
      _activeResult = result;
    });
    String? content;
    try {
      if (result is PilipiliSearchResult) {
        final service = PilipiliService();
        content = await service.getArticleContent(result.articleId);
      } else if (result is Fan2dGuideResult) {
        final service = ref.read(fan2dServiceProvider);
        final scrapeResult = await service.scrapeGuideContent(result.guideUrl);

        // 如果有多个walkthrough，让用户选择
        if (scrapeResult.hasWalkthroughs) {
          if (!mounted ||
              generation != _contentGeneration ||
              ModalRoute.of(context)?.isCurrent == false) return;
          final selectedWalkthrough =
              await _showWalkthroughDialog(scrapeResult.walkthroughs);
          if (selectedWalkthrough == null) {
            if (mounted) {
              AppTheme.showGlassToast(context,
                  message: '未选择攻略',
                  icon: Icons.info_outline,
                  iconColor: AppTheme.getTextSecondary(context));
            }
            return;
          }
          if (!mounted || generation != _contentGeneration) return;
          content = await service.scrapeWalkthrough(selectedWalkthrough.url);
        } else {
          content = scrapeResult.content;
        }
      }

      if (!mounted ||
          generation != _contentGeneration ||
          ModalRoute.of(context)?.isCurrent == false) return;
      // 下载图片并替换URL为本地路径
      if (content != null && content.isNotEmpty) {
        content = await _downloadGuideImages(content, generation);
      }

      if (!mounted ||
          generation != _contentGeneration ||
          ModalRoute.of(context)?.isCurrent == false) return;
      if (content != null) {
        Navigator.of(context).pop(content);
      } else {
        AppTheme.showGlassToast(context,
            message: '获取攻略内容失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    } catch (e) {
      final errorMsg = e.toString().replaceFirst('Exception: ', '');
      if (mounted && generation == _contentGeneration) {
        AppTheme.showGlassToast(context,
            message: errorMsg,
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    } finally {
      if (mounted && generation == _contentGeneration)
        setState(() => _isLoadingContent = false);
    }
  }

  /// 下载攻略中的图片并替换为本地路径
  Future<String> _downloadGuideImages(String content, int generation) async {
    // 提取所有图片URL - 支持 ![图片](url) 和 [图片:url] 两种格式
    final imagePattern = RegExp(r'!\[图片\]\(([^)]+)\)|\[图片:([^\]]+)\]');
    final matches = imagePattern.allMatches(content).toList();

    if (matches.isEmpty) return content;

    final imageUrls = <String>[];
    for (final match in matches) {
      final url = match.group(1) ?? match.group(2) ?? '';
      if (url.isNotEmpty && url.startsWith('http')) {
        imageUrls.add(url);
      }
    }

    if (imageUrls.isEmpty) return content;

    if (mounted) {
      AppTheme.showGlassToast(context,
          message: '正在下载 ${imageUrls.length} 张图片...',
          icon: Icons.cloud_download,
          iconColor: AppTheme.getPrimaryColor(context));
    }

    // 创建图片目录
    final gamePath = widget.game.path;
    final imagesDir = await GameDataPaths.ensureImagesDir(gamePath);

    // 每次选择独立命名，旧请求的文件写入不会覆盖新攻略或已保存攻略。
    final requestId = const Uuid().v4();
    final localPaths = <String>[];
    final client = await createProxyClientFromPrefs(domain: 'i0.hdslb.com');
    try {
      for (int i = 0; i < imageUrls.length; i++) {
        if (!mounted || generation != _contentGeneration) return content;
        final url = imageUrls[i];
        try {
          final response = await client.get(
            Uri.parse(url),
            headers: {
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
              'Referer': 'https://www.bilibili.com/',
            },
          ).timeout(const Duration(seconds: 30));

          if (!mounted || generation != _contentGeneration) return content;
          if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
            // 从URL获取扩展名
            final uri = Uri.parse(url);
            final pathSegments = uri.pathSegments;
            var ext = '.jpg';
            if (pathSegments.isNotEmpty) {
              final lastSegment = pathSegments.last;
              if (lastSegment.contains('.')) {
                ext = '.${lastSegment.split('.').last}';
              }
            }

            if (!['.jpg', '.jpeg', '.png', '.gif', '.webp']
                .contains(ext.toLowerCase())) {
              ext = '.jpg';
            }
            final fileName =
                'guide_${requestId}_${(i + 1).toString().padLeft(2, '0')}$ext';
            final filePath =
                '${imagesDir.path}${Platform.pathSeparator}$fileName';
            if (kDebugMode)
              debugPrint(
                  '[Guide] 保存到: $filePath (${response.bodyBytes.length} bytes)');
            try {
              await File(filePath)
                  .writeAsBytes(response.bodyBytes, flush: true);
              final exists = await File(filePath).exists();
              if (kDebugMode) debugPrint('[Guide] 文件存在: $exists');
              localPaths.add(filePath);
            } catch (e) {
              if (kDebugMode) debugPrint('[Guide] 保存失败: $e');
              localPaths.add(url);
            }
          } else {
            localPaths.add(url);
          }
        } catch (e) {
          if (kDebugMode) debugPrint('[Guide] 下载图片失败: $url, $e');
          localPaths.add(url);
        }
      }
    } finally {
      client.close();
    }

    // 替换内容中的URL为本地路径 - 使用 [图片:path] 格式
    String result = content;
    int urlIndex = 0;
    result = result.replaceAllMapped(imagePattern, (match) {
      if (urlIndex < localPaths.length) {
        final localPath = localPaths[urlIndex];
        urlIndex++;
        return '[图片:$localPath]';
      }
      return match.group(0)!;
    });

    return result;
  }

  Future<Fan2dWalkthrough?> _showWalkthroughDialog(
      List<Fan2dWalkthrough> walkthroughs) async {
    return showGlassDialog<Fan2dWalkthrough>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        height: 500,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.menu_book,
                      color: AppTheme.getPrimaryColor(context),
                      size: GlassConstants.iconSection),
                  const SizedBox(width: GlassConstants.spacingInline),
                  Text('选择攻略', style: AppTypography.dialogTitle(context)),
                ],
              ),
              const SizedBox(height: GlassConstants.spacingSmall),
              Text('找到 ${walkthroughs.length} 个攻略，请选择：',
                  style: TextStyle(
                      color: AppTheme.getTextSecondary(context),
                      fontSize: GlassConstants.fontBody)),
              const SizedBox(height: GlassConstants.spacingMedium),
              Expanded(
                child: ListView.builder(
                  itemCount: walkthroughs.length,
                  itemBuilder: (context, index) {
                    final wt = walkthroughs[index];
                    return Container(
                      margin: const EdgeInsets.only(
                          bottom: GlassConstants.spacingSmall),
                      child: Material(
                        color: Colors.transparent,
                        borderRadius:
                            BorderRadius.circular(GlassConstants.radiusMedium),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(
                              GlassConstants.radiusMedium),
                          onTap: () => Navigator.pop(context, wt),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: GlassConstants.spacingMedium,
                                vertical: GlassConstants.spacingCompact),
                            decoration: BoxDecoration(
                              color: AppTheme.getBackgroundColor(context)
                                  .withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(
                                  GlassConstants.radiusMedium),
                              border: Border.all(
                                  color: AppTheme.getBorderColor(context)
                                      .withValues(alpha: 0.5)),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.article_outlined,
                                    size: GlassConstants.iconAction,
                                    color: AppTheme.getPrimaryColor(context)),
                                const SizedBox(
                                    width: GlassConstants.spacingCompact),
                                Expanded(
                                    child: Text(wt.title,
                                        style: TextStyle(
                                            fontSize:
                                                GlassConstants.fontControl,
                                            color:
                                                AppTheme.getDetailTextPrimary(
                                                    context)),
                                        overflow: TextOverflow.ellipsis)),
                                Icon(Icons.arrow_forward_ios,
                                    size: GlassConstants.iconCompact,
                                    color: AppTheme.getTextSecondary(context)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: GlassConstants.spacingMedium),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'))
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingPage,
          vertical: GlassConstants.spacingLarge),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700, maxHeight: 600),
        child: Container(
          decoration: BoxDecoration(
            color: AppTheme.getSurfaceColor(context),
            borderRadius: BorderRadius.circular(GlassConstants.radiusXLarge),
            border: Border.all(color: AppTheme.getBorderColor(context)),
          ),
          child: Column(
            children: [
              _buildHeader(),
              _buildSearchBar(),
              Divider(height: 1, color: AppTheme.getBorderColor(context)),
              if (_isLoadingContent)
                Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: GlassConstants.spacingLarge,
                      vertical: GlassConstants.spacingSmall),
                  child: Row(children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: AppProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: GlassConstants.spacingSmall),
                    Text('正在获取攻略及图片…',
                        style: TextStyle(
                            color: AppTheme.getTextSecondary(context))),
                  ]),
                ),
              Expanded(child: _buildResults()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          GlassConstants.spacingLarge,
          GlassConstants.spacingComfortable,
          GlassConstants.spacingMedium,
          GlassConstants.spacingCompact),
      child: Row(
        children: [
          Icon(Icons.menu_book,
              color: AppTheme.getPrimaryColor(context),
              size: GlassConstants.iconMedium),
          const SizedBox(width: GlassConstants.spacingInline),
          Expanded(
            child: Text('搜索攻略', style: AppTypography.dialogTitle(context)),
          ),
          IconButton(
              icon: const Icon(Icons.close, size: GlassConstants.iconControl),
              color: AppTheme.getTextSecondary(context),
              onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingLarge,
          vertical: GlassConstants.spacingCompact),
      child: AppControlRow(
        children: [
          AppDropdown<GuideSource>(
            value: _selectedSource,
            height: AppControlMetrics.height(context),
            isDense: true,
            items: const [
              DropdownMenuItem(
                value: GuideSource.pilipili,
                child: Text('pilipili'),
              ),
              DropdownMenuItem(
                value: GuideSource.fan2d,
                child: Text('2DFan'),
              ),
            ],
            onChanged: _isLoadingContent
                ? null
                : (v) =>
                    setState(() => _selectedSource = v ?? GuideSource.pilipili),
          ),
          const SizedBox(width: GlassConstants.spacingCompact),
          Expanded(
            child: SizedBox(
              height: AppControlMetrics.height(context),
              child: TextField(
                readOnly: _isLoadingContent,
                controller: _searchController,
                textAlignVertical: TextAlignVertical.center,
                style: TextStyle(
                    fontSize: GlassConstants.fontControl,
                    color: AppTheme.getDetailTextPrimary(context)),
                decoration: InputDecoration(
                  hintText: '输入游戏名搜索攻略...',
                  hintStyle: TextStyle(
                      color: AppTheme.getTextSecondary(context)
                          .withValues(alpha: 0.5)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: GlassConstants.spacingCompact,
                      vertical: GlassConstants.spacingSmall),
                  border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusCompact),
                      borderSide: BorderSide(
                          color: AppTheme.getBorderColor(context)
                              .withValues(alpha: 0.3))),
                  enabledBorder: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusCompact),
                      borderSide: BorderSide(
                          color: AppTheme.getBorderColor(context)
                              .withValues(alpha: 0.3))),
                  focusedBorder: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusCompact),
                      borderSide: BorderSide(
                          color: AppTheme.getPrimaryColor(context)
                              .withValues(alpha: 0.5))),
                ),
                onSubmitted: (_) => _search(),
              ),
            ),
          ),
          const SizedBox(width: GlassConstants.spacingCompact),
          SizedBox(
            height: AppControlMetrics.height(context),
            child: ElevatedButton.icon(
              onPressed: _isLoadingContent ? null : _search,
              icon: _isSearching
                  ? const SizedBox(
                      width: GlassConstants.iconAction,
                      height: GlassConstants.iconAction,
                      child: AppProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.search, size: GlassConstants.iconAction),
              label: const Text('搜索'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResults() {
    if (_isSearching) return const AppSkeleton(label: '正在搜索攻略');
    if (_results.isEmpty) {
      final state = Semantics(
        liveRegion: true,
        child: EmptyStateWidget(
          icon: _searchError != null
              ? Icons.error_outline
              : _hasSearched
                  ? Icons.search_off
                  : Icons.manage_search,
          message: _searchError ?? (_hasSearched ? '无搜索结果' : '输入关键词并选择来源后搜索'),
          subMessage: _hasSearched
              ? '已提交：$_submittedKeyword · '
                  '${_submittedSource == GuideSource.pilipili ? 'pilipili' : '2DFan'}'
              : '编辑输入不会自动提交',
          action: _searchError != null
              ? OutlinedButton.icon(
                  onPressed: _isLoadingContent ? null : _retrySearch,
                  icon: const Icon(Icons.refresh),
                  label: const Text('重试'),
                )
              : null,
        ),
      );
      return state;
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingLarge,
          vertical: GlassConstants.spacingSmall),
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final result = _results[index];
        final title = result is PilipiliSearchResult
            ? result.title
            : (result as Fan2dGuideResult).title;
        final subtitle =
            result is PilipiliSearchResult ? result.summary : '2DFan攻略';
        return Container(
          margin: const EdgeInsets.only(bottom: GlassConstants.spacingSmall),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
            child: InkWell(
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              onTap: _isSearching ||
                      (_isLoadingContent && identical(result, _activeResult))
                  ? null
                  : () => _selectResult(result),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: GlassConstants.spacingMedium,
                    vertical: GlassConstants.spacingCompact),
                decoration: BoxDecoration(
                  color: AppTheme.getBackgroundColor(context)
                      .withValues(alpha: 0.5),
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusMedium),
                  border: Border.all(
                      color: AppTheme.getBorderColor(context)
                          .withValues(alpha: 0.5)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.menu_book,
                        size: GlassConstants.iconAction,
                        color: AppTheme.getPrimaryColor(context)),
                    const SizedBox(width: GlassConstants.spacingCompact),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              style: TextStyle(
                                  fontSize: GlassConstants.fontControl,
                                  color:
                                      AppTheme.getDetailTextPrimary(context)),
                              overflow: TextOverflow.ellipsis),
                          if (subtitle.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(
                                  top: GlassConstants.spacingTiny),
                              child: Text(subtitle,
                                  style: TextStyle(
                                      fontSize: GlassConstants.fontSmall,
                                      color:
                                          AppTheme.getTextSecondary(context)),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis),
                            ),
                        ],
                      ),
                    ),
                    if (_isLoadingContent && identical(result, _activeResult))
                      const SizedBox.square(
                          dimension: GlassConstants.iconCompact,
                          child: AppProgressIndicator(strokeWidth: 2))
                    else
                      Icon(Icons.arrow_forward_ios,
                          size: GlassConstants.iconCompact,
                          color: AppTheme.getTextSecondary(context)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
