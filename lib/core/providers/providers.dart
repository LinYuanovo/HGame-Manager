import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import '../utils/app_settings.dart';
import '../repositories/game_repository.dart';
import '../repositories/tag_repository.dart';
import '../repositories/tool_repository.dart';
import '../services/game_scanner_service.dart';
import '../services/app_logger.dart';
import '../services/game_launch_service.dart';
import '../services/game_count_service.dart';
import '../services/save_path_service.dart';
import '../services/webdav_service.dart';
import '../services/backup_service.dart';
import '../services/game_move_service.dart';
import '../services/game_data_migration_service.dart';
import '../services/cleared_metadata_backup_service.dart';
import '../services/cleared_game_service.dart';
import '../services/cleared_state_migration_service.dart';
import '../services/folder_rename_service.dart';
import '../services/guide_window_service.dart';
import '../services/dlsite_service.dart';
import '../services/steam_service.dart';
import '../services/fan2d_service.dart';
import '../services/pilipili_service.dart';
import '../models/models.dart';
import '../../scraper/parse_utils.dart';
import '../models/context_menu_config.dart';
import '../services/process_probe.dart';
import '../utils/backup_image_reference_resolver.dart';
import '../utils/game_data_paths.dart';
import '../utils/game_path_utils.dart';

final sharedPreferencesProvider = Provider<AppSettings>((ref) {
  throw UnimplementedError('AppSettings not initialized');
});

final gameRepositoryProvider = Provider<GameRepository>((ref) {
  return GameRepository();
});

final tagRepositoryProvider = Provider<TagRepository>((ref) {
  return TagRepository();
});

final toolRepositoryProvider = Provider<ToolRepository>((ref) {
  return ToolRepository();
});

final gameScannerServiceProvider = Provider<GameScannerService>((ref) {
  final service = GameScannerService(
    gameRepository: ref.watch(gameRepositoryProvider),
    tagRepository: ref.watch(tagRepositoryProvider),
  );
  service.onGameProcessed = () {
    ref.invalidate(allGamesProvider);
    ref.invalidate(playedGamesProvider);
    ref.invalidate(favoriteGamesProvider);
    ref.invalidate(allTagsProvider);
    ref.invalidate(allSeriesProvider);
  };
  service.onProgress = (processed, total) {
    ref.read(scanProcessedProvider.notifier).state = processed;
    ref.read(scanTotalProvider.notifier).state = total;
  };
  service.shouldCancel = () => ref.read(scanCancelProvider);
  return service;
});

final processProbeProvider = Provider<ProcessProbe>((ref) {
  return const WindowsProcessProbe();
});

final gameLaunchServiceProvider = Provider<GameLaunchService>((ref) {
  return GameLaunchService(
    gameRepository: ref.read(gameRepositoryProvider),
    toolRepository: ref.read(toolRepositoryProvider),
    savePathService: ref.read(savePathServiceProvider),
    processProbe: ref.read(processProbeProvider),
  );
});

final gameCountServiceProvider = Provider<GameCountService>((ref) {
  return GameCountService(ref);
});

final webdavServiceProvider = Provider<WebdavService>((ref) {
  return WebdavService();
});

/// 存档备份服务 Provider
final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService();
});

final clearedMetadataBackupServiceProvider =
    Provider<ClearedMetadataBackupService>((ref) {
  return ClearedMetadataBackupService();
});

final clearedGameServiceProvider = Provider<ClearedGameService>((ref) {
  return ClearedGameService(
    repository: ref.read(gameRepositoryProvider),
    metadataBackups: ref.read(clearedMetadataBackupServiceProvider),
    moves: ref.read(gameMoveServiceProvider),
  );
});

final clearedStateMigrationServiceProvider =
    Provider<ClearedStateMigrationService>((ref) {
  return ClearedStateMigrationService(
    repository: ref.read(gameRepositoryProvider),
    settings: ref.read(sharedPreferencesProvider),
  );
});

final gameDataMigrationServiceProvider =
    Provider<GameDataMigrationService>((ref) {
  return GameDataMigrationService(
    gameRepository: ref.read(gameRepositoryProvider),
  );
});

final gameMoveServiceProvider = Provider<GameMoveService>((ref) {
  return GameMoveService(
    gameRepository: ref.read(gameRepositoryProvider),
  );
});

final folderRenameServiceProvider = Provider<FolderRenameService>((ref) {
  return FolderRenameService(
    gameRepository: ref.read(gameRepositoryProvider),
  );
});

final dlsiteServiceProvider = Provider<DlsiteService>((ref) => DlsiteService());
final steamServiceProvider = Provider<SteamService>((ref) => SteamService());
final fan2dServiceProvider = Provider<Fan2dService>((ref) => Fan2dService());

/// 攻略浮窗管理服务（独立系统窗口 + 全局快捷键）
final guideWindowServiceProvider = Provider<GuideWindowService>((ref) {
  final service = GuideWindowService(
    ref.watch(sharedPreferencesProvider),
    ref.watch(gameRepositoryProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});
final pilipiliServiceProvider = Provider<PilipiliService>((ref) {
  return PilipiliService();
});

final allGamesProvider = FutureProvider<List<Game>>((ref) async {
  try {
    final repository = ref.watch(gameRepositoryProvider);
    final prefs = ref.read(sharedPreferencesProvider);
    final keepPlayed = prefs.getBool(AppSettings.keepPlayedInGamesKey) ?? false;

    final games = keepPlayed
        ? await repository.getNonClearedGames()
        : await repository.getUnplayedUnclearedGames();

    // 通关记录即使只剩元数据，也只在“通关”页展示，不回到游戏库。
    return games.where((game) => !game.isCleared).toList();
  } catch (e, stackTrace) {
    AppLogger.instance.error('Providers', 'ERROR Loading Games', e, stackTrace);
    rethrow;
  }
});

final clearedGamesProvider = FutureProvider<List<Game>>((ref) async {
  try {
    final repository = ref.watch(gameRepositoryProvider);
    final prefs = ref.read(sharedPreferencesProvider);

    final allGames = await repository.getStoredGames();

    // Read all sorted paths
    final rawSorted = prefs.getString('sorted_paths') ?? '';
    final sortedPathList = <String>[];
    if (rawSorted.startsWith('{')) {
      try {
        final decoded = jsonDecode(rawSorted) as Map<String, dynamic>;
        for (final v in decoded.values) {
          final sp = v?.toString() ?? '';
          if (sp.isNotEmpty) sortedPathList.add(sp);
        }
      } catch (_) {
        // JSON解析失败时使用空列表
      }
    }
    // Backward compatibility
    if (sortedPathList.isEmpty) {
      final oldSorted = prefs.getString('sorted_path') ?? '';
      if (oldSorted.isNotEmpty) sortedPathList.add(oldSorted);
    }

    // Read all cleared paths
    final rawCleared = prefs.getString('cleared_paths') ?? '';
    final clearedPathList = <String>[];
    if (rawCleared.startsWith('{')) {
      try {
        final decodedCleared = jsonDecode(rawCleared) as Map<String, dynamic>;
        for (final v in decodedCleared.values) {
          final cp = v?.toString() ?? '';
          if (cp.isNotEmpty) clearedPathList.add(cp);
        }
      } catch (_) {
        // JSON解析失败时使用空列表
      }
    }

    final clearedRoots = {
      for (final sortedPath in sortedPathList) path.join(sortedPath, 'Cleared'),
      ...clearedPathList,
    };
    final allClearedGames = allGames.where((g) => g.isCleared).toList();
    final result = <Object, Game>{};
    final allGamesByPath = <String, Game>{
      for (final game in allGames) GamePathUtils.comparisonKey(game.path): game,
    };
    final backupOwners = <String, List<Game>>{};
    for (final game in allGames) {
      final registered = game.clearedBackupPath;
      if (registered == null || registered.isEmpty) continue;
      backupOwners
          .putIfAbsent(GamePathUtils.comparisonKey(registered), () => [])
          .add(game);
    }

    void putResult(Game game) {
      final title = game.customTitle ??
          removeVersionFromTitle(game.title ?? path.basename(game.path));
      final key = game.id ?? GamePathUtils.comparisonKey(game.path);
      result.putIfAbsent(key, () => game.copyWith(title: title));
    }

    // 每条记录先选择本体，其次选择有唯一登记归属的备份。
    for (final game in allClearedGames) {
      if (await Directory(game.path).exists()) {
        putResult(await _loadGameFromDirectory(
                game.path, path.basename(game.path), game) ??
            game);
        continue;
      }
      final registered = game.clearedBackupPath;
      if (registered != null &&
          registered.isNotEmpty &&
          backupOwners[GamePathUtils.comparisonKey(registered)]?.length == 1) {
        final backup = await _loadGameFromDirectory(
            registered, path.basename(registered), game);
        if (backup != null) {
          putResult(backup);
          continue;
        }
      }
      putResult(game.copyWith(pathMissing: true));
    }

    // 无记录的目录只作为展示候选。相同标题或来源不赋予数据库身份。
    for (final root in clearedRoots) {
      for (final (directoryPath, backupOnly) in [
        (root, false),
        (path.join(root, 'Backup'), true),
      ]) {
        final directory = Directory(directoryPath);
        if (!await directory.exists()) continue;
        await for (final entity in directory.list(followLinks: false)) {
          if (entity is! Directory ||
              (!backupOnly &&
                  path.basename(entity.path).toLowerCase() == 'backup')) {
            continue;
          }
          final key = GamePathUtils.comparisonKey(entity.path);
          if (allGamesByPath.containsKey(key) || backupOwners.containsKey(key))
            continue;
          final candidate = await _loadGameFromDirectory(
              entity.path, path.basename(entity.path), null);
          if (candidate != null) putResult(candidate);
        }
      }
    }

    return result.values.toList();
  } catch (e, stackTrace) {
    AppLogger.instance
        .error('Providers', 'ERROR Loading Cleared Games', e, stackTrace);
    rethrow;
  }
});

Future<Game?> _loadGameFromDirectory(
  String gamePath,
  String fallbackTitle,
  Game? existingDbGame,
) async {
  final gameDir = Directory(gamePath);
  if (!await gameDir.exists()) return null;

  final metadataFile = await GameDataPaths.existingMetadataFile(gameDir.path);
  Map<String, dynamic>? metadata;
  if (await metadataFile.exists()) {
    try {
      final content = await metadataFile.readAsString();
      metadata = jsonDecode(content) as Map<String, dynamic>;
    } catch (e) {
      debugPrint('[Cleared] metadata parse error for ${gameDir.path}: $e');
    }
  }

  final sourceUrlFile = await GameDataPaths.existingSourceUrlFile(gameDir.path);
  String? sourceUrl;
  if (await sourceUrlFile.exists()) {
    sourceUrl = (await sourceUrlFile.readAsString()).trim();
  }

  final imageDir = await GameDataPaths.existingImagesDir(gameDir.path);
  final List<String> imagePaths = [];
  if (await imageDir.exists()) {
    await for (final entity in imageDir.list()) {
      if (entity is File) {
        final ext = path.extension(entity.path).toLowerCase();
        if (['.jpg', '.jpeg', '.png', '.gif', '.webp'].contains(ext)) {
          imagePaths.add(entity.path);
        }
      }
    }
    imagePaths.sort();
  }

  final customTitle =
      existingDbGame?.customTitle ?? metadata?['custom_title'] as String?;
  final game = Game(
    id: existingDbGame?.id,
    path: gameDir.path,
    title: customTitle ??
        (metadata?['title'] as String?) ??
        existingDbGame?.title ??
        fallbackTitle,
    customTitle: customTitle,
    scrapedTitle:
        existingDbGame?.scrapedTitle ?? metadata?['scraped_title'] as String?,
    version: (metadata?['version'] as String?) ?? existingDbGame?.version,
    intro: (metadata?['intro'] as String?) ?? existingDbGame?.intro,
    features: (metadata?['features'] as String?) ?? existingDbGame?.features,
    changelog: (metadata?['changelog'] as String?) ?? existingDbGame?.changelog,
    downloadUrl:
        (metadata?['download_url'] as String?) ?? existingDbGame?.downloadUrl,
    sourceUrl: sourceUrl ??
        (metadata?['source_url'] as String?) ??
        existingDbGame?.sourceUrl,
    playCount: existingDbGame?.playCount ?? 0,
    lastPlayedTime: existingDbGame?.lastPlayedTime,
    addedTime: existingDbGame?.addedTime,
    isFavorite: existingDbGame?.isFavorite ?? false,
    isPlayed: existingDbGame?.isPlayed ?? true,
    isCleared: true,
    clearedBackupPath: existingDbGame?.clearedBackupPath,
    tags: existingDbGame?.tags ?? [],
    images: existingDbGame?.images.isNotEmpty == true
        ? existingDbGame!.images
        : imagePaths
            .asMap()
            .entries
            .map((e) => GameImage(
                  gameId: existingDbGame?.id ?? 0,
                  imagePath: e.value,
                  sortOrder: e.key,
                ))
            .toList(),
    coverIndex: existingDbGame?.coverIndex ?? 0,
    rating: existingDbGame?.rating ?? 0.0,
    review: existingDbGame?.review,
    savePath: existingDbGame?.savePath,
    playDuration: existingDbGame?.playDuration ?? 0,
    maker: (metadata?['maker'] as String?) ?? existingDbGame?.maker,
    makerUrl: (metadata?['maker_url'] as String?) ?? existingDbGame?.makerUrl,
    gameLauncher: existingDbGame?.gameLauncher,
    launcherLocked: existingDbGame?.launcherLocked ?? false,
    useLocaleEmulator: existingDbGame?.useLocaleEmulator ?? false,
    guide: (metadata?['guide'] as String?) ?? existingDbGame?.guide,
    introScrollPosition: existingDbGame?.introScrollPosition ?? 0.0,
    guideScrollPosition: existingDbGame?.guideScrollPosition ?? 0.0,
  );
  return BackupImageReferenceResolver.rewriteGameReferences(game);
}

final playedGamesProvider = FutureProvider<List<Game>>((ref) async {
  try {
    final repository = ref.watch(gameRepositoryProvider);
    return await repository.getPlayedGames();
  } catch (e, stackTrace) {
    AppLogger.instance
        .error('Providers', 'ERROR Loading Played Games', e, stackTrace);
    rethrow;
  }
});

final favoriteGamesProvider = FutureProvider<List<Game>>((ref) async {
  try {
    final repository = ref.watch(gameRepositoryProvider);
    final games = await repository.getFavoriteGames();
    return games;
  } catch (e, stackTrace) {
    AppLogger.instance
        .error('Providers', 'ERROR Loading Favorite Games', e, stackTrace);
    rethrow;
  }
});

final allTagsProvider = FutureProvider<List<Tag>>((ref) async {
  try {
    final repository = ref.watch(tagRepositoryProvider);
    return await repository.getCustomTags();
  } catch (e, stackTrace) {
    AppLogger.instance.error('Providers', 'ERROR Loading Tags', e, stackTrace);
    rethrow;
  }
});

final allSeriesProvider = FutureProvider<List<Tag>>((ref) async {
  try {
    final repository = ref.watch(tagRepositoryProvider);
    return await repository.getSeriesTags();
  } catch (e, stackTrace) {
    AppLogger.instance
        .error('Providers', 'ERROR Loading Series', e, stackTrace);
    rethrow;
  }
});

final favoriteTagsProvider = FutureProvider<List<Tag>>((ref) async {
  try {
    final repository = ref.watch(tagRepositoryProvider);
    return await repository.getFavoriteTags();
  } catch (e, stackTrace) {
    AppLogger.instance
        .error('Providers', 'ERROR Loading Favorite Tags', e, stackTrace);
    rethrow;
  }
});

final gamesByTagProvider =
    FutureProvider.family<List<Game>, int>((ref, tagId) async {
  try {
    final repository = ref.watch(gameRepositoryProvider);
    return await repository.getGamesByTag(tagId);
  } catch (e, stackTrace) {
    AppLogger.instance
        .error('Providers', 'ERROR Loading Games By Tag', e, stackTrace);
    rethrow;
  }
});

final searchGamesProvider =
    FutureProvider.family<List<Game>, String>((ref, query) async {
  try {
    final repository = ref.watch(gameRepositoryProvider);
    return await repository.searchGames(query);
  } catch (e, stackTrace) {
    if (kDebugMode) {
      debugPrint('ERROR Searching Games: $e\n$stackTrace');
    }
    rethrow;
  }
});

final selectedNavIndexProvider =
    StateProvider<int>((ref) => 1); // Default to games page

final libraryLocationProvider = StateProvider<int?>((ref) => null);

final viewModeProvider = StateProvider<ViewMode>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final index = prefs.getInt('view_mode') ?? 0;
  return ViewMode.values[index.clamp(0, ViewMode.values.length - 1)];
});

final sortModeProvider = StateProvider<SortMode>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final index = prefs.getInt('sort_mode') ?? 0;
  return SortMode.values[index.clamp(0, SortMode.values.length - 1)];
});

final fontSizeProvider = StateProvider<double>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return prefs.getDouble('font_size') ?? 14.0;
});

final detailFontSizeProvider = StateProvider<double>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return prefs.getDouble('detail_font_size') ?? 14.0;
});

final isScanningProvider = StateProvider<bool>((ref) => false);
final scanProcessedProvider = StateProvider<int>((ref) => 0);
final scanTotalProvider = StateProvider<int>((ref) => 0);
final scanCancelProvider = StateProvider<bool>((ref) => false);

final pageSizeProvider = StateProvider<int>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return prefs.getInt('page_size') ?? 50;
});

final isFixedColumnCountProvider = StateProvider<bool>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return prefs.getBool('fixed_column_count') ?? false;
});

final fixedColumnCountProvider = StateProvider<int>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return prefs.getInt('column_count') ?? 3;
});

final posterCoverAspectRatioProvider = StateProvider<double>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return AppSettings.normalizePosterCoverAspectRatio(
    prefs.getDouble(AppSettings.posterCoverAspectRatioKey),
  );
});

final savePathServiceProvider = Provider<SavePathService>((ref) {
  return SavePathService();
});

final saveScanProgressProvider = StateProvider<String>((ref) => '');
final isSaveScanningProvider = StateProvider<bool>((ref) => false);

final allToolsProvider = FutureProvider<List<Tool>>((ref) async {
  try {
    final repository = ref.watch(toolRepositoryProvider);
    return await repository.getAllTools();
  } catch (e, stackTrace) {
    AppLogger.instance.error('Providers', 'ERROR Loading Tools', e, stackTrace);
    rethrow;
  }
});

final doubleClickLaunchProvider = StateProvider<bool>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return prefs.getBool('double_click_launch') ?? false;
});

final currentPageProvider = StateProvider<Map<int, int>>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final jsonStr = prefs.getString('current_pages');
  if (jsonStr != null && jsonStr.isNotEmpty) {
    try {
      final Map<String, dynamic> decoded = jsonDecode(jsonStr);
      return decoded.map((k, v) => MapEntry(int.parse(k), v as int));
    } catch (_) {
      // JSON解析失败时返回空Map
    }
  }
  return {};
});

/// 右键菜单配置 Provider（普通游戏列表）
final contextMenuGamesProvider =
    StateNotifierProvider<ContextMenuConfigNotifier, ContextMenuConfig>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return ContextMenuConfigNotifier(
      prefs, AppSettings.contextMenuGamesKey, 'games');
});

/// 右键菜单配置 Provider（已玩游戏/通关页面）
final contextMenuPlayedProvider =
    StateNotifierProvider<ContextMenuConfigNotifier, ContextMenuConfig>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return ContextMenuConfigNotifier(
      prefs, AppSettings.contextMenuPlayedKey, 'played');
});

/// 菜单配置状态管理器
class ContextMenuConfigNotifier extends StateNotifier<ContextMenuConfig> {
  final AppSettings _prefs;
  final String _key;
  final String _mode;

  ContextMenuConfigNotifier(this._prefs, this._key, this._mode)
      : super(const ContextMenuConfig(items: [])) {
    _load();
  }

  void _load() {
    final jsonStr = _prefs.getString(_key);
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final map = jsonDecode(jsonStr) as Map<String, dynamic>;
        state = ContextMenuConfig.fromMap(map);
      } catch (e) {
        state = ContextMenuConfig.defaults(PresetMenuItems.getDefs(_mode));
      }
    } else {
      state = ContextMenuConfig.defaults(PresetMenuItems.getDefs(_mode));
    }
    _migrate();
  }

  /// 迁移旧配置：补入新增的预设菜单项
  void _migrate() {
    final presetDefs = PresetMenuItems.getDefs(_mode);
    final existingIds = state.items.map((i) => i.id).toSet();
    final missing = presetDefs.where((d) => !existingIds.contains(d.id));
    if (missing.isEmpty) return;

    final updated = List<ContextMenuItemState>.from(state.items);
    for (final def in missing) {
      // 查找预设中的位置，插入到相邻项附近
      final presetIndex = presetDefs.indexOf(def);
      int insertAt = updated.length;
      for (int i = presetIndex + 1; i < presetDefs.length; i++) {
        final neighborIdx = updated.indexWhere((e) => e.id == presetDefs[i].id);
        if (neighborIdx >= 0) {
          insertAt = neighborIdx;
          break;
        }
      }
      updated.insert(
          insertAt,
          ContextMenuItemState(
              id: def.id, enabled: def.defaultEnabled, order: insertAt));
    }
    state = ContextMenuConfig(items: updated);
  }

  Future<void> save() async {
    await _prefs.setString(_key, jsonEncode(state.toMap()));
  }

  void toggleItem(String id) {
    final updatedItems = state.items.map((item) {
      if (item.id == id) {
        return item.copyWith(enabled: !item.enabled);
      }
      return item;
    }).toList();
    state = ContextMenuConfig(items: updatedItems);
  }

  void moveItem(String id, int direction) {
    final items = List<ContextMenuItemState>.from(state.sortedItems);
    final index = items.indexWhere((i) => i.id == id);
    if (index < 0) return;

    final newIndex = index + direction;
    if (newIndex < 0 || newIndex >= items.length) return;

    final temp = items[index].order;
    items[index] = items[index].copyWith(order: items[newIndex].order);
    items[newIndex] = items[newIndex].copyWith(order: temp);

    state = ContextMenuConfig(items: items);
  }

  void reorderItem(int oldIndex, int newIndex) {
    final items = List<ContextMenuItemState>.from(state.sortedItems);
    if (newIndex > oldIndex) newIndex--;
    final item = items.removeAt(oldIndex);
    items.insert(newIndex, item);
    for (int i = 0; i < items.length; i++) {
      items[i] = items[i].copyWith(order: i);
    }
    state = ContextMenuConfig(items: items);
  }

  void resetToDefaults() {
    state = ContextMenuConfig.defaults(PresetMenuItems.getDefs(_mode));
  }
}

/// 刮削模式配置 Provider
final scrapeModeConfigsProvider =
    StateNotifierProvider<ScrapeModeConfigsNotifier, ScrapeModeConfigs>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return ScrapeModeConfigsNotifier(prefs);
});

class ScrapeModeConfigsNotifier extends StateNotifier<ScrapeModeConfigs> {
  final AppSettings _prefs;

  ScrapeModeConfigsNotifier(this._prefs) : super(ScrapeModeConfigs.defaults()) {
    _load();
  }

  void _load() {
    final jsonStr = _prefs.getString(AppSettings.scrapeModeConfigsKey);
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final map = jsonDecode(jsonStr) as Map<String, dynamic>;
        state = ScrapeModeConfigs.fromMap(map);
      } catch (e) {
        state = _migrateFromGlobal();
      }
    } else {
      state = _migrateFromGlobal();
    }
  }

  ScrapeModeConfigs _migrateFromGlobal() {
    final autoRename =
        _prefs.getBool(AppSettings.autoRenameFoldersKey) ?? false;
    final autoMove = _prefs.getBool(AppSettings.autoMoveToSortedKey) ?? false;
    return ScrapeModeConfigs(configs: {
      ScrapeMode.quickScrape: const ScrapeModeConfig(),
      ScrapeMode.rescrape:
          ScrapeModeConfig(renameFolder: autoRename, moveToSorted: autoMove),
      ScrapeMode.scraperCenter:
          ScrapeModeConfig(renameFolder: autoRename, moveToSorted: autoMove),
      ScrapeMode.singleAdd: const ScrapeModeConfig(),
      ScrapeMode.batchAdd: const ScrapeModeConfig(),
    });
  }

  Future<void> save() async {
    await _prefs.setString(
        AppSettings.scrapeModeConfigsKey, jsonEncode(state.toMap()));
  }

  void updateConfig(ScrapeMode mode, ScrapeModeConfig config) {
    state = ScrapeModeConfigs(configs: {...state.configs, mode: config});
  }

  void resetToDefaults() {
    state = ScrapeModeConfigs.defaults();
  }
}

final noImageModeProvider = StateProvider<bool>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return prefs.getBool(AppSettings.noImageModeKey) ?? false;
});

final coverMemorySavingProvider = StateProvider<bool>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return prefs.getBool(AppSettings.coverMemorySavingKey) ?? false;
});

final reduceMotionProvider = StateProvider<bool>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return prefs.getBool(AppSettings.reduceMotionKey) ?? false;
});

final sidebarRefreshProvider = StateProvider<int>((ref) => 0);
