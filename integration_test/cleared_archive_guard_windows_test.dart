import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _gameTitle = 'Archive Fixture';
const _metadata = '{"title":"Archive Fixture"}';

Future<({String source, String archive, GameRepository repository})>
    _openGameList(WidgetTester tester, {bool nestedArchive = false}) async {
  final temp = await Directory.systemTemp.createTemp('hgm-archive-guard-');
  final root = path.normalize(temp.absolute.path);
  final systemTemp = path.normalize(Directory.systemTemp.absolute.path);
  if (!path.isWithin(systemTemp, root) ||
      !path.basename(root).startsWith('hgm-archive-guard-')) {
    throw StateError('验收数据必须位于本次创建的系统临时目录');
  }
  addTearDown(() => temp.delete(recursive: true));
  AppPaths.overrideRootDirForTesting(root);
  addTearDown(() => AppPaths.overrideRootDirForTesting(null));

  final library = path.join(root, 'library');
  final source = path.join(library, _gameTitle);
  final archive = path.join(nestedArchive ? source : root, 'cleared');
  await GameDataPaths.ensureDataDir(source);
  await GameDataPaths.metadataFile(source).writeAsString(_metadata);

  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
  addTearDown(database.close);
  await database.execute('PRAGMA foreign_keys = ON');
  await DatabaseHelper.createForTesting(database);
  final repository = GameRepository(database: database);
  final game = Game(path: source, title: _gameTitle);
  final gameId = await repository.insertGame(game);

  final settings =
      await AppSettings.loadFromFileForTest(await AppPaths.settingsFile);
  addTearDown(() async {
    await settings.flush();
    AppSettings.invalidateCache();
  });
  await settings.setString('game_list_view_mode', 'list');
  await settings.setString('game_list_pagination_mode', 'paginated');
  await settings.setString('cleared_paths', jsonEncode({library: archive}));

  await tester.pumpWidget(ProviderScope(
    overrides: [
      gameRepositoryProvider.overrideWithValue(repository),
      sharedPreferencesProvider.overrideWithValue(settings),
      allSeriesProvider.overrideWith((ref) async => []),
    ],
    child: MaterialApp(
      theme: AppTheme.darkTheme(),
      home: Scaffold(body: GameListWidget(games: [game.copyWith(id: gameId)])),
    ),
  ));
  await tester.pumpAndSettle();
  return (source: source, archive: archive, repository: repository);
}

Future<void> _markCleared(WidgetTester tester, String expectedNotice) async {
  await tester.tap(find.text(_gameTitle),
      buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
  await tester.pumpAndSettle();
  await tester.tap(find.text('标记已通关'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('确认'));

  final notice = find.textContaining(expectedNotice);
  for (var frame = 0; frame < 200 && notice.evaluate().isEmpty; frame++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(notice, findsOneWidget);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('排他锁占用时拒绝通关归档，释放后保留锁文件也可重试', (tester) async {
    final fixture = await _openGameList(tester);
    final archive = await Directory(fixture.archive).create();
    final lockFile = File(path.join(archive.path, '.hgm-cleared.lock'));
    final handle = await lockFile.open(mode: FileMode.append);
    final target = path.join(archive.path, _gameTitle);
    final backup = path.join(archive.path, 'Backup', _gameTitle);
    try {
      await handle.lock(FileLock.exclusive);
      await _markCleared(tester, '该通关目录正在处理其他操作');
      final game = await fixture.repository.getStoredGameByPath(fixture.source);
      expect(game!.isCleared, isFalse);
      expect(game.clearedBackupPath, isNull);
      expect(await Directory(target).exists(), isFalse);
      expect(await Directory(path.dirname(backup)).exists(), isFalse);
      expect(await Directory(await AppPaths.clearedMetadataBackupDir).exists(),
          isFalse);
    } finally {
      await handle.close();
    }

    expect(await lockFile.exists(), isTrue);
    await _markCleared(tester, '已标记"$_gameTitle"为已通关');
    expect(await Directory(fixture.source).exists(), isFalse);
    final moved = await fixture.repository.getStoredGameByPath(target);
    expect(moved!.isCleared, isTrue);
    expect(moved.clearedBackupPath, backup);
    expect(await GameDataPaths.metadataFile(backup).readAsString(), _metadata);
  }, skip: !Platform.isWindows);

  testWidgets('通关目录在游戏源目录内时预检拒绝，不写目录或备份', (tester) async {
    final fixture = await _openGameList(tester, nestedArchive: true);

    await _markCleared(tester, '游戏源目录不能与通关目标或备份目录重叠');

    expect(await Directory(fixture.archive).exists(), isFalse);
    expect(await Directory(await AppPaths.clearedMetadataBackupDir).exists(),
        isFalse);
    expect(await GameDataPaths.metadataFile(fixture.source).readAsString(),
        _metadata);
    final game = await fixture.repository.getStoredGameByPath(fixture.source);
    expect(game!.isCleared, isFalse);
    expect(game.clearedBackupPath, isNull);
  }, skip: !Platform.isWindows);
}
