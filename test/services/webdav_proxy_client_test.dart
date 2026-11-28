import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/backup_image_service.dart';
import 'package:hgame_manager/core/services/webdav_service.dart';
import 'package:hgame_manager/core/utils/proxy_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('PUT 在读取请求体前连接失败时立即返回，不等待无人消费的文件流', () async {
    final temporary = await Directory.systemTemp.createTemp('hgm_put_');
    addTearDown(() => temporary.delete(recursive: true));
    final archive = File('${temporary.path}/backup.zip');
    await archive.writeAsBytes([1, 2, 3]);
    var attempted = false;
    final service = WebdavService(
        clientFactory: ({required autoUncompress}) async =>
            MockClient.streaming((request, body) async {
              if (request.method == 'PUT') {
                attempted = true;
                throw const SocketException('连接不可用');
              }
              await body.drain<void>();
              return http.StreamedResponse(const Stream.empty(), 201);
            }));
    expect(
        await service
            .uploadBackup(
                serverUrl: 'http://dav.test',
                username: '',
                password: '',
                localFilePath: archive.path)
            .timeout(const Duration(seconds: 2)),
        isFalse);
    expect(attempted, isTrue);
  });

  test('持续有进度的上传可超过单次超时，等待响应停滞才报错', () async {
    final temporary = await Directory.systemTemp.createTemp('hgm_slow_put_');
    addTearDown(() => temporary.delete(recursive: true));
    final archive = File('${temporary.path}/backup.zip');
    await archive.writeAsBytes(List.filled(1024 * 1024, 1));
    const idle = Duration(milliseconds: 300);
    var stall = false;
    var received = 0;
    final service = WebdavService(
        transferTimeout: idle,
        clientFactory: ({required autoUncompress}) async =>
            MockClient.streaming((request, body) async {
              if (request.method == 'PUT') {
                await for (final chunk in body) {
                  received += chunk.length;
                  if (!stall)
                    await Future<void>.delayed(
                        const Duration(milliseconds: 40));
                }
                if (stall) await Future<void>.delayed(idle * 2);
              } else {
                await body.drain<void>();
              }
              return http.StreamedResponse(const Stream.empty(), 201);
            }));
    Future<bool> upload() => service.uploadBackup(
        serverUrl: 'http://dav.test',
        username: '',
        password: '',
        localFilePath: archive.path);
    final elapsed = Stopwatch()..start();
    expect(await upload(), isTrue);
    expect(received, await archive.length());
    expect(elapsed.elapsed, greaterThan(idle));
    stall = true;
    expect(await upload(), isFalse);
  });

  test('WebDAV 方法共用代理客户端，PUT 与 gzip GET 保留完整字节', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final temporary =
        await Directory.systemTemp.createTemp('hgm_webdav_proxy_');
    final upload = File('${temporary.path}${Platform.pathSeparator}upload.zip');
    final download =
        File('${temporary.path}${Platform.pathSeparator}download.zip');
    final uploadBytes = List<int>.generate(4097, (index) => index % 251);
    final downloadBytes = List<int>.generate(2051, (index) => index % 239);
    await upload.writeAsBytes(uploadBytes);
    final compressed = gzip.encode(downloadBytes);
    final requests = <_RequestRecord>[];
    final clientModes = <bool>[];

    server.listen((request) async {
      requests.add(_RequestRecord(
        method: request.method,
        uri: request.uri,
        authorization: request.headers.value(HttpHeaders.authorizationHeader),
      ));
      if (request.method == 'PUT') {
        final received = await request.fold<List<int>>(
          <int>[],
          (bytes, chunk) => bytes..addAll(chunk),
        );
        request.response.statusCode = received.length == uploadBytes.length &&
                _sameBytes(received, uploadBytes)
            ? HttpStatus.created
            : HttpStatus.badRequest;
      } else if (request.method == 'PROPFIND') {
        await request.drain<void>();
        request.response.statusCode = 207;
        request.response.headers.contentType =
            ContentType('application', 'xml');
        request.response.write('''
<multistatus xmlns="DAV:"><response>
<href>/hgame_manager_backups/remote.zip</href>
<propstat><prop><getcontentlength>2</getcontentlength></prop>
<status>HTTP/1.1 200 OK</status></propstat>
</response></multistatus>''');
      } else if (request.method == 'GET') {
        await request.drain<void>();
        if (request.uri.host == 'source.test' &&
            request.uri.path.endsWith('/redirect.zip')) {
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            'http://other.test:${server.port}/redirected.zip',
          );
        } else {
          request.response.statusCode = HttpStatus.ok;
          request.response.headers
              .set(HttpHeaders.contentEncodingHeader, 'gzip');
          request.response.contentLength = compressed.length;
          request.response.add(compressed);
        }
      } else if (request.method == 'DELETE') {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.noContent;
      } else if (request.method == 'MKCOL') {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.created;
      } else {
        await request.drain<void>();
        request.response.statusCode = HttpStatus.methodNotAllowed;
      }
      await request.response.close();
    });

    final service = WebdavService(
      clientFactory: ({required autoUncompress}) async {
        clientModes.add(autoUncompress);
        return createProxyClientForTesting(
          proxyMode: 'custom',
          proxyUrl: '${server.address.address}:${server.port}',
          autoUncompress: autoUncompress,
          systemProxyLookup: () async => null,
          environmentProxyFinder: (_) => 'DIRECT',
        );
      },
    );
    final serverUrl = 'http://dav.test:${server.port}';
    const username = 'u';
    const password = 'p';
    final authorization =
        'Basic ${base64Encode(utf8.encode('$username:$password'))}';

    try {
      final listed = await service.listBackups(
        serverUrl: serverUrl,
        username: username,
        password: password,
      );
      expect(listed.single.name, 'remote.zip');
      expect(
          await service.uploadBackup(
            serverUrl: serverUrl,
            username: username,
            password: password,
            localFilePath: upload.path,
          ),
          isTrue);
      expect(
          await service.downloadBackup(
            serverUrl: serverUrl,
            username: username,
            password: password,
            remoteFileName: 'remote.zip',
            localPath: download.path,
          ),
          isTrue);
      expect(await download.readAsBytes(), downloadBytes);
      expect(
          await service.deleteBackup(
            serverUrl: serverUrl,
            username: username,
            password: password,
            remoteFileName: 'remote.zip',
          ),
          isTrue);

      final redirected =
          File('${temporary.path}${Platform.pathSeparator}redirected.zip');
      expect(
          await service.downloadBackup(
            serverUrl: 'http://source.test:${server.port}',
            username: username,
            password: password,
            remoteFileName: 'redirect.zip',
            localPath: redirected.path,
          ),
          isTrue);
      expect(await redirected.readAsBytes(), downloadBytes);

      expect(
          await service.uploadMissingBackupImages(
            serverUrl: serverUrl,
            username: username,
            password: password,
            assets: [
              BackupImageAsset(
                originalPath: 'fixture/image.png',
                archivePath: 'images/image.png',
                filePath: upload.path,
              ),
            ],
          ),
          isTrue);
      final imageResult = await service.downloadBackupImages(
        serverUrl: serverUrl,
        username: username,
        password: password,
        manifest: {'fixture/image.png': 'images/image.png'},
        destinationDir: '${temporary.path}${Platform.pathSeparator}images',
      );
      expect(imageResult, isNotNull);
      expect(
        await File(imageResult!['fixture/image.png']!).readAsBytes(),
        downloadBytes,
      );

      expect(requests.map((request) => request.method), [
        'PROPFIND',
        'MKCOL',
        'PUT',
        'GET',
        'DELETE',
        'GET',
        'GET',
        'MKCOL',
        'MKCOL',
        'PROPFIND',
        'PUT',
        'GET',
      ]);
      expect(requests.every((request) => request.uri.hasScheme), isTrue,
          reason: 'HTTP proxy 应收到绝对目标 URI');
      expect(
          requests
              .take(5)
              .every((request) => request.authorization == authorization),
          isTrue);
      expect(requests[5].authorization, authorization);
      expect(requests[6].uri.host, 'other.test');
      expect(requests[6].authorization, isNull,
          reason: '跨源重定向不能转发 Authorization');
      expect(clientModes, [true, true, false, true, false, true, false]);
    } finally {
      await server.close(force: true);
      await temporary.delete(recursive: true);
    }
  });
}

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

class _RequestRecord {
  const _RequestRecord({
    required this.method,
    required this.uri,
    required this.authorization,
  });

  final String method;
  final Uri uri;
  final String? authorization;
}
