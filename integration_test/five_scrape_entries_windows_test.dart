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
import 'package:hgame_manager/core/services/steam_service.dart';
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

class _FakeSteamService extends SteamService {
  @override
  Future<SteamGameInfo?> fetchById(String id) async => SteamGameInfo(
      title: 'Steam 抓取作品',
      sourceUrl: 'https://store.steampowered.com/app/$id/');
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

      await settings.setBool(AppSettings.scrapeReviewEnabledKey, true);
      final originalMetadata =
          await GameDataPaths.metadataFile(quickDir).readAsBytes();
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
      final laterBtn = find.text('稍后继续');
      expect(laterBtn, findsOneWidget);
      expect(tester.getRect(laterBtn).bottom, lessThanOrEqualTo(700));
      await tester.tap(laterBtn);
      await _waitFor(
          tester, () => find.byType(ScrapeReviewDialog).evaluate().isEmpty,
          reason: '快速刮削确认框未关闭');
      unawaited(tester.state<NavigatorState>(find.byType(Navigator)).push<void>(
          MaterialPageRoute(
              builder: (_) => const Scaffold(body: ScraperPage()))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('scraper-review-entry')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-review-item')));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<ElevatedButton>(
                  find.byKey(const ValueKey('save-reviewed-results')))
              .onPressed,
          isNull);
      expect(find.textContaining('已放弃'), findsWidgets);
      await tester.tap(find.text('稍后继续'));
      await tester.pumpAndSettle();
      expect(await GameDataPaths.metadataFile(quickDir).readAsBytes(),
          originalMetadata);
      expect(await GameDataPaths.sourceUrlFile(quickDir).exists(), isFalse);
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

      final libDir = path.join(temporary.path, 'scrape-center-lib');
      final centerGameDir = path.join(libDir, 'center-1');
      await GameDataPaths.ensureDataDir(centerGameDir);
      await GameDataPaths.sourceUrlFile(centerGameDir)
          .writeAsString('http://127.0.0.1:${server.port}/center-1');
      final centerId = await repository.insertGame(Game(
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
              (await repository.getGameById(centerId))?.intro ==
              '抓取简介-center-1',
          reason: '刮削中心未完成自动保存');
      final centerSaved = await repository.getGameById(centerId);
      expect(centerSaved?.intro, '抓取简介-center-1');
      expect(centerSaved?.scrapedTitle ?? centerSaved?.title, isNotNull);

      final dlsite =
          _FakeDlsiteService('http://127.0.0.1:${server.port}/cover.png');
      final steam = _FakeSteamService();
      Future<void> verifySaved(String folder, String source, String id) async {
        final url = source == 'Steam'
            ? 'https://store.steampowered.com/app/$id/'
            : 'https://www.dlsite.com/maniax/work/=/product_id/$id.html';
        final saved = (await repository.getGameByPath(folder))!;
        expect(saved.title, '$source 抓取作品');
        expect(saved.sourceUrl, url);
        final metadata =
            jsonDecode(await GameDataPaths.metadataFile(folder).readAsString());
        expect(metadata['scraped_at'], isNotEmpty);
        expect(metadata['source_url'], url);
        expect(
            (await GameDataPaths.sourceUrlFile(folder).readAsString()).trim(),
            url);
      }

      for (final source in ['DLsite', 'Steam']) {
        for (final review in [true, false]) {
          final id = source == 'Steam' ? '900001' : 'RJ900001';
          final singleDir =
              path.join(temporary.path, 'lib', 'single-$source-$review');
          await GameDataPaths.ensureDataDir(singleDir);
          FilePickerPlatform.instance = _SingleFolderPicker(singleDir);
          await settings.setBool(AppSettings.scrapeReviewEnabledKey, review);
          await tester.pumpWidget(ProviderScope(
            key: ValueKey(singleDir),
            overrides: [
              sharedPreferencesProvider.overrideWithValue(settings),
              gameRepositoryProvider.overrideWithValue(repository),
              tagRepositoryProvider.overrideWithValue(tagRepository),
              dlsiteServiceProvider.overrideWithValue(dlsite),
              steamServiceProvider.overrideWithValue(steam),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const Scaffold(body: GamesPage()),
            ),
          ));
          await tester.pumpAndSettle();
          if (source == 'DLsite' && review) {
            await tester.tap(find.byTooltip('批量添加游戏'));
            await tester.pumpAndSettle();
            expect(find.byType(BatchImportDialog), findsOneWidget);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
            expect(find.byType(BatchImportDialog), findsNothing);
          }
          await tester.tap(find.byTooltip('添加单个游戏'));
          await tester.pumpAndSettle();
          await tester.tap(find.text(source));
          await tester.pumpAndSettle();
          await tester.tap(find.text('浏览'));
          await tester.pumpAndSettle();
          final searchField = find.byWidgetPredicate((w) =>
              w is TextField && w.decoration?.hintText?.contains('输入') == true);
          await tester.enterText(searchField.first, id);
          await tester.tap(find.text('搜索'));
          await _waitFor(
              tester, () => find.text('ID: $id').evaluate().isNotEmpty,
              reason: '单个添加未显示搜索结果');
          await tester.tap(find.text('ID: $id'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('导入选中'));
          if (review) {
            await _waitFor(tester,
                () => find.byType(ScrapeReviewDialog).evaluate().isNotEmpty,
                reason: '单个添加确认框未弹出');
            expect(await repository.getGameByPath(singleDir), isNull);
            expect(
                await GameDataPaths.metadataFile(singleDir).exists(), isFalse);
            await tester
                .tap(find.byKey(const ValueKey('save-reviewed-results')));
          }
          await _waitFor(
              tester,
              () =>
                  find.text('导入选中').evaluate().isEmpty &&
                  find.byType(ScrapeReviewDialog).evaluate().isEmpty,
              reason: '$source 单个添加未完成（确认：$review）');
          await verifySaved(singleDir, source, id);
        }
      }

      for (final review in [true, false]) {
        await settings.setBool(AppSettings.scrapeReviewEnabledKey, review);
        final steamDir = path.join(temporary.path, 'lib', 'A-steam-$review');
        final dlsiteDir = path.join(temporary.path, 'lib', 'B-dlsite-$review');
        final existingDir =
            path.join(temporary.path, 'lib', 'single-Steam-true');
        final rejectedDir = path.join(temporary.path, 'lib', 'C-write-failure');
        if (!review) {
          await GameDataPaths.ensureDataDir(rejectedDir);
          await database.execute(
              "CREATE TRIGGER reject_batch BEFORE INSERT ON games WHEN NEW.source_url = 'https://store.steampowered.com/app/900003/' BEGIN SELECT RAISE(ABORT, '模拟批量保存失败'); END");
        }
        final existingData =
            await GameDataPaths.metadataFile(existingDir).readAsBytes();
        await GameDataPaths.ensureDataDir(steamDir);
        await GameDataPaths.ensureDataDir(dlsiteDir);
        await tester.pumpWidget(ProviderScope(
          key: ValueKey('batch-$review'),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(settings),
            gameRepositoryProvider.overrideWithValue(repository),
            tagRepositoryProvider.overrideWithValue(tagRepository),
            steamServiceProvider.overrideWithValue(steam),
            dlsiteServiceProvider.overrideWithValue(dlsite),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme(),
            home: Scaffold(
              body: BatchImportDialog(
                onImportComplete: () {},
                initialFolderPaths: [
                  steamDir,
                  dlsiteDir,
                  existingDir,
                  if (!review) rejectedDir
                ],
                presetKeywords: {
                  steamDir: '900002',
                  dlsiteDir: 'RJ900002',
                  existingDir: '900001',
                  rejectedDir: '900003'
                },
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('batch-source-$dlsiteDir')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('DLsite').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('batch-import-start')));
        if (review) {
          await _waitFor(tester,
              () => find.byType(ScrapeReviewDialog).evaluate().isNotEmpty);
          for (final folder in [steamDir, dlsiteDir]) {
            expect(await repository.getGameByPath(folder), isNull);
            expect(await GameDataPaths.metadataFile(folder).exists(), isFalse);
          }
          await tester.tap(find.byKey(const ValueKey('keep-review-item')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('discard-review-item')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('save-reviewed-results')));
          await _waitFor(tester,
              () => find.textContaining('已保存 1 项').evaluate().isNotEmpty);
          await tester.tap(find.text('稍后继续'));
        }
        await _waitFor(
            tester,
            () => find
                .textContaining(
                    '跳过 1 个，刮削已保存 ${review ? 1 : 2} 个，待确认 0 个，失败 ${review ? 0 : 1} 个${review ? '' : '（其中保存失败 1 个）'}')
                .evaluate()
                .isNotEmpty);
        await tester.pumpAndSettle();
        await verifySaved(steamDir, 'Steam', '900002');
        if (review) {
          expect(await repository.getGameByPath(dlsiteDir), isNull);
          expect(await GameDataPaths.metadataFile(dlsiteDir).exists(), isFalse);
          expect(
              await GameDataPaths.sourceUrlFile(dlsiteDir).exists(), isFalse);
        } else {
          await verifySaved(dlsiteDir, 'DLsite', 'RJ900002');
          expect(await repository.getGameByPath(rejectedDir), isNull);
          expect(
              await GameDataPaths.metadataFile(rejectedDir).exists(), isFalse);
          expect(
              await GameDataPaths.sourceUrlFile(rejectedDir).exists(), isFalse);
          expect(find.byKey(const ValueKey('retry-failed-batch-scrapes')),
              findsNothing);
        }
        expect(await GameDataPaths.metadataFile(existingDir).readAsBytes(),
            existingData);
        expect(tester.takeException(), isNull);
      }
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
