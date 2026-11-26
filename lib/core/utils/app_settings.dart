import '../services/app_logger.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show mapEquals, visibleForTesting;
import 'package:flutter/widgets.dart' show VoidCallback;
import 'app_paths.dart';
import 'cleared_game_path_utils.dart';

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
  static const String scanMetadataFingerprintsKey =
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
    final prefs = await AppSettings.load();
    final raw = prefs.getString('sorted_paths') ?? '';
    if (raw.isEmpty) return '';

    Map<String, String> mapping;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      mapping = decoded.map((k, v) => MapEntry(k, v?.toString() ?? ''));
    } catch (_) {
      return '';
    }

    final normalizedGamePath = gamePath.replaceAll('/', '\\').toLowerCase();
    for (final entry in mapping.entries) {
      final libPath = entry.key.replaceAll('/', '\\').toLowerCase();
      final sortedPath = entry.value;
      if (sortedPath.isEmpty) continue;
      if (ClearedGamePathUtils.isSameOrChildPath(normalizedGamePath, libPath)) {
        return entry.value;
      }
    }
    // 游戏可能已被移到整理目录，检查是否在某个 sorted_path 下
    for (final entry in mapping.entries) {
      final sortedPath = entry.value;
      if (sortedPath.isEmpty) continue;
      final normalizedSorted = sortedPath.replaceAll('/', '\\').toLowerCase();
      if (ClearedGamePathUtils.isSameOrChildPath(
          normalizedGamePath, normalizedSorted)) {
        return sortedPath;
      }
    }
    return '';
  }

  /// 根据游戏路径查找对应的通关目录
  /// 返回空字符串表示该游戏库未配置通关目录
  static Future<String> getClearedPathForGame(String gamePath) async {
    final prefs = await AppSettings.load();
    final raw = prefs.getString('cleared_paths') ?? '';
    if (raw.isEmpty) return '';

    Map<String, String> mapping;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      mapping = decoded.map((k, v) => MapEntry(k, v?.toString() ?? ''));
    } catch (_) {
      return '';
    }

    final normalizedGamePath = gamePath.replaceAll('/', '\\').toLowerCase();
    for (final entry in mapping.entries) {
      final libPath = entry.key.replaceAll('/', '\\').toLowerCase();
      final clearedPath = entry.value;
      if (clearedPath.isEmpty) continue;
      if (ClearedGamePathUtils.isSameOrChildPath(normalizedGamePath, libPath)) {
        return entry.value;
      }
    }
    // 游戏可能已在通关目录下，检查是否在某个 cleared_path 下
    for (final entry in mapping.entries) {
      final clearedPath = entry.value;
      if (clearedPath.isEmpty) continue;
      final normalizedCleared = clearedPath.replaceAll('/', '\\').toLowerCase();
      if (ClearedGamePathUtils.isSameOrChildPath(
          normalizedGamePath, normalizedCleared)) {
        return clearedPath;
      }
    }
    return '';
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
