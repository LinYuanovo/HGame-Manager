import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/ui/controllers/window_controller.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/draft_exit_guard.dart';

Future<void> _open(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
    return Scaffold(
        body: TextButton(
      onPressed: () => showGlassDialog<void>(context: context, child: child),
      child: const Text('打开表单'),
    ));
  })));
  await tester.tap(find.text('打开表单'));
  await tester.pumpAndSettle();
}

Widget _editor(String title) =>
    SizedBox(width: 260, height: 160, child: Center(child: Text(title)));

void main() {
  final keep = find.byKey(const ValueKey('draft-continue'));
  final discard = find.byKey(const ValueKey('draft-discard'));

  testWidgets('遮罩、Esc 和返回走同一个退出决定，继续不会丢稿', (tester) async {
    var cleanup = 0;
    final key = GlobalKey<DraftExitGuardState>();
    await _open(
        tester,
        DraftExitGuard(
            key: key,
            subject: '样例',
            isDirty: () => true,
            isBusy: () => false,
            onDiscard: () async {
              cleanup++;
            },
            child: _editor('样例编辑器')));
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(keep, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(keep, findsNothing);
    expect(find.text('样例编辑器'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(keep);
    await tester.pumpAndSettle();
    expect(cleanup, 0);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(discard, findsOneWidget);
    key.currentState!.requestClose();
    await tester.pumpAndSettle();
    expect(discard, findsOneWidget);
    await tester.tap(discard);
    await tester.pumpAndSettle();
    expect(cleanup, 1);
    expect(find.text('样例编辑器'), findsNothing);
  });

  for (final dark in [false, true]) {
    testWidgets('${dark ? '深色' : '浅色'}草稿确认窗使用玻璃样式并支持键盘焦点', (tester) async {
      final key = GlobalKey<DraftExitGuardState>();
      await tester.pumpWidget(MaterialApp(
        theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(1.5)),
            child: child!),
        home: Scaffold(
          body: DraftExitGuard(
            key: key,
            subject: '样例',
            isDirty: () => true,
            isBusy: () => false,
            child: _editor('草稿'),
          ),
        ),
      ));
      final closing = key.currentState!.requestClose();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const ValueKey('draft-dialog')), findsOneWidget);
      expect(
          MediaQuery.textScalerOf(
                  tester.element(find.byKey(const ValueKey('draft-dialog'))))
              .scale(10),
          15);
      expect(tester.widget<Text>(find.text('放弃未保存的修改？')).style?.color,
          AppTheme.getTextPrimary(tester.element(keep)));
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      await closing;
      expect(find.byKey(const ValueKey('draft-dialog')), findsNothing);
      expect(find.text('草稿'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('支持保存并关闭按钮，保存失败时保留表单', (tester) async {
    var shouldSucceed = false;
    var saveCalls = 0;
    await _open(
        tester,
        DraftExitGuard(
            subject: '游戏资料',
            isDirty: () => true,
            isBusy: () => false,
            onSave: () async {
              saveCalls++;
              return shouldSucceed;
            },
            child: _editor('详情编辑器')));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-save')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('draft-save')));
    await tester.pumpAndSettle();
    expect(saveCalls, 1);
    expect(find.text('详情编辑器'), findsOneWidget);

    shouldSucceed = true;
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('draft-save')));
    await tester.pumpAndSettle();
    expect(saveCalls, 2);
    expect(find.text('详情编辑器'), findsNothing);
  });

  testWidgets('忙碌不能退出，预览先关闭，改回原值后退出无需确认', (tester) async {
    var dirty = true;
    var busy = true;
    var preview = true;
    final key = GlobalKey<DraftExitGuardState>();
    await _open(
        tester,
        DraftExitGuard(
            key: key,
            isDirty: () => dirty,
            isBusy: () => busy,
            onBackFirst: () {
              if (!preview) return false;
              preview = false;
              return true;
            },
            child: _editor('有预览的表单')));
    await key.currentState!.requestClose();
    expect(preview, isTrue);
    busy = false;
    await key.currentState!.requestClose();
    expect(preview, isFalse);
    expect(find.text('有预览的表单'), findsOneWidget);
    dirty = false;
    await key.currentState!.requestClose();
    await tester.pumpAndSettle();
    expect(keep, findsNothing);
    expect(find.text('有预览的表单'), findsNothing);
  });

  testWidgets('系统关闭先收集所有决定，父表单继续时不清理子表单', (tester) async {
    final cleanups = <String>[];
    var closeCount = 0;
    final parentKey = GlobalKey<DraftExitGuardState>();
    await _open(
        tester,
        DraftExitGuard(
            key: parentKey,
            subject: '父表单',
            isDirty: () => true,
            isBusy: () => false,
            onDiscard: () async {
              cleanups.add('父');
            },
            child: _editor('父编辑器')));
    showAppDialog<void>(
        context: parentKey.currentContext!,
        builder: (_) => Dialog(
            child: DraftExitGuard(
                subject: '子表单',
                isDirty: () => true,
                isBusy: () => false,
                onDiscard: () async {
                  cleanups.add('子');
                },
                child: _editor('子编辑器'))));
    await tester.pumpAndSettle();
    Future<void> close() async {
      closeCount++;
    }

    WindowController.setCloseBlocked(true);
    addTearDown(() => WindowController.setCloseBlocked(false));
    await WindowController.runCloseIfAllowed(close);
    await tester.pump();
    expect(keep, findsNothing);
    WindowController.setCloseBlocked(false);
    final first = WindowController.runCloseIfAllowed(close);
    await WindowController.runCloseIfAllowed(close);
    await tester.pumpAndSettle();
    expect(find.text('子表单有未保存的修改。'), findsOneWidget);
    await tester.tap(discard);
    await tester.pumpAndSettle();
    expect(find.text('父表单有未保存的修改。'), findsOneWidget);
    await tester.tap(keep);
    await tester.pumpAndSettle();
    await first;
    expect(cleanups, isEmpty);
    expect(closeCount, 0);
    final second = WindowController.runCloseIfAllowed(close);
    await tester.pumpAndSettle();
    await tester.tap(discard);
    await tester.pumpAndSettle();
    await tester.tap(discard);
    await tester.pumpAndSettle();
    await second;
    expect(cleanups, ['子', '父']);
    expect(closeCount, 1);
  });
}
