import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final dark in [false, true]) {
    testWidgets('${dark ? '深色' : '浅色'}错误反馈使用项目玻璃表面且放大后可键盘重试', (tester) async {
      var attempts = 0;
      await tester.pumpWidget(MaterialApp(
        theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!),
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 320,
                    height: 360,
                    child: StatefulBuilder(
                        builder: (context, update) => attempts == 0
                            ? AppLoadError(
                                message: '读取失败，请检查目录后重试。',
                                onRetry: () => update(() => attempts++))
                            : const Text('已恢复'))))),
      ));
      await tester.pumpAndSettle();
      final message = find.text('读取失败，请检查目录后重试。');
      final card = find.byType(GlassContainer);
      final button = find.widgetWithText(OutlinedButton, '重试');
      expect(card, findsOneWidget);
      final bounds = tester.getRect(card);
      final textBounds = tester.getRect(message);
      final actionBounds = tester.getRect(button);
      expect(bounds.contains(textBounds.center), isTrue);
      expect(bounds.contains(actionBounds.center), isTrue);
      expect(actionBounds.top, greaterThan(textBounds.bottom));
      expect(tester.widget<Text>(message).style?.color,
          AppTheme.getTextPrimary(tester.element(message)));
      expect(tester.widget<Icon>(find.byIcon(Icons.error_outline)).color,
          AppTheme.errorColor);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(attempts, 1);
      expect(find.text('已恢复'), findsOneWidget);
      expect(card, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('${dark ? '深色' : '浅色'}真实弹窗内的操作提示可用键盘，长文案不遮挡关闭', (tester) async {
      var calls = 0;
      final trigger = FocusNode();
      addTearDown(trigger.dispose);
      await tester.pumpWidget(MaterialApp(
          theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!),
          home: Scaffold(
              body: Builder(
                  builder: (host) => TextButton(
                      onPressed: () => showGlassDialog<void>(
                          context: host,
                          child: Builder(
                              builder: (dialog) => TextButton(
                                  focusNode: trigger,
                                  autofocus: true,
                                  onPressed: () => AppTheme.showGlassToast(
                                      dialog,
                                      message: '当前资料已保留。可前往设置调整下一次操作的确认方式。',
                                      actionLabel: '前往设置',
                                      onAction: () => calls++),
                                  child: const Text('显示提示')))),
                      child: const Text('打开表单'))))));
      await tester.tap(find.text('打开表单'));
      await tester.pumpAndSettle();
      if (!trigger.hasFocus) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(trigger.hasFocus, isTrue, reason: '先用键盘聚焦弹窗内的触发按钮');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final action = find.byKey(const ValueKey('glass-toast-action'));
      final close = find.byKey(const ValueKey('glass-toast-close'));
      final card =
          find.ancestor(of: action, matching: find.byType(GlassContainer));
      expect(trigger.hasFocus, isTrue);
      expect(action.hitTestable(), findsOneWidget);
      expect(close.hitTestable(), findsOneWidget);
      expect(tester.getRect(card).contains(tester.getCenter(close)), isTrue);
      expect(tester.getRect(action).overlaps(tester.getRect(close)), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(action).focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(trigger.hasFocus, isTrue);
      expect(find.text('显示提示'), findsOneWidget);
      expect(close, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
