import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/backup_service.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:path/path.dart' as path;

Future<File> _writeZip(
  Directory directory,
  String name,
  Map<String, List<int>> files,
) async {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  final bytes = ZipEncoder().encode(archive);
  final file = File(path.join(directory.path, name));
  await file.writeAsBytes(bytes);
  return file;
}

void main() {
  group('BackupService', () {
    late Directory tempDir;
    late BackupService service;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hgm_backup_test_');
      service = BackupService();
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('uses HGMDatas backup directory', () {
      expect(
        service.getBackupDir(tempDir.path).path,
        path.join(tempDir.path, 'HGMDatas', 'backup'),
      );
    });

    test('migrates old HGMBackup before listing backups', () async {
      final oldDir = await Directory(path.join(tempDir.path, 'HGMBackup'))
          .create(recursive: true);
      await File(path.join(oldDir.path, '2026-01-01 12-00.zip'))
          .writeAsBytes([1, 2, 3]);

      final entries = await service.listBackups(tempDir.path);

      expect(entries, hasLength(1));
      expect(entries.single.fileName, '2026-01-01 12-00.zip');
      expect(await Directory(path.join(tempDir.path, 'HGMBackup')).exists(),
          isFalse);
      expect(
        await File(path.join(
          GameDataPaths.backupDir(tempDir.path).path,
          '2026-01-01 12-00.zip',
        )).exists(),
        isTrue,
      );
    });

    test('损坏的 ZIP 不覆盖存档或生成保护备份', () async {
      final gamePath = path.join(tempDir.path, 'game');
      final savePath = path.join(tempDir.path, 'saves');
      await Directory(gamePath).create();
      await Directory(savePath).create();
      final saveFile = File(path.join(savePath, 'slot.dat'));
      await saveFile.writeAsString('original');
      final damagedZip = File(path.join(tempDir.path, 'damaged.zip'));
      await damagedZip.writeAsBytes([0, 1, 2, 3]);

      final restored = await service.restoreBackup(
        gamePath: gamePath,
        backupFilePath: damagedZip.path,
        savePath: savePath,
      );

      expect(restored, isFalse);
      expect(await saveFile.readAsString(), 'original');
      expect(await GameDataPaths.backupDir(gamePath).exists(), isFalse);
    });

    test('保护备份创建失败不覆盖现有存档', () async {
      final gamePath = path.join(tempDir.path, 'game');
      final savePath = path.join(tempDir.path, 'saves');
      await Directory(gamePath).create();
      await Directory(savePath).create();
      final saveFile = File(path.join(savePath, 'slot.dat'));
      await saveFile.writeAsString('original');
      final sourceZip = await _writeZip(
        tempDir,
        'source.zip',
        {'slot.dat': 'replacement'.codeUnits},
      );
      await Directory(path.join(
        GameDataPaths.backupDir(gamePath).path,
        '还原前备份.zip',
      )).create(recursive: true);

      final restored = await service.restoreBackup(
        gamePath: gamePath,
        backupFilePath: sourceZip.path,
        savePath: savePath,
      );

      expect(restored, isFalse);
      expect(await saveFile.readAsString(), 'original');
    });

    test('多文件还原中断时回滚已替换和新建文件', () async {
      final gamePath = path.join(tempDir.path, 'game');
      final savePath = path.join(tempDir.path, 'saves');
      await Directory(gamePath).create();
      await Directory(savePath).create();
      final saveFile = File(path.join(savePath, 'slot.dat'));
      await saveFile.writeAsString('original');
      await File(path.join(savePath, 'blocked')).writeAsString('file');
      final sourceZip = await _writeZip(
        tempDir,
        'source.zip',
        {
          'slot.dat': 'replacement'.codeUnits,
          'added/new.dat': 'new'.codeUnits,
          'blocked/child.dat': 'new'.codeUnits,
        },
      );

      final restored = await service.restoreBackup(
        gamePath: gamePath,
        backupFilePath: sourceZip.path,
        savePath: savePath,
      );

      expect(restored, isFalse);
      expect(await saveFile.readAsString(), 'original');
      expect(await File(path.join(savePath, 'added', 'new.dat')).exists(),
          isFalse);
      expect(await Directory(path.join(savePath, 'added')).exists(), isFalse);
      expect(await File(path.join(savePath, 'blocked')).readAsString(), 'file');
      final restoreArtifacts =
          await Directory(tempDir.path).list().where((entry) {
        final name = path.basename(entry.path);
        return name.startsWith('.save-restore-') ||
            name.startsWith('.save-rollback-');
      }).toList();
      expect(restoreArtifacts, isEmpty);
      final protectionFile = File(path.join(
        GameDataPaths.backupDir(gamePath).path,
        '还原前备份.zip',
      ));
      expect(await protectionFile.exists(), isTrue);
    });

    test('成功还原时覆盖归档文件并保留未列出的现有文件', () async {
      final gamePath = path.join(tempDir.path, 'game');
      final savePath = path.join(tempDir.path, 'saves');
      await Directory(gamePath).create();
      await Directory(savePath).create();
      final saveFile = File(path.join(savePath, 'slot.dat'));
      final extraFile = File(path.join(savePath, 'extra.dat'));
      await saveFile.writeAsString('old');
      await extraFile.writeAsString('keep');
      final sourceZip = await _writeZip(
        tempDir,
        'source.zip',
        {'slot.dat': 'new'.codeUnits},
      );

      final restored = await service.restoreBackup(
        gamePath: gamePath,
        backupFilePath: sourceZip.path,
        savePath: savePath,
      );

      expect(restored, isTrue);
      expect(await saveFile.readAsString(), 'new');
      expect(await extraFile.readAsString(), 'keep');
    });

    test('无存档路径元数据的旧版 ZIP 仍可还原', () async {
      final gamePath = path.join(tempDir.path, 'game');
      final savePath = path.join(tempDir.path, 'saves');
      await Directory(gamePath).create();
      final sourceZip = await _writeZip(
        tempDir,
        'legacy.zip',
        {'profile/slot.dat': 'legacy'.codeUnits},
      );

      final restored = await service.restoreBackup(
        gamePath: gamePath,
        backupFilePath: sourceZip.path,
        savePath: savePath,
      );

      expect(restored, isTrue);
      expect(
        await File(path.join(savePath, 'profile', 'slot.dat')).readAsString(),
        'legacy',
      );
    });

    test('合法空 ZIP 仍可读取', () async {
      final gamePath = path.join(tempDir.path, 'game');
      final savePath = path.join(tempDir.path, 'saves');
      await Directory(gamePath).create();
      final sourceZip = await _writeZip(tempDir, 'empty.zip', {});

      final restored = await service.restoreBackup(
        gamePath: gamePath,
        backupFilePath: sourceZip.path,
        savePath: savePath,
      );

      expect(restored, isTrue);
    });

    test('还原目标包含备份源时拒绝覆盖源 ZIP', () async {
      final gamePath = path.join(tempDir.path, 'game');
      final savePath = path.join(tempDir.path, 'saves');
      await Directory(gamePath).create();
      await Directory(savePath).create();
      final sourceZip = await _writeZip(
        Directory(savePath),
        'source.zip',
        {'source.zip': 'payload'.codeUnits},
      );
      final sourceBytes = await sourceZip.readAsBytes();

      final restored = await service.restoreBackup(
        gamePath: gamePath,
        backupFilePath: sourceZip.path,
        savePath: savePath,
      );

      expect(restored, isFalse);
      expect(await sourceZip.readAsBytes(), sourceBytes);
    });
  });
}
