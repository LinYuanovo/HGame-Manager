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
import 'package:hgame_manager/core/services/folder_transfer_service.dart';
import 'package:hgame_manager/core/services/game_move_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _openClearMenu(WidgetTester tester, String title) async {
  final titleFinder = find.text(title);
  final contextGesture = tester
      .widgetList<GestureDetector>(find.ancestor(
          of: titleFinder, matching: find.byType(GestureDetector)))
      .firstWhere((gesture) => gesture.onSecondaryTapUp != null);
  contextGesture.onSecondaryTapUp!(TapUpDetails(
      globalPosition: tester.getCenter(titleFinder),
      kind: PointerDeviceKind.mouse));
  await tester.pumpAndSettle();
  await tester.tap(find.text('标记已通关'));
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('目标冲突或备份归属冲突时不改写另一游戏的通关备份', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final temporary =
        await Directory.systemTemp.createTemp('hgm-cleared-backup-owner-');
    final root = path.normalize(temporary.absolute.path);
    final systemTemp = path.normalize(Directory.systemTemp.absolute.path);
    if (!path.isWithin(systemTemp, root) ||
        !path.basename(root).startsWith('hgm-cleared-backup-owner-')) {
      throw StateError('验收数据必须位于本次创建的系统临时目录');
    }
    final library = Directory(path.join(root, 'library'));
    final otherSource = await Directory(path.join(library.path, 'other'))
        .create(recursive: true);
    final source = await Directory(path.join(library.path, 'source'))
        .create(recursive: true);
    final candidateData = await GameDataPaths.ensureDataDir(source.path);
    final candidateMetadata =
        File(path.join(candidateData.path, 'metadata.json'));
    await candidateMetadata.writeAsString(jsonEncode({'title': 'Owner B'}));
    final candidateSourceUrl =
        File(path.join(candidateData.path, 'source_url.txt'));
    const candidateSourceUrlContent = 'https://fixture.invalid/owner-b';
    await candidateSourceUrl.writeAsString(candidateSourceUrlContent);
    final candidateImages =
        await Directory(path.join(candidateData.path, 'images'))
            .create(recursive: true);
    await File(path.join(candidateImages.path, 'cover.png'))
        .writeAsString('owner-b-image');
    final clearedPath = path.join(root, 'cleared');
    final backupPath = path.join(clearedPath, 'Backup', 'Shared Title');
    final otherBackup = Directory(backupPath);
    await GameDataPaths.ensureDataDir(otherBackup.path);
    final originalMetadata =
        File(GameDataPaths.metadataFile(otherBackup.path).path);
    await originalMetadata.writeAsString(jsonEncode({'title': 'Owner A'}));
    final originalSourceUrl =
        File(GameDataPaths.sourceUrlFile(otherBackup.path).path);
    const originalSourceUrlContent = 'https://fixture.invalid/owner-a';
    await originalSourceUrl.writeAsString('https://fixture.invalid/owner-a');
    final originalImage = File(path.join(
        (await GameDataPaths.ensureImagesDir(otherBackup.path)).path,
        'cover.png'));
    await originalImage.writeAsString('owner-a-image');
    final conflictingTarget = await Directory(path.join(clearedPath, 'source'))
        .create(recursive: true);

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
    await settings.setString(
        'cleared_paths', jsonEncode({library.path: clearedPath}));
    final owner = Game(
      path: otherSource.path,
      title: 'Shared Title',
      isCleared: true,
      clearedBackupPath: backupPath,
    );
    final ownerId = await repository.insertGame(owner);
    final candidate = Game(
      path: source.path,
      title: 'Shared Title',
    );
    final candidateId = await repository.insertGame(candidate);
    addTearDown(() async {
      await database.close();
      await settings.flush();
      AppSettings.invalidateCache();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    final screenshotKey = GlobalKey();
    Future<void> pumpPage() => tester.pumpWidget(RepaintBoundary(
          key: screenshotKey,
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
              theme: AppTheme.darkTheme(),
              home: Scaffold(
                  body: GameListWidget(
                      games: [candidate.copyWith(id: candidateId)])),
            ),
          ),
        ));
    Future<void> capture(String environmentKey) async {
      final screenshot = Platform.environment[environmentKey];
      if (screenshot == null || screenshot.isEmpty) return;
      final boundary = screenshotKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(screenshot).writeAsBytes(bytes!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    }

    await pumpPage();
    await tester.pumpAndSettle();

    await _openClearMenu(tester, 'Shared Title');
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(await conflictingTarget.exists(), isTrue);
    expect(await source.exists(), isTrue);
    expect(await originalMetadata.readAsString(),
        jsonEncode({'title': 'Owner A'}));
    expect(await originalSourceUrl.readAsString(), originalSourceUrlContent);
    expect(await originalImage.readAsString(), 'owner-a-image');
    expect((await repository.getStoredGameByPath(source.path))!.isCleared,
        isFalse);

    await conflictingTarget.delete(recursive: true);
    await pumpPage();
    await tester.pumpAndSettle();
    await _openClearMenu(tester, 'Shared Title');
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    await capture('HGM_CLEARED_LIFECYCLE_AFTER');
    expect(await source.exists(), isTrue);
    expect(await Directory(path.join(clearedPath, 'source')).exists(), isFalse);
    expect(await originalMetadata.readAsString(),
        jsonEncode({'title': 'Owner A'}));
    expect(await originalSourceUrl.readAsString(), originalSourceUrlContent);
    expect(await originalImage.readAsString(), 'owner-a-image');
    expect((await repository.getStoredGameByPath(source.path))!.isCleared,
        isFalse);
    expect(
        (await repository.getStoredGameByPath(otherSource.path))!.id, ownerId);
  }, skip: !Platform.isWindows);

  testWidgets('搬运失败清理本次备份，重试只保留更新后的图片', (tester) async {
    final temporary =
        await Directory.systemTemp.createTemp('hgm-cleared-backup-retry-');
    final root = path.normalize(temporary.absolute.path);
    final systemTemp = path.normalize(Directory.systemTemp.absolute.path);
    if (!path.isWithin(systemTemp, root) ||
        !path.basename(root).startsWith('hgm-cleared-backup-retry-')) {
      throw StateError('验收数据必须位于本次创建的系统临时目录');
    }
    final library = Directory(path.join(root, 'library'));
    final source = await Directory(path.join(library.path, 'Retry Game'))
        .create(recursive: true);
    final images = await GameDataPaths.ensureImagesDir(source.path);
    final staleImage = File(path.join(images.path, 'stale.png'));
    await staleImage.writeAsString('stale-image');
    final metadata = GameDataPaths.metadataFile(source.path);
    await metadata.parent.create(recursive: true);
    await metadata.writeAsString(jsonEncode({'title': 'First attempt'}));
    final clearedPath = path.join(root, 'cleared');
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
    await settings.setString(
        'cleared_paths', jsonEncode({library.path: clearedPath}));
    final game = Game(path: source.path, title: 'Retry Game');
    final gameId = await repository.insertGame(game);
    final backupPath = path.join(clearedPath, 'Backup', 'Retry Game');
    var failAfterCopy = true;
    final moveService = GameMoveService(
      gameRepository: repository,
      transfer: FolderTransferService(
        forceCopy: true,
        retryDelays: const [],
        onAfterCopy: (_) async {
          if (failAfterCopy) {
            failAfterCopy = false;
            throw StateError('fixture copy failure');
          }
        },
      ),
    );
    addTearDown(() async {
      await database.close();
      await settings.flush();
      AppSettings.invalidateCache();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    await tester.pumpWidget(ProviderScope(
      overrides: [
        gameRepositoryProvider.overrideWithValue(repository),
        gameMoveServiceProvider.overrideWithValue(moveService),
        sharedPreferencesProvider.overrideWithValue(settings),
        allSeriesProvider.overrideWith((ref) async => []),
        clearedMetadataBackupServiceProvider.overrideWithValue(
            ClearedMetadataBackupService(
                backupDirectory: path.join(root, 'metadata-backups'))),
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme(),
        home:
            Scaffold(body: GameListWidget(games: [game.copyWith(id: gameId)])),
      ),
    ));
    await tester.pumpAndSettle();
    await _openClearMenu(tester, 'Retry Game');
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();

    expect(await Directory(backupPath).exists(), isFalse);
    expect(await source.exists(), isTrue);
    final afterFailure = await repository.getStoredGameByPath(source.path);
    expect(afterFailure!.isCleared, isFalse);
    expect(afterFailure.clearedBackupPath, isNull);

    await staleImage.delete();
    await File(path.join(images.path, 'fresh.png'))
        .writeAsString('fresh-image');
    await metadata.writeAsString(jsonEncode({'title': 'Second attempt'}));
    await _openClearMenu(tester, 'Retry Game');
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();

    final targetPath = path.join(clearedPath, 'Retry Game');
    final clearedGame = await repository.getStoredGameByPath(targetPath);
    expect(clearedGame, isNotNull);
    expect(clearedGame!.isCleared, isTrue);
    expect(clearedGame.clearedBackupPath, backupPath);
    final finalImages = await Directory(path.join(
      backupPath,
      GameDataPaths.dataDirName,
      GameDataPaths.imagesDirName,
    )).list().toList();
    expect(
        finalImages.map((entity) => path.basename(entity.path)), ['fresh.png']);
    expect(
        jsonDecode(await GameDataPaths.metadataFile(backupPath).readAsString()),
        {'title': 'Second attempt'});
  }, skip: !Platform.isWindows);
}
