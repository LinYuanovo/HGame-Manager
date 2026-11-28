import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as path;

class AppPaths {
  // 标记的存在即表示已确认；便携标记不含盘符或绝对路径。
  static const rootSelectionFileName = '.hgm-portable-v1';
  static String? _exeOverride, _localOverride, _selected;
  static Future<String>? _pending;
  static AppDataRootConflictException? _conflict;

  static String get _exeDir =>
      _exeOverride ?? path.dirname(Platform.resolvedExecutable);
  static String get portableRoot => path.join(_exeDir, 'hgame_manager_data');
  static String get _localDir {
    final local = _localOverride ?? Platform.environment['LOCALAPPDATA'];
    if (local != null && path.isAbsolute(local))
      return path.join(local, 'HGame-Manager');
    final home =
        Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    if (home == null || !path.isAbsolute(home))
      throw const FileSystemException('找不到本地用户数据目录');
    return Platform.isWindows
        ? path.join(home, 'AppData', 'Local', 'HGame-Manager')
        : path.join(home, '.local', 'share', 'HGame-Manager');
  }

  static String get _userRoot => path.join(_localDir, 'hgame_manager_data');
  static File get _userSelection {
    final key =
        sha256.convert(utf8.encode(path.normalize(_exeDir).toLowerCase()));
    return File(path.join(_localDir, 'root_selections', '$key.user'));
  }

  static Future<String> get rootDir async {
    if (_selected != null) return _selected!;
    final pending = _pending ??= _resolve();
    try {
      final resolved = await pending;
      _selected = resolved;
      return resolved;
    } finally {
      if (identical(_pending, pending)) _pending = null;
    }
  }

  static Future<String> _resolve() async {
    _conflict = null;
    if (await _userSelection.exists()) {
      await _requireWritable(_userRoot, create: false);
      return _userRoot;
    }
    if (await File(path.join(portableRoot, rootSelectionFileName)).exists()) {
      if (await _writable(portableRoot)) return portableRoot;
      throw _conflict = AppDataRootConflictException(portableRoot, _userRoot,
          portableHasData: await _containsLibrary(portableRoot),
          userHasData: await _containsLibrary(_userRoot),
          reason: '已选便携目录不可写，可恢复权限后重试，或改用用户目录');
    }
    // 任何已有数据库/配置（含损坏文件）都应先区分归属，不能视为空库覆盖。
    if (await _containsLibrary(_userRoot)) {
      final portable = await _containsLibrary(portableRoot);
      throw _conflict = AppDataRootConflictException(portableRoot, _userRoot,
          portableHasData: portable,
          userHasData: true,
          reason: portable ? '便携目录和用户目录都已有数据' : '用户目录已有游戏库，本安装尚未选择数据目录');
    }
    if (!_isSystemInstall && await _writable(portableRoot, create: true)) {
      await File(path.join(portableRoot, rootSelectionFileName)).create();
      return portableRoot;
    }
    return _selectUser();
  }

  static bool get _isSystemInstall =>
      Platform.isWindows &&
      ['ProgramFiles', 'ProgramFiles(x86)', 'ProgramW6432', 'WINDIR']
          .any((key) {
        final base = Platform.environment[key];
        return base != null &&
            (_samePath(base, _exeDir) || path.isWithin(base, _exeDir));
      });

  static Future<bool> _containsLibrary(String root) async {
    for (final name in [
      'hgame_manager.db',
      'settings.json',
      'settings.json.bak'
    ]) {
      if (await File(path.join(root, name)).exists()) return true;
    }
    return false;
  }

  static Future<String> _selectUser() async {
    await _requireWritable(_userRoot, create: true);
    await _userSelection.create(recursive: true);
    return _userRoot;
  }

  static Future<void> selectRootAfterConflict(String requested) async {
    final conflict = _conflict;
    if (conflict == null || _selected != null) throw StateError('当前没有待确认的数据目录');
    if (_samePath(requested, conflict.portableRoot)) {
      await _requireWritable(portableRoot, create: true);
      await File(path.join(portableRoot, rootSelectionFileName)).create();
      _selected = portableRoot;
    } else if (_samePath(requested, conflict.userRoot)) {
      _selected = await _selectUser();
    } else {
      throw ArgumentError.value(requested, 'requested', '不是候选数据目录');
    }
    _conflict = null;
  }

  static Future<void> useRootFromMainWindow(String root) async {
    if (!path.isAbsolute(root))
      throw ArgumentError.value(root, 'root', '必须是绝对路径');
    if ((_selected != null || _pending != null) &&
        !path.equals(await rootDir, root)) {
      throw StateError('当前进程已选择其他数据目录');
    }
    _selected = path.normalize(root);
  }

  static Future<bool> canWriteExecutableDirectory(
      {String? executablePath}) async {
    final dir = executablePath == null ? _exeDir : path.dirname(executablePath);
    if (!Platform.isWindows || dir.replaceAll('/', r'\').startsWith(r'\\'))
      return false;
    try {
      return await _writable(dir);
    } on FileSystemException {
      return false;
    }
  }

  static Future<void> _requireWritable(String dir,
      {required bool create}) async {
    if (!await _writable(dir, create: create))
      throw FileSystemException('数据目录不可写或不存在', dir);
  }

  static Future<bool> _writable(String dir, {bool create = false}) async {
    final probe = File(path.join(
        dir, '.hgm-probe-$pid-${DateTime.now().microsecondsSinceEpoch}'));
    var created = false;
    try {
      if (create) await Directory(dir).create(recursive: true);
      await probe.create(exclusive: true);
      created = true;
      await probe.writeAsString('1', flush: true);
      await probe.delete();
      created = false;
      return true;
    } on FileSystemException {
      return false;
    } finally {
      if (created && await probe.exists()) await probe.delete();
    }
  }

  static bool _samePath(String first, String second) =>
      path.normalize(path.absolute(first)).toLowerCase() ==
      path.normalize(path.absolute(second)).toLowerCase();

  @visibleForTesting
  static void configureForTesting(
      {required String executableDirectory,
      required String localAppDataDirectory}) {
    overrideRootDirForTesting(null);
    _exeOverride = path.normalize(path.absolute(executableDirectory));
    _localOverride = path.normalize(path.absolute(localAppDataDirectory));
  }

  @visibleForTesting
  static void overrideRootDirForTesting(String? rootDir) {
    _exeOverride = null;
    _localOverride = null;
    _conflict = null;
    _pending = null;
    _selected = rootDir;
  }

  static Future<String> get settingsFile async =>
      path.join(await rootDir, 'settings.json');
  static Future<String> get databaseFile async =>
      path.join(await rootDir, 'hgame_manager.db');
  static Future<String> get clearedMetadataBackupDir async =>
      path.join(await rootDir, 'cleared_metadata_backups');
  static Future<String> clearedMetadataBackupFile(int gameId) async =>
      path.join(await clearedMetadataBackupDir, '$gameId.json');
}

class AppDataRootConflictException implements Exception {
  final String portableRoot;
  final String userRoot;
  final String reason;
  final bool portableHasData;
  final bool userHasData;

  const AppDataRootConflictException(this.portableRoot, this.userRoot,
      {required this.reason,
      this.portableHasData = false,
      this.userHasData = false});

  @override
  String toString() => reason;
}
