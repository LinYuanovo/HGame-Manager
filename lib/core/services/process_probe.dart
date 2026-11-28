import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as win32;

class RunningProcess {
  final int pid;
  final int? parentPid;
  final String name;
  final String? executablePath;

  const RunningProcess(
      {required this.pid,
      required this.name,
      this.parentPid,
      this.executablePath});

  String get normalizedName => name.toLowerCase();
}

abstract class ProcessProbe {
  Future<List<RunningProcess>> snapshot();
}

class WindowsProcessProbe implements ProcessProbe {
  const WindowsProcessProbe();

  @override
  Future<List<RunningProcess>> snapshot() => Platform.isWindows
      ? Isolate.run(_windowsSnapshot)
      : Future.value(const <RunningProcess>[]);
}

// 对应 Windows SDK 的 PROCESSENTRY32W，指针大小字段随 ABI 对齐。
final class _ProcessEntry extends Struct {
  @Uint32()
  external int size;
  @Uint32()
  external int usage;
  @Uint32()
  external int pid;
  @UintPtr()
  external int defaultHeap;
  @Uint32()
  external int module;
  @Uint32()
  external int threads;
  @Uint32()
  external int parentPid;
  @Int32()
  external int basePriority;
  @Uint32()
  external int flags;
  @Array(260)
  external Array<Uint16> name;
}

typedef _NextNative = Int32 Function(IntPtr, Pointer<_ProcessEntry>);
typedef _Next = int Function(int, Pointer<_ProcessEntry>);

List<RunningProcess> _windowsSnapshot() => using((arena) {
      final kernel = DynamicLibrary.open('kernel32.dll');
      final createSnapshot = kernel.lookupFunction<
          IntPtr Function(Uint32, Uint32),
          int Function(int, int)>('CreateToolhelp32Snapshot');
      final first = kernel.lookupFunction<_NextNative, _Next>('Process32FirstW',
          isLeaf: true);
      final next = kernel.lookupFunction<_NextNative, _Next>('Process32NextW',
          isLeaf: true);
      final lastError = kernel
          .lookupFunction<Uint32 Function(), int Function()>('GetLastError',
              isLeaf: true);
      const snapshotProcesses = 2;
      final handle = createSnapshot(snapshotProcesses, 0);
      if (handle == win32.INVALID_HANDLE_VALUE) {
        throw OSError('无法取得进程快照', lastError());
      }
      try {
        final entry = arena<_ProcessEntry>()
          ..ref.size = sizeOf<_ProcessEntry>();
        const pathCapacity = 32768;
        final buffer = arena<Uint16>(pathCapacity).cast<Utf16>();
        final length = arena<Uint32>();
        final processes = <RunningProcess>[];
        var found = first(handle, entry);
        if (found == 0) throw OSError('无法读取进程快照', lastError());
        while (found != 0) {
          final info = entry.ref;
          if (info.pid > 0) {
            final units = <int>[];
            for (int index = 0; index < 260 && info.name[index] != 0; index++) {
              units.add(info.name[index]);
            }
            String? fullPath;
            final process = win32.OpenProcess(
                win32.PROCESS_QUERY_LIMITED_INFORMATION, 0, info.pid);
            if (process != 0) {
              try {
                length.value = pathCapacity;
                if (win32.QueryFullProcessImageName(
                        process, 0, buffer, length) !=
                    0) {
                  fullPath = buffer.toDartString(length: length.value);
                }
              } finally {
                win32.CloseHandle(process);
              }
            }
            processes.add(RunningProcess(
                pid: info.pid,
                parentPid: info.parentPid,
                name: String.fromCharCodes(units),
                executablePath: fullPath));
          }
          found = next(handle, entry);
        }
        final end = lastError();
        if (end != win32.ERROR_SUCCESS && end != win32.ERROR_NO_MORE_FILES) {
          throw OSError('进程快照读取中断', end);
        }
        return processes;
      } finally {
        win32.CloseHandle(handle);
      }
    });
