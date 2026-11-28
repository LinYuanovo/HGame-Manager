import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/review_preview_button.dart';

const _trigger = ValueKey('review-preview-trigger');
const _card = ValueKey('review-preview-card');
const _review = '这是一段用于验证预览时机的虚构评论内容。';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpButton(
    WidgetTester tester, {
    String review = _review,
    VoidCallback? onTap,
    VoidCallback? onDoubleTap,
  }) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme(),
      home: Scaffold(
        body: Center(
          child: ReviewPreviewButton(
            review: review,
            onTap: onTap ?? () {},
            onDoubleTap: onDoubleTap ?? () {},
          ),
        ),
      ),
    ));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(GlassConstants.reviewPreviewOpenDelay +
          GlassConstants.reviewPreviewCloseDelay);
    });
  }

  Future<TestGesture> hoverTrigger(WidgetTester tester) async {
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(() => gesture.removePointer());
    await gesture.moveTo(tester.getCenter(find.byKey(_trigger)));
    await tester.pump();
    return gesture;
  }

  testWidgets('扫过不开，停留后打开，离开宽限内返回保持', (tester) async {
    await pumpButton(tester);
    final gesture = await hoverTrigger(tester);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay ~/ 2);
    expect(find.byKey(_card), findsNothing);
    await gesture.moveTo(Offset.zero);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    expect(find.byKey(_card), findsNothing);
    await gesture.moveTo(tester.getCenter(find.byKey(_trigger)));
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    expect(find.byKey(_card), findsOneWidget);
    await gesture.moveTo(Offset.zero);
    await tester.pump(GlassConstants.reviewPreviewCloseDelay ~/ 2);
    expect(find.byKey(_card), findsOneWidget);
    await gesture.moveTo(tester.getCenter(find.byKey(_trigger)));
    await tester.pump(GlassConstants.reviewPreviewCloseDelay);
    expect(find.byKey(_card), findsOneWidget);
  });

  testWidgets('移入预览卡保持，离开后按宽限关闭', (tester) async {
    await pumpButton(tester);
    final gesture = await hoverTrigger(tester);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    expect(find.byKey(_card), findsOneWidget);
    await gesture.moveTo(tester.getCenter(find.byKey(_card)));
    await tester.pump(GlassConstants.reviewPreviewCloseDelay);
    expect(find.byKey(_card), findsOneWidget);
    await gesture.moveTo(Offset.zero);
    await tester.pump(GlassConstants.reviewPreviewCloseDelay);
    expect(find.byKey(_card), findsNothing);
  });

  testWidgets('焦点打开预览，Esc 优先关闭，Enter 打开完整评论', (tester) async {
    var opened = 0;
    await pumpButton(tester, onTap: () => opened++);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNotNull);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    expect(find.byKey(_card), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byKey(_card), findsNothing);
    expect(opened, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('单击与双击分别只触发一次对应动作', (tester) async {
    var single = 0;
    var doubleTapCount = 0;
    await pumpButton(
      tester,
      onTap: () => single++,
      onDoubleTap: () => doubleTapCount++,
    );
    await tester.tap(find.byKey(_trigger));
    await tester.pump(kDoubleTapTimeout);
    expect(single, 1);
    expect(doubleTapCount, 0);
    await tester.tap(find.byKey(_trigger));
    await tester.pump(kDoubleTapMinTime * 2);
    await tester.tap(find.byKey(_trigger));
    await tester.pump(kDoubleTapTimeout);
    expect(doubleTapCount, 1);
    expect(single, 1);
  });

  testWidgets('空白评论不提供预览卡', (tester) async {
    await pumpButton(tester, review: '   ');
    final gesture = await hoverTrigger(tester);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    expect(find.byKey(_card), findsNothing);
    await gesture.moveTo(Offset.zero);
  });

  testWidgets('滚动卸载与解除焦点后无预览和延迟残留', (tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme(),
      home: Scaffold(
        body: ListView(
          children: [
            ReviewPreviewButton(
                review: _review, onTap: () {}, onDoubleTap: () {}),
            const SizedBox(height: 1600),
          ],
        ),
      ),
    ));
    final gesture = await hoverTrigger(tester);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay ~/ 2);
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    expect(find.byKey(_trigger), findsNothing);
    expect(find.byKey(_card), findsNothing);
    await gesture.removePointer();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(GlassConstants.reviewPreviewOpenDelay +
        GlassConstants.reviewPreviewCloseDelay);
    expect(tester.takeException(), isNull);
  });

  testWidgets('底部锚点向上翻转且预览留在窄视口内', (tester) async {
    tester.view.physicalSize = const Size(420, 260);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12, right: 8),
            child: ReviewPreviewButton(
                review: _review, onTap: () {}, onDoubleTap: () {}),
          ),
        ),
      ),
    ));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(GlassConstants.reviewPreviewOpenDelay +
          GlassConstants.reviewPreviewCloseDelay);
    });
    final gesture = await hoverTrigger(tester);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    expect(find.byKey(_card), findsOneWidget);
    final anchor = tester.getRect(find.byKey(_trigger));
    final card = tester.getRect(find.byKey(_card));
    expect(card.bottom, lessThanOrEqualTo(anchor.top));
    expect(card.left, greaterThanOrEqualTo(0));
    expect(card.right, lessThanOrEqualTo(420));
    expect(card.top, greaterThanOrEqualTo(0));
    await gesture.moveTo(Offset.zero);
  });

  testWidgets('预览跟随滚动，锚点离开滚动视口即收起且不会留下孤卡', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final content = SingleChildScrollView(
        controller: scroll,
        child: Column(children: [
          const SizedBox(height: 80),
          ReviewPreviewButton(
              review: _review, onTap: () {}, onDoubleTap: () {}),
          const SizedBox(height: 1000),
        ]));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(width: 500, height: 240, child: content)))));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    await tester.pumpAndSettle();
    final initial = tester.getRect(find.byKey(_card));
    scroll.jumpTo(40);
    await tester.pumpAndSettle();
    final moved = tester.getRect(find.byKey(_card));
    expect(initial.top - moved.top, closeTo(40, 1));
    scroll.jumpTo(500);
    await tester.pumpAndSettle();
    expect(find.byKey(_trigger, skipOffstage: false), findsOneWidget);
    expect(find.byKey(_card), findsNothing);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    expect(find.byKey(_card), findsNothing);
  });

  testWidgets('减弱动效保留停留判断，出现时文字立即可读', (tester) async {
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!),
        home: Scaffold(
            body: Center(
                child: ReviewPreviewButton(
                    review: _review, onTap: () {}, onDoubleTap: () {})))));
    await hoverTrigger(tester);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay ~/ 2);
    expect(find.byKey(_card), findsNothing);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    final opacity = tester
        .widget<FadeTransition>(find
            .ancestor(
                of: find.byKey(_card), matching: find.byType(FadeTransition))
            .first)
        .opacity
        .value;
    expect(opacity, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('详情被新路由盖住会清理预览，返回时不遗留悬浮层', (tester) async {
    await pumpButton(tester);
    final mouse = await hoverTrigger(tester);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    await tester.pumpAndSettle();
    expect(find.byKey(_card), findsOneWidget);
    final host = tester.element(find.byKey(_trigger));
    final upper =
        showGlassDialog<void>(context: host, child: const Text('另一层表单'));
    await tester.pumpAndSettle();
    expect(find.text('另一层表单'), findsOneWidget);
    expect(find.byKey(_card), findsNothing);
    await mouse.moveTo(Offset.zero);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await upper;
    expect(find.byKey(_trigger), findsOneWidget);
    expect(find.byKey(_card), findsNothing);
  });

  testWidgets('Esc 只关闭预览，第二次 Esc 返回宿主且点击后不重开', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => showGlassDialog<void>(
                        context: context,
                        child: Center(
                            child: ReviewPreviewButton(
                                review: _review,
                                onTap: () => taps++,
                                onDoubleTap: () {}))),
                    child: const Text('打开详情样例'))))));
    await tester.tap(find.text('打开详情样例'));
    await tester.pumpAndSettle();
    final mouse = await hoverTrigger(tester);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    expect(find.byKey(_card), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byKey(_card), findsNothing);
    expect(find.byKey(_trigger), findsOneWidget);
    await tester.tap(find.byKey(_trigger));
    await tester.pump(kDoubleTapTimeout);
    expect(taps, 1);
    await tester.pump(GlassConstants.reviewPreviewOpenDelay);
    expect(find.byKey(_card), findsNothing);
    await mouse.moveTo(Offset.zero);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(_trigger), findsNothing);
    expect(find.text('打开详情样例'), findsOneWidget);
  });
}
