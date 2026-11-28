import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:path/path.dart' as path;

void main() {
  late Directory temporary;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('hgm_update_paths_');
  });

  tearDown(() async {
    AppPaths.overrideRootDirForTesting(null);
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  test('只在 Windows 探测现存 exe 目录并清理临时文件', () async {
    final executableDirectory = Directory(path.join(temporary.path, 'program'));
    await executableDirectory.create();
    AppPaths.configureForTesting(
      executableDirectory: executableDirectory.path,
      localAppDataDirectory: path.join(temporary.path, 'local'),
    );

    expect(
      await AppPaths.canWriteExecutableDirectory(),
      Platform.isWindows,
    );
    expect(await executableDirectory.list().toList(), isEmpty);
  });

  test('缺失目录和 UNC 安装目录不允许自动更新', () async {
    AppPaths.configureForTesting(
      executableDirectory: path.join(temporary.path, 'missing'),
      localAppDataDirectory: path.join(temporary.path, 'local'),
    );
    expect(await AppPaths.canWriteExecutableDirectory(), isFalse);

    AppPaths.configureForTesting(
      executableDirectory: r'\\server\share\HGame',
      localAppDataDirectory: path.join(temporary.path, 'local'),
    );
    expect(await AppPaths.canWriteExecutableDirectory(), isFalse);
  });
}
