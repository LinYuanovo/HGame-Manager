import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/game_batch_delete_dialog.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('筛选后批量删除：取消不写入，确认后仅删除可见选区的目录和记录', (tester) async {
    final temporary = await Directory.systemTemp.createTemp('hgm-bulk-scope-');
    final root = path.normalize(temporary.absolute.path);
    final tempParent = path.normalize(Directory.systemTemp.absolute.path);
    if (!path.equals(path.dirname(root), tempParent) ||
        !path.basename(root).startsWith('hgm-bulk-scope-')) {
      throw StateError('验收目录不在系统临时目录下');
    }
    final data = await Directory(path.join(root, 'data')).create();
    AppPaths.overrideRootDirForTesting(data.path);
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final settings = await AppSettings.loadFromFileForTest(
        path.join(data.path, 'settings.json'));
    final repository = GameRepository();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await DatabaseHelper.close();
      await settings.flush();
      AppPaths.overrideRootDirForTesting(null);
      AppSettings.invalidateCache();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    expect(path.isWithin(data.path, await DatabaseHelper.getDatabasePath()),
        isTrue);

    final markers = <String, File>{};
    final ids = <String, int>{};
    for (final title in ['A', 'B', 'C']) {
      final folder = await Directory(path.join(root, 'library', title))
          .create(recursive: true);
      final marker = await File(path.join(folder.path, 'fixture.txt'))
          .writeAsString(title);
      markers[title] = marker;
      ids[title] = await repository.insertGame(Game(
          path: folder.path,
          title: title,
          intro: title == 'B' ? null : '入选样例'));
    }
    await settings.setString('game_list_view_mode', 'list');
    await settings.setString('game_list_search_query', '入选样例');
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1400, 900));
    await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(settings),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          builder: (context, child) =>
              AppMotionVisibility(reduceMotion: true, child: child!),
          home: Scaffold(body: Consumer(builder: (context, ref, child) {
            final games = ref.watch(allGamesProvider);
            return games.when(
                data: (items) => GameListWidget(games: items),
                loading: () => const Text('读取样例'),
                error: (error, _) => Text('$error'));
          })),
        )));
    Future<void> waitFor(Finder finder) async {
      final until = DateTime.now().add(const Duration(seconds: 10));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(until)) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(finder, findsWidgets);
    }

    Future<void> openDelete() async {
      await tester.tap(find.text('A'),
          kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      final menu = find.text('删除本地文件夹');
      await waitFor(menu);
      await tester.ensureVisible(menu);
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
    }

    await waitFor(find.text('A'));
    expect(find.text('B'), findsNothing);
    await tester.tap(find.byTooltip('多选模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    try {
      await tester.tap(find.text('C'), kind: PointerDeviceKind.mouse);
    } finally {
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    }
    await tester.pumpAndSettle();
    expect(find.text('已选择 2 项'), findsOneWidget);
    await openDelete();
    await tester.tap(find.byKey(gameDeleteCancelKey));
    await tester.pumpAndSettle();
    for (final entry in markers.entries) {
      expect(await entry.value.readAsString(), entry.key);
      expect(
          (await repository.getStoredGameByPath(entry.value.parent.path))?.id,
          ids[entry.key]);
    }
    await openDelete();
    await tester.tap(find.byKey(gameDeleteConfirmKey));
    await waitFor(find.byKey(gameDeleteResultsKey));
    for (final title in ['A', 'C']) {
      expect(await markers[title]!.parent.exists(), isFalse);
      expect(await repository.getStoredGameByPath(markers[title]!.parent.path),
          isNull);
    }
    expect(await markers['B']!.readAsString(), 'B');
    expect(
        (await repository.getStoredGameByPath(markers['B']!.parent.path))?.id,
        ids['B']);
  }, skip: !Platform.isWindows);
}
