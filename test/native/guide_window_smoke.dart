import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/guide_window_service.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/guide_window_state.dart';
import 'package:hgame_manager/ui/windows/guide_window.dart';
import 'package:path/path.dart' as path;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final temporary = Platform.environment['HGM_GUIDE_SMOKE_DIR'];
  if (temporary == null ||
      !path.basename(temporary).startsWith('hgm-guide-smoke-') ||
      !path.equals(path.dirname(path.absolute(temporary)),
          Directory.systemTemp.absolute.path)) {
    throw StateError('请为此次验收创建专用的临时目录');
  }
  if (args.isNotEmpty && args.first == 'multi_window') {
    await runGuideWindow(args);
    return;
  }
  final data =
      await Directory(path.join(temporary, 'hgame_manager_data')).create();
  AppPaths.overrideRootDirForTesting(data.path);
  await windowManager.ensureInitialized();
  runApp(const SizedBox.shrink());
  final report = File(path.join(temporary, 'result.json'));
  final settings = await AppSettings.load();
  await settings.setBool(GuideWindowService.hotkeysEnabledKey, false);
  await settings.flush();
  final initial = GuideWindowState()
    ..opacity = .9
    ..fontSize = 19;
  await initial.save();
  final service = GuideWindowService(settings, GameRepository());
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final requests = <String, int>{};
  server.listen((request) async {
    final route = request.uri.path;
    requests.update(route, (count) => count + 1, ifAbsent: () => 1);
    request.response.statusCode = HttpStatus.serviceUnavailable;
    await request.response.close();
  });
  Game game(int id) => Game(
      id: id,
      path: temporary,
      title: '浮窗样例 $id',
      guide:
          '[图片:http://127.0.0.1:${server.port}/$id.png]\n${List.generate(110, (index) => '第 $index 段，沿栈道行至灯塔。').join('\n')}');
  final parent = (await WindowController.fromCurrentEngine()).windowId;
  final results = <String, Object?>{};
  int exitStatus = 0;
  try {
    await service.initialize();
    await service.openOrUpdate(game(101));
    await _until(() async => requests['/101.png'] == 1);
    results['首图已请求'] = true;
    final first = (await WindowController.getAll())
        .where((window) => window.windowId != parent)
        .single;
    final child = WindowController.fromWindowId(first.windowId);
    await _until(
        () => _windowCall(child, 'setReduceMotion', {'enabled': true}));
    results['IPC已就绪'] = true;
    await service.setReduceMotion(true);
    await _until(() async {
      await service.scroll(GuideWindowService.scrollStep);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      return (await GuideWindowState.load()).scrollRatioFor('101') > 0;
    });
    results['首个游戏滚动'] = true;
    await service.togglePin();
    await _until(() async => (await GuideWindowState.load()).alwaysOnTop);
    await service.openOrUpdate(game(102));
    await _until(() async => requests['/102.png'] == 1);
    final second = (await WindowController.getAll())
        .where((window) => window.windowId != parent)
        .single;
    if (second.windowId != first.windowId) throw StateError('切换攻略后创建了另一个子窗口');
    await service.scroll(GuideWindowService.scrollStep * 2);
    await _until(
        () async => (await GuideWindowState.load()).scrollRatioFor('102') > 0);
    final positionsBeforeReopen = await GuideWindowState.load();
    await service.openOrUpdate(game(101));
    await _until(() async => requests['/101.png'] == 2);
    await _until(() async {
      final state = await GuideWindowState.load();
      return state.scrollRatioFor('101') ==
              positionsBeforeReopen.scrollRatioFor('101') &&
          state.scrollRatioFor('102') ==
              positionsBeforeReopen.scrollRatioFor('102');
    });
    await service.closeWindow().timeout(const Duration(seconds: 5));
    await _until(() async => (await WindowController.getAll())
        .every((window) => window.windowId == parent));
    final state = await GuideWindowState.load();
    if ((await WindowController.fromCurrentEngine()).windowId != parent ||
        state.opacity != .9 ||
        state.fontSize != 19 ||
        state.scrollRatioFor('101') <= 0 ||
        state.scrollRatioFor('102') <= 0 ||
        requests['/101.png'] != 2 ||
        requests['/102.png'] != 1) {
      throw StateError('窗口状态或请求数不符');
    }
    results.addAll({
      '通过': true,
      '同一子窗': true,
      '切换后滚动恢复': true,
      '关闭后主窗仍在': true,
      '各图请求次数': requests,
      '各游戏滚动比例': state.scrollPositions,
      '置顶': state.alwaysOnTop,
      '透明度': state.opacity,
      '字号': state.fontSize
    });
  } catch (error) {
    exitStatus = 1;
    results.addAll({'通过': false, '原因': error.toString(), '各图请求次数': requests});
    try {
      await service.closeWindow().timeout(const Duration(seconds: 3));
    } catch (_) {}
  } finally {
    await service.dispose();
    await settings.flush();
    await server.close(force: true);
    await report.writeAsString(jsonEncode(results), flush: true);
  }
  exit(exitStatus);
}

Future<void> _until(Future<bool> Function() check) async {
  final elapsed = Stopwatch()..start();
  while (!await check()) {
    if (elapsed.elapsed > const Duration(seconds: 12)) {
      throw StateError('等待窗口响应超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 120));
  }
}

Future<bool> _windowCall(
    WindowController controller, String method, Object arguments) async {
  try {
    await controller
        .invokeMethod(method, arguments)
        .timeout(const Duration(seconds: 2));
    return true;
  } catch (error) {
    debugPrint('SMOKE_IPC $method $error');
    return false;
  }
}
