import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/folder_move_progress.dart';
import 'package:hgame_manager/core/services/game_move_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory temporary;
  late AppSettings settings;
  late GameRepository repository;
  late GameMoveService service;
  var nextGame = 0;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('hgm_relocation_');
    addTearDown(() => temporary.delete(recursive: true));
    settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
    addTearDown(() async {
      try {
        await settings.flush();
      } finally {
        AppSettings.invalidateCache();
      }
    });
    nextGame = 0;
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(database.close);
    await DatabaseHelper.createForTesting(database);
    repository = GameRepository(database: database);
    service = GameMoveService(gameRepository: repository);
  });

  Future<void> configurePaths({
    Map<String, String> sorted = const {},
    String legacySorted = '',
    Map<String, String> cleared = const {},
  }) async {
    await settings.setValues({
      'sorted_paths': sorted.isEmpty ? '' : jsonEncode(sorted),
      'sorted_path': legacySorted,
      'cleared_paths': cleared.isEmpty ? '' : jsonEncode(cleared),
    });
  }

  Future<void> expectRelocationRejected(String targetPath) async {
    final oldPath = path.join(temporary.path, 'missing-${nextGame++}');
    final gameId = await repository.insertGame(Game(path: oldPath));
    final target = await Directory(targetPath).create(recursive: true);
    await GameDataPaths.ensureDataDir(target.path);
    final metadata = GameDataPaths.metadataFile(target.path);
    const originalMetadata = '{"title":"旧备份"}';
    await metadata.writeAsString(originalMetadata);

    await expectLater(
      service.relocateGame(
          gameId: gameId, oldPath: oldPath, newPath: target.path),
      throwsA(isA<FolderMoveException>()
          .having((error) => error.message, '提示', contains('通关备份'))),
    );

    expect(await repository.getStoredGamePath(gameId), oldPath);
    expect(await repository.getStoredGameByPath(target.path), isNull);
    expect(await metadata.readAsString(), originalMetadata);
  }

  Future<void> expectRelocationAllowed(String targetPath) async {
    final oldPath = path.join(temporary.path, 'missing-${nextGame++}');
    final gameId = await repository.insertGame(Game(path: oldPath));
    final target = await Directory(targetPath).create(recursive: true);

    await service.relocateGame(
        gameId: gameId, oldPath: oldPath, newPath: target.path);

    expect((await repository.getStoredGameByPath(target.path))?.id, gameId);
  }

  for (final ownBackup in [true, false]) {
    test('重新定位拒绝关联${ownBackup ? '自身' : '其他游戏'}的通关备份', () async {
      final oldPath = path.join(temporary.path, 'missing');
      final otherPath = path.join(temporary.path, 'other');
      final backupPath =
          path.join(temporary.path, 'Done', 'Backup', 'Snapshot');
      final backupKey = '${backupPath.replaceAll('\\', '/').toLowerCase()}/';
      await GameDataPaths.ensureDataDir(backupPath);
      final metadata = GameDataPaths.metadataFile(backupPath);
      const originalMetadata = '{"title":"备份原名"}';
      await metadata.writeAsString(originalMetadata);
      final gameId = await repository.insertGame(Game(
        path: oldPath,
        title: '待重新定位',
        isCleared: ownBackup,
        clearedBackupPath: ownBackup ? backupKey : null,
      ));
      final ownerId = ownBackup
          ? gameId
          : await repository.insertGame(Game(
              path: otherPath,
              isCleared: true,
              clearedBackupPath: backupKey,
            ));

      await expectLater(
        service.relocateGame(
            gameId: gameId, oldPath: oldPath, newPath: backupPath),
        throwsA(isA<FolderMoveException>()
            .having((error) => error.message, '提示', contains('已关联的通关备份'))),
      );

      expect(await repository.getStoredGamePath(gameId), oldPath);
      final ownerPath = ownBackup ? oldPath : otherPath;
      final owner = await repository.getStoredGameByPath(ownerPath);
      expect(owner?.id, ownerId);
      expect(owner?.clearedBackupPath, backupKey);
      expect(await metadata.readAsString(), originalMetadata);
      expect(await repository.getStoredGameByPath(backupPath), isNull);
    });
  }

  test('目标没有元数据时仍校验旧路径与游戏 ID 一致', () async {
    final oldPath = path.join(temporary.path, 'original');
    final otherPath = path.join(temporary.path, 'other');
    final destination =
        await Directory(path.join(temporary.path, 'new')).create();
    final gameId = await repository.insertGame(Game(path: oldPath));
    final otherId = await repository.insertGame(Game(path: otherPath));

    await expectLater(
      service.relocateGame(
          gameId: gameId, oldPath: otherPath, newPath: destination.path),
      throwsA(isA<FolderMoveException>()
          .having((error) => error.message, '提示', '原游戏记录或路径已变化，请刷新后重试')),
    );

    expect(await repository.getStoredGamePath(gameId), oldPath);
    expect(await repository.getStoredGamePath(otherId), otherPath);
    expect(await destination.list().toList(), isEmpty);
  });

  test('允许关联未被占用的独立本体并保留原通关备份', () async {
    final oldPath = path.join(temporary.path, 'missing');
    final destination = path.join(temporary.path, 'Backup', 'RecoveredGame');
    final backupPath = path.join(temporary.path, 'Done', 'Backup', 'Snapshot');
    await Directory(backupPath).create(recursive: true);
    await GameDataPaths.ensureDataDir(destination);
    final executable =
        await File(path.join(destination, 'demo.exe')).writeAsString('原游戏本体');
    final metadata = GameDataPaths.metadataFile(destination);
    await metadata.writeAsString('{"title":"旧本体名"}');
    final gameId = await repository.insertGame(Game(
      path: oldPath,
      title: '已保存的标题',
      isCleared: true,
      clearedBackupPath: backupPath,
      gameLauncher: path.join(oldPath, 'demo.exe'),
    ));

    await service.relocateGame(
        gameId: gameId, oldPath: oldPath, newPath: destination);

    final game = await repository.getStoredGameByPath(destination);
    expect(game?.id, gameId);
    expect(game?.clearedBackupPath, backupPath);
    expect(game?.isCleared, isTrue);
    expect(game?.gameLauncher, executable.path);
    expect(await executable.readAsString(), '原游戏本体');
    expect(jsonDecode(await metadata.readAsString())['title'], '已保存的标题');
  });

  for (final registered in [true, false]) {
    test('记录路径已指向备份时，重新定位只关联本体并保留原备份（已登记：$registered）', () async {
      final cleared = path.join(temporary.path, 'archive');
      await configurePaths(cleared: {temporary.path: cleared});
      final backup = path.join(cleared, 'Backup', 'snapshot');
      await Directory(backup).create(recursive: true);
      final marker =
          await File(path.join(backup, 'original.txt')).writeAsString('备份');
      final restored =
          await Directory(path.join(temporary.path, 'restored')).create();
      final gameId = await repository.insertGame(Game(
          path: backup,
          isCleared: true,
          clearedBackupPath: registered ? backup : null,
          rating: 4.5));
      await service.relocateGame(
          gameId: gameId, oldPath: backup, newPath: restored.path);
      final game = (await repository.getGameById(gameId))!;
      expect(game.path, restored.path);
      expect(game.clearedBackupPath, backup);
      expect(game.isCleared, isTrue);
      expect(game.rating, 4.5);
      expect(await marker.readAsString(), '备份');
      expect(await restored.list().toList(), isEmpty);
    });
  }

  test('旧记录也拒绝通关目录配置对应的 Backup 根及其子目录', () async {
    final clearedRoot = path.join(temporary.path, 'cleared-root');
    await configurePaths(
      cleared: {
        r'C:\FakeLibrary':
            '${clearedRoot.replaceAll('\\', '/').toUpperCase()}/unused/../',
      },
    );

    await expectRelocationRejected(path.join(clearedRoot, 'Backup'));
    await expectRelocationRejected(
        path.join(clearedRoot, 'Backup', 'old-snapshot'));
  });

  test('旧记录按 sorted_paths 为各整理目录识别 Cleared Backup', () async {
    final sortedRoot = path.join(temporary.path, 'sorted-root');
    await configurePaths(
      sorted: {r'C:\FakeLibrary': sortedRoot},
    );

    await expectRelocationRejected(
        path.join(sortedRoot, 'Cleared', 'Backup', 'old-snapshot'));
  });

  test('没有有效 sorted_paths 映射时回退旧 sorted_path 规则', () async {
    final sortedRoot = path.join(temporary.path, 'legacy-sorted-root');
    await configurePaths(
        sorted: {r'C:\FakeLibrary': ''}, legacySorted: sortedRoot);

    await expectRelocationRejected(
        path.join(sortedRoot, 'Cleared', 'Backup', 'old-snapshot'));
  });

  test('配置根之外的普通 Backup、Backup2 和通关根父目录仍可重新定位', () async {
    final clearedRoot = path.join(temporary.path, 'cleared-root');
    final sortedRoot = path.join(temporary.path, 'sorted-root');
    final legacyRoot = path.join(temporary.path, 'legacy-root');
    await configurePaths(
      sorted: {r'C:\FakeLibrary': sortedRoot},
      legacySorted: legacyRoot,
      cleared: {r'C:\FakeLibrary': clearedRoot},
    );

    await expectRelocationAllowed(
        path.join(temporary.path, 'unrelated', 'Backup', 'game'));
    await expectRelocationAllowed(path.join(clearedRoot, 'Backup2', 'game'));
    await expectRelocationAllowed(clearedRoot);
    await expectRelocationAllowed(path.join(legacyRoot, 'Cleared', 'Backup'));
  });
}
