import 'dart:io';
import 'dart:convert';
import '../models/models.dart';
import '../repositories/game_repository.dart';
import '../utils/app_settings.dart';
import '../utils/game_data_paths.dart';
import '../utils/game_path_utils.dart';
import '../utils/path_reference_rewriter.dart';
import 'app_logger.dart';
import 'folder_move_progress.dart';
import 'folder_transfer_service.dart';

class GameMoveService {
  static const String _logTag = 'GameMove';
  static const List<Duration> _dbRetryDelays = [
    Duration(milliseconds: 200),
    Duration(milliseconds: 400),
  ];

  final GameRepository _gameRepository;
  final FolderTransferService _transfer;

  GameMoveService({
    GameRepository? gameRepository,
    FolderTransferService? transfer,
  })  : _gameRepository = gameRepository ?? GameRepository(),
        _transfer = transfer ?? FolderTransferService();

  Future<FolderMoveResult> moveGameFolderCrossDrive({
    required int? gameId,
    required String oldPath,
    required String newPath,
    bool? isCleared,
    String? clearedBackupPath,
    void Function(FolderMoveProgress progress)? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final oldDir = Directory(oldPath);
    final newDir = Directory(newPath);

    if (!await oldDir.exists()) {
      throw FolderMoveException('源文件夹不存在: $oldPath');
    }

    final occupied = await _gameRepository.getStoredGameByPath(newPath);
    if (occupied != null && occupied.id != gameId) {
      throw FolderMoveException('目标路径已被其他游戏占用: $newPath');
    }

    AppLogger.instance.info(_logTag, '开始移动游戏目录: $oldPath -> $newPath');

    final FolderMoveResult result;
    try {
      result = await _transfer.moveDirectory(
        source: oldDir,
        target: newDir,
        onProgress: onProgress,
        shouldCancel: shouldCancel,
        commit: () => _updateGameRecords(
          gameId: gameId,
          oldPath: oldPath,
          newPath: newPath,
          isCleared: isCleared,
          clearedBackupPath: clearedBackupPath,
        ),
      );
    } on FolderMoveCancelledException {
      AppLogger.instance.warning(_logTag, '移动已取消: $oldPath -> $newPath');
      rethrow;
    } catch (e, stackTrace) {
      AppLogger.instance.error(
        _logTag,
        '移动游戏目录失败: $oldPath -> $newPath',
        e,
        stackTrace,
      );
      rethrow;
    }

    if (result.warning != null) {
      AppLogger.instance.warning(_logTag, result.warning!);
    }

    AppLogger.instance.info(
      _logTag,
      '移动完成: $oldPath -> $newPath, 文件数=${result.fileCount}, '
      '字节数=${result.totalBytes}, 耗时=${result.elapsed.inMilliseconds}ms',
    );

    return result;
  }

  Future<void> _updateGameRecords({
    required int? gameId,
    required String oldPath,
    required String newPath,
    bool? isCleared,
    String? clearedBackupPath,
    bool preserveNaming = false,
  }) async {
    var attempt = 0;
    while (true) {
      try {
        await _applyGameRecords(
          gameId: gameId,
          oldPath: oldPath,
          newPath: newPath,
          isCleared: isCleared,
          clearedBackupPath: clearedBackupPath,
          preserveNaming: preserveNaming,
        );
        return;
      } catch (e, stackTrace) {
        AppLogger.instance.error(
          _logTag,
          '数据库记录更新失败（第 ${attempt + 1} 次）: $oldPath -> $newPath',
          e,
          stackTrace,
        );
        if (attempt >= _dbRetryDelays.length || !_isTransientDbError(e)) {
          throw FolderMoveException('数据库记录更新失败：${_describeDbError(e)}');
        }
        await Future<void>.delayed(_dbRetryDelays[attempt]);
        attempt++;
      }
    }
  }

  static Future<bool> isStoredBackupPath(Game game, String storedPath) async =>
      game.isCleared &&
      ((game.clearedBackupPath != null &&
              GamePathUtils.comparisonKey(storedPath) ==
                  GamePathUtils.comparisonKey(game.clearedBackupPath!)) ||
          await AppSettings.isConfiguredClearedBackupPath(storedPath));

  /// 关联已在外部改名或移动的目录，沿用原记录及路径引用更新事务。
  Future<void> relocateGame({
    required int gameId,
    required String oldPath,
    required String newPath,
  }) async {
    final game = await _gameRepository.getStoredGameByPath(oldPath);
    if (game == null || game.id != gameId) {
      throw const FolderMoveException('原游戏记录或路径已变化，请刷新后重试');
    }
    if (!await Directory(newPath).exists()) {
      throw const FolderMoveException('所选文件夹不存在');
    }
    final backupPath = game.clearedBackupPath;
    if ((backupPath != null &&
            backupPath.isNotEmpty &&
            GamePathUtils.comparisonKey(backupPath) ==
                GamePathUtils.comparisonKey(newPath)) ||
        await _gameRepository.isClearedBackupPathOwnedByOtherGame(
          gameId: gameId,
          backupPath: newPath,
        )) {
      throw const FolderMoveException('所选目录是已关联的通关备份，请选择游戏本体目录');
    }
    if (await AppSettings.isConfiguredClearedBackupPath(newPath)) {
      throw const FolderMoveException('所选目录位于通关备份区域，请选择游戏本体目录');
    }
    final occupied = await _gameRepository.getStoredGameByPath(newPath);
    if (occupied != null && occupied.id != gameId) {
      throw const FolderMoveException('所选目录已属于其他游戏，请核对游戏记录');
    }
    final fromBackup = await isStoredBackupPath(game, oldPath);
    await _updateGameRecords(
        gameId: gameId,
        oldPath: oldPath,
        newPath: newPath,
        isCleared: fromBackup ? true : null,
        clearedBackupPath:
            fromBackup ? game.clearedBackupPath ?? oldPath : null,
        preserveNaming: true);
  }

  Future<void> renameRelatedBackup(
      Game owner, String oldPath, String newPath) async {
    final backup = await _gameRepository.getStoredGameByPath(oldPath);
    Future<void> commit() => _applyGameRecords(
        gameId: backup?.id,
        oldPath: oldPath,
        newPath: newPath,
        backupOwner: owner);
    if (oldPath == newPath) {
      await commit();
    } else {
      await _transfer.moveDirectory(
          source: Directory(oldPath),
          target: Directory(newPath),
          commit: commit);
    }
  }

  Future<void> _applyGameRecords({
    required int? gameId,
    required String oldPath,
    required String newPath,
    bool? isCleared,
    String? clearedBackupPath,
    bool preserveNaming = false,
    Game? backupOwner,
  }) async {
    final metadata = await GameDataPaths.existingMetadataFile(newPath);
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final staged = File('${metadata.path}.move-$suffix.tmp');
    final original = File('${metadata.path}.move-original-$suffix.tmp');
    var metadataChanged = false;
    var committed = false;
    try {
      if (await metadata.exists()) {
        final content = await metadata.readAsString();
        var updated = PathReferenceRewriter.relocateReferences(
            content, oldPath, newPath)!;
        if (preserveNaming || backupOwner != null) {
          final game =
              backupOwner ?? await _gameRepository.getStoredGameByPath(oldPath);
          if (game == null || (preserveNaming && game.id != gameId))
            throw StateError('原游戏记录已变化，请刷新后重试');
          final data = jsonDecode(updated) as Map<String, dynamic>;
          data.addAll({
            'title': game.title,
            'custom_title': game.customTitle,
            'scraped_title': game.scrapedTitle
          });
          updated = jsonEncode(data);
        }
        if (updated != content) {
          await staged.writeAsString(updated, flush: true);
          metadataChanged = true;
        }
      }
      Future<void> replaceMetadata() async {
        if (!metadataChanged) return;
        await metadata.rename(original.path);
        await staged.rename(metadata.path);
      }

      if (backupOwner != null) {
        await _gameRepository.renameBackupRecords(
            owner: backupOwner,
            backupId: gameId,
            oldPath: oldPath,
            newPath: newPath,
            beforeCommit: replaceMetadata);
      } else if (gameId == null) {
        await replaceMetadata();
      } else {
        await _gameRepository.moveGameRecords(
          gameId: gameId,
          oldPath: oldPath,
          newPath: newPath,
          isCleared: isCleared,
          clearedBackupPath: clearedBackupPath,
          beforeCommit: replaceMetadata,
        );
      }
      committed = true;
    } catch (error, stackTrace) {
      if (await original.exists()) {
        try {
          if (await metadata.exists()) await metadata.delete();
          await original.rename(metadata.path);
        } catch (restoreError) {
          throw FolderMoveException(
            '移动记录提交失败，元数据恢复失败：$restoreError；'
            '原文件保存在 ${original.path}',
          );
        }
      }
      Error.throwWithStackTrace(error, stackTrace);
    } finally {
      // 清理失败不能撤销已提交的搬运，否则数据库和目录会重新分离。
      for (final file in [staged, if (committed) original]) {
        try {
          if (await file.exists()) await file.delete();
        } catch (error) {
          AppLogger.instance.warning(_logTag, '移动临时文件清理失败：${file.path}，$error');
        }
      }
    }
  }

  bool _isTransientDbError(Object error) {
    final text = error.toString().toLowerCase();
    return text.contains('database is locked') ||
        text.contains('database is busy') ||
        text.contains('sqlite_busy');
  }

  String _describeDbError(Object error) {
    final text = error.toString();
    final match = RegExp(r'DatabaseException\(([^)]*)\)').firstMatch(text);
    return match?.group(1) ?? text;
  }
}
