import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/scraper/scraper_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('连续定位不同失败目录，暂停跟随后阅读位置保留', (tester) async {
    final temp = await Directory.systemTemp.createTemp('hgame-motion-queue-');
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    AppPaths.overrideRootDirForTesting(temp.path);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      request.response.statusCode = HttpStatus.notFound;
      request.response.close();
    });
    final library = await Directory(path.join(temp.path, 'games')).create();
    addTearDown(() async {
      await server.close(force: true);
      await DatabaseHelper.close();
      AppPaths.overrideRootDirForTesting(null);
      AppSettings.invalidateCache();
      await temp.delete(recursive: true);
    });
    for (var index = 0; index < 12; index++) {
      final folder =
          await Directory(path.join(library.path, 'sample-$index')).create();
      await File(path.join(folder.path, 'source_url.txt'))
          .writeAsString('http://127.0.0.1:${server.port}/game/$index');
    }
    final settingsFile = File(path.join(temp.path, 'settings.json'));
    await settingsFile.writeAsString(jsonEncode({
      'library_path': library.path,
      AppSettings.scrapeReviewEnabledKey: false
    }));
    final settings = await AppSettings.loadFromFileForTest(settingsFile.path);
    await tester.pumpWidget(ProviderScope(overrides: [
      sharedPreferencesProvider.overrideWithValue(settings),
    ], child: const MaterialApp(home: Scaffold(body: ScraperPage()))));

    Future<void> waitFor(Finder finder) async {
      for (var step = 0; step < 100 && finder.evaluate().isEmpty; step++) {
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(finder, findsOneWidget);
    }

    await tester.tap(find.text('扫描游戏库'));
    await waitFor(find.ancestor(
        of: find.text('刮削元数据'),
        matching: find.byWidgetPredicate(
            (widget) => widget is ElevatedButton && widget.onPressed != null)));
    await tester.tap(find.byTooltip('暂停跟随日志'));
    await tester.pump();
    final logList = tester.widget<ListView>(find.byType(ListView).last);
    final readingPosition = logList.controller!.offset;
    await tester.tap(find.text('刮削元数据'));
    await waitFor(find.text('查看失败项'));
    await waitFor(find.text('确认刮削结果（12）'));
    await tester.pumpAndSettle();
    final locate = find.text('查看失败项');
    await tester.ensureVisible(locate);
    await tester.pumpAndSettle();
    await tester.tap(locate.hitTestable());
    await tester.pumpAndSettle();
    final failureDetail = find.byWidgetPredicate((widget) =>
        widget is Text && (widget.data?.startsWith(library.path) ?? false));
    await waitFor(failureDetail);
    final first = tester.widget<Text>(failureDetail).data;
    for (var step = 0; step < 6; step++) {
      await tester.tap(find.text('下一项失败'));
      await tester.pumpAndSettle();
    }
    final current = tester.widget<Text>(failureDetail).data!;
    expect(current, isNot(first));
    expect(current, contains('HTTP 404'));
    final target =
        find.text(path.basename(current.split(' · ').first)).hitTestable();
    expect(target, findsOneWidget);
    expect(logList.controller!.offset, closeTo(readingPosition, 1));
    await tester.tap(find.byTooltip('跟随最新日志'));
    await tester.pumpAndSettle();
    expect(logList.controller!.position.extentAfter, closeTo(0, 1));
  });
}
