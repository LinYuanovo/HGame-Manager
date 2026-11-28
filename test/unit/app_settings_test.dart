import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/services/app_logger.dart';

void main() {
  test('分享日志过滤凭据、网址认证和查询参数，保留排错信息', () {
    final sanitized = AppLogger.sanitize(
        'GET https://user:{{PASSWORD_6aaw4xse}}@example.test/path?token={{SECRET_s5skjl42}} status=403\n'
        '"Authorization": "Bearer hidden"\n'
        'cookie: session=hidden\n'
        'token={{SECRET_7sqwospt}}\n'
        'trace: DatabaseHelper.open');
    expect(sanitized, contains('https://example.test/path'));
    expect(sanitized, contains('status=403'));
    expect(sanitized, contains('DatabaseHelper.open'));
    expect(sanitized, isNot(contains('hidden')));
    expect(sanitized, isNot(contains('secret@')));
    expect(sanitized, isNot(contains('query')));
  });

  late Directory tempDir;
  late String tempSettingsPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('settings_test_');
    tempSettingsPath = '${tempDir.path}${Platform.pathSeparator}settings.json';
  });

  test('表单写盘失败时保留原设置和即时偏好，排除故障后可整批重试', () async {
    final prefs = await AppSettings.loadFromFileForTest(tempSettingsPath);
    await prefs.commitValues({'form-name': '原值', 'form-enabled': false});
    final file = File(tempSettingsPath);
    final original = await file.readAsBytes();
    final obstruction = await Directory('$tempSettingsPath.tmp').create();
    final marker = await File('${obstruction.path}/keeper').writeAsString('保留');
    await prefs.setBool('instant', true);
    final draft = {'form-name': '新值', 'form-enabled': true};
    await expectLater(
        prefs.commitValues(draft), throwsA(isA<FileSystemException>()));
    expect(await file.readAsBytes(), original);
    expect(prefs.getString('form-name'), '原值');
    expect(prefs.getBool('form-enabled'), false);
    expect(prefs.getBool('instant'), true);
    expect(await marker.readAsString(), '保留');
    await marker.delete();
    await obstruction.delete();
    await prefs.commitValues(draft);
    await prefs.flush();
    final reloaded = await AppSettings.loadFromFileForTest(tempSettingsPath);
    expect(reloaded.getString('form-name'), '新值');
    expect(reloaded.getBool('form-enabled'), true);
    expect(reloaded.getBool('instant'), true);
  });

  test('并发提交和刷新共用写入顺序，修改不同键时不会丢失', () async {
    final prefs = await AppSettings.loadFromFileForTest(tempSettingsPath);
    final first = prefs.commitValues({'first': 1, 'sequence': 1});
    await prefs.setBool('instant', true);
    await Future.wait([
      first,
      prefs.flush(),
      prefs.commitValues({'second': 2, 'sequence': 2})
    ]);
    final reloaded = await AppSettings.loadFromFileForTest(tempSettingsPath);
    expect(reloaded.getInt('first'), 1);
    expect(reloaded.getInt('second'), 2);
    expect(reloaded.getInt('sequence'), 2);
    expect(reloaded.getBool('instant'), true);
  });

  test('加载时清除旧扫描指纹，同时保留普通偏好并避免继续写入设置文件', () async {
    await File(tempSettingsPath).writeAsString(jsonEncode({
      'scan_metadata_fingerprints_v1':
          jsonEncode({'C:\\library\\game': '旧缓存值'}),
      'theme_mode': 'dark',
    }));

    final settings = await AppSettings.loadFromFileForTest(tempSettingsPath);
    await settings.flush();
    final saved =
        jsonDecode(await File(tempSettingsPath).readAsString()) as Map;

    expect(settings.getString('theme_mode'), 'dark');
    expect(saved['theme_mode'], 'dark');
    expect(saved.containsKey('scan_metadata_fingerprints_v1'), isFalse);
    expect(saved.length, 1);
  });

  tearDown(() async {
    if (await Directory(tempDir.path).exists()) {
      await Directory(tempDir.path).delete(recursive: true);
    }
    AppSettings.invalidateCache();
  });

  group('AutoMoveToSorted Setting', () {
    test('旧版字符串与数字分页设置均可读取且持久化值保持原样', () async {
      final settings = await AppSettings.loadFromFileForTest(tempSettingsPath);
      for (final value in ['5', 8]) {
        await settings.setValues({'game_list_items_per_page': value});
        await settings.flush();
        final reloaded =
            await AppSettings.loadFromFileForTest(tempSettingsPath);
        expect(reloaded.get('game_list_items_per_page'), value);
        expect(
            int.tryParse(reloaded.get('game_list_items_per_page').toString()),
            value == '5' ? 5 : 8);
      }
    });

    test('default value should be null (not set)', () async {
      final settings = await AppSettings.loadFromFileForTest(tempSettingsPath);
      final value = settings.getBool(AppSettings.autoMoveToSortedKey);
      expect(value, isNull);
    });

    test('setBool should persist autoMoveToSorted', () async {
      final settings = await AppSettings.loadFromFileForTest(tempSettingsPath);
      await settings.setBool(AppSettings.autoMoveToSortedKey, true);
      await settings.flush();

      AppSettings.invalidateCache();
      final reloaded = await AppSettings.loadFromFileForTest(tempSettingsPath);
      expect(reloaded.getBool(AppSettings.autoMoveToSortedKey), true);
    });

    test('setBool false should persist correctly', () async {
      final settings = await AppSettings.loadFromFileForTest(tempSettingsPath);
      await settings.setBool(AppSettings.autoMoveToSortedKey, false);
      await settings.flush();

      AppSettings.invalidateCache();
      final reloaded = await AppSettings.loadFromFileForTest(tempSettingsPath);
      expect(reloaded.getBool(AppSettings.autoMoveToSortedKey), false);
    });
  });
}
