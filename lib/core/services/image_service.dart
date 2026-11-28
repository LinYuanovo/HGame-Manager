import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:uuid/uuid.dart';
import '../utils/app_paths.dart';
import '../utils/game_data_paths.dart';
import '../utils/proxy_client.dart';
import 'gallery_draft_service.dart';

class ImageService {
  static const _uuid = Uuid();

  static Future<bool> invalidateFileCache(String imagePath) async {
    final original = FileImage(File(imagePath));
    final results = await Future.wait([
      original.evict(),
      ResizeImage(original, width: 768).evict(),
    ]);
    return results.any((evicted) => evicted);
  }

  Future<String?> downloadImageToGalleryDraft(
      String url, GalleryDraftStore draft,
      {Map<String, String>? headers}) async {
    final client =
        await createProxyClientFromPrefs(domain: Uri.parse(url).host);
    return draft.stageDownload(url, headers: headers, client: client);
  }

  /// 获取图片存储目录
  Future<String> getImageStorageDir() async {
    final rootDir = await AppPaths.rootDir;
    final imageDir = Directory('$rootDir${Platform.pathSeparator}game_images');
    if (!await imageDir.exists()) {
      await imageDir.create(recursive: true);
    }
    return imageDir.path;
  }

  /// 从本地文件选择并复制单张图片
  Future<List<String>> pickImages() async {
    final result = await FilePicker.pickFiles(
      type: FileType.image,
      allowMultiple: true,
    );
    if (result == null) return [];
    return result.files.map((file) => file.path).whereType<String>().toList();
  }

  Future<String?> pickAndCopyImage() async {
    final paths = await pickAndCopyImages();
    return paths.isNotEmpty ? paths.first : null;
  }

  /// 从本地文件选择并复制多张图片
  Future<List<String>> pickAndCopyImages() async {
    final result = await FilePicker.pickFiles(
      type: FileType.image,
      allowMultiple: true,
    );

    if (result == null || result.files.isEmpty) return [];

    final List<String> copiedPaths = [];
    for (final file in result.files) {
      if (file.path != null) {
        final path = await copyImageToStorage(file.path!);
        copiedPaths.add(path);
      }
    }
    return copiedPaths;
  }

  /// 从本地文件选择并复制多张图片到指定游戏目录
  Future<List<String>> pickAndCopyImagesToGameDir(String gamePath) async {
    final result = await FilePicker.pickFiles(
      type: FileType.image,
      allowMultiple: true,
    );

    if (result == null || result.files.isEmpty) return [];

    final List<String> copiedPaths = [];
    for (final file in result.files) {
      if (file.path != null) {
        final path = await copyImageToGameDir(file.path!, gamePath);
        copiedPaths.add(path);
      }
    }
    return copiedPaths;
  }

  /// 复制本地图片到应用存储目录
  Future<String> copyImageToStorage(String sourcePath) async {
    final storageDir = await getImageStorageDir();
    final extension = sourcePath.split('.').last;
    final fileName = '${_uuid.v4()}.$extension';
    final destPath = '$storageDir${Platform.pathSeparator}$fileName';

    await File(sourcePath).copy(destPath);
    return destPath;
  }

  /// 复制本地图片到游戏目录的 HGMDatas/images 文件夹
  /// 命名为 manual_序号（管理器手动图命名规则，与游戏自带资源图区分）
  Future<String> copyImageToGameDir(String sourcePath, String gamePath) async {
    final imageDir = await GameDataPaths.ensureImagesDir(gamePath);
    final extension = sourcePath.split('.').last;
    final fileName = '${await _nextManualImageStem(imageDir)}.$extension';
    final destPath = path.join(imageDir.path, fileName);

    await File(sourcePath).copy(destPath);
    return destPath;
  }

  /// 从URL下载图片
  Future<String?> downloadImageFromUrl(String url,
      {Map<String, String>? headers}) async {
    final storageDir = await getImageStorageDir();
    return _downloadImageToDir(url, storageDir, headers: headers);
  }

  /// 从URL下载图片到游戏目录的 HGMDatas/images 文件夹
  /// 命名为 manual_序号（管理器手动图命名规则，与游戏自带资源图区分）
  Future<String?> downloadImageFromUrlToGameDir(String url, String gamePath,
      {Map<String, String>? headers}) async {
    final imageDir = await GameDataPaths.ensureImagesDir(gamePath);
    final stem = await _nextManualImageStem(imageDir);
    return _downloadImageToDir(url, imageDir.path,
        headers: headers, fileNameStem: stem);
  }

  Future<String?> _downloadImageToDir(String url, String targetDir,
      {Map<String, String>? headers, String? fileNameStem}) async {
    try {
      final response = await http.get(Uri.parse(url), headers: headers);
      if (response.statusCode != 200) return null;

      final extension =
          _getExtensionFromContentType(response.headers['content-type']) ??
              'jpg';
      final fileName = '${fileNameStem ?? _uuid.v4()}.$extension';
      final destPath = path.join(targetDir, fileName);

      await File(destPath).writeAsBytes(response.bodyBytes);
      return destPath;
    } catch (e) {
      return null;
    }
  }

  /// 计算游戏图片目录内下一个 manual_ 序号（manual_1、manual_2...）
  Future<String> _nextManualImageStem(Directory imageDir) async {
    var maxIndex = 0;
    if (await imageDir.exists()) {
      await for (final entity in imageDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final stem = path.basenameWithoutExtension(entity.path).toLowerCase();
        if (!stem.startsWith(GameDataPaths.manualImagePrefix)) continue;
        final index = int.tryParse(
            stem.substring(GameDataPaths.manualImagePrefix.length));
        if (index != null && index > maxIndex) maxIndex = index;
      }
    }
    return '${GameDataPaths.manualImagePrefix}${maxIndex + 1}';
  }

  /// 删除图片文件
  Future<bool> deleteImageFile(String imagePath) async {
    try {
      final file = File(imagePath);
      if (await file.exists()) {
        await file.delete();
        return true;
      }
      return false;
    } catch (e) {
      return false;
    }
  }

  /// 从Content-Type获取文件扩展名
  String? _getExtensionFromContentType(String? contentType) {
    if (contentType == null) return null;
    final map = {
      'image/jpeg': 'jpg',
      'image/png': 'png',
      'image/gif': 'gif',
      'image/webp': 'webp',
      'image/bmp': 'bmp',
    };
    return map[contentType.split(';').first.trim()];
  }
}
