import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as path;

import '../utils/game_path_utils.dart';
import 'app_logger.dart';

class ScanMetadataCache {
  static const fileName = 'scan_metadata_cache_v2.json';
  static final _fingerprintFormat = RegExp(r'^\d+:(?:-?\d+)?:-?\d+:\d+$');
  static final _generations = <String, int>{};
  static final _invalidatedFiles = <String>{};
  static Future<void> _writes = Future<void>.value();

  final File _file;
  late final _key = GamePathUtils.comparisonKey(_file.absolute.path);
  late final int _generation;

  ScanMetadataCache(String directory)
      : _file = File(path.join(directory, fileName)) {
    _generation = _generations[_key] ?? 0;
  }

  bool get _isCurrent => _generation == (_generations[_key] ?? 0);

  Future<Map<String, String>> read() async {
    await _writes;
    if (!_isCurrent) return {};
    final fingerprints = await _readFile();
    return _isCurrent ? fingerprints : {};
  }

  Future<Map<String, String>> _readFile() async {
    if (_invalidatedFiles.contains(_key)) return {};
    try {
      if (!await _file.exists()) return {};
      final decoded = jsonDecode(await _file.readAsString());
      if (decoded is! Map<String, dynamic> ||
          decoded.values.any((value) =>
              value is! String || !_fingerprintFormat.hasMatch(value))) {
        throw const FormatException('缓存格式无效');
      }
      return Map<String, String>.from(decoded);
    } on FileSystemException catch (error) {
      _warn('无法读取扫描缓存，将重新检查元数据', error);
    } on FormatException catch (error) {
      _warn('扫描缓存格式无效，将重新检查元数据', error);
    }
    return {};
  }

  Future<void> save(Map<String, String> updates) {
    if (updates.isEmpty) return Future<void>.value();
    final changes = Map<String, String>.of(updates);
    return _enqueueWrite(() async {
      if (_isCurrent) await _save(changes);
    });
  }

  /// 整库恢复后丢弃本地指纹；已开始的扫描不可把旧指纹重新写回。
  Future<void> clear() {
    final generation = (_generations[_key] ?? 0) + 1;
    _generations[_key] = generation;
    _invalidatedFiles.add(_key);
    return _enqueueWrite(() async {
      try {
        if (await _file.exists()) await _file.delete();
        if (_generations[_key] == generation) _invalidatedFiles.remove(_key);
      } on FileSystemException catch (error) {
        _warn('无法删除扫描缓存，本次运行将重新检查元数据', error);
      }
    });
  }

  static Future<void> _enqueueWrite(Future<void> Function() write) {
    final result = _writes.then((_) => write());
    _writes = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> _save(Map<String, String> updates) async {
    Directory? staging;
    try {
      final fingerprints = await _readFile();
      fingerprints.addAll(updates);
      await _file.parent.create(recursive: true);
      staging = await _file.parent.createTemp('.scan-cache-');
      final staged = File(path.join(staging.path, fileName));
      try {
        await staged.writeAsString(jsonEncode(fingerprints), flush: true);
        await staged.rename(_file.path);
        if (_isCurrent) _invalidatedFiles.remove(_key);
      } finally {
        if (await staged.exists()) await staged.delete();
      }
    } on FileSystemException catch (error) {
      _warn('无法保存扫描缓存', error);
    } finally {
      try {
        await staging?.delete();
      } on FileSystemException catch (error) {
        _warn('无法清理扫描缓存暂存目录', error);
      }
    }
  }

  void _warn(String message, Object error) =>
      AppLogger.instance.warning('Scan', '$message: ${error.runtimeType}');
}
