import 'app_logger.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';
import 'backup_image_service.dart';
import '../utils/app_settings.dart';
import '../utils/proxy_client.dart';

class WebDavFile {
  final String name;
  final int sizeBytes;
  final DateTime? modifiedDate;

  const WebDavFile({
    required this.name,
    required this.sizeBytes,
    this.modifiedDate,
  });

  String get sizeFormatted {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024)
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    if (sizeBytes < 1024 * 1024 * 1024)
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(sizeBytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}

enum WebDavListErrorKind {
  authentication,
  permission,
  unavailable,
  invalidResponse,
  timeout,
  directoryCreation,
}

class WebDavListException implements Exception {
  final WebDavListErrorKind kind;
  final String message;

  const WebDavListException(this.kind, this.message);

  @override
  String toString() => message;
}

class WebdavService {
  static const String _backupFolder = 'hgame_manager_backups';
  final Duration listTimeout;
  final Duration _transferTimeout;
  final Future<http.Client> Function({required bool autoUncompress})
      _clientFactory;

  WebdavService({
    this.listTimeout = const Duration(seconds: 20),
    Duration transferTimeout = const Duration(seconds: 30),
    Future<http.Client> Function({required bool autoUncompress})? clientFactory,
  })  : _transferTimeout = transferTimeout,
        _clientFactory = clientFactory ?? _createProxyClient;

  static Future<http.Client> _createProxyClient(
      {required bool autoUncompress}) async {
    final settings = await AppSettings.load();
    return createProxyClient(
      proxyMode: settings.getString('proxy_mode'),
      proxyUrl: settings.getString('proxy_url'),
      autoUncompress: autoUncompress,
    );
  }

  Future<T> _withClient<T>(
    Future<T> Function(http.Client client) action, {
    bool autoUncompress = true,
  }) async {
    final client = await _clientFactory(autoUncompress: autoUncompress);
    try {
      return await action(client);
    } finally {
      client.close();
    }
  }

  Future<T> _withListClient<T>(Future<T> Function(http.Client) action) async {
    try {
      return await _withClient(action);
    } on TimeoutException {
      throw const WebDavListException(
          WebDavListErrorKind.timeout, '读取云端目录超时，请重试');
    } on WebDavListException {
      rethrow;
    } catch (error) {
      throw _listFailure(error);
    }
  }

  Uri _buildUri(String serverUrl, String path) {
    final base = Uri.parse(serverUrl);
    final segments = path.split('/');
    if (segments.any((segment) => !_isSafeName(segment))) {
      throw const FormatException('WebDAV 路径包含非法文件名');
    }
    return base.replace(pathSegments: [
      ...base.pathSegments.where((segment) => segment.isNotEmpty),
      ...segments,
    ]);
  }

  bool _isSafeName(String name) {
    return name.isNotEmpty &&
        name != '.' &&
        name != '..' &&
        !RegExp(r'[/\\:\x00-\x1f]').hasMatch(name);
  }

  Map<String, String> _authHeaders(String username, String password) {
    final basicAuth =
        'Basic ${base64Encode(utf8.encode('$username:$password'))}';
    return {'Authorization': basicAuth};
  }

  Future<List<WebDavFile>> listBackups({
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    return _withListClient((client) =>
        _listAppBackups(client, serverUrl, username, password, true));
  }

  Future<List<WebDavFile>> _listAppBackups(http.Client client, String serverUrl,
      String username, String password, bool createMissingRoot) async {
    final response =
        await _propfind(client, serverUrl, _backupFolder, username, password);
    if (response.statusCode == 207) return _parseFiles(response.body);
    if (response.statusCode == 404 && createMissingRoot) {
      return _createMissingRoot(client, serverUrl, username, password,
          () => _listAppBackups(client, serverUrl, username, password, false));
    }
    if (response.statusCode == 404) {
      throw const WebDavListException(
          WebDavListErrorKind.directoryCreation, '云端备份目录仍不可读取，请检查权限后重试');
    }
    _throwListStatus(response.statusCode);
  }

  Future<bool> uploadBackup({
    required String serverUrl,
    required String username,
    required String password,
    required String localFilePath,
  }) async {
    try {
      final file = File(localFilePath);
      if (!await file.exists()) {
        AppLogger.instance
            .info('WebDAV', '[WebDAV] Local file not found: $localFilePath');
        return false;
      }

      final fileName = localFilePath.split(Platform.pathSeparator).last;
      final remotePath = '$_backupFolder/$fileName';

      final uploaded = await _withClient((client) async {
        await _createFolder(client, serverUrl, username, password);
        return _uploadFile(
          client: client,
          serverUrl: serverUrl,
          username: username,
          password: password,
          remotePath: remotePath,
          localPath: localFilePath,
        );
      });

      if (uploaded) {
        AppLogger.instance
            .info('WebDAV', '[WebDAV] Backup uploaded: $fileName');
        return true;
      } else {
        AppLogger.instance.info('WebDAV', '[WebDAV] 备份上传失败: $fileName');
        return false;
      }
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('WebDAV', '[WebDAV] uploadBackup error: $e', e, stackTrace);
      return false;
    }
  }

  Future<bool> uploadMissingBackupImages({
    required String serverUrl,
    required String username,
    required String password,
    required List<BackupImageAsset> assets,
  }) async {
    if (assets.isEmpty) return true;

    try {
      return await _withClient((client) async {
        await _createFolder(client, serverUrl, username, password);
        await _createFolderAtPath(
          client,
          serverUrl,
          username,
          password,
          '$_backupFolder/images',
        );
        final existing = await _listBackupImageNames(
          client,
          serverUrl,
          username,
          password,
        );
        final missing = assets
            .where((asset) =>
                !existing.contains(asset.archivePath.split('/').last))
            .toList();
        if (missing.isEmpty) return true;

        var nextIndex = 0;
        Future<bool> uploadWorker() async {
          while (nextIndex < missing.length) {
            final asset = missing[nextIndex++];
            final uploaded = await _uploadFile(
              client: client,
              serverUrl: serverUrl,
              username: username,
              password: password,
              remotePath: '$_backupFolder/${asset.archivePath}',
              localPath: asset.filePath,
            );
            if (!uploaded) return false;
          }
          return true;
        }

        final workerCount = missing.length < 3 ? missing.length : 3;
        final results = await Future.wait(
          List.generate(workerCount, (_) => uploadWorker()),
        );
        return results.every((result) => result);
      });
    } catch (e, stackTrace) {
      AppLogger.instance.error('WebDAV',
          '[WebDAV] uploadMissingBackupImages error: $e', e, stackTrace);
      return false;
    }
  }

  Future<Map<String, String>?> downloadBackupImages({
    required String serverUrl,
    required String username,
    required String password,
    required Map<String, String> manifest,
    required String destinationDir,
  }) async {
    if (manifest.isEmpty) return {};

    try {
      if (manifest.values.any((value) {
        final segments = value.split('/');
        return segments.length != 2 ||
            segments.first != 'images' ||
            !_isSafeName(segments.last);
      })) {
        throw const FormatException('图片清单包含非法路径');
      }
      final destination = Directory(destinationDir);
      if (!await destination.exists()) {
        await destination.create(recursive: true);
      }

      final remotePaths = manifest.values.toSet().toList();
      final localPaths = <String, String>{};
      var nextIndex = 0;
      var failed = false;

      return await _withClient<Map<String, String>?>((client) async {
        Future<void> downloadWorker() async {
          while (!failed && nextIndex < remotePaths.length) {
            final remotePath = remotePaths[nextIndex++];
            final fileName = remotePath.split('/').last;
            final localPath =
                '${destination.path}${Platform.pathSeparator}$fileName';
            final localFile = File(localPath);
            if (!await localFile.exists()) {
              final downloaded = await _downloadFile(
                client: client,
                serverUrl: serverUrl,
                username: username,
                password: password,
                remotePath: '$_backupFolder/$remotePath',
                localPath: localPath,
              );
              if (!downloaded) {
                failed = true;
                return;
              }
            }
            localPaths[remotePath] = localPath;
          }
        }

        final workerCount = remotePaths.length < 3 ? remotePaths.length : 3;
        await Future.wait(List.generate(workerCount, (_) => downloadWorker()));
        if (failed) return null;

        return {
          for (final entry in manifest.entries)
            if (localPaths[entry.value] != null)
              entry.key: localPaths[entry.value]!,
        };
      }, autoUncompress: false);
    } catch (e, stackTrace) {
      AppLogger.instance.error(
          'WebDAV', '[WebDAV] downloadBackupImages error: $e', e, stackTrace);
      return null;
    }
  }

  Future<Set<String>> _listBackupImageNames(
    http.Client client,
    String serverUrl,
    String username,
    String password,
  ) async {
    final response = await _propfind(
        client, serverUrl, '$_backupFolder/images', username, password);
    if (response.statusCode == 207) {
      return _parseFiles(response.body).map((file) => file.name).toSet();
    }
    _throwListStatus(response.statusCode);
  }

  Future<bool> _uploadFile({
    required http.Client client,
    required String serverUrl,
    required String username,
    required String password,
    required String remotePath,
    required String localPath,
  }) async {
    final file = File(localPath);
    final timeout = Completer<http.StreamedResponse>();
    Timer? timer;
    void markProgress() {
      if (timeout.isCompleted) return;
      timer?.cancel();
      timer = Timer(_transferTimeout,
          () => timeout.completeError(TimeoutException('WebDAV 上传超时')));
    }

    final request = _FileUploadRequest(
        _buildUri(serverUrl, remotePath), file, markProgress);
    request.headers.addAll({
      ..._authHeaders(username, password),
      'Content-Type': 'application/octet-stream',
    });
    request.contentLength = await file.length();
    final http.StreamedResponse response;
    markProgress();
    try {
      response = await Future.any([client.send(request), timeout.future]);
    } finally {
      timer?.cancel();
    }
    await response.stream.timeout(_transferTimeout).drain<void>();
    AppLogger.instance.info('WebDAV',
        'PUT ${_buildUri(serverUrl, remotePath)} status=${response.statusCode}, bytes=${request.contentLength}');
    return response.statusCode == 200 ||
        response.statusCode == 201 ||
        response.statusCode == 204;
  }

  Future<bool> _downloadFile({
    required http.Client client,
    required String serverUrl,
    required String username,
    required String password,
    required String remotePath,
    required String localPath,
  }) async {
    Directory? staging;
    try {
      final request = http.Request('GET', _buildUri(serverUrl, remotePath));
      request.headers.addAll(_authHeaders(username, password));
      final response = await client.send(request).timeout(_transferTimeout);
      if (response.statusCode != 200) return false;
      final destination = File(localPath);
      await destination.parent.create(recursive: true);
      staging = await destination.parent.createTemp('.webdav-');
      final pending = File('${staging.path}${Platform.pathSeparator}download');
      var receivedBytes = 0;
      final received = response.stream.timeout(_transferTimeout).map((chunk) {
        receivedBytes += chunk.length;
        return chunk;
      });
      final content = response.headers[HttpHeaders.contentEncodingHeader]
                  ?.trim()
                  .toLowerCase() ==
              'gzip'
          ? received.transform(gzip.decoder)
          : received;
      await content.pipe(pending.openWrite());
      if (response.contentLength != null &&
          response.contentLength != receivedBytes) {
        throw const FormatException('WebDAV 下载不完整');
      }
      await pending.rename(localPath);
      return true;
    } finally {
      if (staging != null) await staging.delete(recursive: true);
    }
  }

  Future<bool> downloadBackup({
    required String serverUrl,
    required String username,
    required String password,
    required String remoteFileName,
    required String localPath,
  }) async {
    try {
      if (!_isSafeName(remoteFileName)) return false;
      return await _withClient(
        (client) => _downloadFile(
          client: client,
          serverUrl: serverUrl,
          username: username,
          password: password,
          remotePath: '$_backupFolder/$remoteFileName',
          localPath: localPath,
        ),
        autoUncompress: false,
      );
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('WebDAV', '[WebDAV] downloadBackup error: $e', e, stackTrace);
      return false;
    }
  }

  Future<bool> deleteBackup({
    required String serverUrl,
    required String username,
    required String password,
    required String remoteFileName,
  }) async {
    try {
      final uri = _buildUri(serverUrl, '$_backupFolder/$remoteFileName');
      final response = await _withClient((client) => client
          .delete(
            uri,
            headers: _authHeaders(username, password),
          )
          .timeout(_transferTimeout));

      if (response.statusCode == 200 || response.statusCode == 204) {
        AppLogger.instance.info('WebDAV', '[WebDAV] Deleted: $remoteFileName');
        return true;
      } else {
        AppLogger.instance
            .info('WebDAV', '[WebDAV] Delete failed: ${response.statusCode}');
        return false;
      }
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('WebDAV', '[WebDAV] deleteBackup error: $e', e, stackTrace);
      return false;
    }
  }

  /// 将游戏标题转换为安全的文件夹名（替换特殊字符为下划线）
  static String sanitizeGameTitle(String title) {
    return title.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
  }

  /// 列出 hgame_manager_backups/ 下的游戏文件夹
  Future<List<String>> listGameFolders({
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    return _withListClient(
        (client) => _listFolders(client, serverUrl, username, password, true));
  }

  Future<List<String>> _listFolders(http.Client client, String serverUrl,
      String username, String password, bool createMissingRoot) async {
    final response =
        await _propfind(client, serverUrl, _backupFolder, username, password);
    if (response.statusCode == 207) return _parseFolders(response.body);
    if (response.statusCode == 404 && createMissingRoot) {
      return _createMissingRoot(client, serverUrl, username, password,
          () => _listFolders(client, serverUrl, username, password, false));
    }
    if (response.statusCode == 404) {
      throw const WebDavListException(
          WebDavListErrorKind.directoryCreation, '云端备份目录仍不可读取，请检查权限后重试');
    }
    _throwListStatus(response.statusCode);
  }

  /// 列出 WebDAV 上指定游戏文件夹中的备份文件
  Future<List<WebDavFile>> listGameBackups({
    required String serverUrl,
    required String username,
    required String password,
    required String gameFolder,
  }) async {
    final sanitizedFolder = sanitizeGameTitle(gameFolder);
    return _withListClient((client) async {
      final response = await _propfind(client, serverUrl,
          '$_backupFolder/$sanitizedFolder', username, password);
      if (response.statusCode == 207) return _parseFiles(response.body);
      if (response.statusCode == 404) return <WebDavFile>[];
      _throwListStatus(response.statusCode);
    });
  }

  /// 上传备份文件到 WebDAV 上的游戏文件夹
  Future<bool> uploadGameBackup({
    required String serverUrl,
    required String username,
    required String password,
    required String gameFolder,
    required String localFilePath,
  }) async {
    try {
      final file = File(localFilePath);
      if (!await file.exists()) {
        AppLogger.instance.info('WebDAV', '[WebDAV] 本地文件不存在: $localFilePath');
        return false;
      }

      final sanitizedFolder = sanitizeGameTitle(gameFolder);
      final fileName = localFilePath.split(Platform.pathSeparator).last;
      final remotePath = '$_backupFolder/$sanitizedFolder/$fileName';

      final uploaded = await _withClient((client) async {
        await _createSubFolder(
            client, serverUrl, username, password, sanitizedFolder);
        return _uploadFile(
          client: client,
          serverUrl: serverUrl,
          username: username,
          password: password,
          remotePath: remotePath,
          localPath: localFilePath,
        );
      });

      if (uploaded) {
        AppLogger.instance
            .info('WebDAV', '[WebDAV] 游戏备份已上传: $fileName -> $sanitizedFolder');
        return true;
      } else {
        AppLogger.instance.info('WebDAV', '[WebDAV] 备份上传失败: $fileName');
        return false;
      }
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('WebDAV', '[WebDAV] uploadGameBackup 错误: $e', e, stackTrace);
      return false;
    }
  }

  /// 从 WebDAV 下载游戏备份
  Future<bool> downloadGameBackup({
    required String serverUrl,
    required String username,
    required String password,
    required String gameFolder,
    required String remoteFileName,
    required String localPath,
  }) async {
    try {
      final sanitizedFolder = sanitizeGameTitle(gameFolder);
      if (!_isSafeName(remoteFileName)) return false;
      return await _withClient(
        (client) => _downloadFile(
          client: client,
          serverUrl: serverUrl,
          username: username,
          password: password,
          remotePath: '$_backupFolder/$sanitizedFolder/$remoteFileName',
          localPath: localPath,
        ),
        autoUncompress: false,
      );
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('WebDAV', '[WebDAV] downloadGameBackup 错误: $e', e, stackTrace);
      return false;
    }
  }

  /// 从 WebDAV 删除游戏备份
  Future<bool> deleteGameBackup({
    required String serverUrl,
    required String username,
    required String password,
    required String gameFolder,
    required String remoteFileName,
  }) async {
    try {
      final sanitizedFolder = sanitizeGameTitle(gameFolder);
      final uri = _buildUri(
          serverUrl, '$_backupFolder/$sanitizedFolder/$remoteFileName');
      final response = await _withClient((client) => client
          .delete(
            uri,
            headers: _authHeaders(username, password),
          )
          .timeout(_transferTimeout));

      if (response.statusCode == 200 || response.statusCode == 204) {
        AppLogger.instance.info('WebDAV', '[WebDAV] 游戏备份已删除: $remoteFileName');
        return true;
      } else {
        AppLogger.instance
            .info('WebDAV', '[WebDAV] 删除失败: ${response.statusCode}');
        return false;
      }
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('WebDAV', '[WebDAV] deleteGameBackup 错误: $e', e, stackTrace);
      return false;
    }
  }

  /// 在 hgame_manager_backups/ 下创建子文件夹
  Future<void> _createSubFolder(http.Client client, String serverUrl,
      String username, String password, String folderName) async {
    try {
      // 确保父目录存在
      await _createFolder(client, serverUrl, username, password);

      final uri = _buildUri(serverUrl, '$_backupFolder/$folderName');
      final request = http.Request('MKCOL', uri);
      request.headers.addAll(_authHeaders(username, password));
      final response = await client.send(request).timeout(_transferTimeout);
      await response.stream.drain<void>().timeout(_transferTimeout);
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('WebDAV', '[WebDAV] _createSubFolder 错误: $e', e, stackTrace);
    }
  }

  /// 从 PROPFIND 响应中解析文件夹名（仅目录）
  List<String> _parseFolders(String xmlBody) {
    final folders = <String>[];
    final responses = _validResponses(xmlBody);
    for (final response in responses) {
      final href = Uri.decodeComponent(_childText(response, 'href')!);
      if (!_isCollection(_successProperties(response), href)) continue;
      final segments = href.split('/').where((s) => s.isNotEmpty).toList();
      if (segments.length < 2 || segments.last == _backupFolder) continue;
      if (_isSafeName(segments.last)) folders.add(segments.last);
    }
    return folders;
  }

  /// 模糊匹配游戏标题与云端文件夹名
  /// 返回最佳匹配的文件夹名，无匹配返回 null
  static String? fuzzyMatchGameFolder(
      String gameTitle, List<String> cloudFolders) {
    if (cloudFolders.isEmpty || gameTitle.isEmpty) return null;

    final normalizedTitle = gameTitle.toLowerCase().trim();
    String? bestMatch;
    double bestScore = 0;

    for (final folder in cloudFolders) {
      final normalizedFolder = folder.toLowerCase().trim();
      double score = 0;

      // 完全匹配
      if (normalizedTitle == normalizedFolder) {
        return folder;
      }

      // 标题包含文件夹名 或 文件夹名包含标题
      if (normalizedTitle.contains(normalizedFolder)) {
        score = 0.8 + (normalizedFolder.length / normalizedTitle.length) * 0.2;
      } else if (normalizedFolder.contains(normalizedTitle)) {
        score = 0.7 + (normalizedTitle.length / normalizedFolder.length) * 0.3;
      } else {
        // 基于词元的匹配
        final titleTokens = normalizedTitle.split(RegExp(r'[\s_\-]+'));
        final folderTokens = normalizedFolder.split(RegExp(r'[\s_\-]+'));
        int matchCount = 0;
        for (final token in titleTokens) {
          if (token.length < 2) continue;
          for (final fToken in folderTokens) {
            if (fToken.contains(token) || token.contains(fToken)) {
              matchCount++;
              break;
            }
          }
        }
        final totalTokens = titleTokens.where((t) => t.length >= 2).length;
        if (totalTokens > 0) {
          score = (matchCount / totalTokens) * 0.6;
        }
      }

      if (score > bestScore && score >= 0.5) {
        bestScore = score;
        bestMatch = folder;
      }
    }

    return bestMatch;
  }

  Future<String?> importBackup({
    required String serverUrl,
    required String username,
    required String password,
    required String remoteFileName,
    required String localDbPath,
  }) async {
    try {
      final tempPath = '$localDbPath.restored';
      final success = await downloadBackup(
        serverUrl: serverUrl,
        username: username,
        password: password,
        remoteFileName: remoteFileName,
        localPath: tempPath,
      );

      if (success) {
        final tempFile = File(tempPath);
        if (await tempFile.exists()) {
          AppLogger.instance
              .info('WebDAV', '[WebDAV] Downloaded backup to: $tempPath');
          return tempPath;
        }
      }
      return null;
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('WebDAV', '[WebDAV] importBackup error: $e', e, stackTrace);
      return null;
    }
  }

  Future<void> _createFolder(http.Client client, String serverUrl,
      String username, String password) async {
    await _createFolderAtPath(
      client,
      serverUrl,
      username,
      password,
      _backupFolder,
    );
  }

  Future<void> _createFolderAtPath(
    http.Client client,
    String serverUrl,
    String username,
    String password,
    String remotePath,
  ) async {
    try {
      final uri = _buildUri(serverUrl, remotePath);
      final request = http.Request('MKCOL', uri);
      request.headers.addAll(_authHeaders(username, password));
      final response = await client.send(request).timeout(_transferTimeout);
      await response.stream.drain<void>().timeout(_transferTimeout);
      AppLogger.instance
          .info('WebDAV', '[WebDAV] MKCOL status: ${response.statusCode}');
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('WebDAV', '[WebDAV] _createFolder error: $e', e, stackTrace);
    }
  }

  Future<http.Response> _propfind(http.Client client, String serverUrl,
      String remotePath, String username, String password) async {
    try {
      final request =
          http.Request('PROPFIND', _buildUri(serverUrl, remotePath));
      request.headers.addAll({
        ..._authHeaders(username, password),
        'Depth': '1',
      });
      final response = await client.send(request).timeout(listTimeout);
      return await http.Response.fromStream(response).timeout(listTimeout);
    } on TimeoutException {
      throw const WebDavListException(
          WebDavListErrorKind.timeout, '读取云端目录超时，请重试');
    } on WebDavListException {
      rethrow;
    } catch (e) {
      throw _listFailure(e);
    }
  }

  Never _throwListStatus(int statusCode) {
    if (statusCode == 401) {
      throw const WebDavListException(
          WebDavListErrorKind.authentication, '身份验证失败，请检查 WebDAV 账号');
    }
    if (statusCode == 403) {
      throw const WebDavListException(
          WebDavListErrorKind.permission, '没有读取云端目录的权限');
    }
    throw const WebDavListException(
        WebDavListErrorKind.unavailable, '云端服务暂时不可用，请稍后重试');
  }

  WebDavListException _listFailure(Object error) {
    AppLogger.instance.error('WebDAV', '读取云端目录失败：${error.runtimeType}');
    return const WebDavListException(
        WebDavListErrorKind.unavailable, '读取云端目录失败，请检查网络后重试');
  }

  Future<List<T>> _createMissingRoot<T>(
      http.Client client,
      String serverUrl,
      String username,
      String password,
      Future<List<T>> Function() retry) async {
    final uri = _buildUri(serverUrl, _backupFolder);
    final request = http.Request('MKCOL', uri);
    request.headers.addAll(_authHeaders(username, password));
    final response = await client.send(request).timeout(listTimeout);
    await response.stream.drain<void>().timeout(listTimeout);
    if (response.statusCode == 201) return [];
    if (response.statusCode == 405) return retry();
    throw const WebDavListException(
        WebDavListErrorKind.directoryCreation, '云端备份目录创建失败，请检查权限后重试');
  }

  List<XmlElement> _validResponses(String xmlBody) {
    try {
      final document = XmlDocument.parse(xmlBody);
      if (document.rootElement.name.local != 'multistatus' ||
          document.rootElement.name.namespaceUri != 'DAV:') {
        throw const FormatException();
      }
      if (document.rootElement.childElements.any((element) =>
          element.name.local == 'response' &&
          element.name.namespaceUri != 'DAV:')) {
        throw const FormatException();
      }
      final responses = document.rootElement.childElements.where((element) =>
          element.name.local == 'response' &&
          element.name.namespaceUri == 'DAV:');
      for (final response in responses) {
        final href = _childText(response, 'href');
        final responseStatus = _childText(response, 'status');
        if (href == null ||
            (responseStatus != null && !_successStatus(responseStatus))) {
          throw const FormatException();
        }
        final propstats = response.childElements.where((element) =>
            element.name.local == 'propstat' &&
            element.name.namespaceUri == 'DAV:');
        for (final propstat in propstats) {
          final status = _childText(propstat, 'status');
          if (status == null ||
              !_validStatus(status) ||
              _childElement(propstat, 'prop') == null) {
            throw const FormatException();
          }
        }
        if (responseStatus == null &&
            !propstats.any(
                (propstat) => _successStatus(_childText(propstat, 'status')))) {
          throw const FormatException();
        }
      }
      return responses.toList();
    } on WebDavListException {
      rethrow;
    } catch (_) {
      throw const WebDavListException(
          WebDavListErrorKind.invalidResponse, '云端目录响应无效，请稍后重试');
    }
  }

  List<WebDavFile> _parseFiles(String xmlBody) {
    final files = <WebDavFile>[];
    for (final response in _validResponses(xmlBody)) {
      final href = Uri.decodeComponent(_childText(response, 'href')!);
      final properties = _successProperties(response);
      if (_isCollection(properties, href)) continue;
      final name = href.split('/').last;
      if (!_isSafeName(name)) continue;
      if (properties.isEmpty) {
        throw const WebDavListException(
            WebDavListErrorKind.invalidResponse, '云端文件缺少可读取的属性，请重新读取目录');
      }
      final size =
          int.tryParse(properties['getcontentlength']?.innerText ?? '') ?? 0;
      final date =
          DateTime.tryParse(properties['getlastmodified']?.innerText ?? '') ??
              _parseDateFromFileName(name);
      files.add(WebDavFile(name: name, sizeBytes: size, modifiedDate: date));
    }

    files.sort((a, b) {
      final da = a.modifiedDate ?? DateTime(2000);
      final db = b.modifiedDate ?? DateTime(2000);
      return db.compareTo(da);
    });

    return files;
  }

  String? _childText(XmlElement parent, String localName) {
    return _childElement(parent, localName)?.innerText;
  }

  Map<String, XmlElement> _successProperties(XmlElement response) {
    final merged = <String, XmlElement>{};
    for (final propstat in response.childElements.where((element) =>
        element.name.local == 'propstat' &&
        element.name.namespaceUri == 'DAV:' &&
        _successStatus(_childText(element, 'status')))) {
      final prop = _childElement(propstat, 'prop');
      if (prop == null) continue;
      for (final property in prop.childElements) {
        if (property.name.namespaceUri == 'DAV:') {
          merged.putIfAbsent(property.name.local, () => property);
        }
      }
    }
    return merged;
  }

  bool _isCollection(Map<String, XmlElement> properties, String href) {
    if (href.endsWith('/')) return true;
    final resourceType = properties['resourcetype'];
    return resourceType?.childElements.any((element) =>
            element.name.local == 'collection' &&
            element.name.namespaceUri == 'DAV:') ??
        false;
  }

  XmlElement? _childElement(XmlElement parent, String localName) {
    for (final child in parent.childElements) {
      if (child.name.local == localName && child.name.namespaceUri == 'DAV:') {
        return child;
      }
    }
    return null;
  }

  bool _successStatus(String? status) {
    if (status == null) return false;
    final parts = status.trim().split(RegExp(r'\s+'));
    if (parts.length < 2 || !parts.first.startsWith('HTTP/')) return false;
    final code = int.tryParse(parts[1]);
    return code != null && code >= 200 && code < 300;
  }

  bool _validStatus(String status) =>
      RegExp(r'^HTTP/\d(?:\.\d)?\s+[1-5]\d\d(?:\s|$)').hasMatch(status.trim());

  static DateTime? _parseDateFromFileName(String name) {
    final newMatch = RegExp(r'hgame_manager_(\d{14})\.zip').firstMatch(name);
    if (newMatch != null) {
      final s = newMatch.group(1)!;
      return DateTime.tryParse(
          '${s.substring(0, 4)}-${s.substring(4, 6)}-${s.substring(6, 8)} ${s.substring(8, 10)}:${s.substring(10, 12)}:${s.substring(12, 14)}');
    }
    final oldMatch = RegExp(r'hgame_manager_(\d{13,})\.db').firstMatch(name);
    if (oldMatch != null) {
      final ms = int.tryParse(oldMatch.group(1)!);
      if (ms != null) {
        return DateTime.fromMillisecondsSinceEpoch(ms);
      }
    }
    return null;
  }
}

class _FileUploadRequest extends http.BaseRequest {
  final File file;
  final void Function() markProgress;

  _FileUploadRequest(Uri uri, this.file, this.markProgress) : super('PUT', uri);

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(file.openRead().map((chunk) {
      markProgress();
      return chunk;
    }));
  }
}
