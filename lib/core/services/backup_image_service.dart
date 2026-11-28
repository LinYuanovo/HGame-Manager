import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

class BackupImageAsset {
  final String originalPath;
  final String archivePath;
  final String filePath;

  const BackupImageAsset({
    required this.originalPath,
    required this.archivePath,
    required this.filePath,
  });
}

class BackupImageManifest {
  final Map<String, String> paths;
  final List<BackupImageAsset> assets;

  const BackupImageManifest({required this.paths, required this.assets});
}

class BackupImageService {
  static const String _manifestName = 'images/manifest.json';

  Future<void> addToArchive(
    Archive archive,
    Iterable<String> imagePaths,
  ) async {
    final manifest = <String, String>{};
    final seen = <String>{};
    var index = 0;

    for (final imagePath in imagePaths) {
      final normalized = path.normalize(imagePath).toLowerCase();
      if (!seen.add(normalized)) continue;

      final file = File(imagePath);
      if (!await file.exists()) continue;

      final archivePath =
          'images/${index.toString().padLeft(4, '0')}_${path.basename(imagePath)}';
      final bytes = await file.readAsBytes();
      archive.addFile(ArchiveFile.noCompress(archivePath, bytes.length, bytes));
      manifest[imagePath] = archivePath;
      index++;
    }

    if (manifest.isEmpty) return;

    final manifestBytes = utf8.encode(jsonEncode(manifest));
    archive.addFile(
      ArchiveFile(_manifestName, manifestBytes.length, manifestBytes),
    );
  }

  Future<Map<String, String>> fullImageArchivePaths(
    Iterable<String> imagePaths,
  ) {
    final paths = imagePaths.toList();
    return Isolate.run(() => _fullImageArchivePaths(paths));
  }

  Future<List<BackupImageAsset>> addIncrementalManifestToArchive(
    Archive archive,
    Iterable<String> imagePaths,
  ) async {
    final manifest = await createIncrementalManifest(imagePaths);
    _addManifest(archive, manifest.paths);
    return manifest.assets;
  }

  Future<BackupImageManifest> createIncrementalManifest(
    Iterable<String> imagePaths,
  ) async {
    final inputPaths = imagePaths.toList();
    final paths =
        await Isolate.run(() => _incrementalImageManifestPaths(inputPaths));
    final assets = <String, BackupImageAsset>{};
    for (final entry in paths.entries) {
      final archivePath = entry.value;
      assets.putIfAbsent(
        archivePath,
        () => BackupImageAsset(
          originalPath: entry.key,
          archivePath: archivePath,
          filePath: entry.key,
        ),
      );
    }
    return BackupImageManifest(
      paths: Map.unmodifiable(paths),
      assets: List.unmodifiable(assets.values),
    );
  }

  Map<String, String> readManifest(Archive archive) {
    for (final file in archive) {
      if (file.name != _manifestName) continue;
      return Map<String, String>.from(
        jsonDecode(utf8.decode(file.content as List<int>)) as Map,
      );
    }
    return {};
  }

  void _addManifest(Archive archive, Map<String, String> manifest) {
    if (manifest.isEmpty) return;
    final manifestBytes = utf8.encode(jsonEncode(manifest));
    archive.addFile(
      ArchiveFile(_manifestName, manifestBytes.length, manifestBytes),
    );
  }

  Future<Map<String, String>> restoreFromArchive(
    Archive archive,
    String destinationDir,
  ) async {
    final manifest = readManifest(archive);
    if (manifest.isEmpty) return {};
    final archiveFiles = <String, ArchiveFile>{
      for (final file in archive) file.name: file,
    };
    final destination = Directory(destinationDir);
    if (!await destination.exists()) {
      await destination.create(recursive: true);
    }

    final restoredPaths = <String, String>{};
    final restoreId = DateTime.now().microsecondsSinceEpoch;
    var index = 0;
    for (final entry in manifest.entries) {
      final source = archiveFiles[entry.value];
      if (source == null) continue;

      final fileName =
          'backup_${restoreId}_${index}_${path.basename(entry.value)}';
      final restoredPath = path.join(destinationDir, fileName);
      await File(restoredPath).writeAsBytes(source.content as List<int>);
      restoredPaths[entry.key] = restoredPath;
      index++;
    }

    return restoredPaths;
  }

  Future<Map<String, String>> restoreFromDirectory(
    String extractedDirectory,
    Map<String, String> manifest,
    String destinationDir,
  ) async {
    final restored = <String, String>{};
    final restoreId = DateTime.now().microsecondsSinceEpoch;
    try {
      for (final entry in manifest.entries) {
        final source = File(path.join(extractedDirectory, entry.value));
        if (!await source.exists()) continue;
        final destination = path.join(
          destinationDir,
          'backup_${restoreId}_${restored.length}_${path.basename(entry.value)}',
        );
        restored[entry.key] = destination;
        await source.copy(destination);
      }
      return restored;
    } catch (_) {
      for (final destination in restored.values) {
        final file = File(destination);
        if (await file.exists()) await file.delete();
      }
      rethrow;
    }
  }
}

Future<Map<String, String>> _fullImageArchivePaths(
  List<String> imagePaths,
) async {
  final result = <String, String>{};
  final seen = <String>{};
  var index = 0;
  for (final imagePath in imagePaths) {
    final normalized = path.normalize(imagePath).toLowerCase();
    if (!seen.add(normalized)) continue;
    if (await FileSystemEntity.type(imagePath, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FileSystemException('备份图片在创建期间丢失或不是普通文件', imagePath);
    }
    result[imagePath] =
        'images/${index.toString().padLeft(4, '0')}_${path.basename(imagePath)}';
    index++;
  }
  return result;
}

Future<Map<String, String>> _incrementalImageManifestPaths(
  List<String> imagePaths,
) async {
  final paths = <String, String>{};
  final seen = <String>{};
  for (final imagePath in imagePaths) {
    final normalized = path.normalize(imagePath).toLowerCase();
    if (!seen.add(normalized)) continue;
    final file = File(imagePath);
    if (await FileSystemEntity.type(imagePath, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FileSystemException('备份图片在创建期间丢失或不是普通文件', imagePath);
    }
    final stat = await file.stat();
    final fingerprint = sha256.convert(utf8.encode(
      '$normalized|${stat.size}|${stat.modified.millisecondsSinceEpoch}',
    ));
    final extension = path.extension(imagePath).toLowerCase();
    final archivePath =
        'images/$fingerprint${extension.isEmpty ? '.img' : extension}';
    paths[imagePath] = archivePath;
  }
  return paths;
}
