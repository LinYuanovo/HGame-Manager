import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/cleared_metadata_backup_service.dart';
import 'package:hgame_manager/core/services/save_path_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _RecordingSavePathService extends Fake implements SavePathService {
  final scannedPaths = <String>[];

  @override
  Future<String?> scanWithConfidence(String gamePath, String? gameTitle) async {
    scannedPaths.add(gamePath);
    return null;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('普通 Backup 子目录中的通关游戏取消标记不删除本体或记录', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final temporary =
        await Directory.systemTemp.createTemp('hgm-cleared-backup-path-');
    final root = path.normalize(temporary.absolute.path);
    final systemTemp = path.normalize(Directory.systemTemp.absolute.path);
    if (!path.isWithin(systemTemp, root) ||
        !path.basename(root).startsWith('hgm-cleared-backup-path-')) {
      throw StateError('验收数据必须位于本次创建的系统临时目录');
    }
    final gameDirectory =
        await Directory(path.join(root, 'library', 'Backup', 'AmberGrove'))
            .create(recursive: true);
    final library = path.join(root, 'library');
    final configuredClearedPath =
        path.join(root, 'Backup', 'configured-cleared');
    final backupOnlyDirectory = await Directory(path.join(
      configuredClearedPath,
      'Backup',
      'SilverHarbor',
    )).create(recursive: true);
    final clearedGameDirectory = await Directory(
      path.join(configuredClearedPath, 'CobaltIsland'),
    ).create(recursive: true);
    await File(path.join(clearedGameDirectory.path, 'game.dat'))
        .writeAsString('fixture');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final settings =
        await AppSettings.loadFromFileForTest(path.join(root, 'settings.json'));
    await settings.setString('game_list_view_mode', 'list');
    await settings.setString('game_list_pagination_mode', 'paginated');
    await settings.setBool('fixed_column_count', true);
    await settings.setInt('column_count', 6);
    await settings.setString(
        'sorted_paths', jsonEncode({library: path.join(root, 'sorted')}));
    await settings.setString(
        'cleared_paths', jsonEncode({library: configuredClearedPath}));
    final game = Game(
      path: gameDirectory.path,
      title: 'Amber Grove Sample',
      isCleared: true,
    );
    final gameId = await repository.insertGame(game);
    final storedGame = game.copyWith(id: gameId);
    final backupOnlyGame = Game(
      path: backupOnlyDirectory.path,
      title: 'Silver Harbor Archive',
      isCleared: true,
    );
    final backupOnlyId = await repository.insertGame(backupOnlyGame);
    final storedBackupOnlyGame = backupOnlyGame.copyWith(id: backupOnlyId);
    final clearedGame = Game(
      path: clearedGameDirectory.path,
      title: 'Cobalt Island Sample',
      isCleared: true,
    );
    final clearedGameId = await repository.insertGame(clearedGame);
    final storedClearedGame = clearedGame.copyWith(id: clearedGameId);
    final screen = GlobalKey();
    addTearDown(() async {
      await database.close();
      await settings.flush();
      AppSettings.invalidateCache();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    await tester.pumpWidget(RepaintBoundary(
      key: screen,
      child: ProviderScope(
        overrides: [
          gameRepositoryProvider.overrideWithValue(repository),
          sharedPreferencesProvider.overrideWithValue(settings),
          allSeriesProvider.overrideWith((ref) async => []),
          clearedMetadataBackupServiceProvider.overrideWithValue(
            ClearedMetadataBackupService(
                backupDirectory: path.join(root, 'metadata-backups')),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme(),
          home: Scaffold(
            body: GameListWidget(
              games: [
                storedGame,
                storedBackupOnlyGame,
                storedClearedGame,
              ],
              contextMenuMode: ContextMenuMode.played,
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    Future<void> capture(String variable) async {
      final output = Platform.environment[variable];
      if (output == null || output.isEmpty) return;
      final boundary =
          screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(output).writeAsBytes(bytes!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    }

    void expectBadgeBounds({required bool poster}) {
      final backupLabel = find.text('仅备份');
      expect(backupLabel, findsOneWidget,
          reason: '位于已配置通关目录 Backup 下且无本体的目录仍应识别为仅备份');
      final cover = find
          .ancestor(of: backupLabel, matching: find.byType(ClipRRect))
          .first;
      final clearedLabel =
          find.descendant(of: cover, matching: find.text('通关'));
      Rect surfaceOf(Finder child) => tester.getRect(
          find.ancestor(of: child, matching: find.byType(Container)).first);

      final backup = surfaceOf(backupLabel);
      final cleared = surfaceOf(clearedLabel);
      final coverBounds = tester.getRect(cover).inflate(0.01);
      for (final badge in [backup, cleared]) {
        expect(coverBounds.contains(badge.topLeft), isTrue);
        expect(coverBounds.contains(badge.bottomRight), isTrue);
      }
      if (poster) {
        final favorite = surfaceOf(find.descendant(
            of: cover, matching: find.byIcon(Icons.favorite_border)));
        expect(backup.bottom, lessThan(cleared.top));
        expect(backup.right, lessThan(favorite.left));
        expect(cleared.right, lessThan(favorite.left));
      } else {
        expect(backup.right, lessThan(cleared.left));
      }
    }

    await capture('HGM_CLEARED_BACKUP_AFTER');
    await tester.tap(find.byTooltip('海报视图'));
    await tester.pumpAndSettle();
    await capture('HGM_CLEARED_BACKUP_POSTER_AFTER');
    expectBadgeBounds(poster: true);
    await tester.tap(find.byTooltip('列表视图'));
    await tester.pumpAndSettle();
    expectBadgeBounds(poster: false);

    const gameTitle = 'Amber Grove Sample';
    final titleFinder = find.text(gameTitle);
    final contextGesture = tester
        .widgetList<GestureDetector>(find.ancestor(
            of: titleFinder, matching: find.byType(GestureDetector)))
        .firstWhere((gesture) => gesture.onSecondaryTapUp != null);
    contextGesture.onSecondaryTapUp!(TapUpDetails(
        globalPosition: tester.getCenter(titleFinder),
        kind: PointerDeviceKind.mouse));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消标记已通关'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();

    expect(await gameDirectory.exists(), isTrue, reason: '普通游戏本体不能作为通关备份目录删除');
    final remainingGame =
        await repository.getStoredGameByPath(gameDirectory.path);
    expect(remainingGame, isNotNull);
    expect(remainingGame!.isCleared, isFalse);

    const clearedGameTitle = 'Cobalt Island Sample';
    final clearedTitleFinder = find.text(clearedGameTitle);
    final clearedContextGesture = tester
        .widgetList<GestureDetector>(find.ancestor(
            of: clearedTitleFinder, matching: find.byType(GestureDetector)))
        .firstWhere((gesture) => gesture.onSecondaryTapUp != null);
    clearedContextGesture.onSecondaryTapUp!(TapUpDetails(
        globalPosition: tester.getCenter(clearedTitleFinder),
        kind: PointerDeviceKind.mouse));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消标记已通关'));
    await tester.pumpAndSettle();
    expect(find.textContaining('移回：'), findsOneWidget,
        reason: '通关路径的上级目录含 Backup 时仍应识别出整理目录');
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();

    final restoredPath =
        path.join(root, 'sorted', 'Unclassified', 'CobaltIsland');
    expect(await clearedGameDirectory.exists(), isFalse);
    expect(await Directory(restoredPath).exists(), isTrue);
    expect(await File(path.join(restoredPath, 'game.dat')).readAsString(),
        'fixture');
    final restoredGame = await repository.getStoredGameByPath(restoredPath);
    expect(restoredGame, isNotNull);
    expect(restoredGame!.isCleared, isFalse);

    final scanService = _RecordingSavePathService();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        gameRepositoryProvider.overrideWithValue(repository),
        sharedPreferencesProvider.overrideWithValue(settings),
        allSeriesProvider.overrideWith((ref) async => []),
        savePathServiceProvider.overrideWithValue(scanService),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme(),
        home: Scaffold(body: GameListWidget(games: [remainingGame])),
      ),
    ));
    await tester.pumpAndSettle();
    final ordinaryTitleFinder = find.text(gameTitle);
    final ordinaryContextGesture = tester
        .widgetList<GestureDetector>(find.ancestor(
            of: ordinaryTitleFinder, matching: find.byType(GestureDetector)))
        .firstWhere((gesture) => gesture.onSecondaryTapUp != null);
    ordinaryContextGesture.onSecondaryTapUp!(TapUpDetails(
        globalPosition: tester.getCenter(ordinaryTitleFinder),
        kind: PointerDeviceKind.mouse));
    await tester.pumpAndSettle();
    await tester.tap(find.text('增加游玩次数'));
    await tester.pumpAndSettle();
    expect(scanService.scannedPaths, [gameDirectory.path],
        reason: '普通路径位于 Backup 命名目录时仍允许手动扫描存档位置');
  }, skip: !Platform.isWindows);
}
