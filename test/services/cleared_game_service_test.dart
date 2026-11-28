import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/cleared_game_service.dart';
import 'package:hgame_manager/core/services/cleared_metadata_backup_service.dart';
import 'package:hgame_manager/core/services/folder_move_progress.dart';
import 'package:hgame_manager/core/services/folder_transfer_service.dart';
import 'package:hgame_manager/core/services/game_move_service.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory temporary;
  late Database database;
  late GameRepository repository;
  late AppSettings settings;
  late ClearedMetadataBackupService metadataBackups;
  late ClearedGameService service;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('hgm_cleared_service_');
    AppPaths.overrideRootDirForTesting(temporary.path);
    database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    repository = GameRepository(database: database);
    settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
    await settings.setString(
        AppSettings.renameRulesKey,
        jsonEncode([
          {
            'id': 'title',
            'name': 'Game Title',
            'enabled': true,
            'order': 0,
          }
        ]));
    metadataBackups = ClearedMetadataBackupService(
        backupDirectory: path.join(temporary.path, 'metadata-backups'));
    service = ClearedGameService(
      repository: repository,
      metadataBackups: metadataBackups,
      moves: GameMoveService(
        gameRepository: repository,
        transfer: FolderTransferService(
          forceCopy: true,
          retryDelays: const [],
        ),
      ),
    );
  });

  tearDown(() async {
    await settings.flush();
    AppSettings.invalidateCache();
    AppPaths.overrideRootDirForTesting(null);
    await database.close();
    final resolved = path.normalize(temporary.absolute.path);
    if (!path.isWithin(
            path.normalize(Directory.systemTemp.absolute.path), resolved) ||
        !path.basename(resolved).startsWith('hgm_cleared_service_')) {
      throw StateError('测试目录越界');
    }
    await temporary.delete(recursive: true);
  });

  test('不移动标记保留数据库身份与图片引用并保存元数据备份', () async {
    final game = await _createGame(
      repository,
      path.join(temporary.path, 'library', 'StillHere'),
      rating: 4.5,
    );
    await settings.setString('cleared_paths', jsonEncode({}));

    final warnings = await service.mark(game, clearedPath: '');

    final saved = (await repository.getGameById(game.id!))!;
    expect(warnings, isEmpty);
    expect(saved.path, game.path);
    expect(saved.isCleared, isTrue);
    expect(saved.isFavorite, isTrue);
    expect(saved.rating, 4.5);
    expect(saved.playCount, 3);
    expect(saved.playDuration, 120);
    expect(await File(saved.images.single.imagePath).exists(), isTrue);
    expect(saved.images.single.imagePath, isNot(game.images.single.imagePath));
    expect(await metadataBackups.find(saved), isNotNull);

    final plan = await service.inspectUnmark(saved);
    expect(plan.action, ClearedUnmarkAction.clearStatus);
    expect(await service.unmark(plan), isEmpty);
    final unmarked = (await repository.getGameById(game.id!))!;
    expect(unmarked.path, game.path);
    expect(unmarked.isCleared, isFalse);
    expect(await metadataBackups.find(unmarked), isNull);
  });

  test('目录通关备份与移回整理目录保留统计并回收备份', () async {
    final library = path.join(temporary.path, 'library');
    final sorted = path.join(temporary.path, 'sorted');
    final cleared = path.join(temporary.path, 'cleared');
    final game = await _createGame(
      repository,
      path.join(library, 'MovedGame'),
      title: 'MovedGame',
      rating: 4.5,
      series: 'SeriesA',
    );
    await settings.setString('sorted_paths', jsonEncode({library: sorted}));
    await settings.setString('cleared_paths', jsonEncode({library: cleared}));

    final warnings = await service.mark(game, clearedPath: cleared);
    final movedPath = path.join(cleared, 'MovedGame');
    final backupPath = path.join(cleared, 'Backup', 'MovedGame');
    final moved = (await repository.getGameById(game.id!))!;
    expect(warnings, isEmpty);
    expect(await Directory(game.path).exists(), isFalse);
    expect(await Directory(movedPath).exists(), isTrue);
    expect(await File(GameDataPaths.metadataFile(backupPath).path).exists(),
        isTrue);
    expect(moved.path, movedPath);
    expect(moved.isCleared, isTrue);
    expect(moved.clearedBackupPath, backupPath);

    final plan = await service.inspectUnmark(moved);
    expect(plan.action, ClearedUnmarkAction.moveBack);
    expect(plan.targetPath, path.join(sorted, 'SeriesA'));
    final unmarkWarnings = await service.unmark(plan);

    final restoredPath = path.join(sorted, 'SeriesA', 'MovedGame');
    final restored = (await repository.getGameById(game.id!))!;
    expect(unmarkWarnings, isEmpty);
    expect(await Directory(restoredPath).exists(), isTrue);
    expect(await Directory(backupPath).exists(), isFalse);
    expect(restored.path, restoredPath);
    expect(restored.isCleared, isFalse);
    expect(restored.clearedBackupPath, isNull);
    expect(restored.isFavorite, isTrue);
    expect(restored.rating, 4.5);
    expect(restored.playCount, 3);
    expect(restored.playDuration, 120);
    expect(await metadataBackups.find(restored), isNull);
  });

  test('缺少整理目录时只清除通关标记并保留目录与备份', () async {
    final library = path.join(temporary.path, 'library');
    final cleared = path.join(temporary.path, 'cleared');
    final game = await _createGame(
      repository,
      path.join(library, 'NoSortedPath'),
      title: 'NoSortedPath',
    );
    await settings.setString('cleared_paths', jsonEncode({library: cleared}));
    await service.mark(game, clearedPath: cleared);
    final movedPath = path.join(cleared, 'NoSortedPath');
    final backupPath = path.join(cleared, 'Backup', 'NoSortedPath');
    final moved = (await repository.getGameById(game.id!))!;

    final plan = await service.inspectUnmark(moved);
    expect(plan.action, ClearedUnmarkAction.noSortedPath);

    expect(await service.unmark(plan), isEmpty);
    final updated = (await repository.getGameById(game.id!))!;
    expect(await Directory(movedPath).exists(), isTrue);
    expect(await Directory(backupPath).exists(), isTrue);
    expect(updated.path, movedPath);
    expect(updated.isCleared, isFalse);
    expect(updated.clearedBackupPath, isNull);
    expect(await metadataBackups.find(updated), isNull);
  });

  test('本体缺失时仅删除已登记备份和对应游戏记录', () async {
    final cleared = path.join(temporary.path, 'cleared');
    final originalPath = path.join(temporary.path, 'library', 'MissingGame');
    final backupPath = path.join(cleared, 'Backup', 'MissingGame');
    final game = await _createGame(
      repository,
      backupPath,
      title: 'MissingGame',
      isCleared: true,
      clearedBackupPath: backupPath,
    );
    final plan = await service.inspectUnmark(game);
    expect(plan.action, ClearedUnmarkAction.deleteBackup);

    final warnings = await service.unmark(plan);

    expect(warnings, isEmpty);
    expect(await repository.getGameById(game.id!), isNull);
    expect(await Directory(backupPath).exists(), isFalse);
    expect(await Directory(originalPath).exists(), isFalse);
  });

  test('删除数据库记录失败时先还原暂存备份并保留元数据', () async {
    final backupPath =
        path.join(temporary.path, 'cleared', 'Backup', 'RollbackFixture');
    final game = await _createGame(
      repository,
      backupPath,
      title: 'RollbackFixture',
      isCleared: true,
      clearedBackupPath: backupPath,
    );
    await metadataBackups.refresh(game);
    await database.execute('''
      CREATE TRIGGER fail_cleared_record_delete
      BEFORE DELETE ON games
      BEGIN
        SELECT RAISE(ABORT, 'fixture delete failure');
      END
    ''');
    final plan = await service.inspectUnmark(game);
    expect(plan.action, ClearedUnmarkAction.deleteBackup);

    await expectLater(
      service.unmark(plan),
      throwsA(anything),
    );

    expect(await repository.getGameById(game.id!), isNotNull);
    expect(await Directory(backupPath).exists(), isTrue);
    expect(await GameDataPaths.metadataFile(backupPath).readAsString(),
        jsonEncode({'title': 'RollbackFixture'}));
    expect(await metadataBackups.find(game), isNotNull);
    expect(
      await Directory(temporary.path)
          .list()
          .where(
              (entity) => path.basename(entity.path).startsWith('.hgm-unmark-'))
          .toList(),
      isEmpty,
    );
  });

  test('标记时源目标或备份重叠会在写目录前拒绝', () async {
    final source = path.join(temporary.path, 'library', 'NestedGame');
    final game = await _createGame(repository, source);
    final cleared = path.join(source, 'cleared');
    await settings.setString(
        'cleared_paths', jsonEncode({path.dirname(source): cleared}));

    await expectLater(
      service.mark(game, clearedPath: cleared),
      throwsA(isA<FolderMoveException>()),
    );
    final unchanged = (await repository.getGameById(game.id!))!;
    expect(unchanged.path, source);
    expect(unchanged.isCleared, isFalse);
    expect(await Directory(path.join(cleared, 'Backup')).exists(), isFalse);
  });
}

Future<Game> _createGame(
  GameRepository repository,
  String gamePath, {
  String title = 'Service Fixture',
  String? series,
  bool isCleared = false,
  String? clearedBackupPath,
  double rating = 0,
}) async {
  await GameDataPaths.ensureDataDir(gamePath);
  final image = path.join(
      (await GameDataPaths.ensureImagesDir(gamePath)).path, 'scrape_1.png');
  await File(image).writeAsBytes([1, 2, 3]);
  await GameDataPaths.metadataFile(gamePath).writeAsString(jsonEncode({
    'title': title,
    if (series != null) 'series': series,
  }));
  final game = Game(
    path: gamePath,
    title: title,
    isCleared: isCleared,
    clearedBackupPath: clearedBackupPath,
    isFavorite: true,
    rating: rating,
    playCount: 3,
    playDuration: 120,
    images: [GameImage(gameId: 0, imagePath: image)],
  );
  final id = await repository.insertGame(game);
  await repository.setGameImages(id, [GameImage(gameId: id, imagePath: image)]);
  return (await repository.getGameById(id))!;
}
