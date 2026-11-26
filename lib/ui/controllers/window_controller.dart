import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import '../../core/utils/app_settings.dart';
import '../../core/utils/proxy_client.dart';
import '../../core/services/app_logger.dart';

abstract interface class WindowDraft {
  bool get blocksWindowClose;
  Future<bool> approveWindowClose();
  Future<bool> finishWindowClose();
}

class WindowController extends ChangeNotifier with WindowListener {
  static bool _closeBlocked = false;
  static bool _checkingClose = false;
  static final _drafts = <WindowDraft>[];

  final AppSettings _prefs;
  bool _isMaximized = false;
  Size? _lastNormalSize;
  Offset? _lastNormalPosition;

  static const double defaultWindowWidth = 1400;
  static const double defaultWindowHeight = 900;

  WindowController(this._prefs);

  bool get isMaximized => _isMaximized;

  static void setCloseBlocked(bool blocked) {
    _closeBlocked = blocked;
  }

  static void registerDraft(WindowDraft draft) => _drafts.add(draft);

  static void unregisterDraft(WindowDraft draft) => _drafts.remove(draft);

  static Future<void> runCloseIfAllowed(Future<void> Function() close) async {
    if (_checkingClose || _closeBlocked) return;
    _checkingClose = true;
    try {
      final drafts = _drafts.reversed.toList(growable: false);
      bool blocked() =>
          _closeBlocked ||
          drafts.length != _drafts.length ||
          drafts.any(
              (draft) => !_drafts.contains(draft) || draft.blocksWindowClose);
      for (final draft in drafts) {
        if (blocked() || !await draft.approveWindowClose()) return;
      }
      for (final draft in drafts) {
        if (blocked() || !await draft.finishWindowClose()) return;
      }
      if (!blocked()) await close();
    } finally {
      _checkingClose = false;
    }
  }

  Future<void> initialize() async {
    await windowManager.ensureInitialized();
    await windowManager.setPreventClose(true);
    windowManager.addListener(this);

    _isMaximized = _prefs.getBool('window_maximized') ?? false;

    // 如果之前是最大化，使用保存的尺寸（最大化时的实际尺寸）
    // 如果不是最大化，使用保存的普通尺寸
    var width = _prefs.getDouble('window_width') ?? defaultWindowWidth;
    var height = _prefs.getDouble('window_height') ?? defaultWindowHeight;
    var x = _prefs.getDouble('window_x');
    var y = _prefs.getDouble('window_y');

    if (width < 100 || width > 10000 || height < 100 || height > 10000) {
      width = defaultWindowWidth;
      height = defaultWindowHeight;
    }
    if (x != null && (x < -10000 || x > 10000)) x = null;
    if (y != null && (y < -10000 || y > 10000)) y = null;

    _lastNormalSize = Size(width, height);
    if (x != null && y != null) {
      _lastNormalPosition = Offset(x, y);
    }

    // 设置窗口
    await windowManager.setMinimumSize(const Size(1200, 700));
    await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
    await windowManager.setIcon('windows/runner/resources/app_icon.ico');
    await windowManager.setSize(Size(width, height));
    if (x != null && y != null) {
      await windowManager.setPosition(Offset(x, y));
    }
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> _saveWindowSettings() async {
    try {
      await _prefs.commitValues({
        'window_maximized': _isMaximized,
        'window_width': _lastNormalSize?.width ?? defaultWindowWidth,
        'window_height': _lastNormalSize?.height ?? defaultWindowHeight,
        'window_x': _lastNormalPosition?.dx ?? 0,
        'window_y': _lastNormalPosition?.dy ?? 0,
      });
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('Window', 'Error saving settings: $e', e, stackTrace);
    }
  }

  Future<void> close() async {
    await _closeWindow();
  }

  Future<void> toggleMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  Future<void> minimize() async {
    await windowManager.minimize();
  }

  Future<void> startDragging() async {
    await windowManager.startDragging();
  }

  @override
  void onWindowClose() {
    _closeWindow();
  }

  Future<void> _closeWindow() => runCloseIfAllowed(_finishClose);

  Future<void> _finishClose() async {
    await _saveWindowSettings();
    closeAllClients();
    AppLogger.instance.info('Lifecycle', '关闭主窗口，刷新日志');
    await AppLogger.instance.flush().timeout(
          const Duration(seconds: 2),
          onTimeout: () {},
        );
    if (Platform.isWindows) {
      windowManager.removeListener(this);
      _terminateWindowsProcess();
      return;
    }
    unawaited(Future<void>.delayed(
      const Duration(milliseconds: 250),
      () => exit(0),
    ));
  }

  void _terminateWindowsProcess() {
    try {
      final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
      final getCurrentProcess =
          kernel32.lookupFunction<ffi.IntPtr Function(), int Function()>(
              'GetCurrentProcess');
      final terminateProcess = kernel32.lookupFunction<
          ffi.Int32 Function(ffi.IntPtr, ffi.Uint32),
          int Function(int, int)>('TerminateProcess');
      terminateProcess(getCurrentProcess(), 0);
    } catch (_) {
      unawaited(Future<void>.delayed(
        const Duration(milliseconds: 250),
        () => exit(0),
      ));
    }
  }

  @override
  void onWindowResize() async {
    final isMax = await windowManager.isMaximized();
    if (!isMax) {
      _lastNormalSize = await windowManager.getSize();
      _lastNormalPosition = await windowManager.getPosition();
    }
  }

  @override
  void onWindowMaximize() async {
    _isMaximized = true;
    // 保存最大化后的实际尺寸
    _lastNormalSize = await windowManager.getSize();
    _lastNormalPosition = await windowManager.getPosition();
    unawaited(_saveWindowSettings());
    // 延迟通知，避免在动画过程中调用 setState
    WidgetsBinding.instance.addPostFrameCallback((_) {
      notifyListeners();
    });
  }

  @override
  void onWindowUnmaximize() async {
    _isMaximized = false;
    unawaited(_saveWindowSettings());
    // 延迟通知，避免在动画过程中调用 setState
    WidgetsBinding.instance.addPostFrameCallback((_) {
      notifyListeners();
    });
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }
}
