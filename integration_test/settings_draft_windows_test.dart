import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/ui/controllers/window_controller.dart';
import 'package:hgame_manager/core/services/guide_window_service.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/settings/settings_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:window_manager/window_manager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => TestWidgetsFlutterBinding.instance.testTextInput.register());
  tearDown(() => TestWidgetsFlutterBinding.instance.testTextInput.unregister());

  testWidgets('设置弹窗取消保留原配置，保存后重开可读取', (tester) async {
    final temporary =
        await Directory.systemTemp.createTemp('hgm-settings-dialog-');
    final root = path.normalize(temporary.absolute.path);
    if (!path.isWithin(Directory.systemTemp.absolute.path, root)) {
      throw StateError('测试配置目录不在系统临时目录');
    }
    AppPaths.overrideRootDirForTesting(path.join(root, 'app-data'));
    final settings =
        await AppSettings.loadFromFileForTest(path.join(root, 'settings.json'));
    await settings.setString('proxy_mode', 'none');
    await settings.setString('proxy_url', '');
    await settings.commitValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requests = <Uri>[];
    final slowResponse = Completer<void>();
    server.listen((request) async {
      requests.add(request.uri);
      if (request.uri.path == '/slow') await slowResponse.future;
      request.response.statusCode = 200;
      await request.response.close();
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      if (!slowResponse.isCompleted) slowResponse.complete();
      await server.close(force: true);
      await settings.flush();
      AppSettings.invalidateCache();
      AppPaths.overrideRootDirForTesting(null);
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(settings),
        guideWindowServiceProvider.overrideWithValue(_GuideService()),
      ],
      child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Scaffold(body: Consumer(builder: (context, ref, child) {
            return ElevatedButton(
                onPressed: () => showSettingsDialog(context, ref),
                child: const Text('打开设置'));
          }))),
    ));

    Future<void> open() async {
      await tester.tap(find.text('打开设置'));
      await tester.pumpAndSettle();
    }

    final sentinel = _NeverClose();
    WindowController.registerDraft(sentinel);
    addTearDown(() => WindowController.unregisterDraft(sentinel));
    await open();
    await tester.tap(find.text('刮削').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存前核对刮削结果'));
    await tester.pumpAndSettle();
    await _verifySystemCloseContinuesEditing(tester, settings);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-discard')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-discard')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialogContent), findsNothing);
    expect(settings.getBool(AppSettings.scrapeReviewEnabledKey), isNull);

    await open();
    await tester.tap(find.text('刮削').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存前核对刮削结果'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialogContent), findsNothing);
    final reloaded =
        await AppSettings.loadFromFileForTest(path.join(root, 'settings.json'));
    expect(reloaded.getBool(AppSettings.scrapeReviewEnabledKey), isFalse);

    await open();
    await tester.tap(find.text('网络').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('proxy-test-button')), findsOneWidget);
    await tester
        .ensureVisible(find.byKey(const ValueKey('proxy-test-address')));
    await tester.enterText(find.byKey(const ValueKey('proxy-test-address')),
        'http://127.0.0.1:${server.port}/probe');
    await tester.ensureVisible(find.text('自定义代理'));
    await tester.tap(find.text('自定义代理'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('proxy-address')));
    await tester.enterText(find.byKey(const ValueKey('proxy-address')), '');
    await tester.ensureVisible(find.text('不使用代理'));
    await tester.tap(find.text('不使用代理'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('proxy-test-button')));
    await tester.tap(find.byKey(const ValueKey('proxy-test-button')));
    await tester.pumpAndSettle();
    expect(requests.map((uri) => uri.path), ['/probe']);
    expect(find.text('连接成功'), findsOneWidget);
    final target = find.byKey(const ValueKey('proxy-test-address'));
    final probe = find.byKey(const ValueKey('proxy-test-button'));
    await tester.enterText(target, 'http://127.0.0.1:${server.port}/slow');
    await tester.pump();
    expect(find.text('连接成功'), findsNothing);
    await tester.tap(probe);
    for (var frame = 0; frame < 60 && requests.length < 2; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(requests.last.path, '/slow');
    await tester.tap(target.hitTestable());
    await tester.pump();
    final replacement = 'http://127.0.0.1:${server.port}/new';
    await tester.enterText(target, replacement);
    await tester.pump();
    expect(tester.widget<TextField>(target).controller!.text, replacement);
    slowResponse.complete();
    await tester.pumpAndSettle();
    expect(find.text('连接成功'), findsNothing);
    await tester.tap(probe);
    await tester.pumpAndSettle();
    expect(requests.last.path, '/new');
    expect(find.text('连接成功'), findsOneWidget);
    expect(reloaded.getString('proxy_test_url'), isNull);
    expect(reloaded.getString('proxy_mode'), 'none');
    expect(reloaded.getString('proxy_url'), '');
    final afterProxyTest =
        await AppSettings.loadFromFileForTest(path.join(root, 'settings.json'));
    expect(afterProxyTest.getString('proxy_test_url'), isNull);
    expect(afterProxyTest.getString('proxy_url'), '');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    if (find.byKey(const ValueKey('draft-discard')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const ValueKey('draft-discard')));
      await tester.pumpAndSettle();
    }
    expect(find.byType(SettingsDialogContent), findsNothing);
  }, skip: !Platform.isWindows);
}

Future<void> _verifySystemCloseContinuesEditing(
    WidgetTester tester, AppSettings settings) async {
  final controller = WindowController(settings);
  await windowManager.ensureInitialized();
  final wasPrevented = await windowManager.isPreventClose();
  await windowManager.setPreventClose(true);
  windowManager.addListener(controller);
  try {
    await windowManager.close();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-continue')));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialogContent), findsOneWidget);
    expect(
        tester
            .widget<Checkbox>(find.descendant(
                of: find.byKey(const ValueKey('scrape-review-enabled')),
                matching: find.byType(Checkbox)))
            .value,
        isFalse);
    expect(settings.getBool(AppSettings.scrapeReviewEnabledKey), isNull);
  } finally {
    controller.dispose();
    await windowManager.setPreventClose(wasPrevented);
  }
}

class _NeverClose implements WindowDraft {
  @override
  bool get blocksWindowClose => false;

  @override
  Future<bool> approveWindowClose() async => false;

  @override
  Future<bool> finishWindowClose() async => false;
}

class _GuideService extends Fake implements GuideWindowService {
  @override
  bool get hotkeysEnabled => false;

  @override
  Future<void> setReduceMotion(bool value) async {}
}
