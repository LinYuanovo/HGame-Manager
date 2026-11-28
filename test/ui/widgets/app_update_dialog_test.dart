import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/app_update_service.dart';
import 'package:hgame_manager/ui/widgets/app_update_dialog.dart';

void main() {
  testWidgets('不可写目录的新版本提示以手动下载为默认', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    AppUpdatePromptAction? action;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              action = await showAppUpdatePrompt(
                context,
                const AppUpdateCheckResult(
                  status: AppUpdateStatus.updateAvailable,
                  currentVersion: '1.0.0',
                ),
                canInstallAutomatically: false,
              );
            },
            child: const Text('检查结果'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('检查结果'));
    await tester.pumpAndSettle();
    expect(find.textContaining('自动更新写入探测未通过'), findsOneWidget);
    expect(find.text('手动下载'), findsOneWidget);
    expect(find.text('立即更新'), findsNothing);

    await tester.tap(find.text('手动下载'));
    await tester.pumpAndSettle();
    expect(action, AppUpdatePromptAction.manualDownload);
  });

  testWidgets('不可写目录的续装提示只提供手动更新和缓存处置', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    AppUpdatePromptAction? action;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              action = await showAppUpdateResumeDialog(
                context,
                version: '9.9.9',
                canInstallAutomatically: false,
              );
            },
            child: const Text('打开续装提示'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开续装提示'));
    await tester.pumpAndSettle();
    expect(find.textContaining('自动更新写入探测未通过'), findsOneWidget);
    expect(find.text('手动下载'), findsOneWidget);
    expect(find.text('删除缓存'), findsOneWidget);
    expect(find.text('继续安装'), findsNothing);
    await tester.tap(find.text('手动下载'));
    await tester.pumpAndSettle();
    expect(action, AppUpdatePromptAction.manualDownload);
  });

  testWidgets('可写程序目录的续装提示仍提供安装和手动下载', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    AppUpdatePromptAction? action;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              action = await showAppUpdateResumeDialog(
                context,
                version: '9.9.9',
                canInstallAutomatically: true,
              );
            },
            child: const Text('打开续装提示'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开续装提示'));
    await tester.pumpAndSettle();
    expect(find.text('继续安装'), findsOneWidget);
    expect(find.text('手动下载'), findsOneWidget);
    await tester.tap(find.text('手动下载'));
    await tester.pumpAndSettle();
    expect(action, AppUpdatePromptAction.manualDownload);
  });
}
