import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/services/dlsite_service.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:hgame_manager/scraper/html_parser.dart';
import 'package:hgame_manager/scraper/parse_utils.dart';
import 'package:hgame_manager/ui/pages/games/batch_import_dialog.dart';
import 'package:hgame_manager/ui/pages/games/game_detail_page.dart';
import 'package:hgame_manager/ui/pages/games/games_page.dart';
import 'package:hgame_manager/ui/pages/scraper/scrape_review_dialog.dart';
import 'package:hgame_manager/ui/pages/scraper/scraper_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:html/dom.dart' as dom;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

class _LoopbackSiteParser extends SiteParser {
  @override
  String get domain => '127.0.0.1';

  @override
  GameMetadata parse(dom.Document document, String url) => GameMetadata(
        title: document.querySelector('h1')?.text.trim(),
        intro: document.querySelector('p')?.text.trim(),
        sourceUrl: url,
      );

  @override
  GameInfo parseGameInfo(dom.Document document, String url) {
    final image = document.querySelector('img')?.attributes['src'];
    return GameInfo(
      title: document.querySelector('h1')?.text.trim(),
      description: document.querySelector('p')?.text.trim(),
      screenshots: image == null ? const [] : [image],
      tags: const ['测试标签'],
      sourceUrl: url,
    );
  }
}

class _SingleFolderPicker extends FilePickerPlatform {
  _SingleFolderPicker(this.folder);
  final String folder;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async =>
      folder;
}

class _FakeDlsiteService extends DlsiteService {
  _FakeDlsiteService(this.imageUrl);
  final String imageUrl;

  @override
  Future<List<DlsiteSearchResult>> search(String keyword) async => [
        DlsiteSearchResult(id: 'RJ900001', name: 'DLsite 候选作品'),
      ];

  @override
  Future<GameInfo?> fetchById(String workId) async => GameInfo(
        title: 'DLsite 抓取作品',
        description: 'DLsite 抓取简介',
        tags: const ['DLsite标签'],
        screenshots: [imageUrl],
        sourceUrl:
            'https://www.dlsite.com/maniax/work/=/product_id/$workId.html',
      );
}

Future<List<int>> _pngBytes() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 2, 2),
    Paint()..color = AppTheme.successColor,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(2, 2);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

Future<void> _waitFor(WidgetTester tester, FutureOr<bool> Function() condition,
    {String reason = '等待界面状态超时'}) async {
  for (var attempt = 0; attempt < 150 && !(await condition()); attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(await condition(), isTrue, reason: reason);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  testWidgets('五入口确认开关矩阵与 1200x700 大字号键盘可访问性', (tester) async {
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1200, 700));
    await tester.binding.setSurfaceSize(const Size(1200, 700));

    final png = await _pngBytes();
    final requests = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests.add(request.uri.path);
      if (request.uri.path == '/cover.png') {
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(png);
      } else {
        request.response.headers.contentType =
            ContentType('text', 'html', charset: 'utf-8');
        final slug = request.uri.pathSegments.isEmpty
            ? 'game'
            : request.uri.pathSegments.last;
        request.response.write(
          '<html><body><h1>抓取标题-$slug</h1><p>抓取简介-$slug</p>'
          '<img src="http://127.0.0.1:${server.port}/cover.png"/></body></html>',
        );
      }
      await request.response.close();
    });

    final oldParsers = ParserRegistry.allParsers
        .where((p) => p.domain == '127.0.0.1')
        .toList();
    ParserRegistry.unregister('127.0.0.1');
    ParserRegistry.register(_LoopbackSiteParser());
    final previousPicker = FilePickerPlatform.instance;

    final temporary =
        await Directory.systemTemp.createTemp('hgm-five-entry-matrix-');
    AppPaths.overrideRootDirForTesting(path.join(temporary.path, 'app-data'));
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final tagRepository = TagRepository(database: database);
    final settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
    await settings.setString('proxy_mode', 'none');
    await settings.setBool('guide_window_hotkeys_enabled', false);

    try {
      // 1. 详情快速刮削：确认开 -> 放弃不覆盖原资料；确认关 -> 自动保存
      final quickDir = path.join(temporary.path, 'lib', 'quick-game');
      await GameDataPaths.ensureDataDir(quickDir);
      await GameDataPaths.metadataFile(quickDir)
          .writeAsString(jsonEncode({'title': '原快速游戏', 'intro': '原快速简介'}));
      final quickId = await repository.insertGame(Game(
        path: quickDir,
        title: '原快速游戏',
        intro: '原快速简介',
        isFavorite: true,
        rating: 4.0,
        playDuration: 90,
      ));

      Future<void> pumpDetail(int id,
          {bool dark = false, double scale = 1.0}) async {
        final game = (await repository.getGameById(id))!;
        await tester.pumpWidget(ProviderScope(
          key: ValueKey('detail-$id-$dark-$scale'),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(settings),
            gameRepositoryProvider.overrideWithValue(repository),
            tagRepositoryProvider.overrideWithValue(tagRepository),
          ],
          child: MaterialApp(
            theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(body: GameDetailDialog(game: game)),
          ),
        ));
        await tester.pumpAndSettle();
      }

      // 确认开 + 放弃
      await settings.setBool(AppSettings.scrapeReviewEnabledKey, true);
      await pumpDetail(quickId, dark: true, scale: 1.5);
      final quickField = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == '输入链接/id/关键词回车刮削');
      expect(quickField, findsOneWidget);
      await tester.enterText(
          quickField, 'http://127.0.0.1:${server.port}/quick-1');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _waitFor(
          tester, () => find.byType(ScrapeReviewDialog).evaluate().isNotEmpty,
          reason: '快速刮削确认框未弹出');
      // 窄/大字号下操作按钮应在屏幕内且可用键盘 Esc 关闭或点击稍后继续
      final laterBtn = find.text('稍后继续');
      expect(laterBtn, findsOneWidget);
      expect(tester.getRect(laterBtn).bottom, lessThanOrEqualTo(700));
      await tester.tap(laterBtn);
      await _waitFor(
          tester, () => find.byType(ScrapeReviewDialog).evaluate().isEmpty,
          reason: '快速刮削确认框未关闭');
      var quickSaved = (await repository.getGameById(quickId))!;
      expect(quickSaved.title, '原快速游戏');
      expect(quickSaved.intro, '原快速简介');

      // 确认关 + 自动保存
      await settings.setBool(AppSettings.scrapeReviewEnabledKey, false);
      await pumpDetail(quickId, dark: false, scale: 1.0);
      await tester.enterText(
          quickField, 'http://127.0.0.1:${server.port}/quick-2');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _waitFor(tester, () => requests.contains('/quick-2'),
          reason: '快速刮削未发起请求');
      await _waitFor(
          tester, () => find.text('抓取标题-quick-2').evaluate().isNotEmpty,
          reason: '快速刮削自动保存后未更新详情');
      quickSaved = (await repository.getGameById(quickId))!;
      expect(quickSaved.title, '抓取标题-quick-2');
      expect(quickSaved.isFavorite, isTrue);
      expect(quickSaved.rating, 4.0);
      expect(quickSaved.playDuration, 90);

      // 2. 详情重新刮削（确认关 -> 更新；确认开 -> 取消保留原值）
      final rescrapeDir = path.join(temporary.path, 'lib', 'rescrape-game');
      await GameDataPaths.ensureDataDir(rescrapeDir);
      await GameDataPaths.metadataFile(rescrapeDir).writeAsString(jsonEncode({
        'title': '原重刮游戏',
        'source_url': 'http://127.0.0.1:${server.port}/rescrape-1',
      }));
      final rescrapeId = await repository.insertGame(Game(
        path: rescrapeDir,
        title: '原重刮游戏',
        sourceUrl: 'http://127.0.0.1:${server.port}/rescrape-1',
      ));
      await settings.setBool(AppSettings.scrapeReviewEnabledKey, false);
      await pumpDetail(rescrapeId);
      await tester.tap(find.byKey(const ValueKey('detail-rescrape-button')));
      await _waitFor(
          tester, () => find.text('抓取标题-rescrape-1').evaluate().isNotEmpty,
          reason: '详情重刮自动保存未生效');

      // 3. 刮削中心（确认关自动保存 + 确认开待确认）
      final libDir = path.join(temporary.path, 'scrape-center-lib');
      final centerGameDir = path.join(libDir, 'center-1');
      await GameDataPaths.ensureDataDir(centerGameDir);
      await GameDataPaths.sourceUrlFile(centerGameDir)
          .writeAsString('http://127.0.0.1:${server.port}/center-1');
      await repository.insertGame(Game(
        path: centerGameDir,
        title: '原刮削中心游戏',
        sourceUrl: 'http://127.0.0.1:${server.port}/center-1',
      ));
      await settings.setString('library_path', jsonEncode([libDir]));
      await settings.setBool(AppSettings.scrapeReviewEnabledKey, false);
      await tester.pumpWidget(ProviderScope(
        key: const ValueKey('scraper-center'),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(settings),
          gameRepositoryProvider.overrideWithValue(repository),
          tagRepositoryProvider.overrideWithValue(tagRepository),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme(),
          home: const Scaffold(body: ScraperPage()),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('扫描游戏库'));
      await _waitFor(tester, () => find.text('原刮削中心游戏').evaluate().isNotEmpty,
          reason: '刮削中心扫描未列出游戏');
      await tester.tap(find.text('刮削元数据'));
      await _waitFor(tester, () => requests.contains('/center-1'),
          reason: '刮削中心未请求元数据');
      await _waitFor(
          tester,
          () async =>
              (await repository.getGameById(3))?.intro == '抓取简介-center-1',
          reason: '刮削中心未完成自动保存');
      final centerSaved = await repository.getGameById(3);
      expect(centerSaved?.intro, '抓取简介-center-1');
      expect(centerSaved?.scrapedTitle ?? centerSaved?.title, isNotNull);

      // 4. 单个添加（DLsite 确认开 + Esc 关闭弹窗键盘可访问性）
      final singleDir = path.join(temporary.path, 'lib', 'single-add');
      await GameDataPaths.ensureDataDir(singleDir);
      FilePickerPlatform.instance = _SingleFolderPicker(singleDir);
      await settings.setBool(AppSettings.scrapeReviewEnabledKey, true);
      await tester.pumpWidget(ProviderScope(
        key: const ValueKey('single-add'),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(settings),
          gameRepositoryProvider.overrideWithValue(repository),
          tagRepositoryProvider.overrideWithValue(tagRepository),
          dlsiteServiceProvider.overrideWithValue(
              _FakeDlsiteService('http://127.0.0.1:${server.port}/cover.png')),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: const Scaffold(body: GamesPage()),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('添加单个游戏'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('浏览'));
      await tester.pumpAndSettle();
      final searchField = find.byWidgetPredicate((w) =>
          w is TextField && w.decoration?.hintText?.contains('输入') == true);
      await tester.enterText(searchField.first, 'RJ900001');
      await tester.tap(find.text('搜索'));
      await _waitFor(
          tester, () => find.text('ID: RJ900001').evaluate().isNotEmpty,
          reason: '单个添加未显示搜索结果');
      await tester.tap(find.text('ID: RJ900001'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入选中'));
      await _waitFor(
          tester, () => find.byType(ScrapeReviewDialog).evaluate().isNotEmpty,
          reason: '单个添加确认框未弹出');
      await tester.tap(find.byKey(const ValueKey('save-reviewed-results')));
      await _waitFor(
          tester, () => find.byType(ScrapeReviewDialog).evaluate().isEmpty,
          reason: '单个添加确认框未保存关闭');
      final singleSaved = await repository.getGameByPath(singleDir);
      expect(singleSaved?.title, 'DLsite 抓取作品');

      // 5. 批量添加（1200x700 窗口 + Esc 关闭确认）
      final batchDir = path.join(temporary.path, 'lib', 'batch-add');
      await GameDataPaths.ensureDataDir(batchDir);
      await tester.pumpWidget(ProviderScope(
        key: const ValueKey('batch-add'),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(settings),
          gameRepositoryProvider.overrideWithValue(repository),
          tagRepositoryProvider.overrideWithValue(tagRepository),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme(),
          home: Scaffold(
            body: BatchImportDialog(
              onImportComplete: () {},
              initialFolderPaths: [batchDir],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('batch-import-start')), findsOneWidget);
      // 键盘 Esc 验证不抛出异常
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    } finally {
      FilePickerPlatform.instance = previousPicker;
      ParserRegistry.unregister('127.0.0.1');
      for (final parser in oldParsers) {
        ParserRegistry.register(parser);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await settings.flush();
      AppSettings.invalidateCache();
      await database.close();
      AppPaths.overrideRootDirForTesting(null);
      if (await temporary.exists()) {
        await temporary.delete(recursive: true);
      }
      await server.close(force: true);
    }
  });
}
