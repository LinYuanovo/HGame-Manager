import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/database/database_helper.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/repositories/game_repository.dart';
import 'package:hgame_manager/core/repositories/tag_repository.dart';
import 'package:hgame_manager/core/services/game_data_migration_service.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/game_data_paths.dart';
import 'package:hgame_manager/ui/pages/games/game_detail_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/picture_motion.dart';
import 'package:hgame_manager/ui/widgets/tag_input_dialog.dart';
import 'package:hgame_manager/ui/controllers/window_controller.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 100 && !condition(); attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(condition(), isTrue, reason: '等待详情编辑界面超时');
}

Finder _titleField() => find.byKey(const ValueKey('detail-title-field'));
Finder _saveButton() => find.byKey(const ValueKey('detail-save-button'));
Finder _cancelButton() => find.byKey(const ValueKey('detail-cancel-button'));

String _editorText(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

Future<void> _typeIn(WidgetTester tester, Finder field, String value) async {
  await Scrollable.ensureVisible(tester.element(field), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(field.hitTestable());
  await tester.pumpAndSettle();
  await tester.enterText(field, value);
  await tester.pump();
  expect(_editorText(tester, field), value);
}

class _FailingSaveRepository extends GameRepository {
  _FailingSaveRepository({required Database database})
      : super(database: database);
  bool fail = false;
  bool failPageRefreshAfterCommit = false;
  int? _readsAfterCommit;
  Completer<void>? nextRead;

  @override
  Future<Game?> getGameById(int id) async {
    final game = await super.getGameById(id);
    if (_readsAfterCommit == 1) {
      _readsAfterCommit = null;
      throw StateError('回读失败');
    }
    if (_readsAfterCommit == 0) _readsAfterCommit = 1;
    final read = nextRead;
    nextRead = null;
    read?.complete();
    return game;
  }

  @override
  Future<void> updateGameWithTags(Game game,
      {String? oldPath, Future<void> Function()? beforeCommit}) async {
    if (fail) {
      throw StateError('虚构保存失败 https://user:secret@example.test/private');
    }
    await super
        .updateGameWithTags(game, oldPath: oldPath, beforeCommit: beforeCommit);
    if (failPageRefreshAfterCommit) _readsAfterCommit = 0;
  }
}

class _DelayedMigration extends GameDataMigrationService {
  final ready = Completer<GameDataMigrationResult>();

  @override
  Future<GameDataMigrationResult> migrateGameDirectory(String gamePath,
          {int? gameId, bool logNoop = true}) =>
      ready.future;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUp(() => TestWidgetsFlutterBinding.instance.testTextInput.register());
  tearDown(() => TestWidgetsFlutterBinding.instance.testTextInput.unregister());

  Future<({GameRepository repository, int id})> pumpDetail(WidgetTester tester,
      {bool withImage = false,
      _DelayedMigration? migration,
      ThemeData? theme}) async {
    final temporary =
        await Directory.systemTemp.createTemp('hgm_detail_draft_');
    AppPaths.overrideRootDirForTesting(path.join(temporary.path, 'app-data'));
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    final repository = _FailingSaveRepository(database: database);
    final tags = TagRepository(database: database);
    final settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
    await settings.setBool('guide_window_hotkeys_enabled', false);
    final folder = Directory(path.join(temporary.path, 'game'));
    await folder.create();
    final id = await repository.insertGame(Game(
        path: folder.path,
        title: '合成标题',
        customTitle: '合成标题',
        version: '原版本',
        maker: '原厂商',
        gameLauncher: '原启动器.exe',
        downloadUrl: 'https://example.test/download',
        intro: '原简介',
        guide: '原攻略',
        sourceUrl: 'https://example.test/old'));
    var game = (await repository.getGameById(id))!;
    if (withImage) {
      final image = File(path.join(folder.path, 'synthetic.png'));
      await image.writeAsBytes(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAGAAAABACAIAAABqVuVZAAAAmElEQVR4nO3QMQHAIADAMJhZfPBgewqgBpK3X+faZ3D3PRoGNYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwKBgUDAoGBYOCQcGgYFAwaLz9OGYB8H6wmcwAAAAASUVORK5CYII='));
      await repository
          .setGameImages(id, [GameImage(gameId: id, imagePath: image.path)]);
      game = (await repository.getGameById(id))!;
      await repository.updateGameWithTags(
          game.copyWith(intro: '前文\n[图片:${image.path}]\n后文'));
      game = (await repository.getGameById(id))!;
    }
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    final host = MaterialApp(
      theme: theme,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => GameDetailDialog(game: game),
            ),
            child: const Text('详情宿主'),
          ),
        ),
      ),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(settings),
        gameRepositoryProvider.overrideWithValue(repository),
        tagRepositoryProvider.overrideWithValue(tags),
        if (migration != null)
          gameDataMigrationServiceProvider.overrideWithValue(migration),
      ],
      child: host,
    ));
    await tester.tap(find.text('详情宿主'));
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.binding.setSurfaceSize(null);
      await settings.flush();
      AppSettings.invalidateCache();
      AppPaths.overrideRootDirForTesting(null);
      await database.close();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    return (repository: repository, id: id);
  }

  Future<void> editTitle(WidgetTester tester, String title) async {
    await tester.ensureVisible(_titleField());
    await tester.enterText(_titleField(), title);
    await tester.pump();
  }

  testWidgets('编辑取消先继续后放弃，只退编辑不退出详情且数据库不变', (tester) async {
    final fixture = await pumpDetail(tester);
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await editTitle(tester, '草稿标题');
    await tester.tap(_cancelButton());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-continue')));
    await tester.pumpAndSettle();
    expect(_editorText(tester, _titleField()), '草稿标题');
    expect(find.byType(GameDetailDialog), findsOneWidget);
    await tester.tap(_cancelButton());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('draft-discard')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('编辑'), findsOneWidget);
    expect(find.text('保存修改'), findsNothing);
    expect((await fixture.repository.getGameById(fixture.id))?.title, '合成标题');
  });

  testWidgets('标题修改后改回初值，取消与 X/Esc 均不再询问', (tester) async {
    await pumpDetail(tester);
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await editTitle(tester, '临时变化');
    await editTitle(tester, '合成标题');
    await tester.tap(_cancelButton());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsNothing);
    await tester.tap(find.byTooltip('关闭 (ESC)'));
    await tester.pumpAndSettle();
    expect(find.byType(GameDetailDialog), findsNothing);
  });

  testWidgets('有草稿的 Esc 只给放弃选择，继续后仍可保存', (tester) async {
    await pumpDetail(tester);
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await editTitle(tester, 'Esc 草稿');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsOneWidget);
    expect(find.byType(GameDetailDialog), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-continue')));
    await tester.pumpAndSettle();
    expect(_editorText(tester, _titleField()), 'Esc 草稿');
  });

  testWidgets('保存失败保留草稿，成功重试后无取消询问', (tester) async {
    final fixture = await pumpDetail(tester);
    final repository = fixture.repository as _FailingSaveRepository;
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await editTitle(tester, '失败草稿');
    repository.fail = true;
    await tester.tap(_saveButton());
    await _waitFor(
        tester,
        () => find
            .byKey(const ValueKey('detail-save-error'))
            .evaluate()
            .isNotEmpty);
    expect(find.textContaining('secret'), findsNothing);
    expect(find.textContaining('example.test/private'), findsNothing);
    expect(_editorText(tester, _titleField()), '失败草稿');
    expect(find.text('保存修改'), findsOneWidget);
    expect((await repository.getGameById(fixture.id))?.title, '合成标题');
    await tester.pump(const Duration(seconds: 3));
    expect(find.byKey(const ValueKey('detail-save-error')), findsOneWidget);
    repository.fail = false;
    await tester.tap(_saveButton());
    await _waitFor(tester,
        () => find.byTooltip('关闭 (ESC)').hitTestable().evaluate().isNotEmpty);
    expect((await repository.getGameById(fixture.id))?.title, '失败草稿');
    await tester.tap(find.byTooltip('关闭 (ESC)'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsNothing);
    expect(find.byType(GameDetailDialog), findsNothing);
  });

  for (final key in [
    'detail-version-field',
    'detail-maker-field',
    'detail-source-field',
    'detail-launcher-field',
    'detail-download-field',
  ]) {
    testWidgets('提交字段 $key 修改后询问，改回不询问', (tester) async {
      await pumpDetail(tester);
      await tester.tap(find.byTooltip('编辑'));
      await tester.pumpAndSettle();
      final field = find.byKey(ValueKey(key));
      final original = _editorText(tester, field);
      await _typeIn(tester, field, '合成草稿');
      await tester.tap(_cancelButton());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('draft-continue')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-continue')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('draft-continue')), findsNothing,
          reason: '继续后应先关闭弃稿窗');
      await _typeIn(tester, field, original);
      await tester.tap(_cancelButton());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('draft-continue')), findsNothing);
      expect(find.byType(GameDetailDialog), findsOneWidget);
    });
  }

  testWidgets('同步重命名与编辑标签的草稿都受取消确认保护，标签可保存', (tester) async {
    final fixture = await pumpDetail(tester);
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await editTitle(tester, '待改名');
    await tester
        .ensureVisible(find.byKey(const ValueKey('sync-game-folder-name')));
    await tester.tap(find.byKey(const ValueKey('sync-game-folder-name')));
    await tester.pumpAndSettle();
    await tester.tap(_cancelButton());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-continue')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('add-game-tags')));
    await tester.tap(find.byKey(const ValueKey('add-game-tags')));
    await tester.pumpAndSettle();
    expect(find.byType(TagInputDialog), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('tag-input')), '合成标签');
    await tester.tap(find.byKey(const ValueKey('tag-complete')));
    await tester.pumpAndSettle();
    await tester.tap(_saveButton());
    await _waitFor(
        tester, () => find.byTooltip('编辑').hitTestable().evaluate().isNotEmpty);
    expect(
        (await fixture.repository.getGameById(fixture.id))
            ?.tags
            .map((tag) => tag.name),
        contains('合成标签'));
  });

  testWidgets('版本修改可保存并按规则重命名目录', (tester) async {
    final fixture = await pumpDetail(tester);
    final before = (await fixture.repository.getGameById(fixture.id))!;
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await _typeIn(
        tester, find.byKey(const ValueKey('detail-version-field')), '已写入版本');
    await tester
        .tap(find.byKey(const ValueKey('detail-save-and-rename-button')));
    await _waitFor(
        tester, () => find.byTooltip('编辑').hitTestable().evaluate().isNotEmpty);

    final saved = (await fixture.repository.getGameById(fixture.id))!;
    final expectedPath =
        path.join(path.dirname(before.path), '[原厂商] 合成标题 已写入版本');
    expect(saved.version, '已写入版本');
    expect(saved.path, expectedPath);
    expect(await Directory(expectedPath).exists(), isTrue);
    expect(
        jsonDecode(await GameDataPaths.metadataFile(expectedPath)
            .readAsString())['version'],
        '已写入版本');

    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await _typeIn(
        tester, find.byKey(const ValueKey('detail-version-field')), '');
    await tester
        .tap(find.byKey(const ValueKey('detail-save-and-rename-button')));
    await _waitFor(
        tester, () => find.byTooltip('编辑').hitTestable().evaluate().isNotEmpty);

    final cleared = (await fixture.repository.getGameById(fixture.id))!;
    final clearedPath = path.join(path.dirname(before.path), '[原厂商] 合成标题');
    expect(cleared.version, isNull);
    expect(cleared.path, clearedPath);
    expect(await Directory(clearedPath).exists(), isTrue);
    expect(
        jsonDecode(await GameDataPaths.metadataFile(clearedPath)
            .readAsString())['version'],
        isNull);
  }, skip: !Platform.isWindows);

  for (final dark in [false, true]) {
    testWidgets('详情编辑操作按钮可见边界和圆角一致（${dark ? '深色' : '浅色'}）', (tester) async {
      await pumpDetail(tester,
          theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme());
      await tester.tap(find.byTooltip('编辑'));
      final rename =
          find.byKey(const ValueKey('detail-save-and-rename-button'));
      await _waitFor(tester, () => rename.evaluate().isNotEmpty);
      await tester.pumpAndSettle();

      Finder surface(Finder button) =>
          find.descendant(of: button, matching: find.byType(Material)).first;
      final save = tester.getRect(surface(_saveButton()));
      for (final button in [_cancelButton(), rename, _saveButton()]) {
        final face = surface(button);
        final bounds = tester.getRect(face);
        expect(bounds.top, closeTo(save.top, 0.5));
        expect(bounds.bottom, closeTo(save.bottom, 0.5));
        expect(
            tester.widget<Material>(face).shape,
            isA<RoundedRectangleBorder>().having((shape) => shape.borderRadius,
                '圆角', BorderRadius.circular(GlassConstants.radiusMedium)));
      }
    });
  }

  for (final section in ['intro', 'guide']) {
    testWidgets('${section == 'intro' ? '正文' : '攻略'}编辑改回不提示，保存真实入库',
        (tester) async {
      final fixture = await pumpDetail(tester);
      await tester.tap(find.byTooltip('编辑'));
      await tester.pumpAndSettle();
      if (section == 'guide') {
        await tester.tap(find.text('攻略'));
        await tester.pumpAndSettle();
      }
      final editor = find.byKey(ValueKey('detail-$section-editor'));
      final field =
          find.descendant(of: editor, matching: find.byType(TextField));
      await tester.ensureVisible(field);
      final original = _editorText(tester, field);
      await _typeIn(tester, field, '合成新内容');
      await tester.tap(_cancelButton());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('draft-continue')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('draft-continue')));
      await tester.pumpAndSettle();
      await _typeIn(tester, field, original);
      await tester.tap(_cancelButton());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('draft-continue')), findsNothing);
      await tester.tap(find.byTooltip('编辑'));
      await tester.pumpAndSettle();
      if (section == 'guide') {
        await tester.tap(find.text('攻略'));
        await tester.pumpAndSettle();
      }
      await _typeIn(tester, field, '已保存内容');
      await tester.tap(_saveButton());
      await _waitFor(tester,
          () => find.byTooltip('编辑').hitTestable().evaluate().isNotEmpty);
      final saved = await fixture.repository.getGameById(fixture.id);
      expect(section == 'intro' ? saved?.intro : saved?.guide, '已保存内容');
    });
  }

  testWidgets('已写库后页面回读失败，显示核对提示而不要求再次保存', (tester) async {
    final fixture = await pumpDetail(tester);
    final repository = fixture.repository as _FailingSaveRepository;
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await _typeIn(
        tester, find.byKey(const ValueKey('detail-version-field')), '已写入版本');
    repository.failPageRefreshAfterCommit = true;
    await tester.tap(_saveButton());
    final warning = find.text('游戏资料已保存，后续处理未完成，请重新打开详情核对');
    await _waitFor(tester, () => warning.evaluate().isNotEmpty);
    expect(_saveButton(), findsNothing);
    expect((await repository.getGameById(fixture.id))!.version, '已写入版本');
    await tester.tap(find.byTooltip('关闭 (ESC)'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsNothing);
  });

  testWidgets('旧目录迁移迟到不覆盖正在编辑的正文', (tester) async {
    final migration = _DelayedMigration();
    final fixture = await pumpDetail(tester, migration: migration);
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    final field = find.descendant(
        of: find.byKey(const ValueKey('detail-intro-editor')),
        matching: find.byType(TextField));
    await _typeIn(tester, field, '待保存正文');
    final repository = fixture.repository as _FailingSaveRepository;
    final read = repository.nextRead = Completer<void>();
    migration.ready.complete(GameDataMigrationResult.none);
    await _waitFor(tester, () => read.isCompleted);
    await tester.pumpAndSettle();
    expect(_editorText(tester, field), '待保存正文');
    await tester.tap(_cancelButton());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsOneWidget);
  });

  testWidgets('有草稿时 Esc 先关闭图片预览，再决定编辑退出', (tester) async {
    await pumpDetail(tester, withImage: true);
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await editTitle(tester, '图片旁草稿');
    final galleryImage = find.byWidgetPredicate((widget) =>
        widget is PictureOrigin &&
        widget.identity.toString().endsWith('synthetic.png') &&
        widget.onOpen != null);
    await Scrollable.ensureVisible(tester.element(galleryImage.last),
        alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(galleryImage.hitTestable().last);
    await tester.pumpAndSettle();
    expect(find.text('1 / 1'), findsOneWidget);
    var closeCount = 0;
    Future<void> closeWindow() async {
      closeCount++;
    }

    WindowController.setCloseBlocked(false);
    await WindowController.runCloseIfAllowed(closeWindow);
    await tester.pumpAndSettle();
    expect(closeCount, 0);
    expect(find.text('1 / 1'), findsNothing);
    expect(find.byType(GameDetailDialog), findsOneWidget);
    expect(_editorText(tester, _titleField()), '图片旁草稿');
    expect(find.byKey(const ValueKey('draft-continue')), findsNothing);
    await tester.tap(galleryImage.hitTestable().last);
    await tester.pumpAndSettle();
    expect(find.text('1 / 1'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsNothing);
    expect(find.byType(GameDetailDialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-continue')), findsOneWidget);
  });

  testWidgets('草稿确认弹窗点击保存并关闭后落盘并退出详情', (tester) async {
    final fixture = await pumpDetail(tester);
    await tester.tap(find.byTooltip('编辑'));
    await tester.pumpAndSettle();
    await editTitle(tester, '弹窗保存关闭标题');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    const evidenceDir = String.fromEnvironment('DRAFT_DIALOG_EVIDENCE');
    if (evidenceDir.isNotEmpty) {
      final dialogFinder = find.byKey(const ValueKey('draft-dialog'));
      final dialogBox = tester.renderObject(dialogFinder) as RenderBox;
      RenderRepaintBoundary? boundary;
      tester.element(dialogFinder).visitAncestorElements((el) {
        if (el.renderObject is RenderRepaintBoundary) {
          boundary = el.renderObject as RenderRepaintBoundary;
          return false;
        }
        return true;
      });
      if (boundary != null) {
        final rect = MatrixUtils.transformRect(
          dialogBox.getTransformTo(boundary),
          Offset.zero & dialogBox.size,
        ).inflate(24);
        final full = await boundary!.toImage();
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawImageRect(
          full,
          rect,
          Offset.zero & rect.size,
          Paint(),
        );
        final pic = recorder.endRecording();
        final cropped =
            await pic.toImage(rect.width.ceil(), rect.height.ceil());
        final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
        await Directory(evidenceDir).create(recursive: true);
        await File(path.join(evidenceDir, 'draft-dialog-after.png'))
            .writeAsBytes(data!.buffer.asUint8List());
        cropped.dispose();
        pic.dispose();
        full.dispose();
      }
    }

    expect(find.byKey(const ValueKey('draft-save')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-save')));
    await _waitFor(
        tester, () => find.byType(GameDetailDialog).evaluate().isEmpty);
    final saved = await fixture.repository.getGameById(fixture.id);
    expect(saved?.title, '弹窗保存关闭标题');
  });
}
