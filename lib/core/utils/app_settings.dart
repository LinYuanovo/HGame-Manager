import '../services/app_logger.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show mapEquals, visibleForTesting;
import 'package:flutter/widgets.dart' show VoidCallback;
import 'app_paths.dart';
import 'cleared_game_path_utils.dart';
import 'game_path_utils.dart';

/// JSON-file-based settings store that replaces [SharedPreferences].
///
/// All settings are persisted to <exe_dir>/hgame_manager_data/settings.json,
/// keeping data local to the installation directory (no C: AppData leakage).
///
/// API mirrors [SharedPreferences] so existing call sites need only
/// a type rename, not logic changes.
class AppSettings {
  static const String autoRenameFoldersKey = 'auto_rename_folders';
  static const String themeModeKey = 'theme_mode';
  static const String contextMenuGamesKey = 'context_menu_games';
  static const String contextMenuPlayedKey = 'context_menu_played';
  static const String noImageModeKey = 'no_image_mode';
  static const String coverMemorySavingKey = 'cover_memory_saving';
  static const String reduceMotionKey = 'reduce_motion';
  static const String keepPlayedInGamesKey = 'keep_played_in_games';
  static const String favoriteFirstKey = 'favorite_first';
  static const String sidebarConfigKey = 'sidebar_config';
  static const String autoMoveToSortedKey = 'auto_move_to_sorted';
  static const String scrapeModeConfigsKey = 'scrape_mode_configs';
  static const String scrapeReviewEnabledKey = 'scrape_review_enabled';
  static const String renameRulesKey = 'rename_rules';
  static const String startupMigratedGameIdsKey =
      'startup_migrated_game_ids_v1';
  static const String _legacyScanMetadataFingerprintsKey =
      'scan_metadata_fingerprints_v1';
  static const String backupImagesKey = 'backup_images';
  static const String posterCoverAspectRatioKey = 'poster_cover_aspect_ratio';
  static const String autoUpdateEnabledKey = 'auto_update_enabled';
  static const String autoUpdateFrequencyKey = 'auto_update_frequency';
  static const String lastSuccessfulUpdateCheckKey =
      'last_successful_update_check';
  static const String tagOrderKey = 'tag_order_by_type';
  static const String vikacgDeviceCodeKey = 'vikacg_device_code';
  static const String vikacgClientCodeKey = 'vikacg_client_code';
  static const double defaultPosterCoverAspectRatio = 16 / 9;
  static const double minPosterCoverAspectRatio = 0.5;
  static const double maxPosterCoverAspectRatio = 2.0;

  static double normalizePosterCoverAspectRatio(num? value) {
    return (value?.toDouble() ?? defaultPosterCoverAspectRatio)
        .clamp(minPosterCoverAspectRatio, maxPosterCoverAspectRatio)
        .toDouble();
  }

  Map<String, dynamic> _data = {};
  final String _filePath;
  bool _dirty = false;
  Future<void> _pendingWrite = Future<void>.value();
  final Debouncer _saveDebouncer =
      Debouncer(delay: const Duration(milliseconds: 500));

  static AppSettings? _cachedInstance;

  AppSettings._(this._filePath);

  String get dataDirectory => File(_filePath).parent.path;

  /// Load (or create) the settings file from disk.
  /// Returns a cached instance if one already exists.
  static Future<AppSettings> load() async {
    if (_cachedInstance != null) return _cachedInstance!;
    final filePath = await AppPaths.settingsFile;
    final settings = AppSettings._(filePath);
    await settings._loadFromFile();
    _cachedInstance = settings;
    return settings;
  }

  @visibleForTesting
  static Future<AppSettings> loadFromFileForTest(String filePath) async {
    final settings = AppSettings._(filePath);
    await settings._loadFromFile();
    _cachedInstance = settings;
    return settings;
  }

  /// Invalidate the cached instance (useful after import/restore).
  static void invalidateCache() {
    _cachedInstance = null;
  }

  Future<void> _loadFromFile() async {
    try {
      final file = File(_filePath);
      if (await file.exists()) {
        final raw = await file.readAsString();
        if (raw.isNotEmpty) {
          try {
            _data = jsonDecode(raw) as Map<String, dynamic>;
          } catch (e) {
            // JSON 解析失败，尝试从备份恢复
            AppLogger.instance
                .warning('Settings', '设置格式无效，尝试备份: ${e.runtimeType}');
            final backupFile = File('$_filePath.bak');
            if (await backupFile.exists()) {
              try {
                final backupRaw = await backupFile.readAsString();
                _data = jsonDecode(backupRaw) as Map<String, dynamic>;
                AppLogger.instance.info('Settings', '已读取设置备份');
                // 恢复备份
                await file.writeAsString(backupRaw, flush: true);
              } catch (_) {
                _data = {};
              }
            } else {
              _data = {};
            }
          }
        }
      }
    } catch (e, stackTrace) {
      AppLogger.instance.error('Settings',
          '[AppSettings] Load error: ${e.runtimeType}', null, stackTrace);
      _data = {};
    }
    // 旧指纹可能包含尚未提交的结果，改用独立缓存时从可信状态重建。
    if (_data.containsKey(_legacyScanMetadataFingerprintsKey)) {
      _data.remove(_legacyScanMetadataFingerprintsKey);
      _dirty = true;
      await _saveToFile();
    }
  }

  Future<void> _enqueueWrite(Future<void> Function() write) {
    final result = _pendingWrite.then((_) => write());
    _pendingWrite =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> commitValues(Map<String, dynamic> values) {
    final changes = Map<String, dynamic>.of(values);
    return _enqueueWrite(() async {
      if (changes.isEmpty && !_dirty) return;
      final candidate = {..._data, ...changes};
      await _writeSnapshot(candidate);
      _data.addAll(changes);
      _dirty = !mapEquals(_data, candidate);
    });
  }

  Future<void> _saveToFile() => _enqueueWrite(() async {
        if (!_dirty) return;
        try {
          final snapshot = Map<String, dynamic>.of(_data);
          await _writeSnapshot(snapshot);
          _dirty = !mapEquals(_data, snapshot);
        } catch (error, stackTrace) {
          AppLogger.instance.error(
              'Settings',
              '[AppSettings] Save error: ${error.runtimeType}',
              null,
              stackTrace);
        }
      });

  Future<void> _writeSnapshot(Map<String, dynamic> snapshot) async {
    final contents = jsonEncode(snapshot);
    final destination = File(_filePath);
    await destination.parent.create(recursive: true);
    final temp = File('$_filePath.tmp');
    try {
      await temp.writeAsString(contents, flush: true);
      if (await destination.exists()) {
        try {
          await destination.copy('$_filePath.bak');
        } on FileSystemException catch (error) {
          AppLogger.instance
              .warning('Settings', '无法更新设置备份：${error.runtimeType}');
        }
      }
      await temp.rename(destination.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  // ---- Read methods (same signatures as SharedPreferences) ----

  Object? get(String key) => _data[key];

  String? getString(String key) => _data[key] as String?;

  int? getInt(String key) => _data[key] as int?;

  double? getDouble(String key) {
    final v = _data[key];
    if (v is int) return v.toDouble();
    return v as double?;
  }

  bool? getBool(String key) => _data[key] as bool?;

  List<String>? getStringList(String key) {
    final v = _data[key];
    if (v is List) return v.cast<String>();
    return null;
  }

  // ---- Write methods (same signatures as SharedPreferences) ----

  Future<bool> setString(String key, String value) async {
    _data[key] = value;
    _dirty = true;
    _saveDebouncer.run(() => _saveToFile());
    return true;
  }

  Future<bool> setInt(String key, int value) async {
    _data[key] = value;
    _dirty = true;
    _saveDebouncer.run(() => _saveToFile());
    return true;
  }

  Future<bool> setDouble(String key, double value) async {
    _data[key] = value;
    _dirty = true;
    _saveDebouncer.run(() => _saveToFile());
    return true;
  }

  Future<bool> setBool(String key, bool value) async {
    _data[key] = value;
    _dirty = true;
    _saveDebouncer.run(() => _saveToFile());
    return true;
  }

  Future<bool> setStringList(String key, List<String> value) async {
    _data[key] = value;
    _dirty = true;
    _saveDebouncer.run(() => _saveToFile());
    return true;
  }

  Future<bool> remove(String key) async {
    _data.remove(key);
    _dirty = true;
    _saveDebouncer.run(() => _saveToFile());
    return true;
  }

  Future<bool> clear() async {
    _data.clear();
    _dirty = true;
    _saveDebouncer.run(() => _saveToFile());
    return true;
  }

  /// Force a save to disk (called on app exit / critical moments).
  Future<void> flush() async {
    _saveDebouncer.dispose();
    await _saveToFile();
  }

  /// Batch update multiple key-value pairs and save once.
  /// This avoids multiple file writes when setting several values at once.
  Future<void> setValues(Map<String, dynamic> values) async {
    for (final entry in values.entries) {
      _data[entry.key] = entry.value;
    }
    _dirty = true;
    _saveDebouncer.run(() => _saveToFile());
  }

  /// Returns all keys currently stored.
  Set<String> get keys => _data.keys.toSet();

  /// Returns a copy of all settings as a Map.
  Map<String, dynamic> toMap() => Map<String, dynamic>.from(_data);

  /// Check if a key exists.
  bool containsKey(String key) => _data.containsKey(key);

  /// Reload from disk (useful after external import/restore).
  Future<void> reload() async => _loadFromFile();

  /// 根据游戏路径查找对应的整理目录
  /// 返回空字符串表示该游戏库未配置整理目录（不移动）
  static Future<String> getSortedPathForGame(String gamePath) async {
    return _getMappedPathForGame(gamePath, sorted: true);
  }

  /// 根据游戏路径查找对应的通关目录
  /// 返回空字符串表示该游戏库未配置通关目录
  static Future<String> getClearedPathForGame(String gamePath) async {
    return _getMappedPathForGame(gamePath, sorted: false);
  }

  static Future<bool> isConfiguredClearedBackupPath(String gamePath) async {
    final settings = await AppSettings.load();
    Iterable<String> mappedPaths(String key) {
      final raw = settings.getString(key);
      if (raw == null || !raw.startsWith('{')) return const [];
      return _decodePathMapping(raw).values.where((value) => value.isNotEmpty);
    }

    final sortedPaths = mappedPaths('sorted_paths').toList();
    final legacySorted = settings.getString('sorted_path') ?? '';
    if (sortedPaths.isEmpty && legacySorted.isNotEmpty) {
      sortedPaths.add(legacySorted);
    }
    final candidate = GamePathUtils.comparisonKey(gamePath);
    final roots = [
      for (final cleared in mappedPaths('cleared_paths')) '$cleared/Backup',
      for (final sorted in sortedPaths) '$sorted/Cleared/Backup',
    ];
    return roots.any((root) => ClearedGamePathUtils.isSameOrChildPath(
        candidate, GamePathUtils.comparisonKey(root)));
  }

  static Future<String> _getMappedPathForGame(String gamePath,
      {required bool sorted}) async {
    final prefs = await AppSettings.load();
    final sortedPaths = _decodePathMapping(prefs.getString('sorted_paths'));
    final clearedPaths = _decodePathMapping(prefs.getString('cleared_paths'));
    final libraries = <String, _LibraryPaths>{};

    void addLibraries(Map<String, String> mappings, {required bool isSorted}) {
      for (final entry in mappings.entries) {
        final root = _normalizePath(entry.key);
        if (root.isEmpty) continue;
        final library = libraries.putIfAbsent(root, () => _LibraryPaths(root));
        library.addPath(entry.value, sorted: isSorted);
      }
    }

    addLibraries(sortedPaths, isSorted: true);
    addLibraries(clearedPaths, isSorted: false);
    for (final libraryPath
        in _decodeLibraryPaths(prefs.getString('library_path'))) {
      final root = _normalizePath(libraryPath);
      if (root.isNotEmpty) {
        libraries.putIfAbsent(root, () => _LibraryPaths(root));
      }
    }

    final directMatches = libraries.values
        .where((library) =>
            ClearedGamePathUtils.isSameOrChildPath(gamePath, library.root))
        .toList();
    final matchingLibraries = <String, _LibraryPaths>{};
    if (directMatches.isNotEmpty) {
      final mostSpecificLength = directMatches
          .map((library) => _pathDepth(library.root))
          .reduce((left, right) => left > right ? left : right);
      for (final library in directMatches) {
        if (_pathDepth(library.root) == mostSpecificLength) {
          matchingLibraries[library.root] = library;
        }
      }
    }

    for (final library in libraries.values) {
      final destinationMatches = [
        ...library.sortedPaths.values,
        ...library.clearedPaths.values,
      ].any((destination) =>
          destination.isNotEmpty &&
          ClearedGamePathUtils.isSameOrChildPath(gamePath, destination));
      if (destinationMatches) {
        matchingLibraries[library.root] = library;
      }
    }
    return _resolveConsistentPath(matchingLibraries.values, sorted: sorted);
  }

  static List<String> _decodeLibraryPaths(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toList();
      }
      if (decoded is String) return [decoded];
    } catch (_) {}
    return [raw];
  }

  static Map<String, String> _decodePathMapping(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded
          .map((key, value) => MapEntry(key, value?.toString() ?? ''));
    } catch (_) {
      return const {};
    }
  }

  static String _normalizePath(String value) => value
      .replaceAll('\\', '/')
      .replaceAll(RegExp(r'/+'), '/')
      .replaceAll(RegExp(r'/$'), '')
      .toLowerCase();

  static int _pathDepth(String value) =>
      _normalizePath(value).split('/').where((part) => part.isNotEmpty).length;

  static String _resolveConsistentPath(Iterable<_LibraryPaths> libraries,
      {required bool sorted}) {
    String? selectedPath;
    String? normalizedPath;
    for (final library in libraries) {
      final candidate = library.path(sorted: sorted);
      if (candidate.isEmpty) return '';
      final normalizedCandidate = _normalizePath(candidate);
      if (normalizedPath != null && normalizedPath != normalizedCandidate) {
        return '';
      }
      selectedPath ??= candidate;
      normalizedPath ??= normalizedCandidate;
    }
    return selectedPath ?? '';
  }
}

class _LibraryPaths {
  final String root;
  final Map<String, String> sortedPaths = {};
  final Map<String, String> clearedPaths = {};

  _LibraryPaths(this.root);

  void addPath(String value, {required bool sorted}) {
    final paths = sorted ? sortedPaths : clearedPaths;
    paths.putIfAbsent(AppSettings._normalizePath(value), () => value);
  }

  String path({required bool sorted}) {
    final paths = sorted ? sortedPaths : clearedPaths;
    return paths.length == 1 ? paths.values.first : '';
  }
}

class Debouncer {
  final Duration delay;
  Timer? _timer;

  Debouncer({this.delay = const Duration(milliseconds: 300)});

  void run(VoidCallback action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void dispose() {
    _timer?.cancel();
  }
}
