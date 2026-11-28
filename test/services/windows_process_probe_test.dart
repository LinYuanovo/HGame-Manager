import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/process_probe.dart';
import 'package:path/path.dart' as path;

void main() {
  test('原生快照识别子进程的名称、路径、父 PID 和退出', () async {
    final executable =
        path.join(Platform.environment['SystemRoot']!, 'System32', 'sort.exe');
    final child = await Process.start(executable, []);
    const probe = WindowsProcessProbe();
    try {
      for (var attempt = 0; attempt < 12; attempt++) {
        final processes = await probe.snapshot();
        final entry = processes.singleWhere((item) => item.pid == child.pid);
        expect(entry.parentPid, pid);
        expect(entry.normalizedName, 'sort.exe');
        expect(entry.executablePath?.toLowerCase(), executable.toLowerCase());
      }
    } finally {
      await child.stdin.close();
      await child.exitCode.timeout(const Duration(seconds: 10), onTimeout: () {
        child.kill();
        return child.exitCode;
      });
    }
    final afterExit = await probe.snapshot();
    expect(
        afterExit.where((item) =>
            item.pid == child.pid && item.normalizedName == 'sort.exe'),
        isEmpty);
  }, skip: !Platform.isWindows);
}
