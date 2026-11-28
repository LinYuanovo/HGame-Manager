import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/backup_entry.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/services/backup_service.dart';
import 'package:hgame_manager/core/services/webdav_service.dart';
import 'package:hgame_manager/ui/pages/games/cloud_backup_dialog.dart';
import 'package:hgame_manager/ui/pages/games/save_management_dialog.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/restore_confirmation_dialog.dart';
import 'package:path/path.dart' as p;

const _savePath = r'C:\virtual-saves';
const _backup = BackupEntry(
  name: '测试备份',
  fileName: 'test.zip',
  sizeBytes: 4,
  filePath: r'C:\virtual-backups\test.zip',
);
const _protectionBackup = BackupEntry(
  name: '还原前备份',
  fileName: 'pre-restore.zip',
  sizeBytes: 4,
  source: BackupSource.preRestore,
  filePath: r'C:\virtual-backups\pre-restore.zip',
);
const _cloudFile = WebDavFile(name: 'cloud-test.zip', sizeBytes: 4);

void main() {
  testWidgets('暗色两倍字号下长路径可滚动，取消和确认保持可见', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final longPath = List.filled(40, '示例游戏的长存档目录').join(r'\');
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme(),
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!),
      home: Scaffold(
          body: Builder(
              builder: (context) => TextButton(
                  onPressed: () => showRestoreConfirmationDialog(
                      context: context, message: '还原示例备份。', savePath: longPath),
                  child: const Text('打开确认')))),
    ));
    await tester.tap(find.text('打开确认'));
    await tester.pumpAndSettle();
    final scroll = find.ancestor(
        of: find.textContaining(longPath), matching: find.byType(Scrollable));
    expect(tester.state<ScrollableState>(scroll).position.maxScrollExtent,
        greaterThan(0));
    expect(find.widgetWithText(ElevatedButton, '确认还原').hitTestable(),
        findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消').hitTestable());
    await tester.pumpAndSettle();
    expect(find.textContaining(longPath), findsNothing);
  });

  testWidgets('本地还原取消不调用服务，失败后刷新保护备份并保留错误', (tester) async {
    final service = _FakeBackupService();
    await _pump(
        tester,
        ProviderScope(
          overrides: [backupServiceProvider.overrideWithValue(service)],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: Scaffold(
              body: SaveManagementDialog(
                game: Game(
                    id: 1,
                    path: 'virtual-game',
                    title: '测试游戏',
                    savePath: _savePath),
              ),
            ),
          ),
        ));

    await tester.tap(find.byTooltip('还原到此备份'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, '确认还原'), findsNothing);
    expect(find.textContaining('目标路径：$_savePath'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(service.restoreCalls, 0);

    await tester.tap(find.byTooltip('还原到此备份'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, '确认还原'));
    await tester.pumpAndSettle();

    expect(service.restoreCalls, 1);
    expect(service.listCalls, 2);
    expect(find.text(_protectionBackup.name), findsOneWidget);
    expect(find.textContaining('还原未完成，请先核对存档目录和还原前备份'), findsOneWidget);
    expect(find.text('还原成功'), findsNothing);
  });

  testWidgets('云端还原取消不下载，失败后定位下载文件且不提示成功', (tester) async {
    final directory = _FakeDirectory(r'C:\virtual-backups');
    final restoreResult = Completer<bool>();
    final backupService = _FakeBackupService(backupDirectory: directory)
      ..restoreResult = restoreResult;
    final webdavService = _FakeWebdavService();
    var downloadedCallbackCalls = 0;
    final locatedFiles = <String>[];
    await _pump(
      tester,
      ProviderScope(
        overrides: [
          backupServiceProvider.overrideWithValue(backupService),
          webdavServiceProvider.overrideWithValue(webdavService),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Scaffold(
            body: CloudBackupDialog(
              game: Game(
                  id: 1,
                  path: 'virtual-game',
                  title: '测试游戏',
                  savePath: _savePath),
              webdavUrl: 'http://example.invalid',
              webdavUsername: 'test',
              webdavPassword: 'test',
              onBackupDownloaded: () => downloadedCallbackCalls++,
              onBackupLocated: locatedFiles.add,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('恢复到此备份'));
    await tester.pump();
    await tester.pump(AppMotion.slow);
    expect(find.widgetWithText(AlertDialog, '确认还原'), findsNothing);
    expect(find.textContaining('目标路径：$_savePath'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(webdavService.downloadCalls, 0);
    expect(backupService.restoreCalls, 0);
    expect(locatedFiles, isEmpty);
    expect(downloadedCallbackCalls, 0);

    await tester.tap(find.byTooltip('恢复到此备份'));
    await tester.pump();
    await tester.pump(AppMotion.slow);
    await tester.tap(find.widgetWithText(ElevatedButton, '确认还原'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(webdavService.downloadCalls, 1);
    expect(backupService.restoreCalls, 1);
    expect(locatedFiles, isEmpty);
    expect(downloadedCallbackCalls, 0);

    restoreResult.complete(false);
    await tester.pumpAndSettle();
    expect(locatedFiles, [p.join(directory.path, _cloudFile.name)]);
    expect(webdavService.downloadedPaths, locatedFiles);
    expect(downloadedCallbackCalls, 0);
    expect(find.textContaining('还原未完成，请先核对存档目录和还原前备份'), findsOneWidget);
    expect(find.text('恢复成功'), findsNothing);
  });
}

Future<void> _pump(WidgetTester tester, Widget app) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
}

class _FakeBackupService extends Fake implements BackupService {
  _FakeBackupService({this.backupDirectory});

  final Directory? backupDirectory;
  final backups = <BackupEntry>[_backup];
  int listCalls = 0;
  int restoreCalls = 0;
  Completer<bool>? restoreResult;

  @override
  Directory getBackupDir(String gamePath) =>
      backupDirectory ?? _FakeDirectory(r'C:\virtual-backups');

  @override
  Future<List<BackupEntry>> listBackups(String gamePath) async {
    listCalls++;
    return List.of(backups);
  }

  @override
  Future<BackupEntry?> autoImportSaveFolder(String gamePath) async => null;

  @override
  Future<bool> restoreBackup({
    required String gamePath,
    required String backupFilePath,
    required String savePath,
  }) async {
    restoreCalls++;
    if (backupDirectory == null) backups.add(_protectionBackup);
    final result = restoreResult;
    if (result == null) return false;
    return result.future;
  }
}

class _FakeDirectory extends Fake implements Directory {
  _FakeDirectory(this.path);

  @override
  final String path;

  @override
  Future<bool> exists() async => true;
}

class _FakeWebdavService extends Fake implements WebdavService {
  int downloadCalls = 0;
  final downloadedPaths = <String>[];

  @override
  Future<List<String>> listGameFolders({
    required String serverUrl,
    required String username,
    required String password,
  }) async =>
      ['测试游戏'];

  @override
  Future<List<WebDavFile>> listGameBackups({
    required String serverUrl,
    required String username,
    required String password,
    required String gameFolder,
  }) async =>
      [_cloudFile];

  @override
  Future<bool> downloadGameBackup({
    required String serverUrl,
    required String username,
    required String password,
    required String gameFolder,
    required String remoteFileName,
    required String localPath,
  }) async {
    downloadCalls++;
    downloadedPaths.add(localPath);
    return true;
  }
}
