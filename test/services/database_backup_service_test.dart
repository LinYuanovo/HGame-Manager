import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/services/database_backup_service.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DatabaseBackupService.restore', () {
    late Directory tempDir;
    late Directory dataDir;
    late String databasePath;
    late String settingsPath;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hgm_db_restore_test_');
      dataDir = await Directory(path.join(tempDir.path, 'data')).create();
      databasePath = path.join(dataDir.path, 'hgame_manager.db');
      settingsPath = path.join(dataDir.path, 'settings.json');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('拒绝缺少核心表的数据库且原数据库和设置仍可读', () async {
      await _createGameDatabase(databasePath, title: '原数据库');
      await File(settingsPath).writeAsString('{"theme":"original"}');
      final invalidPath = path.join(tempDir.path, 'invalid.db');
      final invalid = await databaseFactory.openDatabase(invalidPath);
      await invalid.execute('CREATE TABLE unrelated (id INTEGER)');
      await invalid.close();
      var closeCalled = false;
      var afterRestoreCalled = false;

      await expectLater(
        DatabaseBackupService.restore(
          databasePath: databasePath,
          databaseBytes: await File(invalidPath).readAsBytes(),
          settingsPath: settingsPath,
          settingsBytes: utf8.encode('{"theme":"imported"}'),
          closeDatabase: () async {
            closeCalled = true;
          },
          afterRestore: () async {
            afterRestoreCalled = true;
          },
        ),
        throwsA(isA<FormatException>()),
      );

      expect(await _readGameTitle(databasePath), '原数据库');
      expect(jsonDecode(await File(settingsPath).readAsString()),
          {'theme': 'original'});
      expect(closeCalled, isFalse);
      expect(afterRestoreCalled, isFalse);
    });

    test('拒绝高于应用 schema 的数据库且原数据库和设置仍可读', () async {
      await _createGameDatabase(databasePath, title: '原数据库');
      await File(settingsPath).writeAsString('{"theme":"original"}');
      final futurePath = path.join(tempDir.path, 'future.db');
      await _createGameDatabase(futurePath, title: '未来数据库');
      final futureDatabase = await databaseFactory.openDatabase(futurePath);
      await futureDatabase.setVersion(DatabaseHelper.schemaVersion + 1);
      await futureDatabase.close();
      var closeCalled = false;

      await expectLater(
        DatabaseBackupService.restore(
          databasePath: databasePath,
          databaseBytes: await File(futurePath).readAsBytes(),
          settingsPath: settingsPath,
          settingsBytes: utf8.encode('{"theme":"imported"}'),
          closeDatabase: () async {
            closeCalled = true;
          },
          afterRestore: () async {},
        ),
        throwsA(isA<FormatException>()),
      );

      expect(await _readGameTitle(databasePath), '原数据库');
      expect(jsonDecode(await File(settingsPath).readAsString()),
          {'theme': 'original'});
      expect(closeCalled, isFalse);
    });

    test('替换后处理失败时恢复数据库、设置和原图片引用', () async {
      final imagePath = path.join(tempDir.path, 'cover.png');
      await File(imagePath).writeAsBytes([1, 2, 3, 4]);
      await _createGameDatabase(
        databasePath,
        title: '原数据库',
        imagePath: imagePath,
      );
      await File(settingsPath).writeAsString('{"theme":"original"}');
      final importedPath = path.join(tempDir.path, 'imported.db');
      await _createGameDatabase(importedPath, title: '导入数据库');
      var closeCalls = 0;
      await expectLater(
        DatabaseBackupService.restore(
          databasePath: databasePath,
          databaseBytes: await File(importedPath).readAsBytes(),
          settingsPath: settingsPath,
          settingsBytes: utf8.encode('{"theme":"imported"}'),
          closeDatabase: () async {
            closeCalls++;
          },
          afterRestore: () async {
            expect(await _readGameTitle(databasePath), '导入数据库');
            expect(jsonDecode(await File(settingsPath).readAsString()),
                {'theme': 'imported'});
            throw StateError('模拟导入后处理失败');
          },
        ),
        throwsA(isA<StateError>()),
      );

      expect(closeCalls, 2);
      expect(await _readGameTitle(databasePath), '原数据库');
      expect(await _readGameImagePath(databasePath), imagePath);
      expect(await File(imagePath).readAsBytes(), [1, 2, 3, 4]);
      expect(jsonDecode(await File(settingsPath).readAsString()),
          {'theme': 'original'});
    });

    test('回滚失败时保留可读的原数据库和设置恢复目录', () async {
      await _createGameDatabase(databasePath, title: '原数据库');
      await File(settingsPath).writeAsString('{"theme":"original"}');
      final importedPath = path.join(tempDir.path, 'imported.db');
      await _createGameDatabase(importedPath, title: '导入数据库');
      var closeCalls = 0;
      FileSystemException? restoreError;
      try {
        await DatabaseBackupService.restore(
          databasePath: databasePath,
          databaseBytes: await File(importedPath).readAsBytes(),
          settingsPath: settingsPath,
          settingsBytes: utf8.encode('{"theme":"imported"}'),
          closeDatabase: () async {
            closeCalls++;
            if (closeCalls == 2) throw StateError('模拟回滚关闭失败');
          },
          afterRestore: () async => throw StateError('模拟导入后处理失败'),
        );
      } on FileSystemException catch (error) {
        restoreError = error;
      }

      expect(restoreError, isNotNull);
      expect(closeCalls, 2);
      final recoveryDirectories = await dataDir
          .list()
          .where((entity) =>
              entity is Directory &&
              path.basename(entity.path).startsWith('.hgm-restore-'))
          .cast<Directory>()
          .toList();
      expect(recoveryDirectories, hasLength(1));
      final recoveryDir = recoveryDirectories.single;
      expect(restoreError!.message, contains(recoveryDir.path));
      final previousDatabase = path.join(recoveryDir.path, 'previous.db');
      final previousSettings =
          File(path.join(recoveryDir.path, 'settings.json'));

      expect(await _readGameTitle(previousDatabase), '原数据库');
      expect(jsonDecode(await previousSettings.readAsString()),
          {'theme': 'original'});
    });
  });
}

Future<void> _createGameDatabase(
  String databasePath, {
  required String title,
  String? imagePath,
}) async {
  final database = await databaseFactory.openDatabase(
    databasePath,
    options: OpenDatabaseOptions(
      version: DatabaseHelper.schemaVersion,
      onCreate: (database, _) => DatabaseHelper.createForTesting(database),
    ),
  );
  try {
    final gameId = await database.insert('games', {
      'path': path.join(path.dirname(databasePath), title),
      'title': title,
    });
    if (imagePath != null) {
      await database.insert('game_images', {
        'game_id': gameId,
        'image_path': imagePath,
        'sort_order': 0,
      });
    }
  } finally {
    await database.close();
  }
}

Future<String?> _readGameTitle(String databasePath) async {
  final database = await databaseFactory.openDatabase(
    databasePath,
    options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
  );
  try {
    final rows = await database.query('games', columns: ['title']);
    return rows.single['title'] as String?;
  } finally {
    await database.close();
  }
}

Future<String?> _readGameImagePath(String databasePath) async {
  final database = await databaseFactory.openDatabase(
    databasePath,
    options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
  );
  try {
    final rows = await database.query('game_images', columns: ['image_path']);
    return rows.single['image_path'] as String?;
  } finally {
    await database.close();
  }
}
