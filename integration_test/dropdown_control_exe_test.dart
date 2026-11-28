import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/utils/app_paths.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/settings/rename_manager_dialog.dart';
import 'package:hgame_manager/ui/pages/games/guide_search_dialog.dart';
import 'package:hgame_manager/ui/pages/settings/settings_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/app_dropdown.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';
import 'package:integration_test/integration_test.dart';
import 'package:window_manager/window_manager.dart';

import '../test/ui/widgets/control_alignment_test.dart'
    show
        pumpControlPage,
        expectEqualControlHeights,
        expectSquareToolbarIcon,
        controlSurface;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('真实窗口：菜单定位与裁切、设置和工具栏控件对齐', (tester) async {
    final dataDirectory =
        await Directory.systemTemp.createTemp('hgame-control-layout-');
    AppPaths.overrideRootDirForTesting(dataDirectory.path);
    final settings = await AppSettings.load();
    addTearDown(() async {
      await settings.flush();
      AppPaths.overrideRootDirForTesting(null);
      if (await dataDirectory.exists()) {
        await dataDirectory.delete(recursive: true);
      }
    });
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1400, 1100));
    final captureKey = GlobalKey();
    Future<void> capture(String name) async {
      const output = String.fromEnvironment('CONTROL_LAYOUT_EVIDENCE');
      if (output.isEmpty) return;
      await tester.pumpAndSettle();
      final boundary = captureKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(output).create(recursive: true);
      await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }

    for (final dark in [false, true]) {
      for (final scale in [1.0, 1.5, 2.0]) {
        await pumpControlPage(
            tester, const SettingsDialogContent(targetItem: '网络代理设置'),
            dark: dark, scale: scale, captureKey: captureKey);
        expectEqualControlHeights(tester, [
          find.widgetWithText(GlassChip, '不使用代理'),
          find.byKey(const ValueKey('proxy-test-address')),
          find.byKey(const ValueKey('proxy-test-button'))
        ]);
        if (scale == 1) await capture('proxy-$dark');
        await pumpControlPage(
            tester, const SettingsDialogContent(targetItem: '论坛自定义域名'),
            dark: dark, scale: scale, captureKey: captureKey);
        final domain = find.byKey(const ValueKey('domain-2dfan-input'));
        await tester.ensureVisible(domain);
        await tester.pumpAndSettle();
        expectEqualControlHeights(tester,
            [domain, find.byKey(const ValueKey('domain-2dfan-detect'))]);
        if (scale == 1) await capture('domain-$dark');
        await pumpControlPage(tester,
            GameListWidget(games: [Game(id: 1, path: 'sample', title: '布局验证')]),
            dark: dark,
            scale: scale,
            width: scale == 1 ? 1500 : 1000,
            captureKey: captureKey);
        for (final label in [
          '海报视图',
          '减少每行数量',
          '增加每行数量',
          '升序',
          '分页模式',
          '无限滚动',
          '多选模式'
        ]) {
          expectSquareToolbarIcon(tester, find.byTooltip(label), label);
        }
        if (scale == 1) await capture('toolbar-$dark');
        expect(tester.takeException(), isNull);
      }
      await pumpControlPage(tester,
          GuideSearchDialog(game: Game(path: 'sample'), initialKeyword: '测试'),
          dark: dark, captureKey: captureKey);
      expectEqualControlHeights(tester, [
        find.byType(AppDropdown<GuideSource>),
        find.byType(TextField),
        find.widgetWithText(ElevatedButton, '搜索')
      ]);
      await capture('guide-$dark');

      for (final scale in [1.0, 2.0]) {
        await pumpControlPage(tester, const RenameManagerDialog(),
            dark: dark, scale: scale, captureKey: captureKey);
        final fields = find.byType(TextField);
        expect(fields, findsWidgets);
        final rule = find.byKey(const ValueKey('game_id'));
        final handles = find.descendant(
            of: rule, matching: find.byType(ReorderableDragStartListener));
        expect(find.byType(ReorderableDragStartListener).evaluate().length,
            find.byType(ListTile).evaluate().length,
            reason: '每条规则只有一个拖动手柄');
        expect(tester.getCenter(handles).dx,
            lessThan(tester.getCenter(fields.first).dx));
        for (final field in fields.evaluate()) {
          final control =
              find.byElementPredicate((element) => element == field);
          expect(controlSurface(tester, control).height,
              closeTo(AppControlMetrics.height(field, compact: true), 1),
              reason: '重命名规则输入框：$dark / $scale');
        }
        if (scale == 1) await capture('rename-$dark');
      }

      await pumpControlPage(
          tester,
          Center(
              child: AppDropdown<int>(
            key: const ValueKey('dropdown'),
            width: 400,
            value: 0,
            items: const [
              DropdownMenuItem(value: 0, child: Text('浅色')),
              DropdownMenuItem(value: 1, child: Text('深色')),
              DropdownMenuItem(value: 2, child: Text('跟随系统设置'))
            ],
            onChanged: (_) {},
          )),
          dark: dark,
          captureKey: captureKey);
      final trigger = find.byKey(const ValueKey('dropdown'));
      final menu = find.byKey(const ValueKey('app-dropdown-menu'));
      final point = tester.getTopLeft(trigger) + const Offset(40, 16);
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(tester.getRect(menu).topLeft.dx, closeTo(point.dx, 1));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(
          location: tester
              .getCenter(find.byKey(const ValueKey('app-dropdown-item-1'))));
      await tester.pumpAndSettle();
      await capture('menu-hover-$dark');
      await mouse.removePointer();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tester.getRect(menu).right,
          closeTo(tester.getRect(trigger).right, 1));
      await capture('menu-keyboard-$dark');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await windowManager.setPreventClose(false);
  });
}
