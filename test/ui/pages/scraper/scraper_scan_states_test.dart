import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/scraper/scraper_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('未扫描与缺库配置显示不同下一步', (tester) async {
    final scanner = _ScanFake();
    await _pump(tester, scanner, _SettingsFake());
    expect(find.text('尚未扫描游戏库'), findsOneWidget);
    expect(scanner.calls, 0);
    await tester.tap(find.byKey(const ValueKey('scraper-scan-button')));
    await tester.pump();
    expect(find.text('尚未配置游戏库'), findsOneWidget);
    expect(scanner.calls, 0);
    expect(find.text('未发现可刮削的来源'), findsNothing);
  });

  testWidgets('成功空目录与全部已刮削跳过分别提示', (tester) async {
    final scanner = _ScanFake();
    await _pump(tester, scanner, _SettingsFake(library: true));
    await _scan(tester);
    expect(find.text('未发现可刮削的来源'), findsOneWidget);
    scanner.skipped = 2;
    await _scan(tester);
    expect(find.text('发现的游戏均已刮削'), findsOneWidget);
    expect(find.text('未发现可刮削的来源'), findsNothing);
    await tester.tap(find.text('包含已刮削的游戏'));
    await tester.pump();
    expect(find.text('发现的游戏均已刮削'), findsOneWidget);
    await tester
        .tap(find.byKey(const ValueKey('scraper-rescan-include-scraped')));
    await tester.pump();
    expect(scanner.includeSnapshots, [false, false, true]);
    expect(find.text('发现的游戏均已刮削'), findsNothing);
    expect(find.text('未发现可刮削的来源'), findsOneWidget);
  });

  testWidgets('有效清单更新统计并启用真实刮削按钮', (tester) async {
    final scanner = _ScanFake()..games = [Game(path: 'sample', title: '合成游戏')];
    await _pump(tester, scanner, _SettingsFake(library: true));
    await _scan(tester);
    expect(find.text('合成游戏'), findsOneWidget);
    expect(find.text('共 1 个'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('scraper-stat-scanned')),
            matching: find.text('1')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('scraper-stat-pending')),
            matching: find.text('1')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('scraper-task-sample')),
            matching: find.text('待处理')),
        findsOneWidget);
    final button = tester.widget<ElevatedButton>(find.descendant(
        of: find.byKey(const ValueKey('scraper-scrape-button')),
        matching:
            find.byWidgetPredicate((widget) => widget is ElevatedButton)));
    expect(button.onPressed, isNotNull);
    expect(scanner.calls, 1);
  });

  testWidgets('多库部分失败保留清单，重试成功后清除错误', (tester) async {
    final scanner = _ScanFake()
      ..results['good'] =
          ScraperLibraryScanResult(games: [Game(path: 'valid', title: '有效游戏')])
      ..results['bad'] = const ScraperLibraryScanResult(failed: true);
    await _pump(tester, scanner, _SettingsFake(libraries: ['good', 'bad']));
    await _scan(tester);
    expect(find.text('有效游戏'), findsOneWidget);
    expect(find.text('部分游戏库扫描失败，已保留可刮削清单'), findsOneWidget);
    expect(find.text('未发现可刮削的来源'), findsNothing);
    scanner.results['bad'] = const ScraperLibraryScanResult();
    await tester.tap(find.byKey(const ValueKey('scraper-partial-scan-retry')));
    await tester.pump();
    expect(scanner.roots, ['good', 'bad', 'good', 'bad']);
    expect(find.text('有效游戏'), findsOneWidget);
    expect(find.text('部分游戏库扫描失败，已保留可刮削清单'), findsNothing);
  });

  testWidgets('扫描失败可重试并恢复有效队列', (tester) async {
    final scanner = _ScanFake()..fail = true;
    await _pump(tester, scanner, _SettingsFake(library: true));
    await _scan(tester);
    expect(find.text('游戏库扫描失败'), findsOneWidget);
    expect(find.text('未发现可刮削的来源'), findsNothing);
    scanner.fail = false;
    scanner.games = [Game(path: 'retry', title: '重试后的游戏')];
    await tester.tap(find.byKey(const ValueKey('scraper-scan-retry')));
    await tester.pump();
    expect(scanner.calls, 2);
    expect(find.text('重试后的游戏'), findsOneWidget);
    expect(find.text('游戏库扫描失败'), findsNothing);
  });
}

Future<void> _pump(
    WidgetTester tester, _ScanFake scanner, AppSettings settings) async {
  tester.view.physicalSize = const Size(1400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(ProviderScope(
    overrides: [sharedPreferencesProvider.overrideWithValue(settings)],
    child: MaterialApp(
      theme: AppTheme.lightTheme(),
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Scaffold(body: ScraperPage(scanLibrary: scanner.scan)),
      ),
    ),
  ));
}

Future<void> _scan(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('scraper-scan-button')));
  await tester.pump();
}

class _ScanFake {
  int calls = 0;
  int skipped = 0;
  bool fail = false;
  List<Game> games = [];
  final includeSnapshots = <bool>[];
  final roots = <String>[];
  final results = <String, ScraperLibraryScanResult>{};

  Future<ScraperLibraryScanResult> scan(
      String root, List<String> ignored, bool includeScraped) async {
    calls++;
    roots.add(root);
    includeSnapshots.add(includeScraped);
    if (fail) throw StateError('合成扫描失败');
    if (results.containsKey(root)) return results[root]!;
    return ScraperLibraryScanResult(
        games: games, skippedScraped: includeScraped ? 0 : skipped);
  }
}

class _SettingsFake extends Fake implements AppSettings {
  final bool library;
  final List<String>? libraries;
  _SettingsFake({this.library = false, this.libraries});

  @override
  String? getString(String key) => key == 'library_path'
      ? libraries != null
          ? '["${libraries!.join('","')}"]'
          : library
              ? 'synthetic-library'
              : null
      : null;
}
