import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/app_dropdown.dart';

void main() {
  final trigger = find.byKey(const ValueKey('select'));
  final menu = find.byKey(const ValueKey('app-dropdown-menu'));
  Finder item(int i) => find.byKey(ValueKey('app-dropdown-item-$i'));

  Future<void> show(
    WidgetTester tester, {
    List<DropdownMenuItem<int>>? items,
    int selected = 0,
    ValueChanged<int?>? onChanged,
    bool disabled = false,
    Alignment alignment = Alignment.center,
    double scale = 1,
    bool dark = false,
    double? width,
    double? maxHeight,
    bool reduced = true,
  }) async {
    await tester.pumpWidget(MaterialApp(
      theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
      home: Scaffold(
          body: Builder(
              builder: (context) => MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                        textScaler: TextScaler.linear(scale),
                        disableAnimations: reduced),
                    child: Align(
                        alignment: alignment,
                        child: AppDropdown<int>(
                          key: const ValueKey('select'),
                          value: selected,
                          width: width,
                          menuMaxHeight: maxHeight,
                          items: items ??
                              const [
                                DropdownMenuItem(value: 0, child: Text('浅色')),
                                DropdownMenuItem(
                                    value: 1, child: Text('较长的文字选项'))
                              ],
                          onChanged: disabled ? null : onChanged ?? (_) {},
                        )),
                  ))),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('独立下拉框保留普通和紧凑触发按钮的原有高度', (tester) async {
    for (final dense in [false, true]) {
      const choices = [DropdownMenuItem(value: 0, child: Text('选项'))];
      await tester.pumpWidget(MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Scaffold(
              body: Column(children: [
            AppDropdown<int>(
                key: const ValueKey('select'),
                value: 0,
                isDense: dense,
                items: choices,
                onChanged: (_) {}),
            Container(
                key: const ValueKey('baseline'),
                padding: const EdgeInsets.symmetric(
                    horizontal: GlassConstants.spacingCompact,
                    vertical: GlassConstants.spacingTiny),
                decoration: BoxDecoration(border: Border.all()),
                child: Builder(
                    builder: (context) => DropdownButton<int>(
                        value: 0,
                        isDense: dense,
                        style: AppTypography.control(context),
                        items: choices,
                        onChanged: (_) {}))),
          ]))));
      expect(tester.getSize(trigger).height,
          tester.getSize(find.byKey(const ValueKey('baseline'))).height);
    }
  });

  testWidgets('鼠标点击位置定位，菜单按最长内容定宽且独立于选择框', (tester) async {
    await show(tester, width: 400);
    final point = tester.getTopLeft(trigger) + const Offset(20, 15);
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    final rect = tester.getRect(menu);
    expect(rect.left, closeTo(point.dx, 1));
    expect(rect.top, closeTo(point.dy, 1));
    expect(rect.width, lessThan(400));
    expect(rect.width, greaterThan(tester.getSize(find.text('较长的文字选项')).width));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
  });

  testWidgets('键盘打开右边缘对齐，方向键跳过禁用项并提交与恢复焦点', (tester) async {
    int? result;
    await show(tester,
        width: 400,
        onChanged: (value) => result = value,
        items: const [
          DropdownMenuItem(value: 0, child: Text('第一项')),
          DropdownMenuItem(value: 1, enabled: false, child: Text('禁用项')),
          DropdownMenuItem(value: 2, child: Text('第三项')),
        ]);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
        tester.getRect(menu).right, closeTo(tester.getRect(trigger).right, 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(result, 2);
    expect(menu, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);
  });

  testWidgets('窗口右下角仍在边界内，长文字换行，大字号深色正确裁切', (tester) async {
    await show(tester,
        alignment: Alignment.bottomRight,
        scale: 2,
        dark: true,
        items: [
          const DropdownMenuItem(value: 0, child: Text('选项')),
          DropdownMenuItem(value: 1, child: Text('很长的选项内容' * 20)),
        ]);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    final rect = tester.getRect(menu);
    expect(rect.left, greaterThanOrEqualTo(GlassConstants.spacingSmall));
    expect(rect.right, lessThanOrEqualTo(800 - GlassConstants.spacingSmall));
    expect(rect.bottom, lessThanOrEqualTo(600 - GlassConstants.spacingSmall));
    expect(tester.widget<Material>(menu).clipBehavior, Clip.antiAlias);
    expect(tester.widget<TextButton>(item(0)).clipBehavior, Clip.antiAlias);
    expect(tester.takeException(), isNull);
  });

  testWidgets('当前选项在长菜单内可见，外部点击关闭且禁用选择框不能打开', (tester) async {
    await show(tester,
        maxHeight: 150,
        selected: 24,
        items: List.generate(
            30, (i) => DropdownMenuItem(value: i, child: Text('选项 $i'))));
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(item(24).hitTestable(), findsOneWidget);
    expect(tester.getSize(menu).height, lessThanOrEqualTo(150));
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    await show(tester, disabled: true);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
  });

  testWidgets('长菜单双向导航和首尾循环时，焦点项始终在窗口内', (tester) async {
    await show(tester,
        maxHeight: 150,
        items: List.generate(
            20,
            (index) => DropdownMenuItem(
                value: index, enabled: index != 1, child: Text('选项 $index'))));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    for (final (key, index) in [
      (LogicalKeyboardKey.end, 19),
      (LogicalKeyboardKey.home, 0),
      (LogicalKeyboardKey.arrowUp, 19),
      (LogicalKeyboardKey.arrowDown, 0),
      (LogicalKeyboardKey.arrowDown, 2),
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(item(index)).focusNode!.hasPrimaryFocus,
          isTrue);
      expect(item(index).hitTestable(), findsOneWidget, reason: '$key');
    }
    expect(find.descendant(of: menu, matching: find.byType(Scrollbar)),
        findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('等价选项重建后菜单保留焦点，并调用当前选项的回调', (tester) async {
    late StateSetter update;
    var revision = 0;
    final calls = <int>[];
    await tester.pumpWidget(MaterialApp(home: StatefulBuilder(
      builder: (context, setState) {
        update = setState;
        final current = revision;
        return Center(
            child: AppDropdown<int>(
          key: const ValueKey('select'),
          value: 0,
          items: List.generate(
              2,
              (index) => DropdownMenuItem(
                  value: index,
                  onTap: () => calls.add(current),
                  child: Text('选项 $index/$current'))),
          onChanged: (value) => calls.add(value!),
        ));
      },
    )));
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    update(() => revision = 2);
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);
    expect(find.descendant(of: menu, matching: find.text('选项 1/2')),
        findsOneWidget);
    expect(
        tester.widget<TextButton>(item(1)).focusNode!.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, [2, 1]);
  });

  testWidgets('关闭来源页面会移除菜单', (tester) async {
    await show(tester);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('父页面更新选项或移除选择框时清理浮层', (tester) async {
    late StateSetter update;
    var visible = true;
    var count = 2;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (context, setState) {
        update = setState;
        return visible
            ? Center(
                child: AppDropdown<int>(
                key: const ValueKey('select'),
                value: 0,
                items: List.generate(count,
                    (i) => DropdownMenuItem(value: i, child: Text('选项 $i'))),
                onChanged: (_) {},
              ))
            : const SizedBox();
      },
    ))));
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    update(() => count = 3);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    update(() => visible = false);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('方向键可打开选择框，窗口变化移除菜单', (tester) async {
    await show(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);
    tester.view.physicalSize = const Size(900, 700);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('正常动效逐步显示，减少动效立即完成', (tester) async {
    for (final reduced in [false, true]) {
      await show(tester, reduced: reduced);
      await tester.tap(trigger);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final transition = tester.widget<FadeTransition>(
          find.ancestor(of: menu, matching: find.byType(FadeTransition)).first);
      if (reduced) {
        expect(transition.opacity.value, 1);
      } else {
        expect(transition.opacity.value, inExclusiveRange(0, 1));
      }
      await tester.pumpAndSettle();
      final motion = AppMotion.overlayStyle(tester.element(trigger));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      if (reduced) {
        expect(menu, findsNothing);
      } else {
        await tester.pump(motion.reverseDuration! ~/ 2);
        expect(transition.opacity.value,
            closeTo(motion.reverseCurve!.transform(0.5), 0.01));
      }
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
    }
  });
}
