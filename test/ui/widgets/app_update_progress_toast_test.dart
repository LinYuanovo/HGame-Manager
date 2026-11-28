import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/app_update_service.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/app_update_progress_toast.dart';

void main() {
  testWidgets('安装目录不可写时显示手动下载反馈且不安装', (tester) async {
    final controller = AppUpdateProgressController();
    var installed = 0;
    var manualDownloads = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme(),
      builder: (context, child) => AppUpdateProgressHost(
        controller: controller,
        child: child!,
      ),
      home: const Scaffold(body: Center(child: Text('主页面'))),
    ));

    final completed = await controller.run(
      version: '9.9.99',
      install: (_, __, ___) async {
        throw const AppUpdateManualDownloadRequired();
      },
      onInstalled: () async => installed++,
      onManualDownload: () => manualDownloads++,
    );
    await tester.pumpAndSettle();

    expect(completed, isFalse);
    expect(
      find.text('更新目标目录未通过自动写入检查，或为网络共享路径。请手动下载并更新应用文件。'),
      findsOneWidget,
    );
    expect(find.text('网盘下载'), findsOneWidget);
    expect(installed, 0);
    await tester.tap(find.text('网盘下载'));
    expect(manualDownloads, 1);

    controller.dispose();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('更新进度跨路由显示，100% 不等同于校验通过', (tester) async {
    final controller = AppUpdateProgressController();
    final navigatorKey = GlobalKey<NavigatorState>();
    late BuildContext settingsContext;
    final download = Completer<void>();
    final verification = Completer<void>();
    var installation = 0;
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      theme: AppTheme.lightTheme(),
      builder: (context, child) => AppUpdateProgressHost(
        controller: controller,
        child: child!,
      ),
      home: const Scaffold(body: Center(child: Text('主页面'))),
    ));
    final navigator = navigatorKey.currentState!;
    unawaited(navigator.push(MaterialPageRoute<void>(
      builder: (context) {
        settingsContext = context;
        return const Scaffold(body: Center(child: Text('设置页')));
      },
    )));
    await tester.pumpAndSettle();

    final task = controller.run(
      version: '9.9.1',
      install: (onProgress, onVerifying, onVerified) async {
        onProgress(const AppUpdateDownloadProgress(
          receivedBytes: 1024,
          totalBytes: 1024,
        ));
        await download.future;
        onVerifying();
        await verification.future;
        await onVerified();
      },
      onInstalled: () async {
        installation++;
      },
    );
    await tester.pumpAndSettle();
    Rect progressBounds() =>
        tester.getRect(find.byType(AppUpdateProgressToast));
    final single = progressBounds();
    expect(single.center.dx,
        closeTo(tester.getCenter(find.byType(Scaffold)).dx, 1));
    expect(single.top, closeTo(LayoutConstants.titleBarHeight, 1));
    final remove = AppTheme.showGlassToast(settingsContext, message: '普通操作完成');
    await tester.pumpAndSettle();
    expect(find.textContaining('100.0%'), findsOneWidget);
    expect(find.text('普通操作完成'), findsOneWidget);
    final ordinary = tester.getRect(find.ancestor(
        of: find.text('普通操作完成'), matching: find.byType(GlassContainer)));
    expect(progressBounds().center.dx, closeTo(ordinary.center.dx, 1));
    expect(
        progressBounds().top,
        greaterThanOrEqualTo(
            ordinary.bottom + GlassConstants.spacingSmall - 1));
    expect(find.text('更新包校验通过'), findsNothing);
    expect(installation, 0);

    remove();
    await tester.pumpAndSettle();
    expect(progressBounds().top, closeTo(single.top, 1));

    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('主页面'), findsOneWidget);
    expect(find.byType(AppUpdateProgressToast), findsOneWidget);
    download.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('正在校验更新包'), findsOneWidget);
    expect(installation, 0);

    verification.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('更新包校验通过'), findsOneWidget);
    expect(find.byType(AppLinearProgress), findsNothing);
    expect(installation, 0);
    await tester.pump(AppMotion.fast);
    await tester.pump(AppMotion.fast);
    expect(await task, isTrue);
    await tester.pump();
    expect(installation, 1);
    expect(find.text('关闭软件后继续安装。'), findsOneWidget);
    expect(navigator.canPop(), isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });

  testWidgets('失败通知与放大的多行提示并存时仍可重试，且不重复安装', (tester) async {
    final controller = AppUpdateProgressController();
    final failedDownload = Completer<void>();
    var attempts = 0;
    var handoffs = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.darkTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: const TextScaler.linear(1.5),
        ),
        child: AppUpdateProgressHost(controller: controller, child: child!),
      ),
      home: const Scaffold(body: Center(child: Text('主页面'))),
    ));
    Future<bool> start() => controller.run(
          version: '9.9.1',
          install: (onProgress, onVerifying, onVerified) async {
            attempts++;
            if (attempts == 1) {
              await failedDownload.future;
              throw StateError('合成下载失败');
            }
            await onVerified();
          },
          onInstalled: () async {
            handoffs++;
          },
        );

    final first = start();
    expect(await start(), isFalse);
    expect(attempts, 1);
    failedDownload.complete();
    await tester.pumpAndSettle();
    expect(await first, isFalse);
    expect(handoffs, 0);
    expect(find.text('更新准备失败'), findsOneWidget);
    const message = '批量任务执行完毕\n部分项目还需人工确认';
    var reviewClicks = 0;
    AppTheme.showGlassToast(
      tester.element(find.text('主页面')),
      message: message,
      actionLabel: '查看结果',
      onAction: () => reviewClicks++,
    );
    await tester.pumpAndSettle();
    expect(find.text(message), findsOneWidget);
    final ordinaryBounds = tester.getRect(find.ancestor(
      of: find.text(message),
      matching: find.byType(GlassContainer),
    ));
    expect(
      tester.getTopLeft(find.byType(AppUpdateProgressToast)).dy,
      greaterThanOrEqualTo(
          ordinaryBounds.bottom + GlassConstants.spacingSmall - 1),
    );
    await tester.tap(find.text('重试'));
    await tester.pump();
    expect(find.text('更新包校验通过'), findsOneWidget);
    expect(reviewClicks, 0);
    await tester.tap(find.text('查看结果'));
    await tester.pump();
    expect(reviewClicks, 1);
    expect(find.text(message), findsNothing);
    expect(await start(), isFalse);
    await tester.pump(AppMotion.fast);
    await tester.pump(AppMotion.fast);
    await tester.pump();
    expect(handoffs, 1);
    expect(find.text('安装已就绪'), findsOneWidget);
    expect(await start(), isFalse);
    expect(attempts, 2);

    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
