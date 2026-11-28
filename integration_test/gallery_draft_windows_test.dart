import 'dart:convert';
import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/services/game_scanner_service.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/services/gallery_draft_service.dart';
import 'package:hgame_manager/ui/widgets/image_manager_dialog.dart';
import 'package:hgame_manager/ui/widgets/draggable_image_grid.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:file_picker/file_picker.dart';
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';

const _png = <int>[
  137,
  80,
  78,
  71,
  13,
  10,
  26,
  10,
  0,
  0,
  0,
  13,
  73,
  72,
  68,
  82,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  1,
  8,
  6,
  0,
  0,
  0,
  31,
  21,
  196,
  137,
  0,
  0,
  0,
  13,
  73,
  68,
  65,
  84,
  8,
  215,
  99,
  248,
  207,
  192,
  240,
  31,
  0,
  0,
  0,
  0,
  73,
  69,
  78,
  68,
  174,
  66,
  96,
  130,
];

Future<void> _showGallery(
    WidgetTester tester, GameRepository? repository, Game game,
    {ValueChanged<bool?>? onClose}) async {
  await tester.pumpWidget(ProviderScope(
    overrides: [
      if (repository != null)
        gameRepositoryProvider.overrideWithValue(repository)
    ],
    child: MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () async {
                final saved = await showDialog<bool>(
                    context: context,
                    builder: (_) => ImageManagerDialog(game: game));
                onClose?.call(saved);
              },
              child: const Text('打开图库'),
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('打开图库'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.byType(ImageManagerDialog), findsOneWidget);
}

class _FailOnceRepository extends GameRepository {
  int attempts = 0;
  _FailOnceRepository(Database database) : super(database: database);

  @override
  Future<void> setGameImages(int gameId, List<GameImage> images,
      {int? coverIndex}) async {
    attempts++;
    if (attempts == 1) throw StateError('合成写库失败');
    return super.setGameImages(gameId, images, coverIndex: coverIndex);
  }
}

class _ImagePicker extends FilePickerPlatform {
  final String imagePath;
  _ImagePicker(this.imagePath);

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
  }) async =>
      FilePickerResult([
        PlatformFile(path: imagePath, name: 'source.png', size: _png.length)
      ]);
}

class _UnavailableReferences extends GameRepository {
  _UnavailableReferences(Database database) : super(database: database);

  @override
  Future<Set<String>> getReferencedGalleryPaths(Iterable<String> paths) async =>
      throw StateError('引用检查暂不可用');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('未登记暂存图取消不发布，同名原图与封面身份保留', () async {
    final temp = await Directory.systemTemp.createTemp('gallery-draft-test-');
    final gameDir = await Directory(path.join(temp.path, 'game')).create();
    expect(
        await Directory(path.join(gameDir.path, 'HGMDatas')).exists(), isFalse);
    final images =
        await Directory(path.join(gameDir.path, 'HGMDatas', 'images'))
            .create(recursive: true);
    final original = File(path.join(images.path, 'manual_1.png'));
    await original.writeAsBytes([1, 2, 3]);
    final competing = File(path.join(images.path, 'manual_2.png'));
    await competing.writeAsBytes([9, 9, 9]);
    final metadata = File(path.join(gameDir.path, 'HGMDatas', 'metadata.json'));
    await metadata.writeAsString(jsonEncode({'title': '保留'}));
    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final gameId = await repository.insertGame(Game(
        path: gameDir.path,
        title: '合成游戏',
        coverIndex: 0,
        images: [
          GameImage(gameId: 0, imagePath: original.path, sortOrder: 0)
        ]));
    final game = (await repository.getGameById(gameId))!;
    await repository.setGameImages(gameId, game.images, coverIndex: 0);
    addTearDown(() async {
      await database.close();
      await temp.delete(recursive: true);
    });
    final draft = await GalleryDraftStore.create(game);
    final staged =
        await draft.stageBytes(fileName: 'manual_2.png', bytes: [4, 5, 6]);
    expect(staged, isNot(equals(competing.path)));
    expect(await competing.readAsBytes(), [9, 9, 9]);
    expect(await original.readAsBytes(), [1, 2, 3]);
    await draft.discard();
    expect(await File(staged).exists(), isFalse);
    expect(await draft.stageDownload('http://127.0.0.1:1/unreachable'), isNull);
    expect(await competing.exists(), isTrue);
    expect((await repository.getGameById(gameId))!.coverIndex, 0);
    expect(await metadata.readAsString(), jsonEncode({'title': '保留'}));
  });

  test('回环下载暂存，发布与失败回滚均不破坏原数据', () async {
    final temp = await Directory.systemTemp.createTemp('gallery-publish-test-');
    final gameDir = await Directory(path.join(temp.path, 'game')).create();
    final metadata = File(path.join(gameDir.path, 'HGMDatas', 'metadata.json'));
    await metadata.parent.create(recursive: true);
    await metadata.writeAsString('{"unchanged":true}');
    final outside = File(path.join(temp.path, 'outside.png'));
    await outside.writeAsBytes([7]);
    final game = Game(
        id: 1,
        path: gameDir.path,
        images: [GameImage(gameId: 1, imagePath: outside.path, sortOrder: 0)]);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    server.listen((request) async {
      requests++;
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add([4, 5, 6]);
      await request.response.close();
    });
    final draft = await GalleryDraftStore.create(game);
    addTearDown(() async {
      await server.close(force: true);
      await draft.discard();
      await temp.delete(recursive: true);
    });
    final staged = await draft.stageDownload(
        'http://127.0.0.1:${server.port}/image',
        headers: const {});
    expect(requests, 1);
    expect(staged, isNotNull);
    expect(path.dirname(staged!), draft.sessionDirectory.path);
    expect(await outside.readAsBytes(), [7]);
    final published = await draft.publish([
      game.images.single,
      GameImage(gameId: 1, imagePath: staged, sortOrder: 1)
    ]);
    expect(published.first, outside.path);
    expect(published.last, isNot(staged));
    expect(await File(published.last).readAsBytes(), [4, 5, 6]);
    expect(await outside.readAsBytes(), [7]);
    await draft.rollbackPublication();
    expect(await File(published.last).exists(), isFalse);
    expect(await File(staged).exists(), isTrue);
    expect(await metadata.readAsString(), '{"unchanged":true}');
    final retried = await draft
        .publish([GameImage(gameId: 1, imagePath: staged, sortOrder: 0)]);
    expect(await File(retried.single).readAsBytes(), [4, 5, 6]);
    await draft.discard();
    expect(await File(retried.single).exists(), isFalse);
    expect(await File(staged).exists(), isFalse);
    await expectLater(
        draft.stageBytes(fileName: 'late.png', bytes: [1]), throwsStateError);
  });

  testWidgets('写库失败保留暂存，重试不重复发布且成功关闭', (tester) async {
    final temp = await Directory.systemTemp.createTemp('gallery-ui-test-');
    final gameDir = await Directory(path.join(temp.path, 'game')).create();
    expect(
        await Directory(path.join(gameDir.path, 'HGMDatas')).exists(), isFalse);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(_png);
      await request.response.close();
    });
    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createForTesting(database);
    final repository = _FailOnceRepository(database);
    final id = await repository.insertGame(Game(path: gameDir.path));
    final game = (await repository.getGameById(id))!;
    await _showGallery(tester, repository, game);
    addTearDown(() async {
      await database.close();
      await server.close(force: true);
      await temp.delete(recursive: true);
    });
    await tester.tap(find.text('URL图片'));
    await tester.pump();
    await tester.enterText(
        find.byType(TextField), 'http://127.0.0.1:${server.port}/image');
    await tester.tap(find.text('添加'));
    await _waitFor(
        tester,
        find.byWidgetPredicate((widget) =>
            widget is DraggableImageGrid && widget.images.length == 1));
    await tester.pumpAndSettle();
    expect(find.text('保存'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await _waitFor(tester, find.textContaining('保存失败'));
    expect(repository.attempts, 1);
    expect(find.byType(ImageManagerDialog), findsOneWidget);
    expect(
        Directory(path.join(gameDir.path, 'HGMDatas', 'images'))
            .listSync()
            .whereType<File>(),
        isEmpty);
    await tester.tap(find.text('保存'));
    await _waitFor(tester, find.byType(ImageManagerDialog), present: false);
    expect(repository.attempts, 2);
    final saved = await repository.getGameById(id);
    expect(saved!.images.length, 1);
    expect(
        Directory(path.join(gameDir.path, 'HGMDatas', 'images'))
            .listSync()
            .whereType<File>()
            .length,
        1);
    expect(find.byType(ImageManagerDialog), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('真实图库取消先继续后放弃，暂存文件不进入游戏目录', (tester) async {
    final root = await Directory.systemTemp.createTemp('gallery-cancel-test-');
    addTearDown(() => root.delete(recursive: true));
    final gameFolder = await Directory(path.join(root.path, 'game')).create();
    final source =
        await File(path.join(root.path, 'source.png')).writeAsBytes(_png);
    final picker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _ImagePicker(source.path);
    addTearDown(() => FilePickerPlatform.instance = picker);
    await _showGallery(tester, null, Game(id: 1, path: gameFolder.path));
    await tester.tap(find.text('本地图片'));
    final grid = find.byWidgetPredicate(
        (widget) => widget is DraggableImageGrid && widget.images.length == 1);
    await _waitFor(tester, grid);
    final staged =
        File(tester.widget<DraggableImageGrid>(grid).images.single.imagePath);
    await tester.tap(find.text('取消'));
    await _waitFor(tester, find.byKey(const ValueKey('draft-continue')));
    await tester.tap(find.byKey(const ValueKey('draft-continue')));
    await tester.pumpAndSettle();
    expect(await staged.readAsBytes(), _png);
    await tester.tap(find.text('取消'));
    await _waitFor(tester, find.byKey(const ValueKey('draft-discard')));
    await tester.tap(find.byKey(const ValueKey('draft-discard')));
    await _waitFor(tester, find.byType(ImageManagerDialog), present: false);
    expect(await staged.parent.exists(), isFalse);
    expect(await gameFolder.list().isEmpty, isTrue);
    expect(await source.readAsBytes(), _png);
  });

  testWidgets('下载在途取消清理会话，迟到结果不复活草稿', (tester) async {
    final temp = await Directory.systemTemp.createTemp('gallery-cancel-test-');
    final gameDir = await Directory(path.join(temp.path, 'game')).create();
    final metadata = File(path.join(gameDir.path, 'HGMDatas', 'metadata.json'));
    await metadata.parent.create(recursive: true);
    await metadata.writeAsString('{"unchanged":true}');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final release = Completer<void>();
    final requested = Completer<void>();
    final draftsBefore = _galleryDraftDirectories();
    server.listen((request) async {
      if (!requested.isCompleted) requested.complete();
      request.response.headers.contentType = ContentType('image', 'png');
      await request.response.flush();
      await release.future;
      request.response.add(_png);
      await request.response.close();
    });
    await _showGallery(tester, null, Game(id: 1, path: gameDir.path));
    addTearDown(() async {
      if (!release.isCompleted) release.complete();
      await server.close(force: true);
      await temp.delete(recursive: true);
    });
    await tester.tap(find.text('URL图片'));
    await tester.pump();
    await tester.enterText(
        find.byType(TextField), 'http://127.0.0.1:${server.port}/pending');
    await tester.tap(find.text('添加'));
    await requested.future.timeout(const Duration(seconds: 5));
    await _waitFor(tester, find.text('从URL添加图片'), present: false);
    await tester.tap(find.text('取消'));
    await tester.pump();
    if (find.byKey(const ValueKey('draft-discard')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const ValueKey('draft-discard')));
      await tester.pump();
    }
    await _waitFor(tester, find.byType(ImageManagerDialog), present: false);
    expect(
        await Directory(path.join(gameDir.path, 'HGMDatas')).exists(), isTrue);
    expect(await metadata.readAsString(), '{"unchanged":true}');
    release.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_galleryDraftDirectories(), draftsBefore);
  });

  testWidgets('图库保存并关闭向详情返回成功，保留封面身份与 metadata', (tester) async {
    final temp = await Directory.systemTemp.createTemp('gallery-db-test-');
    final gameDir = await Directory(path.join(temp.path, 'game')).create();
    final original = File(path.join(temp.path, 'original.png'));
    await original.writeAsBytes(_png);
    final metadata = File(path.join(gameDir.path, 'HGMDatas', 'metadata.json'));
    await metadata.parent.create(recursive: true);
    await metadata.writeAsString('{"title":"keep"}');
    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final id = await repository.insertGame(Game(path: gameDir.path));
    await repository.setGameImages(
        id, [GameImage(gameId: id, imagePath: original.path)],
        coverIndex: 0);
    final game = (await repository.getGameById(id))!;
    final closed = Completer<bool?>();
    await _showGallery(tester, repository, game, onClose: closed.complete);
    addTearDown(() async {
      await database.close();
      await temp.delete(recursive: true);
    });
    final source = File(path.join(temp.path, 'source.png'));
    await source.writeAsBytes(_png);
    final previousPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _ImagePicker(source.path);
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    await tester.tap(find.text('本地图片'));
    await _waitFor(
        tester,
        find.byWidgetPredicate((widget) =>
            widget is DraggableImageGrid && widget.images.length == 2));
    await tester.tap(find.text('取消'));
    await _waitFor(tester, find.byKey(const ValueKey('draft-save')));
    await tester.tap(find.byKey(const ValueKey('draft-save')));
    await _waitFor(tester, find.byType(ImageManagerDialog), present: false);
    expect(await closed.future, isTrue);
    final saved = (await repository.getGameById(id))!;
    expect(saved.images.length, 2);
    expect(saved.images.first.imagePath, original.path);
    expect(saved.coverIndex, 0);
    expect(await File(saved.images.last.imagePath).readAsBytes(), _png);
    expect(await original.readAsBytes(), _png);
    expect(await metadata.readAsString(), '{"title":"keep"}');
  });

  testWidgets('从图库移出的文件仍被另一游戏引用时保留原图', (tester) async {
    final temp =
        await Directory.systemTemp.createTemp('gallery-reference-test-');
    final gameDir = await Directory(path.join(temp.path, 'game')).create();
    final otherDir = await Directory(path.join(temp.path, 'other')).create();
    final imageDir =
        await Directory(path.join(gameDir.path, 'HGMDatas', 'images'))
            .create(recursive: true);
    final shared = File(path.join(imageDir.path, 'shared.png'));
    final removedCover = File(path.join(imageDir.path, 'cover.png'));
    await shared.writeAsBytes(_png);
    await removedCover.writeAsBytes(_png);
    final metadata = File(path.join(gameDir.path, 'HGMDatas', 'metadata.json'));
    await metadata.writeAsString('{"unchanged":true}');
    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final id = await repository.insertGame(Game(path: gameDir.path));
    final otherId = await repository.insertGame(Game(path: otherDir.path));
    final alternatePath = shared.path
        .replaceFirst(path.basename(shared.path),
            path.basename(shared.path).toUpperCase())
        .replaceAll('\\', '/');
    await repository.setGameImages(
        id,
        [
          GameImage(gameId: id, imagePath: removedCover.path),
          GameImage(gameId: id, imagePath: shared.path, sortOrder: 1),
        ],
        coverIndex: 0);
    await repository.setGameImages(
        otherId, [GameImage(gameId: otherId, imagePath: alternatePath)],
        coverIndex: 0);
    final game = (await repository.getGameById(id))!;
    await _showGallery(tester, repository, game);
    addTearDown(() async {
      await database.close();
      await temp.delete(recursive: true);
    });
    final draftsBefore = _galleryDraftDirectories();
    await tester.tap(find
        .descendant(
            of: find.byType(DraggableImageGrid),
            matching: find.byIcon(Icons.close))
        .last);
    await tester.pump();
    await tester.tap(find
        .descendant(
            of: find.byType(DraggableImageGrid),
            matching: find.byIcon(Icons.close))
        .first);
    await tester.pump();
    await tester.tap(find.text('保存'));
    await _waitFor(tester, find.byType(ImageManagerDialog), present: false);
    final saved = (await repository.getGameById(id))!;
    expect(saved.images, isEmpty);
    expect(saved.coverIndex, 0);
    expect(await shared.exists(), isTrue);
    expect(await removedCover.exists(), isFalse);
    expect((await repository.getGameById(otherId))!.images.single.imagePath,
        alternatePath);
    expect(await metadata.readAsString(), '{"unchanged":true}');
    expect(_galleryDraftDirectories(), draftsBefore);
    expect(imageDir.listSync().map((entity) => path.basename(entity.path)),
        ['shared.png']);
  });

  testWidgets('提交后引用检查失败只报清理提醒，已保存的图集不回滚', (tester) async {
    final root = await Directory.systemTemp.createTemp('gallery-cleanup-test-');
    final images = await Directory(path.join(root.path, 'HGMDatas', 'images'))
        .create(recursive: true);
    final original =
        await File(path.join(images.path, 'manual_old.png')).writeAsBytes(_png);
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createForTesting(database);
    addTearDown(() async {
      await database.close();
      await root.delete(recursive: true);
    });
    final repository = _UnavailableReferences(database);
    final id = await repository.insertGame(Game(path: root.path));
    await repository
        .setGameImages(id, [GameImage(gameId: id, imagePath: original.path)]);
    await _showGallery(tester, repository, (await repository.getGameById(id))!);
    await tester.tap(find.descendant(
        of: find.byType(DraggableImageGrid),
        matching: find.byIcon(Icons.close)));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await _waitFor(tester, find.text('图片已保存，部分清理未完成'));
    await _waitFor(tester, find.byType(ImageManagerDialog), present: false);
    expect((await repository.getGameById(id))!.images, isEmpty);
    expect(await original.readAsBytes(), _png);
  });

  testWidgets('真实拖动重排保留封面文件身份', (tester) async {
    final temp = await Directory.systemTemp.createTemp('gallery-reorder-test-');
    final gameDir = await Directory(path.join(temp.path, 'game')).create();
    final images =
        await Directory(path.join(gameDir.path, 'HGMDatas', 'images'))
            .create(recursive: true);
    final first = File(path.join(images.path, 'first.png'));
    final second = File(path.join(images.path, 'second.png'));
    await first.writeAsBytes(_png);
    await second.writeAsBytes(_png);
    final metadata = File(path.join(gameDir.path, 'HGMDatas', 'metadata.json'));
    await metadata.writeAsString('{"keep":true}');
    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final id = await repository.insertGame(Game(path: gameDir.path));
    await repository.setGameImages(
        id,
        [
          GameImage(gameId: id, imagePath: first.path),
          GameImage(gameId: id, imagePath: second.path, sortOrder: 1),
        ],
        coverIndex: 1);
    await _showGallery(tester, repository, (await repository.getGameById(id))!);
    addTearDown(() async {
      await database.close();
      await temp.delete(recursive: true);
    });
    final tiles = find.byType(Draggable<GameImage>);
    final offset = tester.getRect(tiles.first).centerLeft +
        const Offset(4, 0) -
        tester.getCenter(tiles.at(1));
    await tester.drag(tiles.at(1), offset);
    await tester.pump();
    await tester.tap(find.text('保存'));
    await _waitFor(tester, find.byType(ImageManagerDialog), present: false);
    final saved = (await repository.getGameById(id))!;
    expect(saved.images.map((image) => image.imagePath),
        [second.path, first.path]);
    expect(saved.images[saved.coverIndex].imagePath, second.path);
    expect(await first.exists(), isTrue);
    expect(await second.exists(), isTrue);
    expect(await metadata.readAsString(), '{"keep":true}');
  });

  testWidgets('正文引用保留，独占旧图保存后扫描不复活', (tester) async {
    final temp = await Directory.systemTemp.createTemp('gallery-scan-test-');
    AppPaths.overrideRootDirForTesting(path.join(temp.path, 'app-data'));
    final settings = await AppSettings.loadFromFileForTest(
        path.join(temp.path, 'app-data', 'settings.json'));
    final library = await Directory(path.join(temp.path, 'library')).create();
    final gameDir = await Directory(path.join(library.path, 'game')).create();
    final images =
        await Directory(path.join(gameDir.path, 'HGMDatas', 'images'))
            .create(recursive: true);
    final exclusive = File(path.join(images.path, 'exclusive.png'));
    final referenced = File(path.join(images.path, 'referenced.png'));
    await exclusive.writeAsBytes(_png);
    await referenced.writeAsBytes(_png);
    final metadata = File(path.join(gameDir.path, 'HGMDatas', 'metadata.json'));
    await metadata.writeAsString(jsonEncode({
      'intro': '[图片:${referenced.path}]',
      'scraped_at': '2026-01-01T00:00:00.000Z',
    }));
    sqfliteFfiInit();
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final id = await repository.insertGame(Game(path: gameDir.path));
    await repository.setGameImages(id, [
      GameImage(gameId: id, imagePath: exclusive.path),
      GameImage(gameId: id, imagePath: referenced.path, sortOrder: 1),
    ]);
    await _showGallery(tester, repository, (await repository.getGameById(id))!);
    addTearDown(() async {
      await database.close();
      await settings.flush();
      AppSettings.invalidateCache();
      AppPaths.overrideRootDirForTesting(null);
      await temp.delete(recursive: true);
    });
    await tester.tap(find
        .descendant(
            of: find.byType(DraggableImageGrid),
            matching: find.byIcon(Icons.close))
        .first);
    await tester.pump();
    await tester.tap(find.text('保存'));
    await _waitFor(tester, find.byType(ImageManagerDialog), present: false);
    expect(await exclusive.exists(), isFalse);
    expect(await referenced.exists(), isTrue);
    expect(
        (await repository.getGameById(id))!
            .images
            .map((image) => image.imagePath),
        [referenced.path]);
    await _showGallery(tester, repository, (await repository.getGameById(id))!);
    await tester.tap(find.descendant(
        of: find.byType(DraggableImageGrid),
        matching: find.byIcon(Icons.close)));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await _waitFor(tester, find.byType(ImageManagerDialog), present: false);
    expect((await repository.getGameById(id))!.images, isEmpty);
    expect(await referenced.exists(), isTrue);
    await metadata.setLastModified((await repository.getGameById(id))!
        .addedTime!
        .add(const Duration(seconds: 2)));
    await GameScannerService(gameRepository: repository)
        .scanGameLibrary(library.path);
    expect(
        (await repository.getGameById(id))!.intro, '[图片:${referenced.path}]');
    expect((await repository.getGameById(id))!.path, gameDir.path);
    expect(
        (await repository.getGameById(id))!
            .images
            .map((image) => image.imagePath),
        [referenced.path]);
  });
}

Set<String> _galleryDraftDirectories() => Directory.systemTemp
    .listSync()
    .whereType<Directory>()
    .where(
        (directory) => path.basename(directory.path).startsWith('hgm-gallery-'))
    .map((directory) => directory.path)
    .toSet();

Future<void> _waitFor(WidgetTester tester, Finder finder,
    {bool present = true}) async {
  for (var frame = 0; frame < 100; frame++) {
    if ((finder.evaluate().isNotEmpty) == present) return;
    await tester.pump(const Duration(milliseconds: 80));
  }
  expect(finder, present ? findsOneWidget : findsNothing);
}
