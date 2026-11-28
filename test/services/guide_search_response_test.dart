import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/fan2d_service.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  test('Fan2d 真实 HTTP 区分失败、登录、合法空与有结果', () async {
    final temporary = await Directory.systemTemp.createTemp('hgm-guide-http-');
    final settings = await AppSettings.loadFromFileForTest(
        '${temporary.path}${Platform.pathSeparator}settings.json');
    await settings.setString('domain_2dfan', 'guide.test');
    await settings.setString('proxy_mode', 'none');
    await settings.setString('cookie_2dfan', '');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var responseKind = 'result';
    final keywords = <String>[];
    server.listen((request) async {
      expect(request.uri.path, '/subjects/search');
      keywords.add(request.uri.queryParameters['keyword']!);
      request.response.headers.contentType =
          ContentType('text', 'html', charset: 'utf-8');
      switch (responseKind) {
        case 'failure':
          request.response.statusCode = 503;
          request.response.write('unavailable');
        case 'login':
          request.response.write(
              '<html><body><form action="/login"><input type="password"></form></body></html>');
        case 'empty':
          request.response.write(
              '<html><head><title>搜索</title></head><body><ul></ul></body></html>');
        default:
          request.response.write(
              '<html><body><ul><li class="media"><h4 class="media-heading"><a>合成攻略</a></h4><p><a href="/topics/one">攻略</a></p></li></ul></body></html>');
      }
      await request.response.close();
    });
    try {
      Fan2dService service() => Fan2dService(
          guideSearchUri: (domain, keyword) => Uri.http(
              '127.0.0.1:${server.port}',
              '/subjects/search',
              {'keyword': keyword}));
      expect(await service().searchGuides('有结果'), hasLength(1));
      responseKind = 'empty';
      expect(await service().searchGuides('合法空'), isEmpty);
      responseKind = 'login';
      await expectLater(service().searchGuides('登录'), throwsException);
      responseKind = 'failure';
      await expectLater(service().searchGuides('失败'), throwsException);
      expect(keywords, ['有结果', '合法空', '登录', '失败']);
    } finally {
      await server.close(force: true);
      await settings.flush();
      AppSettings.invalidateCache();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    }
  });
}
