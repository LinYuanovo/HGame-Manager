import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../models/models.dart';
import 'archive_io_service.dart';
import 'backup_image_record_service.dart';
import 'backup_image_service.dart';
import 'database_backup_service.dart';

enum BackupImageMode { none, full, incremental }

typedef BackupMaintenanceRunner = Future<void> Function(
    Future<void> Function() operation);
typedef BackupImageRestorer = Future<Map<String, String>> Function(
  String extractedDirectory,
  Map<String, String> manifest,
);

/// 统一编排本地与 WebDAV 整库备份归档和还原。
class DatabaseBackupWorkflowService {
  final BackupImageService _imageService;
  final BackupImageRecordService _recordService;

  DatabaseBackupWorkflowService({
    BackupImageService? imageService,
    BackupImageRecordService? recordService,
  })  : _imageService = imageService ?? BackupImageService(),
        _recordService = recordService ?? BackupImageRecordService();

  Future<void> exportLocalBackup({
    required Database database,
    required String databasePath,
    required String settingsPath,
    required String outputPath,
    required BackupImageMode imageMode,
    required Future<void> Function() flushSettings,
  }) async {
    await _validateLocalExportTarget(
      outputPath,
      databasePath: databasePath,
      settingsPath: settingsPath,
    );

    final target = File(path.absolute(outputPath));
    await target.parent.create(recursive: true);
    final staging = await target.parent.createTemp('.hgm-export-');
    var keepStaging = false;
    try {
      final pending = File(path.join(staging.path, 'backup.zip'));
      await createArchiveFile(
        database: database,
        settingsPath: settingsPath,
        outputPath: pending.path,
        imageMode: imageMode,
        flushSettings: flushSettings,
      );

      final previous = File(path.join(staging.path, 'previous.zip'));
      final hadPrevious = await target.exists();
      if (hadPrevious) await target.rename(previous.path);
      try {
        await pending.rename(target.path);
      } catch (_) {
        if (hadPrevious && await previous.exists()) {
          try {
            await previous.rename(target.path);
          } catch (error) {
            keepStaging = true;
            throw FileSystemException(
              '导出发布失败，旧备份保留在 ${previous.path}：$error',
            );
          }
        }
        rethrow;
      }
    } finally {
      if (!keepStaging && await staging.exists()) {
        await staging.delete(recursive: true);
      }
    }
  }

  Future<void> _validateLocalExportTarget(
    String outputPath, {
    required String databasePath,
    required String settingsPath,
  }) async {
    final target = path.canonicalize(path.absolute(outputPath));
    final protectedPaths = [
      databasePath,
      '$databasePath-wal',
      '$databasePath-shm',
      '$databasePath-journal',
      settingsPath,
      '$settingsPath.bak',
    ];
    for (final protectedPath in protectedPaths) {
      final protected = path.canonicalize(path.absolute(protectedPath));
      if (path.equals(target, protected)) {
        throw const FileSystemException('导出位置不能覆盖数据库、设置或其备份文件');
      }
      if (await FileSystemEntity.type(outputPath, followLinks: false) !=
              FileSystemEntityType.notFound &&
          await FileSystemEntity.type(protectedPath, followLinks: false) !=
              FileSystemEntityType.notFound &&
          await FileSystemEntity.identical(outputPath, protectedPath)) {
        throw const FileSystemException('导出位置指向数据库、设置或其备份文件');
      }
    }
  }

  Future<List<BackupImageAsset>> createArchiveFile({
    required Database database,
    required String settingsPath,
    required String outputPath,
    required BackupImageMode imageMode,
    required Future<void> Function() flushSettings,
  }) async {
    await flushSettings();
    final staging = await Directory.systemTemp.createTemp('hgm_full_backup_');
    try {
      final databaseSnapshotPath = path.join(staging.path, 'database.db');
      await DatabaseBackupService.snapshotToFile(
          database, databaseSnapshotPath);
      final snapshotDatabase = await databaseFactory.openDatabase(
        databaseSnapshotPath,
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
      );

      final sources = <ArchiveFileSource>[
        ArchiveFileSource(
          sourcePath: databaseSnapshotPath,
          archivePath: 'database.db',
          store: true,
        ),
      ];
      final assets = <BackupImageAsset>[];
      try {
        final referencedPaths = imageMode == BackupImageMode.none
            ? <String>[]
            : await _recordService.referencedImagePaths(
                snapshotDatabase,
                limit: ArchiveIoService.maxEntries,
              );
        if (imageMode == BackupImageMode.full) {
          final imageEntries =
              await _imageService.fullImageArchivePaths(referencedPaths);
          for (final entry in imageEntries.entries) {
            sources.add(ArchiveFileSource(
              sourcePath: entry.key,
              archivePath: entry.value,
              store: true,
            ));
          }
          final manifestPath = path.join(staging.path, 'image_manifest.json');
          await _writeManifest(manifestPath, imageEntries);
          sources.add(ArchiveFileSource(
            sourcePath: manifestPath,
            archivePath: 'images/manifest.json',
            store: true,
          ));
        } else if (imageMode == BackupImageMode.incremental) {
          final manifest =
              await _imageService.createIncrementalManifest(referencedPaths);
          assets.addAll(manifest.assets);
          final manifestPath = path.join(staging.path, 'image_manifest.json');
          await _writeManifest(manifestPath, manifest.paths);
          sources.add(ArchiveFileSource(
            sourcePath: manifestPath,
            archivePath: 'images/manifest.json',
            store: true,
          ));
        }
      } finally {
        await snapshotDatabase.close();
      }

      final settingsFile = File(settingsPath);
      if (await settingsFile.exists()) {
        final settingsSnapshot = path.join(staging.path, 'settings.json');
        if (await settingsFile.length() > ArchiveIoService.maxManifestBytes ||
            await (await settingsFile.copy(settingsSnapshot)).length() >
                ArchiveIoService.maxManifestBytes) {
          throw const FormatException('备份设置文件超过大小限制');
        }
        sources.add(ArchiveFileSource(
          sourcePath: settingsSnapshot,
          archivePath: 'settings.json',
          store: true,
        ));
      }

      await ArchiveIoService.createZipFromFiles(
        files: sources,
        outputPath: outputPath,
      );
      for (final asset in assets) {
        if (await FileSystemEntity.type(asset.filePath, followLinks: false) !=
            FileSystemEntityType.file) {
          throw FileSystemException(
            '备份图片在创建期间丢失或不是普通文件',
            asset.filePath,
          );
        }
      }
      return List.unmodifiable(assets);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<void> restoreFile({
    required String sourcePath,
    required bool isZip,
    required String databasePath,
    required String settingsPath,
    required Future<void> Function() flushSettings,
    required Future<void> Function() reloadSettings,
    required Future<void> Function() closeDatabase,
    required Future<Database> Function() openDatabase,
    required BackupMaintenanceRunner runMaintenance,
    required BackupImageRestorer restoreImages,
  }) async {
    if (await FileSystemEntity.type(sourcePath, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('备份来源不是普通文件');
    }
    final input = File(sourcePath);
    final length = await input.length();
    if (length > ArchiveIoService.maxArchiveBytes) {
      throw const FormatException('备份文件超过 500 MiB 限制');
    }
    final staging = await Directory.systemTemp.createTemp('hgm_restore_');
    try {
      String databaseSourcePath;
      String? settingsSourcePath;
      Map<String, String> manifest = const {};
      if (isZip) {
        final extracted = await ArchiveIoService.validateAndExtract(
          zipPath: sourcePath,
          destinationDirectory: path.join(staging.path, 'unpacked'),
        );
        if (extracted
                .where((entry) =>
                    path.basename(entry) == 'database.db' &&
                    !entry.endsWith('/'))
                .length !=
            1) {
          throw const FormatException('备份必须包含且仅包含一份 database.db');
        }
        final databaseEntry = extracted.singleWhere(
          (entry) => entry == 'database.db',
          orElse: () => throw const FormatException('备份缺少根目录 database.db'),
        );
        databaseSourcePath = path.join(staging.path, 'unpacked', databaseEntry);
        final settingsEntries =
            extracted.where((entry) => entry == 'settings.json').toList();
        if (settingsEntries.length > 1) {
          throw const FormatException('备份设置条目重复');
        }
        if (settingsEntries.isNotEmpty) {
          settingsSourcePath =
              path.join(staging.path, 'unpacked', 'settings.json');
          if (await File(settingsSourcePath).length() >
              ArchiveIoService.maxManifestBytes) {
            throw const FormatException('备份设置文件超过大小限制');
          }
        }
        final manifestEntries = extracted
            .where((entry) => entry == 'images/manifest.json')
            .toList();
        if (manifestEntries.length > 1) {
          throw const FormatException('备份图片清单重复');
        }
        if (manifestEntries.isNotEmpty) {
          manifest = await _readManifest(
            File(
                path.join(staging.path, 'unpacked', 'images', 'manifest.json')),
          );
        }
      } else {
        databaseSourcePath = sourcePath;
      }

      await flushSettings();
      try {
        await runMaintenance(() async {
          final preservedImages =
              await _recordService.capture(await openDatabase());
          await DatabaseBackupService.restore(
            databasePath: databasePath,
            databaseSourcePath: databaseSourcePath,
            settingsPath: settingsPath,
            settingsBytes: settingsSourcePath == null
                ? null
                : await File(settingsSourcePath).readAsBytes(),
            closeDatabase: closeDatabase,
            afterRestore: () async {
              await reloadSettings();
              final restoredDatabase = await openDatabase();
              try {
                await restoredDatabase.query(
                  'games',
                  columns: [
                    ...Game(path: '').toMap().keys,
                    'id',
                    'guide',
                    'save_path',
                    'review',
                    'maker',
                    'maker_url',
                    'cleared_backup_path',
                  ],
                  limit: 1,
                );
                if (manifest.isNotEmpty) {
                  Map<String, String>? restoredPaths;
                  try {
                    restoredPaths = await restoreImages(
                      path.join(staging.path, 'unpacked'),
                      manifest,
                    );
                    if (restoredPaths.length != manifest.length ||
                        !restoredPaths.keys
                            .toSet()
                            .containsAll(manifest.keys)) {
                      throw const FileSystemException('备份图片恢复不完整');
                    }
                    await _recordService.replaceReferences(
                      restoredDatabase,
                      restoredPaths,
                    );
                  } catch (_) {
                    for (final restoredPath
                        in restoredPaths?.values ?? const <String>[]) {
                      if (!path.basename(restoredPath).startsWith('backup_')) {
                        continue;
                      }
                      final file = File(restoredPath);
                      if (await file.exists()) await file.delete();
                    }
                    rethrow;
                  }
                } else {
                  await _recordService.merge(restoredDatabase, preservedImages);
                }
              } finally {
                await closeDatabase();
              }
            },
          );
        });
      } finally {
        await reloadSettings();
      }
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<Map<String, String>> _readManifest(File file) {
    final manifestPath = file.path;
    return Isolate.run(() async {
      final manifestFile = File(manifestPath);
      if (await manifestFile.length() > ArchiveIoService.maxManifestBytes) {
        throw const FormatException('备份图片清单超过大小限制');
      }
      final decoded = jsonDecode(await manifestFile.readAsString());
      if (decoded is! Map) throw const FormatException('备份图片清单格式错误');
      final manifest = <String, String>{};
      for (final entry in decoded.entries) {
        if (entry.key is! String || entry.value is! String) {
          throw const FormatException('备份图片清单格式错误');
        }
        final source = entry.key as String;
        final member = (entry.value as String).replaceAll('\\', '/');
        final filename = member.split('/').last;
        if (member.split('/').first != 'images' ||
            member.split('/').length != 2 ||
            source.isEmpty ||
            filename.isEmpty ||
            filename == '.' ||
            filename == '..' ||
            filename.endsWith('.') ||
            filename.endsWith(' ') ||
            RegExp(r'[<>:"|?*\x00-\x1f]').hasMatch(filename) ||
            RegExp(r'^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])(?:\.|$)',
                    caseSensitive: false)
                .hasMatch(filename) ||
            member == 'images/manifest.json' ||
            manifest.length >= ArchiveIoService.maxEntries) {
          throw const FormatException('备份图片清单包含非法路径');
        }
        manifest[source] = member;
      }
      return manifest;
    });
  }

  static Future<void> _writeManifest(
    String destination,
    Map<String, String> manifest,
  ) =>
      Isolate.run(() async {
        final bytes = utf8.encode(jsonEncode(manifest));
        if (bytes.length > ArchiveIoService.maxManifestBytes ||
            manifest.length > ArchiveIoService.maxEntries) {
          throw const FormatException('备份图片清单超过资源限制');
        }
        await File(destination).writeAsBytes(bytes);
      });
}
