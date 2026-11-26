import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/tool.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/services/tool_launch_service.dart';
import 'package:hgame_manager/ui/pages/tools/tools_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('原生工具启动、退出、重试及状态隔离', (tester) async {
    final temporary = await Directory.systemTemp.createTemp('hgm_tool_native_');
    final root = path.join(temporary.path, 'tool files');
    await Directory(root).create();
    final release = File(path.join(root, 'release-first'));
    final first =
        Tool(id: 1, name: '持续工具', path: path.join(root, 'first tool.cmd'));
    final second =
        Tool(id: 2, name: '正常工具', path: path.join(root, 'second tool.cmd'));
    final failure =
        Tool(id: 3, name: '失败工具', path: path.join(root, 'failing.cmd'));
    final missing =
        Tool(id: 4, name: '恢复工具', path: path.join(root, 'not found.cmd'));
    final tools = [first, second, failure, missing];
    final service = ToolLaunchService();

    Future<void> script(Tool tool,
        {int exitCode = 0, bool wait = false}) async {
      final loop = wait
          ? '''
for /l %%i in (1,1,15) do (
  if exist "%~dp0release-first" goto released
  ping -n 2 127.0.0.1 >nul
)
exit /b 99
:released
'''
          : '';
      await File(tool.path).writeAsString('''@echo off
echo start>>"%~dpn0.events"
$loop
echo exit>>"%~dpn0.events"
exit /b $exitCode
''', flush: true);
    }

    await script(first, wait: true);
    await script(second);
    await script(failure, exitCode: 23);
    addTearDown(() async {
      await release.writeAsString('release', flush: true);
      final end = DateTime.now().add(const Duration(seconds: 18));
      while (tools.any((tool) => service.stateFor(tool.id!).isActive) &&
          DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 75));
      }
      service.dispose();
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });

    Future<void> showPage() async {
      await tester.pumpWidget(ProviderScope(
        overrides: [allToolsProvider.overrideWith((ref) async => tools)],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Scaffold(body: ToolsPage(launchService: service)),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<void> waitFor(FutureOr<bool> Function() condition) async {
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      while (!await condition() && DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(await condition(), isTrue);
    }

    Future<List<String>> events(Tool tool) async {
      final file = File(path.withoutExtension(tool.path) + '.events');
      return await file.exists() ? await file.readAsLines() : <String>[];
    }

    Future<void> waitEvents(Tool tool, int count) =>
        waitFor(() async => (await events(tool)).length == count * 2);

    Future<void> waitExit(Tool tool, int count, int exitCode) async {
      await waitEvents(tool, count);
      await waitFor(() => service.stateFor(tool.id!).exitCode == exitCode);
      await tester.pump();
    }

    Finder button(Tool tool, {bool retry = false}) =>
        find.byKey(ValueKey('tool-${retry ? 'retry' : 'launch'}-${tool.id}'));
    Finder status(Tool tool) => find.byKey(ValueKey('tool-status-${tool.id}'));

    await showPage();
    await tester.tap(button(first));
    await tester.tap(button(first));
    await waitFor(() async => (await events(first)).isNotEmpty);
    expect(service.stateFor(first.id!).phase, ToolLaunchPhase.running);
    await tester.tap(button(second));
    await waitExit(second, 1, 0);
    expect(tester.widget<Text>(status(second)).data, '已正常退出');
    expect(service.stateFor(first.id!).phase, ToolLaunchPhase.running);

    await tester.pumpWidget(const SizedBox.shrink());
    await showPage();
    expect(service.stateFor(first.id!).phase, ToolLaunchPhase.running);
    await tester.tap(button(second));
    await waitExit(second, 2, 0);

    await tester.tap(button(failure));
    await waitExit(failure, 1, 23);
    expect(tester.widget<Text>(status(failure)).data, '异常退出，退出码：23');
    expect(service.stateFor(failure.id!).exitCode, 23);
    expect(find.descendant(of: button(first), matching: find.text('运行中')),
        findsOneWidget);
    expect(tester.widget<Text>(status(second)).data, '已正常退出');
    await tester.tap(button(failure, retry: true));
    await waitExit(failure, 2, 23);
    expect(service.stateFor(failure.id!).exitCode, 23);

    await tester.tap(button(missing));
    await waitFor(() => button(missing, retry: true).evaluate().isNotEmpty);
    expect(tester.widget<Text>(status(missing)).data, '启动失败，请检查路径或权限。');
    expect(service.stateFor(first.id!).phase, ToolLaunchPhase.running);
    expect(service.stateFor(failure.id!).exitCode, 23);
    await script(missing);
    await tester.tap(button(missing, retry: true));
    await waitExit(missing, 1, 0);
    expect(service.stateFor(missing.id!).exitCode, 0);

    await release.writeAsString('release', flush: true);
    await waitExit(first, 1, 0);
    expect(service.stateFor(first.id!).exitCode, 0);
    await release.delete();
    var focused = false;
    for (var index = 0; index < 16 && !focused; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      FocusManager.instance.primaryFocus?.context
          ?.visitAncestorElements((element) {
        focused = element.widget.key == ValueKey('tool-launch-${first.id}');
        return !focused;
      });
    }
    expect(focused, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await waitFor(() async => (await events(first)).length == 3);
    expect(service.stateFor(first.id!).phase, ToolLaunchPhase.running);
    await release.writeAsString('release', flush: true);
    await waitExit(first, 2, 0);
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isWindows, timeout: const Timeout(Duration(minutes: 2)));
}
