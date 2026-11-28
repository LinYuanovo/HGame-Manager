import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/scraper/scraper_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('真实隔离目录区分空、已刮削、有效源和不存在路径', (tester) async {
    final temporary = await Directory.systemTemp.createTemp('hgm-scan-states-');
    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final library =
        await Directory(path.join(temporary.path, 'library')).create();
    final settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
    await settings.setString('library_path', library.path);
    addTearDown(() async {
      await database.close();
      AppSettings.invalidateCache();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(settings),
        gameRepositoryProvider.overrideWithValue(repository),
      ],
      child: const MaterialApp(home: Scaffold(body: ScraperPage())),
    ));

    await _scan(tester);
    await _waitFor(tester, find.text('未发现可刮削的来源'));

    final scraped =
        await Directory(path.join(library.path, 'scraped')).create();
    final scrapedData =
        await Directory(path.join(scraped.path, 'HGMDatas')).create();
    await File(path.join(scrapedData.path, 'source_url.txt'))
        .writeAsString('https://example.invalid/scraped');
    await File(path.join(scrapedData.path, 'metadata.json'))
        .writeAsString(jsonEncode({'scraped_at': '2026-01-01T00:00:00.000Z'}));
    await _scan(tester);
    await _waitFor(tester, find.text('发现的游戏均已刮削'));

    await tester
        .tap(find.byKey(const ValueKey('scraper-rescan-include-scraped')));
    await _waitFor(
        tester,
        find.descendant(
            of: find.byKey(ValueKey('scraper-task-${scraped.path}')),
            matching: find.text('scraped')));
    expect(
        tester
            .widget<ElevatedButton>(find.descendant(
                of: find.byKey(const ValueKey('scraper-scrape-button')),
                matching: find
                    .byWidgetPredicate((widget) => widget is ElevatedButton)))
            .onPressed,
        isNotNull);

    await tester.tap(find.text('包含已刮削的游戏'));
    await tester.pump();
    await _scan(tester);
    await _waitFor(tester, find.text('发现的游戏均已刮削'));

    await settings.setString(
        'library_path', path.join(temporary.path, 'missing-library'));
    await _scan(tester);
    await _waitFor(tester, find.text('游戏库扫描失败'));
    expect(find.text('未发现可刮削的来源'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('scraper-scan-retry')));
    await _waitFor(tester, find.text('游戏库扫描失败'));
  });
}

Future<void> _scan(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('scraper-scan-button')));
  await tester.pump();
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var frame = 0; frame < 100 && finder.evaluate().isEmpty; frame++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
  expect(finder, findsOneWidget);
}
