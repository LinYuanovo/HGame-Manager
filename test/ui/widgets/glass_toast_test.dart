import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';

final _action = find.byKey(const ValueKey('glass-toast-action'));
final _close = find.byKey(const ValueKey('glass-toast-close'));

Future<BuildContext> _host(WidgetTester tester,
    [Widget child = const SizedBox()]) async {
  late BuildContext host;
  await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme(),
      home: Scaffold(body: Builder(builder: (context) {
        host = context;
        return Center(child: child);
      }))));
  return host;
}

void main() {
  testWidgets('完成消息、操作文字及关闭图标同排且垂直居中', (tester) async {
    final context = await _host(tester);
    const message = '刮削完成，4 项待确认';
    final remove = AppTheme.showGlassToast(context,
        message: message, actionLabel: '查看结果', onAction: () {});
    await tester.pumpAndSettle();
    final text = tester.getRect(find.text(message));
    final action = tester.getRect(find.text('查看结果'));
    expect(action.left, greaterThan(text.right));
    for (final child in [
      action,
      tester.getRect(find.byIcon(Icons.close)),
      tester.getRect(find.byIcon(Icons.check_circle))
    ]) {
      expect(child.center.dy, closeTo(text.center.dy, 1));
    }
    remove();
    await tester.pump();
  });

  testWidgets('普通错误提示使用错误图标且不拦截输入', (tester) async {
    final context = await _host(tester);
    final remove = AppTheme.showGlassToast(context,
        message: '测试失败', iconColor: AppTheme.errorColor);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(
        find.ancestor(
            of: find.text('测试失败'), matching: find.byType(IgnorePointer)),
        findsWidgets);
    remove();
    await tester.pump();
  });
  testWidgets('短提示替换，不遮盖先来的操作；取消排队项和重复关闭均安全', (tester) async {
    final context = await _host(tester);
    void status(String message) =>
        AppTheme.showGlassToast(context, message: message);
    var clicks = 0;
    VoidCallback action(String message) => AppTheme.showGlassToast(context,
        message: message, actionLabel: '执行', onAction: () => clicks++);
    status('第一条');
    status('第二条');
    await tester.pump();
    expect(find.text('第一条'), findsNothing);
    expect(find.text('第二条'), findsOneWidget);
    final first = action('任务甲');
    status('较早状态');
    final cancelled = action('撤回的任务');
    action('任务乙');
    status('最新状态');
    cancelled();
    cancelled();
    await tester.pumpAndSettle();
    expect(find.text('任务甲'), findsOneWidget);
    expect(find.text('任务乙'), findsNothing);
    await tester.tap(_action);
    await tester.pumpAndSettle();
    expect(clicks, 1);
    expect(find.text('任务乙'), findsOneWidget);
    first();
    await tester.tap(_close);
    await tester.pumpAndSettle();
    expect(find.text('最新状态'), findsOneWidget);
    expect(find.text('较早状态'), findsNothing);
    await tester.pump(GlassConstants.toastStatusDuration);
    await tester.pump();
    expect(find.text('最新状态'), findsNothing);
    expect(clicks, 1);
  });

  testWidgets('键盘触发不抢焦点，Tab进入后不超时，操作或关闭后回焦', (tester) async {
    final trigger = FocusNode();
    addTearDown(trigger.dispose);
    var clicks = 0;
    late BuildContext context;
    context = await _host(
        tester,
        TextButton(
            autofocus: true,
            focusNode: trigger,
            onPressed: () => AppTheme.showGlassToast(context,
                message: '设置提示',
                actionLabel: '前往设置',
                duration: const Duration(seconds: 1),
                onAction: () => clicks++),
            child: const Text('触发')));
    await tester.pumpAndSettle();
    for (final close in [false, true]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(trigger.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
          tester.widget<OutlinedButton>(_action).focusNode!.hasFocus, isTrue);
      if (close) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(tester.widget<IconButton>(_close).focusNode!.hasFocus, isTrue);
      }
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('设置提示'), findsOneWidget);
      await tester.sendKeyEvent(
          close ? LogicalKeyboardKey.escape : LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('设置提示'), findsNothing);
      expect(trigger.hasFocus, isTrue);
      expect(clicks, 1);
    }
  });

  testWidgets('鼠标悬停暂停，离开后恢复并到期移除', (tester) async {
    final context = await _host(tester);
    AppTheme.showGlassToast(context,
        message: '悬停样例',
        actionLabel: '查看',
        onAction: () {},
        duration: const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(_action));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('悬停样例'), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('悬停样例'), findsNothing);
    await mouse.removePointer();
  });

  testWidgets('退出所属弹窗清除排队操作，关闭后产生的成功结果仍展示', (tester) async {
    final context = await _host(tester);
    showGlassDialog<void>(
        context: context,
        child: Builder(
            builder: (dialog) => TextButton(
                onPressed: () {
                  AppTheme.showGlassToast(dialog,
                      message: '第一个操作', actionLabel: '查看', onAction: () {});
                  AppTheme.showGlassToast(dialog,
                      message: '迟到的操作', actionLabel: '查看', onAction: () {});
                },
                child: const Text('创建操作'))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('创建操作'));
    await tester.pumpAndSettle();
    expect(find.text('第一个操作'), findsOneWidget);
    final dialog = tester.element(find.text('创建操作'));
    Navigator.of(dialog).pop();
    AppTheme.showGlassToast(dialog, message: '已保存');
    await tester.pumpAndSettle();
    expect(find.text('第一个操作'), findsNothing);
    expect(find.text('迟到的操作'), findsNothing);
    expect(find.text('已保存'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  });
}
