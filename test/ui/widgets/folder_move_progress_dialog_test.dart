import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/folder_move_progress.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/folder_move_progress_dialog.dart';

Future<BuildContext> _boot(
  WidgetTester tester, {
  double textScale = 1,
  bool dark = false,
}) async {
  await tester.pumpWidget(MaterialApp(
    theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: const Scaffold(body: SizedBox()),
  ));
  return tester.element(find.byType(Scaffold));
}

List<String> _texts(WidgetTester tester) => tester
    .widgetList<Text>(find.byType(Text))
    .map((t) => t.data ?? '')
    .toList();

const _result = FolderMoveResult(
  fileCount: 4,
  dirCount: 3,
  totalBytes: 4 << 20,
  elapsed: Duration(seconds: 2),
);

void main() {
  testWidgets('复制阶段展示百分比、已传大小与当前文件，完成后展示校验结果', (tester) async {
    await tester.binding.setSurfaceSize(const Size(410, 380));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final context = await _boot(tester, textScale: 2);
    final completer = Completer<FolderMoveResult>();
    void Function(FolderMoveProgress)? emit;

    final future = runFolderMoveWithProgress(
      context: context,
      title: '移动游戏文件夹',
      task: (onProgress, shouldCancel) {
        emit = onProgress;
        return completer.future;
      },
    );

    await tester.pump();
    await tester.pump();
    expect(find.text('正在扫描文件…'), findsOneWidget);
    expect(find.text('扫描中…'), findsOneWidget);

    emit!(const FolderMoveProgress(
      phase: FolderMovePhase.copying,
      filesDone: 1,
      filesTotal: 4,
      bytesDone: 1 << 20,
      bytesTotal: 4 << 20,
      currentFile: '大文件/movie_01.bin',
    ));
    await tester.pump();

    expect(find.text('正在复制到目标位置'), findsOneWidget);
    expect(find.text('25.0%'), findsOneWidget);
    expect(find.text('已传 1.0 MB / 4.0 MB'), findsOneWidget);
    expect(find.text('文件 1/4'), findsOneWidget);
    expect(find.text('大文件/movie_01.bin'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.25,
    );

    final shortPathHeight =
        tester.getSize(find.text('大文件/movie_01.bin')).height;
    const longPath = 'Assets/Movies/ReleaseAssetsWithVeryLongDirectoryNames/'
        'LocalizedAssetsWithSeparateSubtitles/OpeningMovie/movie_01.bin';
    emit!(const FolderMoveProgress(
      phase: FolderMovePhase.copying,
      filesDone: 2,
      filesTotal: 4,
      bytesDone: 2 << 20,
      bytesTotal: 4 << 20,
      currentFile: longPath,
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text(longPath)).height,
        greaterThan(shortPathHeight));
    expect(find.text('取消').hitTestable(), findsOneWidget);

    emit!(const FolderMoveProgress(
      phase: FolderMovePhase.verifying,
      filesDone: 4,
      filesTotal: 4,
      bytesDone: 4 << 20,
      bytesTotal: 4 << 20,
    ));
    await tester.pump();
    expect(find.text('正在校验文件完整性'), findsOneWidget);
    expect(find.text('100.0%'), findsOneWidget);

    completer.complete(_result);
    await tester.pump();
    await tester.pump();

    final successTexts = _texts(tester);
    expect(successTexts.any((t) => t.contains('共 4 个文件')), isTrue);
    expect(successTexts.any((t) => t.contains('校验通过')), isTrue);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect((await future).fileCount, 4);
  });

  testWidgets('点击取消后按钮禁用并展示已取消', (tester) async {
    final context = await _boot(tester);
    var cancelRequested = false;
    final completer = Completer<FolderMoveResult>();

    final future = runFolderMoveWithProgress(
      context: context,
      title: '移动游戏文件夹',
      task: (onProgress, shouldCancel) {
        onProgress(const FolderMoveProgress(
          phase: FolderMovePhase.copying,
          filesDone: 2,
          filesTotal: 10,
          bytesDone: 300 << 20,
          bytesTotal: 1024 << 20,
        ));
        return completer.future.then((_) {
          if (shouldCancel()) {
            cancelRequested = true;
            throw const FolderMoveCancelledException();
          }
          return _result;
        });
      },
    );
    final captured = expectLater(
      future,
      throwsA(isA<FolderMoveCancelledException>()),
    );

    await tester.pump();
    await tester.pump();
    expect(find.text('29.3%'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pump();
    expect(find.text('正在取消…'), findsOneWidget);
    expect(
      tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
      isNull,
    );

    completer.complete(_result);
    await tester.pump();
    await tester.pump();

    final cancelTexts = _texts(tester);
    expect(cancelRequested, isTrue);
    expect(cancelTexts.any((t) => t.contains('已取消')), isTrue);
    expect(cancelTexts.any((t) => t.contains('源目录未改动')), isTrue);
    expect(find.text('已清理目标残留'), findsNothing);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await captured;
  });

  testWidgets('大字号矮窗口可滚动查看长失败详情与警告，关闭按钮不随之移动', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final context = await _boot(tester, textScale: 2, dark: true);
    final completer = Completer<FolderMoveResult>();
    const relativePath = 'Assets/Windows/AssetsWithLongNames/Media/VideoFiles/'
        'OriginalAssetsAndLocalizedSubtitles/OpeningMovie/movie_01.bin';
    const cleanupWarning = r'目标残留清理失败，请手动删除 '
        r'\localhost\ExampleGameLibrary\ImportTest\LargeGames\Assets\'
        'VideoFiles：目录正被另一个程序占用，请关闭占用程序后再处理。';

    final future = runFolderMoveWithProgress(
      context: context,
      title: '移动游戏文件夹',
      task: (onProgress, shouldCancel) => completer.future,
    );
    final captured = expectLater(
      future,
      throwsA(isA<FolderMoveException>()),
    );

    await tester.pump();
    await tester.pump();
    completer.completeError(
      const FolderMoveException(
        '复制文件失败：Cannot open file. The file is in use by another process.',
        relativePath: relativePath,
        bytesWritten: 0,
        expectedBytes: 734003200,
        cleanupWarning: cleanupWarning,
      ),
      StackTrace.current,
    );
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('移动失败'), findsOneWidget);
    expect(find.text('文件：$relativePath'), findsOneWidget);
    expect(find.text('已写入 0 B / 700.0 MB'), findsOneWidget);
    expect(find.text('已清理目标残留'), findsNothing);

    await tester.pumpAndSettle();
    final close = find.text('关闭').hitTestable();
    final closeRect = tester.getRect(close);
    final viewport = find.byType(SingleChildScrollView);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scroll.position.maxScrollExtent, greaterThan(0));
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(tester.getRect(close), closeRect);
    expect(
      tester.getBottomLeft(find.text(cleanupWarning)).dy,
      lessThanOrEqualTo(tester.getBottomLeft(viewport).dy + 0.01),
    );

    await tester.tap(close);
    await tester.pumpAndSettle();
    await captured;
  });

  testWidgets('文件已搬移但写库失败时不得声称源目录未改动', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 420));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final context = await _boot(tester, textScale: 2, dark: true);
    final completer = Completer<FolderMoveResult>();

    final future = runFolderMoveWithProgress(
      context: context,
      title: '移动游戏文件夹',
      task: (onProgress, shouldCancel) => completer.future,
    );
    final captured = expectLater(
      future,
      throwsA(isA<FolderMoveException>()),
    );

    await tester.pump();
    await tester.pump();
    const warning = r'源目录未能还原，文件现在位于 E:\示例游戏库\青空之旅：目录正被占用。';
    completer.completeError(
      const FolderMoveException(
        '数据库记录更新失败，游戏记录仍指向原路径。',
        filesMoved: true,
        recoveryDirectoryPath: r'E:\示例游戏库\青空之旅',
        cleanupWarning: warning,
      ),
      StackTrace.current,
    );
    await tester.pump();
    await tester.pump();

    final texts = _texts(tester);
    expect(texts.any((t) => t.contains('记录未更新')), isTrue);
    expect(texts.any((t) => t.contains('数据库记录更新失败')), isTrue);
    expect(texts.any((t) => t.contains('请到游戏详情页核对路径')), isTrue);
    expect(find.text(warning), findsOneWidget);
    expect(find.text('打开所在文件夹').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(texts.any((t) => t.contains('源目录未改动')), isFalse,
        reason: '文件已搬走，不能提示源目录未改动');

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await captured;
  });

  testWidgets('目标已存在时不提示目标残留已清理', (tester) async {
    final context = await _boot(tester);
    const message = r'目标文件夹已存在：E:\示例游戏库\CurrentGame';
    final captured = expectLater(
      runFolderMoveWithProgress(
        context: context,
        title: '移动游戏文件夹',
        task: (_, __) async => throw const FolderMoveException(message),
      ),
      throwsA(isA<FolderMoveException>()),
    );

    await tester.pumpAndSettle();
    expect(find.text(message), findsOneWidget);
    expect(find.text('打开所在文件夹'), findsNothing);
    expect(find.text('已清理目标残留'), findsNothing);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await captured;
  });

  testWidgets('提交、清理与收尾阶段不可取消，同卷搬移成功不承诺校验', (tester) async {
    final context = await _boot(tester);
    final completer = Completer<FolderMoveResult>();
    late void Function(FolderMoveProgress) emit;
    late bool Function() shouldCancel;
    final future = runFolderMoveWithProgress(
      context: context,
      title: '移动游戏文件夹',
      task: (onProgress, cancelRequested) {
        emit = onProgress;
        shouldCancel = cancelRequested;
        return completer.future;
      },
    );

    await tester.pump();
    await tester.pump();
    expect(
      tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
      isNotNull,
    );

    for (final phase in [
      FolderMovePhase.committing,
      FolderMovePhase.cleaning,
      FolderMovePhase.done,
    ]) {
      emit(
          FolderMoveProgress(phase: phase, filesTotal: 4, bytesTotal: 4 << 20));
      await tester.pump();
      expect(
        tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
        isNull,
      );
    }
    await Navigator.of(context).maybePop();
    await tester.pump();
    expect(find.text('取消'), findsOneWidget);
    expect(shouldCancel(), isFalse);

    completer.complete(_result);
    await tester.pumpAndSettle();
    expect(find.text('移动完成'), findsOneWidget);
    expect(find.textContaining('校验通过'), findsNothing);

    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(await future, _result);
  });
}
