import 'dart:io';

import 'package:path/path.dart' as path;

import '../models/models.dart';
import '../repositories/game_repository.dart';
import '../utils/game_path_utils.dart';
import 'cleared_metadata_backup_service.dart';

enum GameDeleteStage {
  none,
  targetChanged,
  missingFolder,
  nestedBackup,
  unverifiedBackup,
  folder,
  record,
  blacklist
}

class GameDeleteResult {
  final Game game;
  final GameDeleteStage failedStage;
  final bool folderDeleted;
  final bool folderMayBePartiallyDeleted;
  final bool recordDeleted;
  final bool recordMayBeDeleted;
  final String? retainedBackupPath;
  final Object? error;

  const GameDeleteResult({
    required this.game,
    this.failedStage = GameDeleteStage.none,
    this.folderDeleted = false,
    this.folderMayBePartiallyDeleted = false,
    this.recordDeleted = false,
    this.recordMayBeDeleted = false,
    this.retainedBackupPath,
    this.error,
  });

  bool get succeeded => failedStage == GameDeleteStage.none;
  bool get needsRecovery =>
      folderDeleted && !recordDeleted && failedStage != GameDeleteStage.none;
}

class GameBatchDeleteService {
  final GameRepository repository;
  final ClearedMetadataBackupService metadataBackups;
  final Future<bool> Function(String path) addToBlacklist;

  const GameBatchDeleteService({
    required this.repository,
    required this.metadataBackups,
    required this.addToBlacklist,
  });

  Future<GameDeleteResult> deleteRecord(Game target) async {
    if (target.id == null) return _invalidTarget(target);
    final current = await _matchingRecord(target);
    if (current == null) return _targetChanged(target);
    try {
      if (await _matchingRecord(target) == null) return _targetChanged(target);
      await repository.deleteGame(target.id!);
    } catch (error) {
      return GameDeleteResult(
          game: current, failedStage: GameDeleteStage.record, error: error);
    }
    Game? after;
    try {
      after = await repository.getGameById(target.id!);
    } catch (error) {
      return GameDeleteResult(
          game: current,
          failedStage: GameDeleteStage.record,
          recordMayBeDeleted: true,
          error: error);
    }
    if (after != null) {
      return GameDeleteResult(
          game: current, failedStage: GameDeleteStage.record);
    }
    try {
      if (await addToBlacklist(current.path)) {
        return GameDeleteResult(game: current, recordDeleted: true);
      }
      return GameDeleteResult(
          game: current,
          failedStage: GameDeleteStage.blacklist,
          recordDeleted: true);
    } catch (error) {
      return GameDeleteResult(
          game: current,
          failedStage: GameDeleteStage.blacklist,
          recordDeleted: true,
          error: error);
    }
  }

  Future<List<GameDeleteResult>> deleteRecords(List<Game> targets) async {
    final results = <GameDeleteResult>[];
    for (final target in List<Game>.of(targets)) {
      try {
        results.add(await deleteRecord(target));
      } catch (error) {
        results.add(GameDeleteResult(
            game: target, failedStage: GameDeleteStage.record, error: error));
      }
    }
    return results;
  }

  Future<GameDeleteResult> deleteFolder(
    Game target, {
    required Future<void> Function(Game game) preserveClearedImages,
  }) async {
    if (target.id == null) return _invalidTarget(target);
    var current = await _matchingRecord(target);
    if (current == null) return _targetChanged(target);
    final directory = Directory(target.path);
    if (!await directory.exists()) {
      return GameDeleteResult(
          game: current, failedStage: GameDeleteStage.missingFolder);
    }
    if (!current.isCleared) {
      try {
        await directory.delete(recursive: true);
      } on PathNotFoundException {
        if (await directory.exists()) return _partialFolderFailure(current);
        return GameDeleteResult(
            game: current, failedStage: GameDeleteStage.missingFolder);
      } catch (error) {
        return _partialFolderFailure(current, error);
      }
      try {
        if (await _matchingRecord(target) == null) {
          return GameDeleteResult(
              game: current,
              failedStage: GameDeleteStage.record,
              folderDeleted: true);
        }
        await repository.deleteGame(target.id!);
        if (await repository.getGameById(target.id!) != null) {
          return GameDeleteResult(
              game: current,
              failedStage: GameDeleteStage.record,
              folderDeleted: true);
        }
        return GameDeleteResult(
            game: current, folderDeleted: true, recordDeleted: true);
      } catch (error) {
        return GameDeleteResult(
            game: current,
            failedStage: GameDeleteStage.record,
            folderDeleted: true,
            error: error);
      }
    }

    String? backupPath;
    try {
      final candidate =
          await repository.findBackupPathForGame(current, forMutation: true);
      if (candidate != null && path.windows.isWithin(target.path, candidate)) {
        return GameDeleteResult(
            game: current, failedStage: GameDeleteStage.nestedBackup);
      }
      await preserveClearedImages(current);
      final refreshed = await _matchingRecord(target);
      if (refreshed == null) return _targetChanged(target);
      current = refreshed;
      await metadataBackups.refresh(current);
      if (candidate != null &&
          !_samePath(candidate, target.path) &&
          await Directory(candidate).exists()) {
        backupPath = candidate;
      }
      final beforeDelete = await _matchingRecord(target);
      if (beforeDelete == null) return _targetChanged(target);
      current = beforeDelete.copyWith(path: target.path);
      try {
        await directory.delete(recursive: true);
      } on PathNotFoundException {
        if (await directory.exists()) {
          return _partialFolderFailure(current, null, backupPath);
        }
        return GameDeleteResult(
            game: current, failedStage: GameDeleteStage.missingFolder);
      } on FileSystemException catch (error) {
        return _partialFolderFailure(current, error, backupPath);
      }
    } on UnverifiedBackupException catch (error) {
      return GameDeleteResult(
          game: target,
          failedStage: GameDeleteStage.unverifiedBackup,
          error: error);
    } catch (error) {
      return GameDeleteResult(
          game: target,
          failedStage: GameDeleteStage.folder,
          retainedBackupPath: backupPath,
          error: error);
    }
    try {
      if (backupPath != null) {
        await repository.updateGamePath(target.id!, backupPath);
      }
      await repository.updateClearedStatus(target.id!, true,
          clearedBackupPath: backupPath);
      final refreshed = await repository.getGameById(target.id!);
      if (refreshed == null ||
          !refreshed.isCleared ||
          (backupPath != null && !_samePath(refreshed.path, backupPath))) {
        return GameDeleteResult(
            game: current,
            failedStage: GameDeleteStage.record,
            folderDeleted: true,
            retainedBackupPath: backupPath);
      }
      await metadataBackups.refresh(refreshed);
      return GameDeleteResult(
          game: refreshed, folderDeleted: true, retainedBackupPath: backupPath);
    } catch (error) {
      return GameDeleteResult(
          game: current,
          failedStage: GameDeleteStage.record,
          folderDeleted: true,
          retainedBackupPath: backupPath,
          error: error);
    }
  }

  Future<List<GameDeleteResult>> deleteFolders(
    List<Game> targets, {
    required Future<void> Function(Game game) preserveClearedImages,
  }) async {
    final results = <GameDeleteResult>[];
    for (final target in List<Game>.of(targets)) {
      try {
        results.add(await deleteFolder(target,
            preserveClearedImages: preserveClearedImages));
      } catch (error) {
        results.add(GameDeleteResult(
            game: target, failedStage: GameDeleteStage.record, error: error));
      }
    }
    return results;
  }

  Future<Game?> _matchingRecord(Game target) async {
    final current = await repository.getGameById(target.id!);
    if (current == null || current.isCleared != target.isCleared) return null;
    final stored = await repository.getStoredGamePath(target.id!);
    if (stored == null || !_samePath(stored, target.path)) return null;
    return current.copyWith(path: stored);
  }

  static GameDeleteResult _invalidTarget(Game game) => GameDeleteResult(
      game: game,
      failedStage: GameDeleteStage.record,
      error: StateError('游戏记录缺少 ID'));

  static GameDeleteResult _targetChanged(Game game) =>
      GameDeleteResult(game: game, failedStage: GameDeleteStage.targetChanged);

  static GameDeleteResult _partialFolderFailure(Game game,
          [Object? error, String? backupPath]) =>
      GameDeleteResult(
          game: game,
          failedStage: GameDeleteStage.folder,
          folderMayBePartiallyDeleted: true,
          retainedBackupPath: backupPath,
          error: error);

  static bool _samePath(String left, String right) =>
      GamePathUtils.comparisonKey(left) == GamePathUtils.comparisonKey(right);
}
