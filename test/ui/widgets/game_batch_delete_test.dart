import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/cleared_metadata_backup_service.dart';
import 'package:hgame_manager/core/services/game_batch_delete_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/widgets/game_batch_delete_dialog.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';

class _Settings extends Fake implements AppSettings {
  final strings = <String, String>{
    'game_list_view_mode': 'list',
    'game_list_pagination_mode': 'paginated',
  };
  final blacklist = <String>[];
  @override
  String? getString(String key) => strings[key];
  @override
  bool? getBool(String key) => null;
  @override
  double? getDouble(String key) => null;
  @override
  int? getInt(String key) => null;
  @override
  Object? get(String key) => null;
  @override
  Future<bool> setString(String key, String value) async {
    strings[key] = value;
    if (key == 'game_blacklist') blacklist.add(value);
    return true;
  }
}

class _DeleteRepository extends Fake implements GameRepository {
  final Map<int, Game> games;
  final deletedRecords = <int>[];
  final deleteAttempts = <int>[];
  final readIds = <int>[];
  final statusUpdates = <int>[];
  final failRecords = <int>{};
  final failStatus = <int>{};
  String? backupPath;
  Completer<void>? readGate;
  bool aliasMissingToBackup = false;
  bool missingStoredPath = false;
  Completer<void>? deleteGate;

  _DeleteRepository(Iterable<Game> games)
      : games = {for (final game in games) game.id!: game};
  @override
  Future<Game?> getGameById(int id) async {
    readIds.add(id);
    if (readGate != null) await readGate!.future;
    final game = games[id];
    if (game != null && aliasMissingToBackup && backupPath != null) {
      return game.copyWith(path: backupPath);
    }
    return game;
  }

  @override
  Future<String?> getStoredGamePath(int id) async =>
      missingStoredPath ? null : games[id]?.path;
  @override
  Future<void> deleteGame(int id) async {
    if (deleteGate != null) await deleteGate!.future;
    deleteAttempts.add(id);
    if (failRecords.contains(id)) throw StateError('模拟记录失败');
    deletedRecords.add(id);
    games.remove(id);
  }

  @override
  Future<void> updateGamePath(int id, String newPath) async {
    if (games[id] != null) games[id] = games[id]!.copyWith(path: newPath);
  }

  @override
  Future<void> updateClearedStatus(int id, bool cleared,
      {String? clearedBackupPath}) async {
    if (failStatus.contains(id)) throw StateError('模拟通关状态失败');
    statusUpdates.add(id);
    games[id] = games[id]!
        .copyWith(isCleared: cleared, clearedBackupPath: clearedBackupPath);
  }

  @override
  Future<String?> findBackupPathForGame(Game game,
          {bool forMutation = false}) async =>
      backupPath;
}

Game _game(int id, String title) =>
    Game(id: id, path: 'folder-$id', title: title);

GameBatchDeleteService _service(
        _DeleteRepository repository, List<String> blacklist) =>
    GameBatchDeleteService(
      repository: repository,
      metadataBackups: ClearedMetadataBackupService(),
      addToBlacklist: (path) async {
        blacklist.add(path);
        return true;
      },
    );

Future<void> _pumpDeletion(
    WidgetTester tester, _Settings settings, _DeleteRepository repository,
    {List<Game>? games}) async {
  await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(settings),
        gameRepositoryProvider.overrideWithValue(repository),
      ],
      child: MaterialApp(
          home: Scaffold(
              body: GameListWidget(
                  games: games ?? repository.games.values.toList())))));
  await tester.pumpAndSettle();
}

Future<void> _openRecordDeletion(WidgetTester tester) async {
  await tester.tapAt(tester.getCenter(find.byKey(const ValueKey<Object>(1))),
      kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
  await tester.pumpAndSettle();
  await tester.tap(find.text('删除记录'));
  await tester.pumpAndSettle();
}

void main() {
  test('批量删除前固定顺序，执行中改变原列表不替换目标', () async {
    final repository = _DeleteRepository([_game(1, 'A'), _game(2, 'B')]);
    final original = repository.games.values.toList();
    repository.readGate = Completer<void>();
    final pending = _service(repository, []).deleteRecords(original);
    await Future<void>.delayed(Duration.zero);
    original.clear();
    expect(repository.readIds, [1]);
    repository.readGate!.complete();
    final results = await pending;
    expect(results.map((result) => result.game.id), [1, 2]);
  });

  test('删除记录仅目标成功并加入黑名单，失败项不误报', () async {
    final repository = _DeleteRepository([_game(1, 'A'), _game(2, 'B')]);
    repository.failRecords.add(2);
    final blacklist = <String>[];
    final results = await _service(repository, blacklist)
        .deleteRecords(repository.games.values.toList());
    expect(repository.deleteAttempts, [1, 2]);
    expect(repository.deletedRecords, [1]);
    expect(blacklist, ['folder-1']);
    expect(
        results.singleWhere((result) => result.game.id == 1).succeeded, isTrue);
    expect(results.singleWhere((result) => result.game.id == 2).succeeded,
        isFalse);
  });

  test('仅删记录遇到重定位时既不删记录也不写旧路径黑名单', () async {
    final game = _game(1, 'A');
    final repository = _DeleteRepository([game.copyWith(path: 'new-path')]);
    final blacklist = <String>[];
    final result =
        (await _service(repository, blacklist).deleteRecords([game])).single;
    expect(result.failedStage, GameDeleteStage.targetChanged);
    expect(repository.deletedRecords, isEmpty);
    expect(blacklist, isEmpty);
  });

  test('目录删除遇到通关状态变化时拒绝操作', () async {
    final game = _game(1, 'A');
    final repository = _DeleteRepository([game.copyWith(isCleared: true)]);
    final result = await _service(repository, [])
        .deleteFolder(game, preserveClearedImages: (_) async {});
    expect(result.failedStage, GameDeleteStage.targetChanged);
    expect(repository.deletedRecords, isEmpty);
  });

  test('记录删除成功而黑名单失败时不声称完整成功', () async {
    final repository = _DeleteRepository([_game(1, 'A')]);
    final service = GameBatchDeleteService(
        repository: repository,
        metadataBackups: ClearedMetadataBackupService(),
        addToBlacklist: (_) async => throw StateError('模拟黑名单失败'));
    final result =
        (await service.deleteRecords(repository.games.values.toList())).single;
    expect(result.recordDeleted, isTrue);
    expect(result.failedStage, GameDeleteStage.blacklist);
    expect(result.succeeded, isFalse);
  });

  test('记录不存在时不写黑名单', () async {
    final repository = _DeleteRepository([_game(1, 'A')]);
    final blacklist = <String>[];
    final result = (await _service(repository, blacklist)
            .deleteRecords([_game(99, '不存在')]))
        .single;
    expect(result.failedStage, GameDeleteStage.targetChanged);
    expect(repository.deletedRecords, isEmpty);
    expect(blacklist, isEmpty);
  });

  testWidgets('确认前快照不受选择变化影响，取消零写入并保留历史选择', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1150, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = _Settings();
    final repository =
        _DeleteRepository([_game(1, 'A'), _game(2, 'B'), _game(3, 'C')]);
    await _pumpDeletion(tester, settings, repository);
    await tester.tap(find.byTooltip('多选模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('B'));
    await tester.tap(find.text('C'));
    await tester.enterText(find.byType(TextField).first, 'A');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await _openRecordDeletion(tester);
    expect(find.textContaining('其中 2 项不在当前筛选结果中'), findsOneWidget);
    await tester.tap(find.byKey(gameDeleteCancelKey));
    await tester.pumpAndSettle();
    expect(repository.deletedRecords, isEmpty);
    expect(settings.blacklist, isEmpty);
    expect(find.text('已选择 2 项'), findsOneWidget);
  });

  testWidgets('执行期间再次选择删除不重复调用仓库', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1150, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final settings = _Settings();
    final repository = _DeleteRepository([_game(1, 'A')]);
    await _pumpDeletion(tester, settings, repository);
    await tester.tap(find.byTooltip('多选模式'));
    await tester.pumpAndSettle();
    await _openRecordDeletion(tester);
    repository.deleteGate = Completer<void>();
    await tester.tap(find.byKey(gameDeleteConfirmKey));
    await tester.pumpAndSettle();
    await _openRecordDeletion(tester);
    expect(find.byKey(gameDeleteConfirmKey), findsNothing);
    repository.deleteGate!.complete();
    await tester.pumpAndSettle();
    expect(repository.deletedRecords, [1]);
    expect(repository.deleteAttempts, [1]);
    expect(find.byKey(gameDeleteResultsKey), findsOneWidget);
    await tester.tap(find.byKey(gameDeleteCloseKey));
    await tester.pumpAndSettle();
  });

  test('目标重定位时拒绝目录删除与记录删除', () async {
    final root = await Directory.systemTemp.createTemp('hgm_delete_target_');
    addTearDown(() => root.delete(recursive: true));
    final original = Directory('${root.path}\\original')..createSync();
    File('${original.path}\\sample.txt').writeAsStringSync('synthetic');
    final game = Game(id: 1, path: original.path, title: 'A');
    final repository =
        _DeleteRepository([game.copyWith(path: '${root.path}\\moved')]);
    final result = await _service(repository, [])
        .deleteFolder(game, preserveClearedImages: (_) async {});
    expect(result.failedStage, GameDeleteStage.targetChanged);
    expect(original.existsSync(), isTrue);
    expect(repository.deletedRecords, isEmpty);
  });

  test('目录删除后数据库失败需手工恢复，不提供重试语义', () async {
    final root = await Directory.systemTemp.createTemp('hgm_delete_recovery_');
    addTearDown(() => root.delete(recursive: true));
    final original = Directory('${root.path}\\game')..createSync();
    final repository = _DeleteRepository([Game(id: 1, path: original.path)]);
    repository.failRecords.add(1);
    final result = await _service(repository, []).deleteFolder(
        repository.games[1]!,
        preserveClearedImages: (_) async {});
    expect(original.existsSync(), isFalse);
    expect(result.needsRecovery, isTrue);
    expect(result.recordDeleted, isFalse);
  });

  test('通关本体已删但状态写入失败时报告需恢复且保留备份', () async {
    final root = await Directory.systemTemp.createTemp('hgm_cleared_recovery_');
    addTearDown(() => root.delete(recursive: true));
    final local = Directory('${root.path}\\local')..createSync();
    final backup = Directory('${root.path}\\backup')..createSync();
    final repository = _DeleteRepository([
      Game(
          id: 5,
          path: local.path,
          isCleared: true,
          clearedBackupPath: backup.path)
    ]);
    repository.backupPath = backup.path;
    repository.failStatus.add(5);
    final result = await _service(repository, []).deleteFolder(
        repository.games[5]!,
        preserveClearedImages: (_) async {});
    expect(local.existsSync(), isFalse);
    expect(backup.existsSync(), isTrue);
    expect(result.needsRecovery, isTrue);
    expect(result.retainedBackupPath, backup.path);
    expect(repository.games.containsKey(5), isTrue);
  });

  test('通关本体删除保留记录与备份，备份本体不误删', () async {
    final root = await Directory.systemTemp.createTemp('hgm_delete_cleared_');
    addTearDown(() => root.delete(recursive: true));
    final local = Directory('${root.path}\\local')..createSync();
    final backup = Directory('${root.path}\\backup')..createSync();
    final game = Game(
        id: 7,
        path: local.path,
        isCleared: true,
        clearedBackupPath: backup.path);
    final repository = _DeleteRepository([game]);
    repository.backupPath = backup.path;
    final result = await _service(repository, [])
        .deleteFolder(game, preserveClearedImages: (_) async {});
    expect(result.succeeded, isTrue);
    expect(local.existsSync(), isFalse);
    expect(backup.existsSync(), isTrue);
    expect(repository.games[7]!.path, backup.path);
    expect(repository.games[7]!.isCleared, isTrue);
  });

  test('通关图片或元数据准备失败时不报告目录已删或记录可能已删', () async {
    final root = await Directory.systemTemp.createTemp('hgm_delete_prepare_');
    addTearDown(() => root.delete(recursive: true));
    final repository = _DeleteRepository([
      Game(id: 6, path: root.path, isCleared: true),
    ]);
    final result = await _service(repository, []).deleteFolder(
        repository.games[6]!,
        preserveClearedImages: (_) async => throw StateError('模拟保存失败'));
    expect(result.failedStage, GameDeleteStage.folder);
    expect(result.folderDeleted, isFalse);
    expect(result.folderMayBePartiallyDeleted, isFalse);
    expect(result.recordMayBeDeleted, isFalse);
  });

  test('原目录缺失时不删记录、不把展示用备份当成本体', () async {
    final root = await Directory.systemTemp.createTemp('hgm_missing_target_');
    addTearDown(() => root.delete(recursive: true));
    final backup = Directory('${root.path}\\backup')..createSync();
    final marker = File('${backup.path}\\keep.txt')..writeAsStringSync('保留');
    for (final cleared in [false, true]) {
      final game =
          Game(id: 3, path: '${root.path}\\missing', isCleared: cleared);
      final repository = _DeleteRepository([game])
        ..aliasMissingToBackup = cleared
        ..backupPath = backup.path;
      final result = await _service(repository, []).deleteFolder(game,
          preserveClearedImages: (_) async => fail('目录不存在，不应执行文件操作'));
      expect(result.failedStage, GameDeleteStage.missingFolder);
      expect(result.folderDeleted, isFalse);
      expect(repository.games[3]?.path, game.path);
      expect(marker.readAsStringSync(), '保留');
    }
  });

  test('登记备份位于待删目录内时不递归删除', () async {
    final root = await Directory.systemTemp.createTemp('hgm_nested_backup_');
    addTearDown(() => root.delete(recursive: true));
    final backup = Directory('${root.path}\\backup')..createSync();
    final marker = File('${backup.path}\\keep.txt')..writeAsStringSync('独立保存');
    final game = Game(
        id: 4,
        path: root.path,
        isCleared: true,
        clearedBackupPath: backup.path);
    final repository = _DeleteRepository([game])..backupPath = backup.path;
    final result = await _service(repository, [])
        .deleteFolder(game, preserveClearedImages: (_) async {});
    expect(result.failedStage, GameDeleteStage.nestedBackup);
    expect(repository.statusUpdates, isEmpty);
    expect(marker.readAsStringSync(), '独立保存');
  });

  test('通关备份目录自身被删时不声称另有备份保留', () async {
    final root =
        await Directory.systemTemp.createTemp('hgm_delete_backup_only_');
    addTearDown(() => root.delete(recursive: true));
    final backup = Directory('${root.path}\\Backup')..createSync();
    final game = Game(id: 8, path: backup.path, isCleared: true);
    final repository = _DeleteRepository([game]);
    repository.backupPath = backup.path;
    final result = await _service(repository, [])
        .deleteFolder(game, preserveClearedImages: (_) async {});
    expect(result.retainedBackupPath, isNull);
    expect(backup.existsSync(), isFalse);
    expect(repository.games[8]!.isCleared, isTrue);
  });

  test('通关展示路径回退到备份时仍核对并保留原库路径与备份', () async {
    final root = await Directory.systemTemp.createTemp('hgm_alias_target_');
    addTearDown(() => root.delete(recursive: true));
    final local = Directory('${root.path}\\local')..createSync();
    final backup = Directory('${root.path}\\backup')..createSync();
    final game = Game(id: 9, path: local.path, isCleared: true);
    final repository = _DeleteRepository([game]);
    repository.aliasMissingToBackup = true;
    repository.backupPath = backup.path;
    final result = await _service(repository, [])
        .deleteFolder(game, preserveClearedImages: (_) async {});
    expect(result.succeeded, isTrue);
    expect(local.existsSync(), isFalse);
    expect(backup.existsSync(), isTrue);
    expect(repository.games[9]!.path, backup.path);
  });

  test('原库路径消失时禁止按别名继续删除备份', () async {
    final game = _game(10, 'A');
    final repository = _DeleteRepository([game.copyWith(isCleared: true)]);
    repository.aliasMissingToBackup = true;
    repository.missingStoredPath = true;
    repository.backupPath = 'backup';
    final result = await _service(repository, [])
        .deleteFolder(game, preserveClearedImages: (_) async {});
    expect(result.failedStage, GameDeleteStage.targetChanged);
  });

  testWidgets('部分删除逐项显示成功失败和需恢复，而非成功计数', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                  onPressed: () =>
                      showGameDeleteResults(context, folders: true, results: [
                    GameDeleteResult(
                        game: _game(1, 'A'),
                        folderDeleted: true,
                        recordDeleted: true),
                    GameDeleteResult(
                        game: _game(2, 'B'),
                        failedStage: GameDeleteStage.folder),
                    GameDeleteResult(
                        game: _game(3, 'C'),
                        failedStage: GameDeleteStage.record,
                        folderDeleted: true),
                  ]),
                  child: const Text('打开结果'),
                ))));
    await tester.tap(find.text('打开结果'));
    await tester.pumpAndSettle();
    expect(find.textContaining('成功 1 项，未完整完成 2 项'), findsOneWidget);
    expect(find.text('目录未删除，文件操作失败；可在确认状态后重试。'), findsOneWidget);
    expect(find.textContaining('请手工恢复并重新入库，不要重试删除'), findsOneWidget);
  });
}
