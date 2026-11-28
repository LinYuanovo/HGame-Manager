import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/scan_metadata_cache.dart';
import 'package:path/path.dart' as path;

void main() {
  late Directory temporary;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('hgm_scan_cache_');
  });

  tearDown(() async {
    final resolved = path.normalize(path.absolute(temporary.path));
    if (!path.isWithin(path.normalize(path.absolute(Directory.systemTemp.path)),
            resolved) ||
        !path.basename(resolved).startsWith('hgm_scan_cache_')) {
      throw StateError('临时目录超出测试范围');
    }
    await temporary.delete(recursive: true);
  });

  test('损坏缓存按缺失处理，随后可从有效指纹重建', () async {
    final cache = ScanMetadataCache(temporary.path);
    final file = File(path.join(temporary.path, ScanMetadataCache.fileName));
    await file.writeAsString('{损坏');

    expect(await cache.read(), isEmpty);
    await cache.save({'c:\\library\\game': '4:100:200:30'});
    expect(await cache.read(), {'c:\\library\\game': '4:100:200:30'});
  });

  test('整库恢复清除缓存后，恢复前创建的实例不能回填旧指纹', () async {
    final cacheBeforeRestore = ScanMetadataCache(temporary.path);
    await cacheBeforeRestore.save({'c:\\library\\game': '4:100:200:30'});

    await cacheBeforeRestore.clear();
    await cacheBeforeRestore.save({'c:\\library\\game': '4:100:300:30'});

    expect(await cacheBeforeRestore.read(), isEmpty);
    expect(
      await ScanMetadataCache(temporary.path).read(),
      isEmpty,
    );
    expect(
      await File(path.join(temporary.path, ScanMetadataCache.fileName))
          .exists(),
      isFalse,
    );
  });

  test('保存只携带结构化指纹值', () async {
    final cache = ScanMetadataCache(temporary.path);
    await cache.save({'c:\\library\\game': '4:100:200:30'});

    final file = File(path.join(temporary.path, ScanMetadataCache.fileName));
    final decoded = jsonDecode(await file.readAsString()) as Map;
    expect(decoded.keys, ['c:\\library\\game']);
    expect(decoded.values, ['4:100:200:30']);
  });
}
