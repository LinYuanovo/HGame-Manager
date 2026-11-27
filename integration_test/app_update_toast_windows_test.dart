import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/app_update_service.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/app_update_progress_toast.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('下载时切换页面，看到校验完成提示后才交接安装', (tester) async {
    final controller = AppUpdateProgressController();
    final screen = GlobalKey();
    final gate = Completer<void>();
    final verifying = Completer<void>();
    final handoff = Completer<void>();
    var installs = 0;
    var requestedClose = 0;
    await tester.pumpWidget(RepaintBoundary(
      key: screen,
      child: MaterialApp(
        theme: AppTheme.darkTheme(),
        builder: (context, child) =>
            AppUpdateProgressHost(controller: controller, child: child!),
        home: Builder(
            builder: (context) => Scaffold(
                  body: Center(
                      child: GlassButton(
                          child: const Text('查看工具'),
                          onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                  builder: (_) => const Scaffold(
                                      body: Center(child: Text('工具列表'))))))),
                )),
      ),
    ));
    Future<void> capture(String name) async {
      final directory = Platform.environment['KUBAI_UPDATE_EVIDENCE'];
      if (directory == null || directory.isEmpty) return;
      final boundary =
          screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(path.join(directory, '$name.png'))
            .writeAsBytes(bytes!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    }

    final running = controller.run(
        version: '2.0.0',
        install: (progress, onVerifying, onVerified) async {
          progress(const AppUpdateDownloadProgress(
              receivedBytes: 4200, totalBytes: 10000));
          await gate.future;
          onVerifying();
          await verifying.future;
          await onVerified();
          installs++;
          await handoff.future;
        },
        onInstalled: () async {
          requestedClose++;
        });
    await tester.tap(find.text('查看工具'));
    await tester.pumpAndSettle();
    expect(find.text('工具列表'), findsOneWidget);
    expect(find.textContaining('42.0%'), findsOneWidget);
    await capture('k07-update-download');
    gate.complete();
    await tester.pump();
    expect(find.text('正在校验更新包'), findsOneWidget);
    expect(installs, 0);
    verifying.complete();
    for (var frame = 0;
        frame < 30 && find.text('更新包校验通过').evaluate().isEmpty;
        frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('更新包校验通过'), findsOneWidget);
    expect(find.byType(AppLinearProgress), findsNothing);
    await capture('k07-update-ready');
    handoff.complete();
    await tester.pumpAndSettle();
    await running;
    expect(installs, 1);
    expect(requestedClose, 1);
    await tester.pump();
    expect(find.text('关闭软件后继续安装。'), findsOneWidget);
    expect(
        await controller.run(
            version: '2.0.0',
            install: (_, __, ___) async {
              installs++;
            },
            onInstalled: () async {
              requestedClose++;
            }),
        isFalse);
    expect(installs, 1);
    expect(requestedClose, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
