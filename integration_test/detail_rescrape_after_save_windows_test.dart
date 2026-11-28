import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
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
import 'package:hgame_manager/ui/pages/games/game_detail_page.dart';
import 'package:hgame_manager/ui/pages/games/detail_review_dialog.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/scraper/html_parser.dart';
import 'package:hgame_manager/scraper/parse_utils.dart';
import 'package:html/dom.dart' as dom;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 100 && !condition(); attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (!condition()) throw StateError('等待原生界面状态超时');
}

Finder _editButton() => find.byWidgetPredicate(
    (widget) => widget is IconButton && widget.tooltip == '编辑');

Finder _rescrapeButton() =>
    find.byKey(const ValueKey('detail-rescrape-button'));

bool _editEnabled(WidgetTester tester) {
  final finder = _editButton();
  return finder.evaluate().isNotEmpty &&
      tester.widget<IconButton>(finder).onPressed != null;
}

class _LoopbackParser extends SiteParser {
  @override
  String get domain => '127.0.0.1';

  @override
  GameMetadata parse(dom.Document document, String url) => GameMetadata(
      title: document.querySelector('h1')?.text.trim(),
      intro: document.querySelector('p')?.text.trim(),
      sourceUrl: url);

  @override
  GameInfo parseGameInfo(dom.Document document, String url) => GameInfo(
      title: document.querySelector('h1')?.text.trim(),
      description: document.querySelector('p')?.text.trim(),
      sourceUrl: url);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  Future<void> runSave({
    required WidgetTester tester,
    required bool immediate,
    required bool review,
    required String Function(String newSource) editSource,
    bool failSave = false,
    Completer<void>? scrapeGate,
    bool failFirstScrape = false,
    bool retryAfterFailure = false,
  }) async {
    final temporary =
        await Directory.systemTemp.createTemp('hgm_detail_rescrape_');
    AppPaths.overrideRootDirForTesting(path.join(temporary.path, 'app-data'));
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final tags = TagRepository(database: database);
    final settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
    await settings.setString('proxy_mode', 'none');
    await settings.setBool(AppSettings.scrapeReviewEnabledKey, review);
    await settings.setBool('guide_window_hotkeys_enabled', false);
    final originalParsers = ParserRegistry.allParsers;
    ParserRegistry.unregister('127.0.0.1');
    ParserRegistry.register(_LoopbackParser());
    var requests = 0;
    final paths = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final newSource = 'http://127.0.0.1:${server.port}/new';
    server.listen((request) async {
      requests++;
      paths.add(request.uri.path);
      if (scrapeGate != null) await scrapeGate.future;
      if (failFirstScrape && requests == 1) {
        request.response.statusCode = 500;
        await request.response.close();
        return;
      }
      request.response.headers.contentType = ContentType.html;
      request.response.write('<h1>自动候选</h1><p>合成简介</p>');
      await request.response.close();
    });
    final folder = Directory(path.join(temporary.path, 'game'));
    await folder.create();
    final id = await repository.insertGame(Game(
        path: folder.path,
        title: '手动名称',
        customTitle: '手动名称',
        scrapedTitle: '原自动名称',
        sourceUrl: 'http://127.0.0.1:${server.port}/old'));
    final game = (await repository.getGameById(id))!;
    await GameDataPaths.ensureDataDir(folder.path);
    await GameDataPaths.sourceUrlFile(folder.path)
        .writeAsString(game.sourceUrl!);
    await GameDataPaths.metadataFile(folder.path)
        .writeAsString('{"source_url":"${game.sourceUrl}"}');
    late ProviderContainer container;
    final savingRepository =
        failSave ? _FailingSaveRepository(database) : repository;
    try {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      container = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(settings),
        gameRepositoryProvider.overrideWithValue(savingRepository),
        tagRepositoryProvider.overrideWithValue(tags),
      ]);
      await tester.pumpWidget(UncontrolledProviderScope(
          container: container,
          child:
              MaterialApp(home: Scaffold(body: GameDetailDialog(game: game)))));
      await tester.pumpAndSettle();
      await tester.ensureVisible(_editButton());
      await tester.tap(_editButton());
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byWidgetPredicate((widget) =>
              widget is TextField && widget.decoration?.hintText == '输入来源链接'),
          editSource(newSource));
      await tester.tap(find.text('保存修改'));
      await _waitFor(
          tester,
          () =>
              find.text('立即刮削').evaluate().isNotEmpty ||
              find
                  .byKey(const ValueKey('detail-save-error'))
                  .evaluate()
                  .isNotEmpty ||
              _editEnabled(tester));
      if (failSave) {
        await _waitFor(
            tester,
            () => find
                .byKey(const ValueKey('detail-save-error'))
                .evaluate()
                .isNotEmpty);
        expect(find.text('立即刮削'), findsNothing);
        expect(requests, 0);
        expect(
            tester
                .widget<TextField>(find.byWidgetPredicate((widget) =>
                    widget is TextField &&
                    widget.decoration?.hintText == '输入来源链接'))
                .controller!
                .text,
            editSource(newSource));
        final unchanged = await repository.getGameById(id);
        expect(unchanged?.sourceUrl, game.sourceUrl);
        expect(await GameDataPaths.sourceUrlFile(folder.path).readAsString(),
            game.sourceUrl);
        expect(unchanged?.title, game.title);
        return;
      }
      if (!failSave) {
        expect(find.textContaining('保存失败'), findsNothing);
      }
      final shouldAsk =
          !sourceUnchanged(editSource, game.sourceUrl ?? '', newSource) &&
              editSource(newSource).trim().isNotEmpty;
      if (!shouldAsk) {
        await _waitFor(tester, () => _editEnabled(tester));
        expect(find.text('立即刮削'), findsNothing);
        expect(requests, 0);
        final saved = (await repository.getGameById(id))!;
        expect(saved.id, id);
        expect(saved.sourceUrl,
            editSource(newSource).trim().isEmpty ? null : game.sourceUrl);
        if (editSource(newSource).trim().isEmpty) {
          expect(
              await GameDataPaths.sourceUrlFile(folder.path).exists(), isFalse);
          expect(await GameDataPaths.metadataFile(folder.path).readAsString(),
              isNot(contains(game.sourceUrl!)));
        }
        return;
      }
      expect(find.text('立即刮削'), findsOneWidget);
      final gate = scrapeGate;
      if (gate != null) {
        try {
          await tester.tap(find.text('立即刮削'));
          await _waitFor(tester, () => requests == 1);
          final editButton = tester.widget<IconButton>(_editButton());
          expect(editButton.onPressed, isNull);
          final rescrapeButton = tester.widget<IconButton>(_rescrapeButton());
          expect(rescrapeButton.onPressed, isNull);
          await tester.tap(_rescrapeButton());
          await tester.tap(find.byTooltip('编辑'));
          await tester.pump();
          expect(requests, 1);
          gate.complete();
          await _waitFor(
              tester,
              () => container
                  .read(scrapeReviewItemsProvider)
                  .any((item) => item.game.id == id && item.applied));
          expect(paths, ['/new']);
          final saved = (await repository.getGameById(id))!;
          expect(saved.id, id);
          expect(saved.sourceUrl, newSource);
          expect(saved.title, '手动名称');
          return;
        } finally {
          if (!gate.isCompleted) gate.complete();
        }
      }
      await tester.tap(find.text(immediate ? '立即刮削' : '稍后手动刮削'));
      if (immediate && review) {
        await _waitFor(
            tester,
            () => find
                .byKey(const ValueKey('save-reviewed-results'))
                .evaluate()
                .isNotEmpty);
        expect(find.byKey(const ValueKey('save-reviewed-results')),
            findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('save-reviewed-results')));
      }
      if (immediate) {
        await _waitFor(tester, () => requests == 1);
        if (!failFirstScrape) {
          await _waitFor(tester,
              () => container.read(scrapeReviewItemsProvider).isNotEmpty);
          await _waitFor(tester,
              () => container.read(scrapeReviewItemsProvider).single.applied);
        } else {
          await _waitFor(
              tester, () => find.textContaining('刮削失败').evaluate().isNotEmpty);
          await _waitFor(tester, () {
            return _editEnabled(tester);
          });
          final afterFailure = await repository.getGameById(id);
          expect(afterFailure?.sourceUrl, newSource);
          expect(afterFailure?.title, '手动名称');
          expect(find.textContaining('保存失败'), findsNothing);
          if (retryAfterFailure) {
            await tester.ensureVisible(_rescrapeButton());
            await tester.tap(_rescrapeButton());
            await _waitFor(tester, () => requests == 2);
            await _waitFor(
                tester,
                () => container
                    .read(scrapeReviewItemsProvider)
                    .any((item) => item.game.id == id && item.applied));
            await _waitFor(tester, () => _editEnabled(tester));
          }
        }
      }
      expect(
          paths,
          immediate
              ? retryAfterFailure
                  ? ['/new', '/new']
                  : ['/new']
              : isEmpty);
      expect((await repository.getGameById(id))?.id, id);
      if (immediate && (!failFirstScrape || retryAfterFailure)) {
        expect(container.read(scrapeReviewItemsProvider).single.game.id, id);
      }
      final saved = await repository.getGameById(id);
      final metadataFile =
          await GameDataPaths.existingMetadataFile(folder.path);
      final metadata = await metadataFile.readAsString();
      expect(metadata, contains(newSource));
      expect(
          saved?.sourceUrl,
          editSource(newSource).trim().isEmpty
              ? null
              : editSource(newSource).trim());
      expect(saved?.title, '手动名称');
      expect(requests, immediate ? (retryAfterFailure ? 2 : 1) : 0);
      expect(
          saved?.intro,
          immediate && (!failFirstScrape || retryAfterFailure)
              ? '合成简介'
              : game.intro);
      await _waitFor(tester, () => _editEnabled(tester));
      expect(tester.widget<IconButton>(_editButton()).onPressed, isNotNull);
      expect(find.byType(GameDetailDialog), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.binding.setSurfaceSize(null);
      await server.close(force: true);
      await settings.flush();
      AppSettings.invalidateCache();
      AppPaths.overrideRootDirForTesting(null);
      ParserRegistry.unregister('127.0.0.1');
      for (final parser in originalParsers) {
        ParserRegistry.register(parser);
      }
      await database.close();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    }
  }

  testWidgets('详情评论弹窗提交回调失败后保留内容并允许重试', (tester) async {
    var attempts = 0;
    final submissions = <(double?, String)>[];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showGlassDialog<void>(
              context: context,
              child: DetailReviewDialog(
                game: Game(path: '', title: '评论验收游戏', rating: 4, review: '原评论'),
                onSubmit: (rating, review) async {
                  attempts++;
                  if (attempts == 1) throw StateError('合成保存失败');
                  submissions.add((rating, review));
                },
              ),
            ),
            child: const Text('打开评论'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开评论'));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).controller!.text, '原评论');
    await tester.enterText(field, '更新评论');
    await tester.tap(find.widgetWithText(ElevatedButton, '保存'));
    for (var i = 0;
        i < 30 && find.text('评论未保存，请稍后重试').evaluate().isEmpty;
        i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(find.text('评论未保存，请稍后重试'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, '更新评论');
    await tester.tap(find.widgetWithText(ElevatedButton, '保存'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(submissions, [(4.0, '更新评论')]);
    expect(find.byType(DetailReviewDialog), findsNothing);
  }, skip: !Platform.isWindows);

  testWidgets('保存新来源后选择立即，使用新来源重刮一次并自动保存', (tester) async {
    await runSave(
        tester: tester,
        immediate: true,
        review: false,
        editSource: (url) => url);
  });

  testWidgets('保存新来源后选择立即，经已有确认保存一次且保留手动名称', (tester) async {
    await runSave(
        tester: tester,
        immediate: true,
        review: true,
        editSource: (url) => url);
  });

  testWidgets('保存成功且来源已修改时保存按钮与重刮按钮忙碌禁用', (tester) async {
    final gate = Completer<void>();
    await runSave(
        tester: tester,
        immediate: true,
        review: false,
        editSource: (url) => url,
        scrapeGate: gate);
  });

  testWidgets('新来源抓取失败保留保存结果，稍后手动重刮可成功', (tester) async {
    await runSave(
        tester: tester,
        immediate: true,
        review: false,
        editSource: (url) => url,
        failFirstScrape: true,
        retryAfterFailure: true);
  });

  testWidgets('保存新来源后选择稍后，不发起抓取', (tester) async {
    await runSave(
        tester: tester,
        immediate: false,
        review: false,
        editSource: (url) => url);
  });

  for (final source in ['unchanged', 'empty']) {
    testWidgets('${source == 'empty' ? '清空' : '未改'}来源保存成功但不重刮', (tester) async {
      await runSave(
          tester: tester,
          immediate: false,
          review: false,
          editSource: (url) =>
              source == 'empty' ? '' : url.replaceAll('/new', '/old'));
    });
  }

  testWidgets('保存失败不询问也不重刮', (tester) async {
    await runSave(
        tester: tester,
        immediate: true,
        review: false,
        editSource: (url) => url,
        failSave: true);
  });
}

bool sourceUnchanged(String Function(String) edit, String old, String next) =>
    edit(next).trim() == old;

class _FailingSaveRepository extends GameRepository {
  _FailingSaveRepository(Database database) : super(database: database);
  @override
  Future<void> updateGameWithTags(Game game,
      {String? oldPath, Future<void> Function()? beforeCommit}) async {
    throw StateError('虚构保存失败');
  }
}
