import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/backup_image_service.dart';
import 'package:hgame_manager/core/services/webdav_service.dart';
import 'package:http/io_client.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  for (final entry in {
    '应用列表': _listApp,
    '游戏文件夹': _listFolders,
    '单游戏列表': _listGame,
  }.entries) {
    group(entry.key, () {
      for (final status in [401, 403, 503]) {
        test('HTTP $status 不是空列表且只请求一次', () async {
          await _withServer((request) async => _respond(request, status),
              (url, requests) async {
            await expectLater(
                entry.value(url), throwsA(isA<WebDavListException>()));
            expect(requests, ['PROPFIND']);
          });
        });
      }

      test('空与合法默认 DAV 命名空间响应可区分', () async {
        final isFolders = identical(entry.value, _listFolders);
        var call = 0;
        await _withServer((request) async {
          call++;
          return _respond(
              request,
              207,
              call == 1
                  ? '<multistatus xmlns="DAV:"/>'
                  : _defaultNsXml(isFolders));
        }, (url, requests) async {
          expect(await entry.value(url), isEmpty);
          expect(await entry.value(url), isNotEmpty);
          expect(requests, ['PROPFIND', 'PROPFIND']);
        });
      });

      for (final body in ['<broken', _responseErrorXml, _propstatErrorXml]) {
        test('损坏或含错误状态的 XML 不是空列表', () async {
          await _withServer((request) async => _respond(request, 207, body),
              (url, requests) async {
            await expectLater(
                entry.value(url),
                throwsA(isA<WebDavListException>().having((error) => error.kind,
                    'kind', WebDavListErrorKind.invalidResponse)));
            expect(requests, ['PROPFIND']);
          });
        });
      }

      for (final sendHeaders in [false, true]) {
        test('${sendHeaders ? '正文' : '响应头'}超时不是空列表且只请求一次', () async {
          final release = Completer<void>();
          await _withServer((request) async {
            await request.drain<void>();
            if (sendHeaders) {
              request.response.statusCode = 207;
              request.response.headers.contentType =
                  ContentType('application', 'xml');
              await request.response.flush();
            }
            await release.future;
          }, (url, requests) async {
            try {
              await expectLater(
                  entry.value(url, const Duration(milliseconds: 100)),
                  throwsA(isA<WebDavListException>().having(
                      (error) => error.kind,
                      'kind',
                      WebDavListErrorKind.timeout)));
              expect(requests, ['PROPFIND']);
            } finally {
              release.complete();
            }
          });
        });
      }
    });
  }

  for (final entry in {'应用列表': _listApp, '游戏文件夹': _listFolders}.entries) {
    final listRoot = entry.value;
    test('${entry.key}根目录创建失败不能变成假空', () async {
      await _withServer((request) async {
        return _respond(request, request.method == 'PROPFIND' ? 404 : 507);
      }, (url, requests) async {
        await expectLater(
            listRoot(url),
            throwsA(isA<WebDavListException>().having((error) => error.kind,
                'kind', WebDavListErrorKind.directoryCreation)));
        expect(requests, ['PROPFIND', 'MKCOL']);
      });
    });

    test('${entry.key}并发建目录 405 后必须重新列举', () async {
      var propfinds = 0;
      await _withServer((request) async {
        if (request.method == 'PROPFIND') {
          propfinds++;
          return _respond(request, propfinds == 1 ? 404 : 207,
              '<multistatus xmlns="DAV:"/>');
        }
        return _respond(request, 405);
      }, (url, requests) async {
        expect(await listRoot(url), isEmpty);
        expect(requests, ['PROPFIND', 'MKCOL', 'PROPFIND']);
      });
    });

    test('${entry.key}反复 404/405 只重列一次后报告目录创建失败', () async {
      await _withServer((request) async {
        return _respond(request, request.method == 'PROPFIND' ? 404 : 405);
      }, (url, requests) async {
        await expectLater(
            listRoot(url),
            throwsA(isA<WebDavListException>().having((error) => error.kind,
                'kind', WebDavListErrorKind.directoryCreation)));
        expect(requests, ['PROPFIND', 'MKCOL', 'PROPFIND']);
      });
    });
  }

  test('可选属性 404 不影响同资源 200 的文件信息', () async {
    await _withServer((request) async => _respond(request, 207, '''
<multistatus xmlns="DAV:"><response><href>/save.zip</href>
<propstat><prop><getcontentlength>12</getcontentlength></prop>
<status>HTTP/1.1 200 OK</status></propstat>
<propstat><prop><getetag/></prop><status>HTTP/1.1 404 Not Found</status>
</propstat></response></multistatus>'''), (url, requests) async {
      expect((await _listApp(url)).single.sizeBytes, 12);
    });
  });

  test('无尾斜杠集合不会变成备份文件，成功属性分列时合并', () async {
    await _withServer((request) async => _respond(request, 207, '''
<multistatus xmlns="DAV:">
<response><href>/hgame_manager_backups/folder</href>
<propstat><prop><resourcetype><collection/></resourcetype></prop>
<status>HTTP/1.1 200 OK</status></propstat></response>
<response><href>/hgame_manager_backups/save.zip</href>
<propstat><prop><resourcetype/></prop><status>HTTP/1.1 200 OK</status></propstat>
<propstat><prop><getcontentlength>42</getcontentlength></prop>
<status>HTTP/1.1 200 OK</status></propstat></response>
</multistatus>'''), (url, requests) async {
      final files = await _listApp(url);
      expect(files.single.name, 'save.zip');
      expect(files.single.sizeBytes, 42);
      expect(await _listFolders(url), ['folder']);
    });
  });

  test('response 级 200 的文件无属性集合不能静默当作不存在', () async {
    await _withServer((request) async => _respond(request, 207, '''
<multistatus xmlns="DAV:"><response><href>/save.zip</href>
<status>HTTP/1.1 200 OK</status></response></multistatus>'''),
        (url, requests) async {
      await expectLater(
          _listGame(url),
          throwsA(isA<WebDavListException>().having((error) => error.kind,
              'kind', WebDavListErrorKind.invalidResponse)));
    });
  });

  test('增量清单遇到 response 级 200 无属性文件时 PUT 为零', () async {
    final temp = await Directory.systemTemp.createTemp('webdav_listing_test_');
    final file = File('${temp.path}${Platform.pathSeparator}cover.png');
    await file.writeAsBytes([1]);
    try {
      await _withServer((request) async {
        if (request.method == 'PROPFIND') {
          return _respond(request, 207, '''
<multistatus xmlns="DAV:"><response><href>/images/cover.png</href>
<status>HTTP/1.1 200 OK</status></response></multistatus>''');
        }
        return _respond(request, 201);
      }, (url, requests) async {
        expect(
            await _directService().uploadMissingBackupImages(
                serverUrl: url,
                username: 'test',
                password: 'test',
                assets: [
                  BackupImageAsset(
                      originalPath: file.path,
                      archivePath: 'images/cover.png',
                      filePath: file.path)
                ]),
            isFalse);
        expect(requests.where((method) => method == 'PUT'), isEmpty);
      });
    } finally {
      await temp.delete(recursive: true);
    }
  });

  for (final body in [
    '<multistatus xmlns="DAV:"><response><href>/save.zip</href></response></multistatus>',
    '<multistatus xmlns="DAV:"><response><href>/save.zip</href><propstat><prop/></propstat></response></multistatus>',
  ]) {
    test('只有 href 或缺状态的资源不能静默漏成空', () async {
      await _withServer((request) async => _respond(request, 207, body),
          (url, requests) async {
        await expectLater(
            _listApp(url),
            throwsA(isA<WebDavListException>().having((error) => error.kind,
                'kind', WebDavListErrorKind.invalidResponse)));
      });
    });
  }

  test('非 DAV 命名空间的状态不会伪装成成功列表', () async {
    await _withServer((request) async => _respond(request, 207, '''
<multistatus xmlns="DAV:"><response><href>/save.zip</href>
<propstat xmlns="urn:fake"><prop/><status>HTTP/1.1 200 OK</status></propstat>
</response></multistatus>'''), (url, requests) async {
      await expectLater(
          _listApp(url),
          throwsA(isA<WebDavListException>().having((error) => error.kind,
              'kind', WebDavListErrorKind.invalidResponse)));
    });
  });

  test('单游戏目录 404 是正常空目录，不创建目录', () async {
    await _withServer((request) async => _respond(request, 404),
        (url, requests) async {
      expect(await _listGame(url), isEmpty);
      expect(requests, ['PROPFIND']);
    });
  });

  for (final status in [404, 503]) {
    test('增量图片清单 HTTP $status 时 PUT 为零', () async {
      final temp =
          await Directory.systemTemp.createTemp('webdav_listing_test_');
      final file = File('${temp.path}${Platform.pathSeparator}cover.png');
      await file.writeAsBytes([1]);
      try {
        await _withServer((request) async {
          if (request.method == 'PUT') return _respond(request, 201);
          if (request.method == 'MKCOL') return _respond(request, 201);
          return _respond(request, status);
        }, (url, requests) async {
          expect(
              await _directService().uploadMissingBackupImages(
                  serverUrl: url,
                  username: 'test',
                  password: 'test',
                  assets: [
                    BackupImageAsset(
                        originalPath: file.path,
                        archivePath: 'images/cover.png',
                        filePath: file.path)
                  ]),
              isFalse);
          expect(requests.where((method) => method == 'PUT'), isEmpty);
          expect(requests, ['MKCOL', 'MKCOL', 'PROPFIND']);
        });
      } finally {
        await temp.delete(recursive: true);
      }
    });
  }
}

Future<List<WebDavFile>> _listApp(String url, [Duration? timeout]) =>
    _directService(timeout ?? const Duration(seconds: 20))
        .listBackups(serverUrl: url, username: 'u', password: 'p');

Future<List<String>> _listFolders(String url, [Duration? timeout]) =>
    _directService(timeout ?? const Duration(seconds: 20))
        .listGameFolders(serverUrl: url, username: 'u', password: 'p');

Future<List<WebDavFile>> _listGame(String url, [Duration? timeout]) =>
    _directService(timeout ?? const Duration(seconds: 20)).listGameBackups(
        serverUrl: url, username: 'u', password: 'p', gameFolder: 'sample');

WebdavService _directService([Duration? timeout]) => WebdavService(
      listTimeout: timeout ?? const Duration(seconds: 20),
      clientFactory: ({required autoUncompress}) async => IOClient(
        HttpClient()
          ..autoUncompress = autoUncompress
          ..findProxy = (_) => 'DIRECT',
      ),
    );

Future<void> _withServer(Future<void> Function(HttpRequest request) handler,
    Future<void> Function(String url, List<String> requests) body) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final requests = <String>[];
  server.listen((request) async {
    requests.add(request.method);
    await handler(request);
  });
  try {
    await body('http://127.0.0.1:${server.port}', requests);
  } finally {
    await server.close(force: true);
  }
}

Future<void> _respond(HttpRequest request, int status, [String? body]) async {
  await request.drain<void>();
  request.response.statusCode = status;
  if (body != null) request.response.write(body);
  await request.response.close();
}

String _defaultNsXml(bool folder) => '''
<multistatus xmlns="DAV:"><response>
<href>/hgame_manager_backups/${folder ? 'sample/' : 'save.zip'}</href><propstat><prop>
<getcontentlength>12</getcontentlength></prop><status>HTTP/1.1 200 OK</status>
</propstat></response></multistatus>''';

const _responseErrorXml = '''
<multistatus xmlns="DAV:"><response><href>/save.zip</href>
<status>HTTP/1.1 503 Unavailable</status></response></multistatus>''';

const _propstatErrorXml = '''
<multistatus xmlns="DAV:"><response><href>/save.zip</href>
<propstat><prop/><status>HTTP/1.1 503 Unavailable</status></propstat>
</response></multistatus>''';
