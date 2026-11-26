import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_logger.dart';

class ToolLaunchRequest {
  final String executablePath;
  final List<String> arguments;
  final String? workingDirectory;

  const ToolLaunchRequest({
    required this.executablePath,
    this.arguments = const [],
    this.workingDirectory,
  });
}

typedef ToolProcessStarter = Future<Process> Function(
    ToolLaunchRequest request);

enum ToolLaunchPhase { idle, starting, running, launchFailed, exited }

enum ToolLaunchResult { started, launchFailed, alreadyRunning }

@immutable
class ToolLaunchState {
  final ToolLaunchPhase phase;
  final int? exitCode;

  const ToolLaunchState._(this.phase, [this.exitCode]);

  static const idle = ToolLaunchState._(ToolLaunchPhase.idle);
  static const starting = ToolLaunchState._(ToolLaunchPhase.starting);
  static const running = ToolLaunchState._(ToolLaunchPhase.running);
  static const launchFailed = ToolLaunchState._(ToolLaunchPhase.launchFailed);

  const ToolLaunchState.exited(int exitCode)
      : this._(ToolLaunchPhase.exited, exitCode);

  bool get isActive =>
      phase == ToolLaunchPhase.starting || phase == ToolLaunchPhase.running;
}

class ToolLaunchService extends ChangeNotifier {
  ToolLaunchService({ToolProcessStarter? processStarter})
      : _processStarter = processStarter ?? _startProcess;

  final ToolProcessStarter _processStarter;
  final _states = <Object, ToolLaunchState>{};
  final _operations = <Object, int>{};
  var _disposed = false;
  int _sequence = 0;

  ToolLaunchState stateFor(Object toolKey) =>
      _states[toolKey] ?? ToolLaunchState.idle;

  Future<ToolLaunchResult> launch({
    required Object toolKey,
    required String executablePath,
    List<String> arguments = const [],
    String? workingDirectory,
  }) async {
    if (_disposed) return ToolLaunchResult.launchFailed;
    if (stateFor(toolKey).isActive) return ToolLaunchResult.alreadyRunning;
    final operation = ++_sequence;
    _operations[toolKey] = operation;
    _setState(toolKey, ToolLaunchState.starting);
    try {
      final process = await _processStarter(ToolLaunchRequest(
        executablePath: executablePath,
        arguments: List.unmodifiable(arguments),
        workingDirectory: workingDirectory,
      ));
      if (_isCurrent(toolKey, operation, ToolLaunchPhase.starting)) {
        _setState(toolKey, ToolLaunchState.running);
        _watchExit(toolKey, operation, process);
      }
      return ToolLaunchResult.started;
    } catch (error, stackTrace) {
      AppLogger.instance.error('ToolLaunch', '工具进程启动失败', error, stackTrace);
      if (_isCurrent(toolKey, operation, ToolLaunchPhase.starting)) {
        _setState(toolKey, ToolLaunchState.launchFailed);
      }
      return ToolLaunchResult.launchFailed;
    }
  }

  void _watchExit(Object toolKey, int operation, Process process) {
    process.exitCode.then((exitCode) {
      if (_isCurrent(toolKey, operation, ToolLaunchPhase.running)) {
        _setState(toolKey, ToolLaunchState.exited(exitCode));
      }
    }, onError: (Object error, StackTrace stackTrace) {
      AppLogger.instance.error('ToolLaunch', '工具进程退出状态读取失败', error, stackTrace);
      if (_isCurrent(toolKey, operation, ToolLaunchPhase.starting) ||
          _isCurrent(toolKey, operation, ToolLaunchPhase.running)) {
        _setState(toolKey, ToolLaunchState.idle);
      }
    });
  }

  void reset(Object toolKey) {
    _operations.remove(toolKey);
    if (_states.remove(toolKey) != null) notifyListeners();
  }

  void _setState(Object toolKey, ToolLaunchState state) {
    if (_disposed) return;
    _states[toolKey] = state;
    notifyListeners();
  }

  bool _isCurrent(Object toolKey, int operation, ToolLaunchPhase phase) =>
      !_disposed &&
      _operations[toolKey] == operation &&
      stateFor(toolKey).phase == phase;

  static Future<Process> _startProcess(ToolLaunchRequest request) async {
    if (!await File(request.executablePath).exists()) {
      throw const FileSystemException('工具文件不存在');
    }
    return Process.start(
      request.executablePath,
      request.arguments,
      workingDirectory: request.workingDirectory,
      mode: ProcessStartMode.inheritStdio,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
