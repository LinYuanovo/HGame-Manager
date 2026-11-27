import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:path/path.dart' as path;

Future<void> loadSettings({
  List<String> libraries = const [],
  Map<String, String> sorted = const {},
  Map<String, String> cleared = const {},
}) async {
  final tempDir = await Directory.systemTemp.createTemp('game_path_settings_');
  addTearDown(() async {
    AppSettings.invalidateCache();
    await tempDir.delete(recursive: true);
  });
  final settings = File(path.join(tempDir.path, 'settings.json'));
  await settings.writeAsString(jsonEncode({
    'library_path': jsonEncode(libraries),
    'sorted_paths': jsonEncode(sorted),
    'cleared_paths': jsonEncode(cleared),
  }));
  await AppSettings.loadFromFileForTest(settings.path);
}

void main() {
  test('从两座库和分离的整理、通关目录匹配各自配置', () async {
    await loadSettings(
      libraries: [r'C:\LibraryA', r'C:\LibraryB'],
      sorted: {r'C:\LibraryA': r'D:\SortedA', r'C:\LibraryB': r'D:\SortedB'},
      cleared: {
        'c:/libraryb/': r'E:\FinishedB',
        r'C:\LibraryA': r'E:\FinishedA'
      },
    );

    for (final library in ['A', 'B']) {
      final sources = [
        'C:/Library$library/Demo',
        'd:/sorted$library/Series/Demo',
        'E:/Finished$library/Demo',
      ];
      for (final source in sources) {
        expect(await AppSettings.getSortedPathForGame(source),
            'D:\\Sorted$library');
        expect(await AppSettings.getClearedPathForGame(source),
            'E:\\Finished$library');
      }
    }
  });

  test('所属库未配置目标时不借用别的库，包括嵌套的未配置库', () async {
    await loadSettings(
      libraries: [r'C:\Games', r'C:\Games\Separate', r'C:\Single'],
      sorted: {r'C:\Games': r'D:\Sorted'},
      cleared: {r'C:\Games': r'E:\Finished', r'C:\Single': r'E:\Single'},
    );

    expect(await AppSettings.getSortedPathForGame(r'E:\Single\Demo'), isEmpty);
    expect(await AppSettings.getSortedPathForGame(r'C:\Games\Separate\Demo'),
        isEmpty);
    expect(await AppSettings.getClearedPathForGame(r'C:\Games\Separate\Demo'),
        isEmpty);
  });

  test('只接受完整目录段，不匹配名称前缀相同的同级目录', () async {
    await loadSettings(
      sorted: {r'C:\Games': r'D:\Sorted'},
      cleared: {r'C:\Games': r'E:\Finished'},
    );

    for (final source in [
      r'C:\GamesExtra\Demo',
      r'D:\SortedExtra\Demo',
      r'E:\FinishedExtra\Demo',
    ]) {
      expect(await AppSettings.getSortedPathForGame(source), isEmpty);
      expect(await AppSettings.getClearedPathForGame(source), isEmpty);
    }
  });

  test('共用整理目录时只返回相同目标，不能猜测通关目录', () async {
    await loadSettings(
      sorted: {r'C:\LibraryA': r'D:\Sorted', r'C:\LibraryB': 'd:/sorted/'},
      cleared: {
        r'C:\LibraryA': r'E:\FinishedA',
        r'C:\LibraryB': r'E:\FinishedB'
      },
    );

    expect(await AppSettings.getSortedPathForGame(r'D:\Sorted\Demo'),
        r'D:\Sorted');
    expect(await AppSettings.getClearedPathForGame(r'D:\Sorted\Demo'), isEmpty);
  });

  test('共用通关目录且一座库未配置整理目录时不猜测恢复位置', () async {
    await loadSettings(
      sorted: {r'C:\LibraryA': r'D:\Sorted'},
      cleared: {r'C:\LibraryA': r'E:\Finished', r'C:\LibraryB': r'E:\Finished'},
    );

    expect(await AppSettings.getClearedPathForGame(r'E:\Finished\Demo'),
        r'E:\Finished');
    expect(
        await AppSettings.getSortedPathForGame(r'E:\Finished\Demo'), isEmpty);
  });

  test('目标落入另一座库时，源库和目标候选冲突则返回空', () async {
    await loadSettings(
      libraries: [r'C:\LibraryA', r'D:\LibraryB'],
      sorted: {
        r'C:\LibraryA': r'D:\LibraryB\Sorted',
        r'D:\LibraryB': r'F:\SortedB',
      },
      cleared: {
        r'C:\LibraryA': r'E:\ClearedA',
        r'D:\LibraryB': r'G:\ClearedB',
      },
    );

    expect(await AppSettings.getSortedPathForGame(r'D:\LibraryB\Sorted\Demo'),
        isEmpty);
    expect(await AppSettings.getClearedPathForGame(r'D:\LibraryB\Sorted\Demo'),
        isEmpty);
  });

  test('跨字段目标相同或嵌套且反查值冲突时返回空', () async {
    await loadSettings(
      sorted: {
        r'C:\LibraryA': r'D:\SortedA',
        r'D:\Nested\LibraryB': r'E:\Shared',
      },
      cleared: {
        r'C:\LibraryA': r'E:\Shared',
        r'D:\Nested\LibraryB': r'F:\ClearedB',
      },
    );

    expect(
        await AppSettings.getSortedPathForGame(r'E:\Shared\Demo'), isEmpty);
    expect(await AppSettings.getClearedPathForGame(r'E:\Shared\Demo'), isEmpty);

    await loadSettings(
      sorted: {
        r'C:\LibraryA': r'D:\SortedA',
        r'D:\Nested\LibraryB': r'E:\Archive\Nested',
      },
      cleared: {
        r'C:\LibraryA': r'E:\Archive',
        r'D:\Nested\LibraryB': r'F:\ClearedB',
      },
    );

    expect(
        await AppSettings.getSortedPathForGame(r'E:\Archive\Nested\Demo'),
        isEmpty);
    expect(
        await AppSettings.getClearedPathForGame(r'E:\Archive\Nested\Demo'),
        isEmpty);
  });

  test('嵌套源库取最具体根，嵌套目标冲突则不自动配对', () async {
    await loadSettings(
      libraries: [r'C:\Games', r'C:\Games\Nested'],
      sorted: {
        r'C:\Games': r'D:\Sorted',
        r'C:\Games\Nested': r'D:\Sorted\Sub',
      },
      cleared: {
        r'C:\Games': r'E:\FinishedA',
        r'C:\Games\Nested': r'E:\FinishedB',
        'c:/games/': r'E:\ConflictA',
      },
    );

    expect(await AppSettings.getClearedPathForGame(r'C:\Games\Nested\Demo'),
        r'E:\FinishedB');
    expect(await AppSettings.getClearedPathForGame(r'D:\Sorted\Sub\Demo'),
        isEmpty);
    expect(
        await AppSettings.getClearedPathForGame(r'D:\Sorted\Demo'), isEmpty);
  });
}
