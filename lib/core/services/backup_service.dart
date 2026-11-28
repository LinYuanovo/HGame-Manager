// lib/core/services/backup_service.dart
import 'dart:io';
import 'package:path/path.dart' as p;
import '../models/backup_entry.dart';
import '../utils/game_data_paths.dart';
import 'app_logger.dart';
import 'archive_io_service.dart';
import 'game_data_migration_service.dart';

/// 存档备份服务
/// 负责本地备份的创建、还原、删除、重命名、导入
class BackupService {
  /// zip 内的存档位置元数据文件名
  static const String _metaFileName = 'save_location.txt';

  /// 自动导入的"存档"文件夹备份名称（不含 .zip）
  static const String _autoImportName = '导入存档';

  /// 还原前自动备份的名称前缀
  static const String _preRestorePrefix = '还原前备份';

  /// 获取游戏的 HGMDatas/backup 目录
  Directory getBackupDir(String gamePath) {
    return GameDataPaths.backupDir(gamePath);
  }

  Future<Directory> _ensureBackupDir(String gamePath) async {
    await GameDataMigrationService().migrateGameDirectory(gamePath);
    return GameDataPaths.ensureBackupDir(gamePath);
  }

  /// 将实际存档路径编码为带占位符的便携格式
  /// [savePath] 实际绝对路径（如 C:\Users\xxx\AppData\LocalLow\...）
  /// [gamePath] 游戏根目录
  /// 返回带 %USERPROFILE% 或 %GameDir% 标识的路径字符串
  String encodeSavePath(String savePath, String gamePath) {
    final normalizedSave = p.normalize(savePath);
    final normalizedGame = p.normalize(gamePath);

    // 检查是否在 USERPROFILE 目录下
    final userProfile = Platform.environment['USERPROFILE'] ??
        Platform.environment['HOME'] ??
        '';
    if (userProfile.isNotEmpty) {
      final normalizedUP = p.normalize(userProfile);
      if (normalizedSave.toLowerCase().startsWith(normalizedUP.toLowerCase())) {
        final relative = normalizedSave.substring(normalizedUP.length);
        return '%USERPROFILE%${relative.startsWith('\\') ? relative : '\\$relative'}';
      }
    }

    // 检查是否在游戏目录下
    if (normalizedSave.toLowerCase().startsWith(normalizedGame.toLowerCase())) {
      final relative = normalizedSave.substring(normalizedGame.length);
      return '%GameDir%${relative.startsWith('\\') ? relative : '\\$relative'}';
    }

    // 无法匹配占位符时返回原路径
    return normalizedSave;
  }

  /// 将带占位符的便携路径解码为实际绝对路径
  /// [portablePath] 包含 %USERPROFILE% 或 %GameDir% 占位符的路径
  /// [gamePath] 当前游戏根目录
  String decodeSavePath(String portablePath, String gamePath) {
    if (portablePath.startsWith('%USERPROFILE%')) {
      final userProfile = Platform.environment['USERPROFILE'] ??
          Platform.environment['HOME'] ??
          '';
      final relative = portablePath.substring('%USERPROFILE%'.length);
      return p.join(userProfile, relative.replaceAll('\\', p.separator));
    }
    if (portablePath.startsWith('%GameDir%')) {
      final relative = portablePath.substring('%GameDir%'.length);
      return p.join(gamePath, relative.replaceAll('\\', p.separator));
    }
    return portablePath;
  }

  /// 列出游戏的所有本地备份
  Future<List<BackupEntry>> listBackups(String gamePath) async {
    await GameDataMigrationService().migrateGameDirectory(gamePath);
    final backupDir = getBackupDir(gamePath);
    if (!await backupDir.exists()) return [];

    final entries = <BackupEntry>[];
    await for (final entity in backupDir.list()) {
      if (entity is File && entity.path.endsWith('.zip')) {
        final fileName = p.basename(entity.path);
        final stat = await entity.stat();
        final name = fileName.substring(0, fileName.length - 4); // 去掉 .zip

        // 判断备份来源：
        // - 还原前备份：以"还原前备份"开头
        // - 手动备份：文件名为时间戳格式（YYYY-MM-DD HH-MM）
        // - 导入备份：其他所有（自动导入的"导入存档"和用户自选导入的文件）
        BackupSource source;
        if (name.startsWith(_preRestorePrefix)) {
          source = BackupSource.preRestore;
        } else if (RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}-\d{2}').hasMatch(name)) {
          source = BackupSource.manual;
        } else {
          source = BackupSource.imported;
        }

        DateTime? date;
        // 尝试从文件名解析日期，格式：YYYY-MM-DD HH-MM
        try {
          final dateMatch =
              RegExp(r'^(\d{4}-\d{2}-\d{2} \d{2}-\d{2})').firstMatch(name);
          if (dateMatch != null) {
            final parts = dateMatch.group(1)!.split(' ');
            final dateParts = parts[0].split('-');
            final timeParts = parts[1].split('-');
            date = DateTime(
              int.parse(dateParts[0]),
              int.parse(dateParts[1]),
              int.parse(dateParts[2]),
              int.parse(timeParts[0]),
              int.parse(timeParts[1]),
            );
          }
        } catch (_) {
          // 日期解析失败时回退到文件修改时间
        }
        // 回退到文件修改时间
        date ??= stat.modified;

        entries.add(BackupEntry(
          name: name,
          fileName: fileName,
          sizeBytes: stat.size,
          date: date,
          source: source,
          filePath: entity.path,
        ));
      }
    }

    // 按日期降序排列
    entries.sort((a, b) =>
        (b.date ?? DateTime(2000)).compareTo(a.date ?? DateTime(2000)));
    return entries;
  }

  /// 创建存档备份
  /// 成功返回 BackupEntry，失败返回 null
  Future<BackupEntry?> createBackup({
    required String gamePath,
    required String savePath,
    String? customName,
  }) async {
    final saveDir = Directory(savePath);
    if (!await saveDir.exists()) {
      AppLogger.instance.info('Backup', '[BackupService] 存档目录不存在: $savePath');
      return null;
    }

    final backupDir = await _ensureBackupDir(gamePath);

    // 生成备份名称
    final now = DateTime.now();
    final timestamp =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} ${now.hour.toString().padLeft(2, '0')}-${now.minute.toString().padLeft(2, '0')}';
    final name = customName ?? timestamp;
    final fileName = '$name.zip';
    final filePath = p.join(backupDir.path, fileName);

    // "还原前备份"始终只保留一个，已存在则覆盖
    if (!_validBackupName(name)) return null;
    if (customName != _preRestorePrefix && await File(filePath).exists()) {
      // 其他备份不允许重复
      AppLogger.instance.info('Backup', '[BackupService] 备份已存在: $filePath');
      return null;
    }

    try {
      final staging = await backupDir.createTemp('.backup-');
      var keepStaging = false;
      try {
        final pending = File(p.join(staging.path, 'backup.zip'));
        final zipSize = await ArchiveIoService.createZipFromDirectory(
          sourceDirectory: savePath,
          outputPath: pending.path,
          extraFileName: _metaFileName,
          extraFileContent: encodeSavePath(savePath, gamePath),
        );
        final target = File(filePath);
        final previous = File(p.join(staging.path, 'previous.zip'));
        final hadPrevious = await target.exists();
        if (hadPrevious) await target.rename(previous.path);
        try {
          await pending.rename(filePath);
        } catch (_) {
          if (hadPrevious && await previous.exists()) {
            try {
              await previous.rename(filePath);
            } catch (error) {
              keepStaging = true;
              throw FileSystemException(
                '备份发布失败，旧备份保留在 ${previous.path}：$error',
              );
            }
          }
          rethrow;
        }
        return BackupEntry(
          name: name,
          fileName: fileName,
          sizeBytes: zipSize,
          date: now,
          source: customName == _preRestorePrefix
              ? BackupSource.preRestore
              : BackupSource.manual,
          filePath: filePath,
        );
      } finally {
        if (!keepStaging && await staging.exists()) {
          await staging.delete(recursive: true);
        }
      }
    } catch (e, stackTrace) {
      AppLogger.instance.error(
          'Backup', '[BackupService] createBackup 错误: $e', e, stackTrace);
      return null;
    }
  }

  /// 还原备份到存档目录
  /// 还原前会自动创建"还原前备份"
  /// 成功返回 true
  Future<bool> restoreBackup({
    required String gamePath,
    required String backupFilePath,
    required String savePath,
  }) async {
    Directory? stage;
    try {
      final backupFile = File(backupFilePath);
      if (!await backupFile.exists()) {
        AppLogger.instance
            .info('Backup', '[BackupService] 备份文件不存在: $backupFilePath');
        return false;
      }

      final saveDir = Directory(savePath);
      final saveParent = Directory(p.dirname(savePath));
      await saveParent.create(recursive: true);
      stage = await saveParent.createTemp('.save-restore-');
      var files = await ArchiveIoService.validateAndExtract(
        zipPath: backupFile.path,
        destinationDirectory: stage.path,
      );
      files = files.where((file) => file != _metaFileName).toList();
      await _validateExtraction(files, savePath);

      // 如果存档目录存在且有内容，先创建还原前备份
      if (await saveDir.exists()) {
        final hasContent = await saveDir.list().any((_) => true);
        if (hasContent) {
          final protection = await createBackup(
            gamePath: gamePath,
            savePath: savePath,
            customName: _preRestorePrefix,
          );
          if (protection == null) return false;
        }
      }

      await _publishExtractedFiles(files, stage, savePath, backupFilePath);
      return true;
    } catch (e, stackTrace) {
      AppLogger.instance.error(
          'Backup', '[BackupService] restoreBackup 错误: $e', e, stackTrace);
      return false;
    } finally {
      if (stage != null) await _discardRestoreDirectory(stage);
    }
  }

  /// 删除备份文件
  Future<bool> deleteBackup(String backupFilePath) async {
    try {
      final file = File(backupFilePath);
      if (await file.exists()) {
        await file.delete();
        return true;
      }
      return false;
    } catch (e, stackTrace) {
      AppLogger.instance.error(
          'Backup', '[BackupService] deleteBackup 错误: $e', e, stackTrace);
      return false;
    }
  }

  /// 重命名备份文件（同时修改显示名和文件名）
  Future<bool> renameBackup(String oldFilePath, String newName) async {
    if (!_validBackupName(newName)) return false;
    try {
      final file = File(oldFilePath);
      if (!await file.exists()) return false;

      final dir = p.dirname(oldFilePath);
      final newFilePath = p.join(dir, '$newName.zip');

      // 检查目标名称是否已存在
      if (await File(newFilePath).exists()) {
        AppLogger.instance
            .info('Backup', '[BackupService] 目标名称已存在: $newFilePath');
        return false;
      }

      await file.rename(newFilePath);
      return true;
    } catch (e, stackTrace) {
      AppLogger.instance.error(
          'Backup', '[BackupService] renameBackup 错误: $e', e, stackTrace);
      return false;
    }
  }

  /// 导入自定义备份（zip 文件或文件夹）
  /// [sourcePath] 源文件/文件夹路径
  /// [targetName] 目标名称（不含 .zip），为空时自动从源路径推导
  /// 成功返回 BackupEntry
  Future<BackupEntry?> importBackup({
    required String gamePath,
    required String sourcePath,
    String? targetName,
  }) async {
    final backupDir = await _ensureBackupDir(gamePath);

    final sourceEntity = await FileSystemEntity.type(
      sourcePath,
      followLinks: false,
    );

    // 确定目标文件名
    String name;
    if (targetName != null) {
      name = targetName;
    } else if (sourceEntity == FileSystemEntityType.file) {
      // 从 zip 文件名推导（去掉 .zip 后缀）
      name = p.basenameWithoutExtension(sourcePath);
    } else {
      // 从文件夹名推导
      name = p.basename(sourcePath);
    }
    if (!_validBackupName(name)) return null;

    // 处理名称冲突：如果同名文件已存在，添加序号
    String fileName = '$name.zip';
    String targetPath = p.join(backupDir.path, fileName);
    int counter = 1;
    while (await File(targetPath).exists()) {
      counter++;
      fileName = '$name ($counter).zip';
      targetPath = p.join(backupDir.path, fileName);
    }

    if (sourceEntity == FileSystemEntityType.directory) {
      final staging = await backupDir.createTemp('.import-');
      try {
        final pending = File(p.join(staging.path, 'backup.zip'));
        final zipSize = await ArchiveIoService.createZipFromDirectory(
          sourceDirectory: sourcePath,
          outputPath: pending.path,
        );
        await pending.rename(targetPath);

        return BackupEntry(
          name: name,
          fileName: fileName,
          sizeBytes: zipSize,
          date: DateTime.now(),
          source: BackupSource.imported,
          filePath: targetPath,
        );
      } catch (e, stackTrace) {
        AppLogger.instance.error(
            'Backup', '[BackupService] importBackup（文件夹）错误: $e', e, stackTrace);
        return null;
      } finally {
        await staging.delete(recursive: true);
      }
    } else if (sourceEntity == FileSystemEntityType.file) {
      Directory? validation;
      Directory? staging;
      try {
        validation = await Directory.systemTemp.createTemp('hgm-zip-check-');
        staging = await backupDir.createTemp('.import-');
        final source = File(sourcePath);
        if (await source.length() > ArchiveIoService.maxArchiveBytes) {
          throw const FormatException('ZIP 文件超过 500 MiB 限制');
        }
        final pending = File(p.join(staging.path, 'backup.zip'));
        await source.copy(pending.path);
        final entries = await ArchiveIoService.validateAndExtract(
          zipPath: pending.path,
          destinationDirectory: validation.path,
        );
        if (entries.isEmpty) {
          AppLogger.instance.info('Backup', '[BackupService] 空的 zip 文件');
          return null;
        }

        final size = await pending.length();
        await pending.rename(targetPath);

        return BackupEntry(
          name: name,
          fileName: fileName,
          sizeBytes: size,
          date: DateTime.now(),
          source: BackupSource.imported,
          filePath: targetPath,
        );
      } catch (e, stackTrace) {
        AppLogger.instance.error(
            'Backup', '[BackupService] importBackup（zip）错误: $e', e, stackTrace);
        return null;
      } finally {
        if (validation != null) await _discardRestoreDirectory(validation);
        if (staging != null) await _discardRestoreDirectory(staging);
      }
    }

    return null;
  }

  /// 自动检测并导入游戏目录下的"存档"文件夹
  /// 条件：文件夹存在、包含文件、尚未导入
  /// 自动导入的固定命名为"导入存档"，只允许存在一个
  Future<BackupEntry?> autoImportSaveFolder(String gamePath) async {
    final saveDir = Directory(p.join(gamePath, '存档'));
    if (!await saveDir.exists()) return null;

    // 检查文件夹是否有内容（非空）
    final hasContent = await saveDir.list().any((_) => true);
    if (!hasContent) return null;

    // 检查是否已经导入过（固定文件名为"导入存档.zip"）
    final backupDir = await _ensureBackupDir(gamePath);
    final importFile = File(p.join(backupDir.path, '$_autoImportName.zip'));
    if (await importFile.exists()) return null;

    return importBackup(
        gamePath: gamePath,
        sourcePath: saveDir.path,
        targetName: _autoImportName);
  }

  /// 智能还原自定义/导入备份
  /// 通过文件名匹配找到正确的目标位置
  Future<bool> restoreCustomBackup({
    required String gamePath,
    required String backupFilePath,
    required String savePath,
  }) async {
    Directory? stage;
    try {
      final saveDir = Directory(savePath);
      final saveParent = Directory(p.dirname(savePath));
      await saveParent.create(recursive: true);
      stage = await saveParent.createTemp('.save-restore-');
      final extracted = await ArchiveIoService.validateAndExtract(
        zipPath: backupFilePath,
        destinationDirectory: stage.path,
      );
      final archiveFiles = extracted
          .where((name) => name != _metaFileName && !name.endsWith('/'))
          .toList();
      await _validateExtraction(archiveFiles, savePath);

      // 如果存档目录存在且有内容，先创建还原前备份
      if (await saveDir.exists()) {
        final hasContent = await saveDir.list().any((_) => true);
        if (hasContent) {
          final protection = await createBackup(
            gamePath: gamePath,
            savePath: savePath,
            customName: _preRestorePrefix,
          );
          if (protection == null) return false;
        }
      }

      if (archiveFiles.isEmpty) return false;

      // 策略 1：检查顶层文件是否直接存在于 savePath
      final topLevelFiles =
          archiveFiles.where((name) => !name.contains('/')).toList();
      if (topLevelFiles.isNotEmpty) {
        for (final fileName in topLevelFiles) {
          if (await File(p.join(savePath, fileName)).exists()) {
            // 直接匹配成功 - 保留结构还原到 savePath
            await _publishExtractedFiles(
                archiveFiles, stage, savePath, backupFilePath);
            return true;
          }
        }
      }

      // 策略 2：递归搜索 savePath 子目录查找匹配文件
      if (await saveDir.exists()) {
        for (final archiveFile in archiveFiles) {
          final relativeName = archiveFile.replaceAll('\\', '/');
          final archiveFileName = p.posix.basename(relativeName);
          // 在 savePath 中递归搜索此文件
          final match = await _findFileInDirectory(saveDir, archiveFileName);
          if (match != null) {
            // 找到匹配 - 使用其父目录作为目标
            final normalizedMatch = match.replaceAll('\\', '/');
            final suffix = '/$relativeName';
            if (relativeName.contains('/') &&
                !normalizedMatch.endsWith(suffix)) {
              continue;
            }
            final targetDir = relativeName.contains('/')
                ? normalizedMatch.substring(
                    0, normalizedMatch.length - suffix.length)
                : p.dirname(match);
            await _publishExtractedFiles(
                archiveFiles, stage, targetDir, backupFilePath);
            return true;
          }
        }
      }

      // 策略 3：回退 - 直接解压到 savePath
      await _publishExtractedFiles(
          archiveFiles, stage, savePath, backupFilePath);
      return true;
    } catch (e, stackTrace) {
      AppLogger.instance.error('Backup',
          '[BackupService] restoreCustomBackup 错误: $e', e, stackTrace);
      return false;
    } finally {
      if (stage != null) await _discardRestoreDirectory(stage);
    }
  }

  /// 递归搜索目录中的指定文件名
  Future<String?> _findFileInDirectory(Directory dir, String fileName) async {
    try {
      await for (final entity
          in dir.list(recursive: true, followLinks: false)) {
        if (entity is File && p.basename(entity.path) == fileName) {
          return entity.path;
        }
      }
    } catch (e, stackTrace) {
      AppLogger.instance.error(
          'Backup', '[BackupService] 搜索文件失败: $fileName, $e', e, stackTrace);
    }
    return null;
  }

  Future<void> _publishExtractedFiles(
    List<String> files,
    Directory staging,
    String targetPath,
    String archivePath,
  ) async {
    if (files.isEmpty) return;
    await _validateExtraction(files, targetPath);
    final root = p.normalize(p.absolute(targetPath));
    final archive = p.normalize(p.absolute(archivePath));
    if (files
        .any((name) => p.equals(p.normalize(p.join(root, name)), archive))) {
      throw const FileSystemException('还原目标不能覆盖备份源文件');
    }

    final recovery = await staging.parent.createTemp('.save-rollback-');
    final previousFiles = <File, File?>{};
    final installedFiles = <File>{};
    final createdDirectories = <Directory>[];
    var keepRecovery = false;
    try {
      for (final name in files) {
        final sourcePath = p.join(staging.path, name);
        final destinationPath = p.join(root, name);
        final sourceType =
            await FileSystemEntity.type(sourcePath, followLinks: false);
        if (name.endsWith('/') &&
            sourceType == FileSystemEntityType.directory) {
          await _ensureRestoreDirectory(destinationPath, createdDirectories);
          continue;
        }
        if (sourceType != FileSystemEntityType.file) {
          throw FileSystemException('还原暂存文件丢失或类型无效', sourcePath);
        }
        await _ensureRestoreDirectory(
            p.dirname(destinationPath), createdDirectories);
        final destination = File(destinationPath);
        await _validateExtraction([name], root);
        final type =
            await FileSystemEntity.type(destinationPath, followLinks: false);
        if (type == FileSystemEntityType.file) {
          final previous = File(p.join(recovery.path, name));
          await previous.parent.create(recursive: true);
          await destination.rename(previous.path);
          previousFiles[destination] = previous;
        } else if (type == FileSystemEntityType.notFound) {
          previousFiles[destination] = null;
        } else {
          throw FileSystemException('还原文件与现有路径冲突', destinationPath);
        }
        await _validateExtraction([name], root);
        await File(sourcePath).rename(destinationPath);
        installedFiles.add(destination);
      }
    } catch (error) {
      final rollbackErrors = <Object>[];
      for (final entry in previousFiles.entries.toList().reversed) {
        final destination = entry.key;
        try {
          await _validateExtraction(
              [p.relative(destination.path, from: root)], root);
          final type =
              await FileSystemEntity.type(destination.path, followLinks: false);
          if (installedFiles.contains(destination) &&
              type == FileSystemEntityType.file) {
            await destination.delete();
          } else if (type != FileSystemEntityType.notFound) {
            throw FileSystemException('回滚目标路径发生变化', destination.path);
          }
          await entry.value?.rename(destination.path);
        } catch (rollbackError) {
          rollbackErrors.add(rollbackError);
        }
      }
      for (final directory in createdDirectories.reversed) {
        try {
          final type =
              await FileSystemEntity.type(directory.path, followLinks: false);
          if (type == FileSystemEntityType.directory) {
            await directory.delete();
          } else if (type != FileSystemEntityType.notFound) {
            throw FileSystemException('回滚目录类型发生变化', directory.path);
          }
        } catch (rollbackError) {
          rollbackErrors.add(rollbackError);
        }
      }
      if (rollbackErrors.isNotEmpty) {
        keepRecovery = true;
        throw FileSystemException(
          '还原失败且回滚未完成；如有旧文件，其相对路径对应目标根 $root，'
          '恢复目录为 ${recovery.path}。'
          '还原错误：$error；回滚错误：${rollbackErrors.first}',
        );
      }
      rethrow;
    } finally {
      if (!keepRecovery) await _discardRestoreDirectory(recovery);
    }
  }

  Future<void> _ensureRestoreDirectory(
      String directoryPath, List<Directory> createdDirectories) async {
    final type = await FileSystemEntity.type(directoryPath, followLinks: false);
    if (type == FileSystemEntityType.directory) return;
    if (type != FileSystemEntityType.notFound) {
      throw FileSystemException('还原目录与现有路径冲突', directoryPath);
    }
    final parent = p.dirname(directoryPath);
    if (parent == directoryPath) {
      throw FileSystemException('还原目录不存在', directoryPath);
    }
    await _ensureRestoreDirectory(parent, createdDirectories);
    final directory = await Directory(directoryPath).create();
    createdDirectories.add(directory);
  }

  Future<void> _discardRestoreDirectory(Directory directory) async {
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
    } on FileSystemException catch (error) {
      AppLogger.instance.warning('Backup', '清理还原暂存目录失败: $error');
    }
  }

  Future<void> _validateExtraction(List<String> files, String targetDir) async {
    final root = p.normalize(p.absolute(targetDir));
    for (final rawName in files) {
      final name = rawName.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
      final target = p.normalize(p.join(root, name));
      if (name.isEmpty ||
          p.posix.isAbsolute(name) ||
          p.windows.isAbsolute(name) ||
          name.contains(':') ||
          name.split('/').contains('..') ||
          !p.isWithin(root, target)) {
        throw FormatException('备份包含非法路径: $rawName');
      }
      var ancestor = target;
      while (true) {
        if (await FileSystemEntity.type(ancestor, followLinks: false) ==
            FileSystemEntityType.link) {
          throw FileSystemException('还原路径包含符号链接', ancestor);
        }
        final parent = p.dirname(ancestor);
        if (parent == ancestor) break;
        ancestor = parent;
      }
    }
  }

  bool _validBackupName(String name) {
    return name.trim().isNotEmpty &&
        name != '.' &&
        name != '..' &&
        !RegExp(r'[<>:"/\\|?*\x00-\x1f]').hasMatch(name);
  }
}
