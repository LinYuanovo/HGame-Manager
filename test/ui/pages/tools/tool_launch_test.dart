import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/tool.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/services/tool_launch_service.dart';
import 'package:hgame_manager/ui/pages/tools/tools_page.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _LaunchController controller;
  late ToolLaunchService service;

  setUp(() {
    controller = _LaunchController();
    service = ToolLaunchService(processStarter: controller.start);
  });

  tearDown(() {
    service.dispose();
  });

  Future<void> showTools(
    WidgetTester tester, {
    ToolLaunchService? launchService,
    bool dark = false,
    double textScale = 1,
  }) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        allToolsProvider.overrideWith((ref) async => const [
              Tool(id: 1, name: '虚构工具甲', path: r'C:\fixture\alpha.exe'),
              Tool(id: 2, name: '虚构工具乙', path: r'C:\fixture\beta.exe'),
            ]),
      ],
      child: MaterialApp(
        theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
              body: ToolsPage(launchService: launchService ?? service)),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('按钮、双击与玻璃右键共用启动入口，同一工具互斥', (tester) async {
    await showTools(tester);

    await tester.tap(find.byKey(const ValueKey('tool-launch-1')));
    await tester.pump();
    expect(controller.requests.single.executablePath, r'C:\fixture\alpha.exe');
    expect(controller.requests.single.arguments, isEmpty);
    expect(controller.requests.single.workingDirectory, r'C:\fixture');
    expect(find.text('运行中'), findsOneWidget);
    expect(
        tester
            .widget<ButtonStyleButton>(
                find.byKey(const ValueKey('tool-launch-1')))
            .enabled,
        isTrue);

    await tester.tap(find.byKey(const ValueKey('tool-body-1')),
        buttons: kPrimaryButton);
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(find.byKey(const ValueKey('tool-body-1')),
        buttons: kPrimaryButton);
    await tester.pump();
    expect(controller.requests, hasLength(1));
    expect(find.text('该工具正在运行，请勿重复启动'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tool-card-1')),
        buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('启动该工具'));
    await tester.pump();
    expect(controller.requests, hasLength(1));

    controller.complete(0, 0);
    await tester.pump();
    expect(find.text('已正常退出'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tool-launch-1')));
    await tester.pump();
    expect(controller.requests, hasLength(2));
  });

  testWidgets('真实 Tab 聚焦启动按钮，返回页面保留状态', (tester) async {
    await showTools(tester);
    var focused = false;
    for (var index = 0; index < 8 && !focused; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      FocusManager.instance.primaryFocus?.context
          ?.visitAncestorElements((element) {
        focused = element.widget.key == const ValueKey('tool-launch-1');
        return !focused;
      });
    }
    expect(focused, isTrue, reason: 'Tab 必须实际进入第一项启动按钮');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.requests, hasLength(1));

    await tester.pumpWidget(const SizedBox.shrink());
    await showTools(tester);
    expect(find.text('运行中'), findsOneWidget);
  });

  testWidgets('启动拒绝和非零退出分别显示重试，成功退出不伪造重试', (tester) async {
    await showTools(tester);
    controller.refuseNext = true;
    await tester.tap(find.byKey(const ValueKey('tool-launch-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tool-launch-2')));
    await tester.pump();
    controller.complete(0, 17);
    await tester.pump();

    expect(find.byKey(const ValueKey('tool-retry-1')), findsOneWidget);
    expect(find.text('启动失败，请检查路径或权限。'), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-retry-2')), findsOneWidget);
    expect(find.text('异常退出，退出码：17'), findsOneWidget);
    expect(find.byKey(const ValueKey('tool-fix-2')), findsOneWidget);
    expect(find.text('运行中'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('tool-retry-1')));
    await tester.pump();
    expect(service.stateFor(1).phase, ToolLaunchPhase.running);
    expect(service.stateFor(2).exitCode, 17);
    controller.complete(1, 0);
    await tester.pump();
    expect(find.byKey(const ValueKey('tool-retry-1')), findsNothing);
    expect(find.text('已正常退出'), findsOneWidget);
  });

  testWidgets('浅深色和 1.5/2 倍文字下卡面完整可用', (tester) async {
    for (final dark in [false, true]) {
      for (final scale in [1.5, 2.0]) {
        await showTools(tester, dark: dark, textScale: scale);
        await tester.tap(find.byKey(const ValueKey('tool-launch-1')));
        await tester.pump();
        controller.complete(0, 9);
        await tester.pump();
        expect(find.text('异常退出，退出码：9'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$dark / $scale');
        controller.reset();
        service.reset(1);
      }
    }
  });

  test('删除记录后旧进程退出不覆盖新启动状态', () async {
    await service.launch(toolKey: 1, executablePath: 'one.exe');
    service.reset(1);
    await service.launch(toolKey: 1, executablePath: 'two.exe');
    controller.complete(0, 12);
    await Future<void>.delayed(Duration.zero);
    expect(service.stateFor(1).phase, ToolLaunchPhase.running);
    controller.complete(1, 23);
    await Future<void>.delayed(Duration.zero);
    expect(service.stateFor(1).exitCode, 23);
  });

  test('进程立即退出也保留真实非零退出码', () async {
    controller.exitImmediately = true;
    await service.launch(toolKey: 1, executablePath: 'fast.exe');
    await Future<void>.delayed(Duration.zero);
    expect(service.stateFor(1).phase, ToolLaunchPhase.exited);
    expect(service.stateFor(1).exitCode, 23);
  });

  test('启动尚未返回时删除记录，不允许随后重入启动', () async {
    controller.holdNextStart = true;
    final starting = service.launch(toolKey: 1, executablePath: 'one.exe');
    expect(service.launch(toolKey: 1, executablePath: 'two.exe'),
        completion(ToolLaunchResult.alreadyRunning));
    service.reset(1);
    controller.releaseStart();
    expect(await starting, ToolLaunchResult.started);
    expect(service.stateFor(1), ToolLaunchState.idle);
  });
}

class _LaunchController {
  final requests = <ToolLaunchRequest>[];
  final _exits = <Completer<int>>[];
  var refuseNext = false;
  var holdNextStart = false;
  var exitImmediately = false;
  Completer<void>? _startGate;

  Future<Process> start(ToolLaunchRequest request) async {
    requests.add(request);
    if (holdNextStart) {
      holdNextStart = false;
      _startGate = Completer<void>();
      await _startGate!.future;
    }
    if (refuseNext) {
      refuseNext = false;
      throw const ProcessException('fixture.exe', [], 'fixture refused', 5);
    }
    final exit = exitImmediately ? Completer<int>.sync() : Completer<int>();
    _exits.add(exit);
    if (exitImmediately) exit.complete(23);
    return _FakeProcess(exit.future);
  }

  void complete(int index, int exitCode) => _exits[index].complete(exitCode);

  void reset() {
    requests.clear();
    _exits.clear();
  }

  void releaseStart() => _startGate?.complete();
}

class _FakeProcess extends Fake implements Process {
  _FakeProcess(this.exitCode);

  @override
  final Future<int> exitCode;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}
