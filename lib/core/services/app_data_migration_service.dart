import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../utils/app_paths.dart';
import '../utils/path_reference_rewriter.dart';
import 'app_logger.dart';

class AppDataMigrationService {
  static const markerFileName = '.app_data_migration_v1.json';

  final String? currentExecutableDirectory;
  final List<String>? candidateExecutableDirectories;
  final AppLogger _log;

  AppDataMigrationService({
    this.currentExecutableDirectory,
    this.candidateExecutableDirectories,
    AppLogger? logger,
  }) : _log = logger ?? AppLogger.instance;

  Future<AppDataMigrationResult> migrateIfNeeded() async {
    final currentDir =
        currentExecutableDirectory ?? path.dirname(Platform.resolvedExecutable);
    final currentRootPath = currentExecutableDirectory == null
        ? await AppPaths.rootDir
        : path.join(currentDir, 'hgame_manager_data');
    final currentRoot = Directory(currentRootPath);
    if (currentExecutableDirectory == null &&
        path.equals(currentRoot.path, AppPaths.portableRoot)) {
      return _migrateSelected(currentDir, currentRoot);
    }
    await currentRoot.parent.create(recursive: true);
    // 同一目标可能被两个安装同时启动；锁必须在根目录外，才能跨目录替换持续生效。
    final lock =
        await File(path.join(currentRoot.parent.path, '.hgm-migration.lock'))
            .open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive);
      return await _migrateSelected(currentDir, currentRoot);
    } finally {
      await lock.close();
    }
  }

  Future<AppDataMigrationResult> _migrateSelected(
      String currentDir, Directory currentRoot) async {
    final marker = File(path.join(currentRoot.path, markerFileName));
    final currentDatabase =
        File(path.join(currentRoot.path, 'hgame_manager.db'));
    final currentSettings =
        await _settingsState(currentRoot, restoreTo: currentRoot);
    if (currentSettings == _SettingsState.invalid) {
      throw FileSystemException('已选择的数据目录包含无效设置', currentRoot.path);
    }
    if (await currentDatabase.exists()) {
      await _validateApplicationDatabase(currentRoot);
      return const AppDataMigrationResult.none();
    }
    if (currentSettings == _SettingsState.populated ||
        currentSettings == _SettingsState.empty) {
      return const AppDataMigrationResult.none();
    }
    if (await marker.exists()) {
      throw FileSystemException('已迁移的数据目录缺少数据库和有效设置', currentRoot.path);
    }

    final source = await _findSource(currentDir, currentRoot.path);
    if (source == null) {
      return const AppDataMigrationResult.none();
    }

    final staging = await currentRoot.parent.createTemp('.hgm-app-data-stage-');
    final stagingRoot = Directory(path.join(staging.path, 'data'));
    Directory? previousRoot;
    var targetMoved = false;
    var keepRecoveryFiles = false;
    try {
      final copied = <String>[];
      if (await currentRoot.exists()) {
        copied.addAll(await _copyTree(currentRoot, stagingRoot,
            skipRootSelectionMarker: false, skipMigrationBackups: false));
        await _preserveTargetSidecars(currentRoot, stagingRoot);
      }
      copied.addAll(await _copyTree(source, stagingRoot,
          skipMigrationBackups: true, skipRootSelectionMarker: true));
      await _settingsState(source, restoreTo: stagingRoot, recoverEmpty: true);

      if (await File(path.join(source.path, 'hgame_manager.db')).exists()) {
        final snapshotPath = path.join(stagingRoot.path, 'hgame_manager.db');
        await _snapshotDatabase(
          source,
          Directory(path.join(staging.path, 'sqlite-source')),
          File(snapshotPath),
        );
        if (!copied.contains('hgame_manager.db')) {
          copied.add('hgame_manager.db');
        }
      }
      final hasDatabase =
          await File(path.join(stagingRoot.path, 'hgame_manager.db')).exists();
      if (!hasDatabase &&
          await _settingsState(stagingRoot) != _SettingsState.populated) {
        throw const FileSystemException('迁移暂存目录中没有有效应用数据');
      }

      final stagedMarker = File(path.join(stagingRoot.path, markerFileName));
      await stagedMarker.writeAsString(
        jsonEncode({
          'version': 1,
          'source': source.path,
          'target': currentRoot.path,
          // 原目录保留，可独立恢复。
          'backup': source.path,
          'copied': copied,
          'created_at': DateTime.now().toIso8601String(),
        }),
        flush: true,
      );
      await _rewriteMigratedPathsInStaging(
          stagingRoot, source.path, currentRoot.path);

      if (await currentRoot.exists()) {
        previousRoot = Directory(path.join(
            staging.path, 'previous-${DateTime.now().microsecondsSinceEpoch}'));
        await currentRoot.rename(previousRoot.path);
        targetMoved = true;
      }
      await stagingRoot.rename(currentRoot.path);
      if (previousRoot != null && await previousRoot.exists()) {
        try {
          await previousRoot.delete(recursive: true);
        } on FileSystemException catch (error) {
          _log.warning(
              'AppDataMigration', '迁移完成但旧目标暂存目录清理失败: ${error.runtimeType}');
        }
      }
      _log.info(
        'AppDataMigration',
        '应用数据迁移完成: source=${source.path}, target=${currentRoot.path}, '
            'backup=${source.path}, copied=${copied.length}',
      );
      return AppDataMigrationResult(
        source: source.path,
        target: currentRoot.path,
        backup: source.path,
        copied: copied,
      );
    } catch (error, stackTrace) {
      if (targetMoved && previousRoot != null) {
        try {
          if (await currentRoot.exists()) {
            throw FileSystemException('目标目录已重新出现，请手动检查两处文件', currentRoot.path);
          }
          if (await previousRoot.exists()) {
            await previousRoot.rename(currentRoot.path);
          }
        } on FileSystemException catch (rollbackError) {
          keepRecoveryFiles = true;
          throw FileSystemException(
              '应用数据迁移失败且目标回滚失败，原数据保留于 ${previousRoot.path}: '
              '${rollbackError.runtimeType}',
              currentRoot.path);
        }
      }
      _log.error(
        'AppDataMigration',
        '应用数据迁移失败: source=${source.path}, target=${currentRoot.path}',
        error,
        stackTrace,
      );
      if (error is FileSystemException) rethrow;
      throw FileSystemException(
          '应用数据迁移失败: ${error.runtimeType}', currentRoot.path);
    } finally {
      if (!keepRecoveryFiles && await staging.exists()) {
        try {
          await staging.delete(recursive: true);
        } on FileSystemException catch (error) {
          _log.warning('AppDataMigration', '迁移暂存目录清理失败: ${error.runtimeType}');
        }
      }
    }
  }

  Future<Directory?> _findSource(
      String currentDir, String currentRootPath) async {
    final candidates = candidateExecutableDirectories ??
        [
          currentExecutableDirectory == null
              ? AppPaths.portableRoot
              : currentDir
        ];
    for (final candidate in candidates) {
      final root = Directory(candidateExecutableDirectories == null
          ? candidate
          : path.join(candidate, 'hgame_manager_data'));
      if (_key(root.path) == _key(currentRootPath) || !await root.exists()) {
        continue;
      }
      final database = File(path.join(root.path, 'hgame_manager.db'));
      final settings = await _settingsState(root, recoverEmpty: true);
      if (settings == _SettingsState.invalid) {
        throw FileSystemException('旧数据目录包含无效设置', root.path);
      }
      if (await database.exists() || settings == _SettingsState.populated) {
        return root;
      }
    }
    return null;
  }

  Future<_SettingsState> _settingsState(Directory root,
      {Directory? restoreTo, bool recoverEmpty = false}) async {
    final file = File(path.join(root.path, 'settings.json'));
    final backup = File('${file.path}.bak');
    final primary = await file.exists()
        ? await _readSettingsState(file)
        : _SettingsState.missing;
    if (primary == _SettingsState.populated ||
        (primary == _SettingsState.empty && !recoverEmpty) ||
        !await backup.exists()) {
      return primary;
    }
    final secondary = await _readSettingsState(backup);
    if (secondary == _SettingsState.invalid) {
      return primary == _SettingsState.missing ? secondary : primary;
    }
    if (restoreTo != null &&
        (primary != _SettingsState.empty ||
            secondary == _SettingsState.populated)) {
      await _writeJsonSafely(File(path.join(restoreTo.path, 'settings.json')),
          await backup.readAsString());
    }
    return secondary;
  }

  Future<_SettingsState> _readSettingsState(File file) async {
    if (await file.length() == 0) return _SettingsState.invalid;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return _SettingsState.invalid;
      return decoded.isEmpty ? _SettingsState.empty : _SettingsState.populated;
    } on FileSystemException {
      rethrow;
    } on FormatException {
      return _SettingsState.invalid;
    }
  }

  Future<void> _validateApplicationDatabase(Directory root) async {
    final file = File(path.join(root.path, 'hgame_manager.db'));
    if (await file.length() < 100) {
      throw FileSystemException('数据库文件为空或不完整', file.path);
    }
    Database? database;
    try {
      database = await databaseFactory.openDatabase(file.path,
          options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
      await _requireApplicationSchema(database, file);
    } on FileSystemException {
      rethrow;
    } catch (error) {
      throw FileSystemException('数据库无法打开: ${error.runtimeType}', file.path);
    } finally {
      await database?.close();
    }
  }

  Future<void> _validateSnapshotDatabase(Directory root) async {
    final file = File(path.join(root.path, 'hgame_manager.db'));
    if (await file.length() < 100) {
      throw FileSystemException('数据库快照不完整', file.path);
    }
    Database? database;
    try {
      database = await databaseFactory.openDatabase(file.path,
          options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
      final integrity = await database.rawQuery('PRAGMA quick_check');
      if (integrity.length != 1 || integrity.single.values.single != 'ok') {
        throw FileSystemException('迁移数据库完整性检查失败', file.path);
      }
      await _requireApplicationSchema(database, file);
    } on FileSystemException {
      rethrow;
    } catch (error) {
      throw FileSystemException('迁移数据库快照无法读取: ${error.runtimeType}', file.path);
    } finally {
      await database?.close();
    }
  }

  Future<void> _requireApplicationSchema(Database database, File file) async {
    final tables = await database
        .rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
    final names = tables.map((row) => row['name']).toSet();
    if (!names
        .containsAll(['games', 'tags', 'game_images', 'game_tag_relation'])) {
      throw FileSystemException('文件不是有效的游戏库', file.path);
    }
  }

  Future<void> _snapshotDatabase(
    Directory source,
    Directory isolatedSource,
    File destination,
  ) async {
    final sourceFile = File(path.join(source.path, 'hgame_manager.db'));
    final sourceWal = File('${sourceFile.path}-wal');
    final sourceJournal = File('${sourceFile.path}-journal');
    if (await sourceJournal.exists()) {
      throw FileSystemException('旧数据库正使用回滚日志，请关闭其他实例后重试', sourceJournal.path);
    }
    await isolatedSource.create(recursive: true);
    final isolatedFile =
        File(path.join(isolatedSource.path, 'hgame_manager.db'));
    final isolatedWal = File('${isolatedFile.path}-wal');
    await sourceFile.copy(isolatedFile.path);
    final hadWal = await sourceWal.exists();
    if (hadWal) await sourceWal.copy(isolatedWal.path);

    final sourceDigest = await _fileDigest(sourceFile);
    final isolatedDigest = await _fileDigest(isolatedFile);
    final sourceWalStillExists = await sourceWal.exists();
    final sourceWalDigest =
        sourceWalStillExists ? await _fileDigest(sourceWal) : null;
    final isolatedWalDigest =
        await isolatedWal.exists() ? await _fileDigest(isolatedWal) : null;
    if (sourceDigest != isolatedDigest ||
        hadWal != sourceWalStillExists ||
        sourceWalDigest != isolatedWalDigest ||
        await sourceJournal.exists()) {
      throw FileSystemException('旧数据库迁移时发生并发写入，请关闭其他实例后重试', sourceFile.path);
    }

    Database? database;
    try {
      database = await databaseFactory.openDatabase(isolatedFile.path,
          options: OpenDatabaseOptions(singleInstance: false));
      final integrity = await database.rawQuery('PRAGMA quick_check');
      if (integrity.length != 1 || integrity.single.values.single != 'ok') {
        throw FileSystemException('SQLite 一致性快照前完整性检查失败', sourceFile.path);
      }
      await _requireApplicationSchema(database, sourceFile);
      await database.execute('VACUUM INTO ?', [destination.path]);
    } catch (error) {
      if (error is FileSystemException) rethrow;
      throw FileSystemException(
          '无法为旧数据库建立一致性快照: ${error.runtimeType}', sourceFile.path);
    } finally {
      await database?.close();
    }
    await _validateSnapshotDatabase(Directory(destination.parent.path));
  }

  Future<String> _fileDigest(File file) async =>
      (await sha256.bind(file.openRead()).single).toString();

  Future<void> _preserveTargetSidecars(
      Directory root, Directory staging) async {
    final backupName =
        'target-sidecars-${DateTime.now().microsecondsSinceEpoch}';
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final original = File('${root.path}/hgame_manager.db$suffix');
      if (!await original.exists()) continue;
      final retained = File(path.join(staging.path, 'migration_backups',
          backupName, 'hgame_manager.db$suffix'));
      await retained.parent.create(recursive: true);
      await original.copy(retained.path);
    }
  }

  Future<List<String>> _copyTree(
    Directory source,
    Directory target, {
    bool skipRootSelectionMarker = false,
    bool skipMigrationBackups = true,
  }) async {
    final copied = <String>[];
    await target.create(recursive: true);
    await for (final entity
        in source.list(recursive: true, followLinks: false)) {
      final relative = path.relative(entity.path, from: source.path);
      if (relative == markerFileName ||
          (skipRootSelectionMarker &&
              relative == AppPaths.rootSelectionFileName) ||
          relative == 'hgame_manager.db' ||
          relative == 'hgame_manager.db-wal' ||
          relative == 'hgame_manager.db-shm' ||
          relative == 'hgame_manager.db-journal' ||
          (skipMigrationBackups &&
              relative.startsWith('migration_backups${path.separator}')) ||
          relative.startsWith('.hgm-app-data-stage-')) {
        continue;
      }
      final targetPath = path.join(target.path, relative);
      if (entity is Directory) {
        await Directory(targetPath).create(recursive: true);
        continue;
      }
      if (entity is! File) continue;
      final targetFile = File(targetPath);
      if (await targetFile.exists()) continue;
      await targetFile.parent.create(recursive: true);
      final pending = File('$targetPath.migration-tmp');
      await entity.copy(pending.path);
      await pending.rename(targetPath);
      copied.add(relative);
    }
    return copied;
  }

  static String _key(String value) =>
      path.normalize(value).replaceAll('\\', '/').toLowerCase();

  /// 迁移后数据库中的应用管理图片仍指向旧 exe 目录，需要改为新目录。
  static Future<void> rewriteMigratedPaths(Database db) async {
    final root = await AppPaths.rootDir;
    await _rewriteMigratedPathsAtRoot(Directory(root), db: db);
  }

  static Future<void> _rewriteMigratedPathsInStaging(
    Directory root,
    String sourceRoot,
    String targetRoot,
  ) async {
    final databaseFile = File(path.join(root.path, 'hgame_manager.db'));
    final database = await databaseFile.exists()
        ? await databaseFactory.openDatabase(databaseFile.path,
            options: OpenDatabaseOptions(singleInstance: false))
        : null;
    try {
      await _rewriteMigratedPathsAtRoot(root,
          db: database, sourceOverride: sourceRoot, targetOverride: targetRoot);
    } finally {
      await database?.close();
    }
  }

  static Future<void> _rewriteMigratedPathsAtRoot(
    Directory root, {
    required Database? db,
    String? sourceOverride,
    String? targetOverride,
  }) async {
    final marker = File(path.join(root.path, markerFileName));
    if (!await marker.exists()) return;

    Map<String, dynamic> data;
    try {
      data = jsonDecode(await marker.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (data['paths_rewritten'] == true) return;
    final source = sourceOverride ?? data['source'] as String?;
    final target = targetOverride ?? data['target'] as String?;
    if (source == null || target == null || _key(source) == _key(target)) {
      if (sourceOverride != null && targetOverride != null) {
        data['paths_rewritten'] = true;
        await _writeJsonSafely(marker, jsonEncode(data));
      }
      return;
    }

    var updated = 0;
    await db?.transaction((txn) async {
      final tables = await txn.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name='game_images'",
      );
      if (tables.isEmpty) return;
      final rows =
          await txn.query('game_images', columns: ['id', 'image_path']);
      for (final row in rows) {
        final id = row['id'];
        final oldPath = row['image_path'] as String?;
        if (id == null || oldPath == null) {
          continue;
        }
        final newPath =
            PathReferenceRewriter.relocateLocalPath(oldPath, source, target);
        if (newPath == oldPath) continue;
        await txn.update('game_images', {'image_path': newPath},
            where: 'id = ?', whereArgs: [id]);
        updated++;
      }
      final schema = await txn.rawQuery('PRAGMA table_info(games)');
      final columns = ['intro', 'features', 'changelog', 'guide']
          .where((column) => schema.any((row) => row['name'] == column))
          .toList();
      if (columns.isEmpty) return;
      int? lastId;
      while (true) {
        final games = await txn.query('games',
            columns: ['id', ...columns],
            where: lastId == null ? null : 'id > ?',
            whereArgs: lastId == null ? null : [lastId],
            orderBy: 'id',
            limit: 100);
        if (games.isEmpty) break;
        for (final game in games) {
          lastId = game['id'] as int;
          final changes = <String, Object?>{};
          for (final column in columns) {
            final text = game[column] as String?;
            final rewritten =
                PathReferenceRewriter.relocateReferences(text, source, target);
            if (text != rewritten) changes[column] = rewritten;
          }
          if (changes.isNotEmpty)
            await txn
                .update('games', changes, where: 'id = ?', whereArgs: [lastId]);
        }
      }
    });

    for (final name in ['settings.json', 'settings.json.bak']) {
      final file = File(path.join(root.path, name));
      if (!await file.exists()) continue;
      Object? settings;
      try {
        settings = jsonDecode(await file.readAsString());
      } on FormatException {
        continue;
      }
      if (settings is! Map<String, dynamic>) continue;
      final fonts = settings['custom_fonts'];
      if (fonts is! String || fonts.isEmpty) continue;
      final rewritten = fonts
          .split(',')
          .map((font) =>
              PathReferenceRewriter.relocateLocalPath(font, source, target))
          .join(',');
      if (fonts != rewritten) {
        settings['custom_fonts'] = rewritten;
        await _writeJsonSafely(file, jsonEncode(settings));
      }
    }

    final backupDir =
        Directory(path.join(root.path, 'cleared_metadata_backups'));
    if (await backupDir.exists()) {
      await for (final entity in backupDir.list(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        final content = await entity.readAsString();
        final rewritten =
            PathReferenceRewriter.relocateReferences(content, source, target) ??
                content;
        if (rewritten != content) {
          await _writeJsonSafely(entity, rewritten);
        }
      }
    }

    data['paths_rewritten'] = true;
    data['updated_image_references'] = updated;
    await _writeJsonSafely(marker, jsonEncode(data));
    AppLogger.instance.info(
      'AppDataMigration',
      '已修正迁移后的图片引用: source=$source, target=$target, updated=$updated',
    );
  }

  static Future<void> _writeJsonSafely(
      File destination, String contents) async {
    final temporary = File('${destination.path}.rewrite-tmp');
    if (await temporary.exists()) await temporary.delete();
    try {
      await temporary.writeAsString(contents, flush: true);
      if (await destination.exists()) {
        final previous = File('${destination.path}.rewrite-previous');
        if (await previous.exists()) await previous.delete();
        await destination.rename(previous.path);
        try {
          await temporary.rename(destination.path);
          await previous.delete();
        } on FileSystemException {
          if (!await destination.exists() && await previous.exists()) {
            await previous.rename(destination.path);
          }
          rethrow;
        }
      } else {
        await temporary.rename(destination.path);
      }
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}

class AppDataMigrationResult {
  final String? source;
  final String? target;
  final String? backup;
  final List<String> copied;

  const AppDataMigrationResult({
    this.source,
    this.target,
    this.backup,
    this.copied = const [],
  });

  const AppDataMigrationResult.none()
      : source = null,
        target = null,
        backup = null,
        copied = const [];

  bool get migrated => source != null;
}

enum _SettingsState { missing, empty, populated, invalid }
