import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:uuid/uuid.dart';

import '../models/models.dart';
import '../utils/game_data_paths.dart';

class GalleryDraftStore {
  static const _uuid = Uuid();
  final Game game;
  final Directory sessionDirectory;
  final Set<File> _ownedFiles = {};
  final Set<File> _publishedFiles = {};
  bool _publishing = false;
  bool _closed = false;
  http.Client? _downloadClient;
  Future<void> _operations = Future.value();

  GalleryDraftStore._(this.game, this.sessionDirectory);

  static Future<GalleryDraftStore> create(Game game) async {
    final directory = await Directory.systemTemp.createTemp('hgm-gallery-');
    return GalleryDraftStore._(game, directory);
  }

  Future<String> stageBytes(
      {required String fileName, required List<int> bytes}) async {
    final extension = path.extension(fileName).toLowerCase();
    final safeExtension =
        RegExp(r'^\.(png|jpe?g|gif|webp|bmp)$').hasMatch(extension)
            ? extension
            : '.jpg';
    return _serialize(() async {
      if (_closed) throw StateError('图库草稿已关闭');
      final file = File(path.join(sessionDirectory.path,
          '${GameDataPaths.manualImagePrefix}${_uuid.v4()}$safeExtension'));
      await file.writeAsBytes(bytes, flush: true);
      _ownedFiles.add(file);
      return file.path;
    });
  }

  Future<String?> stageDownload(String url,
      {Map<String, String>? headers, http.Client? client}) async {
    final httpClient = client ?? http.Client();
    _downloadClient = httpClient;
    if (_closed) {
      httpClient.close();
      return null;
    }
    try {
      final response = await httpClient
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) return null;
      if (_closed) return null;
      final extension =
          switch (response.headers['content-type']?.split(';').first.trim()) {
        'image/png' => '.png',
        'image/gif' => '.gif',
        'image/webp' => '.webp',
        'image/bmp' => '.bmp',
        _ => '.jpg',
      };
      return await stageBytes(
          fileName: 'download$extension', bytes: response.bodyBytes);
    } on TimeoutException {
      return null;
    } on http.ClientException {
      return null;
    } on FormatException {
      return null;
    } on StateError {
      if (_closed) return null;
      rethrow;
    } finally {
      httpClient.close();
      if (identical(_downloadClient, httpClient)) _downloadClient = null;
    }
  }

  Future<List<String>> publish(Iterable<GameImage> images) async {
    if (_publishing) throw StateError('图库正在发布');
    _publishing = true;
    try {
      await rollbackPublication();
      return await _publish(images);
    } finally {
      _publishing = false;
    }
  }

  Future<List<String>> _publish(Iterable<GameImage> images) async {
    if (_closed) throw StateError('图库草稿已关闭');
    final stagedPaths = images.map((image) => image.imagePath).toList();
    final targets = <String, String>{};
    Directory? imagesDirectory;
    for (final stagedPath in stagedPaths) {
      final source = File(stagedPath);
      if (!_isOwned(source) || targets.containsKey(stagedPath)) continue;
      imagesDirectory ??= await GameDataPaths.ensureImagesDir(game.path);
      var target = path.join(imagesDirectory.path, path.basename(stagedPath));
      while (await File(target).exists()) {
        target = path.join(imagesDirectory.path,
            '${GameDataPaths.manualImagePrefix}${_uuid.v4()}${path.extension(stagedPath)}');
      }
      final destination = File(target);
      try {
        await destination.create(exclusive: true);
        _publishedFiles.add(destination);
        final sink = destination.openWrite();
        try {
          await sink.addStream(source.openRead());
          await sink.flush();
        } finally {
          await sink.close();
        }
      } catch (_) {
        try {
          await rollbackPublication();
        } catch (_) {}
        rethrow;
      }
      targets[stagedPath] = target;
    }
    return [
      for (final stagedPath in stagedPaths) targets[stagedPath] ?? stagedPath
    ];
  }

  Future<void> rollbackPublication() async {
    Object? failure;
    for (final file in _publishedFiles.toList()) {
      try {
        if (await file.exists()) await file.delete();
        _publishedFiles.remove(file);
      } catch (error) {
        failure ??= error;
      }
    }
    if (failure != null) throw failure;
  }

  void commitPublication() => _publishedFiles.clear();

  Future<void> discard() async {
    _closed = true;
    _downloadClient?.close();
    await _serialize(() async {
      await rollbackPublication();
      if (await sessionDirectory.exists()) {
        await sessionDirectory.delete(recursive: true);
      }
      _ownedFiles.clear();
    });
  }

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _operations.then((_) => operation());
    _operations = result.then((_) {}, onError: (_) {});
    return result;
  }

  bool _isOwned(File file) =>
      path.equals(path.dirname(file.path), sessionDirectory.path) &&
      _ownedFiles.any((owned) => path.equals(owned.path, file.path));
}
