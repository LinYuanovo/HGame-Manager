import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/folder_move_progress.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/folder_move_progress_dialog.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('移动结果显示同卷回滚未还原的目标位置，并可关闭', (tester) async {
    const warning = r'源目录未能还原，文件现在位于 E:\示例游戏库\青空之旅：目录正被占用。';
    const error = FolderMoveException('数据库记录更新失败，游戏记录仍指向原路径。',
        filesMoved: true, cleanupWarning: warning);
    final screen = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
        key: screen,
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme(),
            home: const Scaffold(body: Center(child: Text('游戏库'))))));
    final copied = Completer<void>();
    const currentFile =
        '资料归档/示例游戏青空之旅/扩展内容与附加资源/第一章节/音乐与场景资料/未压缩音频/背景音乐原始版本.wav';
    final moving = runFolderMoveWithProgress(
        context: tester.element(find.text('游戏库')),
        title: '移动游戏文件夹',
        task: (onProgress, _) async {
          onProgress(const FolderMoveProgress(
              phase: FolderMovePhase.copying,
              filesDone: 2,
              filesTotal: 4,
              bytesDone: 3 << 20,
              bytesTotal: 6 << 20,
              currentFile: currentFile));
          await copied.future;
          return const FolderMoveResult(
              fileCount: 4,
              dirCount: 1,
              totalBytes: 6 << 20,
              elapsed: Duration(seconds: 1));
        });
    Future<void> capture(String variable) async {
      final output = Platform.environment[variable];
      if (output == null || output.isEmpty) return;
      final boundary =
          screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(output).writeAsBytes(bytes!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    }

    await tester.pumpAndSettle();
    expect(find.text(currentFile), findsOneWidget);
    await capture('HGM_MOVE_PROGRESS_SCREENSHOT');
    copied.complete();
    await tester.pump();
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await moving;
    final result = expectLater(
        runFolderMoveWithProgress(
            context: tester.element(find.text('游戏库')),
            title: '移动游戏文件夹',
            task: (_, __) async => throw error),
        throwsA(same(error)));
    await tester.pumpAndSettle();
    expect(find.text('文件已移动，记录未更新'), findsOneWidget);
    await capture('HGM_MOVE_RESULT_SCREENSHOT');
    final visibleWarning = find.text(warning).evaluate().isNotEmpty;
    await tester.tap(find.text('关闭').hitTestable());
    await tester.pumpAndSettle();
    await result;
    expect(visibleWarning, isTrue, reason: '失败后用户需要知道实际目标路径');
    expect(find.text('游戏库').hitTestable(), findsOneWidget);
  });
}
