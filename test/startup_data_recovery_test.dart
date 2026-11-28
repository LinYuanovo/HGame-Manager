import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/ui/windows/startup_data_recovery.dart';

void main() {
  const conflict =
      AppDataRootConflictException('portable', 'user', reason: '发现两份数据');

  testWidgets('选择失败保留界面，改选成功后才继续启动', (tester) async {
    final selected = <String>[];
    var resumes = 0;
    final write = Completer<void>();
    await tester.pumpWidget(MaterialApp(
        home: StartupDataRecoveryPage(
      error: conflict,
      onExit: () => fail('不应退出'),
      onRetry: () => resumes++,
      selectRoot: (root) async {
        selected.add(root);
        if (root == 'portable') throw StateError('只读');
        return write.future;
      },
    )));
    await tester.tap(find.text('使用便携目录'));
    await tester.pump();
    expect(find.textContaining('只读'), findsOneWidget);
    expect(resumes, 0);
    await tester.tap(find.text('使用用户目录'));
    await tester.pump();
    await tester.tap(find.text('使用用户目录'));
    expect(selected, ['portable', 'user']);
    write.complete();
    await tester.pump();
    expect(resumes, 1);
  });

  testWidgets('目录不可访问时可直接退出，不选择目录或打开游戏库', (tester) async {
    var exits = 0;
    await tester.pumpWidget(MaterialApp(
        home: StartupDataRecoveryPage(
      error: StateError('目录不可访问'),
      onExit: () => exits++,
      onRetry: () => fail('不应重试'),
      selectRoot: (_) async => fail('不应写选择'),
    )));
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('使用便携目录'), findsNothing);
    await tester.tap(find.text('退出'));
    expect(exits, 1);
  });
}
