import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/pages/settings/context_menu_manager_dialog.dart';
import 'package:hgame_manager/ui/pages/settings/rename_manager_dialog.dart';
import 'package:hgame_manager/ui/pages/settings/sidebar_manager_dialog.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, dialog) in [
    ('侧栏', const SidebarManagerDialog()),
    ('右键菜单', const ContextMenuManagerDialog()),
    ('命名规则', const RenameManagerDialog()),
  ]) {
    testWidgets('$name每行只有左侧拖动手柄，右侧开关仍可操作', (tester) async {
      final temporary = await Directory.systemTemp.createTemp('hgm-handles-');
      final settings = await AppSettings.loadFromFileForTest(
          path.join(temporary.path, 'settings.json'));
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await settings.flush();
        AppSettings.invalidateCache();
        await temporary.delete(recursive: true);
      });
      await tester.pumpWidget(ProviderScope(
          overrides: [sharedPreferencesProvider.overrideWithValue(settings)],
          child: MaterialApp(
              theme: AppTheme.lightTheme(), home: Scaffold(body: dialog))));
      await tester.pumpAndSettle();
      final control = find
          .byWidgetPredicate(
              (widget) => widget is Switch && widget.onChanged != null)
          .hitTestable()
          .first;
      final center = tester.getCenter(control);
      final handles = find.byIcon(Icons.drag_handle).hitTestable();
      final rowHandles = <Offset>[
        for (var index = 0; index < handles.evaluate().length; index++)
          if (tester.getRect(control).contains(
              Offset(center.dx, tester.getCenter(handles.at(index)).dy)))
            tester.getCenter(handles.at(index)),
      ];
      expect(rowHandles, hasLength(1));
      expect(rowHandles.single.dx, lessThan(tester.getTopLeft(control).dx));
      final initial = tester.widget<Switch>(control).value;
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(control).value, !initial);
    });
  }
}
