import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/models/scrape_review_item.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/providers/scrape_review_provider.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:hgame_manager/scraper/parse_utils.dart';
import 'package:hgame_manager/ui/pages/games/game_detail_page.dart';
import 'package:hgame_manager/ui/pages/games/games_page.dart';
import 'package:hgame_manager/ui/pages/scraper/scrape_review_dialog.dart';
import 'package:hgame_manager/ui/pages/settings/settings_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final dark in [false, true]) {
    testWidgets('${dark ? '深色放大文字' : '浅色'}命名、确认设置和游戏右键路径操作', (tester) async {
      final temporary =
          await Directory.systemTemp.createTemp('hgm_naming_native_');
      AppPaths.overrideRootDirForTesting(path.join(temporary.path, 'app-data'));
      sqfliteFfiInit();
      final database =
          await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      await database.execute('PRAGMA foreign_keys = ON');
      await DatabaseHelper.createForTesting(database);
      final repository = GameRepository(database: database);
      final tags = TagRepository(database: database);
      final settings = await AppSettings.loadFromFileForTest(
          path.join(temporary.path, 'settings.json'));
      await settings.setString('proxy_mode', 'none');
      await settings.setBool('guide_window_hotkeys_enabled', false);
      await settings.setBool(AppSettings.scrapeReviewEnabledKey, true);
      final folder = path.join(temporary.path, 'library', 'original');
      await settings.setString('library_path', path.dirname(folder));
      final destination =
          await Directory(path.join(temporary.path, 'outside')).create();
      final originalPicker = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _MoveDestinationPicker(destination.path);
      await GameDataPaths.ensureDataDir(folder);
      await GameDataPaths.metadataFile(folder)
          .writeAsString(jsonEncode({'title': '原游戏', 'intro': '测试资料'}));
      await File(path.join(folder, 'game.exe')).writeAsString('测试占位文件');
      final id = await repository.insertGame(Game(
          path: folder,
          title: '原游戏',
          gameLauncher: path.join(folder, 'game.exe'),
          launcherLocked: true,
          isFavorite: true,
          rating: 4.5,
          playDuration: 120));
      final item = ScrapeReviewItem(
          game: (await repository.getGameById(id))!,
          mode: ScrapeMode.quickScrape,
          candidate: GameInfo(
              title: '论坛名称 附加信息',
              description: '抓取的测试简介',
              sourceUrl: 'https://example.test/game'));
      const configs = ScrapeModeConfigs(configs: {
        ScrapeMode.quickScrape: ScrapeModeConfig(renameFolder: true),
      });
      final captureKey = GlobalKey();
      const evidence = String.fromEnvironment('NAMING_UI_EVIDENCE');
      Future<void> capture(String label) async {
        if (evidence.isEmpty) return;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final boundary = captureKey.currentContext!.findRenderObject()
            as RenderRepaintBoundary;
        final image = await boundary.toImage();
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          await File(path.join(
                  evidence, 'naming-${dark ? 'dark' : 'light'}-$label.png'))
              .writeAsBytes(data!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      }

      Future<void> waitFor(bool Function() condition) async {
        for (var attempt = 0; attempt < 150 && !condition(); attempt++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(condition(), isTrue);
      }

      var automaticFinished = false;
      try {
        await windowManager.ensureInitialized();
        await windowManager.setSize(const Size(1440, 1000));
        await tester.binding.setSurfaceSize(const Size(1440, 1000));
        await tester.pumpWidget(RepaintBoundary(
            key: captureKey,
            child: ProviderScope(
                key: ValueKey(dark),
                overrides: [
                  sharedPreferencesProvider.overrideWithValue(settings),
                  gameRepositoryProvider.overrideWithValue(repository),
                  tagRepositoryProvider.overrideWithValue(tags),
                ],
                child: MaterialApp(
                    theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
                    builder: (context, child) => MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                            textScaler: TextScaler.linear(dark ? 1.25 : 1),
                            disableAnimations: dark),
                        child: child!),
                    home: Scaffold(
                        body: Consumer(
                            builder: (context, ref, _) => Wrap(children: [
                                  TextButton(
                                      onPressed: () => showScrapeReviewDialog(
                                          context: context,
                                          items: [item],
                                          mode: ScrapeMode.quickScrape,
                                          configs: configs,
                                          repository: repository,
                                          tagRepository: tags),
                                      child: const Text('打开确认')),
                                  TextButton(
                                      onPressed: () async {
                                        final game =
                                            (await repository.getGameById(id))!;
                                        if (!context.mounted) return;
                                        await showAppDialog<void>(
                                            context: context,
                                            builder: (_) =>
                                                GameDetailDialog(game: game));
                                      },
                                      child: const Text('打开详情')),
                                  TextButton(
                                      onPressed: () => Navigator.of(context)
                                          .push(MaterialPageRoute<void>(
                                              builder: (_) => const Scaffold(
                                                  body: GamesPage()))),
                                      child: const Text('打开游戏库')),
                                  TextButton(
                                      onPressed: () async {
                                        final required = ref
                                            .read(scrapeReviewEnabledProvider);
                                        final game =
                                            (await repository.getGameById(id))!;
                                        if (!context.mounted) return;
                                        await showScrapeReviewDialog(
                                            context: context,
                                            items: [
                                              ScrapeReviewItem(
                                                  game: game,
                                                  mode: ScrapeMode.rescrape,
                                                  candidate: GameInfo(
                                                      title: '自动更新名称',
                                                      description: '更新资料',
                                                      sourceUrl:
                                                          'https://example.test/game'))
                                            ],
                                            mode: ScrapeMode.rescrape,
                                            configs: const ScrapeModeConfigs(
                                                configs: {}),
                                            repository: repository,
                                            tagRepository: tags,
                                            confirmationRequired: required);
                                        automaticFinished = true;
                                      },
                                      child: const Text('自动刮削')),
                                ])))))));
        await tester.tap(find.text('打开确认'));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const ValueKey('review-game-title')), '自定义游戏名');
        await tester.pumpAndSettle();
        expect(
            tester
                .widget<OutlinedButton>(find.ancestor(
                    of: find.text('恢复使用抓取名称'),
                    matching: find.bySubtype<OutlinedButton>()))
                .onPressed,
            isNotNull);
        await capture('review');
        await tester.tap(find.text('前往设置'));
        await tester.pumpAndSettle();
        final toggle = find.byKey(const ValueKey('scrape-review-enabled'));
        expect(toggle, findsOneWidget);
        await capture('settings');
        await tester.tap(toggle);
        await tester.tap(find.descendant(
            of: find.byType(SettingsDialogContent),
            matching: find.widgetWithText(ElevatedButton, '保存')));
        await waitFor(
            () => find.byType(SettingsDialogContent).evaluate().isEmpty);
        expect(settings.getBool(AppSettings.scrapeReviewEnabledKey), isFalse);
        expect(item.applied, isFalse);
        expect(item.customTitle, '自定义游戏名');
        await tester.tap(find.byKey(const ValueKey('save-reviewed-results')));
        await waitFor(() => item.applied);
        await tester.pumpAndSettle();
        expect(path.basename(item.game.path), '自定义游戏名');
        expect((await repository.getGameById(id))!.customTitle, '自定义游戏名');

        await tester.tap(find.text('打开详情'));
        await waitFor(
            () => find.byType(GameDetailDialog).evaluate().isNotEmpty);
        await tester.pumpAndSettle();
        expect(find.text('移动文件夹'), findsNothing);
        expect(find.text('重新定位'), findsNothing);
        await tester.tap(find.byTooltip('编辑'));
        await tester.pumpAndSettle();
        final titleField = find.byWidgetPredicate((widget) =>
            widget is TextField && widget.decoration?.hintText == '输入游戏标题');
        await tester.enterText(titleField, '库内自定名');
        await tester.pumpAndSettle();
        final sync = find.byKey(const ValueKey('sync-game-folder-name'));
        expect(tester.widget<CheckboxListTile>(sync).value, isTrue);
        await capture('rename');
        await tester.tap(find.text('保存修改'));
        await waitFor(() =>
            find.text('保存修改').evaluate().isEmpty &&
            find.text('正在保存').evaluate().isEmpty);
        var saved = (await repository.getGameById(id))!;
        expect(saved.title, '库内自定名');
        expect(path.basename(saved.path), '库内自定名');
        expect(saved.gameLauncher, path.join(saved.path, 'game.exe'));
        expect(saved.isFavorite, isTrue);
        expect(saved.playDuration, 120);

        expect(find.text('移动文件夹'), findsNothing);
        expect(find.text('重新定位'), findsNothing);
        Navigator.of(tester.element(find.byType(GameDetailDialog))).pop();
        await tester.pumpAndSettle();
        await tester.tap(find.text('打开游戏库'));
        final libraryGame = find.text('库内自定名');
        await waitFor(() => libraryGame.hitTestable().evaluate().isNotEmpty);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('添加单个游戏'));
        await tester.pumpAndSettle();
        await capture('single-import');
        await tester.tap(find.widgetWithText(OutlinedButton, '取消'));
        await tester.pumpAndSettle();
        await tester.tap(libraryGame,
            buttons: kSecondaryMouseButton, kind: ui.PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(find.text('重新定位'), findsNothing);
        await tester.tap(find.text('移动文件夹'));
        await waitFor(
            () => find.text('确认移动').hitTestable().evaluate().isNotEmpty);
        await tester.tap(find.text('确认移动'));
        await waitFor(
            () => find.text('完成').hitTestable().evaluate().isNotEmpty);
        await tester.tap(find.text('完成'));
        await tester.pumpAndSettle();
        final moved = path.join(destination.path, path.basename(saved.path));
        expect(await Directory(saved.path).exists(), isFalse);
        expect((await repository.getGameById(id))!.path, moved);
        final external = path.join(destination.path, '外部改名');
        await Directory(moved).rename(external);
        if (dark) {
          await tester.tap(find.byTooltip('刷新'));
          await waitFor(() => find.text('路径失效').evaluate().isNotEmpty);
        }
        await tester.tap(libraryGame,
            buttons: kSecondaryMouseButton, kind: ui.PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(find.text('移动文件夹'), findsNothing);
        await tester.tap(find.text('重新定位'));
        await tester.pumpAndSettle();
        await tester.enterText(
            find.byKey(const ValueKey('game-path-destination')), external);
        await capture('relocate');
        await tester.tap(find.text('确认关联'));
        for (var attempt = 0; attempt < 150; attempt++) {
          await tester.pump(const Duration(milliseconds: 100));
          saved = (await repository.getGameById(id))!;
          if (saved.path == external) break;
        }
        expect(saved.path, external);
        expect(saved.gameLauncher, path.join(external, 'game.exe'));
        expect(await File(saved.gameLauncher!).exists(), isTrue);
        expect(saved.isFavorite, isTrue);
        expect(saved.rating, 4.5);
        expect(saved.playDuration, 120);
        await tester.pumpAndSettle();
        expect(find.text('路径失效'), findsNothing);
        Navigator.of(tester.element(find.byType(GamesPage))).pop();
        await tester.pumpAndSettle();
        await tester.tap(find.text('自动刮削'));
        await waitFor(() => automaticFinished);
        expect(find.byType(ScrapeReviewDialog), findsNothing);
        saved = (await repository.getGameById(id))!;
        expect(saved.title, '库内自定名');
        expect(saved.scrapedTitle, '自动更新名称');
        expect(saved.intro, '更新资料');
        await tester.pump(const Duration(seconds: 9));
        expect(tester.takeException(), isNull);
      } finally {
        FilePickerPlatform.instance = originalPicker;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await settings.flush();
        AppSettings.invalidateCache();
        await database.close();
        AppPaths.overrideRootDirForTesting(null);
        final resolved = path.normalize(temporary.absolute.path);
        if (!path.isWithin(
                path.normalize(Directory.systemTemp.absolute.path), resolved) ||
            !path.basename(resolved).startsWith('hgm_naming_native_'))
          throw StateError('测试目录越界');
        await temporary.delete(recursive: true);
      }
    });
  }
}

class _MoveDestinationPicker extends FilePickerPlatform {
  _MoveDestinationPicker(this.destination);
  final String destination;

  @override
  Future<String?> getDirectoryPath(
          {String? dialogTitle,
          bool lockParentWindow = false,
          String? initialDirectory}) async =>
      destination;
}
