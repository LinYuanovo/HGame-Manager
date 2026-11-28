import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';

class _Settings extends Fake implements AppSettings {
  final values = <String, Object>{
    'game_list_view_mode': 'list',
    'game_list_pagination_mode': 'paginated',
  };
  @override
  Object? get(String key) => values[key];
  @override
  String? getString(String key) => values[key] as String?;
  @override
  bool? getBool(String key) => values[key] as bool?;
  @override
  int? getInt(String key) => values[key] as int?;
  @override
  double? getDouble(String key) => values[key] as double?;
  @override
  Future<bool> setString(String key, String value) async {
    values[key] = value;
    return true;
  }
}

void main() {
  for (final route in [1, 3, 4, 5]) {
    testWidgets('路由 $route 有数据零匹配时可读、可聚焦并清除搜索', (tester) async {
      await tester.binding.setSurfaceSize(const Size(760, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final query = '不存在的超长关键词' * 10;
      await tester.pumpWidget(ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(_Settings()),
          ],
          child: MaterialApp(
              home: Scaffold(
                  body: GameListWidget(
            games: [Game(id: 1, path: 'sample', title: '示例游戏')],
            routeIndex: route,
            isClearedPage: route == 5,
          )))));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField).first);
      await tester.enterText(find.byType(TextField).first, query);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('示例游戏'), findsNothing);
      expect(find.text('打开游戏库设置'), findsNothing);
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
      expect(find.text('示例游戏'), findsOneWidget);
      expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .focusNode
              ?.hasFocus,
          isTrue);
      await tester.enterText(find.byType(TextField).first, '再次过滤');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('示例游戏'), findsNothing);
      expect(find.text('清除搜索'), findsOneWidget);
    });
  }

  testWidgets('清除零匹配搜索恢复搜索前页码，真空库仅显示游戏库设置', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(_Settings()),
        ],
        child: MaterialApp(
            home: Scaffold(
                body: GameListWidget(
          games: List.generate(7,
              (index) => Game(id: index, path: '$index', title: '游戏 $index')),
          routeIndex: 1,
        )))));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '没有匹配');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    expect(
        tester
            .widget<TextField>(find.byType(TextField).first)
            .focusNode
            ?.hasFocus,
        isTrue);
  });

  testWidgets('标签子页零匹配不冒充游戏库为空', (tester) async {
    await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(_Settings()),
        ],
        child: MaterialApp(
            home: Scaffold(
                body: GameListWidget(
          games: [Game(id: 1, path: 'sample', title: '标签内游戏')],
        )))));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '无匹配');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('打开游戏库设置'), findsNothing);
    expect(find.text('清除搜索'), findsOneWidget);
  });
}
