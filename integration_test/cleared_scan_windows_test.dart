import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/save_path_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/played/save_path_scan_controller.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('真实目录扫描普通与自定义通关目录，不越过选择或备份边界', () async {
    final temporary =
        await Directory.systemTemp.createTemp('hgm-cleared-scan-');
    final root = path.normalize(temporary.absolute.path);
    final expectedParent = path.normalize(Directory.systemTemp.absolute.path);
    if (!path.equals(path.dirname(root), expectedParent) ||
        !path.basename(root).startsWith('hgm-cleared-scan-')) {
      throw StateError('验收目录不在系统临时目录下');
    }
    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final scanner = SavePathService(userProfile: path.join(root, 'profile'));
    final libraryRoot = path.join(root, 'library');
    final customClearedRoot = path.join(root, 'custom-cleared');
    final settings =
        await AppSettings.loadFromFileForTest(path.join(root, 'settings.json'));
    await settings.setString(
        'cleared_paths', jsonEncode({libraryRoot: customClearedRoot}));
    final container = ProviderContainer(overrides: [
      gameRepositoryProvider.overrideWithValue(repository),
      sharedPreferencesProvider.overrideWithValue(settings),
    ]);
    addTearDown(() async {
      container.dispose();
      await database.close();
      await settings.flush();
      AppSettings.invalidateCache();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    final ordinary = await Directory(path.join(libraryRoot, 'AmberGrove'))
        .create(recursive: true);
    final custom = await Directory(path.join(customClearedRoot, 'CobaltIsland'))
        .create(recursive: true);
    final namedBackup =
        await Directory(path.join(libraryRoot, 'Backup', 'VioletMeadow'))
            .create(recursive: true);
    final backup =
        await Directory(path.join(customClearedRoot, 'Backup', 'SilverHarbor'))
            .create(recursive: true);
    final notCleared = await Directory(path.join(libraryRoot, 'TundraLake'))
        .create(recursive: true);
    for (final folder in [ordinary, custom, namedBackup]) {
      final save = await Directory(path.join(folder.path, 'Save')).create();
      for (final slot in ['slot1', 'slot2', 'slot3']) {
        await File(path.join(save.path, '$slot.rpgsave')).writeAsString(slot);
      }
    }
    Future<Game> insert(Directory folder, {bool cleared = true}) async {
      final game = Game(
          path: folder.path,
          title: path.basename(folder.path),
          isPlayed: true,
          isCleared: cleared);
      return game.copyWith(id: await repository.insertGame(game));
    }

    final ordinaryGame = await insert(ordinary);
    final customGame = await insert(custom);
    final backupGame = await insert(backup);
    final namedBackupGame = await insert(namedBackup, cleared: false);
    final notClearedGame = await insert(notCleared, cleared: false);
    final candidates = await container.read(clearedGamesProvider.future);
    expect(candidates.map((game) => game.id),
        containsAll([ordinaryGame.id, customGame.id, backupGame.id]));
    expect(
        candidates.map((game) => game.id), isNot(contains(notClearedGame.id)));
    expect(
        candidates.map((game) => game.id), isNot(contains(namedBackupGame.id)));
    expect((await repository.getStoredGameByPath(namedBackup.path))!.isCleared,
        isFalse);

    final progress = <(int, int)>[];
    final result = await scanGameSavePaths(
      candidates: candidates,
      selectedGames: const [],
      repository: repository,
      saveService: scanner,
      onProgress: (processed, total) => progress.add((processed, total)),
    );
    expect(result.total, 3);
    expect(result.discovered, 2);
    expect(result.backupOnly, 1);
    expect(result.existing, 0);
    expect(result.notFound, 0);
    expect(result.missing, 0);
    expect(progress, [(1, 3), (2, 3), (3, 3)]);
    expect((await repository.getStoredGameByPath(ordinary.path))!.savePath,
        path.join(ordinary.path, 'Save'));
    expect((await repository.getStoredGameByPath(custom.path))!.savePath,
        path.join(custom.path, 'Save'));
    expect(
        (await repository.getStoredGameByPath(backup.path))!.savePath, isNull);

    final selected = await scanGameSavePaths(
      candidates: candidates,
      selectedGames: [customGame],
      repository: repository,
      saveService: scanner,
      onProgress: (processed, total) {},
    );
    expect(selected.total, 1);
    expect(selected.existing, 1);
    expect(selected.discovered, 0);
    expect((await repository.getStoredGameByPath(ordinary.path))!.savePath,
        path.join(ordinary.path, 'Save'));

    final playedCandidates = await container.read(playedGamesProvider.future);
    expect(
        playedCandidates.map((game) => game.id),
        unorderedEquals([
          ordinaryGame.id,
          customGame.id,
          backupGame.id,
          namedBackupGame.id,
          notClearedGame.id,
        ]));
    final playedResult = await scanGameSavePaths(
      candidates: playedCandidates,
      selectedGames: const [],
      repository: repository,
      saveService: scanner,
      onProgress: (processed, total) {},
    );
    expect(playedResult.total, 5);
    expect(playedResult.discovered, 1);
    expect(playedResult.existing, 2);
    expect(playedResult.backupOnly, 1);
    expect(playedResult.notFound, 1);
    expect((await repository.getStoredGameByPath(namedBackup.path))!.savePath,
        path.join(namedBackup.path, 'Save'));
    expect(
        await Directory(path.join(notCleared.path, 'Save')).exists(), isFalse);
    expect((await repository.getStoredGameByPath(notCleared.path))!.savePath,
        isNull);
  }, skip: !Platform.isWindows);
}
