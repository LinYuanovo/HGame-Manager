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
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:hgame_manager/ui/pages/games/game_detail_page.dart';
import 'package:hgame_manager/ui/pages/played/cleared_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 150 && !condition(); attempt++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(condition(), isTrue);
}

Future<void> _captureResult(
    GlobalKey screen, WidgetTester tester, String environmentKey) async {
  final output = Platform.environment[environmentKey];
  if (output == null || output.isEmpty) return;
  await tester.pump(const Duration(milliseconds: 420));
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> runScenario(WidgetTester tester, {required bool legacy}) async {
    await tester.binding.setSurfaceSize(const Size(1100, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final temp = await Directory.systemTemp.createTemp('hgm-cleared-relocate-');
    final root = path.normalize(temp.absolute.path);
    final systemTemp = path.normalize(Directory.systemTemp.absolute.path);
    if (!path.isWithin(systemTemp, root) ||
        !path.basename(root).startsWith('hgm-cleared-relocate-')) {
      throw StateError('验收数据必须位于本次创建的系统临时目录');
    }
    addTearDown(() => temp.delete(recursive: true));
    AppPaths.overrideRootDirForTesting(root);
    addTearDown(() => AppPaths.overrideRootDirForTesting(null));

    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(database.close);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final settings =
        await AppSettings.loadFromFileForTest(await AppPaths.settingsFile);
    addTearDown(() async {
      await settings.flush();
      AppSettings.invalidateCache();
    });

    const title = 'Silver Harbor';
    final library = path.join(root, 'library');
    final sorted = path.join(root, 'sorted');
    final cleared =
        legacy ? path.join(sorted, 'Cleared') : path.join(root, 'cleared');
    final original = path.join(cleared, 'original');
    final recovered = path.join(root, 'recovered');
    final backup = path.join(cleared, 'Backup', title);
    String coverAt(String folder, String name) =>
        path.join(GameDataPaths.imagesDir(folder).path, name);

    await settings.setString('library_path', library);
    if (legacy) {
      await settings.setString('sorted_path', sorted);
    } else {
      await settings.setString('cleared_paths', jsonEncode({library: cleared}));
    }
    await settings.setString('game_list_view_mode', 'list');
    await settings.setBool('guide_window_hotkeys_enabled', false);

    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAGAAAABACAIAAABqVuVZAAAAmElEQVR4nO3QMQHAIADAMJhZfPBgewqgBpK3X+faZ3D3PRoGNYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwaLz9OGYB8H6wmcwAAAAASUVORK5CYII=');
    final originalCover = coverAt(original, 'manual_local.png');
    final backupCover = coverAt(backup, 'manual_archive.png');
    await GameDataPaths.ensureImagesDir(original);
    await GameDataPaths.ensureImagesDir(backup);
    await File(originalCover).writeAsBytes(png);
    await File(backupCover).writeAsBytes(png);
    final originalLauncher = path.join(original, 'game.exe');
    final originalSave = path.join(original, 'saves');
    await File(originalLauncher).writeAsString('fixture launcher');
    await Directory(originalSave).create();
    await GameDataPaths.metadataFile(original).writeAsString(jsonEncode({
      'title': title,
      'game_launcher': originalLauncher,
      'save_path': originalSave,
    }));
    const backupData = '{"title":"Silver Harbor","intro":"独立备份中的简介"}';
    await GameDataPaths.metadataFile(backup).writeAsString(backupData);

    final gameId = await repository.insertGame(Game(
      title: title,
      path: original,
      isCleared: true,
      clearedBackupPath: legacy ? null : backup,
      gameLauncher: originalLauncher,
      savePath: originalSave,
      isFavorite: true,
      isPlayed: true,
      playCount: 3,
      playDuration: 180,
      rating: 4.5,
      review: '虚构的通关评论',
    ));
    await repository.addGameImage(gameId, originalCover, 0);
    final imageId = (await repository.getGameImages(gameId)).single.id;
    await Directory(original).rename(recovered);
    final before = (await repository.getStoredGameByPath(original))!;

    final screen = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: screen,
      child: ProviderScope(
        overrides: [
          gameRepositoryProvider.overrideWithValue(repository),
          tagRepositoryProvider
              .overrideWithValue(TagRepository(database: database)),
          sharedPreferencesProvider.overrideWithValue(settings),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme(),
          home: const Scaffold(body: ClearedPage()),
        ),
      ),
    ));

    final row = find.descendant(
        of: find.byWidgetPredicate((widget) {
          final key = widget.key;
          return key is ValueKey && key.value == gameId;
        }),
        matching: find.text(title));
    final detail = find.byType(GameDetailDialog);
    final backupBadge = find.text('仅备份');
    final success = find.text('游戏文件夹已重新关联');
    final failure = find.textContaining('重新定位失败');
    final menuAction = find.text('重新定位');
    final destination = find.byKey(const ValueKey('game-path-destination'));

    Future<void> submit(String target, {bool captureMenu = false}) async {
      await tester.tap(row,
          buttons: kSecondaryMouseButton, kind: ui.PointerDeviceKind.mouse);
      await _waitFor(
          tester,
          () =>
              menuAction.hitTestable().evaluate().isNotEmpty ||
              find.text('移动文件夹').hitTestable().evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      if (captureMenu) {
        await _captureResult(screen, tester, 'HGM_CLEARED_RELOCATE_RESULT');
      }
      expect(await repository.getStoredGamePath(gameId), original,
          reason: '查看通关列表不能把本体路径改成备份目录');
      expect(menuAction, findsOneWidget);
      await tester.tap(menuAction);
      await _waitFor(
          tester, () => destination.hitTestable().evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('当前记录：$original'), findsOneWidget);
      await tester.enterText(destination, target);
      await tester.tap(find.text('确认关联'));
    }

    Future<void> expectBackupUntouched() async {
      expect(
          await GameDataPaths.metadataFile(backup).readAsString(), backupData);
      expect(await File(backupCover).readAsBytes(), png);
      expect(await repository.getStoredGameByPath(backup), isNull);
    }

    await _waitFor(tester, () => backupBadge.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
    final displayed =
        tester.widget<GameListWidget>(find.byType(GameListWidget));
    final ownerDisplay =
        displayed.games.singleWhere((game) => game.id == gameId);
    expect(ownerDisplay.path, legacy ? original : backup);
    expect(ownerDisplay.pathMissing, legacy);
    expect(ownerDisplay.images.single.imagePath, backupCover);
    if (legacy) {
      expect(displayed.games.singleWhere((game) => game.path == backup).id,
          isNull);
    } else {
      expect(
          displayed.games.where((game) => game.path == backup), hasLength(1));
    }

    final stored = (await repository.getStoredGameByPath(original))!;
    expect(stored.clearedBackupPath, legacy ? isNull : backup);
    await submit(backup, captureMenu: !legacy);
    await _waitFor(tester,
        () => failure.evaluate().isNotEmpty || success.evaluate().isNotEmpty);
    if (legacy) {
      await _captureResult(screen, tester, 'HGM_LEGACY_RELOCATE_RESULT');
    }
    expect(failure, findsOneWidget, reason: '独立备份不能关联为游戏本体');
    expect(success, findsNothing);
    expect((await repository.getStoredGameByPath(original))?.toMap(),
        before.toMap());
    expect((await repository.getGameImages(gameId)).single.imagePath,
        originalCover);
    await expectBackupUntouched();

    await _waitFor(tester, () => failure.evaluate().isEmpty);
    await submit(recovered);
    await _waitFor(tester, () => success.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    final saved = (await repository.getStoredGameByPath(recovered))!;
    final recoveredLauncher = path.join(recovered, 'game.exe');
    final recoveredSave = path.join(recovered, 'saves');
    final recoveredCover = coverAt(recovered, 'manual_local.png');
    expect(saved.toMap(), {
      ...before.toMap(),
      'path': recovered,
      'game_launcher': recoveredLauncher,
      'save_path': recoveredSave,
    });
    expect(saved.images.single.id, imageId);
    expect(saved.images.single.imagePath, recoveredCover);
    expect(await File(recoveredCover).readAsBytes(), png);
    expect(await File(recoveredLauncher).readAsString(), 'fixture launcher');
    expect(await Directory(recoveredSave).exists(), isTrue);
    final metadata =
        jsonDecode(await GameDataPaths.metadataFile(recovered).readAsString());
    expect(metadata['game_launcher'], recoveredLauncher);
    expect(metadata['save_path'], recoveredSave);
    expect(await Directory(original).exists(), isFalse);
    expect(await repository.getStoredGameByPath(original), isNull);
    await expectBackupUntouched();

    await _waitFor(tester, () {
      final list = find.byType(GameListWidget);
      if (list.evaluate().length != 1) return false;
      final games = tester.widget<GameListWidget>(list).games;
      return games.any((game) => game.id == gameId && game.path == recovered) &&
          (legacy
              ? games.any((game) => game.id == null && game.path == backup)
              : games.every((game) => game.path != backup));
    });
    expect(backupBadge, legacy ? findsOneWidget : findsNothing);
    await tester.tap(row);
    await _waitFor(tester, () => detail.evaluate().isNotEmpty);
    expect(tester.widget<GameDetailDialog>(detail).game.path, recovered);
    expect(tester.widget<GameDetailDialog>(detail).game.images.single.imagePath,
        recoveredCover);
    Navigator.of(tester.element(detail)).pop();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  testWidgets('失效通关记录拒绝关联独立备份，关联本体后保留历史和备份',
      (tester) => runScenario(tester, legacy: false),
      skip: !Platform.isWindows);
  testWidgets(
      '失效通关记录拒绝关联未登记的旧版通关备份目录', (tester) => runScenario(tester, legacy: true),
      skip: !Platform.isWindows);
}
