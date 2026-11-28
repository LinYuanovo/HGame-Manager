import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/app_update_service.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

class _FakeHttpClient extends http.BaseClient {
  final int statusCode;
  final String body;

  _FakeHttpClient({
    required this.statusCode,
    required this.body,
  });

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(body)),
      statusCode,
      headers: {'content-type': 'text/plain; charset=utf-8'},
    );
  }
}

void main() {
  test('selects the highest version from changelog entries', () async {
    final service = AppUpdateService(
      httpClient: _FakeHttpClient(
        statusCode: 200,
        body: '''
# Changelog

## v1.9.0
- Older

## v1.10.0
- Newest
''',
      ),
    );

    final result = await service.checkForUpdate(currentVersion: '1.8.0');

    expect(result.status, AppUpdateStatus.updateAvailable);
    expect(result.latestEntry?.version, '1.10.0');
    expect(result.latestEntry?.body, contains('Newest'));
  });

  test('returns all versions newer than the current version', () async {
    final service = AppUpdateService(
      httpClient: _FakeHttpClient(
        statusCode: 200,
        body: '''
## v1.4.7
- Newest

## v1.4.6
- Middle

## v1.4.5
- Current
''',
      ),
    );

    final result = await service.checkForUpdate(currentVersion: '1.4.5');

    expect(
      result.updateEntries.map((entry) => entry.version),
      ['1.4.7', '1.4.6'],
    );
  });

  test('returns up-to-date when remote version is not newer', () async {
    final service = AppUpdateService(
      httpClient: _FakeHttpClient(
        statusCode: 200,
        body: '## v1.4.6\n- Older release',
      ),
    );

    final result = await service.checkForUpdate(currentVersion: '1.4.7');

    expect(result.status, AppUpdateStatus.upToDate);
    expect(result.latestEntry?.version, '1.4.6');
  });

  test('returns unavailable for failed HTTP response', () async {
    final service = AppUpdateService(
      httpClient: _FakeHttpClient(statusCode: 503, body: ''),
    );

    final result = await service.checkForUpdate(currentVersion: '1.4.7');

    expect(result.status, AppUpdateStatus.unavailable);
    expect(result.currentVersion, '1.4.7');
  });

  test('builds the release ZIP URL from the version', () {
    expect(
      AppUpdateService.buildReleaseDownloadUri('1.4.8').toString(),
      'https://github.com/LinYuanovo/HGame-Manager/releases/download/'
      'v1.4.8/HGame-Manager-v1.4.8-windows.zip',
    );
  });

  test('checks update frequency thresholds', () {
    final now = DateTime(2026, 8, 9, 12);

    expect(
      AppUpdateService.shouldCheck(
        enabled: true,
        frequency: AppUpdateFrequency.startup,
        lastChecked: now,
        now: now,
      ),
      isTrue,
    );
    expect(
      AppUpdateService.shouldCheck(
        enabled: true,
        frequency: AppUpdateFrequency.daily,
        lastChecked: now.subtract(const Duration(hours: 23)),
        now: now,
      ),
      isFalse,
    );
    expect(
      AppUpdateService.shouldCheck(
        enabled: true,
        frequency: AppUpdateFrequency.weekly,
        lastChecked: now.subtract(const Duration(days: 7)),
        now: now,
      ),
      isTrue,
    );
    expect(
      AppUpdateService.shouldCheck(
        enabled: false,
        frequency: AppUpdateFrequency.monthly,
        lastChecked: null,
        now: now,
      ),
      isFalse,
    );
  });

  group('extractAndVerifyZip', () {
    test('extracts a valid zip successfully', () async {
      final temp = await Directory.systemTemp.createTemp('update_zip_test_');
      try {
        final zipFile = File('${temp.path}\\update.zip')
          ..writeAsBytesSync(
            _buildZip(
                {'hgame_manager.exe': 'exe-bytes', 'data\\readme.txt': 'hi'}),
          );
        final dest = Directory('${temp.path}\\out');
        await dest.create();

        await AppUpdateService.extractAndVerifyZip(zipFile, dest);

        expect(
          await File('${dest.path}\\hgame_manager.exe').readAsString(),
          'exe-bytes',
        );
        expect(
          await File('${dest.path}\\data\\readme.txt').readAsString(),
          'hi',
        );
      } finally {
        await temp.delete(recursive: true);
      }
    });

    test('rejects corrupted zip instead of extracting silently', () async {
      final temp = await Directory.systemTemp.createTemp('update_zip_test_');
      try {
        final bytes = _buildZip({
          'data.bin': List<int>.generate(64 * 1024, (i) => (i * 31) % 251),
        });
        // 篡改压缩数据区域的一个字节
        bytes[bytes.length ~/ 3] ^= 0xFF;
        final zipFile = File('${temp.path}\\update.zip')
          ..writeAsBytesSync(bytes);
        final dest = Directory('${temp.path}\\out');
        await dest.create();

        await expectLater(
          () => AppUpdateService.extractAndVerifyZip(zipFile, dest),
          throwsA(anything),
        );
      } finally {
        await temp.delete(recursive: true);
      }
    });
  });

  group('downloadAndInstall handoff', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('app_update_service_');
      final executableDirectory = Directory(path.join(temp.path, 'current'));
      await executableDirectory.create();
      AppPaths.configureForTesting(
        executableDirectory: executableDirectory.path,
        localAppDataDirectory: path.join(temp.path, 'local'),
      );
      AppUpdateService.startInstallForTesting = null;
    });

    tearDown(() async {
      AppUpdateService.startInstallForTesting = null;
      AppPaths.overrideRootDirForTesting(null);
      await temp.delete(recursive: true);
    });

    test('程序目录不可写时不下载、不准备缓存也不启动安装器', () async {
      if (!Platform.isWindows) return;
      final unrelatedWritableDirectory = Directory(
        path.join(temp.path, 'other-writable-directory'),
      );
      await unrelatedWritableDirectory.create();
      AppPaths.configureForTesting(
        executableDirectory: unrelatedWritableDirectory.path,
        localAppDataDirectory: path.join(temp.path, 'local'),
      );
      final executablePath =
          path.join(temp.path, 'missing-program', 'hgame_manager.exe');
      final client = _RangeZipClient(_buildZip({
        'release/hgame_manager.exe': 'new-executable',
      }));
      var installCount = 0;
      AppUpdateService.startInstallForTesting = (_, __) async {
        installCount++;
      };

      await expectLater(
        AppUpdateService(
          httpClient: client,
          cacheRoot: Directory(path.join(temp.path, 'cache')),
        ).downloadAndInstall(
          version: '9.9.8',
          executablePath: executablePath,
        ),
        throwsA(isA<AppUpdateManualDownloadRequired>()),
      );

      expect(client.requestCount, 0);
      expect(await Directory(path.join(temp.path, 'cache')).exists(), isFalse);
      expect(installCount, 0);
    });

    test('下载期间程序目录失去写入能力时保留已验证缓存并停止安装器', () async {
      if (!Platform.isWindows) return;
      final executablePath = path.join(
        temp.path,
        'current',
        'hgame_manager.exe',
      );
      final client = _RangeZipClient(_buildZip({
        'release/hgame_manager.exe': 'new-executable',
      }));
      var installCount = 0;
      AppUpdateService.startInstallForTesting = (_, __) async {
        installCount++;
      };

      await expectLater(
        AppUpdateService(
          httpClient: client,
          cacheRoot: Directory(path.join(temp.path, 'cache')),
        ).downloadAndInstall(
          version: '9.9.7',
          executablePath: executablePath,
          onVerified: () async {
            await Directory(path.dirname(executablePath)).delete();
          },
        ),
        throwsA(isA<AppUpdateManualDownloadRequired>()),
      );

      expect(client.requestCount, greaterThan(0));
      expect(installCount, 0);
      expect(
        await File(path.join(temp.path, 'cache', 'v9.9.7', '.extracted_ok'))
            .exists(),
        isTrue,
      );
    });

    test('waits for async onVerified before handing off installation',
        () async {
      if (!Platform.isWindows) return;

      final zip = _buildZip({
        'release/hgame_manager.exe': 'new-executable',
        'release/data.txt': 'complete payload',
      });
      final client = _RangeZipClient(zip);
      final completeProgress = <AppUpdateDownloadProgress>[];
      final callbackEntered = Completer<void>();
      final releaseVerification = Completer<void>();
      final events = <String>[];
      var installCount = 0;
      AppUpdateService.startInstallForTesting = (_, __) async {
        events.add('install');
        installCount++;
      };

      final task = AppUpdateService(
        httpClient: client,
        cacheRoot: Directory(path.join(temp.path, 'cache')),
      ).downloadAndInstall(
        version: '9.9.9',
        executablePath: path.join(temp.path, 'current', 'hgame_manager.exe'),
        onProgress: (progress) {
          if (progress.fraction == 1) completeProgress.add(progress);
        },
        onVerifying: () => events.add('verifying'),
        onVerified: () async {
          events.add('verified');
          callbackEntered.complete();
          await releaseVerification.future;
        },
      );

      await callbackEntered.future.timeout(const Duration(seconds: 5));
      expect(completeProgress, isNotEmpty);
      expect(installCount, 0);
      final extractedRoot = Directory(
        path.join(temp.path, 'cache', 'v9.9.9', 'extracted', 'release'),
      );
      expect(
        await File(path.join(extractedRoot.path, 'hgame_manager.exe'))
            .readAsString(),
        'new-executable',
      );
      expect(
        await File(path.join(extractedRoot.path, 'data.txt')).readAsString(),
        'complete payload',
      );
      final scriptDir = path.join(temp.path, 'cache', 'v9.9.9');
      final powershellScript = await File(
        path.join(scriptDir, 'update.ps1'),
      ).readAsString();
      final fallbackScript = await File(
        path.join(scriptDir, 'update_fallback.cmd'),
      ).readAsString();
      final bootstrapScript = await File(
        path.join(scriptDir, 'update_bootstrap.cmd'),
      ).readAsString();
      expect(powershellScript, contains(r'$old.WaitForExit()'));
      expect(powershellScript, contains(r'$oldPath -ine $ExecutablePath'));
      expect(powershellScript, isNot(contains('CloseMainWindow')));
      expect(powershellScript, isNot(contains('Stop-Process')));
      expect(powershellScript, isNot(contains('WaitForExit(10000)')));
      expect(fallbackScript, contains(':wait_for_process'));
      expect(fallbackScript, contains('goto wait_for_process'));
      expect(fallbackScript, isNot(contains('WAIT_COUNT')));
      expect(fallbackScript, isNot(contains('taskkill')));
      expect(bootstrapScript, contains('update.ps1'));
      expect(bootstrapScript, isNot(contains('installer.lock')));
      releaseVerification.complete();
      await task;
      expect(events, ['verifying', 'verified', 'install']);
      expect(installCount, 1);
    });

    test('does not hand off an invalid package after reaching 100 percent',
        () async {
      if (!Platform.isWindows) return;

      final client = _RangeZipClient(List<int>.filled(257, 0x5A));
      var reached100 = false;
      var verifyingCount = 0;
      var verifiedCount = 0;
      var installCount = 0;
      AppUpdateService.startInstallForTesting = (_, __) async {
        installCount++;
      };

      await expectLater(
        AppUpdateService(
          httpClient: client,
          cacheRoot: Directory(path.join(temp.path, 'cache')),
        ).downloadAndInstall(
          version: '9.9.10',
          executablePath: path.join(temp.path, 'current', 'hgame_manager.exe'),
          onProgress: (progress) {
            if (progress.fraction == 1) reached100 = true;
          },
          onVerifying: () {
            verifyingCount++;
          },
          onVerified: () async {
            verifiedCount++;
          },
        ),
        throwsA(isA<AppUpdateIntegrityException>()),
      );

      expect(reached100, isTrue);
      expect(verifyingCount, 2);
      expect(verifiedCount, 0);
      expect(installCount, 0);
    });

    test('rechecks a marked but corrupted cache before handoff', () async {
      if (!Platform.isWindows) return;

      final cacheDir = Directory(path.join(temp.path, 'cache', 'v9.9.11'));
      await cacheDir.create(recursive: true);
      await File(path.join(cacheDir.path, 'update.zip')).writeAsBytes(
        List<int>.filled(257, 0x5A),
      );
      await File(path.join(cacheDir.path, '.extracted_ok')).create();

      var installCount = 0;
      AppUpdateService.startInstallForTesting = (_, __) async {
        installCount++;
      };

      await expectLater(
        AppUpdateService(
          httpClient: _RangeZipClient(List<int>.filled(257, 0x5A)),
          cacheRoot: Directory(path.join(temp.path, 'cache')),
        ).downloadAndInstall(
          version: '9.9.11',
          executablePath: path.join(temp.path, 'current', 'hgame_manager.exe'),
        ),
        throwsA(isA<AppUpdateIntegrityException>()),
      );

      expect(installCount, 0);
      expect(
        await File(path.join(cacheDir.path, '.extracted_ok')).exists(),
        isFalse,
      );
    });
  });
}

class _RangeZipClient extends http.BaseClient {
  final List<int> bytes;
  int requestCount = 0;

  _RangeZipClient(this.bytes);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requestCount++;
    final range = request.headers['range'];
    if (range == null) {
      return http.StreamedResponse(
        Stream<List<int>>.value(bytes),
        200,
        headers: {'content-length': '${bytes.length}'},
      );
    }
    final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range);
    if (match == null) {
      return http.StreamedResponse(Stream<List<int>>.empty(), 416);
    }
    final start = int.parse(match.group(1)!);
    final requestedEnd = match.group(2);
    final end = requestedEnd == null || requestedEnd.isEmpty
        ? bytes.length - 1
        : int.parse(requestedEnd);
    if (start >= bytes.length || end < start) {
      return http.StreamedResponse(Stream<List<int>>.empty(), 416);
    }
    final boundedEnd = end.clamp(start, bytes.length - 1).toInt();
    final payload = bytes.sublist(start, boundedEnd + 1);
    return http.StreamedResponse(
      Stream<List<int>>.value(payload),
      206,
      headers: {
        'content-length': '${payload.length}',
        'content-range': 'bytes $start-$boundedEnd/${bytes.length}',
      },
    );
  }
}

List<int> _buildZip(Map<String, Object> files) {
  final archive = Archive();
  files.forEach((name, content) {
    final data =
        content is String ? utf8.encode(content) : content as List<int>;
    archive.addFile(ArchiveFile(name, data.length, data));
  });
  return ZipEncoder().encode(archive);
}
