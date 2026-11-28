import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../models/models.dart';
import '../repositories/game_repository.dart';
import '../utils/app_settings.dart';
import '../utils/cleared_game_path_utils.dart';
import '../utils/game_data_paths.dart';
import '../utils/game_path_utils.dart';
import 'app_logger.dart';
import 'cleared_metadata_backup_service.dart';
import 'folder_move_progress.dart';
import 'folder_rename_service.dart';
import 'game_move_service.dart';
import 'image_service.dart';

enum ClearedUnmarkAction { deleteBackup, clearStatus, noSortedPath, moveBack }

class ClearedUnmarkPlan {
  final Game game;
  final ClearedUnmarkAction action;
  final String clearedPath;
  final String targetPath;

  const ClearedUnmarkPlan._(
      this.game, this.action, this.clearedPath, this.targetPath);
}

class ClearedGameService {
  final GameRepository _repo;
  final ClearedMetadataBackupService _metadataBackups;
  final GameMoveService _moves;
  final ImageService _images;
  final Set<Object> _activeOperations = {};

  ClearedGameService({
    required GameRepository repository,
    required ClearedMetadataBackupService metadataBackups,
    required GameMoveService moves,
    ImageService? images,
  })  : _repo = repository,
        _metadataBackups = metadataBackups,
        _moves = moves,
        _images = images ?? ImageService();

  Future<String> getMarkDestination(Game game) =>
      AppSettings.getClearedPathForGame(game.path);

  Future<T> _runOnce<T>(Game game, Future<T> Function() operation) async {
    final key = game.id ?? GamePathUtils.comparisonKey(game.path);
    if (!_activeOperations.add(key)) {
      throw StateError('此游戏正在处理通关操作，请稍后重试');
    }
    try {
      return await operation();
    } finally {
      _activeOperations.remove(key);
    }
  }

  Future<List<String>> mark(Game game, {required String clearedPath}) =>
      _runOnce(game, () => _mark(game, clearedPath));

  Future<List<String>> _mark(Game game, String clearedPath) async {
    final repo = _repo;
    final metadataBackupService = _metadataBackups;
    final gameName = game.title ?? path.basename(game.path);
    if (await getMarkDestination(game) != clearedPath) {
      throw StateError('通关目录已变化，请刷新后重试');
    }
    final stored = await repo.getStoredGameByPath(game.path);
    if (game.isCleared || stored?.isCleared == true || stored?.id != game.id) {
      throw StateError('游戏记录已变化，请刷新后重试');
    }
    if (clearedPath.isEmpty) {
      final gameId = game.id ??
          await repo.insertGame(
              game.copyWith(isCleared: false, clearedBackupPath: null));
      await preserveClearedImages(game.copyWith(id: gameId, isCleared: true));
      final refreshed = await repo.getGameById(gameId);
      if (refreshed == null) {
        throw StateError('游戏记录已变化，请刷新后重试');
      }
      await metadataBackupService.refresh(
          refreshed.copyWith(isCleared: true, clearedBackupPath: null));
      await repo.updateClearedStatus(gameId, true);
      return const [];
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
    String? lockWarning;
    String? cleanupWarning;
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

      final metadataFile = await GameDataPaths.existingMetadataFile(game.path);
      if (await metadataFile.exists()) {
        await metadataFile.copy(GameDataPaths.metadataFile(staging.path).path);
      }

      final sourceUrlFile =
          await GameDataPaths.existingSourceUrlFile(game.path);
      if (await sourceUrlFile.exists()) {
        await sourceUrlFile
            .copy(GameDataPaths.sourceUrlFile(staging.path).path);
      }

      final imagesDir = await GameDataPaths.existingImagesDir(game.path);
      final backupImagesDir = await GameDataPaths.ensureImagesDir(staging.path);
      if (await imagesDir.exists()) {
        await _copyDirectoryContents(imagesDir, backupImagesDir);
      }

      final gameImages = await repo.getGameImages(gameId);
      final imageService = _images;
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
      moveResult = await _moves.moveGameFolderCrossDrive(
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
            .error('ClearedGame', '通关元数据备份更新失败', error, stackTrace);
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
              'ClearedGame', '通关备份清理失败：${cleanupBackup.path}，$cleanupError');
          cleanupWarning = '通关操作失败，本次备份目录未能清理：${cleanupBackup.path}';
        }
      }
      try {
        await lockHandle.close();
      } catch (cleanupError) {
        AppLogger.instance
            .warning('ClearedGame', '通关操作锁释放失败：${lockFile.path}，$cleanupError');
        lockWarning = '已标记"$gameName"为已通关，但通关目录锁释放失败';
      }
    }

    return [moveResult.warning, metadataWarning, cleanupWarning, lockWarning]
        .whereType<String>()
        .toList();
  }

  Future<ClearedUnmarkPlan> inspectUnmark(Game game) async {
    final gameDirExists = await Directory(game.path).exists();
    final backupOnly = await isBackupOnly(game);
    final configuredClearedPath =
        await AppSettings.getClearedPathForGame(game.path);
    final legacyClearedPath = legacyClearedRoot(game.path);
    final clearedPath = configuredClearedPath.isNotEmpty
        ? configuredClearedPath
        : legacyClearedPath;
    final isMoved = gameDirExists &&
        clearedPath.isNotEmpty &&
        _isPathInside(game.path, clearedPath) &&
        !isClearedBackupPath(game.path, clearedPath);

    var sortedPath = '';
    var targetCategory = 'Unclassified';
    var targetPath = '';
    if (isMoved) {
      sortedPath = await AppSettings.getSortedPathForGame(game.path);
      if (sortedPath.isEmpty &&
          configuredClearedPath.isEmpty &&
          legacyClearedPath.isNotEmpty) {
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

    final action = backupOnly
        ? ClearedUnmarkAction.deleteBackup
        : isMoved
            ? sortedPath.isEmpty
                ? ClearedUnmarkAction.noSortedPath
                : ClearedUnmarkAction.moveBack
            : ClearedUnmarkAction.clearStatus;
    return ClearedUnmarkPlan._(game, action, clearedPath, targetPath);
  }

  Future<List<String>> unmark(ClearedUnmarkPlan plan) =>
      _runOnce(plan.game, () => _unmark(plan));

  Future<List<String>> _unmark(ClearedUnmarkPlan plan) async {
    final game = plan.game;
    final gameId = game.id;
    if (gameId == null) throw StateError('取消通关需要已入库的游戏');
    final repo = _repo;
    final metadataBackupService = _metadataBackups;
    final current = await inspectUnmark(game);
    if (current.action != plan.action ||
        current.clearedPath != plan.clearedPath ||
        current.targetPath != plan.targetPath) {
      throw StateError('通关目录已变化，请刷新后重试');
    }
    final isBackupOnly = plan.action == ClearedUnmarkAction.deleteBackup;
    final moveBack = plan.action == ClearedUnmarkAction.moveBack;
    final targetPath = plan.targetPath;
    final storedPath = await repo.getStoredGamePath(gameId);
    final stored =
        storedPath == null ? null : await repo.getStoredGameByPath(storedPath);
    if (stored == null ||
        stored.id != gameId ||
        !stored.isCleared ||
        (!path.equals(stored.path, game.path) &&
            await Directory(stored.path).exists())) {
      throw StateError('通关记录已变化，请刷新后重试');
    }
    final linkedBackupPath = isBackupOnly || moveBack
        ? await repo.findBackupPathForGame(stored, forMutation: true)
        : null;
    if (isBackupOnly) {
      return _removeBackupOnlyGame(
          stored, game.path, linkedBackupPath, current.clearedPath);
    }

    if (!moveBack) {
      await repo.updateClearedStatus(gameId, false);
      final warning = await _cleanupAfterUnmark(
          () => metadataBackupService.delete(game), '全局元数据备份');
      return [if (warning != null) warning];
    }

    final newPath = path.join(targetPath, path.basename(game.path));
    if (await _clearedPathExists(newPath)) {
      throw FolderMoveException('目标目录已存在: ${path.basename(game.path)}，请先处理冲突');
    }
    if (linkedBackupPath != null) {
      await _validateClearedMovePaths(
          Directory(game.path), newPath, Directory(linkedBackupPath));
    }
    await Directory(targetPath).create(recursive: true);

    final moved = await _moves.moveGameFolderCrossDrive(
      gameId: gameId,
      oldPath: game.path,
      newPath: newPath,
    );

    try {
      final oldImages = await repo.getGameImages(gameId);
      if (oldImages.isNotEmpty) {
        final imageService = _images;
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
        await repo.setGameImages(gameId, updatedImages);
      }
      await repo.updateClearedStatus(gameId, false);
    } catch (error, stackTrace) {
      AppLogger.instance.error('ClearedGame', '移回后更新通关记录失败', error, stackTrace);
      throw FolderMoveException(
        '目录已移回，但通关记录更新失败；对应备份已保留，请刷新后核对',
        filesMoved: true,
        recoveryDirectoryPath: newPath,
      );
    }

    final backupWarning = linkedBackupPath == null
        ? null
        : await _cleanupAfterUnmark(() async {
            final backupDir = Directory(linkedBackupPath);
            if (await backupDir.exists())
              await backupDir.delete(recursive: true);
          }, '目录备份');
    final metadataWarning = await _cleanupAfterUnmark(
        () => metadataBackupService.delete(game), '全局元数据备份');
    return [moved.warning, backupWarning, metadataWarning]
        .whereType<String>()
        .toList();
  }

  Future<List<String>> _removeBackupOnlyGame(Game game, String displayedPath,
      String? verifiedBackupPath, String clearedPath) async {
    final backup = Directory(displayedPath);
    Directory? staging;
    Directory? stagedBackup;
    Future<void> restoreBackup() async {
      final pending = stagedBackup;
      if (pending == null) return;
      try {
        if (await _clearedPathExists(backup.path)) {
          throw StateError('备份原路径已被占用');
        }
        await pending.rename(backup.path);
        stagedBackup = null;
      } catch (restoreError, restoreStackTrace) {
        AppLogger.instance
            .error('ClearedGame', '通关备份还原失败', restoreError, restoreStackTrace);
        throw FolderMoveException(
          '未能删除通关记录，备份未能还原，请手动核对：${pending.path}',
          recoveryDirectoryPath: pending.path,
        );
      }
    }

    try {
      final type = await FileSystemEntity.type(backup.path, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        if (type != FileSystemEntityType.directory ||
            verifiedBackupPath == null ||
            !path.equals(backup.path, verifiedBackupPath)) {
          throw const UnverifiedBackupException();
        }
        final clearedDirectory = Directory(clearedPath);
        final stagingParent =
            clearedPath.isNotEmpty && await clearedDirectory.exists()
                ? Directory(
                    path.dirname(await clearedDirectory.resolveSymbolicLinks()))
                : backup.parent.parent;
        staging = await stagingParent.createTemp('.hgm-unmark-');
        stagedBackup = await backup.rename(
          path.join(staging.path, path.basename(backup.path)),
        );
      }
    } catch (error, stackTrace) {
      await restoreBackup();
      try {
        await staging?.delete();
      } catch (cleanupError, cleanupStackTrace) {
        AppLogger.instance.error(
            'ClearedGame', '通关暂存目录清理失败', cleanupError, cleanupStackTrace);
      }
      Error.throwWithStackTrace(error, stackTrace);
    }

    String? databaseWarning;
    try {
      await _repo.deleteGame(game.id!);
    } catch (error, stackTrace) {
      Game? remaining;
      try {
        remaining = await _repo.getGameById(game.id!);
      } catch (lookupError, lookupStackTrace) {
        AppLogger.instance.error('ClearedGame', '数据库删除结果与通关备份暂存状态无法核实',
            lookupError, lookupStackTrace);
        final recoveryPath = stagedBackup?.path;
        throw FolderMoveException(
          '无法确认通关记录删除结果，请核对数据库和暂存备份${recoveryPath == null ? '' : '：$recoveryPath'}',
          recoveryDirectoryPath: recoveryPath,
        );
      }
      if (remaining != null) {
        await restoreBackup();
        try {
          await staging?.delete();
        } catch (cleanupError, cleanupStackTrace) {
          AppLogger.instance.error(
              'ClearedGame', '通关暂存目录清理失败', cleanupError, cleanupStackTrace);
        }
        Error.throwWithStackTrace(error, stackTrace);
      }
      AppLogger.instance
          .error('ClearedGame', '数据库删除返回错误，但通关记录已删除', error, stackTrace);
      databaseWarning = '通关记录已删除，但数据库返回错误，请复核记录状态';
    }

    final stagedDir = staging;
    final backupWarning = stagedDir == null
        ? null
        : await _cleanupAfterUnmark(
            () => stagedDir.delete(recursive: true),
            '目录备份（${stagedDir.path}）',
          );
    final metadataWarning = await _cleanupAfterUnmark(
      () => _metadataBackups.delete(game),
      '全局元数据备份',
    );
    final imageWarning = game.images.isEmpty
        ? null
        : await _cleanupAfterUnmark(() async {
            final storageDir = await _images.getImageStorageDir();
            for (final image in game.images) {
              if (_isPathInside(image.imagePath, storageDir) &&
                  await File(image.imagePath).exists() &&
                  !await _images.deleteImageFile(image.imagePath)) {
                throw FileSystemException('未能删除图片', image.imagePath);
              }
            }
          }, '全局图片');
    return [databaseWarning, backupWarning, metadataWarning, imageWarning]
        .whereType<String>()
        .toList();
  }

  Future<String?> _cleanupAfterUnmark(
      Future<void> Function() cleanup, String subject) async {
    try {
      await cleanup();
      return null;
    } catch (error, stackTrace) {
      AppLogger.instance
          .error('ClearedGame', '$subject清理失败', error, stackTrace);
      return '已取消通关标记，但$subject清理失败，请手动核对';
    }
  }

  Future<bool> isBackupOnly(Game game) async {
    if (!game.isCleared) return false;
    if (game.clearedBackupPath != null &&
        path.equals(game.clearedBackupPath!, game.path)) {
      final stored =
          game.id == null ? null : await _repo.getStoredGamePath(game.id!);
      return stored == null ||
          path.equals(stored, game.path) ||
          !await Directory(stored).exists();
    }

    final configuredClearedPath =
        await AppSettings.getClearedPathForGame(game.path);
    final clearedPath = configuredClearedPath.isNotEmpty
        ? configuredClearedPath
        : legacyClearedRoot(game.path);
    if (!isClearedBackupPath(game.path, clearedPath)) {
      return !await Directory(game.path).exists();
    }

    // game.path 可能已被切换成实际存在的 Backup 目录，需要检查同级的本体目录。
    final backupDir = Directory(game.path).parent;
    final clearedDir = backupDir.parent;
    if (!await Directory(game.path).exists() || !await clearedDir.exists()) {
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

  static bool isClearedBackupPath(String gamePath, String clearedPath) =>
      clearedPath.isNotEmpty &&
      ClearedGamePathUtils.isSameOrChildPath(
          gamePath, path.join(clearedPath, 'Backup'));

  static String legacyClearedRoot(String gamePath) {
    final normalized = gamePath.replaceAll('\\', '/');
    final match = RegExp(r'(^|/)Cleared(/|$)', caseSensitive: false)
        .firstMatch(normalized);
    if (match == null) return '';
    return normalized
        .substring(0, match.end - 1)
        .replaceAll('/', path.separator);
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
    return path.join(
        await _resolveClearedPath(parent), path.basename(absolute));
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

  Future<void> preserveClearedImages(Game game) async {
    if (game.id == null) return;
    final repo = _repo;
    final images = await repo.getGameImages(game.id!);
    if (images.isEmpty) return;

    final imageService = _images;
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
}
