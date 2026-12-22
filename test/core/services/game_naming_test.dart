import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/models/scrape_review_item.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/services/game_move_service.dart';
import 'package:hgame_manager/core/services/game_batch_delete_service.dart';
import 'package:hgame_manager/core/services/cleared_metadata_backup_service.dart';
import 'package:hgame_manager/core/services/folder_rename_service.dart';
import 'package:hgame_manager/core/services/game_scanner_service.dart';
import 'package:hgame_manager/core/services/game_tag_edit_service.dart';
import 'package:hgame_manager/core/services/scrape_review_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:hgame_manager/scraper/parse_utils.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  late Database database;
  late GameRepository repository;
  late AppSettings settings;
  late ScrapeReviewService review;
  const configs = ScrapeModeConfigs(configs: {});

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('hgm_naming_');
    database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    repository = GameRepository(database: database);
    review = ScrapeReviewService(
        repository: repository,
        tagRepository: TagRepository(database: database));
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
        !path.basename(resolved).startsWith('hgm_naming_'))
      throw StateError('测试目录越界');
    await temporary.delete(recursive: true);
  });

  Future<Game> createGame([String name = 'original']) async {
    final folder = path.join(temporary.path, name);
    await GameDataPaths.ensureDataDir(folder);
    final image = path.join(
        (await GameDataPaths.ensureImagesDir(folder)).path, 'cover.png');
    await File(image).writeAsBytes([1, 2, 3]);
    await File(path.join(folder, 'game.exe')).writeAsString('测试程序');
    final intro = '[图片:$image]';
    await GameDataPaths.metadataFile(folder).writeAsString(jsonEncode({
      'title': '原名称',
      'intro': intro,
      'tags': <String>[],
      'intro_html': '<img src="$image">',
    }));
    final game = Game(
        path: folder,
        title: '原名称',
        intro: intro,
        gameLauncher: path.join(folder, 'game.exe'),
        launcherLocked: true,
        savePath: path.join(folder, 'saves'),
        guide: intro,
        isFavorite: true,
        rating: 4.5,
        playCount: 3,
        playDuration: 120);
    final id = await repository.insertGame(game);
    await database.update(
        'games', {'added_time': DateTime(2000).toIso8601String()},
        where: 'id = ?', whereArgs: [id]);
    await repository
        .setGameImages(id, [GameImage(gameId: id, imagePath: image)]);
    return (await repository.getGameById(id))!;
  }

  for (final mode in ScrapeMode.values) {
    test('${mode.label}手动名称跨重刮和扫描保留，可恢复抓取名称', () async {
      var game = await createGame();
      final item = ScrapeReviewItem(
          game: game,
          mode: mode,
          candidate: GameInfo(
              title: '论坛名称 v2.0',
              version: '2.0',
              sourceUrl: 'https://example.test/game'))
        ..editTitle('自己的名称 v1.0')
        ..decision = ScrapeReviewDecision.keep;
      await review.apply(item, configs);
      game = (await repository.getGameById(game.id!))!;
      expect(game.title, '自己的名称 v1.0');
      expect(game.customTitle, game.title);
      expect(game.scrapedTitle, '论坛名称');
      final next = ScrapeReviewItem(
          game: game,
          mode: mode,
          candidate: GameInfo(
              title: '更新后的论坛名称', sourceUrl: 'https://example.test/game'))
        ..decision = ScrapeReviewDecision.keep;
      await review.apply(next, configs);
      await GameScannerService(gameRepository: repository)
          .scanGameLibrary(temporary.path);
      game = (await repository.getGameById(game.id!))!;
      expect(game.title, '自己的名称 v1.0');
      expect(game.isFavorite, isTrue);
      expect(game.playDuration, 120);
      final restore = ScrapeReviewItem(
          game: game,
          mode: mode,
          candidate: GameInfo(
              title: '恢复后的抓取名称', sourceUrl: 'https://example.test/game'))
        ..restoreTitle()
        ..decision = ScrapeReviewDecision.keep;
      await review.apply(restore, configs);
      final saved = (await repository.getGameById(game.id!))!;
      expect(saved.title, '恢复后的抓取名称');
      expect(saved.customTitle, isNull);
      final metadata = jsonDecode(
          await GameDataPaths.metadataFile(game.path).readAsString());
      expect(metadata['title'], saved.title);
      expect(metadata['custom_title'], isNull);
    });
  }

  test('同步改名在一次提交中维护名称、图片、启动器、存档和正文引用', () async {
    final game = await createGame();
    final newPath = path.join(temporary.path, 'renamed');
    final updated = await GameTagEditService(repository: repository).saveTags(
        game.copyWith(
            title: '手动名', customTitle: '手动名', scrapedTitle: game.title),
        [],
        destinationPath: newPath);
    expect(await Directory(game.path).exists(), isFalse);
    expect(await File(path.join(newPath, 'game.exe')).exists(), isTrue);
    expect(updated.id, game.id);
    expect(updated.path, newPath);
    expect(updated.title, '手动名');
    expect(updated.gameLauncher, path.join(newPath, 'game.exe'));
    expect(updated.savePath, path.join(newPath, 'saves'));
    expect(updated.images.single.imagePath, startsWith(newPath));
    expect(updated.intro, contains(newPath));
    expect(updated.guide, contains(newPath));
    expect(updated.rating, 4.5);
    expect(updated.playDuration, 120);
    final metadata = await GameDataPaths.metadataFile(newPath).readAsString();
    expect(jsonDecode(metadata)['intro_html'], contains(newPath));
    expect(jsonDecode(metadata)['custom_title'], '手动名');
  });

  test('同步改名和重新定位只重写本目录引用，不改同名前缀的相邻目录', () async {
    final game = await createGame();
    final local = game.images.single.imagePath;
    final sibling = path.join('${game.path}-extra', 'external.png');
    final content = '[图片:$local]\n[图片:$sibling]';
    final renamed = path.join(temporary.path, 'renamed');
    final edited = await GameTagEditService(repository: repository).saveTags(
        game.copyWith(intro: content, guide: content), [],
        metadataChanges: {'intro': content, 'guide': content},
        destinationPath: renamed);
    expect(
        edited.intro, '[图片:${edited.images.single.imagePath}]\n[图片:$sibling]');
    expect(
        jsonDecode(
            await GameDataPaths.metadataFile(renamed).readAsString())['guide'],
        edited.intro);
    await Directory(renamed).rename(game.path);
    await GameMoveService(gameRepository: repository)
        .relocateGame(gameId: game.id!, oldPath: renamed, newPath: game.path);
    expect((await repository.getStoredGameByPath(game.path))!.guide, content);
  });

  test('通关列表保留手动名称中的版本号和自动名，两个版本不会被当成同一条', () async {
    final clearedPath = path.join(temporary.path, 'cleared-games');
    await settings.setString(
        'cleared_paths', jsonEncode({temporary.path: clearedPath}));
    const source = 'https://example.test/shared';
    final editions = <int, String>{};
    for (final version in ['1', '2']) {
      final game =
          await createGame(path.join('cleared-games', 'edition$version'));
      final name = '典藏 v$version';
      await GameTagEditService(repository: repository).saveTags(
          game.copyWith(
              title: name,
              customTitle: name,
              scrapedTitle: '自动名',
              sourceUrl: source),
          [],
          metadataChanges: {'source_url': source});
      await repository.updateClearedStatus(game.id!, true);
      if (version == '2') {
        await database.update('games', {'play_count': 99},
            where: 'id = ?', whereArgs: [game.id]);
      }
      editions[game.id!] = game.path;
    }
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(settings),
      gameRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);
    final cleared = await container.read(clearedGamesProvider.future);
    expect(
        cleared.map((game) => game.title), unorderedEquals(['典藏 v1', '典藏 v2']));
    expect(
        cleared.every((game) =>
            game.title == game.customTitle && game.scrapedTitle == '自动名'),
        isTrue);
    for (final edition in editions.entries) {
      expect(await repository.getStoredGamePath(edition.key), edition.value);
    }
  });

  test('读取通关列表不改绑相似目录，并保留相同显示名的不同记录', () async {
    final libraryRoot = path.join(temporary.path, 'library');
    final clearedRoot = path.join(temporary.path, 'cleared-library');
    final originalPath = path.join(libraryRoot, 'SampleChronicle');
    final similarPath = path.join(clearedRoot, 'SampleChronicle Deluxe');
    await Directory(originalPath).create(recursive: true);
    await Directory(similarPath).create(recursive: true);
    final originalMetadata = GameDataPaths.metadataFile(originalPath);
    final similarMetadata = GameDataPaths.metadataFile(similarPath);
    await originalMetadata.parent.create(recursive: true);
    await similarMetadata.parent.create(recursive: true);
    await originalMetadata.writeAsString('{"title":"SampleChronicle"}');
    await similarMetadata.writeAsString('{"title":"SampleChronicle Deluxe"}');
    final legacyClearedPath =
        path.join(temporary.path, 'old-library', 'Cleared', 'LegacyGame');
    await Directory(legacyClearedPath).create(recursive: true);
    await settings.setString(
        'cleared_paths', jsonEncode({libraryRoot: clearedRoot}));

    final original = Game(
      path: originalPath,
      title: 'SampleChronicle',
      playCount: 4,
    );
    final originalId = await repository.insertGame(original);
    final legacyId = await repository.insertGame(Game(
      path: legacyClearedPath,
      title: 'LegacyGame',
    ));
    final firstEditionId = await repository.insertGame(Game(
      path: path.join(clearedRoot, 'edition-one'),
      title: 'Shared display title',
      customTitle: 'Shared display title',
      isCleared: true,
    ));
    final secondEditionId = await repository.insertGame(Game(
      path: path.join(clearedRoot, 'edition-two'),
      title: 'Shared display title',
      customTitle: 'Shared display title',
      isCleared: true,
    ));
    final firstEditionDir =
        await Directory(path.join(clearedRoot, 'edition-one')).create();
    final secondEditionDir =
        await Directory(path.join(clearedRoot, 'edition-two')).create();
    final beforeRows = await database.query('games', orderBy: 'id');
    await settings.flush();
    Future<Map<String, String>> snapshotTree(Directory root) async {
      final entries = <String, String>{};
      await for (final entity
          in root.list(recursive: true, followLinks: false)) {
        final relativePath = path.relative(entity.path, from: root.path);
        entries[relativePath] = entity is File
            ? 'file:${base64Encode(await entity.readAsBytes())}'
            : 'directory';
      }
      return entries;
    }

    final filesystemBefore = await snapshotTree(Directory(temporary.path));
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(settings),
      gameRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);

    final firstRead = await container.read(clearedGamesProvider.future);
    container.invalidate(clearedGamesProvider);
    final secondRead = await container.read(clearedGamesProvider.future);

    expect(await repository.getStoredGamePath(originalId), originalPath);
    expect(await database.query('games', orderBy: 'id'), beforeRows);
    expect((await repository.getGameById(legacyId))?.isCleared, isFalse);
    expect(await snapshotTree(Directory(temporary.path)), filesystemBefore);
    expect(firstRead.map((game) => game.id), isNot(contains(originalId)));
    expect(secondRead.map((game) => game.id), isNot(contains(originalId)));
    expect(firstRead.map((game) => game.id),
        containsAll([firstEditionId, secondEditionId]));
    expect(secondRead.map((game) => game.id),
        containsAll([firstEditionId, secondEditionId]));
    expect(await Directory(originalPath).exists(), isTrue);
    expect(await Directory(similarPath).exists(), isTrue);
    expect(await firstEditionDir.exists(), isTrue);
    expect(await secondEditionDir.exists(), isTrue);
  });

  test('备份按登记归属展示，未登记备份不继承同名游戏 ID', () async {
    final libraryRoot = path.join(temporary.path, 'library');
    final clearedRoot = path.join(libraryRoot, 'Cleared');
    final backupPath = path.join(clearedRoot, 'Backup', 'RegisteredArchive');
    final unregisteredBackupPath =
        path.join(clearedRoot, 'Backup', 'SampleChronicle');
    for (final backup in [backupPath, unregisteredBackupPath]) {
      final metadata = GameDataPaths.metadataFile(backup);
      await metadata.parent.create(recursive: true);
      await metadata.writeAsString(jsonEncode({
        'title':
            backup == backupPath ? 'SampleChronicle' : path.basename(backup),
      }));
    }
    await settings.setString(
        'cleared_paths', jsonEncode({libraryRoot: clearedRoot}));

    final ambiguous = Game(
      path: path.join(clearedRoot, 'missing-a'),
      title: 'SampleChronicle',
      isCleared: true,
    );
    final ambiguousId = await repository.insertGame(ambiguous);
    final backupOwner = Game(
      path: path.join(clearedRoot, 'missing-b'),
      title: 'SampleChronicle',
      isCleared: true,
      clearedBackupPath: backupPath,
    );
    final backupOwnerId = await repository.insertGame(backupOwner);
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(settings),
      gameRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);

    final games = await container.read(clearedGamesProvider.future);
    final backupDisplay = games.where((game) => game.path == backupPath);
    expect(backupDisplay, hasLength(1));
    expect(backupDisplay.single.id, backupOwnerId);
    expect(backupDisplay.single.id, isNot(ambiguousId));
    expect(games.singleWhere((game) => game.id == ambiguousId).path,
        ambiguous.path);
    final unregisteredDisplay =
        games.singleWhere((game) => game.path == unregisteredBackupPath);
    expect(unregisteredDisplay.id, isNull);
    await expectLater(
        GameTagEditService(repository: repository).saveTags(
            ambiguous.copyWith(id: ambiguousId, path: unregisteredBackupPath),
            []),
        throwsA(isA<UnverifiedBackupException>()));

    final delete = await GameBatchDeleteService(
      repository: repository,
      metadataBackups: ClearedMetadataBackupService(
        backupDirectory: path.join(temporary.path, 'metadata-backups'),
      ),
      addToBlacklist: (_) async => true,
    ).deleteFolder(
      unregisteredDisplay,
      preserveClearedImages: (_) async => fail('无 ID 展示项不能进入删除流程'),
    );
    expect(delete.succeeded, isFalse);
    expect(await Directory(unregisteredBackupPath).exists(), isTrue);
    expect(await repository.getStoredGamePath(ambiguousId), ambiguous.path);
    expect(await repository.getStoredGamePath(backupOwnerId), backupOwner.path);
  });

  test('Windows 仅修改文件夹大小写时，预览、批量改名和详情改名一致', () async {
    final game = await createGame('MixedCase');
    final target = path.join(temporary.path, 'MIXEDCASE');
    final rename = FolderRenameService(gameRepository: repository);
    await GameTagEditService(repository: repository).saveTags(
        game.copyWith(title: 'MIXEDCASE', customTitle: 'MIXEDCASE'), []);
    expect(await rename.countRenamableGames(), 1);
    expect(await rename.renameAllGameFolders(), 1);
    final renamed = (await repository.getGameById(game.id!))!;
    expect(renamed.path, target);
    await GameTagEditService(repository: repository).saveTags(
        renamed.copyWith(title: 'MixedCase', customTitle: 'MixedCase'), [],
        destinationPath: game.path);
    expect(
        await temporary
            .list()
            .map((entry) => path.basename(entry.path))
            .toList(),
        contains('MixedCase'));
    expect((await repository.getGameById(game.id!))!.path, game.path);
    expect(await File(path.join(game.path, 'game.exe')).readAsString(), '测试程序');
  }, skip: !Platform.isWindows);

  test('版本只变化时保存并按规则重命名文件夹', () async {
    final game = await createGame();
    final edited = game.copyWith(version: 'V2.0');
    final rename = FolderRenameService(gameRepository: repository);
    final name = await rename.buildNewFolderName(edited);
    final destination = path.join(temporary.path, name!);

    final result = await GameTagEditService(repository: repository).saveDetails(
        previous: game,
        edited: edited,
        tags: edited.tags,
        metadataChanges: const {'version': 'V2.0'},
        destinationPath: destination,
        sourceUrl: edited.sourceUrl,
        missingOriginalPath: null);

    expect(result.saved.path, destination);
    expect(await Directory(destination).exists(), isTrue);
    expect((await repository.getGameById(game.id!))?.version, 'V2.0');
    expect(
        jsonDecode(await GameDataPaths.metadataFile(destination)
            .readAsString())['version'],
        'V2.0');
  }, skip: !Platform.isWindows);

  test('清空版本号保存并重命名后同步清理元数据且重扫不带回旧值', () async {
    final game = await createGame();
    final withVersion = game.copyWith(version: 'V2.0');
    final rename = FolderRenameService(gameRepository: repository);
    final withVersionPath = path.join(
        temporary.path, (await rename.buildNewFolderName(withVersion))!);
    final savedWithVersion =
        (await GameTagEditService(repository: repository).saveDetails(
      previous: game,
      edited: withVersion,
      tags: withVersion.tags,
      metadataChanges: const {'version': 'V2.0'},
      destinationPath: withVersionPath,
      sourceUrl: withVersion.sourceUrl,
      missingOriginalPath: null,
    ))
            .saved;

    final cleared = savedWithVersion.copyWith(version: null);
    final clearedPath =
        path.join(temporary.path, (await rename.buildNewFolderName(cleared))!);
    final clearedResult =
        await GameTagEditService(repository: repository).saveDetails(
      previous: savedWithVersion,
      edited: cleared,
      tags: cleared.tags,
      metadataChanges: const {'version': null},
      destinationPath: clearedPath,
      sourceUrl: cleared.sourceUrl,
      missingOriginalPath: null,
    );

    expect(clearedResult.saved.path, clearedPath);
    expect(clearedResult.saved.version, isNull);
    expect(await Directory(clearedPath).exists(), isTrue);
    expect(
        jsonDecode(await GameDataPaths.metadataFile(clearedPath)
            .readAsString())['version'],
        isNull);

    await GameScannerService(gameRepository: repository)
        .scanGameLibrary(temporary.path);
    expect((await repository.getGameById(game.id!))?.version, isNull);
  }, skip: !Platform.isWindows);

  test('重新添加已有元数据的目录时保留手动名称', () async {
    final game = await createGame();
    await GameTagEditService(repository: repository).saveTags(
        game.copyWith(
            title: '保留的手动名', customTitle: '保留的手动名', scrapedTitle: game.title),
        []);
    await database.delete('games', where: 'id = ?', whereArgs: [game.id]);
    final item = ScrapeReviewItem(
        game: Game(path: game.path),
        mode: ScrapeMode.singleAdd,
        candidate:
            GameInfo(title: '重新抓取标题', sourceUrl: 'https://example.test/game'))
      ..decision = ScrapeReviewDecision.keep;
    await review.apply(item, configs);
    expect(item.game.title, '保留的手动名');
    expect(item.game.scrapedTitle, '重新抓取标题');
  });

  test('关联备份改名不会把本体记录指向备份，并同步备份资料', () async {
    final game = await createGame();
    final backup = await createGame('backup');
    final previous =
        game.copyWith(isCleared: true, clearedBackupPath: backup.path);
    await repository.updateClearedStatus(game.id!, true,
        clearedBackupPath: backup.path);
    final updated = await GameTagEditService(repository: repository).saveTags(
        previous.copyWith(
            title: '新名称', customTitle: '新名称', scrapedTitle: game.title),
        []);
    await FolderRenameService(gameRepository: repository)
        .syncRelatedBackupName(previous, updated);
    final main = (await repository.getGameById(game.id!))!;
    final movedBackup = (await repository.getGameById(backup.id!))!;
    expect(main.path, game.path);
    expect(main.clearedBackupPath, movedBackup.path);
    expect(path.basename(movedBackup.path), '新名称');
    expect(movedBackup.customTitle, '新名称');
    expect(
        jsonDecode(await GameDataPaths.metadataFile(movedBackup.path)
            .readAsString())['title'],
        '新名称');
  });

  test('备份文件夹名已正确时仍同步备份记录和元数据', () async {
    final game = await createGame();
    final backup = await createGame('新名称');
    await repository.updateClearedStatus(game.id!, true,
        clearedBackupPath: backup.path);
    final previous = (await repository.getGameById(game.id!))!;
    final saved = await GameTagEditService(repository: repository)
        .saveTags(previous.copyWith(title: '新名称', customTitle: '新名称'), []);
    await FolderRenameService(gameRepository: repository)
        .syncRelatedBackupName(previous, saved);
    expect((await repository.getGameById(backup.id!))!.customTitle, '新名称');
    expect(
        jsonDecode(await GameDataPaths.metadataFile(backup.path)
            .readAsString())['title'],
        '新名称');
  });

  test('旧通关备份按元数据确认身份后，改名登记新的备份路径', () async {
    final game = await createGame(path.join('Cleared', '本体'));
    final backup =
        await createGame(path.join('Cleared', 'Backup', game.title!));
    await repository.deleteGame(backup.id!);
    await repository.updateClearedStatus(game.id!, true);
    final previous = (await repository.getGameById(game.id!))!;
    final saved = await GameTagEditService(repository: repository)
        .saveTags(previous.copyWith(title: '新名称', customTitle: '新名称'), []);
    await FolderRenameService(gameRepository: repository)
        .syncRelatedBackupName(previous, saved);
    final target = path.join(path.dirname(backup.path), '新名称');
    expect(await Directory(target).exists(), isTrue);
    expect((await repository.getGameById(game.id!))!.clearedBackupPath, target);
  });

  test('相似名称仅用于展示，不能改写或删除其他游戏的备份', () async {
    final local = await createGame(path.join('Cleared', '本体'));
    final backup = await createGame(path.join('Cleared', 'Backup', '原名称特别版'));
    await repository.deleteGame(backup.id!);
    await repository.updateClearedStatus(local.id!, true);
    final owner = (await repository.getGameById(local.id!))!;
    final metadata = GameDataPaths.metadataFile(backup.path);
    await metadata.writeAsString(jsonEncode({'title': '原名称特别版'}));
    final service = FolderRenameService(gameRepository: repository);
    final updated = owner.copyWith(title: '改名后');
    expect(await repository.findBackupPathForGame(owner), backup.path);
    await expectLater(service.syncRelatedBackupName(owner, updated),
        throwsA(isA<UnverifiedBackupException>()));
    final other = await createGame('其他本体');
    await repository.updateClearedStatus(other.id!, true,
        clearedBackupPath: backup.path);
    await metadata.writeAsString(jsonEncode({'title': owner.title}));
    await expectLater(service.syncRelatedBackupName(owner, updated),
        throwsA(isA<UnverifiedBackupException>()));
    final result = await GameBatchDeleteService(
            repository: repository,
            metadataBackups: ClearedMetadataBackupService(
                backupDirectory: path.join(temporary.path, 'snapshots')),
            addToBlacklist: (_) async => true)
        .deleteFolder(owner,
            preserveClearedImages: (_) async => fail('未确认归属不应变更图片'));
    expect(result.succeeded, isFalse);
    expect(result.failedStage, GameDeleteStage.unverifiedBackup);
    expect(await Directory(local.path).exists(), isTrue);
    expect(await Directory(backup.path).exists(), isTrue);
    expect(await repository.getStoredGamePath(local.id!), local.path);
    expect((await repository.getGameById(other.id!))!.clearedBackupPath,
        backup.path);
  });

  for (final registered in [true, false]) {
    test('关联备份改名写库失败时回滚目录与资料（独立记录：$registered）', () async {
      final game = await createGame();
      final backup = await createGame('backup');
      if (!registered) {
        await database.delete('games', where: 'id = ?', whereArgs: [backup.id]);
      }
      await repository.updateClearedStatus(game.id!, true,
          clearedBackupPath: backup.path);
      final previous = (await repository.getGameById(game.id!))!;
      final updated = previous.copyWith(title: '改名后', customTitle: '改名后');
      final target = path.join(temporary.path, updated.title!);
      final original =
          await GameDataPaths.metadataFile(backup.path).readAsBytes();
      await database.execute(
          'CREATE TRIGGER reject_backup BEFORE UPDATE OF cleared_backup_path ON games '
          'WHEN OLD.id = ${game.id} BEGIN SELECT RAISE(ABORT, \'模拟备份关联写入失败\'); END');
      final service = FolderRenameService(gameRepository: repository);
      await expectLater(
          service.syncRelatedBackupName(previous, updated),
          throwsA(
              predicate((error) => error.toString().contains('模拟备份关联写入失败'))));
      expect(await Directory(backup.path).exists(), isTrue);
      expect(await Directory(target).exists(), isFalse);
      expect(await GameDataPaths.metadataFile(backup.path).readAsBytes(),
          original);
      expect((await repository.getGameById(game.id!))!.clearedBackupPath,
          backup.path);
      if (registered) {
        final stored = (await repository.getGameById(backup.id!))!;
        expect(stored.path, backup.path);
        expect(stored.images.single.imagePath, backup.images.single.imagePath);
      }
      await database.execute('DROP TRIGGER reject_backup');
      await service.syncRelatedBackupName(previous, updated);
      expect(await Directory(backup.path).exists(), isFalse);
      expect(
          (await repository.getGameById(game.id!))!.clearedBackupPath, target);
      expect(
          jsonDecode(await GameDataPaths.metadataFile(target).readAsString())[
              'custom_title'],
          updated.title);
    });
  }

  test('文件夹失效期间修改名称，重新定位后扫描仍保留名称', () async {
    final game = await createGame();
    final destination = path.join(temporary.path, 'external-renamed');
    await Directory(game.path).rename(destination);
    await GameTagEditService(repository: repository).saveTags(
        game.copyWith(
            title: '失效期间改名', customTitle: '失效期间改名', scrapedTitle: game.title),
        []);
    await GameMoveService(gameRepository: repository).relocateGame(
        gameId: game.id!, oldPath: game.path, newPath: destination);
    await GameScannerService(gameRepository: repository)
        .scanGameLibrary(temporary.path);
    expect((await repository.getGameById(game.id!))!.title, '失效期间改名');
    expect(
        jsonDecode(await GameDataPaths.metadataFile(destination)
            .readAsString())['custom_title'],
        '失效期间改名');
  });

  test('同步改名遇到目录冲突时不保存名称，也不覆盖目标文件', () async {
    final game = await createGame();
    final destination = Directory(path.join(temporary.path, 'occupied'));
    await destination.create();
    final marker = File(path.join(destination.path, 'keep.txt'));
    await marker.writeAsString('保留');
    await expectLater(
        GameTagEditService(repository: repository).saveTags(
            game.copyWith(title: '新名称', customTitle: '新名称'), [],
            destinationPath: destination.path),
        throwsException);
    expect((await repository.getGameById(game.id!))!.title, game.title);
    expect(await Directory(game.path).exists(), isTrue);
    expect(await marker.readAsString(), '保留');
  });

  test('数据库提交失败后恢复目录、元数据和全部旧路径', () async {
    final game = await createGame();
    final original = await GameDataPaths.metadataFile(game.path).readAsString();
    await database.execute(
        'CREATE TABLE deferred_name_failure (game_id INTEGER REFERENCES games(id) DEFERRABLE INITIALLY DEFERRED)');
    await database.execute(
        '''CREATE TRIGGER fail_name_commit AFTER UPDATE OF title ON games
      BEGIN INSERT INTO deferred_name_failure(game_id) VALUES(99999); END''');
    final destination = path.join(temporary.path, 'rollback');
    await expectLater(
        GameTagEditService(repository: repository).saveTags(
            game.copyWith(title: '新名称', customTitle: '新名称'), [],
            destinationPath: destination),
        throwsException);
    expect(await Directory(game.path).exists(), isTrue);
    expect(await Directory(destination).exists(), isFalse);
    expect(
        await GameDataPaths.metadataFile(game.path).readAsString(), original);
    final restored = (await repository.getGameById(game.id!))!;
    expect(restored.path, game.path);
    expect(restored.title, game.title);
    expect(restored.gameLauncher, game.gameLauncher);
    expect(await database.query('deferred_name_failure'), isEmpty);
  });

  test('外部改名后重新定位保留原 ID 和个人数据，并修复引用', () async {
    final game = await createGame();
    final destination = path.join(temporary.path, 'external');
    await Directory(game.path).rename(destination);
    await GameMoveService(gameRepository: repository).relocateGame(
        gameId: game.id!, oldPath: game.path, newPath: destination);
    final updated = (await repository.getGameById(game.id!))!;
    expect(updated.path, destination);
    expect(updated.pathMissing, isFalse);
    expect(updated.gameLauncher, path.join(destination, 'game.exe'));
    expect(updated.images.single.imagePath, startsWith(destination));
    expect(updated.rating, game.rating);
    expect(updated.playDuration, game.playDuration);
    expect((await repository.getAllGames()).length, 1);
  });

  test('扫描路径失效的游戏时保留记录供重新定位', () async {
    final game = await createGame();
    final outside =
        await Directory.systemTemp.createTemp('hgm_naming_external_');
    try {
      final destination = path.join(outside.path, 'external');
      await Directory(game.path).rename(destination);
      await GameScannerService(gameRepository: repository)
          .scanGameLibrary(temporary.path);
      final missing = (await repository.getGameById(game.id!))!;
      expect(missing.pathMissing, isTrue);
      expect(missing.playDuration, game.playDuration);
      await GameMoveService(gameRepository: repository).relocateGame(
          gameId: game.id!, oldPath: game.path, newPath: destination);
      expect((await repository.getGameById(game.id!))!.pathMissing, isFalse);
    } finally {
      if (!path.isWithin(
              Directory.systemTemp.absolute.path, outside.absolute.path) ||
          !path.basename(outside.path).startsWith('hgm_naming_external_'))
        throw StateError('测试目录越界');
      await outside.delete(recursive: true);
    }
  });

  test('重新定位拒绝属于其他游戏的目录', () async {
    final game = await createGame();
    final other = await createGame('other');
    await expectLater(
        GameMoveService(gameRepository: repository).relocateGame(
            gameId: game.id!, oldPath: game.path, newPath: other.path),
        throwsException);
    expect((await repository.getGameById(game.id!))!.path, game.path);
    expect((await repository.getGameById(other.id!))!.path, other.path);
  });

  test('关闭确认时自动保存成功项，保留失败原因并跳过明确放弃项', () async {
    final game = await createGame();
    final valid = ScrapeReviewItem(
        game: game,
        candidate:
            GameInfo(title: '自动保存', sourceUrl: 'https://example.test/game'));
    final failed = ScrapeReviewItem(
        game: Game(path: path.join(temporary.path, 'missing')),
        candidate:
            GameInfo(title: '缺失目录', sourceUrl: 'https://example.test/missing'));
    final discarded = ScrapeReviewItem(
        game: await createGame('discarded'),
        candidate:
            GameInfo(title: '不应用', sourceUrl: 'https://example.test/discarded'))
      ..decision = ScrapeReviewDecision.discard;
    final deferred = ScrapeReviewItem(
        game: await createGame('deferred'),
        candidate:
            GameInfo(title: '原候选', sourceUrl: 'https://example.test/draft'))
      ..wasPresented = true
      ..editTitle('稍后决定的名称')
      ..decision = ScrapeReviewDecision.keep;
    await review.applyPending([failed, valid, discarded, deferred], configs);
    expect(deferred.applied, isFalse);
    expect((await repository.getGameById(deferred.game.id!))!.title, '原名称');
    expect(valid.applied, isTrue);
    expect(failed.applyError, isNotEmpty);
    expect(discarded.applied, isFalse);
    expect((await repository.getGameById(discarded.game.id!))!.title, '原名称');
  });
}
