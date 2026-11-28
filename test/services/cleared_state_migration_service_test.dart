import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/cleared_state_migration_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory temporary;
  late Database database;
  late GameRepository repository;
  late AppSettings settings;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('hgm_cleared_state_');
    database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    repository = GameRepository(database: database);
    settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
  });

  tearDown(() async {
    await settings.flush();
    AppSettings.invalidateCache();
    await database.close();
    final resolved = path.normalize(temporary.absolute.path);
    if (!path.isWithin(
            path.normalize(Directory.systemTemp.absolute.path), resolved) ||
        !path.basename(resolved).startsWith('hgm_cleared_state_')) {
      throw StateError('测试目录越界');
    }
    await temporary.delete(recursive: true);
  });

  test('旧状态迁移按版本与通关根签名幂等，根变更只补齐不清除', () async {
    final mappedRoot = path.join(temporary.path, 'configured-cleared-v2');
    final oldCleared = await repository.insertGame(Game(
      path: path.join(temporary.path, 'library', 'Cleared', 'LegacyGame'),
      title: 'LegacyGame',
    ));
    final configuredCleared = await repository.insertGame(Game(
      path: path.join(mappedRoot, 'UnmarkedGame'),
      title: 'UnmarkedGame',
    ));
    final normalBackup = await repository.insertGame(Game(
      path: path.join(temporary.path, 'library', 'Backup', 'OrdinaryGame'),
      title: 'OrdinaryGame',
    ));
    await settings.setString(
        'cleared_paths', jsonEncode({'library': '$mappedRoot-v1'}));

    final migration = ClearedStateMigrationService(
      repository: repository,
      settings: settings,
    );
    expect(await migration.migrateIfNeeded(), isTrue);
    expect(await migration.migrateIfNeeded(), isFalse);
    expect(
        (await repository.getStoredGameByPath(
                path.join(temporary.path, 'library', 'Cleared', 'LegacyGame')))
            ?.isCleared,
        isTrue);
    expect(
        (await repository
                .getStoredGameByPath(path.join(mappedRoot, 'UnmarkedGame')))
            ?.isCleared,
        isFalse);
    expect(
        (await repository.getStoredGameByPath(
                path.join(temporary.path, 'library', 'Backup', 'OrdinaryGame')))
            ?.isCleared,
        isFalse);

    await settings.setString(
        'cleared_paths', jsonEncode({'library': mappedRoot}));
    expect(await migration.migrateIfNeeded(), isTrue);
    expect((await repository.getGameById(oldCleared))?.isCleared, isTrue);
    expect(
        (await repository.getGameById(configuredCleared))?.isCleared, isTrue);
    expect((await repository.getGameById(normalBackup))?.isCleared, isFalse);
    expect(await migration.migrateIfNeeded(), isFalse);
  });
}
