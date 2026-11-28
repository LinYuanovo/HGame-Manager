import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/cleared_metadata_backup_service.dart';
import 'package:hgame_manager/core/services/game_scanner_service.dart';
import 'package:hgame_manager/core/services/scan_metadata_cache.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory temporary;
  late Database database;
  late AppSettings settings;
  late _ScanRepository repo;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('hgm_duplicate_scan_');
    database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    repo = _ScanRepository(database);
    settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
  });

  tearDown(() async {
    await settings.flush();
    AppSettings.invalidateCache();
    await database.close();
    final resolved = path.normalize(path.absolute(temporary.path));
    if (!path.isWithin(path.normalize(path.absolute(Directory.systemTemp.path)),
            resolved) ||
        !path.basename(resolved).startsWith('hgm_duplicate_scan_')) {
      throw StateError('临时目录超出测试范围');
    }
    await temporary.delete(recursive: true);
  });

  Future<String> createGame(String name) async {
    final folder = path.join(temporary.path, name);
    await GameDataPaths.ensureDataDir(folder);
    await GameDataPaths.metadataFile(folder).writeAsString(jsonEncode({
      'title': '扫描标题 $name',
      'tags': ['测试标签'],
    }));
    return folder;
  }

  test('扫描匹配不同大小写和分隔符的已有路径，保留 ID、个人数据及存储路径', () async {
    final folder = await createGame('Example');
    final storedPath = '${folder.replaceAll('\\', '/').toUpperCase()}/';
    final initial = Game(
      path: storedPath,
      title: '旧标题',
      addedTime: DateTime(2000),
      isFavorite: true,
      isPlayed: true,
      rating: 4.5,
      review: '个人评价',
      playCount: 8,
      playDuration: 3600,
    );
    final id = await repo.insertGame(initial);

    final scanner = GameScannerService(gameRepository: repo);
    await scanner.scanGameLibrary(temporary.path);
    await scanner.scanGameLibrary(temporary.path);

    final rows = await database.query('games');
    expect(rows, hasLength(1));
    final game = Game.fromMap(rows.single);
    expect(game.id, id);
    expect(game.path, storedPath);
    expect(game.title, '扫描标题 Example');
    expect(game.isFavorite, isTrue);
    expect(game.isPlayed, isTrue);
    expect(game.playCount, initial.playCount);
    expect(game.playDuration, initial.playDuration);
    expect(game.rating, initial.rating);
    expect(game.review, initial.review);
    expect(game.addedTime, initial.addedTime);
  });

  test('扫描只写入独立指纹缓存，并在记录和文件指纹匹配时跳过后续解析', () async {
    final folder = await createGame('CachedGame');
    final id = await repo.insertGame(
        Game(path: folder, title: '旧标题', addedTime: DateTime(2000)));
    await settings.commitValues({AppSettings.themeModeKey: 'dark'});
    final settingsFile =
        File(path.join(settings.dataDirectory, 'settings.json'));
    final originalSettings = await settingsFile.readAsBytes();
    repo.beforeWrite = () async {
      await database.update('games', {'is_favorite': 1, 'play_count': 2},
          where: 'id = ?', whereArgs: [id]);
    };
    final scanner = GameScannerService(gameRepository: repo);

    await scanner.scanGameLibrary(temporary.path);
    expect(repo.transactionCount, 1);
    final cacheFile =
        File(path.join(settings.dataDirectory, ScanMetadataCache.fileName));
    expect(await cacheFile.exists(), isTrue);
    final cache = jsonDecode(await cacheFile.readAsString()) as Map;
    expect(cache[path.windows.normalize(folder).toLowerCase()], isA<String>());
    expect(await settingsFile.readAsBytes(), originalSettings);
    final game = Game.fromMap((await database.query('games')).single);
    expect(game.title, '扫描标题 CachedGame');
    expect(game.isFavorite, isTrue);
    expect(game.playCount, 2);

    await scanner.scanGameLibrary(temporary.path);
    expect(repo.transactionCount, 1);
  });

  test('缓存缺失时仍跳过早于入库时间的旧元数据，不覆盖数据库资料', () async {
    final folder = await createGame('LegacyGame');
    final storedTitle = '数据库保留标题';
    final id = await repo.insertGame(Game(
      path: folder,
      title: storedTitle,
      addedTime: DateTime.now().add(const Duration(days: 1)),
      isFavorite: true,
      playCount: 7,
    ));

    await GameScannerService(gameRepository: repo)
        .scanGameLibrary(temporary.path);

    final stored = Game.fromMap(
        (await database.query('games', where: 'id = ?', whereArgs: [id]))
            .single);
    expect(stored.title, storedTitle);
    expect(stored.isFavorite, isTrue);
    expect(stored.playCount, 7);
    expect(repo.transactionCount, 0);
    final cache = jsonDecode(await File(
            path.join(settings.dataDirectory, ScanMetadataCache.fileName))
        .readAsString()) as Map;
    expect(cache, hasLength(1));
  });

  test('扫描期间游戏已经改名，旧扫描不能把路径和名称写回去', () async {
    final original = await createGame('Before');
    final id = await repo.insertGame(
        Game(path: original, title: '旧名', addedTime: DateTime(2000)));
    final renamed = path.join(temporary.path, 'After');
    repo.beforeWrite = () async {
      await Directory(original).rename(renamed);
      await repo.moveGameRecords(
          gameId: id, oldPath: original, newPath: renamed);
      await database.update('games', {'title': '已改名', 'custom_title': '已改名'},
          where: 'id = ?', whereArgs: [id]);
    };
    await GameScannerService(gameRepository: repo)
        .scanGameLibrary(temporary.path);
    final result = (await database.query('games')).single;
    expect(result['path'], renamed);
    expect(result['custom_title'], '已改名');
    expect(result['id'], id);
  });

  test('扫描提交成功但缓存写入失败时不回滚已提交游戏', () async {
    await createGame('CacheFailure');
    await Directory(
            path.join(settings.dataDirectory, ScanMetadataCache.fileName))
        .create();

    await GameScannerService(gameRepository: repo)
        .scanGameLibrary(temporary.path);

    final rows = await database.query('games');
    expect(rows, hasLength(1));
    expect(rows.single['title'], '扫描标题 CacheFailure');
  });

  test('本体缺失但独立备份可读时，刷新游戏库不会把备份登记成本体', () async {
    final library =
        await Directory(path.join(temporary.path, 'library')).create();
    final oldPath = path.join(library.path, 'missing');
    final backup = await createGame(path.join('library', 'archive'));
    final id = await repo.insertGame(Game(
        path: oldPath,
        title: '原名称',
        isCleared: true,
        clearedBackupPath: backup,
        rating: 4.5));
    final snapshots = ClearedMetadataBackupService(
        backupDirectory: path.join(temporary.path, 'snapshots'));
    await GameScannerService(
            gameRepository: repo, clearedMetadataBackupService: snapshots)
        .scanGameLibrary(library.path);
    final stored = (await repo.getStoredGameByPath(oldPath))!;
    expect(stored.id, id);
    expect(stored.clearedBackupPath, backup);
    expect(stored.rating, 4.5);
    expect(await database.query('games'), hasLength(1));
    final snapshot = (await snapshots.find(stored))!;
    expect(jsonDecode(await snapshot.readAsString())['game']['path'], oldPath);
  });

  test('扫描快照之后已有目录入库，写库时跳过且继续保存其他新游戏', () async {
    final existingFolder = await createGame('Existing');
    await createGame('NewGame');
    repo.beforeWrite = () async {
      await database.insert('games', {
        'path': existingFolder,
        'title': '并发入库标题',
        'is_favorite': 1,
        'rating': 5,
      });
    };
    final scanner = GameScannerService(gameRepository: repo);
    await scanner.scanGameLibrary(temporary.path);
    final rows = await database.query('games');
    expect(rows, hasLength(2));
    final existing = rows.singleWhere((row) => row['path'] == existingFolder);
    expect(existing['title'], '并发入库标题');
    expect(existing['is_favorite'], 1);
    expect(existing['rating'], 5);
    final cache = jsonDecode(await File(
            path.join(settings.dataDirectory, ScanMetadataCache.fileName))
        .readAsString()) as Map;
    expect(
        cache.containsKey(path.windows.normalize(existingFolder).toLowerCase()),
        isFalse);
    expect(
        cache.containsKey(path.windows
            .normalize(path.join(temporary.path, 'NewGame'))
            .toLowerCase()),
        isTrue);
    expect(scanner.isScanning, isFalse);
    expect(await database.rawQuery('PRAGMA foreign_key_check'), isEmpty);
  });
}

class _ScanRepository extends GameRepository {
  final Database scanDatabase;
  Future<void> Function()? beforeWrite;
  int transactionCount = 0;

  _ScanRepository(this.scanDatabase) : super(database: scanDatabase);

  @override
  Future<List<Game>> getStoredGames() async =>
      (await scanDatabase.query('games')).map(Game.fromMap).toList();

  @override
  Future<T> transaction<T>(Future<T> Function(Transaction) action) async {
    transactionCount++;
    await beforeWrite?.call();
    beforeWrite = null;
    return super.transaction(action);
  }
}
