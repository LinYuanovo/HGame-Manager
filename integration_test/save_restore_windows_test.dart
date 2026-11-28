import 'dart:io';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:hgame_manager/ui/pages/games/cloud_backup_dialog.dart';
import 'package:hgame_manager/ui/pages/games/save_management_dialog.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('云端还原取消不下载，写入失败后返回本地列表能找到保护备份', (tester) async {
    final root = await Directory.systemTemp.createTemp('hgm-restore-window-');
    final previousDirectory = Directory.current;
    Directory.current = root;
    AppPaths.overrideRootDirForTesting(root.path);
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final prefs = await AppSettings.loadFromFileForTest(
        path.join(root.path, 'settings.json'));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await server.close(force: true);
      await DatabaseHelper.close();
      await prefs.flush();
      AppSettings.invalidateCache();
      AppPaths.overrideRootDirForTesting(null);
      Directory.current = previousDirectory;
      await root.delete(recursive: true);
    });
    final game = Game(
        id: 1,
        path: path.join(root.path, 'game'),
        title: '示例游戏',
        savePath: path.join('示例游戏', '存档'));
    await Directory(game.path).create();
    await Directory(game.savePath!).create(recursive: true);
    final slot = File(path.join(game.savePath!, 'slot.dat'));
    await slot.writeAsBytes([1]);
    await File(path.join(game.savePath!, 'blocked')).writeAsBytes([2]);
    final archive = Archive()
      ..addFile(ArchiveFile('slot.dat', 1, [3]))
      ..addFile(ArchiveFile('blocked/next.dat', 1, [4]));
    final bytes = ZipEncoder().encode(archive);
    var downloads = 0;
    server.listen((request) async {
      if (request.method == 'PROPFIND') {
        final file = request.uri.pathSegments.contains(game.title);
        request.response.statusCode = 207;
        request.response.headers.contentType =
            ContentType('application', 'xml', charset: 'utf-8');
        request.response.write(
            '<multistatus xmlns="DAV:"><response><href>/hgame_manager_backups/${Uri.encodeComponent(game.title!)}/${file ? 'fixture.zip' : ''}</href><propstat><prop>${file ? '<getcontentlength>${bytes.length}</getcontentlength>' : '<resourcetype><collection/></resourcetype>'}</prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>');
      } else if (request.method == 'GET' &&
          request.uri.pathSegments.last == 'fixture.zip') {
        downloads++;
        request.response.add(bytes);
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    await prefs.setString('webdav_url', 'http://127.0.0.1:${server.port}');
    await prefs.setString('webdav_username', 'fixture');
    await prefs.setString('webdav_password', 'fixture');
    final screen = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
        key: screen,
        child: ProviderScope(
            overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
            child: MaterialApp(
                theme: AppTheme.lightTheme(),
                builder: (context, child) =>
                    AppMotionVisibility(reduceMotion: true, child: child!),
                home: Scaffold(body: SaveManagementDialog(game: game))))));
    Future<void> waitFor(Finder finder) async {
      final deadline = DateTime.now().add(const Duration(seconds: 8));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(finder, findsWidgets);
    }

    await waitFor(find.text('云端备份'));
    await tester.tap(find.text('云端备份'));
    final restore = find.byTooltip('恢复到此备份');
    await waitFor(restore.hitTestable());
    await tester.tap(restore);
    final cancel = find.widgetWithText(TextButton, '取消').hitTestable();
    await waitFor(cancel);
    await tester.pump(AppMotion.slow);
    final evidence = Platform.environment['HGM_RESTORE_SCREENSHOT'];
    if (evidence != null) {
      final boundary =
          screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(evidence).writeAsBytes(png!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    }
    await tester.tap(cancel);
    await waitFor(restore.hitTestable());
    expect(downloads, 0);
    expect(await slot.readAsBytes(), [1]);
    await tester.tap(restore);
    final confirm = find.widgetWithText(ElevatedButton, '确认还原').hitTestable();
    await waitFor(confirm);
    await tester.tap(confirm);
    await waitFor(find.textContaining('还原未完成'));
    expect(downloads, 1);
    expect(await slot.readAsBytes(), [1]);
    expect(await File(path.join(game.savePath!, 'blocked')).readAsBytes(), [2]);
    expect(
        await File(path.join(game.savePath!, 'blocked', 'next.dat')).exists(),
        isFalse);
    expect(
        await File(
                path.join(GameDataPaths.backupDir(game.path).path, '还原前备份.zip'))
            .exists(),
        isTrue);
    Navigator.of(tester.element(find.byType(CloudBackupDialog))).pop();
    await waitFor(find.text('还原前备份'));
    expect(find.text('fixture'), findsOneWidget);
  }, skip: !Platform.isWindows);
}
