import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/utils/proxy_client.dart';

void main() {
  late Directory temporary;
  late _Certificates certificates;

  setUpAll(() async {
    temporary = await Directory.systemTemp.createTemp('hgm_proxy_tls_');
    certificates = await _Certificates.create(temporary);
  });

  tearDownAll(() async {
    final path = Directory(temporary.path).absolute.path;
    final tempPath = Directory.systemTemp.absolute.path;
    expect(path.startsWith(tempPath), isTrue);
    await temporary.delete(recursive: true);
  });

  final proxyCases = [
    _ProxyCase('无代理', 'none'),
    _ProxyCase('系统代理', 'system', usesSystemProxy: true),
    _ProxyCase('自定义代理', 'custom', usesCustomProxy: true),
    _ProxyCase('系统代理未配置时回退', 'system', usesEnvironmentProxy: true),
  ];
  final certificateCases = [
    _CertificateCase('受信任的有效证书', 'valid.pem', 'server.key', true),
    _CertificateCase(
      '自签名证书',
      'self-signed.pem',
      'self-signed.key',
      false,
    ),
    _CertificateCase('过期证书', 'expired.pem', 'server.key', false),
    _CertificateCase('主机名不匹配', 'wrong-host.pem', 'server.key', false),
  ];

  for (final proxyCase in proxyCases) {
    for (final certificateCase in certificateCases) {
      test('${proxyCase.name}：${certificateCase.name}', () async {
        final server = await _startTlsServer(
          certificates,
          certificateCase.certificateName,
          certificateCase.privateKeyName,
        );
        final proxy = await _ConnectProxy.start(server.port);
        var environmentLookupCalled = false;
        try {
          await HttpOverrides.runWithHttpOverrides(() async {
            final client = await createProxyClientForTesting(
              proxyMode: proxyCase.mode,
              proxyUrl: proxyCase.usesCustomProxy ? proxy.address : null,
              systemProxyLookup: () async =>
                  proxyCase.usesSystemProxy ? proxy.address : null,
              environmentProxyFinder: (uri) {
                environmentLookupCalled = true;
                return proxyCase.usesEnvironmentProxy
                    ? 'PROXY ${proxy.address}'
                    : 'DIRECT';
              },
            );
            try {
              final response = await client
                  .get(
                    Uri.https('127.0.0.1:${server.port}', '/'),
                  )
                  .timeout(const Duration(seconds: 5));
              expect(response.statusCode, 200);
              expect(response.body, 'ok');
            } on HandshakeException {
              if (certificateCase.accepted) rethrow;
              return;
            } finally {
              client.close();
            }
            if (!certificateCase.accepted) {
              fail('无效证书必须导致 TLS 握手失败');
            }
          }, _TestHttpOverrides(certificates.caCertificate));
          expect(proxy.tunnelCount, proxyCase.usesProxy ? 1 : 0);
          expect(environmentLookupCalled, proxyCase.usesEnvironmentProxy);
        } finally {
          await proxy.close();
          await server.close(force: true);
        }
      });
    }
  }
}

Future<HttpServer> _startTlsServer(
  _Certificates certificates,
  String certificateName,
  String privateKeyName,
) async {
  final context = SecurityContext()
    ..useCertificateChain('${certificates.directory.path}/$certificateName')
    ..usePrivateKey('${certificates.directory.path}/$privateKeyName');
  final server = await HttpServer.bindSecure(
    InternetAddress.loopbackIPv4,
    0,
    context,
  );
  server.listen((request) async {
    request.response.write('ok');
    await request.response.close();
  });
  return server;
}

class _ProxyCase {
  _ProxyCase(
    this.name,
    this.mode, {
    this.usesSystemProxy = false,
    this.usesCustomProxy = false,
    this.usesEnvironmentProxy = false,
  });

  final String name;
  final String mode;
  final bool usesSystemProxy;
  final bool usesCustomProxy;
  final bool usesEnvironmentProxy;

  bool get usesProxy =>
      usesSystemProxy || usesCustomProxy || usesEnvironmentProxy;
}

class _CertificateCase {
  const _CertificateCase(
    this.name,
    this.certificateName,
    this.privateKeyName,
    this.accepted,
  );

  final String name;
  final String certificateName;
  final String privateKeyName;
  final bool accepted;
}

class _Certificates {
  _Certificates(this.directory, this.caCertificate);

  final Directory directory;
  final String caCertificate;

  static Future<_Certificates> create(Directory directory) async {
    final path = directory.path;
    final caCertificate = '$path/ca.pem';
    final caKey = '$path/ca.key';
    final serverKey = '$path/server.key';
    final serverRequest = '$path/server.csr';
    final expiredRequest = '$path/expired.csr';
    final database = '$path/index.txt';
    final serial = '$path/serial';
    Directory('$path/newcerts').createSync();
    File(database).writeAsStringSync('');
    File(serial).writeAsStringSync('1000');

    await _runOpenSsl([
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      caKey,
      '-out',
      caCertificate,
      '-days',
      '3650',
      '-subj',
      '/CN=HGame Test CA',
      '-addext',
      'basicConstraints=critical,CA:TRUE',
      '-addext',
      'keyUsage=critical,keyCertSign,cRLSign',
    ]);
    await _runOpenSsl([
      'req',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      serverKey,
      '-out',
      serverRequest,
      '-subj',
      '/CN=127.0.0.1',
    ]);
    await _runOpenSsl([
      'req',
      '-new',
      '-key',
      serverKey,
      '-out',
      expiredRequest,
      '-subj',
      '/CN=expired.test',
    ]);
    final normalizedPath = path.replaceAll(r'\', '/');
    final config = '''
[ ca ]
default_ca = CA_default
[ CA_default ]
database = $normalizedPath/index.txt
new_certs_dir = $normalizedPath/newcerts
certificate = $normalizedPath/ca.pem
private_key = $normalizedPath/ca.key
serial = $normalizedPath/serial
default_md = sha256
default_days = 3650
unique_subject = no
policy = policy_any
x509_extensions = server_cert
[ policy_any ]
commonName = supplied
[ server_cert ]
basicConstraints = critical,CA:FALSE
subjectAltName = IP:127.0.0.1
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
[ wrong_host_cert ]
basicConstraints = critical,CA:FALSE
subjectAltName = DNS:wrong.test
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
''';
    File('$path/ca.cnf').writeAsStringSync(config);

    await _signCertificate(
      config: '$path/ca.cnf',
      request: serverRequest,
      output: '$path/valid.pem',
    );
    await _signCertificate(
      config: '$path/ca.cnf',
      request: serverRequest,
      output: '$path/wrong-host.pem',
      extensions: 'wrong_host_cert',
    );
    await _signCertificate(
      config: '$path/ca.cnf',
      request: expiredRequest,
      output: '$path/expired.pem',
      startDate: '200101000000Z',
      endDate: '200102000000Z',
    );
    await _runOpenSsl([
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      '$path/self-signed.key',
      '-out',
      '$path/self-signed.pem',
      '-days',
      '30',
      '-subj',
      '/CN=127.0.0.1',
      '-addext',
      'basicConstraints=critical,CA:FALSE',
      '-addext',
      'subjectAltName=IP:127.0.0.1',
    ]);
    return _Certificates(directory, caCertificate);
  }
}

Future<void> _signCertificate({
  required String config,
  required String request,
  required String output,
  String? extensions,
  String? startDate,
  String? endDate,
}) async {
  await _runOpenSsl([
    'ca',
    '-config',
    config,
    '-in',
    request,
    '-out',
    output,
    if (extensions != null) ...['-extensions', extensions],
    if (startDate != null) ...['-startdate', startDate],
    if (endDate != null) ...['-enddate', endDate],
    '-batch',
  ]);
}

Future<void> _runOpenSsl(List<String> arguments) async {
  final result = await Process.run(
    'openssl',
    arguments,
    runInShell: true,
  );
  if (result.exitCode != 0) {
    throw StateError(
      '本地 TLS 测试证书生成失败（openssl exit=${result.exitCode}）: '
      '${result.stderr}',
    );
  }
}

class _TestHttpOverrides extends HttpOverrides {
  _TestHttpOverrides(this.caCertificate);

  final String caCertificate;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final trustedContext = SecurityContext(withTrustedRoots: true)
      ..setTrustedCertificates(caCertificate);
    return super.createHttpClient(trustedContext)..findProxy = (_) => 'DIRECT';
  }
}

class _ConnectProxy {
  _ConnectProxy(this.server, this.targetPort);

  final ServerSocket server;
  final int targetPort;
  final Set<Socket> _sockets = {};
  int tunnelCount = 0;

  String get address => '${server.address.address}:${server.port}';

  static Future<_ConnectProxy> start(int targetPort) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final proxy = _ConnectProxy(server, targetPort);
    server.listen(proxy._handleConnection);
    return proxy;
  }

  void _handleConnection(Socket downstream) {
    _sockets.add(downstream);
    final requestHeader = <int>[];
    final queuedData = <int>[];
    Socket? upstream;
    var connecting = false;

    downstream.listen(
      (data) {
        if (upstream != null) {
          upstream!.add(data);
          return;
        }
        if (connecting) {
          queuedData.addAll(data);
          return;
        }
        requestHeader.addAll(data);
        final headerEnd = _findHeaderEnd(requestHeader);
        if (headerEnd == -1) return;

        final header = String.fromCharCodes(requestHeader.take(headerEnd));
        if (!header.startsWith('CONNECT ')) {
          downstream.destroy();
          return;
        }
        connecting = true;
        final initialData = requestHeader.skip(headerEnd + 4).toList();
        Socket.connect(InternetAddress.loopbackIPv4, targetPort).then((socket) {
          upstream = socket;
          _sockets.add(socket);
          tunnelCount++;
          downstream.add(
            'HTTP/1.1 200 Connection Established\r\n\r\n'.codeUnits,
          );
          if (initialData.isNotEmpty) socket.add(initialData);
          if (queuedData.isNotEmpty) socket.add(queuedData);
          socket.listen(
            downstream.add,
            onDone: downstream.close,
            onError: (_) => downstream.destroy(),
          );
        }, onError: (_) => downstream.destroy());
      },
      onDone: () {
        upstream?.destroy();
        _sockets.remove(downstream);
      },
      onError: (_) {
        upstream?.destroy();
        downstream.destroy();
      },
    );
  }

  static int _findHeaderEnd(List<int> bytes) {
    for (var i = 0; i <= bytes.length - 4; i++) {
      if (bytes[i] == 13 &&
          bytes[i + 1] == 10 &&
          bytes[i + 2] == 13 &&
          bytes[i + 3] == 10) {
        return i;
      }
    }
    return -1;
  }

  Future<void> close() async {
    await server.close();
    for (final socket in _sockets.toList()) {
      socket.destroy();
    }
  }
}
