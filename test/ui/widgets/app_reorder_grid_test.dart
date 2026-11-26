import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/app_reorder_grid.dart';

void main() {
  testWidgets('拖动仅预览，有效换位放下提交一次且反馈尺寸有限', (tester) async {
    var order = List<String>.generate(8, (index) => 'item-$index');
    final commits = <List<String>>[];
    await tester.pumpWidget(_TestGrid(
      items: order,
      onReorder: (next) {
        order = next;
        commits.add(next);
      },
    ));
    final gesture = await tester
        .startGesture(tester.getCenter(find.byKey(const ValueKey('item-0'))));
    await tester.pump();
    final destination = tester.getRect(find.byType(Draggable<String>).at(5));
    await gesture.moveTo(destination.centerRight - const Offset(3, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(commits, isEmpty);
    expect(find.byKey(const ValueKey('reorder-insertion')), findsOneWidget);
    expect(
        tester.getTopLeft(find.byKey(const ValueKey('reorder-insertion'))).dx,
        closeTo(destination.left, 1));
    expect(
        tester.getTopLeft(find.byKey(const ValueKey('reorder-insertion'))).dy,
        closeTo(destination.top, 1));
    await gesture.up();
    await tester.pump();
    expect(commits, hasLength(1));
    expect(commits.single, [
      'item-1',
      'item-2',
      'item-3',
      'item-4',
      'item-5',
      'item-0',
      'item-6',
      'item-7'
    ]);
    await tester.pumpWidget(_TestGrid(items: order, onReorder: (_) {}));
    await tester.pump();
    expect(find.byKey(const ValueKey('reorder-insertion')), findsNothing);
  });

  testWidgets('Esc、外松和 PointerCancel 不提交', (tester) async {
    for (final mode in ['escape', 'outside', 'cancel', 'return']) {
      final original = List<String>.generate(6, (index) => 'item-$index');
      var order = List<String>.of(original);
      final commits = <List<String>>[];
      await tester.pumpWidget(_TestGrid(
        items: order,
        onReorder: (next) {
          order = next;
          commits.add(next);
        },
      ));
      final start = tester.getCenter(find.byType(Draggable<String>).first);
      final gesture = await tester.startGesture(start);
      await tester.pump();
      await gesture
          .moveTo(tester.getCenter(find.byKey(const ValueKey('item-4'))));
      await tester.pump(const Duration(milliseconds: 100));
      if (mode == 'escape') {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(const ValueKey('reorder-insertion')), findsNothing);
      } else if (mode == 'outside') {
        await gesture.moveTo(const Offset(-30, -30));
        await tester.pump();
      } else if (mode == 'return') {
        await gesture.moveTo(start);
        await tester.pump();
        expect(find.byKey(const ValueKey('reorder-insertion')), findsNothing);
      } else {
        await gesture.cancel();
        await tester.pump();
      }
      if (mode != 'cancel') await gesture.up();
      await tester.pump();
      expect(commits, isEmpty, reason: mode);
      expect(order, original);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('Ctrl 方向键按格与整行移动，边界不循环并保留身份焦点', (tester) async {
    var order = List<String>.generate(8, (index) => 'item-$index');
    final commits = <List<String>>[];
    Future<void> rebuild() => tester.pumpWidget(_TestGrid(
          items: order,
          onReorder: (next) {
            order = next;
            commits.add(next);
          },
        ));
    await rebuild();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(commits, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await rebuild();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await rebuild();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await rebuild();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(commits, hasLength(3));
    expect(order, [
      'item-1',
      'item-2',
      'item-3',
      'item-0',
      'item-4',
      'item-5',
      'item-6',
      'item-7'
    ]);
  });

  testWidgets('外部焦点节点由 tile 持有，减弱动效仍有插入线', (tester) async {
    final nodes = {for (var i = 0; i < 4; i++) 'item-$i': FocusNode()};
    addTearDown(() {
      for (final node in nodes.values) {
        node.dispose();
      }
    });
    await tester.pumpWidget(_TestGrid(
      items: nodes.keys.toList(),
      itemFocusNode: (item) => nodes[item]!,
      reducedMotion: true,
      onReorder: (_) {},
    ));
    final gesture = await tester
        .startGesture(tester.getCenter(find.byKey(const ValueKey('item-0'))));
    await tester.pump();
    await gesture
        .moveTo(tester.getCenter(find.byKey(const ValueKey('item-3'))));
    await tester.pump();
    expect(find.byKey(const ValueKey('reorder-insertion')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await gesture.up();
    await tester.pump();
    expect(nodes['item-0']!.hasPrimaryFocus, isTrue);
  });
}

class _TestGrid extends StatelessWidget {
  const _TestGrid({
    required this.items,
    required this.onReorder,
    this.itemFocusNode,
    this.reducedMotion = false,
  });

  final List<String> items;
  final ValueChanged<List<String>> onReorder;
  final FocusNode Function(String)? itemFocusNode;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: AppTheme.lightTheme(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reducedMotion),
        child: Scaffold(
          body: SizedBox(
            height: 280,
            child: AppReorderGrid<String>(
              items: items,
              itemId: (item) => item,
              columns: 3,
              aspectRatio: 2,
              itemFocusNode: itemFocusNode,
              onReorder: onReorder,
              itemBuilder: (context, item) => Focus(
                focusNode: itemFocusNode?.call(item),
                child: GestureDetector(
                  onTap: () => itemFocusNode?.call(item).requestFocus(),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppTheme.getSurfaceColor(context),
                      border:
                          Border.all(color: AppTheme.getBorderColor(context)),
                    ),
                    child: Text(item, key: ValueKey(item)),
                  ),
                ),
              ),
              feedbackBuilder: (context, item) => Text(item),
            ),
          ),
        ),
      ),
    );
  }
}
