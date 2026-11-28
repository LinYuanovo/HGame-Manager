import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/models/tool.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/ui/pages/categories/categories_page.dart';
import 'package:hgame_manager/ui/pages/favorites/favorites_page.dart';
import 'package:hgame_manager/ui/pages/games/games_page.dart';
import 'package:hgame_manager/ui/pages/played/cleared_page.dart';
import 'package:hgame_manager/ui/pages/played/played_page.dart';
import 'package:hgame_manager/ui/pages/tools/tools_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';

class _Preferences extends Fake implements AppSettings {
  @override
  String? getString(String key) => null;
  @override
  bool? getBool(String key) => null;
  @override
  double? getDouble(String key) => null;
  @override
  int? getInt(String key) => null;
  @override
  Object? get(String key) => null;
}

void main() {
  testWidgets('工具加载失败不展示异常，重试后保留原列表', (tester) async {
    var calls = 0;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        allToolsProvider.overrideWith((ref) async {
          calls++;
          if (calls == 1) throw StateError('内部路径与地址');
          return const [
            Tool(id: 1, name: '合成工具', path: 'C:\\fixture\\tool.exe')
          ];
        })
      ],
      child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: const Scaffold(body: ToolsPage())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('工具列表加载失败，请重试。'), findsOneWidget);
    expect(find.textContaining('内部路径与地址'), findsNothing);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('合成工具'), findsOneWidget);
  });

  testWidgets('游戏、已玩、通关、收藏与分类的错误都有对应上下文和原重试', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Future<void> check(Widget page, String message) async {
      await tester.pumpWidget(ProviderScope(
        key: ValueKey(message),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(_Preferences()),
          allGamesProvider.overrideWith((ref) async => throw StateError('x')),
          playedGamesProvider
              .overrideWith((ref) async => throw StateError('x')),
          clearedGamesProvider
              .overrideWith((ref) async => throw StateError('x')),
          favoriteGamesProvider
              .overrideWith((ref) async => throw StateError('x')),
          favoriteTagsProvider
              .overrideWith((ref) async => throw StateError('x')),
          allTagsProvider.overrideWith((ref) async => throw StateError('x')),
          allSeriesProvider.overrideWith((ref) async => throw StateError('x')),
        ],
        child: MaterialApp(home: Scaffold(body: page)),
      ));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      expect(find.byType(AppLoadError), findsOneWidget);
      expect(find.textContaining('StateError'), findsNothing);
    }

    await check(const GamesPage(), '游戏库加载失败，请重试。');
    await check(const PlayedPage(), '已玩游戏加载失败，请重试。');
    await check(const ClearedPage(), '通关游戏加载失败，请重试。');
    await check(const FavoritesPage(), '收藏游戏加载失败，请重试。');
    await check(const CategoriesPage(), '分类列表加载失败，请重试。');
  });
}
