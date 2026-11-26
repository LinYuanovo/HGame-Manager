import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/categories/categories_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/app_reorder_grid.dart';
import 'package:hgame_manager/ui/widgets/draggable_image_grid.dart';
import 'package:hgame_manager/ui/widgets/image_manager_dialog.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jJ9sAAAAASUVORK5CYII=');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUpAll(() async {
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1200, 800));
  });
  setUp(() => TestWidgetsFlutterBinding.instance.testTextInput.register());
  tearDown(() => TestWidgetsFlutterBinding.instance.testTextInput.unregister());

  testWidgets('图库多次拖动以当前草稿为基线，取消恢复且保存后回读', (tester) async {
    final fixture = await _GalleryFixture.create(tester, count: 6);
    final grid = find.byType(DraggableImageGrid);
    Future<List<String>> draft() => Future.value(tester
        .widget<DraggableImageGrid>(grid)
        .images
        .map((image) => image.imagePath)
        .toList());
    final original = await draft();
    final firstGesture = await _drag(tester, 0, 2, up: false);
    expect(find.byKey(const ValueKey('reorder-insertion')), findsOneWidget);
    await _escape(tester);
    expect(find.byKey(const ValueKey('reorder-insertion')), findsNothing);
    await firstGesture.up();
    await tester.pumpAndSettle();
    expect(await draft(), original);
    expect(find.byType(ImageManagerDialog), findsOneWidget);
    await _drag(tester, 1, 4);
    final afterFirst = await draft();
    expect(afterFirst, [
      original[0],
      original[2],
      original[3],
      original[4],
      original[1],
      original[5]
    ]);
    await _drag(tester, 5, 0);
    final afterSecond = await draft();
    expect(afterSecond, [afterFirst[5], ...afterFirst.take(5)]);
    expect(
        (await fixture.repository.getGameById(fixture.id))!
            .images
            .map((image) => image.imagePath),
        original);
    await tester.tap(find.text('取消'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('draft-discard')));
    await _settle(tester);
    expect(find.byType(ImageManagerDialog), findsNothing);
    expect(
        (await fixture.repository.getGameById(fixture.id))!
            .images
            .map((image) => image.imagePath),
        original);
    await fixture.showAgain();
    await _drag(tester, 0, 5);
    await tester.tap(find.text('保存'));
    await _settle(tester);
    final saved = (await fixture.repository.getGameById(fixture.id))!;
    expect(saved.images.last.imagePath, original.first);
    expect(saved.images[saved.coverIndex].imagePath, original.first);
    await fixture.dispose();
  });

  testWidgets('图库键盘移动与选择封面、移除、保存作用于同一张图', (tester) async {
    final fixture = await _GalleryFixture.create(tester, count: 6);
    final gallery = find.byType(DraggableImageGrid);
    final grid = tester.widget<AppReorderGrid<GameImage>>(
        find.byType(AppReorderGrid<GameImage>));
    final image = grid.items[1];
    await tester.tap(find.byType(Draggable<GameImage>).at(1));
    await tester.pumpAndSettle();
    expect(grid.itemFocusNode!(image).hasPrimaryFocus, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final moved = tester.widget<DraggableImageGrid>(gallery);
    expect(moved.images.last.imagePath, image.imagePath);
    expect(moved.images[moved.coverIndex].imagePath, image.imagePath);
    expect(grid.itemFocusNode!(image).hasPrimaryFocus, isTrue);
    final first = find.byType(Draggable<GameImage>).first;
    await tester
        .tap(find.descendant(of: first, matching: find.byTooltip('移除图片')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await _settle(tester);
    final saved = (await fixture.repository.getGameById(fixture.id))!;
    expect(saved.images.map((entry) => entry.imagePath),
        [...fixture.paths.skip(2), image.imagePath]);
    expect(saved.images[saved.coverIndex].imagePath, image.imagePath);
  });

  testWidgets('图库拖出与外松不结束弹窗也不提交', (tester) async {
    final fixture = await _GalleryFixture.create(tester, count: 4);
    final original = fixture.paths;
    final grid = find.byType(DraggableImageGrid);
    final start = tester.getCenter(find.byType(Draggable<GameImage>).first);
    final gesture = await tester.startGesture(start);
    await tester.pump();
    await gesture.moveTo(const Offset(2, 2));
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byType(ImageManagerDialog), findsOneWidget);
    await gesture.up();
    await _settle(tester);
    expect(
        tester
            .widget<DraggableImageGrid>(grid)
            .images
            .map((image) => image.imagePath),
        original);
    expect(
        (await fixture.repository.getGameById(fixture.id))!
            .images
            .map((image) => image.imagePath),
        original);
    await fixture.dispose();
  });

  testWidgets('分类搜索仅移动可见项，隐藏槽位和同位取消不写入', (tester) async {
    final fixture = await _CategoryFixture.create(tester);
    final search = find.byKey(const ValueKey('category-search-custom'));
    await tester.enterText(search, '偶数');
    await tester.pump();
    final before = fixture.savedOrder();
    await _drag(tester, 0, 1, type: Tag);
    await _settle(tester);
    final changed = fixture.savedOrder();
    expect(changed, fixture.expectedVisibleSwap());
    expect(changed, containsAll(before));
    expect(fixture.hiddenPositionsStable(changed), isTrue);
    await fixture.reopen();
    expect(fixture.savedOrder(), changed);
    await fixture.dispose();
  });

  testWidgets('分类键盘左右一格上下整行，窄窗深浅与减弱动效保持结果', (tester) async {
    await windowManager.ensureInitialized();
    const size = Size(1000, 700);
    await windowManager.setSize(size);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final dark in [false, true]) {
      final fixture =
          await _CategoryFixture.create(tester, dark: dark, reduced: true);
      final first = tester
          .widget<GlassCard>(find.ancestor(
              of: find.text('偶数0'), matching: find.byType(GlassCard)))
          .focusNode!;
      for (var steps = 0; !first.hasPrimaryFocus && steps < 40; steps++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(first.hasPrimaryFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await _settle(tester);
      expect(fixture.savedOrder(), fixture.expectedKeyboardOrder());
      await fixture.reopen();
      expect(fixture.savedOrder(), fixture.expectedKeyboardOrder());
      await fixture.dispose();
    }
  });

  testWidgets('分类同位与 Esc 不写，末项跨行有效落点可重开', (tester) async {
    final fixture = await _CategoryFixture.create(tester);
    final before = fixture.savedOrder();
    final rawBefore = settingsValue(fixture.settings);
    await _drag(tester, 0, 0, type: Tag);
    await _settle(tester);
    expect(settingsValue(fixture.settings), rawBefore);
    final cancelled = await _drag(tester, 0, 9, type: Tag, up: false);
    await _escape(tester);
    await cancelled.cancel();
    await _settle(tester);
    expect(settingsValue(fixture.settings), rawBefore);
    await _drag(tester, 0, 9, type: Tag);
    await _settle(tester);
    expect(fixture.savedOrder(), [...before.skip(1), before.first]);
    await fixture.reopen();
    expect(fixture.savedOrder(), [...before.skip(1), before.first]);
    await fixture.dispose();
  });

  testWidgets('图库滚动末项跨行移动与取消本次保留先前草稿', (tester) async {
    final fixture = await _GalleryFixture.create(tester, count: 40);
    final original = fixture.paths;
    await _drag(tester, 0, 7);
    final afterFirst = tester
        .widget<DraggableImageGrid>(find.byType(DraggableImageGrid))
        .images
        .map((image) => image.imagePath)
        .toList();
    expect(afterFirst,
        [...original.skip(1).take(7), original.first, ...original.skip(8)]);
    final scroll = tester.state<ScrollableState>(find
        .descendant(
            of: find.byType(DraggableImageGrid),
            matching: find.byType(Scrollable))
        .first);
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final visible = find.byType(Draggable<GameImage>).hitTestable();
    expect(tester.widget<Draggable<GameImage>>(visible.last).data!.imagePath,
        original.last);
    final target =
        tester.widget<Draggable<GameImage>>(visible.first).data!.imagePath;
    final cancelled =
        await _drag(tester, visible.evaluate().length - 1, 0, up: false);
    await _escape(tester);
    await cancelled.cancel();
    await _settle(tester);
    expect(
        tester
            .widget<DraggableImageGrid>(find.byType(DraggableImageGrid))
            .images
            .map((image) => image.imagePath),
        afterFirst);
    expect(find.byType(ImageManagerDialog), findsOneWidget);
    await _drag(tester, visible.evaluate().length - 1, 0);
    final expected = List.of(afterFirst)..removeLast();
    expected.insert(expected.indexOf(target), original.last);
    expect(
        tester
            .widget<DraggableImageGrid>(find.byType(DraggableImageGrid))
            .images
            .map((image) => image.imagePath),
        expected);
    await fixture.dispose();
  });
}

String? settingsValue(AppSettings settings) =>
    settings.getString(AppSettings.tagOrderKey);

Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 20; frame++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _escape(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pump();
}

Future<TestGesture> _drag(WidgetTester tester, int from, int to,
    {Type type = GameImage, bool up = true}) async {
  final drags = (type == GameImage
          ? find.byType(Draggable<GameImage>)
          : find.byType(Draggable<Tag>))
      .hitTestable();
  final start = tester.getCenter(drags.at(from));
  final rect = tester.getRect(drags.at(to));
  final end = rect.center + Offset(rect.width * (from <= to ? .25 : -.25), 0);
  final gesture = await tester.startGesture(start);
  await tester.pump();
  await gesture.moveTo(Offset.lerp(start, end, .45)!);
  await tester.pump(const Duration(milliseconds: 80));
  await gesture.moveTo(end);
  await tester.pump(const Duration(milliseconds: 80));
  if (up) {
    await gesture.up();
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return gesture;
}

class _GalleryFixture {
  final WidgetTester tester;
  final GameRepository repository;
  final Database database;
  final Directory temporary;
  final AppSettings settings;
  final int id;
  final List<String> paths;
  bool _disposed = false;

  _GalleryFixture(this.tester, this.repository, this.database, this.temporary,
      this.settings, this.id, this.paths);

  static Future<_GalleryFixture> create(WidgetTester tester,
      {required int count}) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final temporary = await Directory.systemTemp.createTemp('hgm-reorder-');
    AppPaths.overrideRootDirForTesting(path.join(temporary.path, 'app-data'));
    final settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final gameDirectory =
        await Directory(path.join(temporary.path, 'game')).create();
    final images =
        await Directory(path.join(gameDirectory.path, 'HGMDatas', 'images'))
            .create(recursive: true);
    final paths = <String>[];
    for (var index = 0; index < count; index++) {
      final file = File(path.join(images.path, 'manual_$index.png'));
      await file.writeAsBytes(_png);
      paths.add(file.path);
    }
    final id = await repository.insertGame(Game(path: gameDirectory.path));
    await repository.setGameImages(
        id, [for (final file in paths) GameImage(gameId: id, imagePath: file)]);
    final fixture = _GalleryFixture(
        tester, repository, database, temporary, settings, id, paths);
    addTearDown(fixture.dispose);
    await fixture.showAgain();
    return fixture;
  }

  Future<void> showAgain() async {
    final game = (await repository.getGameById(id))!;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(settings),
        gameRepositoryProvider.overrideWithValue(repository),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => ImageManagerDialog(game: game)),
                child: const Text('打开图库'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开图库'));
    await _settle(tester);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await database.close();
    await settings.flush();
    AppSettings.invalidateCache();
    AppPaths.overrideRootDirForTesting(null);
    if (await temporary.exists()) await temporary.delete(recursive: true);
  }
}

class _CategoryFixture {
  final WidgetTester tester;
  AppSettings settings;
  final Database database;
  final Directory temporary;
  final String settingsPath;
  bool _disposed = false;
  final List<Tag> tags;
  final List<String> initialOrder;
  final TagRepository repository;

  _CategoryFixture(this.tester, this.settings, this.database, this.temporary,
      this.tags, this.initialOrder, this.repository, this.settingsPath);

  static Future<_CategoryFixture> create(WidgetTester tester,
      {bool dark = false, bool reduced = false}) async {
    final temporary =
        await Directory.systemTemp.createTemp('hgm-category-reorder-');
    AppPaths.overrideRootDirForTesting(path.join(temporary.path, 'app-data'));
    final settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
    await settings.setBool('reduce_motion', reduced);
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createForTesting(database);
    final repository = TagRepository(database: database);
    final tags = <Tag>[];
    for (var index = 0; index < 10; index++) {
      final tag = Tag(
          name: index.isEven ? '偶数$index' : '奇数$index',
          type: Tag.typeCustom,
          gameCount: 10 - index);
      final id = await repository.insertTag(tag);
      tags.add(tag.copyWith(id: id));
    }
    await settings.setString(
        AppSettings.tagOrderKey,
        jsonEncode({
          Tag.typeCustom: {
            'ids': tags.map((tag) => tag.id.toString()).toList(),
            'mode': 'manual'
          }
        }));
    final fixture = _CategoryFixture(
        tester,
        settings,
        database,
        temporary,
        tags,
        tags.map((tag) => tag.id.toString()).toList(),
        repository,
        path.join(temporary.path, 'settings.json'));
    addTearDown(fixture.dispose);
    await fixture.reopen(dark: dark);
    return fixture;
  }

  List<String> savedOrder() {
    final raw = settings.getString(AppSettings.tagOrderKey);
    if (raw == null) return initialOrder;
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return ((decoded[Tag.typeCustom] as Map)['ids'] as List)
        .whereType<String>()
        .toList();
  }

  bool hiddenPositionsStable(List<String> current) {
    for (var index = 0; index < initialOrder.length; index++) {
      if (index.isOdd && current[index] != initialOrder[index]) return false;
    }
    return true;
  }

  List<String> expectedVisibleSwap() {
    final visible = [
      for (var index = 0; index < 10; index += 2) initialOrder[index]
    ];
    final swapped = [visible[1], visible[0], ...visible.skip(2)];
    var next = 0;
    return [
      for (var index = 0; index < initialOrder.length; index++)
        index.isEven ? swapped[next++] : initialOrder[index]
    ];
  }

  List<String> expectedKeyboardOrder() {
    final result = List<String>.of(initialOrder);
    result.insert(1, result.removeAt(0));
    result.insert(7, result.removeAt(1));
    result.insert(6, result.removeAt(7));
    return result;
  }

  Future<void> reopen({bool dark = false}) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settings.flush();
    final reloaded = await AppSettings.loadFromFileForTest(settingsPath);
    settings = reloaded;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(reloaded),
        tagRepositoryProvider.overrideWithValue(repository),
      ],
      child: MaterialApp(
        theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
        home: const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(body: CategoriesPage())),
      ),
    ));
    await tester.tap(find.text('标签').last);
    await _settle(tester);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await database.close();
    await settings.flush();
    AppSettings.invalidateCache();
    AppPaths.overrideRootDirForTesting(null);
    if (await temporary.exists()) await temporary.delete(recursive: true);
  }
}
