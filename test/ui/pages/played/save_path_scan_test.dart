import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/save_path_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/played/cleared_page.dart';
import 'package:hgame_manager/ui/pages/played/played_page.dart';
import 'package:hgame_manager/ui/pages/played/save_path_scan_controller.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';

final _ordinary = Game(
    id: 1,
    path: r'C:\virtual\library\ordinary',
    title: '普通目录',
    isPlayed: true,
    isCleared: true);
final _custom = Game(
    id: 2,
    path: r'C:\virtual\custom-cleared\custom',
    title: '自定义通关目录',
    isPlayed: true,
    isCleared: true);
final _backup = Game(
    id: 3,
    path: r'C:\virtual\custom-cleared\backup\only',
    title: '仅备份',
    isCleared: true);
final _namedBackup = Game(
    id: 4,
    path: r'C:\virtual\library\Backup\RealGame',
    title: '名称含备份但非备份段',
    isPlayed: true);
final _existing = Game(
    id: 5,
    path: r'C:\virtual\library\existing',
    title: '已有存档',
    isPlayed: true,
    isCleared: true,
    savePath: r'C:\virtual\save');
final _missing = Game(
    id: 6,
    path: r'C:\virtual\library\missing',
    title: '本体缺失',
    isCleared: true,
    pathMissing: true);

class _Repository extends Fake implements GameRepository {
  final updates = <int, String>{};
  var playedReads = 0;
  var currentRecords = <int, Game>{};

  @override
  Future<List<Game>> getPlayedGames() async {
    playedReads++;
    return [_ordinary, _custom, _backup, _namedBackup, _existing, _missing];
  }

  @override
  Future<void> updateSavePath(int gameId, String? savePath) async {
    updates[gameId] = savePath!;
    currentRecords[gameId] =
        currentRecords[gameId]!.copyWith(savePath: savePath);
  }

  @override
  Future<Game?> getGameById(int id) async => currentRecords[id];
}

class _SaveService extends Fake implements SavePathService {
  final calls = <int>[];
  final scannedPaths = <String>[];
  Completer<String?>? pending;

  @override
  Future<String?> scanWithConfidence(String gamePath, String? gameTitle) async {
    calls.add(gamePath == _ordinary.path ? 1 : 2);
    scannedPaths.add(gamePath);
    if (pending != null) return pending!.future;
    return 'C:\\virtual\\discovered-${calls.length}';
  }
}

class _Settings extends Fake implements AppSettings {
  @override
  String? getString(String key) => key == 'game_list_view_mode' ? 'list' : null;

  @override
  int? getInt(String key) => key == 'column_count' ? 3 : null;

  @override
  Object? get(String key) => null;

  @override
  bool? getBool(String key) => null;

  @override
  double? getDouble(String key) => null;

  @override
  Future<bool> setString(String key, String value) async => true;
}

Future<void> _scan(WidgetTester tester) async {
  await tester.tap(find.byTooltip('扫描存档位置').hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _selectVisibleGame(WidgetTester tester, String title) async {
  final target = find.descendant(
    of: find.byType(GameListWidget),
    matching: find.text(title),
  );
  await tester.scrollUntilVisible(target, 240,
      scrollable: find
          .descendant(
              of: find.byType(GameListWidget),
              matching: find.byType(Scrollable))
          .first);
  await tester.pumpAndSettle();
  await tester.tap(target.hitTestable());
  await tester.pumpAndSettle();
}

Finder _scanResult(String text) => find.descendant(
      of: find.descendant(
        of: find.byWidgetPredicate(
            (widget) => widget is ClearedPage || widget is PlayedPage),
        matching: find.byWidgetPredicate((widget) =>
            widget is Semantics && widget.properties.liveRegion == true),
      ),
      matching: find.textContaining(text),
    );

Future<void> _pumpPage(WidgetTester tester,
    {required bool cleared,
    required _Repository repository,
    required _SaveService service}) async {
  await tester.binding.setSurfaceSize(const Size(1400, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  repository.currentRecords = {
    for (final game in [_ordinary, _custom, _backup, _namedBackup, _existing])
      game.id!: game
  };
  final eligibility = SavePathScanEligibility(
    directoryExists: (game) async => !game.pathMissing,
    clearedRoot: (game) async =>
        game.id == _backup.id ? r'C:\virtual\custom-cleared' : '',
    currentGame: (id) async => repository.currentRecords[id],
  );
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(_Settings()),
      gameRepositoryProvider.overrideWithValue(repository),
      savePathServiceProvider.overrideWithValue(service),
      clearedGamesProvider.overrideWith(
          (ref) async => [_ordinary, _custom, _backup, _existing, _missing]),
      playedGamesProvider
          .overrideWith((ref) async => [_ordinary, _namedBackup, _existing]),
      savePathScanEligibilityProvider.overrideWithValue(eligibility),
    ],
    child: MaterialApp(
      theme: AppTheme.lightTheme(),
      themeAnimationDuration: Duration.zero,
      home: Scaffold(body: cleared ? const ClearedPage() : const PlayedPage()),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('通关未选扫描当前页普通与自定义目录，仅备份不计已有存档', (tester) async {
    final repository = _Repository();
    final service = _SaveService();
    await _pumpPage(tester,
        cleared: true, repository: repository, service: service);
    await _scan(tester);
    expect(repository.playedReads, 0);
    expect(service.scannedPaths, [_ordinary.path, _custom.path]);
    expect(repository.updates.keys, [1, 2]);
    expect(_scanResult('候选 5 项'), findsOneWidget);
    expect(_scanResult('已有存档 1 项'), findsOneWidget);
    expect(_scanResult('仅备份跳过 1 项'), findsOneWidget);
    expect(_scanResult('本体缺失跳过 1 项'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('通关显式选择只扫描目标，取消选择后恢复当前页全集', (tester) async {
    final repository = _Repository();
    final service = _SaveService();
    await _pumpPage(tester,
        cleared: true, repository: repository, service: service);
    await tester.tap(find.byTooltip('多选模式'));
    await tester.pumpAndSettle();
    await _selectVisibleGame(tester, '自定义通关目录');
    await _scan(tester);
    expect(service.scannedPaths, [_custom.path]);
    expect(repository.updates.keys, [2]);
    expect(_scanResult('候选 1 项'), findsOneWidget);
    await tester.tap(find.byTooltip('退出多选'));
    await tester.pumpAndSettle();
    await _scan(tester);
    expect(service.scannedPaths, [_custom.path, _ordinary.path]);
    expect(_scanResult('候选 5 项，已有存档 2 项，新增 1 项'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('已玩页保留自身范围，名称含 Backup 不会当成仅备份', (tester) async {
    final repository = _Repository();
    final service = _SaveService();
    await _pumpPage(tester,
        cleared: false, repository: repository, service: service);
    await _scan(tester);
    expect(repository.playedReads, 0);
    expect(service.scannedPaths, [_ordinary.path, _namedBackup.path]);
    expect(repository.updates.keys, [1, 4]);
    expect(_scanResult('候选 3 项'), findsOneWidget);
    expect(_scanResult('已有存档 1 项'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  test('显式备份选项仅跳过，不向不存在的备份记录写库', () async {
    final repository = _Repository();
    final service = _SaveService();
    final backupWithOldSave =
        _backup.copyWith(savePath: r'C:\virtual\old-save');
    final result = await scanGameSavePaths(
      candidates: [backupWithOldSave],
      selectedGames: [_backup],
      repository: repository,
      saveService: service,
      eligibility: SavePathScanEligibility(
        directoryExists: (game) async => true,
        clearedRoot: (game) async => r'C:\virtual\custom-cleared',
        currentGame: (id) async => backupWithOldSave,
      ),
      onProgress: (processed, total) {},
    );
    expect(result.total, 1);
    expect(result.backupOnly, 1);
    expect(result.existing, 0);
    expect(service.scannedPaths, isEmpty);
    expect(repository.updates, isEmpty);
  });

  test('无 ID 或已失效记录不会误写', () async {
    final repository = _Repository();
    final service = _SaveService();
    final result = await scanGameSavePaths(
      candidates: [Game(path: r'C:\virtual\unregistered'), _namedBackup],
      selectedGames: const [],
      repository: repository,
      saveService: service,
      eligibility: SavePathScanEligibility(
        directoryExists: (game) async => true,
        clearedRoot: (game) async => '',
        currentGame: (id) async => null,
      ),
      onProgress: (processed, total) {},
    );
    expect(result.total, 2);
    expect(result.missing, 2);
    expect(result.backupOnly, 0);
    expect(service.scannedPaths, isEmpty);
    expect(repository.updates, isEmpty);
  });

  test('扫描期间用户手动设定存档，不被随后返回的旧结果覆盖', () async {
    final repository = _Repository()..currentRecords = {1: _ordinary};
    final service = _SaveService()..pending = Completer<String?>();
    final pending = scanGameSavePaths(
      candidates: [_ordinary],
      selectedGames: const [],
      repository: repository,
      saveService: service,
      eligibility: SavePathScanEligibility(
        directoryExists: (_) async => true,
        clearedRoot: (_) async => '',
        currentGame: repository.getGameById,
      ),
      onProgress: (processed, total) {},
    );
    await Future<void>.delayed(Duration.zero);
    expect(service.scannedPaths, [_ordinary.path]);
    repository.currentRecords[1] =
        _ordinary.copyWith(savePath: r'C:\virtual\manual');
    service.pending!.complete(r'C:\virtual\old');
    final result = await pending;
    expect(result.existing, 1);
    expect(result.discovered, 0);
    expect(repository.updates, isEmpty);
    expect(repository.currentRecords[1]!.savePath, r'C:\virtual\manual');
  });

  test('普通库的 Backup 路径不是通关备份，仍送入扫描服务', () async {
    final repository = _Repository();
    final service = _SaveService();
    repository.currentRecords = {_namedBackup.id!: _namedBackup};
    final result = await scanGameSavePaths(
      candidates: [_namedBackup],
      selectedGames: const [],
      repository: repository,
      saveService: service,
      eligibility: SavePathScanEligibility(
        directoryExists: (game) async => true,
        clearedRoot: (game) async => '',
        currentGame: (id) async => _namedBackup,
      ),
      onProgress: (processed, total) {},
    );
    expect(result.discovered, 1);
    expect(result.backupOnly, 0);
    expect(service.scannedPaths, [_namedBackup.path]);
    expect(repository.updates.keys, [_namedBackup.id]);
  });

  test('本体缺失优先于已有存档，不冒报现有存档位置', () async {
    final repository = _Repository();
    final service = _SaveService();
    final result = await scanGameSavePaths(
      candidates: [_existing.copyWith(pathMissing: true)],
      selectedGames: const [],
      repository: repository,
      saveService: service,
      eligibility: SavePathScanEligibility(
        directoryExists: (game) async => false,
        clearedRoot: (game) async => '',
        currentGame: (id) async => _existing.copyWith(pathMissing: true),
      ),
      onProgress: (processed, total) {},
    );
    expect(result.existing, 0);
    expect(result.missing, 1);
    expect(service.scannedPaths, isEmpty);
  });

  testWidgets('显式旧勾选超出当前候选时不扩大扫描范围', (tester) async {
    final repository = _Repository();
    final service = _SaveService();
    await _pumpPage(tester,
        cleared: true, repository: repository, service: service);
    await tester.tap(find.byTooltip('多选模式'));
    await tester.pumpAndSettle();
    await _selectVisibleGame(tester, '自定义通关目录');
    repository.currentRecords = {
      for (final game in [_ordinary]) game.id!: game
    };
    await _scan(tester);
    expect(service.scannedPaths, isEmpty);
    expect(repository.updates, isEmpty);
    expect(_scanResult('候选 1 项'), findsOneWidget);
    expect(_scanResult('本体缺失跳过 1 项'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('扫描期间页面销毁，完成后不再访问失效 ref', (tester) async {
    final repository = _Repository();
    final service = _SaveService()..pending = Completer<String?>();
    await _pumpPage(tester,
        cleared: true, repository: repository, service: service);
    await tester.tap(find.byTooltip('扫描存档位置').hitTestable());
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    service.pending!.complete(null);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
