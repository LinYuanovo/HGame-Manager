import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/services/webdav_service.dart';
import 'package:hgame_manager/ui/pages/games/cloud_backup_dialog.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:window_manager/window_manager.dart';

class _FakeWebDavService extends WebdavService {
  @override
  Future<List<WebDavFile>> listGameBackups({
    required String serverUrl,
    required String username,
    required String password,
    required String gameFolder,
  }) async =>
      [
        WebDavFile(
          name: 'save_2026-11-28.zip',
          sizeBytes: 204800,
          modifiedDate: DateTime(2026, 11, 28, 10, 0),
        ),
      ];

  @override
  Future<List<String>> listGameFolders({
    required String serverUrl,
    required String username,
    required String password,
  }) async =>
      ['QA-样本A'];
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('采集云端备份与确认弹窗修改前后截图', (tester) async {
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1200, 760));
    await tester.binding.setSurfaceSize(const Size(1200, 760));

    final captureKey = GlobalKey();
    const outDir = 'build/test-artifacts/dialog-compare';

    Future<void> capture(String fileName) async {
      await tester.pumpAndSettle();
      final boundary = captureKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(outDir).create(recursive: true);
        await File(path.join(outDir, fileName))
            .writeAsBytes(data!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    }

    // 1. 修改前：原生 AlertDialog 确认弹窗样式（对照复现）
    await tester.pumpWidget(RepaintBoundary(
      key: captureKey,
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: GradientBackground(
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Center(
              child: AlertDialog(
                backgroundColor: Colors.white.withValues(alpha: 0.8),
                title: const Text('确认删除'),
                content:
                    const Text('确定要删除云端备份 "save_2026-11-28.zip" 吗？此操作不可撤销。'),
                actions: [
                  TextButton(onPressed: () {}, child: const Text('取消')),
                  TextButton(
                    onPressed: () {},
                    child: const Text('删除',
                        style: TextStyle(color: AppTheme.errorColor)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
    await capture('dialog-backup-confirm-before.png');

    // 2. 修改后：showGlassDialog 玻璃确认弹窗
    await tester.pumpWidget(RepaintBoundary(
      key: captureKey,
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Builder(
          builder: (context) => GradientBackground(
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    showGlassDialog<bool>(
                      context: context,
                      child: SizedBox(
                        width: LayoutConstants.compactFormDialogWidth,
                        child: SingleChildScrollView(
                          padding:
                              const EdgeInsets.all(GlassConstants.spacingLarge),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text('确认删除',
                                  style: AppTypography.dialogTitle(context)),
                              const SizedBox(
                                  height: GlassConstants.spacingMedium),
                              Text(
                                '确定要删除云端备份 "save_2026-11-28.zip" 吗？此操作不可撤销。',
                                style: TextStyle(
                                  fontSize: GlassConstants.fontControl,
                                  height: AppTypography.bodyHeight,
                                  color: AppTheme.getTextPrimary(context),
                                ),
                              ),
                              const SizedBox(
                                  height: GlassConstants.spacingLarge),
                              OverflowBar(
                                alignment: MainAxisAlignment.end,
                                spacing: GlassConstants.spacingSmall,
                                overflowSpacing: GlassConstants.spacingSmall,
                                children: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.of(context).pop(false),
                                    child: const Text('取消'),
                                  ),
                                  ElevatedButton(
                                    style: AppButtonStyles.solid(
                                        color: AppTheme.errorColor),
                                    onPressed: () =>
                                        Navigator.of(context).pop(true),
                                    child: const Text('删除'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开'));
    await capture('dialog-backup-confirm-after.png');

    // 3. 修改后：CloudBackupDialog 玻璃容器
    await tester.pumpWidget(RepaintBoundary(
      key: captureKey,
      child: ProviderScope(
        overrides: [
          webdavServiceProvider.overrideWithValue(_FakeWebDavService()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: GradientBackground(
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: CloudBackupDialog(
                game: Game(id: 1, path: r'C:\lib\QA-样本A', title: 'QA-样本A'),
                webdavUrl: 'http://127.0.0.1:8080',
                webdavUsername: 'user',
                webdavPassword: 'pwd',
                onBackupDownloaded: () {},
              ),
            ),
          ),
        ),
      ),
    ));
    await capture('dialog-cloud-backup-after.png');
  });
}
