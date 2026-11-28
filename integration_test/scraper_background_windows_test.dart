import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/providers/scrape_review_provider.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:hgame_manager/scraper/html_parser.dart';
import 'package:hgame_manager/scraper/parse_utils.dart';
import 'package:hgame_manager/ui/pages/app_router.dart';
import 'package:hgame_manager/ui/pages/scraper/scraper_page.dart';
import 'package:hgame_manager/ui/pages/scraper/scrape_review_dialog.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:html/dom.dart' as dom;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _LoopbackParser extends SiteParser {
  @override
  String get domain => '127.0.0.1';

  @override
  GameMetadata parse(dom.Document document, String url) => GameMetadata(
        title: document.querySelector('h1')?.text.trim(),
        intro: document.querySelector('p')?.text.trim(),
        sourceUrl: url,
      );

  @override
  GameInfo parseGameInfo(dom.Document document, String url) => GameInfo(
        title: document.querySelector('h1')?.text.trim(),
        description: document.querySelector('p')?.text.trim(),
        sourceUrl: url,
      );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  for (final reviewEnabled in [true, false]) {
    testWidgets(
        reviewEnabled
            ? '切页后继续领取队列，查看结果返回并保留日志及待确认候选'
            : '切页后继续领取队列，后台自动保存到 SQLite 和元数据',
        (tester) => _runBackgroundScrape(tester, reviewEnabled: reviewEnabled));
  }
  testWidgets(
      '切走前停止刮削，不领取第四项且不自动保存',
      (tester) => _runBackgroundScrape(tester,
          reviewEnabled: false, stopBeforeRelease: true));
}

Future<void> _runBackgroundScrape(
  WidgetTester tester, {
  required bool reviewEnabled,
  bool stopBeforeRelease = false,
}) async {
  final temporary =
      await Directory.systemTemp.createTemp('hgm-scraper-background-');
  AppPaths.overrideRootDirForTesting(path.join(temporary.path, 'app-data'));
  final database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
  await database.execute('PRAGMA foreign_keys = ON');
  await DatabaseHelper.createForTesting(database);
  final repository = GameRepository(database: database);
  final tags = TagRepository(database: database);
  final settings = await AppSettings.loadFromFileForTest(
      path.join(temporary.path, 'settings.json'));
  await settings.setString('proxy_mode', 'none');
  await settings.setBool(AppSettings.scrapeReviewEnabledKey, reviewEnabled);

  final gate = Completer<void>();
  final requests = <String>[];
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var closing = false;
  server.listen((request) async {
    requests.add(request.uri.path);
    await gate.future;
    if (closing) return;
    request.response.headers.contentType =
        ContentType('text', 'html', charset: 'utf-8');
    request.response.write(
        '<html><body><h1>候选 ${request.uri.pathSegments.last}</h1><p>隔离简介</p></body></html>');
    await request.response.close();
  });

  final oldParsers = ParserRegistry.allParsers
      .where((parser) => parser.domain == '127.0.0.1')
      .toList();
  ParserRegistry.unregister('127.0.0.1');
  ParserRegistry.register(_LoopbackParser());
  final container = ProviderContainer(overrides: [
    sharedPreferencesProvider.overrideWithValue(settings),
    gameRepositoryProvider.overrideWithValue(repository),
    tagRepositoryProvider.overrideWithValue(tags),
  ]);
  final captureKey = GlobalKey();
  try {
    final library =
        await Directory(path.join(temporary.path, 'library')).create();
    final folders = <String>[];
    for (var index = 0; index < 4; index++) {
      final folder = path.join(library.path, 'game-$index');
      final url = 'http://127.0.0.1:${server.port}/game-$index';
      await GameDataPaths.ensureDataDir(folder);
      await GameDataPaths.sourceUrlFile(folder).writeAsString(url);
      await repository
          .insertGame(Game(path: folder, title: '原始游戏 $index', sourceUrl: url));
      folders.add(folder);
    }
    await settings.setString('library_path', library.path);
    final selectedNav = container.read(selectedNavIndexProvider.notifier);
    selectedNav.state = NavRoute.scraper.navIndex;
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => AppRouter(
                selectedIndex: ref.watch(selectedNavIndexProvider),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('scraper-scan-button')));
    final scrapeButton = find.descendant(
      of: find.byKey(const ValueKey('scraper-scrape-button')),
      matching: find.byWidgetPredicate((widget) => widget is ElevatedButton),
    );
    await _waitFor(
      tester,
      () => tester.widget<ElevatedButton>(scrapeButton).onPressed != null,
      '扫描完成，允许刮削',
    );
    await tester.tap(scrapeButton);
    await _waitFor(tester, () => requests.length == 3, '首批三项请求');
    if (stopBeforeRelease) {
      await tester.tap(find.text('取消'));
      await _waitFor(
          tester, () => find.text('正在停止').evaluate().isNotEmpty, '刮削停止状态');
    }
    selectedNav.state = NavRoute.games.navIndex;
    await _waitFor(
      tester,
      () => find.text('游戏库').hitTestable().evaluate().isNotEmpty,
      '游戏库可见',
    );
    expect(find.byType(ScraperPage), findsNothing);
    final initialRequests = List.of(requests);
    gate.complete();
    if (!stopBeforeRelease) {
      await _waitFor(tester, () => requests.length == 4, '后台领取第四项');
      expect(initialRequests, isNot(contains(requests.last)));
    }
    final notice = find.text(stopBeforeRelease
        ? '刮削已停止，3 项待确认'
        : reviewEnabled
            ? '刮削完成，4 项待确认'
            : '刮削完成，已保存 4 项');
    final viewResults = find.text('查看结果').hitTestable();
    await _waitFor(
        tester,
        () => viewResults.evaluate().isNotEmpty && notice.evaluate().isNotEmpty,
        '完成通知及查看结果动作出现');
    if (stopBeforeRelease) {
      expect(requests.toSet(), hasLength(3));
      expect(requests, unorderedEquals(initialRequests));
    } else {
      expect(requests,
          unorderedEquals(List.generate(4, (index) => '/game-$index')));
    }
    expect(selectedNav.state, NavRoute.games.navIndex);
    expect(find.byType(ScrapeReviewDialog, skipOffstage: false), findsNothing);
    final items = container.read(scrapeReviewItemsProvider);
    final expectedCount = stopBeforeRelease ? 3 : 4;
    expect(items, hasLength(expectedCount));
    expect(
        items.map((item) => item.candidate?.title),
        unorderedEquals(
            requests.map((request) => '候选 ${request.substring(1)}')));
    final autoSaved = !reviewEnabled && !stopBeforeRelease;
    expect(items.every((item) => item.applied == autoSaved), isTrue);
    if (reviewEnabled && !stopBeforeRelease) {
      expect(items.every((item) => item.wasPresented), isTrue);
      await _capture(tester, captureKey, '01-library-notice');
    }

    await tester.tap(viewResults);
    await _waitFor(tester, () => find.byType(ScraperPage).evaluate().isNotEmpty,
        '通知返回刮削中心');
    expect(selectedNav.state, NavRoute.scraper.navIndex);
    expect(find.byType(ScrapeReviewDialog, skipOffstage: false), findsNothing);
    for (final (index, folder) in folders.indexed) {
      final task = find.byKey(ValueKey('scraper-task-$folder'));
      expect(task, findsOneWidget);
      final expectedStatus = !requests.contains('/game-$index')
          ? '待处理'
          : (autoSaved ? '已保存' : '待确认');
      expect(find.descendant(of: task, matching: find.text(expectedStatus)),
          findsOneWidget);
    }
    final summary = find.textContaining('总计: 4, 已获取: $expectedCount, 失败: 0',
        findRichText: true);
    await _waitFor(tester, () => summary.evaluate().isNotEmpty, '切回后保留刮削日志');
    if (reviewEnabled) await _capture(tester, captureKey, '02-scraper-queue');

    for (final (index, folder) in folders.indexed) {
      final stored = await repository.getStoredGameByPath(folder);
      expect(stored?.title, autoSaved ? '候选 game-$index' : '原始游戏 $index');
      expect(await GameDataPaths.metadataFile(folder).exists(), autoSaved);
    }
    if (reviewEnabled) {
      await tester.tap(find.text('确认刮削结果（4）'));
      await _waitFor(
          tester,
          () => find.byType(ScrapeReviewDialog).evaluate().isNotEmpty,
          '主动打开待确认结果');
      await tester.tap(find.text('稍后继续'));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.binding.setSurfaceSize(null);
    closing = true;
    if (!gate.isCompleted) gate.complete();
    await server.close(force: true);
    await settings.flush();
    AppSettings.invalidateCache();
    AppPaths.overrideRootDirForTesting(null);
    ParserRegistry.unregister('127.0.0.1');
    for (final parser in oldParsers) {
      ParserRegistry.register(parser);
    }
    await database.close();
    if (await temporary.exists()) await temporary.delete(recursive: true);
  }
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  const evidence = String.fromEnvironment('SCRAPER_BACKGROUND_EVIDENCE');
  if (evidence.isEmpty) return;
  await tester.pump(const Duration(milliseconds: 300));
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await boundary.toImage();
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(path.join(evidence, '$name.png'))
        .writeAsBytes(bytes!.buffer.asUint8List());
  } finally {
    image.dispose();
  }
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition,
  String reason,
) async {
  for (var attempt = 0; attempt < 160 && !condition(); attempt++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
  expect(condition(), isTrue, reason: '等待原生界面状态超时：$reason');
}
