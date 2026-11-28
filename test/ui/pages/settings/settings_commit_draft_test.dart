import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/metadata_translation_config.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/services/guide_window_service.dart';
import 'package:hgame_manager/core/services/fan2d_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/settings/settings_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/core/utils/proxy_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late _Settings settings;

  setUp(() {
    settings = _Settings();
  });

  Future<_DomainService> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final domainService = _DomainService();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(settings),
        guideWindowServiceProvider.overrideWithValue(_GuideService()),
        fan2dServiceProvider.overrideWithValue(domainService),
      ],
      child: MaterialApp(
          theme: AppTheme.lightTheme(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.25)),
              child: child!),
          home: Scaffold(body: Consumer(builder: (context, ref, child) {
            return TextButton(
                onPressed: () => showSettingsDialog(context, ref),
                child: const Text('打开设置'));
          }))),
    ));
    await tester.tap(find.text('打开设置'));
    await tester.pumpAndSettle();
    return domainService;
  }

  test('代理测试使用草稿临时客户端，不保存配置', () async {
    final client = MockClient((request) async => http.Response('', 200));
    expect(
        await testProxyConnection('https://example.test/',
            proxyMode: 'custom',
            proxyUrl: 'http://127.0.0.1:9',
            clientOverride: client),
        isTrue);
    expect(settings.getString('proxy_mode'), isNull);
    expect(settings.getString('proxy_url'), isNull);
    expect(settings.commitCalls, 0);
  });

  Future<void> scrape(WidgetTester tester) async {
    await tester.tap(find.text('刮削').first);
    await tester.pumpAndSettle();
  }

  testWidgets('待保存布尔使用 Checkbox，改回原值不算脏，取消才询问', (tester) async {
    await pumpSettings(tester);
    await scrape(tester);
    expect(find.byKey(const ValueKey('scrape-review-enabled')), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('scrape-review-enabled')),
            matching: find.byType(Checkbox)),
        findsOneWidget);
    final checkbox = find.descendant(
        of: find.byKey(const ValueKey('scrape-review-enabled')),
        matching: find.byType(Checkbox));
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);
    expect(find.text('保存前核对刮削结果'), findsOneWidget);
    await tester.tap(find.text('保存前核对刮削结果'));
    await tester.pump();
    await tester.tap(find.text('保存前核对刮削结果'));
    await tester.pump();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsNothing);
    expect(settings.getBool(AppSettings.scrapeReviewEnabledKey), isNull);
  });

  testWidgets('即时项修改不触发弃稿，待保存翻译切页留稿且取消不落盘', (tester) async {
    await pumpSettings(tester);
    final immediate = find.descendant(
        of: find.ancestor(
            of: find.text('双击游戏卡片直接启动游戏'),
            matching: find.byType(GlassContainer)),
        matching: find.byType(Switch));
    final changed = !tester.widget<Switch>(immediate).value;
    await tester.ensureVisible(immediate);
    await tester.tap(immediate.hitTestable());
    await tester.pump();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsNothing);
    expect(find.byType(SettingsDialogContent), findsNothing);
    expect(settings.getBool('double_click_launch'), changed);
    await tester.tap(find.text('打开设置'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialogContent), findsOneWidget);
    await tester.ensureVisible(find.text('双击游戏卡片直接启动游戏'));
    expect(tester.widget<Switch>(immediate).value, changed);
    await scrape(tester);
    await tester
        .tap(find.byKey(const ValueKey('metadata-translation-enabled')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('通用').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('刮削').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-discard')), findsOneWidget);
    expect(MetadataTranslationConfig.fromSettings(settings).enabled, isFalse);
  });

  testWidgets('地址与模型分别报错聚焦，修正后单独消退', (tester) async {
    await pumpSettings(tester);
    await scrape(tester);
    await tester
        .tap(find.byKey(const ValueKey('metadata-translation-enabled')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('metadata-translation-provider')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LLM（OpenAI 兼容接口）').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, '保存').last);
    await tester.pumpAndSettle();
    final address = find.byWidgetPredicate((widget) =>
        widget is TextField && widget.decoration?.labelText == '接口地址');
    final model = find.byWidgetPredicate((widget) =>
        widget is TextField && widget.decoration?.labelText == '模型名称');
    expect(
        tester.widget<TextField>(address).decoration?.errorText, '请输入有效的接口地址');
    expect(tester.widget<TextField>(model).decoration?.errorText, '请输入模型名称');
    expect(tester.widget<TextField>(address).focusNode?.hasFocus, isTrue);
    await tester.enterText(address, 'not a url');
    await tester.pumpAndSettle();
    expect(
        tester.widget<TextField>(address).decoration?.errorText, '请输入有效的接口地址');
    await tester.enterText(address, 'https://example.test/v1');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(address).decoration?.errorText, isNull);
    expect(tester.widget<TextField>(model).decoration?.errorText, '请输入模型名称');
    await tester.enterText(model, 'fixture-model');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(model).decoration?.errorText, isNull);
    expect(MetadataTranslationConfig.fromSettings(settings).enabled, isFalse);
  });

  testWidgets('保存失败保持编辑不报成功，防重入并提交成功值', (tester) async {
    await pumpSettings(tester);
    await scrape(tester);
    await tester.tap(find.text('保存前核对刮削结果'));
    await tester.pump();
    settings.commit = Completer<void>();
    final save = find.byKey(const ValueKey('settings-save'));
    tester.widget<ElevatedButton>(save).onPressed!();
    tester.widget<ElevatedButton>(save).onPressed!();
    await tester.pump();
    expect(settings.commitCalls, 1);
    expect(tester.widget<ElevatedButton>(save).onPressed, isNull);
    settings.commit!.completeError(StateError('隔离写入失败'));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byWidgetPredicate((widget) =>
                widget is Semantics && widget.properties.liveRegion == true),
            matching: find.text('设置保存失败，请重试。')),
        findsOneWidget);
    expect(find.text('设置已保存'), findsNothing);
    expect(find.byType(SettingsDialogContent), findsOneWidget);

    settings.commit = null;
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(settings.getBool(AppSettings.scrapeReviewEnabledKey), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('保存并关闭期间再次编辑，不丢弃尚未提交的设置', (tester) async {
    await pumpSettings(tester);
    await scrape(tester);
    final toggle = find.text('保存前核对刮削结果');
    await tester.tap(toggle);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    settings.commit = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('draft-save')));
    await tester.pumpAndSettle();
    expect(settings.commitCalls, 1);
    await tester.tap(toggle);
    await tester.pump();
    settings.commit!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(SettingsDialogContent), findsOneWidget);
    expect(settings.getBool(AppSettings.scrapeReviewEnabledKey), isFalse);
    await tester.tap(find.byKey(const ValueKey('settings-save')));
    await tester.pumpAndSettle();
    expect(settings.getBool(AppSettings.scrapeReviewEnabledKey), isTrue);
    expect(find.byType(SettingsDialogContent), findsNothing);
  });

  testWidgets('域名检测自动保存且迟到结果不覆盖手填，取消仅放弃手填', (tester) async {
    final domainService = await pumpSettings(tester);
    await scrape(tester);
    final input = find.byKey(const ValueKey('domain-2dfan-input'));
    final detect = find.byKey(const ValueKey('domain-2dfan-detect'));
    await tester.ensureVisible(detect);
    await tester.tap(detect);
    await tester.pump();
    await tester.enterText(input, 'manual.example.test');
    await tester.pump();
    domainService.result.complete('detected.example.test');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text,
        'manual.example.test');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-discard')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-discard')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开设置'));
    await tester.pumpAndSettle();
    await scrape(tester);
    expect(find.byKey(const ValueKey('domain-2dfan-input')), findsOneWidget);
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    expect(domainService.result.isCompleted, isTrue);
  });
}

class _Settings extends Fake implements AppSettings {
  final values = <String, dynamic>{
    MetadataTranslationConfig.settingsKey:
        jsonEncode(const MetadataTranslationConfig().toMap()),
  };
  Completer<void>? commit;
  var commitCalls = 0;

  @override
  String? getString(String key) => values[key] as String?;
  @override
  bool? getBool(String key) => values[key] as bool?;
  @override
  int? getInt(String key) => values[key] as int?;
  @override
  double? getDouble(String key) => values[key] as double?;
  @override
  Object? get(String key) => values[key];
  @override
  Future<bool> setString(String key, String value) async {
    values[key] = value;
    return true;
  }

  @override
  Future<bool> setBool(String key, bool value) async {
    values[key] = value;
    return true;
  }

  @override
  Future<bool> setDouble(String key, double value) async {
    values[key] = value;
    return true;
  }

  @override
  Future<void> commitValues(Map<String, dynamic> changes) async {
    commitCalls++;
    await commit?.future;
    values.addAll(changes);
  }
}

class _GuideService extends Fake implements GuideWindowService {
  @override
  bool get hotkeysEnabled => false;

  @override
  Future<void> setReduceMotion(bool value) async {}
}

class _DomainService extends Fake implements Fan2dService {
  final result = Completer<String>();

  @override
  Future<String> detectAndSaveDomain() => result.future;
}
