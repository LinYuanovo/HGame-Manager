import 'dart:convert';
import 'dart:io';

import '../models/models.dart';
import '../repositories/game_repository.dart';
import '../utils/game_data_paths.dart';
import '../utils/game_path_utils.dart';
import '../utils/path_reference_rewriter.dart';
import 'app_logger.dart';
import 'cleared_metadata_backup_service.dart';
import 'folder_move_progress.dart';
import 'folder_rename_service.dart';
import 'folder_transfer_service.dart';

/// 保存游戏标签，同时保持目录元数据与数据库一致。
class GameTagEditService {
  final GameRepository repository;
  final ClearedMetadataBackupService clearedMetadataBackupService;

  GameTagEditService({
    required this.repository,
    ClearedMetadataBackupService? clearedMetadataBackupService,
  }) : clearedMetadataBackupService =
            clearedMetadataBackupService ?? ClearedMetadataBackupService();

  Future<Game> saveTags(Game game, List<Tag> tags,
      {Map<String, dynamic> metadataChanges = const {},
      String? destinationPath,
      void Function(FolderMoveProgress)? onProgress,
      bool Function()? shouldCancel}) async {
    if (game.id == null) throw StateError('编辑标签需要已入库的游戏');
    final storedPath = await repository.getStoredGamePath(game.id!);
    if (storedPath == null) throw StateError('游戏记录已不存在');
    if (GamePathUtils.comparisonKey(storedPath) !=
        GamePathUtils.comparisonKey(game.path)) {
      final stored = await repository.getStoredGameByPath(storedPath);
      final backupPath = stored?.isCleared == true
          ? await repository.findBackupPathForGame(stored!, forMutation: true)
          : null;
      if (backupPath == null ||
          GamePathUtils.comparisonKey(backupPath) !=
              GamePathUtils.comparisonKey(game.path) ||
          await Directory(storedPath).exists()) {
        throw StateError('游戏路径已变化，请刷新后重试');
      }
    }
    game = game.copyWith(path: storedPath);
    final seen = <String>{};
    final normalized = <Tag>[];
    for (final tag in tags) {
      final name = tag.name.trim();
      if (name.isNotEmpty && seen.add('${tag.type}:${name.toLowerCase()}')) {
        normalized.add(tag.copyWith(name: name));
      }
    }
    final updated = game.copyWith(tags: normalized);
    metadataChanges = {
      ...metadataChanges,
      'title': updated.title,
      'custom_title': updated.customTitle,
      'scraped_title': updated.scrapedTitle
    };
    if (destinationPath != null && destinationPath != game.path) {
      final occupied = await repository.getStoredGameByPath(destinationPath);
      if (occupied != null && occupied.id != game.id) {
        throw const FolderMoveException('目标路径已被其他游戏占用');
      }
      String? relocatedText(String? value) =>
          PathReferenceRewriter.relocateReferences(
              value, game.path, destinationPath);
      final relocated = updated.copyWith(
        path: destinationPath,
        intro: relocatedText(updated.intro),
        features: relocatedText(updated.features),
        changelog: relocatedText(updated.changelog),
        guide: relocatedText(updated.guide),
        gameLauncher: PathReferenceRewriter.relocateLocalPath(
            updated.gameLauncher, game.path, destinationPath),
      );
      final relocatedChanges =
          jsonDecode(relocatedText(jsonEncode(metadataChanges))!)
              as Map<String, dynamic>;
      await FolderTransferService().moveDirectory(
        source: Directory(game.path),
        target: Directory(destinationPath),
        onProgress: onProgress,
        shouldCancel: shouldCancel,
        commit: () async {
          await _saveDirectoryGame(relocated, relocatedChanges,
              oldPath: game.path);
        },
      );
      return (await repository.getGameById(game.id!))!;
    }
    if (!await Directory(game.path).exists()) {
      return _saveMissingDirectoryGame(updated, metadataChanges);
    }
    await _saveDirectoryGame(updated, metadataChanges);
    return await repository.getGameById(game.id!) ?? updated;
  }

  Future<({Game saved, String? warning})> saveDetails({
    required Game previous,
    required Game edited,
    required List<Tag> tags,
    required Map<String, dynamic> metadataChanges,
    required String? destinationPath,
    required String? sourceUrl,
    required String? missingOriginalPath,
  }) async {
    final saved = await saveTags(edited, tags,
        metadataChanges: metadataChanges, destinationPath: destinationPath);
    String? warning;
    if (destinationPath != null) {
      try {
        await FolderRenameService(gameRepository: repository)
            .syncRelatedBackupName(previous, saved);
      } catch (error, stack) {
        AppLogger.instance.error('GameTags', '关联备份同步失败', error, stack);
        warning = '游戏资料已保存，关联备份未能同步，请手动核对';
      }
    }
    try {
      final recordPath = missingOriginalPath ?? saved.path;
      if (await Directory(recordPath).exists()) {
        if (sourceUrl == null) {
          for (final file in [
            GameDataPaths.sourceUrlFile(recordPath),
            GameDataPaths.legacySourceUrlFile(recordPath),
          ]) {
            if (await file.exists()) await file.delete();
          }
        } else {
          await GameDataPaths.ensureDataDir(recordPath);
          await GameDataPaths.sourceUrlFile(recordPath)
              .writeAsString(sourceUrl, flush: true);
        }
      }
    } catch (error, stack) {
      AppLogger.instance.error('GameTags', '来源文件未同步', error.runtimeType, stack);
      warning =
          warning == null ? '游戏资料已保存，来源文件未同步，请检查游戏目录' : '游戏资料已保存，请核对来源文件和关联备份';
    }
    return (saved: saved, warning: warning);
  }

  Future<Game> _saveDirectoryGame(
      Game game, Map<String, dynamic> metadataChanges,
      {String? oldPath}) async {
    final metadataFile = await GameDataPaths.existingMetadataFile(game.path);
    final existed = await metadataFile.exists();
    final original = existed ? await metadataFile.readAsString() : null;
    final metadata = original != null
        ? jsonDecode(oldPath == null
            ? original
            : PathReferenceRewriter.relocateReferences(
                original, oldPath, game.path)!) as Map<String, dynamic>
        : <String, dynamic>{
            if (game.title != null) 'title': game.title,
            if (game.version != null) 'version': game.version,
            if (game.intro != null) 'intro': game.intro,
            if (game.features != null) 'features': game.features,
            if (game.changelog != null) 'changelog': game.changelog,
            if (game.downloadUrl != null) 'download_url': game.downloadUrl,
            if (game.sourceUrl != null) 'source_url': game.sourceUrl,
            if (game.guide != null) 'guide': game.guide,
            if (game.maker != null) 'maker': game.maker,
            if (game.makerUrl != null) 'maker_url': game.makerUrl,
          };
    metadata.addAll(metadataChanges);
    metadata['tags'] = game.tags
        .where((tag) => tag.type == Tag.typeCustom)
        .map((tag) => tag.name)
        .toList();
    final series = game.tags.where((tag) => tag.type == Tag.typeSeries);
    if (series.length == 1) {
      metadata['series'] = series.single.name;
    } else if (series.isEmpty) {
      metadata.remove('series');
    }

    await metadataFile.parent.create(recursive: true);
    final temporary = File('${metadataFile.path}.tags.tmp');
    var replaced = false;
    var keepRecovery = false;
    try {
      await temporary.writeAsString(jsonEncode(metadata), flush: true);
      await repository.updateGameWithTags(game, oldPath: oldPath,
          beforeCommit: () async {
        await temporary.rename(metadataFile.path);
        replaced = true;
      });
    } catch (error, stackTrace) {
      if (replaced) {
        keepRecovery = true;
        if (original != null) {
          await temporary.writeAsString(original, flush: true);
          await temporary.rename(metadataFile.path);
        } else {
          await metadataFile.delete();
        }
        keepRecovery = false;
      }
      AppLogger.instance.error('GameTags', '保存游戏标签失败', error, stackTrace);
      rethrow;
    } finally {
      try {
        if (!keepRecovery && await temporary.exists()) {
          await temporary.delete();
        }
      } catch (error) {
        AppLogger.instance.warning('GameTags', '元数据临时文件清理失败：$error');
      }
    }
    return game;
  }

  /// 本体已删除时仍可编辑通关资料，标签变更需恢复游戏目录后同步。
  Future<Game> _saveMissingDirectoryGame(
      Game game, Map<String, dynamic> metadataChanges) async {
    final current = await repository.getGameById(game.id!);
    if (current == null) throw StateError('游戏记录已不存在');
    Set<String> names(List<Tag> tags) => tags
        .map((tag) => '${tag.type}:${tag.name.trim().toLowerCase()}')
        .toSet();
    final previousTags = names(current.tags);
    final editedTags = names(game.tags);
    if (previousTags.length != editedTags.length ||
        !previousTags.containsAll(editedTags)) {
      throw StateError('游戏文件夹不存在，请恢复文件夹后修改标签；其他资料可继续编辑');
    }

    File? savedBackup;
    final oldBackup = game.isCleared
        ? await clearedMetadataBackupService.find(current)
        : null;
    final oldContent =
        oldBackup == null ? null : await oldBackup.readAsString();
    try {
      await repository.updateGameWithTags(game, beforeCommit: () async {
        if (game.isCleared) {
          savedBackup = await clearedMetadataBackupService.refresh(game,
              metadataChanges: metadataChanges);
        }
      });
    } catch (_) {
      if (savedBackup != null) {
        if (oldContent == null) {
          await savedBackup!.delete();
        } else {
          final recovery = File('${savedBackup!.path}.tmp');
          await recovery.writeAsString(oldContent, flush: true);
          await recovery.rename(savedBackup!.path);
        }
      }
      rethrow;
    }
    return await repository.getGameById(game.id!) ?? game;
  }
}
