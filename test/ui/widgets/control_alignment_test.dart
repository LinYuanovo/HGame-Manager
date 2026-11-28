import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/settings/settings_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/app_control_row.dart';
import 'package:hgame_manager/ui/widgets/app_dropdown.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';
import 'package:hgame_manager/ui/widgets/markdown_editor.dart';

class ControlTestSettings extends Fake implements AppSettings {
  final _strings = {
    'game_list_view_mode': 'poster',
    'game_list_pagination_mode': 'paginated'
  };
  @override
  String? getString(String key) => _strings[key];
  @override
  Future<bool> setString(String key, String value) async {
    _strings[key] = value;
    return true;
  }

  @override
  bool? getBool(String key) => false;
  @override
  double? getDouble(String key) => null;
  @override
  int? getInt(String key) => null;
  @override
  Object? get(String key) => null;
}

Future<void> pumpControlPage(WidgetTester tester, Widget page,
    {double scale = 1,
    double width = 1200,
    bool dark = false,
    GlobalKey? captureKey}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
  await tester.binding.setSurfaceSize(Size(width, 1100));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(ControlTestSettings())
    ],
    child: RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          theme: dark
              ? AppTheme.darkTheme(fontFamily: AppTypography.bundledFamily)
              : AppTheme.lightTheme(),
          builder: (context, child) => LayoutBuilder(
              builder: (context, constraints) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                      size: constraints.biggest,
                      textScaler: TextScaler.linear(scale),
                      disableAnimations: true),
                  child: child!)),
          home: Scaffold(body: page),
        )),
  ));
  await tester.pumpAndSettle();
}

Rect controlSurface(WidgetTester tester, Finder control) {
  final widget = tester.widget(control);
  if (widget is TextField) {
    final editable =
        find.descendant(of: control, matching: find.byType(EditableText));
    final container = InputDecorator.containerOf(tester.element(editable))!;
    return container.localToGlobal(Offset.zero) & container.size;
  }
  if (widget is ButtonStyleButton) {
    return tester.getRect(
        find.descendant(of: control, matching: find.byType(Material)).first);
  }
  return tester.getRect(control);
}

void expectEqualControlHeights(WidgetTester tester, List<Finder> controls) {
  final rects =
      controls.map((control) => controlSurface(tester, control)).toList();
  for (final rect in rects.skip(1)) {
    expect(rect.height, closeTo(rects.first.height, 1), reason: '$rects');
  }
}

void expectSquareToolbarIcon(WidgetTester tester, Finder button, String label) {
  final face =
      find.descendant(of: button, matching: find.byType(DecoratedBox)).first;
  final size = tester.getSize(face);
  expect(size.width, closeTo(size.height, 0.01), reason: '$label 的可见表面：$size');
  expect(tester.getSize(button), size, reason: '$label 的点击范围');
}

void main() {
  testWidgets('默认字体也标记为当前选项', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpControlPage(
        tester, const SettingsDialogContent(targetItem: '字体设置'),
        scale: 2);
    final dropdown = find.byType(AppDropdown<String>);
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('app-dropdown-item-0'));
    final selected = find.ancestor(
        of: first,
        matching: find.byWidgetPredicate((widget) =>
            widget is Semantics && widget.properties.selected == true));
    expect(selected, findsOneWidget);
  });

  testWidgets('大字号的窄详情编辑区仍可使用格式和插图按钮', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await pumpControlPage(
        tester,
        Center(
            child: SizedBox(
                width: 500,
                height: 450,
                child: MarkdownEditor(
                    controller: controller, imagePaths: const ['sample.png']))),
        scale: 2);
    expect(tester.takeException(), isNull);
    expect(find.byTooltip('粗体').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('插入图片'));
    await tester.pumpAndSettle();
    expect(find.text('sample.png').hitTestable(), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets('独立按钮沿用主题尺寸，同行只对齐可见高度 $dark', (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      List<Widget> buttons(String group) => [
            TextButton(
                key: ValueKey('$group-text'),
                onPressed: () {},
                child: const Text('选')),
            OutlinedButton(
                key: ValueKey('$group-outline'),
                onPressed: () {},
                child: const Text('选')),
            FilledButton(
                key: ValueKey('$group-filled'),
                onPressed: () {},
                child: const Text('选')),
            ElevatedButton(
                key: ValueKey('$group-elevated'),
                onPressed: () {},
                child: const Text('选')),
          ];
      await pumpControlPage(
          tester,
          Column(children: [
            ...buttons('single'),
            AppControlRow(children: [
              const Expanded(child: TextField(key: ValueKey('row-input'))),
              ...buttons('row')
            ]),
          ]),
          dark: dark);
      final theme =
          Theme.of(tester.element(find.byKey(const ValueKey('single-text'))));
      for (final style in [
        theme.textButtonTheme.style!,
        theme.outlinedButtonTheme.style!,
        theme.filledButtonTheme.style!,
        theme.elevatedButtonTheme.style!
      ]) {
        expect(style.minimumSize, isNull);
        expect(style.visualDensity, isNull);
        expect(style.tapTargetSize, isNull);
      }
      expect(theme.textButtonTheme.style!.padding, isNull);
      expect(theme.outlinedButtonTheme.style!.padding, isNull);
      expect(theme.filledButtonTheme.style!.padding, isNull);
      expect(
          theme.elevatedButtonTheme.style!.padding!.resolve({}),
          const EdgeInsets.symmetric(
              horizontal: GlassConstants.spacingLarge,
              vertical: GlassConstants.spacingCompact));
      final input =
          controlSurface(tester, find.byKey(const ValueKey('row-input')));
      for (final kind in ['text', 'outline', 'filled', 'elevated']) {
        final single =
            controlSurface(tester, find.byKey(ValueKey('single-$kind')));
        final row = controlSurface(tester, find.byKey(ValueKey('row-$kind')));
        expect(row.top, closeTo(input.top, 1), reason: kind);
        expect(row.bottom, closeTo(input.bottom, 1), reason: kind);
        expect(row.width, closeTo(single.width, 1), reason: kind);
      }
    });

    testWidgets('独立芯片和搜索框按原有内容和内边距取高 $dark', (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpControlPage(
          tester,
          const Column(children: [
            GlassChip(label: '标签'),
            GlassSearchBar(),
          ]),
          dark: dark);
      final label = tester.getSize(find.text('标签'));
      expect(
          tester.getSize(find.byType(GlassChip)).height,
          closeTo(
              label.height +
                  2 *
                      (GlassConstants.spacingSmall +
                          GlassConstants.spacingHairline),
              1));
      expect(
          tester.getSize(find.byType(GlassSearchBar)).height, closeTo(42, 1));
    });

    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('共享输入、下拉与各类按钮表面等高 $dark/$scale', (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpControlPage(
            tester,
            Center(
                child: AppControlRow(children: [
              const Expanded(
                  child: TextField(
                      key: ValueKey('field'),
                      textAlignVertical: TextAlignVertical.center)),
              AppDropdown<int>(
                  key: const ValueKey('dropdown'),
                  value: 0,
                  items: const [DropdownMenuItem(value: 0, child: Text('选择'))],
                  onChanged: (_) {}),
              TextButton(onPressed: () {}, child: const Text('文字')),
              OutlinedButton(onPressed: () {}, child: const Text('描边')),
              ElevatedButton(onPressed: () {}, child: const Text('按钮')),
              FilledButton(onPressed: () {}, child: const Text('填充')),
            ])),
            dark: dark,
            scale: scale);
        expectEqualControlHeights(tester, [
          find.byKey(const ValueKey('field')),
          find.byKey(const ValueKey('dropdown')),
          find.widgetWithText(TextButton, '文字'),
          find.widgetWithText(OutlinedButton, '描边'),
          find.widgetWithText(ElevatedButton, '按钮'),
          find.widgetWithText(FilledButton, '填充'),
        ]);
        for (final label in ['文字', '描边', '按钮', '填充']) {
          final paragraph =
              tester.renderObject<RenderParagraph>(find.text(label));
          for (final box in paragraph.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: label.length))) {
            expect(
                (Offset.zero & paragraph.size)
                    .inflate(1)
                    .contains(box.toRect().bottomRight),
                isTrue,
                reason: '$label $dark/$scale 文字应完整位于自身边界');
          }
        }
        expect(tester.takeException(), isNull);
      });

      testWidgets('代理设置可见表面等高并适应窄窗口 $dark/$scale', (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpControlPage(
            tester, const SettingsDialogContent(targetItem: '网络代理设置'),
            width: 1000, dark: dark, scale: scale);
        expectEqualControlHeights(tester, [
          find.widgetWithText(GlassChip, '不使用代理'),
          find.byKey(const ValueKey('proxy-test-address')),
          find.byKey(const ValueKey('proxy-test-button')),
        ]);
        expect(tester.takeException(), isNull);
      });

      testWidgets('域名输入与检测按钮等高 $dark/$scale', (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pumpControlPage(
            tester, const SettingsDialogContent(targetItem: '论坛自定义域名'),
            dark: dark, scale: scale);
        final input = find.byKey(const ValueKey('domain-2dfan-input'));
        await tester.ensureVisible(input);
        await tester.pumpAndSettle();
        expectEqualControlHeights(
            tester, [input, find.byKey(const ValueKey('domain-2dfan-detect'))]);
        expect(tester.takeException(), isNull);
      });

      testWidgets('游戏列表工具栏的图标为方形，文字按内容排布 $dark/$scale', (tester) async {
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final games = List.generate(
            8,
            (index) =>
                Game(id: index + 1, path: 'sample-$index', title: '测试 $index'));
        await pumpControlPage(
            tester, GameListWidget(games: games, onScanSavePaths: () {}),
            width: scale == 1 ? 1500 : 1000, dark: dark, scale: scale);
        for (final label in [
          '列表视图',
          '海报视图',
          '减少每行数量',
          '增加每行数量',
          '升序',
          '分页模式',
          '无限滚动',
          '多选模式',
          '扫描存档位置'
        ]) {
          expectSquareToolbarIcon(tester, find.byTooltip(label), label);
        }
        final title = find.widgetWithText(GlassChip, '标题');
        final date = find.widgetWithText(GlassChip, '添加时间');
        expect(tester.getSize(date).width,
            greaterThan(tester.getSize(title).width));
        for (final chip in [title, date]) {
          final text = find.descendant(of: chip, matching: find.byType(Text));
          expect(
              tester.getSize(chip).height,
              closeTo(
                  tester.getSize(text).height +
                      2 *
                          (GlassConstants.spacingSmall +
                              GlassConstants.spacingHairline),
                  1));
          expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
              isFalse);
        }
        await tester.tap(find.byTooltip('列表视图'));
        await tester.pumpAndSettle();
        for (final label in ['减少每页数量', '增加每页数量']) {
          expectSquareToolbarIcon(tester, find.byTooltip(label), label);
        }
        for (final arrow in [Icons.chevron_left, Icons.chevron_right]) {
          final button = find.ancestor(
              of: find.byIcon(arrow), matching: find.byType(AppActionSurface));
          expectSquareToolbarIcon(tester, button, '分页箭头');
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}
