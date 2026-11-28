import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/ui/theme/app_motion.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/game_list_widget.dart';
import 'package:integration_test/integration_test.dart';
import 'package:window_manager/window_manager.dart';

class _Settings extends Fake implements AppSettings {
  @override
  String? getString(String key) => key == 'game_list_view_mode' ? 'list' : null;
  @override
  int? getInt(String key) => null;
  @override
  bool? getBool(String key) => null;
  @override
  double? getDouble(String key) => null;
  @override
  Object? get(String key) => null;
  @override
  Future<bool> setString(String key, String value) async => true;
}

Color _pixel(ByteData bytes, int width, int column, int row) {
  final offset = 4 * (row * width + column);
  return Color.fromARGB(bytes.getUint8(offset + 3), bytes.getUint8(offset),
      bytes.getUint8(offset + 1), bytes.getUint8(offset + 2));
}

double _contrast(Color foreground, Color background) {
  final ink = foreground.computeLuminance();
  final surface = background.computeLuminance();
  return (math.max(ink, surface) + 0.05) / (math.min(ink, surface) + 0.05);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('游戏工具栏搜索提示在浅深色玻璃表面均可读', (tester) async {
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1280, 800));
    final results = <double>[];
    for (final dark in [false, true]) {
      final boundaryKey = GlobalKey();
      await tester.pumpWidget(ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(_Settings())],
        child: MaterialApp(
          theme: dark ? AppTheme.darkTheme() : AppTheme.lightTheme(),
          themeAnimationDuration: Duration.zero,
          home: Scaffold(
              body: RepaintBoundary(
            key: boundaryKey,
            child: AppMotionVisibility(
                reduceMotion: true,
                child: GradientBackground(
                  child: GameListWidget(
                      games: [Game(id: 1, title: '像素样例', path: 'synthetic')]),
                )),
          )),
        ),
      ));
      await tester.pumpAndSettle();
      final field = find.descendant(
          of: find.byType(GlassSearchBar), matching: find.byType(TextField));
      final label = tester.widget<TextField>(field).decoration!.hintText!;
      final text = find.descendant(of: field, matching: find.text(label));
      expect(text, findsOneWidget);
      final boundary = boundaryKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final bounds =
          tester.getRect(text).shift(-boundary.localToGlobal(Offset.zero));
      final image = await boundary.toImage(pixelRatio: 1);
      try {
        final data =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        final left = bounds.left.ceil();
        final top = bounds.top.ceil();
        final background =
            _pixel(data, image.width, left - 2, bounds.center.dy.round());
        final histogram = <Color, int>{};
        for (var row = top; row < bounds.bottom.floor(); row++) {
          for (var column = left;
              column < math.min(bounds.right.floor(), left + 90);
              column++) {
            final color = _pixel(data, image.width, column, row);
            histogram.update(color, (count) => count + 1, ifAbsent: () => 1);
          }
        }
        final ink = histogram.entries
            .where((entry) => entry.value >= 3)
            .map((entry) => entry.key)
            .reduce((first, second) =>
                _contrast(first, background) > _contrast(second, background)
                    ? first
                    : second);
        results.add(_contrast(ink, background));
        debugPrint(
            '搜索提示 ${dark ? '深色' : '浅色'}：背景 ${background.toARGB32().toRadixString(16)}，字形 ${ink.toARGB32().toRadixString(16)}，对比度 ${results.last.toStringAsFixed(2)}:1');
      } finally {
        image.dispose();
      }
    }
    expect(results, everyElement(greaterThanOrEqualTo(4.5)));
  });
}
