import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/backup_entry.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/services/backup_service.dart';
import 'package:hgame_manager/core/services/webdav_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/games/cloud_backup_dialog.dart';
import 'package:hgame_manager/ui/pages/games/save_management_dialog.dart';
import 'package:hgame_manager/ui/pages/settings/settings_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('单游戏列表失败保留同配置旧数据，重试成功清除过期标记', (tester) async {
    _setViewport(tester, const Size(1200, 850));
    final service = _CloudFake()..files = [_file];
    await tester.pumpWidget(_app(
        overrides: [webdavServiceProvider.overrideWithValue(service)],
        child: CloudBackupDialog(
            game: Game(path: 'sample', title: 'sample'),
            webdavUrl: 'http://127.0.0.1:9',
            webdavUsername: 'first',
            webdavPassword: 'secret',
            onBackupDownloaded: () {})));
    await tester.pumpAndSettle();
    expect(find.text(_file.name), findsOneWidget);
    service.fail = true;
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.text(_file.name), findsOneWidget);
    expect(find.textContaining('上次成功'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('暂无云端备份'), findsNothing);
    service.fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('上次成功'), findsNothing);
    expect(service.folderCalls, 3);
  });

  testWidgets('账号变化后失败不能显示旧账号文件', (tester) async {
    _setViewport(tester, const Size(1200, 850));
    final service = _CloudFake()..files = [_file];
    late StateSetter update;
    var username = 'first';
    await tester.pumpWidget(_app(
        overrides: [webdavServiceProvider.overrideWithValue(service)],
        child: StatefulBuilder(builder: (context, setState) {
          update = setState;
          return CloudBackupDialog(
              game: Game(path: 'sample', title: 'sample'),
              webdavUrl: 'http://127.0.0.1:9',
              webdavUsername: username,
              webdavPassword: 'secret',
              onBackupDownloaded: () {});
        })));
    await tester.pumpAndSettle();
    service.fail = true;
    update(() => username = 'second');
    await tester.pumpAndSettle();
    expect(find.text(_file.name), findsNothing);
    expect(find.textContaining('身份验证'), findsOneWidget);
  });

  testWidgets('单游戏旧请求晚于账号变化返回时不写入新列表', (tester) async {
    _setViewport(tester, const Size(1200, 850));
    const secondFile = WebDavFile(name: 'second.zip', sizeBytes: 20);
    final service = _CloudFake()
      ..filesByUsername['first'] = [_file]
      ..filesByUsername['second'] = [secondFile];
    late StateSetter update;
    var username = 'first';
    await tester.pumpWidget(_app(
        overrides: [webdavServiceProvider.overrideWithValue(service)],
        child: StatefulBuilder(builder: (context, setState) {
          update = setState;
          return CloudBackupDialog(
              game: Game(path: 'sample', title: 'sample'),
              webdavUrl: 'http://127.0.0.1:9',
              webdavUsername: username,
              webdavPassword: 'secret',
              onBackupDownloaded: () {});
        })));
    await tester.pumpAndSettle();
    service.folderGate = Completer<void>();
    service.gatedUsername = 'first';
    await tester.tap(find.byTooltip('刷新'));
    await tester.pump();
    update(() => username = 'second');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(secondFile.name), findsOneWidget);
    expect(find.text(_file.name), findsNothing);
    service.folderGate!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(secondFile.name), findsOneWidget);
    expect(find.text(_file.name), findsNothing);
    expect(service.folderCalls, 3);
    expect(service.folderCredentials, ['first', 'first', 'second']);
    expect(service.gameCredentials, ['first', 'second']);
  });

  testWidgets('同一配置切换游戏后旧列表不能保留', (tester) async {
    _setViewport(tester, const Size(1200, 850));
    final service = _CloudFake()..files = [_file];
    late StateSetter update;
    var game = Game(id: 1, path: 'first', title: 'sample');
    await tester.pumpWidget(_app(
        overrides: [webdavServiceProvider.overrideWithValue(service)],
        child: StatefulBuilder(builder: (context, setState) {
          update = setState;
          return CloudBackupDialog(
              game: game,
              webdavUrl: 'http://127.0.0.1:9',
              webdavUsername: 'first',
              webdavPassword: 'secret',
              onBackupDownloaded: () {});
        })));
    await tester.pumpAndSettle();
    expect(find.text(_file.name), findsOneWidget);
    service.fail = true;
    update(() => game = Game(id: 2, path: 'second', title: 'other'));
    await tester.pumpAndSettle();
    expect(find.text(_file.name), findsNothing);
    expect(find.textContaining('身份验证'), findsOneWidget);
  });

  testWidgets('设置列表失败可重试且不清空上次成功数据', (tester) async {
    _setViewport(tester, const Size(1400, 1000));
    final service = _CloudFake()..files = [_file];
    await tester.pumpWidget(_app(overrides: [
      sharedPreferencesProvider.overrideWithValue(_SettingsFake()),
      webdavServiceProvider.overrideWithValue(service),
    ], child: const SettingsDialogContent(targetItem: 'WebDav云备份')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('查看备份'));
    await _tapViewBackups(tester);
    await tester.pumpAndSettle();
    expect(find.text(_file.name), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    service.fail = true;
    await _tapViewBackups(tester);
    await tester.pumpAndSettle();
    expect(find.text(_file.name), findsOneWidget);
    expect(find.textContaining('上次成功'), findsOneWidget);
    service.fail = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('上次成功'), findsNothing);
    expect(service.appListCalls, 3);
  });

  testWidgets('上传查重失败停止当前项且 PUT 为零', (tester) async {
    _setViewport(tester, const Size(1200, 850));
    final service = _CloudFake()..fail = true;
    await tester.pumpWidget(_app(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(_SettingsFake()),
          webdavServiceProvider.overrideWithValue(service),
          backupServiceProvider.overrideWithValue(_BackupFake()),
        ],
        child:
            SaveManagementDialog(game: Game(path: 'sample', title: 'sample'))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('备份至云端'));
    await tester.pumpAndSettle();
    expect(service.uploadCalls, 0);
    expect(find.text('无法确认云端备份是否已有同名文件，未上传'), findsOneWidget);
    expect(find.textContaining('上传成功'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('设置旧请求晚于账号编辑返回不弹旧列表且结束加载', (tester) async {
    _setViewport(tester, const Size(1400, 1000));
    final service = _CloudFake()..files = [_file];
    await tester.pumpWidget(_app(overrides: [
      sharedPreferencesProvider.overrideWithValue(_SettingsFake()),
      webdavServiceProvider.overrideWithValue(service),
    ], child: const SettingsDialogContent(targetItem: 'WebDav云备份')));
    await tester.pumpAndSettle();
    service.appGate = Completer<void>();
    await tester.ensureVisible(find.text('查看备份'));
    await _tapViewBackups(tester);
    await tester.pump();
    final username = find.byKey(const ValueKey('webdav-username-input'));
    await tester.enterText(username, 'changed');
    service.appGate!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('云端备份列表'), findsNothing);
    expect(find.text(_file.name), findsNothing);
    expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '查看备份'))
            .onPressed,
        isNotNull);
    expect(service.appListCalls, 1);
  });

  testWidgets('设置旧请求晚于改账号后的新请求返回不卡加载', (tester) async {
    _setViewport(tester, const Size(1400, 1000));
    final service = _CloudFake()..files = [_file];
    final appGates = <Completer<void>>[];
    service.onAppList = () {
      final gate = Completer<void>();
      appGates.add(gate);
      return gate.future;
    };
    await tester.pumpWidget(_app(overrides: [
      sharedPreferencesProvider.overrideWithValue(_SettingsFake()),
      webdavServiceProvider.overrideWithValue(service),
    ], child: const SettingsDialogContent(targetItem: 'WebDav云备份')));
    await tester.pumpAndSettle();
    await _tapViewBackups(tester);
    await tester.pump();
    final username = find.byKey(const ValueKey('webdav-username-input'));
    await tester.ensureVisible(username);
    await tester.enterText(username, 'changed');
    await tester.pump();
    await _tapViewBackups(tester);
    await tester.pump();
    expect(appGates.length, 2);
    appGates[1].complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('云端备份列表'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    appGates[0].complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('云端备份列表'), findsNothing);
    expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '查看备份'))
            .onPressed,
        isNotNull);
  });

  testWidgets('上传同名跳过，明确不存在才上传', (tester) async {
    _setViewport(tester, const Size(1200, 850));
    final service = _CloudFake()..files = [_file];
    final prefs = _SettingsFake();
    await tester.pumpWidget(_app(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          webdavServiceProvider.overrideWithValue(service),
          backupServiceProvider.overrideWithValue(_BackupFake()),
        ],
        child:
            SaveManagementDialog(game: Game(path: 'sample', title: 'sample'))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('备份至云端'));
    await tester.pumpAndSettle();
    expect(service.uploadCalls, 0);
    expect(find.text('该备份已存在于云端'), findsOneWidget);
    service.files = [];
    await tester.tap(find.byTooltip('备份至云端'));
    await tester.pumpAndSettle();
    expect(service.uploadCalls, 1);
    await tester.pump(const Duration(seconds: 5));
  });
}

const _file = WebDavFile(name: 'sample.zip', sizeBytes: 12);

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tapViewBackups(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('webdav-list-backups'));
  var visible = false;
  for (var frame = 0; frame < 20; frame++) {
    if (button.evaluate().isEmpty) {
      await tester.pump(const Duration(milliseconds: 50));
      continue;
    }
    await Scrollable.ensureVisible(button.evaluate().single,
        duration: Duration.zero, alignment: .5);
    await tester.pump(const Duration(milliseconds: 50));
    if (button.hitTestable().evaluate().isNotEmpty &&
        tester.widget<ElevatedButton>(button).onPressed != null) {
      visible = true;
      break;
    }
  }
  expect(visible, isTrue, reason: '查看备份按钮应在有限帧内可见、启用且不被遮挡');
  await tester.tap(button);
  await tester.pump();
}

Widget _app({required Widget child, List<Override> overrides = const []}) {
  return ProviderScope(
      overrides: overrides,
      child: MaterialApp(
          theme: AppTheme.lightTheme(),
          builder: (context, page) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: page!),
          home: Scaffold(body: child)));
}

class _CloudFake extends Fake implements WebdavService {
  bool fail = false;
  List<WebDavFile> files = [];
  int folderCalls = 0;
  int appListCalls = 0;
  int uploadCalls = 0;
  Completer<void>? folderGate;
  Completer<void>? appGate;
  Completer<void>? gameGate;
  Future<void> Function()? onAppList;
  final folderCredentials = <String>[];
  final gameCredentials = <String>[];
  String? gatedUsername;
  final filesByUsername = <String, List<WebDavFile>>{};

  Never _throw() => throw const WebDavListException(
      WebDavListErrorKind.authentication, '身份验证失败，请检查账号');

  @override
  Future<List<String>> listGameFolders(
      {required String serverUrl,
      required String username,
      required String password}) async {
    folderCalls++;
    folderCredentials.add(username);
    if (fail) _throw();
    final result = ['sample'];
    if (gatedUsername == null || gatedUsername == username) {
      await folderGate?.future;
    }
    return result;
  }

  @override
  Future<List<WebDavFile>> listGameBackups(
      {required String serverUrl,
      required String username,
      required String password,
      required String gameFolder}) async {
    gameCredentials.add(username);
    if (fail) _throw();
    final result = filesByUsername[username] ?? files;
    await gameGate?.future;
    return result;
  }

  @override
  Future<List<WebDavFile>> listBackups(
      {required String serverUrl,
      required String username,
      required String password}) async {
    appListCalls++;
    if (fail) _throw();
    final result = files;
    await onAppList?.call();
    await appGate?.future;
    return result;
  }

  @override
  Future<bool> uploadGameBackup(
      {required String serverUrl,
      required String username,
      required String password,
      required String gameFolder,
      required String localFilePath}) async {
    uploadCalls++;
    return true;
  }
}

class _SettingsFake extends Fake implements AppSettings {
  @override
  String? getString(String key) => switch (key) {
        'webdav_url' => 'http://127.0.0.1:9',
        'webdav_username' => 'test',
        'webdav_password' => 'secret',
        _ => null,
      };
  @override
  bool? getBool(String key) => false;
  @override
  int? getInt(String key) => null;
  @override
  double? getDouble(String key) => null;
}

class _BackupFake extends Fake implements BackupService {
  @override
  Future<List<BackupEntry>> listBackups(String gamePath) async => const [
        BackupEntry(
            name: 'sample',
            fileName: 'sample.zip',
            sizeBytes: 12,
            filePath: 'sample.zip')
      ];
  @override
  Future<BackupEntry?> autoImportSaveFolder(String gamePath) async => null;
}
