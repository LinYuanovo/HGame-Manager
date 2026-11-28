import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:path/path.dart' as path;

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('hgm_app_paths_');
  });

  tearDown(() async {
    AppPaths.overrideRootDirForTesting(null);
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('便携目录选择标记使用相对路径，随目录搬迁继续指向原游戏库', () async {
    final oldInstall = Directory(path.join(temp.path, 'old'));
    final oldRoot =
        await Directory(path.join(oldInstall.path, 'hgame_manager_data'))
            .create(recursive: true);
    AppPaths.configureForTesting(
      executableDirectory: oldInstall.path,
      localAppDataDirectory: path.join(temp.path, 'local'),
    );
    expect(await AppPaths.rootDir, oldRoot.path);
    await File(path.join(oldRoot.path, 'settings.json')).writeAsString('saved');

    final newInstall = Directory(path.join(temp.path, 'moved'));
    await oldInstall.rename(newInstall.path);
    AppPaths.configureForTesting(
      executableDirectory: newInstall.path,
      localAppDataDirectory: path.join(temp.path, 'local'),
    );
    expect(await AppPaths.rootDir,
        path.join(newInstall.path, 'hgame_manager_data'));
    expect(
        await File(path.join(await AppPaths.rootDir, 'settings.json'))
            .readAsString(),
        'saved');
  });

  test('两份库冲突时不会猜选；明确选择后锁定到所选目录', () async {
    final install = path.join(temp.path, 'program');
    final portable = path.join(install, 'hgame_manager_data');
    final user =
        path.join(temp.path, 'local', 'HGame-Manager', 'hgame_manager_data');
    await Directory(portable).create(recursive: true);
    await Directory(user).create(recursive: true);
    await File(path.join(portable, 'settings.json'))
        .writeAsString(jsonEncode({'library_path': 'portable'}));
    await File(path.join(user, 'settings.json'))
        .writeAsString(jsonEncode({'library_path': 'user'}));
    AppPaths.configureForTesting(
      executableDirectory: install,
      localAppDataDirectory: path.join(temp.path, 'local'),
    );

    late AppDataRootConflictException conflict;
    try {
      await AppPaths.rootDir;
      fail('双库不得自动选择');
    } on AppDataRootConflictException catch (error) {
      conflict = error;
    }
    expect(conflict.portableRoot, portable);
    expect(conflict.userRoot, user);
    await AppPaths.selectRootAfterConflict(user);
    expect(await AppPaths.rootDir, user);
  });

  test('其他安装留下的用户库不会被新安装静默打开', () async {
    final local = path.join(temp.path, 'local');
    final firstInstall = path.join(temp.path, 'first');
    final firstPortable =
        Directory(path.join(firstInstall, 'hgame_manager_data'));
    final user =
        Directory(path.join(local, 'HGame-Manager', 'hgame_manager_data'));
    await firstPortable.create(recursive: true);
    await user.create(recursive: true);
    await File(path.join(firstPortable.path, 'settings.json'))
        .writeAsString('{}');
    await File(path.join(user.path, 'settings.json'))
        .writeAsString('{"library_path":"owned"}');
    AppPaths.configureForTesting(
        executableDirectory: firstInstall, localAppDataDirectory: local);
    await expectLater(
        AppPaths.rootDir, throwsA(isA<AppDataRootConflictException>()));
    await AppPaths.selectRootAfterConflict(user.path);
    expect(await AppPaths.rootDir, user.path);

    AppPaths.configureForTesting(
      executableDirectory: path.join(temp.path, 'second'),
      localAppDataDirectory: local,
    );
    await expectLater(
        AppPaths.rootDir, throwsA(isA<AppDataRootConflictException>()));
  });
}
