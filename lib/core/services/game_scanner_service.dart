import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/models.dart';
import '../repositories/game_repository.dart';
import '../repositories/tag_repository.dart';
import '../utils/app_settings.dart';
import '../utils/cleared_game_path_utils.dart';
import '../utils/game_data_paths.dart';
import '../utils/game_path_utils.dart';
import 'app_logger.dart';
import 'game_data_migration_service.dart';
import 'cleared_metadata_backup_service.dart';
import 'scan_metadata_cache.dart';

class _ParsedGameData {
  final String folderPath;
  final String? title;
  final String? customTitle;
  final String? scrapedTitle;
  final String? version;
  final String? intro;
  final String? features;
  final String? changelog;
  final String? downloadUrl;
  final String? sourceUrl;
  final List<String> imagePaths;
  final List<String> tagNames;
  final bool syncCustomTags;
  final String? seriesName;
  final int? existingGameId;
  final String? guide;
  final String metadataFingerprint;
  final bool migrationChecked;

  _ParsedGameData({
    required this.folderPath,
    this.title,
    this.customTitle,
    this.scrapedTitle,
    this.version,
    this.intro,
    this.features,
    this.changelog,
    this.downloadUrl,
    this.sourceUrl,
    required this.imagePaths,
    required this.tagNames,
    required this.syncCustomTags,
    this.seriesName,
    this.existingGameId,
    this.guide,
    required this.metadataFingerprint,
    required this.migrationChecked,
  });
}

class GameScannerService {
  final _log = AppLogger.instance;
  final GameRepository _gameRepository;
  final ClearedMetadataBackupService _clearedMetadataBackupService;

  void Function()? onGameProcessed;
  void Function(int processed, int total)? onProgress;
  bool Function()? shouldCancel;

  bool _isScanning = false;
  bool get isScanning => _isScanning;

  GameScannerService({
    GameRepository? gameRepository,
    TagRepository? tagRepository,
    ClearedMetadataBackupService? clearedMetadataBackupService,
    this.onGameProcessed,
    this.onProgress,
    this.shouldCancel,
  })  : _gameRepository = gameRepository ?? GameRepository(),
        _clearedMetadataBackupService =
            clearedMetadataBackupService ?? ClearedMetadataBackupService();

  GameDataMigrationService get _migrationService =>
      GameDataMigrationService(gameRepository: _gameRepository);

  Future<void> scanGameLibrary(String libraryPath,
      {List<String> ignoreFolders = const [],
      List<String> blacklistPaths = const []}) async {
    if (_isScanning) {
      _log.info('Scan', 'Already scanning, skipping duplicate request');
      return;
    }
    _isScanning = true;
    _gameRepository.invalidatePathCache();

    _log.info('Scan', 'Starting Game Scan, libraryPath=$libraryPath');

    try {
      final scanDir = Directory(libraryPath);
      if (!await scanDir.exists()) {
        _log.warning('Scan', 'Scan directory does not exist: $libraryPath');
        return;
      }

      // ── Phase 1: Scan folders, filter by blacklist and metadata change ──
      _log.info('Scan', 'Phase 1: Scanning folders...');
      final allFolders = await _scanGameFolders(libraryPath, ignoreFolders);
      // 规范化黑名单路径进行比较（统一反斜杠、转小写）
      final normalizedBlacklist =
          blacklistPaths.map(_normalizedPathKey).toSet();
      final seenPaths = <String>{};
      final filteredFolders = allFolders.where((f) {
        final normalized = _normalizedPathKey(f);
        return !normalizedBlacklist.contains(normalized) &&
            seenPaths.add(normalized);
      }).toList();

      final prefs = await AppSettings.load();
      final fingerprintCache = ScanMetadataCache(prefs.dataDirectory);
      final scanFingerprints = await fingerprintCache.read();
      final fingerprintUpdates = <String, String>{};
      final migratedIds =
          prefs.getStringList(AppSettings.startupMigratedGameIdsKey)?.toSet() ??
              <String>{};
      var migratedIdsDirty = false;

      final existingGames = await _gameRepository.getStoredGames();
      final gamePathMap = <String, Game>{};
      final backupPaths = <String>{};
      for (final g in existingGames) {
        gamePathMap[_normalizedPathKey(g.path)] = g;
        final backupPath = g.clearedBackupPath;
        if (backupPath != null && backupPath.isNotEmpty) {
          backupPaths.add(_normalizedPathKey(backupPath));
        }
      }

      final foldersToProcess = <String>[];
      for (final folder in filteredFolders) {
        if (shouldCancel?.call() == true) break;
        final folderKey = _normalizedPathKey(folder);
        final existing = gamePathMap[folderKey];
        if (existing == null && backupPaths.contains(folderKey)) continue;

        if (existing != null && existing.id != null) {
          final metadataFile = await GameDataPaths.existingMetadataFile(folder);
          if (!await metadataFile.exists()) continue;
          final stat = await metadataFile.stat();
          if (stat.type != FileSystemEntityType.file) continue;
          final recordKey = _recordCacheKey(existing.id!, existing.addedTime);
          final fingerprint = '$recordKey${_metadataFingerprint(stat)}';
          final cachedFingerprint = scanFingerprints[folderKey];
          if (cachedFingerprint == fingerprint) continue;

          // 没有该记录的指纹时沿用旧规则，避免旧元数据覆盖已入库资料。
          if (cachedFingerprint?.startsWith(recordKey) != true &&
              existing.addedTime != null &&
              !stat.modified.isAfter(existing.addedTime!)) {
            fingerprintUpdates[folderKey] = fingerprint;
            continue;
          }
        }
        foldersToProcess.add(folder);
      }

      final skippedCount = filteredFolders.length - foldersToProcess.length;
      _log.info('Scan',
          'Phase 1 done: ${filteredFolders.length} total, ${foldersToProcess.length} to process, $skippedCount skipped');
      if (kDebugMode) {
        debugPrint(
            '[Scan] Phase 1: ${filteredFolders.length} folders found, ${foldersToProcess.length} need processing, $skippedCount skipped (unchanged)');
      }

      if (foldersToProcess.isEmpty) {
        await fingerprintCache.save(fingerprintUpdates);
        // Still need to clean up missing folders
        await _removeStaleEntries(existingGames, libraryPath);
        _log.info('Scan', 'Scan Complete: nothing to process');
        return;
      }

      onProgress?.call(0, foldersToProcess.length);

      // ── Phase 2: Parse metadata in small batches to avoid disk I/O spikes ──
      _log.info('Scan', 'Phase 2: Parsing metadata...');
      final parsedGames = <_ParsedGameData>[];
      const parseBatchSize = 8;
      for (int i = 0; i < foldersToProcess.length; i += parseBatchSize) {
        if (shouldCancel?.call() == true) break;

        final batch = foldersToProcess.skip(i).take(parseBatchSize).toList();
        final results = await Future.wait(batch.map((f) => _parseFolder(
              f,
              gamePathMap,
              migratedIds,
            )));
        for (final r in results) {
          if (r == null) continue;
          parsedGames.add(r);
          final id = r.existingGameId;
          if (id != null &&
              r.migrationChecked &&
              !migratedIds.contains(id.toString())) {
            migratedIds.add(id.toString());
            migratedIdsDirty = true;
          }
        }
        onProgress?.call(i + batch.length, foldersToProcess.length);
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }

      _log.info('Scan', 'Phase 2 done: parsed ${parsedGames.length} games');

      if (parsedGames.isEmpty) {
        await fingerprintCache.save(fingerprintUpdates);
        await _removeStaleEntries(existingGames, libraryPath);
        _log.info('Scan', 'Scan Complete: no valid metadata found');
        return;
      }

      // ── Phase 3: Batch DB write in a single transaction ──
      _log.info('Scan', 'Phase 3: Writing to database...');
      final committedFingerprints =
          await _batchWriteToDatabase(parsedGames, gamePathMap);
      fingerprintUpdates.addAll(committedFingerprints);
      await fingerprintCache.save(fingerprintUpdates);
      if (migratedIdsDirty) {
        await _saveMigratedIds(prefs, migratedIds);
      }

      // Clean up missing folders
      await _removeStaleEntries(existingGames, libraryPath);

      final duplicateCount = parsedGames.length - committedFingerprints.length;
      _log.info('Scan',
          'Scan Complete: processed ${committedFingerprints.length}/${foldersToProcess.length}, skipped $skippedCount (unchanged)，重复路径跳过 $duplicateCount 个');
    } catch (e, stackTrace) {
      _log.error('Scan', 'FATAL ERROR in Game Scan', e, stackTrace);
      rethrow;
    } finally {
      _isScanning = false;
      onGameProcessed?.call();
    }
  }

  /// 扫描多个游戏库目录
  Future<void> scanMultipleLibraries(
    List<String> libraryPaths, {
    List<String> ignoreFolders = const [],
    List<String> blacklistPaths = const [],
  }) async {
    for (final libraryPath in libraryPaths) {
      await scanGameLibrary(libraryPath,
          ignoreFolders: ignoreFolders, blacklistPaths: blacklistPaths);
    }
  }

  Future<void> _saveMigratedIds(
    AppSettings prefs,
    Set<String> migratedIds,
  ) async {
    final sortedIds = migratedIds.toList()
      ..sort((left, right) {
        final leftId = int.tryParse(left);
        final rightId = int.tryParse(right);
        if (leftId != null && rightId != null) {
          return leftId.compareTo(rightId);
        }
        return left.compareTo(right);
      });
    await prefs.setStringList(AppSettings.startupMigratedGameIdsKey, sortedIds);
    await prefs.flush();
  }

  String _recordCacheKey(int id, DateTime? addedTime) =>
      '$id:${addedTime?.microsecondsSinceEpoch ?? ''}:';

  String _metadataFingerprint(FileStat stat) =>
      '${stat.modified.millisecondsSinceEpoch}:${stat.size}';

  String _normalizedPathKey(String value) => GamePathUtils.comparisonKey(value);

  Future<List<String>> _scanGameFolders(
      String rootPath, List<String> ignoreFolders) async {
    final folders = <String>[];
    final dir = Directory(rootPath);
    if (!await dir.exists()) return folders;

    await for (final entity in dir.list(followLinks: false)) {
      if (entity is Directory) {
        final folderName = path.basename(entity.path);
        final folderNameLower = folderName.toLowerCase();
        // 忽略用户设置的文件夹、Cleared目录（已通关）和Backup目录（已通关备份）
        if (ignoreFolders.any((f) => f.toLowerCase() == folderNameLower) ||
            folderNameLower == GameDataPaths.dataDirName.toLowerCase() ||
            folderNameLower == 'backup' ||
            folderNameLower == 'cleared') {
          continue;
        }
        final metadataFile =
            await GameDataPaths.existingMetadataFile(entity.path);
        if (await metadataFile.exists()) {
          folders.add(entity.path);
        } else {
          folders.addAll(await _scanGameFolders(entity.path, ignoreFolders));
        }
      }
    }
    return folders;
  }

  Future<_ParsedGameData?> _parseFolder(
    String folderPath,
    Map<String, Game> existingGameMap,
    Set<String> migratedIds,
  ) async {
    try {
      final existingGame = existingGameMap[_normalizedPathKey(folderPath)];
      final existingId = existingGame?.id;
      final migrationAlreadyDone =
          existingId != null && migratedIds.contains(existingId.toString());
      final hasLegacyGameData =
          await _migrationService.hasLegacyGameData(folderPath);
      var migrationChecked = migrationAlreadyDone;
      if (hasLegacyGameData) {
        final result = await _migrationService.migrateGameDirectory(
          folderPath,
          gameId: existingId,
          logNoop: false,
        );
        migrationChecked = result.gameDirectoryExists;
        if (result.changed) {
          _log.info(
            'Scan',
            '迁移旧版工作目录后继续解析: id=${existingId ?? '-'}, path=$folderPath',
          );
        }
      }

      final metadataFile = await GameDataPaths.existingMetadataFile(folderPath);
      final stat = await metadataFile.stat();
      if (stat.type != FileSystemEntityType.file) return null;
      final metadata =
          jsonDecode(await metadataFile.readAsString()) as Map<String, dynamic>;

      final sourceUrlFile =
          await GameDataPaths.existingSourceUrlFile(folderPath);
      String? sourceUrl;
      if (await sourceUrlFile.exists()) {
        sourceUrl = (await sourceUrlFile.readAsString()).trim();
      }

      final imageDir = await GameDataPaths.existingImagesDir(folderPath);
      final List<String> imagePaths = [];
      if (await imageDir.exists()) {
        await for (final entity in imageDir.list(followLinks: false)) {
          if (entity is File) {
            final ext = path.extension(entity.path).toLowerCase();
            if (ext == '.jpg' ||
                ext == '.jpeg' ||
                ext == '.png' ||
                ext == '.gif' ||
                ext == '.webp') {
              imagePaths.add(entity.path);
            }
          }
        }
        imagePaths.sort();
      }

      final folderName = path.basename(folderPath);

      String? title = metadata['title'] as String?;
      final customTitle = metadata.containsKey('custom_title')
          ? metadata['custom_title'] as String?
          : existingGame?.customTitle;
      final scrapedTitle = metadata['scraped_title'] as String? ??
          existingGame?.scrapedTitle ??
          title;
      title = customTitle ?? title;
      if (title == null || title.isEmpty) {
        title = folderName;
      }

      final tagNames = <String>[];
      final tagsList = metadata['tags'] as List<dynamic>?;
      if (tagsList != null) {
        for (final t in tagsList) {
          if (t is String && t.isNotEmpty) tagNames.add(t);
        }
      }
      // 兼容旧刮削元数据：厂商标签可能只存在于数据库关系中。
      final makerName = metadata['maker'] as String?;
      if (makerName != null &&
          !tagNames.contains(makerName) &&
          existingGame?.tags.any((tag) =>
                  tag.type == Tag.typeCustom && tag.name == makerName) ==
              true) {
        tagNames.add(makerName);
      }

      return _ParsedGameData(
        folderPath: folderPath,
        title: title,
        customTitle: customTitle,
        scrapedTitle: scrapedTitle,
        version: metadata['version'] as String?,
        intro: metadata['intro'] as String?,
        features: metadata['features'] as String?,
        changelog: metadata['changelog'] as String?,
        downloadUrl: metadata['download_url'] as String?,
        sourceUrl: sourceUrl ?? metadata['source_url'] as String?,
        imagePaths: imagePaths,
        tagNames: tagNames,
        syncCustomTags: metadata['tags'] is List,
        seriesName: metadata['series'] as String?,
        existingGameId: existingGame?.id,
        guide: metadata['guide'] as String?,
        metadataFingerprint: _metadataFingerprint(stat),
        migrationChecked: migrationChecked,
      );
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('Scan', '[Scan] Error parsing $folderPath: $e', e, stackTrace);
      return null;
    }
  }

  Future<Map<String, String>> _batchWriteToDatabase(
      List<_ParsedGameData> parsedGames,
      Map<String, Game> existingGameMap) async {
    String? writingPath;
    return _gameRepository.transaction((txn) async {
      final currentPaths =
          await _gameRepository.getGameIdsByPathKey(executor: txn);
      final seenPaths = <String>{};
      final gamesToWrite = parsedGames.where((data) {
        final key = _normalizedPathKey(data.folderPath);
        final existing = existingGameMap[key];
        if (!seenPaths.add(key) || currentPaths[key] != existing?.id) {
          _log.info('Scan', '路径记录已变化，跳过旧扫描结果: ${data.folderPath}');
          return false;
        }
        return true;
      }).toList();
      // Collect all unique tags
      final allTags = <String, String>{}; // key: "type:name", value: name
      for (final data in gamesToWrite) {
        for (final tag in data.tagNames) {
          allTags['${Tag.typeCustom}:$tag'] = tag;
        }
        if (data.seriesName != null && data.seriesName!.isNotEmpty) {
          allTags['${Tag.typeSeries}:${data.seriesName}'] = data.seriesName!;
        }
      }

      // Insert all tags (INSERT OR IGNORE)
      for (final entry in allTags.entries) {
        final parts = entry.key.split(':');
        await txn.insert(
            'tags',
            {
              'name': entry.value,
              'type': parts[0],
              'display_name': entry.value,
              'is_favorite': 0,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }

      // Get all tag IDs
      final tagMaps = await txn.query('tags');
      final tagIdMap = <String, int>{};
      for (final map in tagMaps) {
        tagIdMap['${map['type']}:${map['name']}'] = map['id'] as int;
      }

      final committedFingerprints = <String, String>{};
      // Process each game
      for (final data in gamesToWrite) {
        writingPath = data.folderPath;
        final pathKey = _normalizedPathKey(data.folderPath);
        final existing = existingGameMap[pathKey];

        final gameMap = <String, dynamic>{
          'path': existing?.path ?? data.folderPath,
          'title': data.title,
          'custom_title': data.customTitle,
          'scraped_title': data.scrapedTitle,
          'version': data.version,
          'intro': data.intro,
          'features': data.features,
          'changelog': data.changelog,
          'download_url': data.downloadUrl,
          'source_url': data.sourceUrl,
          'guide': data.guide,
        };

        final int gameId;
        final DateTime? addedTime;
        if (existing != null) {
          // 扫描只更新元数据，用户状态可能已在解析阶段并发修改。
          await txn.update('games', gameMap,
              where: 'id = ?', whereArgs: [existing.id]);
          gameId = existing.id!;
          addedTime = existing.addedTime;
        } else {
          addedTime = DateTime.now();
          gameMap['added_time'] = addedTime.toIso8601String();
          gameId = await txn.insert('games', gameMap);
        }

        // 元数据中的普通标签作为当前值，重新扫描时同步移除已删除的标签。
        if (data.syncCustomTags) {
          await txn.delete('game_tag_relation',
              where: 'game_id = ? AND tag_id IN '
                  '(SELECT id FROM tags WHERE type = ?)',
              whereArgs: [gameId, Tag.typeCustom]);
        }

        // Insert game-tag relations (INSERT OR IGNORE)
        for (final tagName in data.tagNames) {
          final tagId = tagIdMap['${Tag.typeCustom}:$tagName'];
          if (tagId != null) {
            await txn.insert(
                'game_tag_relation',
                {
                  'game_id': gameId,
                  'tag_id': tagId,
                },
                conflictAlgorithm: ConflictAlgorithm.ignore);
          }
        }
        if (data.seriesName != null && data.seriesName!.isNotEmpty) {
          final tagId = tagIdMap['${Tag.typeSeries}:${data.seriesName}'];
          if (tagId != null) {
            await txn.insert(
                'game_tag_relation',
                {
                  'game_id': gameId,
                  'tag_id': tagId,
                },
                conflictAlgorithm: ConflictAlgorithm.ignore);
          }
        }

        // Batch insert game images
        // 保留外部图片（URL图片/应用存储目录图片，非游戏目录下的图片）
        final sep = Platform.pathSeparator;
        final gameImagesDir1 =
            '${GameDataPaths.imagesDir(data.folderPath).path}$sep';
        final gameImagesDir2 =
            '${GameDataPaths.legacyImagesDir(data.folderPath).path}$sep';
        // 单数 image 目录为游戏自带资源目录，其中的路径按外部图片保留
        final externalImages = await txn.query(
          'game_images',
          where:
              'game_id = ? AND image_path NOT LIKE ? AND image_path NOT LIKE ?',
          whereArgs: [gameId, '$gameImagesDir1%', '$gameImagesDir2%'],
        );

        // 删除所有图片
        await txn
            .delete('game_images', where: 'game_id = ?', whereArgs: [gameId]);

        // 合并本地图片和外部图片，按原有 sort_order 排序后插入
        final allImages = <Map<String, dynamic>>[];
        for (int i = 0; i < data.imagePaths.length; i++) {
          allImages.add({'image_path': data.imagePaths[i], 'sort_order': i});
        }
        for (final img in externalImages) {
          allImages.add({
            'image_path': img['image_path'],
            'sort_order': img['sort_order']
          });
        }
        allImages.sort((a, b) =>
            (a['sort_order'] as int).compareTo(b['sort_order'] as int));

        if (allImages.isNotEmpty) {
          final batch = txn.batch();
          for (final img in allImages) {
            batch.insert('game_images', {
              'game_id': gameId,
              'image_path': img['image_path'],
              'sort_order': img['sort_order'],
            });
          }
          await batch.commit(noResult: true);
        }
        committedFingerprints[pathKey] =
            '${_recordCacheKey(gameId, addedTime)}${data.metadataFingerprint}';
      }
      return committedFingerprints;
    }).catchError((Object error, StackTrace stackTrace) {
      _log.error(
          'Scan',
          '批量写库失败: path=${writingPath ?? "准备阶段"}，共 ${parsedGames.length} 条',
          error,
          stackTrace);
      Error.throwWithStackTrace(error, stackTrace);
    });
  }

  Future<void> _removeStaleEntries(
    List<Game> existingGames,
    String libraryPath,
  ) async {
    final normalizedLibraryPath = _normalizedPathKey(libraryPath);

    for (final game in existingGames) {
      try {
        final storedPath = game.id == null
            ? game.path
            : await _gameRepository.getStoredGamePath(game.id!);
        if (storedPath == null) continue;
        final dir = Directory(storedPath);
        if (game.isCleared) {
          if (!await dir.exists() && game.id != null) {
            final storedGame =
                await _gameRepository.getStoredGameByPath(storedPath);
            if (storedGame != null &&
                storedGame.id == game.id &&
                storedGame.isCleared) {
              await _clearedMetadataBackupService.refresh(storedGame);
            }
          }
          continue;
        }

        if (!ClearedGamePathUtils.isSameOrChildPath(
            storedPath, normalizedLibraryPath)) {
          continue;
        }

        if (!await dir.exists()) {
          _log.info('Scan', '游戏路径失效，保留记录以便重新定位: id=${game.id}');
        }
      } catch (e, stackTrace) {
        AppLogger.instance.error(
            'Scan', '[Scan] Error checking game folder: $e', e, stackTrace);
      }
    }
  }
}
