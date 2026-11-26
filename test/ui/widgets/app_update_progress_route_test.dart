import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/app_update_service.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/app_update_dialog.dart';

void main() {
  for (final fails in [false, true]) {
    testWidgets('更新${fails ? '出错' : '完成'}只关闭自己的进度窗', (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      late BuildContext host;
      await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator,
          theme: AppTheme.lightTheme(),
          home: Builder(builder: (context) {
            host = context;
            return const Scaffold(body: Text('原页面'));
          })));
      final finish = Completer<void>();
      late ValueChanged<AppUpdateDownloadProgress> report;
      final result =
          runAppUpdateWithProgress(host, version: '示例', install: (onProgress) {
        report = onProgress;
        return finish.future;
      });
      final completion =
          expectLater(result, fails ? throwsStateError : completes);
      await tester.pump();
      await tester.pump(AppMotion.slow);
      report(const AppUpdateDownloadProgress(receivedBytes: 1024));
      await tester.pump();
      expect(find.text('1.0 KB'), findsOneWidget);
      report(const AppUpdateDownloadProgress(
          receivedBytes: 1024, totalBytes: 2048));
      await tester.pump();
      expect(find.textContaining('50.0%'), findsOneWidget);
      final top =
          showGlassDialog<void>(context: host, child: const Text('稍后打开的确认窗'));
      await tester.pumpAndSettle();
      if (fails) {
        finish.completeError(StateError('合成失败'));
      } else {
        finish.complete();
      }
      await tester.pumpAndSettle();
      await completion;
      expect(find.text('稍后打开的确认窗'), findsOneWidget);
      expect(find.textContaining('正在下载更新', skipOffstage: false), findsNothing);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      await top;
      expect(find.text('原页面'), findsOneWidget);
      expect(navigator.currentState!.canPop(), isFalse);
    });
  }

  testWidgets('立即完成的更新不残留进度路由', (tester) async {
    late BuildContext host;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      host = context;
      return const SizedBox.shrink();
    })));
    final result =
        runAppUpdateWithProgress(host, version: '示例', install: (_) async {});
    await tester.pumpAndSettle();
    await result;
    expect(Navigator.of(host).canPop(), isFalse);
    expect(tester.takeException(), isNull);
  });
}
