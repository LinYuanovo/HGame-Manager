import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as path;

import '../../scraper/parse_utils.dart';
import '../models/models.dart';
import '../utils/backup_image_reference_resolver.dart';
import '../utils/game_data_paths.dart';
import '../utils/game_path_utils.dart';

/// 从已读取的本体记录和目录投影出通关列表。
Future<List<Game>> loadClearedGameCatalog(
  Iterable<Game> games, {
  required String? sortedPathsJson,
  required String? legacySortedPath,
  required String? clearedPathsJson,
}) async {
  final allGames = games.toList();
  final sortedPaths = _readConfiguredPaths(sortedPathsJson);
  if (sortedPaths.isEmpty &&
      legacySortedPath != null &&
      legacySortedPath.isNotEmpty) {
    sortedPaths.add(legacySortedPath);
  }
  final clearedPaths = _readConfiguredPaths(clearedPathsJson);
  final clearedRoots = {
    for (final sortedPath in sortedPaths) path.join(sortedPath, 'Cleared'),
    ...clearedPaths,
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
        if (allGamesByPath.containsKey(key) || backupOwners.containsKey(key)) {
          continue;
        }
        final candidate = await _loadGameFromDirectory(
            entity.path, path.basename(entity.path), null);
        if (candidate != null) putResult(candidate);
      }
    }
  }

  return result.values.toList();
}

List<String> _readConfiguredPaths(String? raw) {
  if (raw == null || !raw.startsWith('{')) return [];
  try {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return [
      for (final value in decoded.values)
        if (value != null && value.toString().isNotEmpty) value.toString(),
    ];
  } catch (_) {
    return [];
  }
}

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
