import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/models/scrape_review_item.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/providers/scrape_review_provider.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/services/scrape_review_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/scraper/parse_utils.dart';
import 'package:hgame_manager/ui/pages/scraper/scrape_review_dialog.dart';
import 'package:hgame_manager/ui/pages/settings/settings_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/game_path_dialog.dart';

void main() {
  test('确认开关默认开启，提示状态随应用容器生命周期重置', () {
    final settings = _MemorySettings();
    final first = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(settings)]);
    expect(first.read(scrapeReviewEnabledProvider), isTrue);
    expect(first.read(scrapeReviewSessionProvider).takeSettingsHint(), isTrue);
    expect(first.read(scrapeReviewSessionProvider).takeSettingsHint(), isFalse);
    settings.values[AppSettings.scrapeReviewEnabledKey] = false;
    first.invalidate(scrapeReviewEnabledProvider);
    expect(first.read(scrapeReviewEnabledProvider), isFalse);
    expect(first.read(scrapeReviewSessionProvider).takeSettingsHint(), isFalse);
    first.dispose();
    final restarted = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(settings)]);
    expect(restarted.read(scrapeReviewEnabledProvider), isFalse);
    expect(
        restarted.read(scrapeReviewSessionProvider).takeSettingsHint(), isTrue);
    restarted.dispose();
  });

  for (final dark in [false, true]) {
    testWidgets('${dark ? '深色' : '浅色'}提示只展示一次，直达开关并保留当前名称草稿', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final settings = _MemorySettings();
      final item = ScrapeReviewItem(
          game: Game(path: 'example', title: '原游戏'),
          candidate: GameInfo(title: '候选标题', sourceUrl: ''));
      await tester.pumpWidget(ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(settings)],
          child: MaterialApp(
              theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
              home: Scaffold(
                  body: Builder(
                      builder: (context) => TextButton(
                          onPressed: () => showScrapeReviewDialog(
                              context: context,
                              items: [item],
                              mode: ScrapeMode.quickScrape,
                              configs: const ScrapeModeConfigs(configs: {}),
                              repository: GameRepository(),
                              tagRepository: TagRepository()),
                          child: const Text('打开确认')))))));
      await tester.tap(find.text('打开确认'));
      await tester.pumpAndSettle();
      expect(find.text('前往设置'), findsOneWidget);
      await tester.enterText(
          find.byKey(const ValueKey('review-game-title')), '手动名称');
      await tester.tap(find.text('前往设置'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsDialogContent), findsOneWidget);
      final toggle = find.byKey(const ValueKey('scrape-review-enabled'));
      expect(toggle, findsOneWidget);
      expect(tester.getTopLeft(toggle).dy, greaterThanOrEqualTo(0));
      expect(tester.getBottomRight(toggle).dy, lessThan(1000));
      expect(
          tester
              .widget<Checkbox>(
                  find.descendant(of: toggle, matching: find.byType(Checkbox)))
              .value,
          isTrue);
      final label = tester.widget<Text>(find.text('保存前核对刮削结果'));
      expect(label.style!.fontSize, GlassConstants.fontControl);
      final hint = tester.widget<Text>(
          find.text('开启后可核对资料并修改游戏名称；关闭后自动保存成功结果。保存设置后对下一次刮削生效。'));
      expect(hint.style!.fontSize, GlassConstants.fontSmall);
      expect(hint.style!.height, AppTypography.compactHeight);
      final translationHint =
          tester.widget<Text>(find.text('翻译标题、简介、特点、更新日志和标签，保留原文供详情页切换查看。'));
      expect(translationHint.style, hint.style);
      expect(find.descendant(of: toggle, matching: find.text(hint.data!)),
          findsOneWidget);
      expect(
          label.style!.color, AppTheme.getTextPrimary(tester.element(toggle)));
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(item.applied, isFalse);
      await tester.tap(find.widgetWithText(OutlinedButton, '取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('draft-discard')));
      await tester.pumpAndSettle();
      expect(
          settings.getBool(AppSettings.scrapeReviewEnabledKey), isNot(false));
      expect(
          tester
              .widget<TextField>(
                  find.byKey(const ValueKey('review-game-title')))
              .controller!
              .text,
          '手动名称');
      await tester.tap(find.text('稍后继续'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开确认'));
      await tester.pumpAndSettle();
      expect(find.text('前往设置'), findsNothing);
      expect(find.byTooltip('刮削确认设置'), findsOneWidget);
      expect(item.customTitle, '手动名称');
      final titleInput = tester
          .widget<TextField>(find.byKey(const ValueKey('review-game-title')));
      expect(titleInput.style!.fontSize, GlassConstants.fontControl);
      expect(tester.widget<Text>(find.text('手动名称将在重刮和翻译时保留')).style!.fontSize,
          GlassConstants.fontBody);
      expect(find.byTooltip('下一项'), findsNothing);
      await tester.tap(find.text('稍后继续'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 9));
      expect(tester.takeException(), isNull);
    });

    testWidgets('${dark ? '深色' : '浅色'}批量候选名称分别保留，空名称阻止保存且可恢复', (tester) async {
      await tester.binding.setSurfaceSize(Size(dark ? 520 : 1000, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final items = [
        for (var i = 0; i < 2; i++)
          ScrapeReviewItem(
              game: Game(path: 'game$i'),
              candidate: GameInfo(title: '候选$i', sourceUrl: ''))
      ];
      var libraryRefreshes = 0;
      await tester.pumpWidget(MaterialApp(
          theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(dark ? 1.5 : 1)),
              child: child!),
          home: Scaffold(
              body: ScrapeReviewDialog(
                  items: items,
                  onChanged: () => libraryRefreshes++,
                  configs: const ScrapeModeConfigs(configs: {}),
                  service: ScrapeReviewService(
                      repository: GameRepository(),
                      tagRepository: TagRepository())))));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('review-game-title'));
      final restore = find.ancestor(
          of: find.text('恢复使用抓取名称'),
          matching: find.bySubtype<OutlinedButton>());
      expect(restore, findsOneWidget);
      expect(tester.getTopLeft(restore).dx - tester.getTopRight(field).dx,
          greaterThanOrEqualTo(GlassConstants.spacingCompact));
      void expectAlignedBorders() {
        final inputSurface = InputDecorator.containerOf(tester.element(
            find.descendant(of: field, matching: find.byType(EditableText))))!;
        final inputRect =
            inputSurface.localToGlobal(Offset.zero) & inputSurface.size;
        final buttonRect = tester.getRect(find
            .descendant(of: restore, matching: find.byType(Material))
            .first);
        expect(buttonRect.top, closeTo(inputRect.top, 0.5));
        expect(buttonRect.bottom, closeTo(inputRect.bottom, 0.5));
        expect(buttonRect.height,
            greaterThanOrEqualTo(LayoutConstants.controlHeight));
      }

      expectAlignedBorders();
      expect(tester.widget<OutlinedButton>(restore).onPressed, isNull);
      await tester.enterText(field, '手动一');
      await tester.tap(find.byTooltip('下一项'));
      await tester.pumpAndSettle();
      await tester.enterText(field, '手动二');
      await tester.tap(find.byTooltip('上一项'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, '手动一');
      expectAlignedBorders();
      await tester.enterText(field, '  ');
      await tester.pumpAndSettle();
      expect(find.text('游戏名称不能为空'), findsOneWidget);
      expectAlignedBorders();
      expect(items.first.canKeep, isFalse);
      expect(tester.widget<OutlinedButton>(restore).onPressed, isNotNull);
      await tester.tap(find.text('恢复使用抓取名称'));
      await tester.pumpAndSettle();
      expect(items.first.customTitle, isNull);
      expect(items.first.canKeep, isTrue);
      expect(tester.widget<TextField>(field).controller!.text, '候选0');
      expectAlignedBorders();
      expect(tester.widget<OutlinedButton>(restore).onPressed, isNull);
      expect(items.last.customTitle, '手动二');
      expect(libraryRefreshes, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('重新定位表单明确操作含义并检查完整路径', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? selected;
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () async {
                      selected = await showRelocateGameDialog(context,
                          currentPath: r'C:\Games\old');
                    },
                    child: const Text('重新定位'))))));
    await tester.tap(find.text('重新定位'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认关联'));
    await tester.pumpAndSettle();
    expect(find.text('请填写或选择完整的游戏文件夹路径'), findsOneWidget);
    await tester.enterText(
        find.byKey(const ValueKey('game-path-destination')), r'C:\Games\new');
    await tester.tap(find.text('确认关联'));
    await tester.pumpAndSettle();
    expect(selected, r'C:\Games\new');
    expect(tester.takeException(), isNull);
  });
}

class _MemorySettings implements AppSettings {
  final values = <String, Object?>{};
  @override
  String? getString(String key) => values[key] as String?;
  @override
  bool? getBool(String key) => values[key] as bool?;
  @override
  double? getDouble(String key) => values[key] as double?;
  @override
  int? getInt(String key) => values[key] as int?;
  @override
  Object? get(String key) => values[key];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
