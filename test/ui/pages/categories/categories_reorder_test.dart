import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/categories/categories_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/app_reorder_grid.dart';

class _FakeTags extends Fake implements TagRepository {
  final tags = List<Tag>.generate(
    10,
    (index) => Tag(
      id: index + 1,
      name: '${index.isEven ? '偶数' : '奇数'}$index',
      type: Tag.typeCustom,
      gameCount: 10 - index,
    ),
  );

  @override
  Future<List<Tag>> getCustomTags() async => List<Tag>.of(tags);

  @override
  Future<List<Tag>> getSeriesTags() async => [];

  @override
  Future<List<Tag>> getFavoriteTags() async => [];
}

class _FakeSettings extends Fake implements AppSettings {
  String? saved;
  int writes = 0;

  @override
  String? getString(String key) =>
      key == AppSettings.tagOrderKey ? saved : null;

  @override
  Future<bool> setString(String key, String value) async {
    expect(key, AppSettings.tagOrderKey);
    saved = value;
    writes++;
    return true;
  }

  List<String> get order =>
      ((jsonDecode(saved!)[Tag.typeCustom] as Map)['ids'] as List)
          .cast<String>();
}

Future<({AppReorderGrid<Tag> grid, _FakeSettings settings})> _pumpCategories(
    WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1400, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final settings = _FakeSettings();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(settings),
      tagRepositoryProvider.overrideWithValue(_FakeTags()),
    ],
    child: MaterialApp(
      theme: AppTheme.lightTheme(),
      themeAnimationDuration: Duration.zero,
      home: const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Scaffold(body: CategoriesPage()),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(
    of: find.byType(TabBar),
    matching: find.text('标签'),
  ));
  await tester.pumpAndSettle();
  return (
    grid: tester.widget<AppReorderGrid<Tag>>(find.byType(AppReorderGrid<Tag>)),
    settings: settings,
  );
}

AppReorderGrid<Tag> _grid(WidgetTester tester) =>
    tester.widget<AppReorderGrid<Tag>>(find.byType(AppReorderGrid<Tag>));

void main() {
  testWidgets('键盘实际移动分类并逐次保存，焦点留在原分类', (tester) async {
    final fixture = await _pumpCategories(tester);
    final first = fixture.grid.items.first;
    fixture.grid.itemFocusNode!(first).requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(fixture.settings.writes, 3);
    expect(fixture.settings.order,
        ['2', '3', '4', '5', '6', '7', '1', '8', '9', '10']);
    expect(_grid(tester).items.map((tag) => tag.id),
        [2, 3, 4, 5, 6, 7, 1, 8, 9, 10]);
    expect(_grid(tester).itemFocusNode!(first).hasFocus, isTrue);
  });

  testWidgets('搜索排序保留隐藏槽位，同位回调不写入', (tester) async {
    final fixture = await _pumpCategories(tester);
    await tester.enterText(
        find.byKey(const ValueKey('category-search-custom')), '偶数');
    await tester.pump();
    final grid = _grid(tester);
    expect(grid.items.map((tag) => tag.id), [1, 3, 5, 7, 9]);

    grid.onReorder(List<Tag>.of(grid.items));
    await tester.pump();
    expect(fixture.settings.writes, 0);
    expect(fixture.settings.saved, isNull);

    grid.onReorder([grid.items.first, grid.items.first, ...grid.items.skip(2)]);
    grid.onReorder(grid.items.take(4).toList());
    await tester.pump();
    expect(fixture.settings.writes, 0);
    expect(fixture.settings.saved, isNull);

    grid.onReorder(
        [grid.items[1], grid.items[2], grid.items[0], ...grid.items.skip(3)]);
    await tester.pump();
    expect(fixture.settings.writes, 1);
    expect(fixture.settings.order,
        ['3', '2', '5', '4', '1', '6', '7', '8', '9', '10']);
    expect(_grid(tester).items.map((tag) => tag.id), [3, 5, 1, 7, 9]);
  });

  testWidgets('右键提供单指前后移动，首项前移不保存', (tester) async {
    final fixture = await _pumpCategories(tester);
    await tester.tap(find.text('偶数0').hitTestable(),
        buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tag-move-back-1')));
    await tester.pumpAndSettle();
    expect(fixture.settings.writes, 0);

    await tester.tap(find.text('偶数0').hitTestable(),
        buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tag-move-forward-1')));
    await tester.pumpAndSettle();
    expect(fixture.settings.writes, 1);
    expect(fixture.settings.order,
        ['2', '1', '3', '4', '5', '6', '7', '8', '9', '10']);
    expect(_grid(tester).items.map((tag) => tag.id),
        [2, 1, 3, 4, 5, 6, 7, 8, 9, 10]);
  });

  testWidgets('拖动替身不持有主卡焦点或详情标题 Hero', (tester) async {
    final fixture = await _pumpCategories(tester);
    final tag = fixture.grid.items.first;
    final tiles = find.byType(Draggable<Tag>);
    final gesture = await tester.startGesture(tester.getCenter(tiles.first));
    await gesture.moveTo(tester.getCenter(tiles.at(2)));
    await tester.pump();
    final feedback = find.ancestor(
        of: find.text(tag.name), matching: find.byType(GlassCard));
    expect(feedback, findsOneWidget);
    expect(tester.widget<GlassCard>(feedback).focusNode, isNull);
    expect(find.descendant(of: feedback, matching: find.byType(Hero)),
        findsNothing);
    await gesture.cancel();
    await tester.pumpAndSettle();
  });
}
