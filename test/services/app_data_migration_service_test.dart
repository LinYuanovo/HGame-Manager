import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/app_data_migration_service.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory temp;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('hgm_data_migration_');
  });

  tearDown(() async {
    AppSettings.invalidateCache();
    AppPaths.overrideRootDirForTesting(null);
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('从活动 WAL 建立一致快照，不改写便携源数据库及 sidecar', () async {
    final oldExe = Directory(path.join(temp.path, 'old-install'));
    final newExe = Directory(path.join(temp.path, 'new-install'));
    await newExe.create(recursive: true);
    final source = Directory(path.join(oldExe.path, 'hgame_manager_data'));
    final sourceDb = await _createDatabase(source);
    await sourceDb.insert('games', {'id': 5, 'title': 'synthetic'});
    await sourceDb.insert('game_images', {
      'id': 12,
      'image_path': path.join(source.path, 'game_images', 'synthetic.jpg'),
    });
    final sidecarsBefore = await _sqliteFiles(source);
    expect(sidecarsBefore.keys,
        contains('${path.join(source.path, 'hgame_manager.db')}-wal'));

    final result = await AppDataMigrationService(
      currentExecutableDirectory: newExe.path,
      candidateExecutableDirectories: [oldExe.path],
    ).migrateIfNeeded();

    expect(result.migrated, isTrue);
    final target = Directory(path.join(newExe.path, 'hgame_manager_data'));
    final snapshot = await databaseFactory.openDatabase(
      path.join(target.path, 'hgame_manager.db'),
      options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
    );
    try {
      expect(await snapshot.query('games'), hasLength(1));
      expect(await snapshot.query('games', columns: ['title']), [
        {'title': 'synthetic'},
      ]);
      expect(await snapshot.query('game_images', columns: ['image_path']), [
        {
          'image_path': path.join(
            target.path,
            'game_images',
            'synthetic.jpg',
          ),
        },
      ]);
    } finally {
      await snapshot.close();
    }
    expect(await _sqliteFiles(source), sidecarsBefore);
    await sourceDb.close();
  });

  test('源库损坏时即使设置有效也失败且不发布半成品', () async {
    final oldExe = Directory(path.join(temp.path, 'old-install'));
    final newExe = Directory(path.join(temp.path, 'new-install'));
    await newExe.create(recursive: true);
    final source = Directory(path.join(oldExe.path, 'hgame_manager_data'));
    await source.create(recursive: true);
    await File(path.join(source.path, 'settings.json'))
        .writeAsString(jsonEncode({'theme': 'dark'}));
    final invalidDb = File(path.join(source.path, 'hgame_manager.db'));
    const invalidBytes = 'not a sqlite database';
    await invalidDb.writeAsString(invalidBytes);

    await expectLater(
      AppDataMigrationService(
        currentExecutableDirectory: newExe.path,
        candidateExecutableDirectories: [oldExe.path],
      ).migrateIfNeeded(),
      throwsA(isA<FileSystemException>()),
    );

    expect(await invalidDb.readAsString(), invalidBytes);
    expect(
      await Directory(path.join(newExe.path, 'hgame_manager_data')).exists(),
      isFalse,
    );
  });

  test('只迁设置时不创建空数据库', () async {
    final old = Directory(path.join(temp.path, 'old', 'hgame_manager_data'));
    await old.create(recursive: true);
    await File(path.join(old.path, 'settings.json'))
        .writeAsString('{"theme":"dark"}');
    final result = await AppDataMigrationService(
        currentExecutableDirectory: path.join(temp.path, 'new'),
        candidateExecutableDirectories: [old.parent.path]).migrateIfNeeded();
    expect(result.migrated, isTrue);
    expect(await File(path.join(result.target!, 'hgame_manager.db')).exists(),
        isFalse);
    expect(
        await File(path.join(result.target!, 'settings.json')).readAsString(),
        '{"theme":"dark"}');
  });

  test('所选目录只有设置备份或主设置损坏时，在加载偏好前恢复有效备份', () async {
    final target = Directory(path.join(temp.path, 'hgame_manager_data'));
    final database = await _createDatabase(target);
    await database.close();
    final primary = File(path.join(target.path, 'settings.json'));
    final backup = File('${primary.path}.bak');
    const contents = '{"library_path":"existing-library"}';
    await backup.writeAsString(contents);
    for (final broken in [null, '', '{']) {
      if (broken != null) await primary.writeAsString(broken);
      await AppDataMigrationService(currentExecutableDirectory: temp.path)
          .migrateIfNeeded();
      final settings = await AppSettings.loadFromFileForTest(primary.path);
      expect(settings.getString('library_path'), 'existing-library');
      expect(await primary.readAsString(), contents);
      expect(await backup.readAsString(), contents);
    }
    await primary.writeAsString('{}');
    await AppDataMigrationService(currentExecutableDirectory: temp.path)
        .migrateIfNeeded();
    expect(await primary.readAsString(), '{}');
    await backup.delete();
    await primary.writeAsString('{');
    await expectLater(
        AppDataMigrationService(currentExecutableDirectory: temp.path)
            .migrateIfNeeded(),
        throwsA(isA<FileSystemException>()));
    expect(await primary.readAsString(), '{');
  });

  test('迁移从有效备份恢复设置，字体和正文配图改指新目录且不修改源库', () async {
    final source = Directory(path.join(temp.path, 'old', 'hgame_manager_data'));
    final target = Directory(path.join(temp.path, 'new', 'hgame_manager_data'));
    final database = await _createDatabase(source);
    final image = path.join(source.path, 'game_images', 'cover.jpg');
    final sibling = '${source.path}-external';
    final font = path.join(source.path, 'fonts', 'user.ttf');
    final externalFont = path.join(sibling, 'outside.ttf');
    await database.execute('ALTER TABLE games ADD COLUMN intro TEXT');
    await database
        .insert('games', {'id': 1, 'intro': '[img]$image[/img] $sibling'});
    await database.close();
    final primary = File(path.join(source.path, 'settings.json'));
    await primary.writeAsString('{');
    final contents = jsonEncode(
        {'custom_fonts': '$font,$externalFont', 'library_path': sibling});
    final backup = File('${primary.path}.bak');
    await backup.writeAsString(contents);

    await AppDataMigrationService(
        currentExecutableDirectory: target.parent.path,
        candidateExecutableDirectories: [source.parent.path]).migrateIfNeeded();

    for (final name in ['settings.json', 'settings.json.bak']) {
      final settings =
          jsonDecode(await File(path.join(target.path, name)).readAsString());
      expect(settings['custom_fonts'],
          '${path.join(target.path, 'fonts', 'user.ttf')},$externalFont');
      expect(settings['library_path'], sibling);
    }
    final migrated = await databaseFactory
        .openDatabase(path.join(target.path, 'hgame_manager.db'));
    try {
      expect((await migrated.query('games')).single['intro'],
          '[img]${path.join(target.path, 'game_images', 'cover.jpg')}[/img] $sibling');
    } finally {
      await migrated.close();
    }
    expect(await primary.readAsString(), '{');
    expect(await backup.readAsString(), contents);
  });

  test('发布时保留目标标记、其他文件及原有 SQLite sidecar', () async {
    final oldExe = Directory(path.join(temp.path, 'old-install'));
    final newExe = Directory(path.join(temp.path, 'new-install'));
    final source = Directory(path.join(oldExe.path, 'hgame_manager_data'));
    final sourceDb = await _createDatabase(source);
    await sourceDb.close();
    final target = Directory(path.join(newExe.path, 'hgame_manager_data'));
    await target.create(recursive: true);
    await File(path.join(target.path, AppPaths.rootSelectionFileName))
        .writeAsString('selected');
    await File(path.join(target.path, 'keep.txt')).writeAsString('keep');
    const staleWal = [1, 2, 3, 4];
    await File('${path.join(target.path, 'hgame_manager.db')}-wal')
        .writeAsBytes(staleWal);

    final result = await AppDataMigrationService(
      currentExecutableDirectory: newExe.path,
      candidateExecutableDirectories: [oldExe.path],
    ).migrateIfNeeded();

    expect(result.migrated, isTrue);
    expect(
        await File(path.join(target.path, AppPaths.rootSelectionFileName))
            .readAsString(),
        'selected');
    expect(
        await File(path.join(target.path, 'keep.txt')).readAsString(), 'keep');
    final backupFolders =
        await Directory(path.join(target.path, 'migration_backups'))
            .list()
            .where((entry) =>
                path.basename(entry.path).startsWith('target-sidecars-'))
            .toList();
    expect(backupFolders, hasLength(1));
    expect(
      await File(path.join(backupFolders.single.path, 'hgame_manager.db-wal'))
          .readAsBytes(),
      staleWal,
    );
    expect(
        await File('${path.join(target.path, 'hgame_manager.db')}-wal')
            .exists(),
        isFalse);
  });

  test('目标已有设置时保留用户选择，不导入便携库', () async {
    final executable = Directory(path.join(temp.path, 'install'));
    final portable =
        Directory(path.join(executable.path, 'hgame_manager_data'));
    final local = Directory(path.join(temp.path, 'local'));
    final userRoot =
        Directory(path.join(local.path, 'HGame-Manager', 'hgame_manager_data'));
    final sourceDb = await _createDatabase(portable);
    await sourceDb.insert('games', {'id': 5, 'title': 'portable'});
    await sourceDb.close();
    await userRoot.create(recursive: true);
    final userSettings = File(path.join(userRoot.path, 'settings.json'));
    const targetSettings = '{"library_path":"user-selected"}';
    await userSettings.writeAsString(targetSettings);
    final sentinel = File(path.join(userRoot.path, 'keep.txt'));
    await sentinel.writeAsString('preserve');

    AppPaths.configureForTesting(
      executableDirectory: executable.path,
      localAppDataDirectory: local.path,
    );
    AppDataRootConflictException? conflict;
    try {
      await AppPaths.rootDir;
    } on AppDataRootConflictException catch (error) {
      conflict = error;
    }
    expect(conflict, isNotNull);
    await AppPaths.selectRootAfterConflict(conflict!.userRoot);

    final result = await AppDataMigrationService().migrateIfNeeded();
    expect(result.migrated, isFalse);
    expect(await userSettings.readAsString(), targetSettings);
    expect(await sentinel.readAsString(), 'preserve');
    expect(await File(path.join(userRoot.path, 'hgame_manager.db')).exists(),
        isFalse);
    expect(await File(path.join(portable.path, 'hgame_manager.db')).exists(),
        isTrue);
  });

  test('已选目标中的空 JSON 设置也不被便携数据替换', () async {
    final executable = Directory(path.join(temp.path, 'install'));
    final portable =
        Directory(path.join(executable.path, 'hgame_manager_data'));
    final local = Directory(path.join(temp.path, 'local'));
    final userRoot =
        Directory(path.join(local.path, 'HGame-Manager', 'hgame_manager_data'));
    final sourceDb = await _createDatabase(portable);
    await sourceDb.close();
    await userRoot.create(recursive: true);
    final settings = File(path.join(userRoot.path, 'settings.json'));
    await settings.writeAsString('{}');
    AppPaths.configureForTesting(
      executableDirectory: executable.path,
      localAppDataDirectory: local.path,
    );
    AppDataRootConflictException? conflict;
    try {
      await AppPaths.rootDir;
    } on AppDataRootConflictException catch (error) {
      conflict = error;
    }
    expect(conflict, isNotNull);
    await AppPaths.selectRootAfterConflict(conflict!.userRoot);

    final result = await AppDataMigrationService().migrateIfNeeded();
    expect(result.migrated, isFalse);
    expect(await settings.readAsString(), '{}');
    expect(await File(path.join(userRoot.path, 'hgame_manager.db')).exists(),
        isFalse);
    expect(await File(path.join(portable.path, 'hgame_manager.db')).exists(),
        isTrue);
  });
}

Future<Database> _createDatabase(Directory root) async {
  await root.create(recursive: true);
  return databaseFactory.openDatabase(
    path.join(root.path, 'hgame_manager.db'),
    options: OpenDatabaseOptions(
      version: 1,
      singleInstance: false,
      onConfigure: (db) async {
        await db.execute('PRAGMA journal_mode = WAL');
      },
      onCreate: (db, _) async {
        await db
            .execute('CREATE TABLE games (id INTEGER PRIMARY KEY, title TEXT)');
        await db
            .execute('CREATE TABLE tags (id INTEGER PRIMARY KEY, name TEXT)');
        await db.execute(
            'CREATE TABLE game_images (id INTEGER PRIMARY KEY, image_path TEXT)');
        await db.execute(
            'CREATE TABLE game_tag_relation (game_id INTEGER, tag_id INTEGER)');
      },
    ),
  );
}

Future<Map<String, List<int>>> _sqliteFiles(Directory root) async {
  final files = <String, List<int>>{};
  for (final suffix in ['', '-wal', '-shm', '-journal']) {
    final file = File('${path.join(root.path, 'hgame_manager.db')}$suffix');
    if (await file.exists()) files[file.path] = await file.readAsBytes();
  }
  return files;
}
