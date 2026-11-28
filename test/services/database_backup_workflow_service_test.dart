import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/services/backup_image_record_service.dart';
import 'package:hgame_manager/core/services/backup_image_service.dart';
import 'package:hgame_manager/core/services/database_backup_service.dart';
import 'package:hgame_manager/core/services/database_backup_workflow_service.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DatabaseBackupWorkflowService', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hgm_backup_workflow_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('本地全量与 WebDAV 增量包共享数据库和设置', () async {
      final databasePath = path.join(tempDir.path, 'source.db');
      final settingsPath = path.join(tempDir.path, 'settings.json');
      final imagePath = path.join(tempDir.path, 'cover.png');
      await File(imagePath).writeAsBytes([1, 2, 3, 4]);
      await File(settingsPath).writeAsString('{"theme":"dark"}');
      final database = await _createDatabase(
        databasePath,
        gamePath: path.join(tempDir.path, 'game'),
        title: 'Source game',
        imagePath: imagePath,
      );
      final workflow = DatabaseBackupWorkflowService();
      var flushCount = 0;

      final localPath = path.join(tempDir.path, 'local.zip');
      final localAssets = await workflow.createArchiveFile(
        database: database,
        settingsPath: settingsPath,
        outputPath: localPath,
        imageMode: BackupImageMode.full,
        flushSettings: () async {
          flushCount++;
        },
      );
      final localArchive =
          ZipDecoder().decodeBytes(await File(localPath).readAsBytes());
      final localNames = localArchive.files.map((file) => file.name).toSet();
      expect(localNames, containsAll(['database.db', 'settings.json']));
      expect(localNames, contains('images/manifest.json'));
      expect(localAssets, isEmpty);
      expect(
        BackupImageService().readManifest(localArchive),
        {imagePath: 'images/0000_cover.png'},
      );

      final webdavPath = path.join(tempDir.path, 'webdav.zip');
      final webdavAssets = await workflow.createArchiveFile(
        database: database,
        settingsPath: settingsPath,
        outputPath: webdavPath,
        imageMode: BackupImageMode.incremental,
        flushSettings: () async {
          flushCount++;
        },
      );
      final webdavArchive =
          ZipDecoder().decodeBytes(await File(webdavPath).readAsBytes());
      final webdavNames = webdavArchive.files.map((file) => file.name).toSet();
      expect(webdavNames, containsAll(['database.db', 'settings.json']));
      expect(webdavNames, contains('images/manifest.json'));
      expect(webdavNames.where((name) => name.startsWith('images/')),
          hasLength(1));
      expect(webdavAssets, hasLength(1));
      expect(webdavAssets.single.filePath, imagePath);
      expect(flushCount, 2);

      await database.close();
    });

    test('全量图片清单读取数据库快照，不混入快照后的新图片', () async {
      final databasePath = path.join(tempDir.path, 'snapshot-source.db');
      final settingsPath = path.join(tempDir.path, 'settings.json');
      final oldImagePath = path.join(tempDir.path, 'old.png');
      final newImagePath = path.join(tempDir.path, 'new.png');
      final outputPath = path.join(tempDir.path, 'snapshot.zip');
      await File(oldImagePath).writeAsBytes([1, 2, 3]);
      await File(newImagePath).writeAsBytes([4, 5, 6]);
      final database = await _createDatabase(
        databasePath,
        gamePath: path.join(tempDir.path, 'game'),
        title: 'Snapshot game',
        imagePath: oldImagePath,
      );
      final gameId =
          (await database.query('games', columns: ['id'])).single['id'] as int;
      final workflow = DatabaseBackupWorkflowService(
        recordService:
            _InsertLiveImageAfterSnapshot(database, gameId, newImagePath),
      );

      await workflow.createArchiveFile(
        database: database,
        settingsPath: settingsPath,
        outputPath: outputPath,
        imageMode: BackupImageMode.full,
        flushSettings: () async {},
      );

      final archive =
          ZipDecoder().decodeBytes(await File(outputPath).readAsBytes());
      expect(
        BackupImageService().readManifest(archive),
        {oldImagePath: 'images/0000_old.png'},
      );
      await database.close();
    });

    test('快照引用的图片丢失时备份明确失败', () async {
      final databasePath = path.join(tempDir.path, 'missing-image.db');
      final settingsPath = path.join(tempDir.path, 'settings.json');
      final imagePath = path.join(tempDir.path, 'required.png');
      await File(imagePath).writeAsBytes([1, 2, 3]);
      final database = await _createDatabase(
        databasePath,
        gamePath: path.join(tempDir.path, 'game'),
        title: 'Snapshot game',
        imagePath: imagePath,
      );
      final workflow = DatabaseBackupWorkflowService(
        recordService: _DeleteImageAfterSnapshot(imagePath),
      );

      await expectLater(
        workflow.createArchiveFile(
          database: database,
          settingsPath: settingsPath,
          outputPath: path.join(tempDir.path, 'missing-image.zip'),
          imageMode: BackupImageMode.full,
          flushSettings: () async {},
        ),
        throwsA(isA<FileSystemException>()),
      );
      await database.close();
    });

    test('本地导出在同一目标卷发布并替换有效旧包', () async {
      final databasePath = path.join(tempDir.path, 'library.db');
      final settingsPath = path.join(tempDir.path, 'settings.json');
      final outputPath = path.join(tempDir.path, 'backups', 'library.zip');
      await File(settingsPath).writeAsString('{"theme":"dark"}');
      final database = await _createDatabase(
        databasePath,
        gamePath: path.join(tempDir.path, 'game'),
        title: 'Export target test',
      );
      final oldArchive = Archive()
        ..addFile(ArchiveFile('old.txt', 3, [111, 108, 100]));
      await Directory(path.dirname(outputPath)).create(recursive: true);
      await File(outputPath).writeAsBytes(ZipEncoder().encode(oldArchive));

      await DatabaseBackupWorkflowService().exportLocalBackup(
        database: database,
        databasePath: databasePath,
        settingsPath: settingsPath,
        outputPath: outputPath,
        imageMode: BackupImageMode.none,
        flushSettings: () async {},
      );

      final exported =
          ZipDecoder().decodeBytes(await File(outputPath).readAsBytes());
      expect(exported.files.map((file) => file.name),
          containsAll(['database.db', 'settings.json']));
      expect(exported.files.any((file) => file.name == 'old.txt'), isFalse);
      await database.close();
    });

    test('本地导出制作失败时保留原有有效目标包', () async {
      final databasePath = path.join(tempDir.path, 'library.db');
      final settingsPath = path.join(tempDir.path, 'settings.json');
      final outputPath = path.join(tempDir.path, 'existing.zip');
      final imagePath = path.join(tempDir.path, 'missing-image.png');
      final database = await _createDatabase(
        databasePath,
        gamePath: path.join(tempDir.path, 'game'),
        title: 'Failed export test',
        imagePath: imagePath,
      );
      final previousArchive = Archive()
        ..addFile(ArchiveFile('keep.txt', 4, [107, 101, 101, 112]));
      final previousBytes = ZipEncoder().encode(previousArchive);
      await File(outputPath).writeAsBytes(previousBytes);

      await expectLater(
        DatabaseBackupWorkflowService().exportLocalBackup(
          database: database,
          databasePath: databasePath,
          settingsPath: settingsPath,
          outputPath: outputPath,
          imageMode: BackupImageMode.full,
          flushSettings: () async {},
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(await File(outputPath).readAsBytes(), previousBytes);
      final leftover = Directory(tempDir.path)
          .listSync()
          .whereType<Directory>()
          .where((directory) =>
              path.basename(directory.path).startsWith('.hgm-export-'));
      expect(leftover, isEmpty);
      await database.close();
    });

    test('本地导出拒绝数据库、SQLite sidecar、设置及设置备份路径', () async {
      final databasePath = path.join(tempDir.path, 'library.db');
      final settingsPath = path.join(tempDir.path, 'settings.json');
      await File(settingsPath).writeAsString('{}');
      await File('$settingsPath.bak').writeAsString('{}');
      final database = await _createDatabase(
        databasePath,
        gamePath: path.join(tempDir.path, 'game'),
        title: 'Protected export test',
      );
      final protectedPaths = [
        databasePath,
        path.join(tempDir.path, 'subdir', '..', 'library.db-wal'),
        '$databasePath-shm',
        '$databasePath-journal',
        settingsPath,
        '$settingsPath.bak',
      ];

      for (final outputPath in protectedPaths) {
        await expectLater(
          DatabaseBackupWorkflowService().exportLocalBackup(
            database: database,
            databasePath: databasePath,
            settingsPath: settingsPath,
            outputPath: outputPath,
            imageMode: BackupImageMode.none,
            flushSettings: () async {},
          ),
          throwsA(isA<FileSystemException>()),
          reason: '拒绝覆盖受保护文件：${path.basename(outputPath)}',
        );
      }

      expect(await _readGameTitle(databasePath), 'Protected export test');
      await database.close();
    });

    test('兼容纯数据库文件并保留现有设置', () async {
      final databasePath = path.join(tempDir.path, 'library.db');
      final importedPath = path.join(tempDir.path, 'imported.db');
      final settingsPath = path.join(tempDir.path, 'settings.json');
      await File(settingsPath).writeAsString('{"theme":"original"}');
      final existing = await _createDatabase(
        databasePath,
        gamePath: path.join(tempDir.path, 'original-game'),
        title: 'Original title',
      );
      await existing.close();
      final imported = await _createDatabase(
        importedPath,
        gamePath: path.join(tempDir.path, 'imported-game'),
        title: 'Imported title',
      );
      await imported.close();
      Database? activeDatabase = await databaseFactory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: DatabaseHelper.schemaVersion,
          onCreate: (db, _) => DatabaseHelper.createForTesting(db),
        ),
      );

      await DatabaseBackupWorkflowService().restoreFile(
        sourcePath: importedPath,
        isZip: false,
        databasePath: databasePath,
        settingsPath: settingsPath,
        flushSettings: () async {},
        reloadSettings: () async {},
        closeDatabase: () async {
          final database = activeDatabase;
          if (database?.isOpen == true) await database!.close();
          activeDatabase = null;
        },
        openDatabase: () async {
          activeDatabase ??= await databaseFactory.openDatabase(
            databasePath,
            options: OpenDatabaseOptions(
              version: DatabaseHelper.schemaVersion,
              onCreate: (db, _) => DatabaseHelper.createForTesting(db),
            ),
          );
          return activeDatabase!;
        },
        runMaintenance: (operation) => operation(),
        restoreImages: (_, __) async => {},
      );

      expect(await _readGameTitle(databasePath), 'Imported title');
      expect(jsonDecode(await File(settingsPath).readAsString()),
          {'theme': 'original'});
    });

    test('恢复 ZIP 后合并原图片并重载设置', () async {
      final databasePath = path.join(tempDir.path, 'library.db');
      final importedPath = path.join(tempDir.path, 'imported.db');
      final settingsPath = path.join(tempDir.path, 'settings.json');
      final imagePath = path.join(tempDir.path, 'existing.png');
      final gamePath = path.join(tempDir.path, 'game');
      await File(imagePath).writeAsBytes([5, 6, 7]);
      await File(settingsPath).writeAsString('{"theme":"original"}');
      final existing = await _createDatabase(
        databasePath,
        gamePath: gamePath,
        title: 'Original title',
        imagePath: imagePath,
      );
      await existing.close();
      final imported = await _createDatabase(
        importedPath,
        gamePath: gamePath,
        title: 'Imported title',
      );
      final snapshotPath = path.join(tempDir.path, 'imported-snapshot.db');
      await DatabaseBackupService.snapshotToFile(imported, snapshotPath);
      final databaseBytes = await File(snapshotPath).readAsBytes();
      await imported.close();

      final archive = Archive()
        ..addFile(
            ArchiveFile('database.db', databaseBytes.length, databaseBytes))
        ..addFile(ArchiveFile(
            'settings.json',
            utf8.encode('{"theme":"restored"}').length,
            utf8.encode('{"theme":"restored"}')));
      final zipPath = await _writeZip(tempDir, archive);
      Database? activeDatabase = await databaseFactory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: DatabaseHelper.schemaVersion,
          onCreate: (db, _) => DatabaseHelper.createForTesting(db),
        ),
      );
      var flushCount = 0;
      var reloadCount = 0;
      var maintenanceCount = 0;
      final workflow = DatabaseBackupWorkflowService();

      await workflow.restoreFile(
        sourcePath: zipPath,
        isZip: true,
        databasePath: databasePath,
        settingsPath: settingsPath,
        flushSettings: () async {
          flushCount++;
        },
        reloadSettings: () async {
          reloadCount++;
        },
        closeDatabase: () async {
          final database = activeDatabase;
          if (database?.isOpen == true) await database!.close();
          activeDatabase = null;
        },
        openDatabase: () async {
          activeDatabase ??= await databaseFactory.openDatabase(
            databasePath,
            options: OpenDatabaseOptions(
              version: DatabaseHelper.schemaVersion,
              onCreate: (db, _) => DatabaseHelper.createForTesting(db),
            ),
          );
          return activeDatabase!;
        },
        runMaintenance: (operation) async {
          maintenanceCount++;
          await operation();
        },
        restoreImages: (_, __) async => throw StateError('无图片清单时不应调用'),
      );

      expect(flushCount, 1);
      expect(reloadCount, 2);
      expect(maintenanceCount, 1);
      expect(jsonDecode(await File(settingsPath).readAsString()),
          {'theme': 'restored'});
      expect(await _readGameTitle(databasePath), 'Imported title');
      expect(await _readGameImagePath(databasePath), imagePath);
      expect(await File(imagePath).readAsBytes(), [5, 6, 7]);
    });

    test('还原图片后在同一数据库事务中替换文件和正文引用', () async {
      final databasePath = path.join(tempDir.path, 'library.db');
      final importedPath = path.join(tempDir.path, 'imported.db');
      final settingsPath = path.join(tempDir.path, 'settings.json');
      final oldImagePath = path.join(tempDir.path, 'old.png');
      final gamePath = path.join(tempDir.path, 'game');
      await File(oldImagePath).writeAsBytes([1, 2]);
      await File(settingsPath).writeAsString('{"theme":"original"}');
      final existing = await _createDatabase(
        databasePath,
        gamePath: gamePath,
        title: 'Original title',
        imagePath: oldImagePath,
      );
      await existing.update(
        'games',
        {'intro': 'Cover: $oldImagePath'},
      );
      await existing.close();
      final imported = await _createDatabase(
        importedPath,
        gamePath: gamePath,
        title: 'Imported title',
        imagePath: oldImagePath,
      );
      await imported.update(
        'games',
        {'intro': 'Cover: $oldImagePath'},
      );
      final snapshotPath = path.join(tempDir.path, 'image-snapshot.db');
      await DatabaseBackupService.snapshotToFile(imported, snapshotPath);
      final databaseBytes = await File(snapshotPath).readAsBytes();
      await imported.close();
      final settingsBytes = utf8.encode('{"theme":"restored"}');
      final archive = Archive()
        ..addFile(
            ArchiveFile('database.db', databaseBytes.length, databaseBytes))
        ..addFile(
            ArchiveFile('settings.json', settingsBytes.length, settingsBytes));
      await BackupImageService().addToArchive(archive, [oldImagePath]);
      final zipPath = await _writeZip(tempDir, archive);
      Database? activeDatabase = await databaseFactory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: DatabaseHelper.schemaVersion,
          onCreate: (db, _) => DatabaseHelper.createForTesting(db),
        ),
      );

      await DatabaseBackupWorkflowService().restoreFile(
        sourcePath: zipPath,
        isZip: true,
        databasePath: databasePath,
        settingsPath: settingsPath,
        flushSettings: () async {},
        reloadSettings: () async {},
        closeDatabase: () async {
          final database = activeDatabase;
          if (database?.isOpen == true) await database!.close();
          activeDatabase = null;
        },
        openDatabase: () async {
          activeDatabase ??= await databaseFactory.openDatabase(
            databasePath,
            options: OpenDatabaseOptions(
              version: DatabaseHelper.schemaVersion,
              onCreate: (db, _) => DatabaseHelper.createForTesting(db),
            ),
          );
          return activeDatabase!;
        },
        runMaintenance: (operation) => operation(),
        restoreImages: (extractedDirectory, manifest) async {
          expect(manifest, {oldImagePath: 'images/0000_old.png'});
          final restoredPaths = await BackupImageService().restoreFromDirectory(
            extractedDirectory,
            manifest,
            tempDir.path,
          );
          expect(restoredPaths, hasLength(1));
          return restoredPaths;
        },
      );

      final restoredImagePath = await _readGameImagePath(databasePath);
      expect(restoredImagePath, isNot(oldImagePath));
      expect(await _readGameIntro(databasePath), 'Cover: $restoredImagePath');
      expect(await File(restoredImagePath!).readAsBytes(), [1, 2]);
    });

    test('图片后处理失败时恢复原数据库和设置', () async {
      final databasePath = path.join(tempDir.path, 'library.db');
      final importedPath = path.join(tempDir.path, 'imported.db');
      final settingsPath = path.join(tempDir.path, 'settings.json');
      await File(settingsPath).writeAsString('{"theme":"original"}');
      final existing = await _createDatabase(
        databasePath,
        gamePath: path.join(tempDir.path, 'original-game'),
        title: 'Original title',
      );
      await existing.close();
      final imported = await _createDatabase(
        importedPath,
        gamePath: path.join(tempDir.path, 'imported-game'),
        title: 'Imported title',
      );
      final snapshotPath = path.join(tempDir.path, 'rollback-snapshot.db');
      await DatabaseBackupService.snapshotToFile(imported, snapshotPath);
      final databaseBytes = await File(snapshotPath).readAsBytes();
      await imported.close();
      final manifestBytes = utf8.encode(
        jsonEncode({'missing.png': 'images/missing.png'}),
      );
      final settingsBytes = utf8.encode('{"theme":"imported"}');
      final archive = Archive()
        ..addFile(
            ArchiveFile('database.db', databaseBytes.length, databaseBytes))
        ..addFile(
            ArchiveFile('settings.json', settingsBytes.length, settingsBytes))
        ..addFile(ArchiveFile(
            'images/manifest.json', manifestBytes.length, manifestBytes));
      final zipPath = await _writeZip(tempDir, archive);
      Database? activeDatabase = await databaseFactory.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: DatabaseHelper.schemaVersion,
          onCreate: (db, _) => DatabaseHelper.createForTesting(db),
        ),
      );

      await expectLater(
        DatabaseBackupWorkflowService().restoreFile(
          sourcePath: zipPath,
          isZip: true,
          databasePath: databasePath,
          settingsPath: settingsPath,
          flushSettings: () async {},
          reloadSettings: () async {},
          closeDatabase: () async {
            final database = activeDatabase;
            if (database?.isOpen == true) await database!.close();
            activeDatabase = null;
          },
          openDatabase: () async {
            activeDatabase ??= await databaseFactory.openDatabase(
              databasePath,
              options: OpenDatabaseOptions(
                version: DatabaseHelper.schemaVersion,
                onCreate: (db, _) => DatabaseHelper.createForTesting(db),
              ),
            );
            return activeDatabase!;
          },
          runMaintenance: (operation) => operation(),
          restoreImages: (_, __) async =>
              throw const FileSystemException('图片资源缺失'),
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(await _readGameTitle(databasePath), 'Original title');
      expect(jsonDecode(await File(settingsPath).readAsString()),
          {'theme': 'original'});
    });

    test('ZIP 缺少唯一数据库时在维护区间外拒绝', () async {
      final archive = Archive()
        ..addFile(ArchiveFile('settings.json', 2, utf8.encode('{}')));
      final zipPath = await _writeZip(tempDir, archive);
      var flushCount = 0;
      var maintenanceCount = 0;

      await expectLater(
        DatabaseBackupWorkflowService().restoreFile(
          sourcePath: zipPath,
          isZip: true,
          databasePath: path.join(tempDir.path, 'missing.db'),
          settingsPath: path.join(tempDir.path, 'settings.json'),
          flushSettings: () async {
            flushCount++;
          },
          reloadSettings: () async {},
          closeDatabase: () async {},
          openDatabase: () async => throw StateError('不应打开数据库'),
          runMaintenance: (operation) async {
            maintenanceCount++;
            await operation();
          },
          restoreImages: (_, __) async => {},
        ),
        throwsA(isA<FormatException>()),
      );
      expect(flushCount, 0);
      expect(maintenanceCount, 0);
    });
  });
}

Future<String> _writeZip(Directory directory, Archive archive) async {
  final zip = File(path.join(directory.path, 'backup.zip'));
  await zip.writeAsBytes(ZipEncoder().encode(archive));
  return zip.path;
}

class _InsertLiveImageAfterSnapshot extends BackupImageRecordService {
  final Database database;
  final int gameId;
  final String imagePath;
  var inserted = false;

  _InsertLiveImageAfterSnapshot(this.database, this.gameId, this.imagePath);

  @override
  Future<List<String>> referencedImagePaths(
    Database snapshotDatabase, {
    int limit = 50000,
  }) async {
    if (!inserted) {
      inserted = true;
      await database.insert('game_images', {
        'game_id': gameId,
        'image_path': imagePath,
        'sort_order': 1,
      });
    }
    return super.referencedImagePaths(snapshotDatabase, limit: limit);
  }
}

class _DeleteImageAfterSnapshot extends BackupImageRecordService {
  final String imagePath;

  _DeleteImageAfterSnapshot(this.imagePath);

  @override
  Future<List<String>> referencedImagePaths(
    Database snapshotDatabase, {
    int limit = 50000,
  }) async {
    await File(imagePath).delete();
    return super.referencedImagePaths(snapshotDatabase, limit: limit);
  }
}

Future<Database> _createDatabase(
  String databasePath, {
  required String gamePath,
  required String title,
  String? imagePath,
}) async {
  final database = await databaseFactory.openDatabase(
    databasePath,
    options: OpenDatabaseOptions(
      version: DatabaseHelper.schemaVersion,
      onCreate: (db, _) => DatabaseHelper.createForTesting(db),
    ),
  );
  final gameId = await database.insert('games', {
    'path': gamePath,
    'title': title,
    'source_url': 'https://example.test/game',
    'cover_index': 0,
  });
  if (imagePath != null) {
    await database.insert('game_images', {
      'game_id': gameId,
      'image_path': imagePath,
      'sort_order': 0,
    });
  }
  return database;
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

Future<String?> _readGameIntro(String databasePath) async {
  final database = await databaseFactory.openDatabase(
    databasePath,
    options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
  );
  try {
    final rows = await database.query('games', columns: ['intro']);
    return rows.single['intro'] as String?;
  } finally {
    await database.close();
  }
}
