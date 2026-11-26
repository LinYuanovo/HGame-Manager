import 'dart:io';

import 'package:flutter/gestures.dart';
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
import 'package:hgame_manager/ui/pages/games/game_detail_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:window_manager/window_manager.dart';

const _triggerKey = ValueKey('review-preview-trigger');
const _cardKey = ValueKey('review-preview-card');
const _longReview = '一、开场在山谷的小镇。\n二、傍晚的钟声很好听。\n三、街角的小店每天换招牌。\n四、翻过山口就能看见灯塔。\n'
    '五、沿小路前行比直达更有趣。\n六、雨后路面的倒影最漂亮。\n七、旧笔记补全了往事。\n八、同行的人各有选择。\n'
    '九、下一次想走另一条路。\n十、最后一页留给重逢。';

Future<void> waitFor(WidgetTester tester, Finder target) async {
  for (var attempt = 0; attempt < 50 && target.evaluate().isEmpty; attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(target, findsOneWidget);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUp(() => TestWidgetsFlutterBinding.instance.testTextInput.register());
  tearDown(() => TestWidgetsFlutterBinding.instance.testTextInput.unregister());

  Future<_Fixture> fixture(WidgetTester tester, String? review) async {
    final temporary =
        await Directory.systemTemp.createTemp('hgm-review-preview-');
    AppPaths.overrideRootDirForTesting(path.join(temporary.path, 'app-data'));
    final database =
        await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await database.execute('PRAGMA foreign_keys = ON');
    await DatabaseHelper.createForTesting(database);
    final repository = GameRepository(database: database);
    final settings = await AppSettings.loadFromFileForTest(
        path.join(temporary.path, 'settings.json'));
    await settings.setBool('guide_window_hotkeys_enabled', false);
    final folder = Directory(path.join(temporary.path, 'game'));
    await folder.create();
    await repository.insertGame(Game(
        path: folder.path,
        title: '山间来信',
        intro: '沿着海岸的小路拜访三座山村。\n\n旅行手记记录了沿途的见闻，雨停之后，灯塔重新亮了起来。',
        rating: 4.5,
        review: review));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await settings.flush();
      AppSettings.invalidateCache();
      AppPaths.overrideRootDirForTesting(null);
      await database.close();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    return _Fixture(settings, database);
  }

  Future<void> pump(WidgetTester tester, _Fixture fixture,
      {required bool dark, required double scale}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(fixture.settings),
        gameRepositoryProvider
            .overrideWithValue(GameRepository(database: fixture.database)),
        tagRepositoryProvider
            .overrideWithValue(TagRepository(database: fixture.database)),
      ],
      child: MaterialApp(
        theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: const _Host(),
      ),
    ));
    await tester.tap(find.text('打开详情'));
    await waitFor(tester, find.byType(GameDetailDialog));
    await tester.pumpAndSettle();
  }

  Future<TestGesture> hover(WidgetTester tester, Finder trigger) async {
    await tester.ensureVisible(trigger);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(() => gesture.removePointer());
    await gesture.moveTo(tester.getCenter(trigger));
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    await tester.pumpAndSettle();
    return gesture;
  }

  Future<void> leave(WidgetTester tester, TestGesture gesture) async {
    await gesture.moveTo(Offset.zero);
    await tester.pump(GlassConstants.reviewPreviewCloseDelay);
    await tester.pump();
  }

  testWidgets('无评论没有预览入口，浅深色与缩放均不制造评论卡片', (tester) async {
    final data = await fixture(tester, null);
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1280, 900));
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pump(tester, data, dark: false, scale: 1);
    expect(find.byKey(_triggerKey), findsNothing);
    expect(find.byKey(_cardKey), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await pump(tester, data, dark: true, scale: 1.5);
    expect(find.byKey(_triggerKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    for (final narrow in [false, true]) {
      testWidgets('评论预览 ${dark ? '深色' : '浅色'} ${narrow ? '窄窗' : '常用窗'}完整展示并可退层',
          (tester) async {
        final data = await fixture(tester, _longReview);
        final size = narrow ? const Size(1200, 700) : const Size(1400, 900);
        await windowManager.ensureInitialized();
        await windowManager.setSize(size);
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await pump(tester, data, dark: dark, scale: narrow ? 1.5 : 1);
        final trigger = find.byKey(_triggerKey);
        final gesture = await hover(tester, trigger);
        expect(find.byKey(_cardKey), findsOneWidget);
        expect(
            find.descendant(
                of: find.byKey(_cardKey), matching: find.text(_longReview)),
            findsOneWidget);
        final card = tester.getRect(find.byKey(_cardKey));
        final screen = tester.getRect(find.byType(MaterialApp));
        expect(card.left >= screen.left && card.right <= screen.right, isTrue);
        expect(card.top >= screen.top && card.bottom <= screen.bottom, isTrue);
        final anchor = tester.getRect(trigger);
        expect(card.overlaps(anchor), isFalse);
        expect(
            card.bottom <= anchor.top
                ? anchor.top - card.bottom
                : card.top - anchor.bottom,
            closeTo(GlassConstants.spacingSmall, 1));
        expect(tester.widget<Text>(find.text(_longReview)).maxLines,
            LayoutConstants.reviewPreviewMaxLines);
        expect(tester.widget<Text>(find.text(_longReview)).style?.color,
            AppTheme.getTextPrimary(tester.element(trigger)));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byKey(_cardKey), findsNothing);
        expect(find.byType(GameDetailDialog), findsOneWidget);
        await leave(tester, gesture);
      });
    }
  }

  testWidgets('单击完整评论与双击复制互斥，测试通道不接触系统剪贴板', (tester) async {
    final data = await fixture(tester, _longReview);
    final calls = <MethodCall>[];
    var clipboardAvailable = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        calls.add(call);
        if (!clipboardAvailable) throw PlatformException(code: 'fixture-busy');
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pump(tester, data, dark: false, scale: 1);
    final trigger = find.byKey(_triggerKey);
    await tester.ensureVisible(trigger);
    await tester.tap(trigger.hitTestable());
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.byKey(_cardKey), findsNothing);
    expect(
        find.byWidgetPredicate((widget) =>
            widget is TextField && widget.controller?.text == _longReview),
        findsOneWidget);
    expect(calls, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(trigger.hitTestable(), kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapMinTime * 2);
    await tester.tap(trigger.hitTestable(), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    expect(find.text('评论未复制，请检查剪贴板后重试'), findsOneWidget);
    expect(find.text('已复制评论内容'), findsNothing);
    clipboardAvailable = true;
    await tester.tap(trigger.hitTestable(), kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapMinTime * 2);
    await tester.tap(trigger.hitTestable(), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(calls, hasLength(2));
    expect((calls.last.arguments as Map)['text'], _longReview);
    expect(find.text('已复制评论内容'), findsOneWidget);
    expect(find.byKey(_cardKey), findsNothing);
  });

  testWidgets('真实 SQLite 编辑后重开预览只显示新评论，不残留旧内容', (tester) async {
    final data = await fixture(tester, '旧评论仅用于验证不会残留');
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pump(tester, data, dark: false, scale: 1);
    final trigger = find.byKey(_triggerKey);
    await tester.ensureVisible(trigger);
    await tester.tap(trigger.hitTestable());
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    final field = find.byWidgetPredicate((widget) =>
        widget is TextField && widget.controller?.text == '旧评论仅用于验证不会残留');
    expect(field, findsOneWidget);
    await tester.enterText(field, '新的完整评论内容');
    await tester.pump();
    await data.database.execute(
        "CREATE TRIGGER hold_review BEFORE UPDATE OF review ON games BEGIN SELECT RAISE(ABORT, 'fixture'); END");
    await tester.tap(find.text('保存').last);
    await waitFor(tester, find.text('评论未保存，请稍后重试'));
    expect(
        (await GameRepository(database: data.database).getAllGames())
            .single
            .review,
        '旧评论仅用于验证不会残留');
    expect(
        find.byWidgetPredicate((widget) =>
            widget is TextField && widget.controller?.text == '新的完整评论内容'),
        findsOneWidget);
    await data.database.execute('DROP TRIGGER hold_review');
    await tester.tap(find.text('保存').last);
    await tester.pumpAndSettle();
    final saved =
        (await GameRepository(database: data.database).getAllGames()).single;
    expect(saved.review, '新的完整评论内容');
    final gesture = await hover(tester, trigger);
    expect(
        find.descendant(
            of: find.byKey(_cardKey), matching: find.text('新的完整评论内容')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(_cardKey), matching: find.text('旧评论仅用于验证不会残留')),
        findsNothing);
    expect(find.byKey(_cardKey), findsOneWidget);
    await leave(tester, gesture);
    await tester.tap(trigger.hitTestable());
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    final cleared =
        (await GameRepository(database: data.database).getAllGames()).single;
    expect(cleared.review, isNull);
    expect(cleared.rating, 0);
    expect(trigger, findsNothing);
    expect(find.byKey(_cardKey), findsNothing);
  });
}

class _Fixture {
  final AppSettings settings;
  final Database database;

  const _Fixture(this.settings, this.database);
}

class _Host extends ConsumerWidget {
  const _Host();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: TextButton(
        onPressed: () async {
          final game =
              (await ref.read(gameRepositoryProvider).getAllGames()).single;
          if (!context.mounted) return;
          await showAppDialog<void>(
              context: context, builder: (_) => GameDetailDialog(game: game));
        },
        child: const Text('打开详情'),
      ),
    );
  }
}
