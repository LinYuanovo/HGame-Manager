import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/models.dart';
import '../../../core/providers/providers.dart';
import '../../../core/services/app_logger.dart';
import '../../../core/utils/app_settings.dart';
import '../../theme/app_theme.dart';
import '../../widgets/result_location.dart';
import '../../widgets/app_dropdown.dart';
import '../../widgets/tag_input_dialog.dart';
import 'tag_games_page.dart';

class CategoriesPage extends ConsumerStatefulWidget {
  const CategoriesPage({super.key});

  @override
  ConsumerState<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends ConsumerState<CategoriesPage>
    with SingleTickerProviderStateMixin {
  late AppTabController _tabController;
  final _searchController = TextEditingController();
  final _searchFocus = <String, FocusNode>{
    for (final type in [Tag.typeCustom, Tag.typeSeries]) type: FocusNode(),
  };
  bool _isMultiSelectMode = false;
  final Set<int> _selectedTagIds = {};
  final Map<int, String> _deleteErrors = {};
  final Set<int> _missingTagIds = {};
  bool _isDeleting = false;
  bool _deleteDialogOpen = false;
  final Map<String, List<String>> _tagOrder = {};
  final Set<String> _manualTypes = {};
  String? _dragType;
  Tag? _draggingTag;
  List<Tag>? _dragOrder;
  List<int> _dragOriginIds = [];
  final Map<String, GlobalKey> _gridKeys = {};
  final Map<int, GlobalKey> _cardKeys = {};
  final _tagFocus = <int, FocusNode>{};
  int? _returnedTag;
  int _returnSequence = 0;
  final Map<int, Offset> _shiftStarts = {};
  final Map<int, Offset> _currentShift = {};
  int _shiftTick = 0;
  static const Set<String> _defaultSeries = {
    'RPG',
    'ADV',
    'ACT',
    'SLG',
    'AVG',
    'FPS',
    'TPS'
  };

  bool _isDefaultSeries(Tag tag) =>
      tag.type == Tag.typeSeries && _defaultSeries.contains(tag.name);

  @override
  void initState() {
    super.initState();
    _tabController = AppTabController(length: 2, vsync: this);
    _loadTagOrders();
  }

  void _loadTagOrders() {
    final raw =
        ref.read(sharedPreferencesProvider).getString(AppSettings.tagOrderKey);
    if (raw == null) return;
    try {
      final saved = jsonDecode(raw) as Map<String, dynamic>;
      for (final type in [Tag.typeCustom, Tag.typeSeries]) {
        final config = saved[type];
        if (config is! Map) continue;
        _tagOrder[type] =
            (config['ids'] as List? ?? []).whereType<String>().toList();
        if (config['mode'] == 'manual') _manualTypes.add(type);
      }
    } catch (_) {
      // 无可用顺序时按数量显示。
    }
  }

  Future<void> _saveTagOrders() async {
    await ref.read(sharedPreferencesProvider).setString(
          AppSettings.tagOrderKey,
          jsonEncode({
            for (final type in [Tag.typeCustom, Tag.typeSeries])
              type: {
                'ids': _tagOrder[type] ?? [],
                'mode': _manualTypes.contains(type) ? 'manual' : 'count'
              },
          }),
        );
  }

  List<Tag> _sortTags(List<Tag> tags, String type) {
    final saved =
        _manualTypes.contains(type) ? _tagOrder[type] ?? [] : <String>[];
    final positions = {for (var i = 0; i < saved.length; i++) saved[i]: i};
    final result = List<Tag>.from(tags);
    result.sort((a, b) {
      final order = (positions[a.id.toString()] ?? saved.length)
          .compareTo(positions[b.id.toString()] ?? saved.length);
      if (order != 0) return order;
      if (type == Tag.typeSeries) {
        const defaults = ['RPG', 'ADV', 'ACT', 'SLG', 'AVG', 'FPS', 'TPS'];
        final aDefault = defaults.contains(a.name);
        final bDefault = defaults.contains(b.name);
        if (aDefault != bDefault) return aDefault ? 1 : -1;
      }
      final count = b.gameCount.compareTo(a.gameCount);
      return count != 0 ? count : a.name.compareTo(b.name);
    });
    return result;
  }

  void _onDragStart(String type, List<Tag> visibleTags, Tag tag) {
    setState(() {
      _dragType = type;
      _draggingTag = tag;
      _dragOrder = List.of(visibleTags);
      _dragOriginIds = visibleTags.map((tag) => tag.id ?? -1).toList();
    });
  }

  /// 拖拽时按指针在网格中的位置实时计算插入点，两个方向灵敏度一致，
  /// 拖过最后一张卡的中线即可排到最后。
  void _onGridPointerMove(String type, Offset globalPosition) {
    final dragged = _draggingTag;
    final order = _dragOrder;
    if (dragged == null || order == null || _dragType != type) return;
    final gridContext = _gridKeys[type]?.currentContext;
    final box = gridContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final local = box.globalToLocal(globalPosition);
    const cross = 6;
    const spacing = GlassConstants.spacingSmall;
    const ratio = 2.5;
    const paddingH = 16.0;
    final cellWidth =
        (box.size.width - paddingH * 2 - spacing * (cross - 1)) / cross;
    if (cellWidth <= 0) return;
    final cellHeight = cellWidth / ratio;
    final col = ((local.dx - paddingH) / (cellWidth + spacing))
        .floor()
        .clamp(0, cross - 1);
    final row = ((local.dy) / (cellHeight + spacing)).floor();
    if (row < 0) return;
    // 指针越过最后一张卡时直接排到末尾。
    final rawIndex = row * cross + col;
    var index = rawIndex >= order.length ? order.length : rawIndex;
    if (rawIndex < order.length) {
      final cellStartX = paddingH + col * (cellWidth + spacing);
      if (local.dx - cellStartX > cellWidth / 2) index++;
    }
    final from = order.indexWhere((tag) => tag.id == dragged.id);
    if (from < 0) return;
    var to = index;
    if (to > from) to--;
    if (to == from) return;
    // FLIP：先记录各卡片当前视觉位置，重排后反向偏移并动画归位。
    final oldRects = _captureCardRects();
    setState(() {
      order.insert(to, order.removeAt(from));
    });
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _animateCardShifts(oldRects));
  }

  Map<int, Rect> _captureCardRects() {
    final rects = <int, Rect>{};
    for (final entry in _cardKeys.entries) {
      final box = entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize && box.attached) {
        // 叠加进行中的滑动偏移，取卡片的视觉位置而非布局位置。
        final shift = _currentShift[entry.key] ?? Offset.zero;
        rects[entry.key] = (box.localToGlobal(Offset.zero) + shift) & box.size;
      }
    }
    return rects;
  }

  void _animateCardShifts(Map<int, Rect> oldRects) {
    if (_dragOrder == null) return;
    var changed = false;
    for (final entry in _cardKeys.entries) {
      final oldRect = oldRects[entry.key];
      if (oldRect == null) continue;
      final box = entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) continue;
      final delta = oldRect.topLeft - box.localToGlobal(Offset.zero);
      if (delta == Offset.zero) continue;
      _shiftStarts[entry.key] = delta;
      changed = true;
    }
    if (changed) {
      setState(() => _shiftTick++);
    }
  }

  void _endDrag(String type, List<Tag> allTags, List<Tag> visibleTags) {
    final order = _dragOrder;
    if (_dragType != type || order == null) return;
    // 与拖拽前顺序比较，仅实际换位后才落库并切换为自定义排序。
    var changed = order.length != _dragOriginIds.length;
    if (!changed) {
      for (var i = 0; i < order.length; i++) {
        if (order[i].id != _dragOriginIds[i]) {
          changed = true;
          break;
        }
      }
    }
    // 松手即确认当前预览顺序。
    final visibleIds = visibleTags.map((tag) => tag.id).toSet();
    var index = 0;
    final ids = allTags
        .map((tag) => (visibleIds.contains(tag.id) ? order[index++].id : tag.id)
            .toString())
        .toList();
    setState(() {
      if (changed) {
        _tagOrder[type] = ids;
        _manualTypes.add(type);
      }
      _dragType = null;
      _draggingTag = null;
      _dragOrder = null;
    });
    if (changed) _saveTagOrders();
  }

  /// 让位滑动动画：重排后从旧位置偏移滑到新位置。
  Widget _buildShiftedChip(Tag tag) {
    final shift = _shiftStarts[tag.id];
    final chip = _buildTagChip(tag);
    if (shift == null) return chip;
    return TweenAnimationBuilder<Offset>(
      key: ValueKey('shift-${tag.id}-$_shiftTick'),
      tween: Tween(begin: shift, end: Offset.zero),
      duration: AppMotion.duration(context, AppMotion.fast),
      curve: AppMotion.curve,
      onEnd: () {
        _shiftStarts.remove(tag.id);
        _currentShift[tag.id!] = Offset.zero;
      },
      builder: (context, offset, child) {
        _currentShift[tag.id!] = offset;
        return Transform.translate(offset: offset, child: child);
      },
      child: chip,
    );
  }

  @override
  void dispose() {
    for (final focus in _tagFocus.values) {
      focus.dispose();
    }
    _tabController.dispose();
    for (final focus in _searchFocus.values) {
      focus.dispose();
    }
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        GlassAppBar(
          title: Text('分类',
              style: TextStyle(
                  fontSize: GlassConstants.fontHeading,
                  fontWeight: AppTypography.semibold,
                  color: AppTheme.getTextPrimary(context))),
        ),
        GlassTabBar(
          controller: _tabController,
          tabs: const [
            Tab(text: '系列', icon: Icon(Icons.category_outlined)),
            Tab(text: '标签', icon: Icon(Icons.label_outline)),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _buildTagsTab(Tag.typeSeries, allSeriesProvider),
              _buildTagsTab(Tag.typeCustom, allTagsProvider),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTagsTab(String type, FutureProvider<List<Tag>> provider) {
    final tagsAsync = ref.watch(provider);
    return tagsAsync.when(
      data: (tags) {
        final orderedTags = _sortTags(tags, type);
        final searchQuery = _searchController.text.trim().toLowerCase();
        final filteredTags = orderedTags
            .where((tag) =>
                searchQuery.isEmpty ||
                (tag.displayName ?? tag.name)
                    .toLowerCase()
                    .contains(searchQuery))
            .toList();
        // 拖拽过程中使用实时预览顺序，松手后落库。
        final displayedTags =
            (_dragType == type && _dragOrder != null && !_isMultiSelectMode)
                ? _dragOrder!
                : filteredTags;

        // 计算总数量
        final totalCount = displayedTags.length;

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(GlassConstants.spacingMedium),
              child: Row(
                children: [
                  Expanded(
                    child: GlassSearchBar(
                      key: ValueKey('category-search-$type'),
                      focusNode: _searchFocus[type],
                      controller: _searchController,
                      hintText: type == Tag.typeCustom ? '搜索标签...' : '搜索系列...',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  AppDropdown<String>(
                    key: ValueKey('tag-sort-$type'),
                    value: _manualTypes.contains(type) ? 'manual' : 'count',
                    isDense: true,
                    items: const [
                      DropdownMenuItem(value: 'count', child: Text('按数量')),
                      DropdownMenuItem(value: 'manual', child: Text('自定义')),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        if (value == 'manual') {
                          _tagOrder.putIfAbsent(
                              type,
                              () => orderedTags
                                  .map((tag) => tag.id.toString())
                                  .toList());
                          _manualTypes.add(type);
                        } else {
                          _manualTypes.remove(type);
                        }
                      });
                      _saveTagOrders();
                    },
                  ),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  // 多选按钮
                  GestureDetector(
                    onTap: _isDeleting
                        ? null
                        : () {
                            setState(() {
                              if (_isMultiSelectMode) {
                                _isMultiSelectMode = false;
                                _selectedTagIds.clear();
                                _deleteErrors.clear();
                              } else {
                                _isMultiSelectMode = true;
                              }
                            });
                          },
                    child: Container(
                      padding:
                          const EdgeInsets.all(GlassConstants.spacingSmall),
                      decoration: BoxDecoration(
                        color: _isMultiSelectMode
                            ? AppTheme.getPrimaryColor(context)
                                .withValues(alpha: 0.15)
                            : Colors.transparent,
                        borderRadius:
                            BorderRadius.circular(GlassConstants.radiusCompact),
                      ),
                      child: Icon(
                        _isMultiSelectMode ? Icons.deselect : Icons.checklist,
                        size: GlassConstants.iconAction,
                        color: _isMultiSelectMode
                            ? AppTheme.getPrimaryColor(context)
                            : AppTheme.getTextSecondary(context),
                      ),
                    ),
                  ),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  IconButton(
                    icon: const Icon(Icons.add),
                    onPressed: () => _showAddTagDialog(type),
                  ),
                ],
              ),
            ),
            // 多选操作栏
            if (_isMultiSelectMode)
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: GlassConstants.spacingMedium,
                    vertical: GlassConstants.spacingSmall),
                decoration: BoxDecoration(
                  color:
                      AppTheme.getPrimaryColor(context).withValues(alpha: 0.08),
                  border: Border(
                      bottom: BorderSide(
                          color: AppTheme.getBorderColor(context)
                              .withValues(alpha: 0.2))),
                ),
                child: Row(
                  children: [
                    Text(
                      '已选择 ${_selectedTagIds.length} 项',
                      style: TextStyle(
                          fontSize: GlassConstants.fontTitle,
                          fontWeight: AppTypography.medium,
                          color: AppTheme.getPrimaryColor(context)),
                    ),
                    const SizedBox(width: GlassConstants.spacingMedium),
                    GestureDetector(
                      onTap: _isDeleting || _selectedTagIds.isEmpty
                          ? null
                          : _deleteSelectedTags,
                      child: Text(_isDeleting ? '正在删除' : '删除选中',
                          style: TextStyle(
                              fontSize: GlassConstants.fontTitle,
                              color: AppTheme.errorColor)),
                    ),
                    const SizedBox(width: GlassConstants.spacingMedium),
                    GestureDetector(
                      onTap: _isDeleting
                          ? null
                          : () {
                              setState(() {
                                _isMultiSelectMode = false;
                                _selectedTagIds.clear();
                                _deleteErrors.clear();
                              });
                            },
                      child: Text('取消选择',
                          style: TextStyle(
                              fontSize: GlassConstants.fontTitle,
                              color: AppTheme.getTextSecondary(context))),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: displayedTags.isEmpty
                  ? Semantics(
                      liveRegion: true,
                      label: tags.isEmpty
                          ? (type == Tag.typeCustom ? '暂无标签' : '暂无系列')
                          : '没有找到匹配的分类，可清除搜索后查看全部',
                      child: EmptyStateWidget(
                        icon: tags.isEmpty
                            ? (type == Tag.typeCustom
                                ? Icons.label
                                : Icons.category)
                            : Icons.search_off_outlined,
                        message: tags.isEmpty
                            ? (type == Tag.typeCustom ? '暂无标签' : '暂无系列')
                            : '没有找到匹配的分类',
                        subMessage: tags.isEmpty
                            ? (type == Tag.typeCustom
                                ? '可手动添加，也可在刮削游戏后生成标签'
                                : '可直接添加自定义系列')
                            : '当前搜索：${_searchController.text.trim()}',
                        subMessageMaxLines: 2,
                        action: tags.isEmpty
                            ? null
                            : TextButton.icon(
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {});
                                  _searchFocus[type]?.requestFocus();
                                },
                                icon: const Icon(Icons.clear),
                                label: const Text('清除搜索'),
                              ),
                      ),
                    )
                  : Listener(
                      onPointerMove: (event) =>
                          _onGridPointerMove(type, event.position),
                      child: GridView.builder(
                        key: _gridKeys.putIfAbsent(type, () => GlobalKey()),
                        padding: const EdgeInsets.symmetric(
                            horizontal: GlassConstants.spacingMedium),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 6,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          childAspectRatio: 2.5,
                        ),
                        itemCount: totalCount,
                        itemBuilder: (context, index) {
                          final tag = displayedTags[index];
                          if (_isMultiSelectMode || tag.id == null) {
                            return _buildTagChip(tag);
                          }
                          return LayoutBuilder(
                            builder: (context, constraints) => Draggable<Tag>(
                              key: _cardKeys.putIfAbsent(
                                  tag.id!, () => GlobalKey()),
                              data: tag,
                              maxSimultaneousDrags: 1,
                              onDragStarted: () =>
                                  _onDragStart(type, displayedTags, tag),
                              onDragEnd: (_) =>
                                  _endDrag(type, orderedTags, displayedTags),
                              feedback: Material(
                                color: Colors.transparent,
                                child: SizedBox(
                                  width: constraints.maxWidth,
                                  height: constraints.maxHeight,
                                  child: _buildTagChip(tag),
                                ),
                              ),
                              childWhenDragging: Opacity(
                                opacity: 0.35,
                                child: _buildShiftedChip(tag),
                              ),
                              child: MouseRegion(
                                cursor: SystemMouseCursors.grab,
                                child: _buildShiftedChip(tag),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
      loading: () => const AppSkeleton(
          layout: SkeletonLayout.tags, showToolbar: true, label: '正在加载分类'),
      error: (error, _) => AppLoadError(
          message: '分类列表加载失败，请重试。', onRetry: () => ref.invalidate(provider)),
    );
  }

  Widget _buildTagChip(Tag tag) {
    final isSelected = _selectedTagIds.contains(tag.id);
    final titleAnchor =
        tag.id == null || _isMultiSelectMode || _draggingTag != null
            ? null
            : (this, tag.id);
    Widget card = GestureDetector(
      onSecondaryTapUp: _isMultiSelectMode
          ? null
          : (details) => _showTagContextMenu(tag, details.globalPosition),
      child: GlassCard(
        focusNode: tag.id != null && _draggingTag == null
            ? _tagFocus.putIfAbsent(tag.id!, () => FocusNode())
            : null,
        padding: const EdgeInsets.symmetric(
            horizontal: GlassConstants.spacingCompact,
            vertical: GlassConstants.spacingSmall),
        onTap: () {
          if (_isMultiSelectMode) {
            if (_isDeleting) return;
            setState(() {
              if (isSelected) {
                _selectedTagIds.remove(tag.id);
              } else {
                _selectedTagIds.add(tag.id!);
              }
            });
          } else {
            if (tag.id != null) {
              TagGamesPage.push(
                context: context,
                tagId: tag.id!,
                tagName: tag.displayName ?? tag.name,
                titleAnchor: titleAnchor,
              ).then((_) {
                if (!mounted) return;
                setState(() {
                  _returnedTag = tag.id;
                  _returnSequence++;
                });
                _tagFocus[tag.id]?.requestFocus();
                ref.invalidate(allTagsProvider);
                ref.invalidate(allSeriesProvider);
              });
            }
          }
        },
        child: Container(
          decoration: isSelected
              ? BoxDecoration(
                  border: Border.all(
                      color: AppTheme.getPrimaryColor(context),
                      width: GlassConstants.spacingMicro),
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusMedium),
                )
              : null,
          child: Row(
            children: [
              Icon(
                tag.type == Tag.typeSeries ? Icons.category : Icons.label,
                size: GlassConstants.iconSmall,
                color: tag.type == Tag.typeSeries
                    ? AppTheme.getSecondaryColor(context)
                    : AppTheme.getPrimaryColor(context),
              ),
              const SizedBox(width: GlassConstants.spacingSmall),
              Expanded(
                child: TagRouteTitle(
                  anchor: titleAnchor,
                  name: tag.displayName ?? tag.name,
                  style: TextStyle(
                      fontSize: GlassConstants.fontTitle,
                      fontWeight: AppTypography.medium),
                ),
              ),
              if (_deleteErrors.containsKey(tag.id))
                Tooltip(
                  key: ValueKey('tag-delete-error-${tag.id}'),
                  message: _deleteErrors[tag.id]!,
                  child: Icon(Icons.error_outline,
                      size: GlassConstants.iconSmall,
                      color: AppTheme.errorColor,
                      semanticLabel: _deleteErrors[tag.id]),
                ),
              if (tag.gameCount > 0)
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: GlassConstants.spacingTight,
                      vertical: GlassConstants.spacingMicro),
                  decoration: BoxDecoration(
                    color: AppTheme.getPrimaryColor(context)
                        .withValues(alpha: 0.1),
                    borderRadius:
                        BorderRadius.circular(GlassConstants.radiusControl),
                  ),
                  child: Text(
                    '${tag.gameCount}',
                    style: TextStyle(
                        fontSize: GlassConstants.fontControl,
                        color: AppTheme.getPrimaryColor(context)),
                  ),
                ),
              const SizedBox(width: GlassConstants.spacingTiny),
              if (!_isMultiSelectMode)
                IconButton(
                  icon: AppSelectedMark(
                      selected: tag.isFavorite,
                      child: Icon(
                          tag.isFavorite
                              ? Icons.favorite
                              : Icons.favorite_border,
                          size: GlassConstants.iconSmall,
                          color: tag.isFavorite
                              ? AppTheme.getFavoriteColor(context)
                              : null)),
                  onPressed: () async {
                    await ref
                        .read(tagRepositoryProvider)
                        .toggleFavorite(tag.id!, !tag.isFavorite);
                    ref.invalidate(allTagsProvider);
                    ref.invalidate(allSeriesProvider);
                    ref.invalidate(favoriteTagsProvider);
                  },
                ),
            ],
          ),
        ),
      ),
    );
    if (tag.id != null && _draggingTag == null) {
      if (_returnedTag == tag.id)
        card = ResultLocation(
            key: ValueKey((tag.id, _returnSequence)), child: card);
    }
    return card;
  }

  List<Tag> _selectedTags() {
    return (ref.read(allTagsProvider).value ?? <Tag>[])
        .followedBy(ref.read(allSeriesProvider).value ?? <Tag>[])
        .where((tag) => _selectedTagIds.contains(tag.id))
        .toList();
  }

  void _refreshTags() {
    ref.invalidate(allTagsProvider);
    ref.invalidate(allSeriesProvider);
    ref.invalidate(favoriteTagsProvider);
  }

  Future<List<Tag>> _deleteTags(List<Tag> targets) async {
    final tagRepo = ref.read(tagRepositoryProvider);
    final failed = <Tag>[];
    for (final tag in targets) {
      try {
        final deleted = await tagRepo.deleteTag(tag.id!);
        if (deleted == 0) {
          failed.add(tag);
          _missingTagIds.add(tag.id!);
          _deleteErrors[tag.id!] = '记录已不存在，请刷新后核对。';
        } else {
          _missingTagIds.remove(tag.id);
          _deleteErrors.remove(tag.id);
        }
      } catch (error, stackTrace) {
        failed.add(tag);
        AppLogger.instance
            .error('Categories', '删除分类失败（ID：${tag.id}）', error, stackTrace);
        _deleteErrors[tag.id!] = '删除失败，请重试。';
      }
    }
    return failed;
  }

  void _showDeletionResult(int successCount, int failureCount,
      {int skippedCount = 0}) {
    AppTheme.showGlassToast(context,
        message: '分类删除完成：成功 $successCount 项'
            '${failureCount > 0 ? '，失败 $failureCount 项' : ''}'
            '${skippedCount > 0 ? '，跳过 $skippedCount 项' : ''}',
        icon: failureCount == 0 ? Icons.check_circle : Icons.error_outline,
        iconColor:
            failureCount == 0 ? AppTheme.successColor : AppTheme.errorColor,
        duration: const Duration(seconds: 4));
    if (failureCount > 0) {
      setState(() {});
    }
  }

  Future<void> _deleteSelectedTags() async {
    if (_isDeleting || _deleteDialogOpen || _selectedTagIds.isEmpty) return;
    _deleteDialogOpen = true;
    setState(() => _isDeleting = true);
    final targets = _selectedTags();
    final removable = targets
        .where(
            (tag) => !_isDefaultSeries(tag) && !_missingTagIds.contains(tag.id))
        .toList();
    final skipped = targets.where(_isDefaultSeries).toList();
    final missingCount = targets.length - removable.length - skipped.length;
    if (targets.isEmpty) {
      setState(() => _isDeleting = false);
      return;
    }

    final confirmed = await showGlassDialog<bool>(
      context: context,
      child: Padding(
        padding: const EdgeInsets.all(GlassConstants.spacingLarge),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('删除选中', style: AppTypography.dialogTitle(context)),
            const SizedBox(height: GlassConstants.spacingCompact),
            Text('确定要删除选中的 ${removable.length} 个标签/系列吗？此操作不可撤销。',
                style: TextStyle(color: AppTheme.getTextSecondary(context))),
            const SizedBox(height: GlassConstants.spacingSmall),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final tag in removable)
                      Text('• ${tag.displayName ?? tag.name}'),
                    if (skipped.isNotEmpty)
                      Text(
                          '预设系列将跳过：${skipped.map((tag) => tag.name).join('、')}',
                          style: TextStyle(color: AppTheme.warningColor)),
                  ],
                ),
              ),
            ),
            if (missingCount > 0)
              Text('$missingCount 项已不存在，本次不再提交删除；请刷新后核对。',
                  style: TextStyle(color: AppTheme.warningColor)),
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
                  onPressed: removable.isEmpty
                      ? null
                      : () => Navigator.pop(context, true),
                  style: AppButtonStyles.solid(color: AppTheme.errorColor),
                  child: const Text('删除'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    _deleteDialogOpen = false;
    if (confirmed != true || !mounted) {
      if (mounted) setState(() => _isDeleting = false);
      return;
    }
    try {
      final failed = await _deleteTags(removable);
      if (!mounted) return;
      _refreshTags();
      setState(() {
        _selectedTagIds..retainAll(failed.map((tag) => tag.id).toSet());
        if (_selectedTagIds.isEmpty) _isMultiSelectMode = false;
      });
      _showDeletionResult(removable.length - failed.length, failed.length,
          skippedCount: skipped.length);
    } finally {
      if (mounted) setState(() => _isDeleting = false);
    }
  }

  void _showTagContextMenu(Tag tag, Offset position) {
    // 默认系列类型不可右键操作
    final isDefaultSeries = _isDefaultSeries(tag);

    AppTheme.showGlassMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
          position.dx, position.dy, position.dx + 1, position.dy + 1),
      items: [
        if (!isDefaultSeries) ...[
          PopupMenuItem(
              value: 'edit',
              child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.edit, size: GlassConstants.iconAction),
                  title: Text('修改'))),
          PopupMenuItem(
              value: 'delete',
              child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.delete,
                      size: GlassConstants.iconAction,
                      color: AppTheme.errorColor),
                  title: Text('删除',
                      style: TextStyle(color: AppTheme.errorColor)))),
        ],
        if (isDefaultSeries)
          PopupMenuItem(
            enabled: false,
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.lock_outline,
                  size: GlassConstants.iconAction,
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.5)),
              title: Text('默认系列（不可修改）',
                  style: TextStyle(
                      color: AppTheme.getTextSecondary(context)
                          .withValues(alpha: 0.5))),
            ),
          ),
      ],
    ).then((value) {
      if (value == null) return;
      switch (value) {
        case 'edit':
          _showEditTagDialog(tag);
          break;
        case 'delete':
          if (!_isDeleting) _showDeleteTagConfirmDialog(tag);
          break;
      }
    });
  }

  void _showEditTagDialog(Tag tag) {
    showGlassDialog(
      context: context,
      child: StatefulBuilder(
        builder: (context, setDialogState) {
          final controller =
              TextEditingController(text: tag.displayName ?? tag.name);
          return SizedBox(
            width: GlassConstants.dialogWidth,
            child: Padding(
              padding: const EdgeInsets.all(GlassConstants.spacingLarge),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tag.type == Tag.typeCustom ? '修改标签' : '修改系列',
                      style: AppTypography.dialogTitle(context)),
                  const SizedBox(height: GlassConstants.spacingMedium),
                  TextField(
                    controller: controller,
                    decoration: const InputDecoration(hintText: '输入名称'),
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
                        onPressed: () async {
                          final name = controller.text.trim();
                          controller.dispose();
                          if (name.isNotEmpty) {
                            await ref
                                .read(tagRepositoryProvider)
                                .updateTag(tag.copyWith(
                                  name: name,
                                  displayName: name,
                                ));
                            ref.invalidate(allTagsProvider);
                            ref.invalidate(allSeriesProvider);
                          }
                          Navigator.pop(context);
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
  }

  Future<void> _showDeleteTagConfirmDialog(Tag tag) async {
    if (_isDeleting || _deleteDialogOpen) return;
    _deleteDialogOpen = true;
    final missing = _missingTagIds.contains(tag.id);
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
              Text(tag.type == Tag.typeCustom ? '删除标签' : '删除系列',
                  style: AppTypography.dialogTitle(context)),
              const SizedBox(height: GlassConstants.spacingCompact),
              Text(
                  missing
                      ? '"${tag.displayName ?? tag.name}"已不存在，本次不再提交删除，请刷新后核对。'
                      : '确定要删除"${tag.displayName ?? tag.name}"吗？此操作不可撤销。',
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
                    onPressed:
                        missing ? null : () => Navigator.pop(context, true),
                    style: AppButtonStyles.solid(color: AppTheme.errorColor),
                    child: const Text('删除'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    _deleteDialogOpen = false;
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _isDeleting = true);
    try {
      final failed = await _deleteTags([tag]);
      if (!mounted) return;
      if (failed.isEmpty) _refreshTags();
      _showDeletionResult(failed.isEmpty ? 1 : 0, failed.length);
      if (failed.isNotEmpty) {
        AppTheme.showGlassToast(context,
            message: _deleteErrors[failed.single.id]!,
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor,
            duration: const Duration(seconds: 4));
      }
    } finally {
      if (mounted) setState(() => _isDeleting = false);
    }
  }

  Future<void> _showAddTagDialog(String type) async {
    final result = await showGlassDialog<List<Tag>>(
      context: context,
      child: TagInputDialog(
        title: type == Tag.typeCustom ? '添加标签' : '添加系列',
        hintText: type == Tag.typeCustom
            ? '输入标签名称，回车或逗号分隔可连续添加'
            : '输入系列名称，回车或逗号分隔可连续添加',
        selectedTags: const [],
        availableTags: const [],
        showAvailable: false,
        newTagType: type,
      ),
    );
    if (result == null || result.isEmpty) return;
    final tagRepo = ref.read(tagRepositoryProvider);
    for (final tag in result) {
      await tagRepo.insertOrGetTag(tag.name, type);
    }
    ref.invalidate(allTagsProvider);
    ref.invalidate(allSeriesProvider);
  }
}
