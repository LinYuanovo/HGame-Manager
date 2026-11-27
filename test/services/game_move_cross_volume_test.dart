import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/folder_move_progress.dart';
import 'package:hgame_manager/core/services/game_move_service.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _gameId = 7302;
final _image = path.join('HGMDatas', 'images', 'scrape_1.jpg');
final _metadata = path.join('HGMDatas', 'metadata.json');

Future<Directory> _createScratch(Directory parent) async {
  final resolvedParent = await parent.resolveSymbolicLinks();
  final scratch = await Directory(resolvedParent).createTemp('hgm_move_v02_');

  Future<void> checkScratch() async {
    final resolved = await scratch.resolveSymbolicLinks();
    expect(path.equals(resolved, scratch.absolute.path), isTrue);
    expect(path.equals(path.dirname(resolved), resolvedParent), isTrue);
    expect(path.basename(resolved), startsWith('hgm_move_v02_'));
  }

  addTearDown(() async {
    final type = await FileSystemEntity.type(scratch.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    expect(type, FileSystemEntityType.directory);
    await checkScratch();
    await scratch.delete(recursive: true);
  });
  await checkScratch();
  return scratch;
}

Map<String, List<int>> _gameFiles(String root) => {
      'Game.exe': [0, 1, 2, 255],
      path.join('saves', 'slot.sav'): utf8.encode('save-data'),
      path.join('HGMDatas', 'backup', 'backup.sav'): utf8.encode('backup-data'),
      _image: [255, 216, 0, 1, 255, 217],
      _metadata: utf8.encode(jsonEncode({
        'intro_html': '<img src="${path.join(root, _image)}">',
        'translation': {
          'original': {'intro': root},
        },
        'title': 'V02 跨卷验收',
      })),
    };

Future<Map<String, List<int>>> _readGameFiles(String root) async {
  final files = <String, List<int>>{};
  await for (final entry
      in Directory(root).list(recursive: true, followLinks: false)) {
    if (entry is File) {
      files[path.relative(entry.path, from: root)] = await entry.readAsBytes();
    }
  }
  return files;
}

Map<String, Object?> _pathFields(String root) => {
      'path': root,
      'intro': '<img src="${path.join(root, _image)}">',
      'features': '游戏目录：$root',
      'changelog': '存档目录：${path.join(root, 'saves')}',
      'guide': '图片路径：${path.join(root, _image)}',
      'game_launcher': path.join(root, 'Game.exe'),
      'save_path': path.join(root, 'saves'),
      'cleared_backup_path': path.join(root, 'HGMDatas', 'backup'),
    };

Future<void> _insertGame(Database db, String root) async {
  await db.insert('games', {
    'id': _gameId,
    ..._pathFields(root),
    'title': '手动名称',
    'custom_title': '手动名称',
    'scraped_title': '自动名称',
    'launcher_locked': 1,
    'is_favorite': 1,
    'rating': 4.5,
    'review': '验收评论',
    'play_count': 12,
    'is_played': 1,
    'play_duration': 3600,
  });
  await db.insert('game_images', {
    'game_id': _gameId,
    'image_path': path.join(root, _image),
    'sort_order': 0,
  });
  final tagId = await db.insert('tags', {'name': 'V02 标签', 'type': 'genre'});
  await db.insert('game_tag_relation', {'game_id': _gameId, 'tag_id': tagId});
}

Future<Map<String, Map<String, Object?>>> _readRecords(Database db) async => {
      for (final table in ['games', 'game_images', 'game_tag_relation'])
        table: (await db.query(table)).single,
    };

void main() {
  final secondVolume = Platform.environment['HGM_SECOND_VOLUME_TEMP'];
  final skip =
      !Platform.isWindows || secondVolume == null || secondVolume.isEmpty
          ? '需在 Windows 指定 HGM_SECOND_VOLUME_TEMP 为另一卷上已有的临时父目录'
          : null;

  group('V02 真实跨卷游戏目录移动', () {
    late Database db;
    late GameMoveService service;
    late String source;
    late String target;
    late Map<String, Map<String, Object?>> originalRecords;

    setUpAll(sqfliteFfiInit);
    setUp(() async {
      expect(path.isAbsolute(secondVolume!), isTrue);
      final sourceScratch = await _createScratch(Directory.systemTemp);
      final targetScratch = await _createScratch(Directory(secondVolume));
      expect(path.rootPrefix(targetScratch.path).toLowerCase(),
          isNot(path.rootPrefix(sourceScratch.path).toLowerCase()),
          reason: '必须在不同卷验收真实复制路径');
      source = path.join(sourceScratch.path, 'game');
      target = path.join(targetScratch.path, 'game');
      for (final entry in _gameFiles(source).entries) {
        final file = File(path.join(source, entry.key));
        await file.parent.create(recursive: true);
        await file.writeAsBytes(entry.value, flush: true);
      }

      db = await databaseFactoryFfi.openDatabase(
        path.join(sourceScratch.path, 'fixture.db'),
      );
      addTearDown(db.close);
      await db.execute('PRAGMA foreign_keys = ON');
      await DatabaseHelper.createForTesting(db);
      await _insertGame(db, source);
      originalRecords = await _readRecords(db);
      service = GameMoveService(gameRepository: GameRepository(database: db));
    });

    Future<void> expectSourceUnchanged() async {
      expect(await _readGameFiles(source), _gameFiles(source));
      expect(await Directory(target).exists(), isFalse);
      expect(await _readRecords(db), originalRecords);
    }

    test('跨卷移动后回读文件与 SQLite 关联和用户数据', () async {
      final phases = <FolderMovePhase>{};
      final result = await service.moveGameFolderCrossDrive(
        gameId: _gameId,
        oldPath: source,
        newPath: target,
        onProgress: (progress) => phases.add(progress.phase),
      );

      expect(
          phases,
          containsAllInOrder([
            FolderMovePhase.copying,
            FolderMovePhase.verifying,
            FolderMovePhase.committing,
            FolderMovePhase.cleaning,
            FolderMovePhase.done,
          ]));
      expect(result.warning, isNull);
      expect(result.fileCount, _gameFiles(source).length);
      expect(await Directory(source).exists(), isFalse);
      expect(await _readGameFiles(target), _gameFiles(target));
      expect(await _readRecords(db), {
        ...originalRecords,
        'games': {...originalRecords['games']!, ..._pathFields(target)},
        'game_images': {
          ...originalRecords['game_images']!,
          'image_path': path.join(target, _image),
        },
      });
    });

    test('跨卷目标已写入后取消，清理目标并保留源文件和记录', () async {
      var cancel = false;
      await expectLater(
        service.moveGameFolderCrossDrive(
          gameId: _gameId,
          oldPath: source,
          newPath: target,
          onProgress: (progress) {
            if (progress.phase == FolderMovePhase.copying &&
                progress.bytesDone > 0 &&
                progress.filesDone < progress.filesTotal) {
              cancel = true;
            }
          },
          shouldCancel: () => cancel,
        ),
        throwsA(isA<FolderMoveCancelledException>()),
      );
      expect(cancel, isTrue, reason: '必须已经写入至少一个目标文件');
      await expectSourceUnchanged();
    });

    test('跨卷复制后 SQLite COMMIT 失败，回滚记录并清理目标', () async {
      await db.execute('''CREATE TABLE deferred_move_failure (
        game_id INTEGER REFERENCES games(id) DEFERRABLE INITIALLY DEFERRED
      )''');
      await db.execute('''CREATE TRIGGER fail_move_commit
        AFTER UPDATE ON game_images BEGIN
          INSERT INTO deferred_move_failure(game_id) VALUES(999);
        END''');

      await expectLater(
        service.moveGameFolderCrossDrive(
          gameId: _gameId,
          oldPath: source,
          newPath: target,
        ),
        throwsA(isA<FolderMoveException>().having(
          (error) => error.message,
          '错误消息',
          contains('数据库记录更新失败'),
        )),
      );
      await expectSourceUnchanged();
      expect(await db.query('deferred_move_failure'), isEmpty);
    });
  }, skip: skip);
}
