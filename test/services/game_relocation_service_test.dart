import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/folder_move_progress.dart';
import 'package:hgame_manager/core/services/game_move_service.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory temporary;
  late GameRepository repository;
  late GameMoveService service;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('hgm_relocation_');
    addTearDown(() => temporary.delete(recursive: true));
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(database.close);
    await DatabaseHelper.createForTesting(database);
    repository = GameRepository(database: database);
    service = GameMoveService(gameRepository: repository);
  });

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
}
