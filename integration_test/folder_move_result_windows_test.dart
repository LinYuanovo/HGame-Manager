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
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('移动结果显示同卷回滚未还原的目标位置，并可关闭', (tester) async {
    const recoveryPath = r'E:\示例游戏库\青空之旅';
    const warning = '源目录未能还原，文件现在位于 $recoveryPath：目录正被占用。';
    const error = FolderMoveException('数据库记录更新失败，游戏记录仍指向原路径。',
        filesMoved: true,
        cleanupWarning: warning,
        recoveryDirectoryPath: recoveryPath);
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
    Rect buttonSurface(String label) => tester.getRect(find.byWidget(tester
        .element(find.text(label))
        .findAncestorWidgetOfExactType<Material>()!));
    final openButton = buttonSurface('打开所在文件夹');
    final closeButton = buttonSurface('关闭');
    expect(openButton.right, lessThan(closeButton.left));
    expect(openButton.center.dy, closeTo(closeButton.center.dy, 0.5));
    await capture('HGM_MOVE_RESULT_SCREENSHOT');
    final visibleWarning = find.text(warning).evaluate().isNotEmpty;
    await tester.tap(find.text('关闭').hitTestable());
    await tester.pumpAndSettle();
    await result;
    expect(visibleWarning, isTrue, reason: '失败后用户需要知道实际目标路径');
    expect(find.text('游戏库').hitTestable(), findsOneWidget);
  });

  for (final (description, directoryMissing, launchSucceeds) in const [
    ('打开 Windows 恢复目录后保留移动结果', false, true),
    ('外部打开恢复目录失败后保留移动结果并提示', false, false),
    ('恢复目录已不存在时提示并且不请求外部打开', true, true),
  ]) {
    testWidgets(description, (tester) async {
      final directory = await Directory.systemTemp.createTemp('hgm move #');
      addTearDown(() async {
        if (await directory.exists()) await directory.delete();
      });
      final originalLauncher = UrlLauncherPlatform.instance;
      final launcher = _RecordingUrlLauncher(launchSucceeds);
      UrlLauncherPlatform.instance = launcher;
      addTearDown(() => UrlLauncherPlatform.instance = originalLauncher);

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.darkTheme(),
        home: const Scaffold(body: Center(child: Text('游戏库'))),
      ));
      final error = FolderMoveException(
        '数据库记录更新失败，游戏记录仍指向原路径。',
        filesMoved: true,
        cleanupWarning: '源目录未能还原，文件现在位于 ${directory.path}。',
        recoveryDirectoryPath: directory.path,
      );
      final result = expectLater(
        runFolderMoveWithProgress(
          context: tester.element(find.text('游戏库')),
          title: '移动游戏文件夹',
          task: (_, __) async => throw error,
        ),
        throwsA(same(error)),
      );
      await tester.pumpAndSettle();
      if (directoryMissing) await directory.delete();
      await tester.tap(find.text('打开所在文件夹').hitTestable());
      final failure = find.text('无法打开文件夹，请核对提示中的路径。');
      final expectsFailure = directoryMissing || !launchSucceeds;
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 50));
        if (expectsFailure
            ? failure.evaluate().isNotEmpty
            : launcher.requests.isNotEmpty) {
          break;
        }
      }
      expect(launcher.requests, [
        if (!directoryMissing)
          (
            Uri.directory(directory.path, windows: true).toString(),
            PreferredLaunchMode.externalApplication,
          ),
      ]);
      expect(failure, expectsFailure ? findsOneWidget : findsNothing);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      expect(find.text('文件已移动，记录未更新'), findsOneWidget);
      await tester.tap(find.text('关闭').hitTestable());
      await tester.pumpAndSettle();
      await result;
      expect(find.text('游戏库').hitTestable(), findsOneWidget);
    }, skip: !Platform.isWindows);
  }
}

class _RecordingUrlLauncher extends UrlLauncherPlatform {
  _RecordingUrlLauncher(this.succeeds);

  final bool succeeds;
  final requests = <(String, PreferredLaunchMode)>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    requests.add((url, options.mode));
    return succeeds;
  }
}
