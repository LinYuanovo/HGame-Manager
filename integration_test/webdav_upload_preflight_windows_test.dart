import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:hgame_manager/ui/pages/games/save_management_dialog.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('原生存档上传：列举失败及同名时不写远端，确认空目录后仅上传一次', (tester) async {
    final temporary =
        await Directory.systemTemp.createTemp('hgm-dav-preflight-');
    final root = path.normalize(temporary.absolute.path);
    if (!path.equals(path.dirname(root),
            path.normalize(Directory.systemTemp.absolute.path)) ||
        !path.basename(root).startsWith('hgm-dav-preflight-')) {
      throw StateError('验收目录不在系统临时目录下');
    }
    final data = await Directory(path.join(root, 'data')).create();
    AppPaths.overrideRootDirForTesting(data.path);
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final settings = await AppSettings.loadFromFileForTest(
        path.join(data.path, 'settings.json'));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await server.close(force: true);
      await DatabaseHelper.close();
      await settings.flush();
      AppPaths.overrideRootDirForTesting(null);
      AppSettings.invalidateCache();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    final requests = <String>[];
    final received = <int>[];
    final content = [31, 47, 60, 82];
    var status = 503;
    var hasRemoteFile = false;
    const fileName = 'fixture.zip';
    server.listen((request) async {
      requests.add(request.method);
      if (request.method == 'PUT') {
        await for (final chunk in request) {
          received.addAll(chunk);
        }
      } else {
        await request.drain<void>();
      }
      request.response.statusCode =
          request.method == 'PROPFIND' ? status : HttpStatus.created;
      if (request.method == 'PROPFIND' && status == 207) {
        request.response.headers.contentType =
            ContentType('application', 'xml');
        final entry = hasRemoteFile
            ? '<response><href>/hgame_manager_backups/Fixture/$fileName</href><propstat><prop><getcontentlength>4</getcontentlength></prop><status>HTTP/1.1 200 OK</status></propstat></response>'
            : '';
        request.response
            .write('<multistatus xmlns="DAV:">$entry</multistatus>');
      }
      await request.response.close();
    });
    await settings.setString(
        'webdav_url', 'http://${server.address.host}:${server.port}');
    await settings.setString('webdav_username', 'fixture');
    await settings.setString('webdav_password', 'fixture');
    final game = Game(id: 1, path: path.join(root, 'game'), title: 'Fixture');
    final backupRoot = await GameDataPaths.ensureBackupDir(game.path);
    final backup = await File(path.join(backupRoot.path, fileName))
        .writeAsBytes(content, flush: true);
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1400, 900));
    await tester.pumpWidget(ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(settings)],
        child: MaterialApp(
            theme: AppTheme.lightTheme(),
            builder: (context, child) =>
                AppMotionVisibility(reduceMotion: true, child: child!),
            home: Scaffold(body: SaveManagementDialog(game: game)))));
    Future<void> waitFor(Finder finder) async {
      final until = DateTime.now().add(const Duration(seconds: 10));
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(until)) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(finder, findsWidgets);
    }

    final upload = find.byTooltip('备份至云端');
    await waitFor(upload);
    await tester.tap(upload);
    await waitFor(find.textContaining('未上传'));
    await tester.pumpAndSettle();
    expect(requests, ['PROPFIND']);
    status = 207;
    hasRemoteFile = true;
    await tester.tap(upload);
    await waitFor(find.text('该备份已存在于云端'));
    await tester.pumpAndSettle();
    expect(requests, ['PROPFIND', 'PROPFIND']);
    hasRemoteFile = false;
    await tester.tap(upload);
    await waitFor(find.text('上传成功'));
    expect(requests.where((method) => method == 'PROPFIND'), hasLength(3));
    expect(requests.where((method) => method == 'PUT'), hasLength(1));
    expect(received, content);
    expect(await backup.readAsBytes(), content);
  }, skip: !Platform.isWindows);
}
