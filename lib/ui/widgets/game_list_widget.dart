import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import 'package:file_picker/file_picker.dart';
import '../../../core/models/models.dart';
import '../../../core/models/context_menu_config.dart';
import '../../../core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import '../../../core/services/app_logger.dart';
import '../../../core/services/image_service.dart';
import '../../../core/services/folder_rename_service.dart';
import '../../../core/services/game_launch_service.dart';
import '../../../core/services/folder_move_progress.dart';
import '../../../core/services/game_batch_delete_service.dart';
import '../theme/app_theme.dart';
import '../pages/games/game_detail_page.dart';
import '../../../core/services/play_time_tracker.dart';
import '../pages/games/save_management_dialog.dart';
import '../pages/settings/settings_page.dart';
import '../../../core/utils/app_settings.dart';
import '../../../core/utils/cleared_game_path_utils.dart';
import '../../../core/utils/game_data_paths.dart';
import 'multi_select_controller.dart';
import 'game_batch_delete_dialog.dart';
import 'folder_move_progress_dialog.dart';
import 'game_path_dialog.dart';
import 'picture_motion.dart';
import 'result_location.dart';
import 'rating_input.dart';
import 'layout_reflow.dart';
export 'game_list_skeleton.dart';

enum PaginationMode { paginated, infiniteScroll }

enum ContextMenuMode { games, played }

class GameListWidget extends ConsumerStatefulWidget {
  final List<Game> games;
  final Widget? appBarTitle;
  final List<Widget>? appBarActions;
  final void Function(Game)? onGameTap;
  final void Function(Tag)? onTagTap;
  final bool showSearchBar;
  final bool showAddButton;
  final bool showRefreshButton;
  final ContextMenuMode contextMenuMode;
  final bool isClearedPage;
  final bool showPlayTimeSort;
  final void Function(List<Game> selectedGames)? onSelectionChanged;
  final VoidCallback? onScanSavePaths;
  final String scanProgress;
  final int? routeIndex;
  final ({int gameId, int sequence})? locationRequest;

  const GameListWidget({
    super.key,
    required this.games,
    this.locationRequest,
    this.appBarTitle,
    this.appBarActions,
    this.onGameTap,
    this.onTagTap,
    this.showSearchBar = true,
    this.showAddButton = false,
    this.showRefreshButton = false,
    this.contextMenuMode = ContextMenuMode.games,
    this.isClearedPage = false,
    this.showPlayTimeSort = false,
    this.onSelectionChanged,
    this.onScanSavePaths,
    this.scanProgress = '',
    this.routeIndex,
  });

  @override
  ConsumerState<GameListWidget> createState() => _GameListWidgetState();
}

class _GameListWidgetState extends ConsumerState<GameListWidget> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final MultiSelectController<Game> _multiSelectController =
      MultiSelectController<Game>();
  ViewMode _viewMode = ViewMode.poster;
  SortMode _sortMode = SortMode.titleAsc;
  PaginationMode _paginationMode = PaginationMode.infiniteScroll;
  int _currentPage = 0;
  int _infiniteScrollCount = 20;
  int _savedPage = -1; // 保存搜索前的页码，-1表示未保存
  String _lastSearchQuery = ''; // 上次的搜索词（用于检测变化）
  final TextEditingController _columnCountController = TextEditingController();
  final TextEditingController _pageJumpController = TextEditingController();
  int _listItemsPerPage = 5; // 列表视图每页显示数量
  Timer? _searchDebounce;
  final Map<Object, int> _coverRevisions = {};
  final Set<String> _enteredGames = {};
  Game? _lastOpenedGame;
  final _coverOrigins = PictureOrigins();
  final _locationScroll = ScrollController();
  int? _locatedId;
  int _locationSequence = 0;
  final _leaving = <int>{};
  final _favoriteWrites = <int>{};
  final _rowErrors = <int, String>{};
  final _gameFocus = <Object, FocusNode>{};
  int _reflowRevision = 0;
  final _updatedIds = <int, int>{};
  int _dataRevision = 0;
  int? _posterAnchorIndex;
  bool _detailOpen = false;
  bool _deleteInProgress = false;

  int get _itemsPerPage {
    if (_viewMode == ViewMode.list) return _listItemsPerPage;
    // 海报模式：在 _buildPosterView 中基于实际可用高度动态计算
    // 这里返回一个默认值，实际值在 buildPosterView 中通过 setState 更新
    return _posterItemsPerPage;
  }

  int _posterItemsPerPage = 6; // 由 _buildPosterView 动态更新

  List<Game>? _cachedSortedGames;
  String _cachedSearchQuery = '';
  SortMode? _cachedSortMode;
  List<Game>? _cachedSourceGames;

  final Map<String, Future<bool>> _backupChecks = {};

  Future<bool> _isBackupOnly(Game game) async {
    if (!game.isCleared) return false;

    final configuredClearedPath =
        await AppSettings.getClearedPathForGame(game.path);
    final clearedPath = configuredClearedPath.isNotEmpty
        ? configuredClearedPath
        : _legacyClearedRoot(game.path);
    if (!_isClearedBackupPath(game.path, clearedPath)) {
      return !await Directory(game.path).exists();
    }

    // game.path 可能已被切换成实际存在的 Backup 目录，需要检查同级的本体目录。
    final backupDir = Directory(game.path).parent;
    final clearedDir = backupDir.parent;
    if (!await Directory(game.path).exists() ||
        path.basename(backupDir.path).toLowerCase() != 'backup' ||
        !await clearedDir.exists()) {
      return true;
    }

    final backupName = path.basename(game.path);
    final localNames = <String>{};
    await for (final entity in clearedDir.list(followLinks: false)) {
      if (entity is! Directory ||
          path.basename(entity.path).toLowerCase() == 'backup') {
        continue;
      }
      localNames.add(path.basename(entity.path));
      for (final metadataFile in [
        GameDataPaths.metadataFile(entity.path),
        GameDataPaths.legacyMetadataFile(entity.path),
      ]) {
        if (!await metadataFile.exists()) continue;
        try {
          final metadata = jsonDecode(await metadataFile.readAsString())
              as Map<String, dynamic>;
          final title = metadata['title'] as String?;
          if (title != null && title.isNotEmpty) localNames.add(title);
        } catch (_) {}
      }
    }

    return !localNames.any((name) =>
        ClearedGamePathUtils.isLikelyBackupForLocalName(backupName, name));
  }

  bool _isPathInside(String childPath, String parentPath) {
    if (parentPath.isEmpty) return false;
    final child = path.normalize(childPath).replaceAll('\\', '/').toLowerCase();
    var parent = path.normalize(parentPath).replaceAll('\\', '/').toLowerCase();
    if (!parent.endsWith('/')) parent = '$parent/';
    return child.startsWith(parent);
  }

  bool _isClearedBackupPath(String gamePath, String clearedPath) =>
      clearedPath.isNotEmpty &&
      ClearedGamePathUtils.isSameOrChildPath(
          gamePath, path.join(clearedPath, 'Backup'));

  String _legacyClearedRoot(String gamePath) {
    final normalized = gamePath.replaceAll('\\', '/');
    final match = RegExp(r'(^|/)Cleared(/|$)', caseSensitive: false)
        .firstMatch(normalized);
    if (match == null) return '';
    return normalized
        .substring(0, match.end - 1)
        .replaceAll('/', path.separator);
  }

  @override
  void initState() {
    super.initState();
    _multiSelectController.addListener(_onSelectionChanged);
    _loadSettings();
    if (widget.routeIndex != null) {
      final savedPages = ref.read(currentPageProvider);
      final savedPage = savedPages[widget.routeIndex!];
      if (savedPage != null && savedPage >= 0) {
        _currentPage = savedPage;
      }
    }
  }

  @override
  void didUpdateWidget(covariant GameListWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.locationRequest != null &&
        widget.locationRequest != oldWidget.locationRequest) {
      final request = widget.locationRequest!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.locationRequest == request)
          _locateGame(request.gameId);
      });
    }
    final previousGames = {for (final game in oldWidget.games) game.id: game};
    for (final game in widget.games) {
      final previous = previousGames[game.id];
      if (game.id != null &&
          previous != null &&
          (previous.isCleared != game.isCleared ||
              previous.rating != game.rating ||
              previous.review != game.review ||
              previous.playCount != game.playCount ||
              previous.savePath != game.savePath)) {
        _updatedIds[game.id!] = ++_dataRevision;
      }
    }
    if (oldWidget.games.length != widget.games.length) _reflowRevision++;
    _leaving.removeWhere((id) => !widget.games.any((game) => game.id == id));
    if (!identical(oldWidget.games, widget.games)) _backupChecks.clear();
    if (!identical(oldWidget.games, widget.games))
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted)
          _multiSelectController.reconcile(
              widget.games, (game) => game.id ?? game.path);
      });
  }

  String get _sortModeKey {
    switch (widget.routeIndex) {
      case 1:
        return 'game_list_sort_mode_games';
      case 4:
        return 'game_list_sort_mode_played';
      case 5:
        return 'game_list_sort_mode_cleared';
      default:
        return 'game_list_sort_mode';
    }
  }

  Future<void> _loadSettings() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final viewModeStr = prefs.getString('game_list_view_mode');
    final sortModeStr = prefs.getString(_sortModeKey);
    final paginationModeStr = prefs.getString('game_list_pagination_mode');

    if (viewModeStr != null) {
      _viewMode = viewModeStr == 'poster' ? ViewMode.poster : ViewMode.list;
    }
    if (sortModeStr != null) {
      try {
        _sortMode = SortMode.values.firstWhere((m) => m.name == sortModeStr);
      } catch (_) {
        // 枚举解析失败时使用默认值
      }
    }
    if (paginationModeStr != null) {
      _paginationMode = paginationModeStr == 'paginated'
          ? PaginationMode.paginated
          : PaginationMode.infiniteScroll;
    }

    // 加载持久化的搜索词
    final savedSearch = prefs.getString('game_list_search_query');
    if (savedSearch != null && savedSearch.isNotEmpty) {
      _searchController.text = savedSearch;
      _lastSearchQuery = savedSearch;
    }

    final savedColumnCount = prefs.getInt('column_count') ?? 3;
    _columnCountController.text = savedColumnCount.toString();

    // 兼容旧版以 String 存储的情况
    final rawItemsPerPage = prefs.get('game_list_items_per_page');
    _listItemsPerPage = rawItemsPerPage != null
        ? (int.tryParse(rawItemsPerPage.toString()) ?? 5)
        : (prefs.getInt('game_list_items_per_page') ?? 5);

    if (mounted) {
      setState(() {});
    }
  }

  void _saveSetting(String key, String value) {
    ref.read(sharedPreferencesProvider).setString(key, value);
  }

  /// 刷新游戏列表（操作后调用）
  void _refreshGames() {
    _invalidateCache();
    ref.invalidate(allGamesProvider);
  }

  /// 刷新已玩列表
  void _refreshPlayed() {
    _invalidateCache();
    ref.invalidate(playedGamesProvider);
  }

  /// 刷新收藏列表
  void _refreshFavorites() {
    _invalidateCache();
    ref.invalidate(favoriteGamesProvider);
  }

  /// 刷新通关列表
  void _refreshCleared() {
    _invalidateCache();
    ref.invalidate(clearedGamesProvider);
  }

  /// 刷新所有游戏相关 provider（关闭详情页等场景使用）
  void _refreshAllProviders() {
    _invalidateCache();
    _refreshGames();
    _refreshPlayed();
    _refreshFavorites();
    _refreshCleared();
  }

  void _updateCurrentPage(int page) {
    _currentPage = page;
    _persistCurrentPage();
    if (mounted) setState(() {});
  }

  void _persistCurrentPage() {
    if (widget.routeIndex != null) {
      final notifier = ref.read(currentPageProvider.notifier);
      final current = Map<int, int>.from(notifier.state);
      current[widget.routeIndex!] = _currentPage;
      notifier.state = current;
      final prefs = ref.read(sharedPreferencesProvider);
      prefs.setString('current_pages',
          jsonEncode(current.map((k, v) => MapEntry(k.toString(), v))));
    }
  }

  @override
  void dispose() {
    for (final focus in _gameFocus.values) {
      focus.dispose();
    }
    _coverOrigins.cancelFlight(restore: false);
    _locationScroll.dispose();
    _searchFocus.dispose();
    _searchController.dispose();
    _pageJumpController.dispose();
    _columnCountController.dispose();
    _multiSelectController.removeListener(_onSelectionChanged);
    _searchDebounce?.cancel();
    _multiSelectController.dispose();
    super.dispose();
  }

  bool _onScroll(ScrollUpdateNotification notification) {
    if (notification.depth == 0 &&
        _paginationMode == PaginationMode.infiniteScroll &&
        notification.metrics.extentAfter <= 200 &&
        _infiniteScrollCount < widget.games.length) {
      setState(() {
        _infiniteScrollCount += _itemsPerPage;
      });
    }
    return false;
  }

  List<Game> _sortGames(List<Game> games) {
    final sorted = List<Game>.from(games);
    final prefs = ref.read(sharedPreferencesProvider);
    final favoriteFirst = prefs.getBool(AppSettings.favoriteFirstKey) ?? false;
    sorted.sort((a, b) {
      // 收藏优先（仅在开启设置时生效）
      if (favoriteFirst) {
        final fav = (b.isFavorite ? 1 : 0).compareTo(a.isFavorite ? 1 : 0);
        if (fav != 0) return fav;
      }
      switch (_sortMode) {
        case SortMode.titleAsc:
          return (a.title ?? '').compareTo(b.title ?? '');
        case SortMode.titleDesc:
          return (b.title ?? '').compareTo(a.title ?? '');
        case SortMode.addedTimeDesc:
          // null值排到最后
          if (a.addedTime == null && b.addedTime == null) return 0;
          if (a.addedTime == null) return 1;
          if (b.addedTime == null) return -1;
          return b.addedTime!.compareTo(a.addedTime!);
        case SortMode.addedTimeAsc:
          // null值排到最后
          if (a.addedTime == null && b.addedTime == null) return 0;
          if (a.addedTime == null) return 1;
          if (b.addedTime == null) return -1;
          return a.addedTime!.compareTo(b.addedTime!);
        case SortMode.lastPlayedTimeDesc:
          // 最近游玩的排在前面，null值排到最后
          if (a.lastPlayedTime == null && b.lastPlayedTime == null) return 0;
          if (a.lastPlayedTime == null) return 1;
          if (b.lastPlayedTime == null) return -1;
          return b.lastPlayedTime!.compareTo(a.lastPlayedTime!);
        case SortMode.lastPlayedTimeAsc:
          // 最早游玩的排在前面，null值排到最后
          if (a.lastPlayedTime == null && b.lastPlayedTime == null) return 0;
          if (a.lastPlayedTime == null) return 1;
          if (b.lastPlayedTime == null) return -1;
          return a.lastPlayedTime!.compareTo(b.lastPlayedTime!);
        case SortMode.playDurationDesc:
          if (a.playDuration == 0 && b.playDuration == 0) return 0;
          if (a.playDuration == 0) return 1;
          if (b.playDuration == 0) return -1;
          return b.playDuration.compareTo(a.playDuration);
        case SortMode.playDurationAsc:
          if (a.playDuration == 0 && b.playDuration == 0) return 0;
          if (a.playDuration == 0) return 1;
          if (b.playDuration == 0) return -1;
          return a.playDuration.compareTo(b.playDuration);
      }
    });
    return sorted;
  }

  void _invalidateCache() {
    _backupChecks.clear();
    _cachedSortedGames = null;
    _cachedSourceGames = null;
  }

  List<Game> _getFilteredAndSortedGames() {
    final searchQuery = _searchController.text.trim();
    if (_cachedSortedGames != null &&
        _cachedSearchQuery == searchQuery &&
        _cachedSortMode == _sortMode &&
        identical(_cachedSourceGames, widget.games)) {
      return _cachedSortedGames!;
    }
    var filteredGames = widget.games;
    if (searchQuery.isNotEmpty) {
      final queryLower = searchQuery.toLowerCase();
      filteredGames = filteredGames
          .where((g) =>
              (g.title ?? '').toLowerCase().contains(queryLower) ||
              g.path.toLowerCase().contains(queryLower) ||
              (g.intro ?? '').toLowerCase().contains(queryLower))
          .toList();
    }
    final result = _sortGames(filteredGames);
    _cachedSortedGames = result;
    _cachedSearchQuery = searchQuery;
    _cachedSortMode = _sortMode;
    _cachedSourceGames = widget.games;
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final requested =
        widget.routeIndex == 1 ? ref.watch(libraryLocationProvider) : null;
    if (requested != null && widget.games.any((game) => game.id == requested))
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || ref.read(libraryLocationProvider) != requested) return;
        ref.read(libraryLocationProvider.notifier).state = null;
        _locateGame(requested);
      });
    ref.listen<bool>(coverMemorySavingProvider, (previous, current) {
      if (previous == null || previous == current) return;
      for (final game in widget.games) {
        if (game.images.isEmpty) continue;
        final index = game.coverIndex.clamp(0, game.images.length - 1);
        final original = FileImage(File(game.images[index].imagePath));
        unawaited(ResizeImage.resizeIfNeeded(
          previous ? 768 : null,
          null,
          original,
        ).evict());
      }
    });
    return ListenableBuilder(
      listenable: _multiSelectController,
      builder: (context, _) {
        final searchQuery = _searchController.text.trim();

        if (searchQuery != _lastSearchQuery) {
          if (searchQuery.isNotEmpty && _lastSearchQuery.isEmpty) {
            _savedPage = _currentPage;
            _currentPage = 0;
          } else if (searchQuery.isEmpty && _savedPage >= 0) {
            _currentPage = _savedPage;
            _savedPage = -1;
          } else if (searchQuery.isNotEmpty) {
            _currentPage = 0;
          }
          _lastSearchQuery = searchQuery;
          _saveSetting('game_list_search_query', searchQuery);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _persistCurrentPage();
          });
        }

        final sortedGames = _getFilteredAndSortedGames();

        // 确保当前页不超过总页数
        final totalPages = (sortedGames.length / _itemsPerPage).ceil();
        if (_currentPage >= totalPages && totalPages > 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _updateCurrentPage(totalPages - 1);
          });
        }

        // Apply pagination
        List<Game> displayedGames;
        if (_paginationMode == PaginationMode.paginated) {
          final start = _currentPage * _itemsPerPage;
          final end = (start + _itemsPerPage).clamp(0, sortedGames.length);
          displayedGames =
              start < sortedGames.length ? sortedGames.sublist(start, end) : [];
        } else {
          displayedGames = sortedGames.take(_infiniteScrollCount).toList();
        }

        return Column(
          children: [
            // Toolbar row
            Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: GlassConstants.spacingComfortable,
                  vertical: GlassConstants.spacingCompact),
              child: LayoutBuilder(
                builder: (context, constraints) => Wrap(
                  spacing: GlassConstants.spacingCompact,
                  runSpacing: GlassConstants.spacingSmall,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.showSearchBar)
                      SizedBox(
                        width: constraints.maxWidth <
                                LayoutConstants.gameListToolbarCompactWidth
                            ? constraints.maxWidth
                            : constraints.maxWidth * 0.35,
                        child: Stack(
                          alignment: Alignment.centerRight,
                          children: [
                            GlassSearchBar(
                              focusNode: _searchFocus,
                              controller: _searchController,
                              hintText: '搜索游戏（标题/路径/简介）...',
                              onChanged: (value) {
                                _searchDebounce?.cancel();
                                _searchDebounce = Timer(
                                    const Duration(milliseconds: 300), () {
                                  if (mounted) setState(() {});
                                });
                              },
                            ),
                            if (_searchController.text.isNotEmpty)
                              GestureDetector(
                                key: const ValueKey('game-search-clear'),
                                child: Tooltip(
                                  message: '清除搜索',
                                  child: Container(
                                    padding: const EdgeInsets.all(
                                        GlassConstants.spacingTiny),
                                    margin: const EdgeInsets.only(
                                        right: GlassConstants.spacingLoose),
                                    decoration: BoxDecoration(
                                      color: AppTheme.getTextSecondary(context)
                                          .withValues(alpha: 0.2),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.close,
                                      size: GlassConstants.iconCompact,
                                      color: AppTheme.getTextSecondary(context),
                                    ),
                                  ),
                                ),
                                onTap: () {
                                  _clearSearch();
                                },
                              ),
                          ],
                        ),
                      ),
                    _buildViewModeToggle(sortedGames, displayedGames),
                    _buildPosterColumnCountInput(),
                    _buildSortDropdown(),
                    _buildSortDirectionToggle(),
                    _buildPaginationModeToggle(),
                    _buildListItemsPerPageInput(),
                    _buildMultiSelectToggle(sortedGames),
                    if (widget.onScanSavePaths != null ||
                        widget.scanProgress.isNotEmpty)
                      _buildScanSaveButton(),
                  ],
                ),
              ),
            ),
            // 多选操作栏
            if (_multiSelectController.isMultiSelectMode)
              _buildMultiSelectActionBar(),
            // Game list
            Expanded(child: _buildGameList(displayedGames, sortedGames.length)),
            // Page navigation (only in paginated mode)
            if (_paginationMode == PaginationMode.paginated && totalPages > 1)
              _buildPageNavigation(totalPages),
          ],
        );
      },
    );
  }

  Widget _buildViewModeToggle(
      List<Game> sortedGames, List<Game> displayedGames) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final mode in [ViewMode.list, ViewMode.poster])
          Tooltip(
            message: mode == ViewMode.list ? '列表视图' : '海报视图',
            child: AppActionSurface(
              onTap: () {
                if (_viewMode == mode) return;
                final firstIndex = _currentPage * _itemsPerPage;
                final activeGame = displayedGames
                        .where((game) => game.id == _locatedId)
                        .firstOrNull ??
                    _lastOpenedGame;
                var offset = displayedGames
                    .indexWhere(_multiSelectController.isSelected);
                if (offset < 0 && activeGame != null) {
                  offset = displayedGames.indexWhere((game) =>
                      activeGame.id != null
                          ? game.id == activeGame.id
                          : game.path == activeGame.path);
                }
                final anchor = sortedGames.isEmpty
                    ? 0
                    : (firstIndex + (offset < 0 ? 0 : offset))
                        .clamp(0, sortedGames.length - 1);
                final savedIndex =
                    _savedPage < 0 ? null : _savedPage * _itemsPerPage;
                if (sortedGames.isNotEmpty) {
                  final game = sortedGames[anchor];
                  if (game.images.isNotEmpty) {
                    final cover = game
                        .images[
                            game.coverIndex.clamp(0, game.images.length - 1)]
                        .imagePath;
                    _coverOrigins.moveAcrossLayout(
                        context,
                        (game.id ?? game.path, cover),
                        Image.file(File(cover),
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                const SizedBox.shrink()));
                  }
                }
                _viewMode = mode;
                _posterAnchorIndex = mode == ViewMode.poster &&
                        _paginationMode == PaginationMode.paginated
                    ? anchor
                    : null;
                if (savedIndex != null)
                  _savedPage = savedIndex ~/ _itemsPerPage;
                _updateCurrentPage(_paginationMode == PaginationMode.paginated
                    ? anchor ~/ _itemsPerPage
                    : 0);
                if (_paginationMode == PaginationMode.infiniteScroll &&
                    sortedGames.isNotEmpty) {
                  final id = sortedGames[anchor].id;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _viewMode == mode && id != null)
                      _locateGame(id);
                  });
                }
                _saveSetting('game_list_view_mode',
                    mode == ViewMode.poster ? 'poster' : 'list');
              },
              child: AnimatedContainer(
                duration: AppMotion.duration(context, AppMotion.fast),
                curve: AppMotion.curve,
                padding: const EdgeInsets.all(GlassConstants.spacingSmall),
                decoration: BoxDecoration(
                  color: _viewMode == mode
                      ? AppTheme.getPrimaryColor(context)
                          .withValues(alpha: 0.15)
                      : Colors.transparent,
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusCompact),
                ),
                child: Icon(
                  _getViewModeIcon(mode),
                  size: GlassConstants.iconAction,
                  color: _viewMode == mode
                      ? AppTheme.getPrimaryColor(context)
                      : AppTheme.getTextSecondary(context),
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _updateColumnCount(int count) {
    _columnCountController.text = count.toString();
    ref.read(isFixedColumnCountProvider.notifier).state = true;
    ref.read(fixedColumnCountProvider.notifier).state = count;
    ref.read(sharedPreferencesProvider).setBool('fixed_column_count', true);
    ref.read(sharedPreferencesProvider).setInt('column_count', count);
    setState(() {});
  }

  Widget _buildPosterColumnCountInput() {
    if (_viewMode != ViewMode.poster) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: '减少每行数量',
          child: AppActionSurface(
            onTap: () {
              final current = int.tryParse(_columnCountController.text) ?? 3;
              if (current > 2) _updateColumnCount(current - 1);
            },
            child: Container(
              padding: const EdgeInsets.all(GlassConstants.spacingTight),
              decoration: BoxDecoration(
                color: AppTheme.getPrimaryColor(context).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(GlassConstants.radiusTight),
              ),
              child: Icon(Icons.remove,
                  size: GlassConstants.iconSmall,
                  color: AppTheme.getPrimaryColor(context)),
            ),
          ),
        ),
        const SizedBox(width: GlassConstants.spacingTiny),
        Container(
          width: 36,
          height: 28,
          alignment: Alignment.center,
          child: TextField(
            controller: _columnCountController,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: GlassConstants.fontBody,
                color: AppTheme.getTextPrimary(context),
                fontWeight: AppTypography.semibold),
            decoration: InputDecoration(
              contentPadding: EdgeInsets.zero,
              filled: true,
              fillColor:
                  AppTheme.getBackgroundColor(context).withValues(alpha: 0.3),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(GlassConstants.radiusTight),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(GlassConstants.radiusTight),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(GlassConstants.radiusTight),
                borderSide: BorderSide(
                    color: AppTheme.getPrimaryColor(context)
                        .withValues(alpha: 0.5)),
              ),
              isDense: true,
            ),
            onSubmitted: (value) {
              final count = int.tryParse(value);
              if (count != null && count >= 2 && count <= 8) {
                _updateColumnCount(count);
              } else {
                _columnCountController.text =
                    (ref.read(fixedColumnCountProvider)).toString();
              }
            },
          ),
        ),
        const SizedBox(width: GlassConstants.spacingTiny),
        Tooltip(
          message: '增加每行数量',
          child: AppActionSurface(
            onTap: () {
              final current = int.tryParse(_columnCountController.text) ?? 3;
              if (current < 8) _updateColumnCount(current + 1);
            },
            child: Container(
              padding: const EdgeInsets.all(GlassConstants.spacingTight),
              decoration: BoxDecoration(
                color: AppTheme.getPrimaryColor(context).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(GlassConstants.radiusTight),
              ),
              child: Icon(Icons.add,
                  size: GlassConstants.iconSmall,
                  color: AppTheme.getPrimaryColor(context)),
            ),
          ),
        ),
      ],
    );
  }

  IconData _getViewModeIcon(ViewMode mode) {
    switch (mode) {
      case ViewMode.list:
        return Icons.view_list;
      case ViewMode.poster:
        return Icons.grid_view;
    }
  }

  void _updateListItemsPerPage(int count) {
    setState(() {
      _listItemsPerPage = count;
      _savedPage = -1;
    });
    _updateCurrentPage(0);
    ref
        .read(sharedPreferencesProvider)
        .setInt('game_list_items_per_page', count);
  }

  Widget _buildListItemsPerPageInput() {
    if (_viewMode != ViewMode.list ||
        _paginationMode != PaginationMode.paginated) {
      return const SizedBox.shrink();
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: '减少每页数量',
          child: AppActionSurface(
            onTap: () {
              if (_listItemsPerPage > 3)
                _updateListItemsPerPage(_listItemsPerPage - 1);
            },
            child: Container(
              padding: const EdgeInsets.all(GlassConstants.spacingTight),
              decoration: BoxDecoration(
                color: AppTheme.getPrimaryColor(context).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(GlassConstants.radiusTight),
              ),
              child: Icon(Icons.remove,
                  size: GlassConstants.iconSmall,
                  color: AppTheme.getPrimaryColor(context)),
            ),
          ),
        ),
        const SizedBox(width: GlassConstants.spacingTiny),
        Container(
          padding: const EdgeInsets.symmetric(
              horizontal: GlassConstants.spacingSmall,
              vertical: GlassConstants.spacingTiny),
          decoration: BoxDecoration(
            color: AppTheme.getBackgroundColor(context).withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(GlassConstants.radiusTight),
          ),
          child: Text(
            '$_listItemsPerPage',
            style: TextStyle(
                fontSize: GlassConstants.fontBody,
                color: AppTheme.getTextPrimary(context),
                fontWeight: AppTypography.semibold),
          ),
        ),
        const SizedBox(width: GlassConstants.spacingTiny),
        Tooltip(
          message: '增加每页数量',
          child: AppActionSurface(
            onTap: () {
              if (_listItemsPerPage < 20)
                _updateListItemsPerPage(_listItemsPerPage + 1);
            },
            child: Container(
              padding: const EdgeInsets.all(GlassConstants.spacingTight),
              decoration: BoxDecoration(
                color: AppTheme.getPrimaryColor(context).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(GlassConstants.radiusTight),
              ),
              child: Icon(Icons.add,
                  size: GlassConstants.iconSmall,
                  color: AppTheme.getPrimaryColor(context)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSortDropdown() {
    final prefs = ref.read(sharedPreferencesProvider);
    final keepPlayedInGames =
        prefs.getBool(AppSettings.keepPlayedInGamesKey) ?? false;

    final sortOptions = [
      SortMode.titleAsc,
      SortMode.addedTimeDesc,
    ];
    // 在已玩/通关页面、指定显示游玩时间排序、或开启"已玩保留库中"时添加
    if (widget.contextMenuMode == ContextMenuMode.played ||
        widget.isClearedPage ||
        widget.showPlayTimeSort ||
        keepPlayedInGames) {
      sortOptions.add(SortMode.lastPlayedTimeDesc);
      sortOptions.add(SortMode.playDurationDesc);
    }
    final sortLabels = {
      'titleAsc': '标题',
      'addedTimeDesc': '添加时间',
      'lastPlayedTime': '游玩时间',
      'playDuration': '游玩时长',
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: sortOptions.map((mode) {
        final isSelected =
            _sortMode == mode || _isSameSortField(_sortMode, mode);
        return Padding(
          padding: const EdgeInsets.only(left: GlassConstants.spacingTiny),
          child: GlassChip(
            label: sortLabels[
                    mode.name.replaceFirst(RegExp(r'(Asc|Desc)$'), '')] ??
                _getSortLabel(mode),
            isSelected: isSelected,
            onTap: () {
              setState(() {
                if (_isSameSortField(_sortMode, mode)) {
                  _sortMode = _toggleDirection(_sortMode);
                } else {
                  _sortMode = mode;
                }
                _savedPage = -1;
              });
              _updateCurrentPage(0);
              _saveSetting(_sortModeKey, _sortMode.name);
            },
          ),
        );
      }).toList(),
    );
  }

  bool _isSameSortField(SortMode a, SortMode b) {
    final aField = a.name.replaceFirst(RegExp(r'(Asc|Desc)$'), '');
    final bField = b.name.replaceFirst(RegExp(r'(Asc|Desc)$'), '');
    return aField == bField;
  }

  SortMode _toggleDirection(SortMode mode) {
    final isAsc = mode.name.endsWith('Asc');
    final field = mode.name.replaceFirst(RegExp(r'(Asc|Desc)$'), '');
    final target = isAsc ? 'Desc' : 'Asc';
    return SortMode.values.firstWhere((m) => m.name == '$field$target');
  }

  Widget _buildSortDirectionToggle() {
    final isAsc = _sortMode.name.endsWith('Asc');
    return Tooltip(
      message: isAsc ? '升序' : '降序',
      child: GestureDetector(
        onTap: () {
          setState(() {
            _sortMode = _toggleDirection(_sortMode);
            _savedPage = -1;
          });
          _updateCurrentPage(0);
          _saveSetting(_sortModeKey, _sortMode.name);
        },
        child: Container(
          padding: const EdgeInsets.all(GlassConstants.spacingTight),
          decoration: BoxDecoration(
            color: AppTheme.getPrimaryColor(context).withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(GlassConstants.radiusTight),
          ),
          child: Icon(
            isAsc ? Icons.arrow_upward : Icons.arrow_downward,
            size: GlassConstants.iconSmall,
            color: AppTheme.getPrimaryColor(context),
          ),
        ),
      ),
    );
  }

  String _getSortLabel(SortMode mode) {
    switch (mode) {
      case SortMode.titleAsc:
      case SortMode.titleDesc:
        return '标题';
      case SortMode.addedTimeDesc:
      case SortMode.addedTimeAsc:
        return '添加时间';
      case SortMode.lastPlayedTimeDesc:
      case SortMode.lastPlayedTimeAsc:
        return '游玩时间';
      case SortMode.playDurationDesc:
      case SortMode.playDurationAsc:
        return '游玩时长';
    }
  }

  Widget _buildPaginationModeToggle() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: '分页模式',
          child: GestureDetector(
            onTap: () {
              setState(() {
                _paginationMode = PaginationMode.paginated;
                _savedPage = -1;
              });
              _updateCurrentPage(0);
              _saveSetting('game_list_pagination_mode', 'paginated');
            },
            child: Container(
              padding: const EdgeInsets.all(GlassConstants.spacingSmall),
              decoration: BoxDecoration(
                color: _paginationMode == PaginationMode.paginated
                    ? AppTheme.getPrimaryColor(context).withValues(alpha: 0.15)
                    : Colors.transparent,
                borderRadius:
                    BorderRadius.circular(GlassConstants.radiusCompact),
              ),
              child: Icon(Icons.list_alt,
                  size: GlassConstants.iconAction,
                  color: _paginationMode == PaginationMode.paginated
                      ? AppTheme.getPrimaryColor(context)
                      : AppTheme.getTextSecondary(context)),
            ),
          ),
        ),
        Tooltip(
          message: '无限滚动',
          child: GestureDetector(
            onTap: () {
              setState(() {
                _paginationMode = PaginationMode.infiniteScroll;
                // 根据每页数量动态计算初始值，确保至少显示3行游戏
                final itemsPerPage = _itemsPerPage;
                _infiniteScrollCount = (itemsPerPage * 3).clamp(20, 200);
                _savedPage = -1;
              });
              _saveSetting('game_list_pagination_mode', 'infiniteScroll');
            },
            child: Container(
              padding: const EdgeInsets.all(GlassConstants.spacingSmall),
              decoration: BoxDecoration(
                color: _paginationMode == PaginationMode.infiniteScroll
                    ? AppTheme.getPrimaryColor(context).withValues(alpha: 0.15)
                    : Colors.transparent,
                borderRadius:
                    BorderRadius.circular(GlassConstants.radiusCompact),
              ),
              child: Icon(Icons.auto_awesome,
                  size: GlassConstants.iconAction,
                  color: _paginationMode == PaginationMode.infiniteScroll
                      ? AppTheme.getPrimaryColor(context)
                      : AppTheme.getTextSecondary(context)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMultiSelectToggle(List<Game> allGames) {
    return Tooltip(
      message: _multiSelectController.isMultiSelectMode ? '退出多选' : '多选模式',
      child: GestureDetector(
        onTap: () {
          if (_multiSelectController.isMultiSelectMode) {
            _multiSelectController.exitMultiSelectMode();
          } else {
            _multiSelectController.enterMultiSelectMode();
          }
        },
        child: Container(
          padding: const EdgeInsets.all(GlassConstants.spacingSmall),
          decoration: BoxDecoration(
            color: _multiSelectController.isMultiSelectMode
                ? AppTheme.getPrimaryColor(context).withValues(alpha: 0.15)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(GlassConstants.radiusCompact),
          ),
          child: Icon(
            _multiSelectController.isMultiSelectMode
                ? Icons.deselect
                : Icons.checklist,
            size: GlassConstants.iconAction,
            color: _multiSelectController.isMultiSelectMode
                ? AppTheme.getPrimaryColor(context)
                : AppTheme.getTextSecondary(context),
          ),
        ),
      ),
    );
  }

  Widget _buildScanSaveButton() {
    if (widget.scanProgress.isNotEmpty) {
      return Tooltip(
        message: '扫描中...',
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: GlassConstants.spacingSmall,
              vertical: GlassConstants.spacingTight),
          decoration: BoxDecoration(
            color: AppTheme.getPrimaryColor(context).withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(GlassConstants.radiusCompact),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: AppProgressIndicator(
                    strokeWidth: 2, color: AppTheme.getPrimaryColor(context)),
              ),
              const SizedBox(width: GlassConstants.spacingTight),
              Text(widget.scanProgress,
                  style: TextStyle(
                      fontSize: GlassConstants.fontBody,
                      color: AppTheme.getPrimaryColor(context))),
            ],
          ),
        ),
      );
    }
    return Tooltip(
      message: '扫描存档位置',
      child: GestureDetector(
        onTap: widget.onScanSavePaths,
        child: Container(
          padding: const EdgeInsets.all(GlassConstants.spacingSmall),
          decoration: BoxDecoration(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(GlassConstants.radiusCompact),
          ),
          child: Icon(Icons.manage_search,
              size: GlassConstants.iconAction,
              color: AppTheme.getTextSecondary(context)),
        ),
      ),
    );
  }

  Widget _buildMultiSelectActionBar() {
    // 计算当前页面的游戏列表（与 build 方法中的逻辑一致）
    final sortedGames = _cachedSortedGames ?? _getFilteredAndSortedGames();
    final List<Game> currentPageGames;
    if (_paginationMode == PaginationMode.paginated) {
      final start = _currentPage * _itemsPerPage;
      final end = (start + _itemsPerPage).clamp(0, sortedGames.length);
      currentPageGames =
          start < sortedGames.length ? sortedGames.sublist(start, end) : [];
    } else {
      currentPageGames = sortedGames.take(_infiniteScrollCount).toList();
    }

    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingComfortable,
          vertical: GlassConstants.spacingSmall),
      decoration: BoxDecoration(
        color: AppTheme.getPrimaryColor(context).withValues(alpha: 0.08),
        border: Border(
            bottom: BorderSide(
                color:
                    AppTheme.getBorderColor(context).withValues(alpha: 0.2))),
      ),
      child: Row(
        children: [
          const Spacer(),
          GestureDetector(
            onTap: () {
              _multiSelectController.selectAll(currentPageGames);
            },
            child: Text('全选',
                style: TextStyle(
                    fontSize: GlassConstants.fontTitle,
                    color: AppTheme.getPrimaryColor(context))),
          ),
          const SizedBox(width: GlassConstants.spacingMedium),
          GestureDetector(
            onTap: () {
              _multiSelectController.invertSelection(currentPageGames);
            },
            child: Text('反选',
                style: TextStyle(
                    fontSize: GlassConstants.fontTitle,
                    color: AppTheme.getPrimaryColor(context))),
          ),
          const SizedBox(width: GlassConstants.spacingMedium),
          GestureDetector(
            onTap: () => _multiSelectController.exitMultiSelectMode(),
            child: Text('取消选择',
                style: TextStyle(
                    fontSize: GlassConstants.fontTitle,
                    color: AppTheme.getTextSecondary(context))),
          ),
          const SizedBox(width: GlassConstants.spacingLarge),
          Text(
            '已选择 ${_multiSelectController.selectedCount} 项',
            style: TextStyle(
                fontSize: GlassConstants.fontTitle,
                fontWeight: AppTypography.medium,
                color: AppTheme.getPrimaryColor(context)),
          ),
        ],
      ),
    );
  }

  Widget _buildPageNavigation(int totalPages) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingComfortable,
          vertical: GlassConstants.spacingInline),
      decoration: BoxDecoration(
        color: AppTheme.getSurfaceColor(context).withValues(alpha: 0.5),
        border: Border(
            top: BorderSide(
                color:
                    AppTheme.getBorderColor(context).withValues(alpha: 0.2))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _buildPageButton(
              Icons.chevron_left,
              _currentPage > 0
                  ? () => _updateCurrentPage(_currentPage - 1)
                  : null),
          const SizedBox(width: GlassConstants.spacingSmall),
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: GlassConstants.spacingCompact,
                vertical: GlassConstants.spacingTight),
            decoration: BoxDecoration(
              color: AppTheme.getPrimaryColor(context).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(GlassConstants.radiusCompact),
            ),
            child: Text('${_currentPage + 1} / $totalPages',
                style: TextStyle(
                    fontSize: GlassConstants.fontBody,
                    fontWeight: AppTypography.medium,
                    color: AppTheme.getPrimaryColor(context))),
          ),
          const SizedBox(width: GlassConstants.spacingSmall),
          _buildPageButton(
              Icons.chevron_right,
              _currentPage < totalPages - 1
                  ? () => _updateCurrentPage(_currentPage + 1)
                  : null),
          const SizedBox(width: GlassConstants.spacingMedium),
          SizedBox(
            width: 80,
            height: 30,
            child: TextField(
              controller: _pageJumpController,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              decoration: InputDecoration(
                hintText: '页码',
                hintStyle: TextStyle(
                    fontSize: GlassConstants.fontSmall,
                    color: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.5)),
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: GlassConstants.spacingComfortable,
                    vertical: GlassConstants.spacingInline),
                filled: true,
                fillColor:
                    AppTheme.getBackgroundColor(context).withValues(alpha: 0.3),
                border: OutlineInputBorder(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusCompact),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusCompact),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusCompact),
                  borderSide: BorderSide(
                      color: AppTheme.getPrimaryColor(context)
                          .withValues(alpha: 0.5)),
                ),
                isDense: true,
              ),
              style: TextStyle(
                  fontSize: GlassConstants.fontSmall,
                  color: AppTheme.getTextPrimary(context)),
              onSubmitted: (value) {
                final page = int.tryParse(value);
                if (page != null && page >= 1 && page <= totalPages) {
                  _updateCurrentPage(page - 1);
                }
                _pageJumpController.clear();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPageButton(IconData icon, VoidCallback? onPressed) {
    return AppActionSurface(
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.all(GlassConstants.spacingTight),
        decoration: BoxDecoration(
          color: onPressed != null
              ? AppTheme.getPrimaryColor(context).withValues(alpha: 0.15)
              : AppTheme.getBackgroundColor(context).withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(GlassConstants.radiusTight),
        ),
        child: Icon(icon,
            size: GlassConstants.iconAction,
            color: onPressed != null
                ? AppTheme.getPrimaryColor(context)
                : AppTheme.getTextSecondary(context).withValues(alpha: 0.4)),
      ),
    );
  }

  Widget _buildGameList(List<Game> displayedGames, int totalCount) {
    if (totalCount == 0 && widget.games.isNotEmpty) {
      return Semantics(
        liveRegion: true,
        label: '没有找到匹配的游戏，可清除搜索后查看全部',
        child: EmptyStateWidget(
          icon: Icons.search_off_outlined,
          message: '没有找到匹配的游戏',
          subMessage: '当前搜索：${_searchController.text.trim()}',
          subMessageMaxLines: 2,
          action: TextButton.icon(
            onPressed: _clearSearch,
            icon: const Icon(Icons.clear),
            label: const Text('清除搜索'),
          ),
        ),
      );
    }
    if (totalCount == 0) {
      return EmptyStateWidget(
        icon: Icons.videogame_asset_off_outlined,
        message: '暂无游戏',
        subMessage: '请先在设置中配置并扫描游戏库',
        action: TextButton(
          onPressed: () =>
              showSettingsDialog(context, ref, targetItem: '游戏库设置'),
          child: const Text('打开游戏库设置'),
        ),
      );
    }

    return AppMotionValue(
      key: ValueKey((_viewMode, _currentPage)),
      begin: 0,
      target: 1,
      duration: AppMotion.fast,
      builder: (context, value, child) =>
          Transform.translate(offset: Offset(0, (1 - value) * 4), child: child),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: _onScroll,
        child: _viewMode == ViewMode.list
            ? _buildListView(displayedGames)
            : _buildPosterView(displayedGames),
      ),
    );
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {});
    _searchFocus.requestFocus();
  }

  void _locateGame(int id) {
    final sorted = _getFilteredAndSortedGames();
    final index = sorted.indexWhere((game) => game.id == id);
    if (index < 0) {
      AppTheme.showGlassToast(context, message: '该游戏不在当前筛选结果中');
      return;
    }
    final paginated = _paginationMode == PaginationMode.paginated;
    setState(() {
      _locatedId = id;
      _locationSequence++;
      if (!paginated && _infiniteScrollCount <= index)
        _infiniteScrollCount = index + _itemsPerPage;
    });
    if (paginated) _updateCurrentPage(index ~/ _itemsPerPage);
    final sequence = _locationSequence;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && sequence == _locationSequence) {
        seekListIndex(
            _locationScroll, paginated ? index % _itemsPerPage : index,
            stride: _viewMode == ViewMode.list ? 2 : 1,
            isCurrent: () => mounted && sequence == _locationSequence);
      }
    });
  }

  Widget _gameFeedback(Game game, Widget child) {
    child = Focus(
        focusNode:
            _gameFocus.putIfAbsent(game.id ?? game.path, () => FocusNode()),
        onKeyEvent: (node, event) {
          if (node.hasPrimaryFocus &&
              event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.enter) {
            if (_multiSelectController.isMultiSelectMode) {
              if (HardwareKeyboard.instance.isShiftPressed) {
                _multiSelectController.selectRange(
                    game, _getFilteredAndSortedGames());
              } else {
                _multiSelectController.toggleSelection(game);
              }
            } else {
              _showGameDetail(game);
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: child);
    final error = _rowErrors[game.id];
    if (error != null)
      child = Stack(children: [
        child,
        Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Material(
                color: AppTheme.getSurfaceColor(context),
                child: Text(error,
                    style: const TextStyle(color: AppTheme.errorColor))))
      ]);
    if (game.id != null && game.id == _locatedId)
      child = ResultLocation(key: ValueKey(_locationSequence), child: child);
    else if (_updatedIds[game.id] case final revision?)
      child = ResultLocation(
          key: ValueKey((game.id, revision)), reveal: false, child: child);
    if (widget.routeIndex != 3) return child;
    return AppMotionValue(
        target: _leaving.contains(game.id) ? 0 : 1,
        duration: AppMotion.fast,
        builder: (context, value, content) => ClipRect(
            child: Align(
                heightFactor: value,
                child: Opacity(opacity: value, child: content))),
        child: child);
  }

  Future<void> _toggleGameFavorite(Game game) async {
    final id = game.id;
    if (id == null || !_favoriteWrites.add(id)) return;
    try {
      await ref
          .read(gameRepositoryProvider)
          .updateFavoriteStatus(id, !game.isFavorite);
      if (!mounted) return;
      _rowErrors.remove(id);
      if (widget.routeIndex == 3 && game.isFavorite) {
        setState(() => _leaving.add(id));
        await Future<void>.delayed(AppMotion.duration(context, AppMotion.fast));
        if (!mounted) return;
        final original = _getFilteredAndSortedGames();
        final oldIndex = original.indexWhere((item) => item.id == id);
        final games =
            original.where((item) => !_leaving.contains(item.id)).toList();
        if (games.isNotEmpty) {
          final next = games[oldIndex.clamp(0, games.length - 1)];
          _gameFocus[next.id ?? next.path]?.requestFocus();
        }
      }
      _refreshGames();
      _refreshFavorites();
    } catch (error) {
      if (mounted) setState(() => _rowErrors[id] = '收藏更新失败：$error');
    } finally {
      _favoriteWrites.remove(id);
    }
  }

  Widget _buildListView(List<Game> games) {
    return LayoutBuilder(builder: (context, constraints) {
      final coverWidth = (constraints.maxWidth * 0.2).clamp(100.0, 200.0);
      final coverHeight = coverWidth * 9 / 16;
      return ListView.separated(
        key: PageStorageKey(
            ('games', widget.routeIndex, _viewMode, _currentPage)),
        controller: _locationScroll,
        findChildIndexCallback: (key) {
          final index =
              games.indexWhere((game) => ValueKey(game.id ?? game.path) == key);
          return index < 0 ? null : index * 2;
        },
        primary: false,
        padding: const EdgeInsets.all(GlassConstants.spacingMedium),
        itemCount: games.length,
        separatorBuilder: (_, __) => Divider(
            height: 1,
            color: AppTheme.getBorderColor(context).withValues(alpha: 0.3)),
        itemBuilder: (context, index) => LayoutReflow(
            key: ValueKey(games[index].id ?? games[index].path),
            revision: _reflowRevision,
            child: StaggeredItem(
              index: index,
              animate: _enteredGames.add(games[index].path) &&
                  Scrollable.of(context).position.pixels == 0,
              child: _gameFeedback(games[index],
                  _buildListItem(games[index], coverWidth, coverHeight)),
            )),
      );
    });
  }

  Widget _buildListItem(Game game,
      [double coverWidth = 120, double coverHeight = 68]) {
    if (!game.isCleared)
      return _buildListItemResolved(game, false, coverWidth, coverHeight);
    return _buildBackupStatus(
        game,
        (value) =>
            _buildListItemResolved(game, value, coverWidth, coverHeight));
  }

  Widget _buildListItemResolved(
      Game game, bool isBackupOnly, double coverWidth, double coverHeight) {
    final isSelected = _multiSelectController.isSelected(game);
    return GestureDetector(
      onSecondaryTapUp: (details) =>
          _showContextMenu(context, details.globalPosition, game),
      onDoubleTap: ref.read(doubleClickLaunchProvider)
          ? () => _launchGameFromList(game)
          : null,
      child: Container(
        decoration: isSelected
            ? BoxDecoration(
                borderRadius:
                    BorderRadius.circular(GlassConstants.radiusMedium),
                border: Border.all(
                    color: AppTheme.getPrimaryColor(context),
                    width: GlassConstants.spacingMicro),
              )
            : null,
        child: InkWell(
          onTap: () {
            if (_multiSelectController.isMultiSelectMode) {
              final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
              if (isShiftPressed) {
                setState(() => _multiSelectController.selectRange(
                    game, _getFilteredAndSortedGames()));
              } else {
                setState(() => _multiSelectController.toggleSelection(game));
              }
            } else {
              _showGameDetail(game);
            }
          },
          borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                vertical: GlassConstants.spacingInline,
                horizontal: GlassConstants.spacingControl),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusSmall),
                  child: SizedBox(
                    width: coverWidth,
                    height: coverHeight,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _buildGameCover(game,
                            fit: BoxFit.cover,
                            borderRadius: BorderRadius.circular(
                                GlassConstants.radiusSmall)),
                        if (isBackupOnly)
                          Positioned(
                            top: 4,
                            left: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: GlassConstants.spacingTight,
                                  vertical: GlassConstants.spacingMicro),
                              decoration: BoxDecoration(
                                color: AppTheme.getOverlayColor(context),
                                borderRadius: BorderRadius.circular(
                                    GlassConstants.radiusCompact),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.cloud_queue,
                                    size: GlassConstants.iconSmall,
                                    color: AppTheme.lightForegroundColor
                                        .withValues(alpha: 0.7),
                                  ),
                                  SizedBox(width: GlassConstants.spacingMicro),
                                  Text(
                                    '仅备份',
                                    style: TextStyle(
                                      fontSize: GlassConstants.fontControl,
                                      color: AppTheme.lightForegroundColor
                                          .withValues(alpha: 0.7),
                                      fontWeight: AppTypography.medium,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (game.isCleared)
                          Positioned(
                            top: 4,
                            left: isBackupOnly ? 70 : 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: GlassConstants.spacingTight,
                                  vertical: GlassConstants.spacingMicro),
                              decoration: BoxDecoration(
                                color: AppTheme.getStarColor(context)
                                    .withValues(alpha: 0.9),
                                borderRadius: BorderRadius.circular(
                                    GlassConstants.radiusCompact),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: const [
                                  Icon(Icons.emoji_events,
                                      size: GlassConstants.iconSmall,
                                      color: AppTheme.lightForegroundColor),
                                  SizedBox(width: GlassConstants.spacingMicro),
                                  Text('通关',
                                      style: TextStyle(
                                          fontSize: GlassConstants.fontControl,
                                          color: AppTheme.lightForegroundColor,
                                          fontWeight: AppTypography.semibold)),
                                ],
                              ),
                            ),
                          )
                        else if (game.isPlayed &&
                            !isBackupOnly &&
                            widget.contextMenuMode == ContextMenuMode.games)
                          Positioned(
                            top: 4,
                            left: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: GlassConstants.spacingTight,
                                  vertical: GlassConstants.spacingMicro),
                              decoration: BoxDecoration(
                                color: AppTheme.getPrimaryColor(context)
                                    .withValues(alpha: 0.8),
                                borderRadius: BorderRadius.circular(
                                    GlassConstants.radiusCompact),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.check_circle_outline,
                                      size: GlassConstants.iconSmall,
                                      color: AppTheme.getOnPrimaryColor(context)
                                          .withValues(alpha: 0.7)),
                                  SizedBox(width: GlassConstants.spacingMicro),
                                  Text(
                                    '玩过',
                                    style: TextStyle(
                                      fontSize: GlassConstants.fontControl,
                                      color: AppTheme.getOnPrimaryColor(context)
                                          .withValues(alpha: 0.7),
                                      fontWeight: AppTypography.medium,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: GlassConstants.spacingControl),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(game.title ?? '未命名',
                          style: TextStyle(
                              fontWeight: AppTypography.semibold,
                              fontSize: GlassConstants.fontSection,
                              color: AppTheme.getCardTitleColor(context)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      if (game.pathMissing)
                        const Text('路径失效',
                            style: TextStyle(
                                color: AppTheme.warningColor,
                                fontSize: GlassConstants.fontSmall)),
                      if (game.tags.isNotEmpty) ...[
                        const SizedBox(height: GlassConstants.spacingTight),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: game.tags.map((tag) {
                            return GestureDetector(
                              onTap: () {
                                if (widget.onTagTap != null) {
                                  widget.onTagTap!(tag);
                                }
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: GlassConstants.spacingTight,
                                    vertical: GlassConstants.spacingMicro),
                                decoration: BoxDecoration(
                                  color: AppTheme.getPrimaryColor(context)
                                      .withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(
                                      GlassConstants.radiusCompact),
                                ),
                                child: Text(tag.name,
                                    style: TextStyle(
                                        fontSize: GlassConstants.fontTitle,
                                        color:
                                            AppTheme.getPrimaryColor(context))),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                      if (game.intro != null && game.intro!.isNotEmpty) ...[
                        const SizedBox(height: GlassConstants.spacingTiny),
                        Text(game.intro!,
                            style: TextStyle(
                                fontSize: GlassConstants.fontControl,
                                color: AppTheme.getTextSecondary(context)
                                    .withValues(alpha: 0.6)),
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: GlassConstants.spacingCompact),
                _buildFavoriteButton(game),
                const SizedBox(width: GlassConstants.spacingSmall),
                _buildPlayInfo(game),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPosterView(List<Game> games) {
    final isFixed = ref.watch(isFixedColumnCountProvider);
    final fixedCount = ref.watch(fixedColumnCountProvider);
    final coverAspectRatio = ref.watch(posterCoverAspectRatioProvider);
    final crossAxisCount = isFixed ? fixedCount.clamp(2, 8) : 3;

    return LayoutBuilder(builder: (context, constraints) {
      final totalSpacing = (crossAxisCount - 1) * 16.0 + 32.0;
      final itemWidth = (constraints.maxWidth - totalSpacing) / crossAxisCount;
      // 卡片宽度由列数控制，比例只改变海报图片高度。
      final imageHeight = itemWidth / coverAspectRatio;
      final titleAreaHeight = 62.0;
      final itemHeight = imageHeight + titleAreaHeight;
      final aspectRatio = itemWidth / itemHeight;

      // 根据实际可用高度计算海报模式每页数量
      final rows =
          (constraints.maxHeight / (itemHeight + 16)).floor().clamp(1, 10);
      final newItemsPerPage = (rows * crossAxisCount).clamp(1, 50);
      final anchor = _posterAnchorIndex ?? _currentPage * _posterItemsPerPage;
      _posterAnchorIndex = null;
      if (newItemsPerPage != _posterItemsPerPage) {
        final savedIndex =
            _savedPage < 0 ? null : _savedPage * _posterItemsPerPage;
        _posterItemsPerPage = newItemsPerPage;
        if (_paginationMode == PaginationMode.paginated) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted ||
                _viewMode != ViewMode.poster ||
                _paginationMode != PaginationMode.paginated ||
                _posterItemsPerPage != newItemsPerPage) return;
            if (savedIndex != null) _savedPage = savedIndex ~/ newItemsPerPage;
            _updateCurrentPage(anchor ~/ newItemsPerPage);
          });
        }
      }

      return GridView.builder(
        key: PageStorageKey(
            ('games', widget.routeIndex, _viewMode, _currentPage)),
        controller: _locationScroll,
        findChildIndexCallback: (key) {
          final index =
              games.indexWhere((game) => ValueKey(game.id ?? game.path) == key);
          return index < 0 ? null : index;
        },
        primary: false,
        padding: const EdgeInsets.all(GlassConstants.spacingMedium),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
          childAspectRatio: aspectRatio,
        ),
        itemCount: games.length,
        itemBuilder: (context, index) => LayoutReflow(
            key: ValueKey(games[index].id ?? games[index].path),
            revision: _reflowRevision,
            child: StaggeredItem(
              index: index,
              animate: _enteredGames.add(games[index].path) &&
                  Scrollable.of(context).position.pixels == 0,
              child:
                  _gameFeedback(games[index], _buildPosterItem(games[index])),
            )),
      );
    });
  }

  Widget _buildBackupStatus(Game game, Widget Function(bool) builder) {
    return FutureBuilder<bool>(
      future: _backupChecks.putIfAbsent(game.path, () async {
        try {
          return await _isBackupOnly(game);
        } catch (error, stackTrace) {
          AppLogger.instance
              .error('GameList', '检查通关目录失败: id=${game.id}', error, stackTrace);
          return true;
        }
      }),
      builder: (context, snapshot) => builder(snapshot.data ?? false),
    );
  }

  Widget _buildPosterItem(Game game) {
    if (!game.isCleared) return _buildPosterItemResolved(game, false);
    return _buildBackupStatus(
        game, (value) => _buildPosterItemResolved(game, value));
  }

  Widget _buildPosterItemResolved(Game game, bool isBackupOnly) {
    final isSelected = _multiSelectController.isSelected(game);
    return GestureDetector(
      onSecondaryTapUp: (details) =>
          _showContextMenu(context, details.globalPosition, game),
      onDoubleTap: ref.read(doubleClickLaunchProvider)
          ? () => _launchGameFromList(game)
          : null,
      child: Container(
        decoration: isSelected
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(GlassConstants.radiusLarge),
                border: Border.all(
                    color: AppTheme.getPrimaryColor(context),
                    width: GlassConstants.spacingMicro),
              )
            : null,
        child: GlassCard(
          enableHoverEffect: !isSelected,
          padding: EdgeInsets.zero,
          onTap: () {
            if (_multiSelectController.isMultiSelectMode) {
              final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
              if (isShiftPressed) {
                setState(() => _multiSelectController.selectRange(
                    game, _getFilteredAndSortedGames()));
              } else {
                setState(() => _multiSelectController.toggleSelection(game));
              }
            } else {
              _showGameDetail(game);
            }
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.vertical(
                      top: Radius.circular(GlassConstants.radiusLarge)),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildGameCover(game,
                          fit: BoxFit.cover,
                          borderRadius: BorderRadius.vertical(
                              top:
                                  Radius.circular(GlassConstants.radiusLarge))),
                      if (isBackupOnly)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: GlassConstants.spacingSmall,
                                vertical: GlassConstants.spacingTiny),
                            decoration: BoxDecoration(
                              color: AppTheme.getOverlayColor(context),
                              borderRadius: BorderRadius.circular(
                                  GlassConstants.radiusSmall),
                              border: Border.all(
                                color: AppTheme.getBorderLightColor(context)
                                    .withValues(alpha: 0.2),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.cloud_queue,
                                  size: GlassConstants.iconSmall,
                                  color: AppTheme.lightForegroundColor
                                      .withValues(alpha: 0.7),
                                ),
                                SizedBox(width: GlassConstants.spacingTiny),
                                Text(
                                  '仅备份',
                                  style: TextStyle(
                                    fontSize: GlassConstants.fontControl,
                                    color: AppTheme.lightForegroundColor
                                        .withValues(alpha: 0.7),
                                    fontWeight: AppTypography.medium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (game.isCleared)
                        Positioned(
                          top: 8,
                          left: isBackupOnly ? 110 : 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: GlassConstants.spacingSmall,
                                vertical: GlassConstants.spacingTiny),
                            decoration: BoxDecoration(
                              color: AppTheme.getStarColor(context)
                                  .withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(
                                  GlassConstants.radiusSmall),
                              border: Border.all(
                                  color: AppTheme.getBorderLightColor(context)
                                      .withValues(alpha: 0.2)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: const [
                                Icon(Icons.emoji_events,
                                    size: GlassConstants.iconSmall,
                                    color: AppTheme.lightForegroundColor),
                                SizedBox(width: GlassConstants.spacingTiny),
                                Text('通关',
                                    style: TextStyle(
                                        fontSize: GlassConstants.fontControl,
                                        color: AppTheme.lightForegroundColor,
                                        fontWeight: AppTypography.semibold)),
                              ],
                            ),
                          ),
                        )
                      else if (game.isPlayed &&
                          !isBackupOnly &&
                          widget.contextMenuMode == ContextMenuMode.games)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: GlassConstants.spacingSmall,
                                vertical: GlassConstants.spacingTiny),
                            decoration: BoxDecoration(
                              color: AppTheme.getPrimaryColor(context)
                                  .withValues(alpha: 0.8),
                              borderRadius: BorderRadius.circular(
                                  GlassConstants.radiusSmall),
                              border: Border.all(
                                  color: AppTheme.getBorderLightColor(context)
                                      .withValues(alpha: 0.2)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.check_circle_outline,
                                    size: GlassConstants.iconSmall,
                                    color: AppTheme.getOnPrimaryColor(context)
                                        .withValues(alpha: 0.7)),
                                SizedBox(width: GlassConstants.spacingTiny),
                                Text(
                                  '玩过',
                                  style: TextStyle(
                                    fontSize: GlassConstants.fontControl,
                                    color: AppTheme.getOnPrimaryColor(context)
                                        .withValues(alpha: 0.7),
                                    fontWeight: AppTypography.medium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Positioned(
                        top: 8,
                        right: 8,
                        child: GestureDetector(
                          onTap: () => _toggleGameFavorite(game),
                          child: Container(
                            padding: const EdgeInsets.all(
                                GlassConstants.spacingTight),
                            decoration: BoxDecoration(
                              color: AppTheme.getOverlayColor(context)
                                  .withValues(alpha: 0.7),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppTheme.getBorderLightColor(context)
                                    .withValues(alpha: 0.15),
                              ),
                            ),
                            child: Icon(
                              game.isFavorite
                                  ? Icons.favorite
                                  : Icons.favorite_border,
                              size: GlassConstants.iconControl,
                              color: game.isFavorite
                                  ? AppTheme.getFavoriteColor(context)
                                  : AppTheme.lightForegroundColor
                                      .withValues(alpha: 0.7),
                            ),
                          ),
                        ),
                      ),
                      if (game.rating > 0)
                        Positioned(
                          bottom: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: GlassConstants.spacingTight,
                                vertical: GlassConstants.spacingTiny),
                            decoration: BoxDecoration(
                              color: AppTheme.getOverlayColor(context)
                                  .withValues(alpha: 0.7),
                              borderRadius: BorderRadius.circular(
                                  GlassConstants.radiusCompact),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: List.generate(5, (index) {
                                final starValue = index + 1;
                                if (game.rating >= starValue) {
                                  return Icon(Icons.star,
                                      size: GlassConstants.iconControl,
                                      color: AppTheme.getStarColor(context));
                                } else if (game.rating >= starValue - 0.5) {
                                  return Icon(Icons.star_half,
                                      size: GlassConstants.iconControl,
                                      color: AppTheme.getStarColor(context));
                                } else {
                                  return Icon(Icons.star_border,
                                      size: GlassConstants.iconControl,
                                      color: AppTheme.getSurfaceColor(context)
                                          .withValues(alpha: 0.5));
                                }
                              }),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: GlassConstants.spacingInline,
                    vertical: GlassConstants.spacingInline),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Text(
                      game.title ?? '未命名',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: GlassConstants.fontTitle,
                          fontWeight: AppTypography.semibold,
                          height: AppTypography.labelHeight,
                          color: AppTheme.getCardTitleColor(context)),
                    ),
                    if (game.pathMissing)
                      const Text('路径失效',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: AppTheme.warningColor,
                              fontSize: GlassConstants.fontSmall)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGameCover(Game game,
      {double? width,
      double? height,
      BoxFit fit = BoxFit.cover,
      BorderRadius borderRadius = BorderRadius.zero}) {
    final noImageMode = ref.watch(noImageModeProvider);
    if (noImageMode) {
      return SizedBox.expand(
        child: Container(
          color: AppTheme.getBackgroundColor(context).withValues(alpha: 0.3),
          child: Center(
              child: Icon(Icons.videogame_asset,
                  size: GlassConstants.iconPlaceholder,
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.25))),
        ),
      );
    }

    final coverIndex = game.coverIndex
        .clamp(0, game.images.length > 0 ? game.images.length - 1 : 0);
    final coverPath =
        game.images.isNotEmpty ? game.images[coverIndex].imagePath : null;

    if (coverPath == null) {
      return _buildCoverPlaceholder(width, height);
    }

    final ImageProvider source;
    if (coverPath.startsWith('http://') || coverPath.startsWith('https://')) {
      source = NetworkImage(coverPath);
    } else {
      source = FileImage(File(coverPath));
    }
    final cacheWidth = ref.watch(coverMemorySavingProvider) ? 768 : null;
    return PictureOrigin(
        origins: _coverOrigins,
        identity: (game.id ?? game.path, coverPath),
        borderRadius: borderRadius,
        child: Image(
          key: ValueKey((
            coverPath,
            game.images[coverIndex].id,
            _coverRevisions[game.id ?? game.path] ?? 0,
            cacheWidth
          )),
          image: ResizeImage.resizeIfNeeded(cacheWidth, null, source),
          width: width,
          height: height,
          fit: fit,
          frameBuilder: appImageFrameBuilder,
          errorBuilder: (_, __, ___) => _buildCoverPlaceholder(width, height),
        ));
  }

  Widget _buildCoverPlaceholder(double? width, double? height) {
    return Container(
      width: width,
      height: height,
      color: AppTheme.getBackgroundColor(context).withValues(alpha: 0.3),
      child: Center(
          child: Icon(Icons.videogame_asset,
              size: (width ?? 70) * 0.5,
              color:
                  AppTheme.getTextSecondary(context).withValues(alpha: 0.25))),
    );
  }

  Widget _buildFavoriteButton(Game game) {
    return GestureDetector(
      onTap: () => _toggleGameFavorite(game),
      child: AppSelectedMark(
          selected: game.isFavorite,
          child: Icon(
            game.isFavorite ? Icons.favorite : Icons.favorite_border,
            size: GlassConstants.iconMedium,
            color: game.isFavorite
                ? AppTheme.getFavoriteColor(context)
                : AppTheme.getTextSecondary(context).withValues(alpha: 0.4),
          )),
    );
  }

  Widget _buildPlayInfo(Game game) {
    String infoText;
    if (game.isPlayed) {
      infoText = '已玩 ${game.playCount}次';
    } else {
      infoText = '未游玩';
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(infoText,
            style: TextStyle(
                fontSize: GlassConstants.fontBody,
                color: game.isPlayed
                    ? AppTheme.successColor
                    : AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.5))),
        if (game.lastPlayedTime != null) ...[
          const SizedBox(height: GlassConstants.spacingMicro),
          Text(_formatDate(game.lastPlayedTime!),
              style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.4))),
        ],
      ],
    );
  }

  Future<void> _launchGameFromList(Game game) async {
    final launchService = ref.read(gameLaunchServiceProvider);

    var result = await launchService.launch(game);
    if (result.localeEmulatorMissing && mounted) {
      AppTheme.showGlassToast(
        context,
        message: 'LEProc.exe 不存在，已回退为普通启动',
        icon: Icons.warning_amber,
        iconColor: AppTheme.warningColor,
      );
    }

    if (!result.launched && result.error == null && mounted) {
      final manualResult = await _pickManualLauncherAndLaunch(result.game);
      if (manualResult == null) {
        _refreshAfterLaunch();
        return;
      }
      result = manualResult;
    }

    if (!result.launched) {
      if (mounted) {
        final message =
            result.error == null ? '未找到游戏启动器' : '启动失败: ${result.error}';
        AppTheme.showGlassToast(
          context,
          message: message,
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor,
        );
      }
      _refreshAfterLaunch();
      return;
    }

    final tracked = await PlayTimeTracker.startTracking(
      result.game,
      processSnapshotBefore: result.processSnapshotBefore,
      launchedPath: result.launchedPath,
      trackingHintPath: result.trackingHintPath,
      launcherWasLocked: result.launcherWasLocked,
      startedProcessId: result.startedProcessId,
    );

    if (!tracked && mounted) {
      AppTheme.showGlassToast(
        context,
        message: '未检测到游戏进程，本次未计时',
        icon: Icons.warning_amber,
        iconColor: AppTheme.warningColor,
      );
    }

    _refreshAfterLaunch();
  }

  Future<GameLaunchResult?> _pickManualLauncherAndLaunch(Game game) async {
    final result = await FilePicker.pickFiles(
      dialogTitle: '选择游戏启动器',
      type: FileType.any,
      initialDirectory: game.path,
    );

    if (result == null ||
        result.files.isEmpty ||
        result.files.first.path == null) {
      await _openGameFolder(game.path);
      return null;
    }

    return ref.read(gameLaunchServiceProvider).launch(
          game,
          manualLauncherPath: result.files.first.path!,
        );
  }

  Future<void> _openGameFolder(String gamePath) async {
    try {
      await Process.run('explorer.exe', [gamePath]);
    } catch (_) {
      // 文件夹打开失败时静默处理，避免遮挡主流程。
    }
  }

  void _refreshAfterLaunch() {
    ref.invalidate(allGamesProvider);
    ref.invalidate(playedGamesProvider);
    ref.invalidate(favoriteGamesProvider);
  }

  void _showGameDetail(Game game) {
    if (_detailOpen) return;
    _coverOrigins.cancelFlight();
    _lastOpenedGame = game;
    if (widget.onGameTap != null) {
      widget.onGameTap!(game);
      return;
    }
    _detailOpen = true;
    final coverPath = game.images.isEmpty
        ? null
        : game
            .images[game.coverIndex.clamp(0, game.images.length - 1)].imagePath;
    final coverIdentity = (game.id ?? game.path, coverPath);
    final sourceBounds =
        coverPath == null ? null : _coverOrigins.visibleBounds(coverIdentity);
    final screenSize = MediaQuery.sizeOf(context);
    final targetBounds = Rect.fromLTWH(
      screenSize.width * 0.05 + GlassConstants.spacingComfortable,
      screenSize.height * 0.05 +
          GlassConstants.spacingMedium * 2 +
          GlassConstants.iconSection +
          1 +
          GlassConstants.spacingComfortable,
      320 - GlassConstants.spacingComfortable * 2,
      200,
    );
    final transitionDuration = sourceBounds == null
        ? null
        : AppMotion.frameAlignedDuration(
            context,
            pictureFlightDuration(
              sourceBounds,
              targetBounds,
              minimum: AppMotion.duration(context, AppMotion.medium),
            ),
          );
    final reverseTransitionDuration = sourceBounds == null
        ? null
        : AppMotion.frameAlignedDuration(
            context,
            pictureFlightDuration(
              sourceBounds,
              targetBounds,
              minimum: AppMotion.duration(context, AppMotion.fast),
            ),
          );
    final coverFile = coverPath == null ||
            coverPath.startsWith('http://') ||
            coverPath.startsWith('https://')
        ? null
        : File(coverPath);
    final coverRevision = game.id ?? game.path;
    final originalCoverStamp = _coverFileStamp(coverFile);
    showPictureDialog<Tag>(
      context,
      (dialogContext) => GameDetailDialog(
        game: game,
        onContextMenu: (menuContext, position, onEdit) => _showContextMenu(
          menuContext,
          position,
          game,
          onEdit: onEdit,
        ),
        coverOrigin: () => _coverOrigins.visible(coverIdentity),
        openingCover: coverPath,
        onTagTap: (tag) => Navigator.of(dialogContext).pop(tag),
      ),
      transitionDuration: transitionDuration,
      reverseTransitionDuration: reverseTransitionDuration,
    ).then((tag) async {
      final before = await originalCoverStamp;
      final after = await _coverFileStamp(coverFile);
      final coverChanged = before != null && after != null && before != after;
      if (coverChanged && coverFile != null) {
        final image = FileImage(coverFile);
        await Future.wait([
          image.evict(),
          ResizeImage(image, width: 768).evict(),
        ]);
      }
      _detailOpen = false;
      if (!mounted) return;
      _gameFocus[game.id ?? game.path]?.requestFocus();
      setState(() {
        _locatedId = game.id;
        _locationSequence++;
        if (coverChanged) {
          _coverRevisions[coverRevision] =
              (_coverRevisions[coverRevision] ?? 0) + 1;
        }
      });
      if (tag != null && widget.onTagTap != null) {
        widget.onTagTap!(tag);
      }
    });
  }

  Future<(int, int)?> _coverFileStamp(File? file) async {
    if (file == null) return null;
    try {
      final stat = await file.stat();
      return (stat.modified.microsecondsSinceEpoch, stat.size);
    } on FileSystemException {
      return null;
    }
  }

  /// 获取菜单配置
  ContextMenuConfig _getMenuConfig() {
    final mode =
        widget.contextMenuMode == ContextMenuMode.played || widget.isClearedPage
            ? 'played'
            : 'games';
    if (mode == 'played') {
      return ref.read(contextMenuPlayedProvider);
    }
    return ref.read(contextMenuGamesProvider);
  }

  /// 获取启用的菜单项顺序
  List<String> _getEnabledMenuOrder() {
    return _getMenuConfig().enabledItems.map((i) => i.id).toList();
  }

  void _showContextMenu(BuildContext context, Offset position, Game game,
      {VoidCallback? onEdit}) async {
    if (!context.mounted) return;
    final storedPath = game.isCleared && game.id != null
        ? await ref.read(gameRepositoryProvider).getStoredGamePath(game.id!) ??
            game.path
        : game.path;
    final relocate = game.isCleared
        ? !await Directory(storedPath).exists()
        : game.pathMissing;
    if (!context.mounted) return;
    final isMultiSelect = _multiSelectController.isMultiSelectMode;

    // 获取菜单配置
    final menuOrder = _getEnabledMenuOrder();

    // 定义所有可能的菜单项
    final allItems = <String, PopupMenuItem<String>>{};

    if (onEdit != null) {
      allItems['edit'] = PopupMenuItem(
          value: 'edit',
          child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.edit_outlined,
                  size: GlassConstants.iconAction,
                  color: AppTheme.getPrimaryColor(context)),
              title: const Text('进入编辑模式')));
    }

    allItems['open_folder'] = PopupMenuItem(
        value: 'open_folder',
        child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.folder_open, size: GlassConstants.iconAction),
            title: const Text('打开文件夹')));

    if (!isMultiSelect) {
      allItems['move_folder'] = PopupMenuItem(
          value: 'move_folder',
          child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                  relocate ? Icons.folder_open_outlined : Icons.drive_file_move,
                  size: GlassConstants.iconAction,
                  color: AppTheme.getPrimaryColor(context)),
              title: Text(relocate ? '重新定位' : '移动文件夹')));
    }

    if (widget.contextMenuMode == ContextMenuMode.played &&
        game.savePath != null &&
        game.savePath!.isNotEmpty &&
        !isMultiSelect) {
      allItems['open_save'] = PopupMenuItem(
          value: 'open_save',
          child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.folder_special,
                  size: GlassConstants.iconAction,
                  color: AppTheme.getPrimaryColor(context)),
              title: const Text('存档管理')));
    }

    allItems['favorite'] = PopupMenuItem(
        value: 'favorite',
        child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
                game.isFavorite ? Icons.favorite : Icons.favorite_border,
                size: GlassConstants.iconAction,
                color: game.isFavorite
                    ? AppTheme.getFavoriteColor(context)
                    : null),
            title: Text(game.isFavorite ? '取消收藏' : '添加收藏')));

    allItems['played'] = PopupMenuItem(
        value: 'played',
        child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
                widget.contextMenuMode == ContextMenuMode.played
                    ? Icons.remove_circle_outline
                    : Icons.add_circle_outline,
                size: GlassConstants.iconAction),
            title: Text(widget.contextMenuMode == ContextMenuMode.played
                ? '减少游玩次数'
                : '增加游玩次数')));

    if (_hasCustomSeries()) {
      allItems['move_to_series'] = PopupMenuItem(
          value: 'move_to_series',
          child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.playlist_add,
                  size: GlassConstants.iconAction,
                  color: AppTheme.getPrimaryColor(context)),
              title: const Text('移入自定义系列')));
    }

    if (game.images.length > 1 && !isMultiSelect) {
      allItems['cover'] = PopupMenuItem(
          value: 'cover',
          child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.image, size: GlassConstants.iconAction),
              title:
                  Text('选择封面 (${game.coverIndex + 1}/${game.images.length})')));
    }

    if (!isMultiSelect) {
      allItems['review'] = PopupMenuItem(
          value: 'review',
          child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.rate_review_outlined,
                  size: GlassConstants.iconAction,
                  color: AppTheme.getPrimaryColor(context)),
              title: Text('评论',
                  style: TextStyle(color: AppTheme.getTextPrimary(context)))));
    }

    if (!widget.isClearedPage && !game.isCleared) {
      allItems['cleared'] = PopupMenuItem(
          value: 'cleared',
          child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.emoji_events,
                  size: GlassConstants.iconAction,
                  color: AppTheme.getStarColor(context)),
              title: Text('标记已通关',
                  style: TextStyle(color: AppTheme.getStarColor(context)))));
    }

    if (game.isCleared) {
      allItems['uncleared'] = PopupMenuItem(
          value: 'uncleared',
          child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.emoji_events_outlined,
                  size: GlassConstants.iconAction,
                  color: AppTheme.getTextSecondary(context)),
              title: Text('取消标记已通关',
                  style:
                      TextStyle(color: AppTheme.getTextSecondary(context)))));
    }

    allItems['blacklist'] = PopupMenuItem(
        value: 'blacklist',
        child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.block,
                size: GlassConstants.iconAction, color: AppTheme.warningOrange),
            title:
                Text('删除记录', style: TextStyle(color: AppTheme.warningOrange))));

    allItems['delete_folder'] = PopupMenuItem(
        value: 'delete_folder',
        child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.folder_delete_outlined,
                size: GlassConstants.iconAction, color: AppTheme.errorColor),
            title: const Text('删除本地文件夹',
                style: TextStyle(color: AppTheme.errorColor))));

    // 根据配置过滤和排序菜单项
    final filteredItems = <PopupMenuEntry<String>>[];
    bool hasDangerItem = false;

    if (onEdit != null) filteredItems.add(allItems['edit']!);

    for (final id in menuOrder) {
      if (allItems.containsKey(id)) {
        // 在危险项之前添加分隔线
        if ((id == 'blacklist' || id == 'delete_folder') && !hasDangerItem) {
          filteredItems.add(const PopupMenuDivider());
          hasDangerItem = true;
        }
        filteredItems.add(allItems[id]!);
      }
    }

    AppTheme.showGlassMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
          position.dx, position.dy, position.dx + 1, position.dy + 1),
      items: filteredItems,
    ).then((value) async {
      if (value == null) return;
      final repo = ref.read(gameRepositoryProvider);

      // 多选模式下对所有选中游戏执行操作，否则只对右键的游戏
      final List<Game> targets =
          (isMultiSelect && _multiSelectController.selectedCount > 1)
              ? _multiSelectController.selectedItems.toList()
              : [game];

      switch (value) {
        case 'edit':
          onEdit?.call();
          break;
        case 'open_folder':
          for (final g in targets) {
            await Process.run('explorer.exe', [g.path]);
          }
          break;
        case 'move_folder':
          final exists = await Directory(storedPath).exists();
          if (!mounted) return;
          if (!exists) {
            await _relocateGame(game, storedPath);
          } else {
            await _moveGameFolder(game, storedPath);
          }
          break;
        case 'favorite':
          final newFav = !game.isFavorite;
          for (final g in targets) {
            await repo.updateFavoriteStatus(g.id!, newFav);
          }
          _refreshGames();
          _refreshFavorites();
          break;
        case 'played':
          for (final g in targets) {
            if (widget.contextMenuMode == ContextMenuMode.played) {
              await repo.decrementPlayCount(g.id!);
            } else {
              await repo.incrementPlayCount(g.id!);
              _scanSavePathForGame(g);
            }
          }
          _refreshGames();
          _refreshPlayed();
          break;
        case 'cleared':
          for (final g in targets) {
            await _markAsCleared(g);
          }
          break;
        case 'uncleared':
          for (final g in targets) {
            await _unmarkAsCleared(g);
          }
          break;
        case 'review':
          _showReviewDialog(game);
          break;
        case 'move_to_series':
          _showMoveToSeriesDialog(targets);
          break;
        case 'cover':
          final selected = await showAppDialog<int>(
            context: context,
            builder: (ctx) => _CoverPickerDialog(game: game),
          );
          if (selected != null) {
            await repo.updateCoverIndex(game.id!, selected);
            _refreshGames();
          }
          break;
        case 'open_save':
          if (game.savePath != null && game.savePath!.isNotEmpty) {
            showAppDialog(
              context: context,
              builder: (ctx) => SaveManagementDialog(game: game),
            );
          }
          break;
        case 'blacklist':
          await _deleteGames(targets, folders: false);
          break;
        case 'delete_folder':
          await _deleteGames(targets, folders: true);
          break;
      }
    });
  }

  Future<void> _deleteGames(List<Game> targets, {required bool folders}) async {
    if (_deleteInProgress) return;
    _deleteInProgress = true;
    late final List<GameDeleteResult> results;
    try {
      final repository = ref.read(gameRepositoryProvider);
      final metadataBackups = ref.read(clearedMetadataBackupServiceProvider);
      final preferences = ref.read(sharedPreferencesProvider);
      final snapshot = List<Game>.unmodifiable(targets);
      final visibleIds = _getFilteredAndSortedGames()
          .map((game) => game.id ?? game.path)
          .toSet();
      final hiddenCount = snapshot
          .where((game) => !visibleIds.contains(game.id ?? game.path))
          .length;
      final confirmed = await showGameDeleteConfirmation(context,
          targets: snapshot, hiddenCount: hiddenCount, folders: folders);
      if (!confirmed || !mounted) return;
      final service = GameBatchDeleteService(
          repository: repository,
          metadataBackups: metadataBackups,
          addToBlacklist: (gamePath) => _addToBlacklist(gamePath, preferences));
      results = folders
          ? await service.deleteFolders(snapshot,
              preserveClearedImages: (game) =>
                  _preserveClearedImages(game, repository))
          : await service.deleteRecords(snapshot);
      if (!mounted) return;
      final completedIds = results
          .where((result) => result.succeeded)
          .map((result) => result.game.id)
          .whereType<int>()
          .toSet();
      setState(() {
        _multiSelectController.deselectWhere(
            (game) => game.id != null && completedIds.contains(game.id));
        _rowErrors.removeWhere((id, _) => completedIds.contains(id));
        for (final result in results) {
          final id = result.game.id;
          if (id == null || result.succeeded) continue;
          if (result.failedStage == GameDeleteStage.missingFolder ||
              result.failedStage == GameDeleteStage.nestedBackup) {
            _rowErrors[id] = result.failedStage == GameDeleteStage.missingFolder
                ? '目录不可用，记录已保留，请重新定位'
                : '备份位于待删目录内，请先将备份移出';
            continue;
          }
          _rowErrors[id] = result.needsRecovery
              ? '目录已删除但记录未完整更新，请手工恢复，不要重试删除'
              : result.folderMayBePartiallyDeleted
                  ? '目录可能仅部分清理，请人工核对'
                  : result.recordMayBeDeleted
                      ? '记录删除状态不明，请核对数据库'
                      : result.recordDeleted
                          ? '记录已删除但黑名单未写入，请复核设置'
                          : result.failedStage == GameDeleteStage.targetChanged
                              ? '记录已变化，未执行删除，请重新定位'
                              : '删除未完成，请复核结果后重试';
        }
      });
      _refreshAllProviders();
    } finally {
      _deleteInProgress = false;
    }
    if (mounted) {
      await showGameDeleteResults(context, results: results, folders: folders);
    }
  }

  void _showReviewDialog(Game game) {
    showAppDialog(
      context: context,
      builder: (dialogContext) => _ReviewDialog(
        game: game,
        onSave: (rating, review) async {
          try {
            final repo = ref.read(gameRepositoryProvider);
            var gameId = game.id;
            if (gameId == null) {
              debugPrint(
                  '[Review] Game has no id, inserting into DB: ${game.path}');
              gameId = await repo.insertGame(game);
              debugPrint('[Review] Inserted game with id: $gameId');
            }
            await repo.updateRatingReview(
                gameId, rating, review.isEmpty ? null : review);
            debugPrint(
                '[Review] Updated rating=$rating, review=${review.isEmpty ? "null" : review} for game id=$gameId');
            _refreshGames();
            _refreshCleared();
            _refreshPlayed();
            _refreshFavorites();
            if (mounted) {
              AppTheme.showGlassToast(context, message: '评论已保存');
            }
          } catch (e, stackTrace) {
            debugPrint('[Review] Error saving review: $e\n$stackTrace');
            if (mounted) {
              AppTheme.showGlassToast(
                context,
                message: '保存失败: $e',
                icon: Icons.error_outline,
                iconColor: AppTheme.errorColor,
              );
            }
          }
        },
      ),
    );
  }

  String _formatPath(String path) {
    return path.replaceAll('\\', '/');
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  Future<void> _markAsCleared(Game game) async {
    final gameName = game.title ?? path.basename(game.path);
    final clearedPath = await AppSettings.getClearedPathForGame(game.path);
    if (!mounted) return;
    final actionDescription = clearedPath.isEmpty
        ? '不会移动游戏，仅保存通关状态和元数据备份。'
        : '游戏将移动到：\n$clearedPath\n并自动创建备份。';
    final confirm = await showGlassDialog<bool>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('标记已通关', style: AppTypography.dialogTitle(context)),
              const SizedBox(height: GlassConstants.spacingCompact),
              Text('确定要将"$gameName"标记为已通关吗？\n\n$actionDescription',
                  style: TextStyle(color: AppTheme.getTextSecondary(context))),
              const SizedBox(height: GlassConstants.spacingComfortable),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消')),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: AppButtonStyles.solid(
                        color: AppTheme.getStarColor(context)),
                    child: const Text('确认'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirm != true || !mounted) return;

    try {
      final repo = ref.read(gameRepositoryProvider);
      final metadataBackupService =
          ref.read(clearedMetadataBackupServiceProvider);

      if (clearedPath.isEmpty) {
        final gameId = game.id ??
            await repo.insertGame(
                game.copyWith(isCleared: false, clearedBackupPath: null));
        await _preserveClearedImages(
            game.copyWith(id: gameId, isCleared: true), repo);
        final refreshed = await repo.getGameById(gameId);
        if (refreshed == null) {
          throw StateError('游戏记录已变化，请刷新后重试');
        }
        await metadataBackupService.refresh(
            refreshed.copyWith(isCleared: true, clearedBackupPath: null));
        await repo.updateClearedStatus(gameId, true);
        _refreshAllProviders();
        if (mounted) {
          AppTheme.showGlassToast(context,
              message: '已标记"$gameName"为已通关（未移动游戏）');
        }
        return;
      }

      final gameDir = Directory(game.path);
      if (!await gameDir.exists()) {
        throw const FolderMoveException('游戏目录不存在');
      }
      final folderName = path.basename(game.path);
      final newPath = path.join(clearedPath, folderName);
      final clearedDir = Directory(clearedPath);
      final backupDir = Directory(path.join(clearedPath, 'Backup'));
      final backupFolderName =
          await FolderRenameService.buildBackupFolderName(game);
      final sanitizedTitle = (backupFolderName ?? game.title ?? folderName)
          .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
          .replaceFirst(RegExp(r'[. ]+$'), '');
      FolderRenameService.validateFolderName(sanitizedTitle);
      final backupGamePath = path.join(backupDir.path, sanitizedTitle);
      await _validateClearedMovePaths(gameDir, newPath, backupDir);

      await clearedDir.create(recursive: true);
      final lockFile = File(path.join(clearedDir.path, '.hgm-cleared.lock'));
      final lockHandle = await lockFile.open(mode: FileMode.append);
      try {
        await lockHandle.lock(FileLock.exclusive);
      } catch (error) {
        await lockHandle.close();
        if (error is FileSystemException) {
          throw const FolderMoveException('该通关目录正在处理其他操作，请稍后重试');
        }
        rethrow;
      }

      Directory? uncommittedBackup;
      late final FolderMoveResult moveResult;
      String? metadataWarning;
      try {
        if (!await gameDir.exists()) {
          throw const FolderMoveException('游戏目录不存在');
        }
        await _validateClearedMovePaths(gameDir, newPath, backupDir);
        if (await _clearedPathExists(newPath)) {
          throw FolderMoveException('目标目录已存在: $folderName，请先处理冲突');
        }
        final occupied = await repo.getStoredGameByPath(newPath);
        if (occupied != null && occupied.id != game.id) {
          throw const FolderMoveException('目标路径已被其他游戏占用，请先处理冲突');
        }
        final existingId = game.id;
        if (existingId != null &&
            await repo.isClearedBackupPathOwnedByOtherGame(
              gameId: existingId,
              backupPath: backupGamePath,
            )) {
          throw const FolderMoveException('通关备份目录已关联其他游戏，请调整命名规则后重试');
        }
        if (await _clearedPathExists(backupGamePath)) {
          throw const FolderMoveException('通关备份目录已存在，请检查后重试');
        }
        final gameId = existingId ??
            await repo.insertGame(
                game.copyWith(isCleared: false, clearedBackupPath: null));
        if (existingId == null &&
            await repo.isClearedBackupPathOwnedByOtherGame(
              gameId: gameId,
              backupPath: backupGamePath,
            )) {
          throw const FolderMoveException('通关备份目录已关联其他游戏，请调整命名规则后重试');
        }

        await backupDir.create(recursive: true);
        final staging = await backupDir.createTemp('.hgm-cleared-');
        uncommittedBackup = staging;
        await GameDataPaths.ensureDataDir(staging.path);

        final metadataFile =
            await GameDataPaths.existingMetadataFile(game.path);
        if (await metadataFile.exists()) {
          await metadataFile
              .copy(GameDataPaths.metadataFile(staging.path).path);
        }

        final sourceUrlFile =
            await GameDataPaths.existingSourceUrlFile(game.path);
        if (await sourceUrlFile.exists()) {
          await sourceUrlFile
              .copy(GameDataPaths.sourceUrlFile(staging.path).path);
        }

        final imagesDir = await GameDataPaths.existingImagesDir(game.path);
        final backupImagesDir =
            await GameDataPaths.ensureImagesDir(staging.path);
        if (await imagesDir.exists()) {
          await _copyDirectoryContents(imagesDir, backupImagesDir);
        }

        final gameImages = await repo.getGameImages(gameId);
        final imageService = ImageService();
        final storageDir = await imageService.getImageStorageDir();
        for (final image in gameImages) {
          if (!image.imagePath.startsWith(storageDir)) continue;
          final file = File(image.imagePath);
          if (!await file.exists()) continue;
          final destPath =
              path.join(backupImagesDir.path, path.basename(image.imagePath));
          if (!await File(destPath).exists()) await file.copy(destPath);
        }

        if (await _clearedPathExists(backupGamePath)) {
          throw const FolderMoveException('通关备份目录已存在，请检查后重试');
        }
        uncommittedBackup = await staging.rename(backupGamePath);
        if (!mounted) return;
        moveResult =
            await ref.read(gameMoveServiceProvider).moveGameFolderCrossDrive(
                  gameId: gameId,
                  oldPath: game.path,
                  newPath: newPath,
                  isCleared: true,
                  clearedBackupPath: backupGamePath,
                );
        uncommittedBackup = null;
        try {
          final refreshed = await repo.getGameById(gameId);
          if (refreshed == null) {
            throw StateError('游戏记录已变化，请刷新后重试');
          }
          await metadataBackupService.refresh(refreshed);
        } catch (error, stackTrace) {
          AppLogger.instance
              .error('GameList', '通关元数据备份更新失败', error, stackTrace);
          metadataWarning = '已标记"$gameName"为已通关，但全局元数据备份更新失败';
        }
      } catch (error) {
        if (error is FolderMoveException && error.filesMoved) {
          uncommittedBackup = null;
        }
        rethrow;
      } finally {
        final cleanupBackup = uncommittedBackup;
        if (cleanupBackup != null) {
          try {
            await cleanupBackup.delete(recursive: true);
          } catch (cleanupError) {
            AppLogger.instance.warning(
                'GameList', '通关备份清理失败：${cleanupBackup.path}，$cleanupError');
          }
        }
        try {
          await lockHandle.close();
        } catch (cleanupError) {
          AppLogger.instance.warning(
              'GameList', '通关操作锁释放失败：${lockFile.path}，$cleanupError');
        }
      }

      if (!mounted) return;
      _refreshGames();
      _refreshCleared();
      _refreshPlayed();
      _refreshFavorites();

      final warnings = [moveResult.warning, metadataWarning].whereType<String>();
      AppTheme.showGlassToast(
        context,
        message:
            warnings.isEmpty ? '已标记"$gameName"为已通关' : warnings.join('\n'),
        iconColor:
            warnings.isEmpty ? AppTheme.successColor : AppTheme.warningColor,
      );
    } catch (e, stackTrace) {
      AppLogger.instance.error('GameList', '操作失败', e, stackTrace);
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '操作失败: $e',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    }
  }

  Future<bool> _clearedPathExists(String value) async =>
      await FileSystemEntity.type(value, followLinks: false) !=
      FileSystemEntityType.notFound;

  Future<String> _resolveClearedPath(String value) async {
    final absolute = path.normalize(path.absolute(value));
    if (await _clearedPathExists(absolute)) {
      return Directory(absolute).resolveSymbolicLinks();
    }
    final parent = path.dirname(absolute);
    if (parent == absolute) return absolute;
    return path.join(await _resolveClearedPath(parent), path.basename(absolute));
  }

  Future<void> _validateClearedMovePaths(
      Directory source, String target, Directory backup) async {
    bool contains(String child, String parent) =>
        ClearedGamePathUtils.isSameOrChildPath(child, parent);

    final sourcePath = await source.resolveSymbolicLinks();
    final targetPath = await _resolveClearedPath(target);
    final backupPath = await _resolveClearedPath(backup.path);
    final targetName =
        path.basename(target).replaceFirst(RegExp(r'[. ]+$'), '').toLowerCase();
    if (targetName == 'backup' ||
        contains(targetPath, backupPath) ||
        contains(backupPath, targetPath)) {
      throw const FolderMoveException('游戏目标目录不能与通关备份目录重叠');
    }
    if (contains(targetPath, sourcePath) ||
        contains(sourcePath, targetPath) ||
        contains(backupPath, sourcePath) ||
        contains(sourcePath, backupPath)) {
      throw const FolderMoveException('游戏源目录不能与通关目标或备份目录重叠');
    }
  }

  Future<void> _preserveClearedImages(
      Game game, GameRepository repository) async {
    if (game.id == null) return;
    final repo = repository;
    final images = await repo.getGameImages(game.id!);
    if (images.isEmpty) return;

    final imageService = ImageService();
    var changed = false;
    final preserved = <GameImage>[];
    for (final image in images) {
      var imagePath = image.imagePath;
      final file = File(imagePath);
      if (GameDataPaths.isManagedImagePath(game.path, imagePath) &&
          await file.exists()) {
        imagePath = await imageService.copyImageToStorage(imagePath);
        changed = true;
      }
      preserved.add(GameImage(
        id: image.id,
        gameId: image.gameId,
        imagePath: imagePath,
        sortOrder: image.sortOrder,
      ));
    }
    if (changed) await repo.setGameImages(game.id!, preserved);
  }

  Future<void> _copyDirectoryContents(
    Directory source,
    Directory destination,
  ) async {
    if (!await destination.exists()) {
      await destination.create(recursive: true);
    }

    await for (final entity in source.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      final relativePath = path.relative(entity.path, from: source.path);
      final targetPath = path.join(destination.path, relativePath);
      final targetFile = File(targetPath);
      final parent = Directory(path.dirname(targetPath));
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      if (!await targetFile.exists()) {
        await entity.copy(targetPath);
      }
    }
  }

  Future<void> _relocateGame(Game game, String storedPath) async {
    final destination =
        await showRelocateGameDialog(context, currentPath: storedPath);
    if (destination == null || !mounted) return;
    try {
      await ref.read(gameMoveServiceProvider).relocateGame(
          gameId: game.id!, oldPath: storedPath, newPath: destination);
      if (!mounted) return;
      _refreshAllProviders();
      AppTheme.showGlassToast(context, message: '游戏文件夹已重新关联');
    } catch (error) {
      if (mounted)
        AppTheme.showGlassToast(context,
            message: '重新定位失败：$error',
            iconColor: AppTheme.errorColor,
            maxLines: null);
    }
  }

  Future<void> _moveGameFolder(Game game, String storedPath) async {
    final targetDir = await FilePicker.getDirectoryPath(
      dialogTitle: '选择移动目标文件夹',
      initialDirectory: path.dirname(storedPath),
    );
    if (targetDir == null || !mounted) return;

    final folderName = path.basename(storedPath);
    final newPath = path.join(targetDir, folderName);

    final confirmed = await showGlassDialog<bool>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('确认移动文件夹', style: AppTypography.dialogTitle(context)),
              const SizedBox(height: GlassConstants.spacingMedium),
              Text('原路径: $storedPath',
                  style: TextStyle(
                      color: AppTheme.getTextSecondary(context),
                      fontSize: GlassConstants.fontBody)),
              const SizedBox(height: GlassConstants.spacingSmall),
              Text('新路径: $newPath',
                  style: TextStyle(
                      color: AppTheme.getTextPrimary(context),
                      fontSize: GlassConstants.fontBody,
                      fontWeight: AppTypography.medium)),
              const SizedBox(height: GlassConstants.spacingComfortable),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('确认移动'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true) return;
    if (!mounted) return;

    try {
      final moveService = ref.read(gameMoveServiceProvider);
      await runFolderMoveWithProgress(
        context: context,
        title: '移动游戏文件夹',
        task: (onProgress, shouldCancel) =>
            moveService.moveGameFolderCrossDrive(
          gameId: game.id!,
          oldPath: storedPath,
          newPath: newPath,
          onProgress: onProgress,
          shouldCancel: shouldCancel,
        ),
      );
      _refreshAllProviders();
      if (mounted) {
        AppTheme.showGlassToast(context, message: '移动成功');
      }
    } catch (e) {
      if (e is FolderMoveCancelledException || e is FolderMoveException) {
        return;
      }
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '移动失败: $e',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    }
  }

  Future<void> _unmarkAsCleared(Game game) async {
    if (game.id == null) return;

    final gameName = game.title ?? path.basename(game.path);
    final repo = ref.read(gameRepositoryProvider);
    final metadataBackupService =
        ref.read(clearedMetadataBackupServiceProvider);
    final gameDirExists = await Directory(game.path).exists();
    final isBackupOnly = await _isBackupOnly(game);
    final configuredClearedPath =
        await AppSettings.getClearedPathForGame(game.path);
    final legacyClearedPath = _legacyClearedRoot(game.path);
    final clearedPath = configuredClearedPath.isNotEmpty
        ? configuredClearedPath
        : legacyClearedPath;
    final isMoved = gameDirExists &&
        clearedPath.isNotEmpty &&
        _isPathInside(game.path, clearedPath) &&
        !_isClearedBackupPath(game.path, clearedPath);

    var sortedPath = '';
    var targetCategory = 'Unclassified';
    var targetPath = '';
    if (isMoved) {
      sortedPath = await AppSettings.getSortedPathForGame(game.path);
      if (sortedPath.isEmpty && legacyClearedPath.isNotEmpty) {
        sortedPath = path.dirname(legacyClearedPath);
      }
      if (sortedPath.isNotEmpty) {
        final metadataFile =
            await GameDataPaths.existingMetadataFile(game.path);
        if (await metadataFile.exists()) {
          try {
            final content = await metadataFile.readAsString();
            final metadata = jsonDecode(content) as Map<String, dynamic>;
            final series = metadata['series'] as String?;
            if (series != null && series.isNotEmpty) {
              targetCategory = series;
            }
          } catch (_) {}
        }
        targetPath = path.join(sortedPath, targetCategory);
      }
    }

    if (!mounted) return;
    final cannotMove = isMoved && sortedPath.isEmpty;
    final actionDescription = isBackupOnly
        ? '取消后将删除通关备份和数据库记录，此操作不可恢复。'
        : cannotMove
            ? '未找到该游戏对应的整理目录。确认后不会移动游戏，仅清除通关状态和全局元数据备份。'
            : isMoved
                ? '游戏将从：\n$clearedPath\n移回：\n$targetPath\n并删除对应备份。'
                : '仅清除通关状态和全局元数据备份，不移动游戏。';

    final confirm = await showGlassDialog<bool>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '取消标记已通关',
                style: AppTypography.dialogTitle(context),
              ),
              const SizedBox(height: GlassConstants.spacingCompact),
              Text(
                '确定要将"$gameName"取消已通关吗？\n\n$actionDescription',
                style: TextStyle(color: AppTheme.getTextSecondary(context)),
              ),
              const SizedBox(height: GlassConstants.spacingComfortable),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: AppButtonStyles.solid(
                        color: isBackupOnly
                            ? AppTheme.errorColor
                            : AppTheme.getTextSecondary(context)),
                    child: const Text('确认'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirm != true) return;

    try {
      if (isBackupOnly) {
        final imageService = ImageService();
        final storageDir = await imageService.getImageStorageDir();
        for (final image in game.images) {
          if (image.imagePath.startsWith(storageDir)) {
            await imageService.deleteImageFile(image.imagePath);
          }
        }

        final backupDir = Directory(game.path);
        if (await backupDir.exists()) {
          await backupDir.delete(recursive: true);
        }
        await metadataBackupService.delete(game);
        await repo.deleteGame(game.id!);
        _refreshAllProviders();

        if (mounted) {
          AppTheme.showGlassToast(context, message: '已删除"$gameName"的通关备份和记录');
        }
        return;
      }

      if (!isMoved || cannotMove) {
        await repo.updateClearedStatus(game.id!, false);
        await metadataBackupService.delete(game);
        _refreshAllProviders();
        if (mounted) {
          AppTheme.showGlassToast(
            context,
            message: cannotMove
                ? '已取消"$gameName"的已通关标记，游戏文件未移动'
                : '已取消"$gameName"的已通关标记',
          );
        }
        return;
      }

      final linkedBackupPath = await repo.findBackupPathForGame(game);

      final targetDir = Directory(targetPath);
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }

      final newPath = path.join(targetDir.path, path.basename(game.path));
      if (await Directory(newPath).exists()) {
        if (mounted) {
          AppTheme.showGlassToast(
            context,
            message: '目标目录已存在: ${path.basename(game.path)}，请先处理冲突',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor,
          );
        }
        return;
      }

      await ref.read(gameMoveServiceProvider).moveGameFolderCrossDrive(
            gameId: game.id!,
            oldPath: game.path,
            newPath: newPath,
          );

      final oldImages = await repo.getGameImages(game.id!);
      if (oldImages.isNotEmpty) {
        final imageService = ImageService();
        final updatedImages = <GameImage>[];
        for (final image in oldImages) {
          var newImagePath = image.imagePath;
          if (linkedBackupPath != null &&
              _isPathInside(image.imagePath, linkedBackupPath) &&
              await File(image.imagePath).exists()) {
            newImagePath =
                await imageService.copyImageToStorage(image.imagePath);
          }
          updatedImages.add(GameImage(
            id: image.id,
            gameId: image.gameId,
            imagePath: newImagePath,
            sortOrder: image.sortOrder,
          ));
        }
        await repo.setGameImages(game.id!, updatedImages);
      }

      await repo.updateClearedStatus(game.id!, false);

      if (linkedBackupPath != null) {
        final backupDir = Directory(linkedBackupPath);
        if (await backupDir.exists()) {
          await backupDir.delete(recursive: true);
        }
      }
      await metadataBackupService.delete(game);
      _refreshAllProviders();

      if (mounted) {
        AppTheme.showGlassToast(context, message: '已取消"$gameName"的已通关标记');
      }
    } catch (e, stackTrace) {
      AppLogger.instance.error('GameList', '操作失败', e, stackTrace);
      if (mounted) {
        AppTheme.showGlassToast(
          context,
          message: '操作失败: $e',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor,
        );
      }
    }
  }

  bool _hasCustomSeries() {
    final seriesAsync = ref.read(allSeriesProvider);
    return seriesAsync.whenOrNull(data: (series) => series.isNotEmpty) ?? false;
  }

  void _showMoveToSeriesDialog(List<Game> games) async {
    final seriesAsync = ref.read(allSeriesProvider);
    final customTags = seriesAsync.whenOrNull(data: (series) => series) ?? [];

    if (customTags.isEmpty) {
      AppTheme.showGlassToast(context, message: '暂无自定义标签');
      return;
    }

    final firstGame = games.first;
    final currentTagIds = firstGame.tags.map((t) => t.id).toSet();
    final selectedTagIds = <int>{
      ...currentTagIds.where((id) => id != null).cast<int>()
    };

    final title = games.length == 1
        ? (firstGame.title ?? '未命名游戏')
        : '已选择 ${games.length} 个游戏';

    final result = await showAppDialog<List<int>>(
      context: context,
      builder: (ctx) => _MoveToSeriesDialog(
        customTags: customTags,
        selectedTagIds: selectedTagIds,
        gameTitle: title,
      ),
    );

    if (result != null) {
      final repo = ref.read(gameRepositoryProvider);

      for (final game in games) {
        if (game.id == null) continue;
        final gameTagIds = game.tags.map((t) => t.id).toSet();

        for (final tag in customTags) {
          if (tag.id != null && gameTagIds.contains(tag.id)) {
            await repo.removeTagFromGame(game.id!, tag.id!);
          }
        }

        for (final tagId in result) {
          await repo.addTagToGame(game.id!, tagId);
        }
      }
      _refreshAllProviders();
      ref.invalidate(allSeriesProvider);

      if (mounted) {
        AppTheme.showGlassToast(context, message: '已更新 ${games.length} 个游戏的标签');
      }
    }
  }

  Future<bool> _addToBlacklist(String gamePath, AppSettings preferences) {
    final prefs = preferences;
    final existing = prefs.getString('game_blacklist') ?? '';
    final paths =
        existing.split('\n').where((s) => s.trim().isNotEmpty).toList();
    if (!paths.contains(gamePath)) {
      paths.add(gamePath);
      return prefs.setString('game_blacklist', paths.join('\n'));
    }
    return Future.value(true);
  }

  void _onSelectionChanged() {
    if (widget.onSelectionChanged != null) {
      widget.onSelectionChanged!(_multiSelectController.selectedItems.toList());
    }
  }

  Future<void> _scanSavePathForGame(Game game) async {
    try {
      final repo = ref.read(gameRepositoryProvider);
      final saveService = ref.read(savePathServiceProvider);

      final freshGame = await repo.getGameById(game.id!);
      if (freshGame != null &&
          freshGame.savePath != null &&
          freshGame.savePath!.isNotEmpty) {
        return;
      }
      if (freshGame?.isCleared == true) {
        final configuredClearedPath =
            await AppSettings.getClearedPathForGame(freshGame!.path);
        final clearedPath = configuredClearedPath.isNotEmpty
            ? configuredClearedPath
            : _legacyClearedRoot(freshGame.path);
        if (_isClearedBackupPath(freshGame.path, clearedPath)) return;
      }

      final savePath =
          await saveService.scanWithConfidence(
              freshGame?.path ?? game.path, freshGame?.title ?? game.title);
      if (savePath != null) {
        await repo.updateSavePath(game.id!, savePath);
        if (mounted) {
          AppTheme.showGlassToast(context,
              message: '已找到"${game.title}"可能的存档位置');
        }
      } else {
        if (mounted) {
          AppTheme.showGlassToast(context,
              message: '未找到"${game.title}"的存档位置',
              icon: Icons.warning_amber,
              iconColor: AppTheme.warningColor);
        }
      }
      _refreshGames();
    } catch (e) {
      debugPrint('[SavePath] Error scanning save path for ${game.title}: $e');
    }
  }
}

class _CoverPickerDialog extends StatelessWidget {
  final Game game;
  const _CoverPickerDialog({required this.game});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      child: GlassContainer(
        width: MediaQuery.of(context).size.width * 0.5,
        padding: const EdgeInsets.all(GlassConstants.spacingLarge),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('选择封面图片', style: AppTypography.dialogTitle(context)),
            const SizedBox(height: GlassConstants.spacingMedium),
            Text('当前封面: 第 ${game.coverIndex + 1} 张 / 共 ${game.images.length} 张',
                style: TextStyle(
                    fontSize: GlassConstants.fontBody,
                    color: AppTheme.getTextSecondary(context))),
            const SizedBox(height: GlassConstants.spacingMedium),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.5,
              ),
              child: SingleChildScrollView(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const spacing = GlassConstants.spacingSmall;
                    final itemWidth = (constraints.maxWidth - spacing * 3) / 4;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: [
                        for (int i = 0; i < game.images.length; i++)
                          GestureDetector(
                            onTap: () => Navigator.of(context).pop(i),
                            child: Container(
                              width: itemWidth,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                    GlassConstants.radiusCompact),
                                border: Border.all(
                                  color: i == game.coverIndex
                                      ? AppTheme.getPrimaryColor(context)
                                      : AppTheme.getBorderColor(context)
                                          .withValues(alpha: 0.3),
                                  width: i == game.coverIndex ? 3 : 1,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(
                                    GlassConstants.radiusInset),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Image.file(
                                      File(game.images[i].imagePath!),
                                      frameBuilder: appImageFrameBuilder,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, __, ___) => Container(
                                        color:
                                            AppTheme.getBackgroundColor(context)
                                                .withValues(alpha: 0.3),
                                        child: Icon(Icons.broken_image,
                                            size: GlassConstants.iconMedium,
                                            color: AppTheme.getTextSecondary(
                                                context)),
                                      ),
                                    ),
                                    Positioned(
                                      bottom: 4,
                                      right: 4,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal:
                                                GlassConstants.spacingTight,
                                            vertical:
                                                GlassConstants.spacingMicro),
                                        decoration: BoxDecoration(
                                            color: AppTheme.getOverlayColor(
                                                context),
                                            borderRadius: BorderRadius.circular(
                                                GlassConstants.radiusCompact)),
                                        child: Text(
                                          '${i + 1}',
                                          style: TextStyle(
                                            fontSize: GlassConstants.fontBadge,
                                            color:
                                                AppTheme.getTextColorOnPrimary(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (i == game.coverIndex)
                                      Positioned(
                                        top: 4,
                                        right: 4,
                                        child: Container(
                                          padding: const EdgeInsets.all(
                                              GlassConstants.spacingMicro),
                                          decoration: BoxDecoration(
                                              color: AppTheme.getPrimaryColor(
                                                  context),
                                              shape: BoxShape.circle),
                                          child: Icon(
                                            Icons.check,
                                            size: GlassConstants.iconCompact,
                                            color:
                                                AppTheme.getTextColorOnPrimary(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ReviewDialog extends StatefulWidget {
  final Game game;
  final void Function(double rating, String review) onSave;

  const _ReviewDialog({required this.game, required this.onSave});

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  late double _rating;
  late TextEditingController _reviewController;

  @override
  void initState() {
    super.initState();
    _rating = widget.game.rating;
    _reviewController = TextEditingController(text: widget.game.review ?? '');
  }

  @override
  void dispose() {
    _reviewController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.getSurfaceColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(GlassConstants.radiusLarge),
      ),
      child: Container(
        width: 400,
        padding: const EdgeInsets.all(GlassConstants.spacingLarge),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.game.title ?? '未命名游戏',
              style: AppTypography.dialogTitle(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: GlassConstants.spacingComfortable),
            Text(
              '评分',
              style: TextStyle(
                  fontSize: GlassConstants.fontControl,
                  fontWeight: AppTypography.semibold,
                  color: AppTheme.getTextPrimary(context)),
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            RatingInput(
                value: _rating,
                onChanged: (value) => setState(() => _rating = value)),
            if (_rating > 0)
              Padding(
                padding: const EdgeInsets.only(top: GlassConstants.spacingTiny),
                child: Text(
                  _rating == _rating.roundToDouble()
                      ? '${_rating.toInt()} / 5'
                      : '$_rating / 5',
                  style: TextStyle(
                      fontSize: GlassConstants.fontSmall,
                      color: AppTheme.getTextSecondary(context)),
                ),
              ),
            const SizedBox(height: GlassConstants.spacingComfortable),
            Text(
              '评论',
              style: TextStyle(
                  fontSize: GlassConstants.fontControl,
                  fontWeight: AppTypography.semibold,
                  color: AppTheme.getTextPrimary(context)),
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            TextField(
              controller: _reviewController,
              autofocus: true,
              maxLines: 5,
              style: TextStyle(
                  fontSize: GlassConstants.fontControl,
                  color: AppTheme.getTextPrimary(context)),
              decoration: InputDecoration(
                hintText: '写下你的评论...',
                hintStyle: TextStyle(
                    color: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.5)),
                filled: true,
                fillColor: AppTheme.getInputFillColor(context),
                border: OutlineInputBorder(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusSmall),
                  borderSide:
                      BorderSide(color: AppTheme.getBorderColor(context)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusSmall),
                  borderSide:
                      BorderSide(color: AppTheme.getBorderColor(context)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusSmall),
                  borderSide:
                      BorderSide(color: AppTheme.getPrimaryColor(context)),
                ),
                contentPadding:
                    const EdgeInsets.all(GlassConstants.spacingCompact),
              ),
            ),
            const SizedBox(height: GlassConstants.spacingLarge),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('取消',
                      style:
                          TextStyle(color: AppTheme.getTextSecondary(context))),
                ),
                const SizedBox(width: GlassConstants.spacingCompact),
                ElevatedButton(
                  onPressed: () {
                    widget.onSave(_rating, _reviewController.text);
                    Navigator.of(context).pop();
                  },
                  child: const Text('保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MoveToSeriesDialog extends StatefulWidget {
  final List<Tag> customTags;
  final Set<int> selectedTagIds;
  final String gameTitle;

  const _MoveToSeriesDialog({
    required this.customTags,
    required this.selectedTagIds,
    required this.gameTitle,
  });

  @override
  State<_MoveToSeriesDialog> createState() => _MoveToSeriesDialogState();
}

class _MoveToSeriesDialogState extends State<_MoveToSeriesDialog> {
  late Set<int> _selectedIds;

  @override
  void initState() {
    super.initState();
    _selectedIds = Set.from(widget.selectedTagIds);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.getSurfaceColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(GlassConstants.radiusLarge),
      ),
      child: Container(
        width: 400,
        padding: const EdgeInsets.all(GlassConstants.spacingLarge),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '移入自定义系列',
              style: AppTypography.dialogTitle(context),
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            Text(
              widget.gameTitle,
              style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  color: AppTheme.getTextSecondary(context)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            Flexible(
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: widget.customTags.map((tag) {
                    final isSelected = _selectedIds.contains(tag.id);
                    return GestureDetector(
                      onTap: () {
                        setState(() {
                          if (isSelected) {
                            _selectedIds.remove(tag.id);
                          } else {
                            _selectedIds.add(tag.id!);
                          }
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: GlassConstants.spacingCompact,
                            vertical: GlassConstants.spacingSmall),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppTheme.getPrimaryColor(context)
                                  .withValues(alpha: 0.15)
                              : AppTheme.getBackgroundColor(context)
                                  .withValues(alpha: 0.3),
                          borderRadius:
                              BorderRadius.circular(GlassConstants.radiusSmall),
                          border: Border.all(
                            color: isSelected
                                ? AppTheme.getPrimaryColor(context)
                                : AppTheme.getBorderColor(context)
                                    .withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isSelected) ...[
                              Icon(Icons.check,
                                  size: GlassConstants.iconSmall,
                                  color: AppTheme.getPrimaryColor(context)),
                              const SizedBox(width: GlassConstants.spacingTiny),
                            ],
                            Text(
                              tag.displayName ?? tag.name,
                              style: TextStyle(
                                fontSize: GlassConstants.fontBody,
                                color: isSelected
                                    ? AppTheme.getPrimaryColor(context)
                                    : AppTheme.getTextPrimary(context),
                                fontWeight: isSelected
                                    ? AppTypography.medium
                                    : AppTypography.regular,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(height: GlassConstants.spacingComfortable),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                const SizedBox(width: GlassConstants.spacingSmall),
                ElevatedButton(
                  onPressed: () =>
                      Navigator.pop(context, _selectedIds.toList()),
                  child: const Text('确定'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
