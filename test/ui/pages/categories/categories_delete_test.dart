import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/categories/categories_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';

class _FakeTags extends Fake implements TagRepository {
  final tags = <int, Tag>{
    1: Tag(id: 1, name: '标签甲', type: Tag.typeCustom),
    2: Tag(id: 2, name: '标签乙', type: Tag.typeCustom),
    3: Tag(id: 3, name: '自定义系列', type: Tag.typeSeries),
    4: Tag(id: 4, name: 'RPG', type: Tag.typeSeries),
    5: Tag(id: 5, name: 'RPG', type: Tag.typeCustom),
  };
  final deletedIds = <int>[];
  final failedIds = <int>{};
  Completer<void>? pending;

  @override
  Future<List<Tag>> getCustomTags() async =>
      tags.values.where((tag) => tag.type == Tag.typeCustom).toList();

  @override
  Future<List<Tag>> getSeriesTags() async =>
      tags.values.where((tag) => tag.type == Tag.typeSeries).toList();

  @override
  Future<List<Tag>> getFavoriteTags() async => [];

  @override
  Future<Tag?> getTagById(int id) async => tags[id];

  @override
  Future<int> deleteTag(int id) async {
    deletedIds.add(id);
    if (pending != null) {
      await pending!.future;
      return tags.remove(id) == null ? 0 : 1;
    }
    if (failedIds.contains(id)) throw StateError('虚构删除异常');
    return tags.remove(id) == null ? 0 : 1;
  }
}

class _MemorySettings extends Fake implements AppSettings {
  @override
  String? getString(String key) => null;

  @override
  Future<bool> setString(String key, String value) async => true;
}

Future<void> _pumpPage(WidgetTester tester, _FakeTags repository) async {
  await tester.binding.setSurfaceSize(const Size(1400, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(_MemorySettings()),
      tagRepositoryProvider.overrideWithValue(repository),
    ],
    child: MaterialApp(
      theme: AppTheme.lightTheme(),
      themeAnimationDuration: Duration.zero,
      home: const Scaffold(body: CategoriesPage()),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _confirmDelete(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(ElevatedButton, '删除'));
  await tester.pumpAndSettle();
}

Future<void> _startSingleDelete(WidgetTester tester, String name) async {
  await tester.tap(find.text(name).hitTestable(),
      buttons: kSecondaryMouseButton);
  await tester.pumpAndSettle();
  await tester.tap(find.text('删除'));
  await tester.pumpAndSettle();
}

Future<void> _selectTab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(
    of: find.byType(TabBar),
    matching: find.text(label),
  ));
  await tester.pumpAndSettle();
}

Future<void> _toggleMultiSelect(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.checklist).hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _selectTag(WidgetTester tester, String name) async {
  await tester.tap(find.text(name).hitTestable());
  await tester.pumpAndSettle();
}

Future<void> _drainToasts(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('分类单删取消零调用，异常保留条目，不存在不冒报成功', (tester) async {
    final repository = _FakeTags()..failedIds.add(3);
    await _pumpPage(tester, repository);
    await _startSingleDelete(tester, '自定义系列');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(repository.deletedIds, isEmpty);

    await _startSingleDelete(tester, '自定义系列');
    await _confirmDelete(tester);
    expect(repository.deletedIds, [3]);
    expect(find.text('自定义系列'), findsOneWidget);
    expect(
        tester
            .widget<Tooltip>(find.byKey(const ValueKey('tag-delete-error-3')))
            .message,
        '删除失败，请重试。');
    expect(find.textContaining('虚构删除异常'), findsNothing);
    expect(find.text('已删除 1 项'), findsNothing);

    repository.failedIds.clear();
    repository.tags.remove(3);
    await _startSingleDelete(tester, '自定义系列');
    await _confirmDelete(tester);
    expect(repository.deletedIds, [3, 3]);
    expect(find.textContaining('记录已不存在'), findsOneWidget);
    expect(find.byKey(const ValueKey('tag-delete-error-3')), findsOneWidget);
    expect(
        tester
            .widget<Tooltip>(find.byKey(const ValueKey('tag-delete-error-3')))
            .message,
        contains('记录已不存在'));
    await _startSingleDelete(tester, '自定义系列');
    expect(find.textContaining('本次不再提交删除'), findsOneWidget);
    expect(
        tester
            .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, '删除'))
            .onPressed,
        isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await _drainToasts(tester);
  });

  testWidgets('批量只删除确认快照，预设跳过，失败项留选且可单独重试', (tester) async {
    final repository = _FakeTags()..failedIds.add(2);
    await _pumpPage(tester, repository);
    await _selectTab(tester, '标签');
    await _toggleMultiSelect(tester);
    await _selectTag(tester, '标签甲');
    await _selectTag(tester, '标签乙');
    await tester.tap(find.text('删除选中'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(repository.deletedIds, isEmpty);

    await tester.tap(find.text('删除选中'));
    await tester.pumpAndSettle();
    expect(find.text('标签甲'), findsWidgets);
    expect(find.text('标签乙'), findsWidgets);
    expect(find.textContaining('不可撤销'), findsOneWidget);
    await _confirmDelete(tester);
    expect(repository.deletedIds, [1, 2]);
    expect(find.text('标签甲'), findsNothing);
    expect(find.text('标签乙'), findsOneWidget);
    expect(find.byKey(const ValueKey('tag-delete-error-2')), findsOneWidget);
    expect(find.textContaining('已选择 1 项'), findsOneWidget);

    repository.failedIds.clear();
    await tester.tap(find.text('删除选中'));
    await tester.pumpAndSettle();
    await _confirmDelete(tester);
    expect(repository.deletedIds, [1, 2, 2]);
    expect(find.text('标签乙'), findsNothing);
    await _drainToasts(tester);
  });

  testWidgets('批量预设系列明确跳过，单项仍不开放删除', (tester) async {
    final repository = _FakeTags();
    await _pumpPage(tester, repository);
    await _toggleMultiSelect(tester);
    await _selectTag(tester, 'RPG');
    await _selectTag(tester, '自定义系列');
    await tester.tap(find.text('删除选中'));
    await tester.pumpAndSettle();
    expect(find.textContaining('RPG'), findsWidgets);
    expect(find.textContaining('预设系列将跳过'), findsOneWidget);
    await _confirmDelete(tester);
    expect(repository.deletedIds, [3]);
    expect(repository.tags.containsKey(4), isTrue);
    expect(find.text('RPG'), findsOneWidget);

    await tester.tap(find.text('RPG').hitTestable(),
        buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('默认系列（不可修改）'), findsOneWidget);
    expect(find.text('删除'), findsNothing);
    await _drainToasts(tester);
  });

  testWidgets('两个分类均删除成功时结果准确显示两项', (tester) async {
    final repository = _FakeTags();
    await _pumpPage(tester, repository);
    await _selectTab(tester, '标签');
    await _toggleMultiSelect(tester);
    await _selectTag(tester, '标签甲');
    await _selectTag(tester, '标签乙');
    await tester.tap(find.text('删除选中'));
    await tester.pumpAndSettle();
    await _confirmDelete(tester);
    expect(repository.deletedIds, [1, 2]);
    expect(repository.tags.containsKey(1), isFalse);
    expect(repository.tags.containsKey(2), isFalse);
    expect(find.textContaining('失败'), findsNothing);
    await _drainToasts(tester);
  });

  testWidgets('普通标签即使与预设系列同名也按普通记录删除', (tester) async {
    final repository = _FakeTags();
    await _pumpPage(tester, repository);
    await _selectTab(tester, '标签');
    await _toggleMultiSelect(tester);
    await _selectTag(tester, 'RPG');
    await tester.tap(find.text('删除选中'));
    await tester.pumpAndSettle();
    expect(find.textContaining('预设系列将跳过'), findsNothing);
    await _confirmDelete(tester);
    expect(repository.deletedIds, [5]);
    expect(repository.tags.containsKey(4), isTrue);
    expect(repository.tags.containsKey(5), isFalse);
    await _drainToasts(tester);
  });

  testWidgets('分类批删同一入口挂起时双提交仅调用一次', (tester) async {
    final repository = _FakeTags()..pending = Completer<void>();
    await _pumpPage(tester, repository);
    await _selectTab(tester, '标签');
    await _toggleMultiSelect(tester);
    await _selectTag(tester, '标签甲');
    await tester.tap(find.text('删除选中'));
    await tester.pumpAndSettle();
    await _confirmDelete(tester);
    final button = tester.widget<GestureDetector>(find.ancestor(
      of: find.text('正在删除').hitTestable(),
      matching: find.byWidgetPredicate((widget) =>
          widget is GestureDetector &&
          widget.child is Text &&
          (widget.child! as Text).data == '正在删除'),
    ));
    expect(button.onTap, isNull);
    await tester.tap(find.text('正在删除').hitTestable());
    expect(repository.deletedIds, [1]);
    repository.pending!.complete();
    await tester.pumpAndSettle();
    await _drainToasts(tester);
  });

  testWidgets('分类单删挂起时同一条目不可再次确认提交', (tester) async {
    final repository = _FakeTags()..pending = Completer<void>();
    await _pumpPage(tester, repository);
    await _startSingleDelete(tester, '自定义系列');
    await tester.tap(find.widgetWithText(ElevatedButton, '删除'));
    await tester.pump();
    await tester.tap(find.text('自定义系列').hitTestable(),
        buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(repository.deletedIds, [3]);
    repository.pending!.complete();
    await tester.pumpAndSettle();
    await _drainToasts(tester);
  });
}
