import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/categories/categories_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Settings extends Fake implements AppSettings {
  @override
  String? getString(String key) => null;
  @override
  bool? getBool(String key) => null;
  @override
  int? getInt(String key) => null;
  @override
  double? getDouble(String key) => null;
  @override
  Object? get(String key) => null;
  @override
  Future<bool> setString(String key, String value) async => true;
}

class _Tags extends Fake implements TagRepository {
  final added = <String>[];
  final stored = <Tag>[];
  @override
  Future<int> insertOrGetTag(String name, String type,
      {String? displayName, DatabaseExecutor? executor}) async {
    added.add('$type:$name');
    final id = stored.length + 1;
    stored.add(Tag(id: id, name: name, type: type, displayName: displayName));
    return id;
  }
}

void main() {
  for (final type in [Tag.typeCustom, Tag.typeSeries]) {
    testWidgets('${type == Tag.typeCustom ? '标签' : '系列'}真空保留添加入口',
        (tester) async {
      final repository = _Tags();
      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(_Settings()),
        tagRepositoryProvider.overrideWithValue(repository),
        allTagsProvider.overrideWith((ref) async => repository.stored
            .where((tag) => tag.type == Tag.typeCustom)
            .toList()),
        allSeriesProvider.overrideWith((ref) async => repository.stored
            .where((tag) => tag.type == Tag.typeSeries)
            .toList()),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: CategoriesPage()))));
      await tester.pumpAndSettle();
      if (type == Tag.typeCustom) {
        await tester.tap(find.widgetWithText(Tab, '标签'));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byIcon(Icons.add).hitTestable());
      await tester.pumpAndSettle();
      expect(
          find.text(type == Tag.typeCustom ? '添加标签' : '添加系列'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('tag-input')), '首次合成');
      await tester.tap(find.byKey(const ValueKey('tag-complete')));
      await tester.pumpAndSettle();
      expect(repository.added, ['$type:首次合成']);
      expect(find.text('首次合成').hitTestable(), findsOneWidget);
    });

    testWidgets('${type == Tag.typeCustom ? '标签' : '系列'}零匹配保留工具栏并清搜',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(760, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(_Settings()),
        allTagsProvider.overrideWith((ref) async => type == Tag.typeCustom
            ? [Tag(id: 1, name: '已有标签', type: type)]
            : <Tag>[]),
        allSeriesProvider.overrideWith((ref) async => type == Tag.typeSeries
            ? [Tag(id: 2, name: '已有系列', type: type)]
            : <Tag>[]),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: CategoriesPage()))));
      await tester.pumpAndSettle();
      if (type == Tag.typeCustom) {
        await tester.tap(find.widgetWithText(Tab, '标签'));
        await tester.pumpAndSettle();
      }
      final query = '没有匹配的很长关键词' * 6;
      final field = find.byKey(ValueKey('category-search-$type'));
      await tester.tap(field);
      await tester.enterText(field, query);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.add).hitTestable(), findsOneWidget);
      expect(find.text('清除搜索'), findsOneWidget);
      expect(
          find.byWidgetPredicate((widget) =>
              widget is Semantics &&
              widget.properties.liveRegion == true &&
              widget.properties.label?.contains('没有找到匹配') == true),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('清除搜索'));
      await tester.pumpAndSettle();
      expect(find.text(type == Tag.typeCustom ? '已有标签' : '已有系列').hitTestable(),
          findsOneWidget);
      final search = find.descendant(
          of: find.byKey(ValueKey('category-search-$type')),
          matching: find.byType(TextField));
      expect(tester.widget<TextField>(search).focusNode?.hasFocus, isTrue);
      await tester.enterText(search, '继续键入');
      await tester.pumpAndSettle();
      expect(find.text('清除搜索'), findsOneWidget);
    });
  }

  testWidgets('原始分类为空且保留搜索词时仍是真空，不冒充零匹配', (tester) async {
    await tester.pumpWidget(ProviderScope(overrides: [
      sharedPreferencesProvider.overrideWithValue(_Settings()),
      allTagsProvider.overrideWith((ref) async => <Tag>[]),
      allSeriesProvider.overrideWith((ref) async => <Tag>[]),
    ], child: const MaterialApp(home: Scaffold(body: CategoriesPage()))));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('category-search-${Tag.typeSeries}')),
        '残留搜索');
    await tester.pumpAndSettle();
    expect(find.text('暂无系列'), findsOneWidget);
    expect(find.text('清除搜索'), findsNothing);
    expect(find.text('没有找到匹配的分类'), findsNothing);
    expect(find.byIcon(Icons.add).hitTestable(), findsOneWidget);
  });
}
