import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as path;
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/windows/guide_inline_image.dart';

Future<List<int>> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawPaint(Paint());
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    return (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

class _ReadingFixture extends StatefulWidget {
  const _ReadingFixture({super.key, required this.image});

  final Widget image;

  @override
  State<_ReadingFixture> createState() => _ReadingFixtureState();
}

class _ReadingFixtureState extends State<_ReadingFixture> {
  final focusNode = FocusNode();
  final scrollController = ScrollController();

  @override
  void dispose() {
    focusNode.dispose();
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scrollController,
            child: Column(
              children: [
                Focus(focusNode: focusNode, child: const Text('前文')),
                const SizedBox(height: 500),
                widget.image,
                const SizedBox(height: 500),
                const Text('后文'),
              ],
            ),
          ),
        ),
      );
}

Future<void> _waitFor(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 100 && !condition(); attempt++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(condition(), isTrue, reason: '等待真实图片或网络状态超时');
}

Future<void> _expectRawImage(
  WidgetTester tester,
  int width,
  int height,
) async {
  await _waitFor(
      tester,
      () => tester.widgetList<RawImage>(find.byType(RawImage)).any((image) =>
          image.image?.width == width && image.image?.height == height));
  expect(tester.takeException(), isNull);
}

void _expectReadingContext(_ReadingFixtureState state) {
  expect(state.focusNode.hasFocus, isTrue);
  expect(state.scrollController.offset, greaterThan(0));
  expect(state.scrollController.offset,
      lessThanOrEqualTo(state.scrollController.position.maxScrollExtent));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('本地缺失、损坏和同路径修复保留正文、焦点和滚动位置', (tester) async {
    final temporary = await Directory.systemTemp.createTemp('hgm_guide_image_');
    final imagePath = path.join(temporary.path, 'guide.png');
    final fixtureKey = GlobalKey<_ReadingFixtureState>();

    Widget fixture() => _ReadingFixture(
          key: fixtureKey,
          image: GuideInlineImage(
            imagePath: imagePath,
            contentIdentity: temporary.path,
          ),
        );

    try {
      await tester.pumpWidget(fixture());
      expect(find.byKey(const ValueKey('guide-image-missing')), findsOneWidget);
      expect(find.byKey(const ValueKey('guide-image-retry')), findsOneWidget);
      expect(find.textContaining(temporary.path), findsNothing);
      final state = fixtureKey.currentState!;
      state.focusNode.requestFocus();
      state.scrollController.jumpTo(100);
      await tester.pump();
      _expectReadingContext(state);

      await File(imagePath).writeAsBytes(<int>[0, 1, 2, 3], flush: true);
      final retry = find.byKey(const ValueKey('guide-image-retry'));
      await tester.ensureVisible(retry);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('guide-image-retry')));
      await _waitFor(
          tester,
          () => find
              .byKey(const ValueKey('guide-image-decode'))
              .evaluate()
              .isNotEmpty);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('PathNotFoundException'), findsNothing);
      expect(state.scrollController.offset, greaterThan(0));
      expect(find.text('前文'), findsOneWidget);
      expect(find.text('后文'), findsOneWidget);

      await File(imagePath).writeAsBytes(await _png(640, 320), flush: true);
      await tester.tap(find.byKey(const ValueKey('guide-image-retry')));
      await _expectRawImage(tester, 640, 320);
      expect(find.byKey(const ValueKey('guide-image-decode')), findsNothing);
      expect(find.byKey(const ValueKey('guide-image-retry')), findsNothing);
      expect(
          tester.widget<RawImage>(find.byType(RawImage)).fit, BoxFit.contain);
      expect(tester.getSize(find.byType(RawImage)), const Size(640, 320));
      expect(state.scrollController.offset, greaterThan(0));
      expect(find.text('前文'), findsOneWidget);
      expect(find.text('后文'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      imageCache.clear();
      imageCache.clearLiveImages();
      await temporary.delete(recursive: true);
    }
  }, skip: !Platform.isWindows);

  testWidgets('回环 503 自动失败一次，显式重试恢复且不自动重复请求', (tester) async {
    final bytes = await _png(320, 480);
    var requests = 0;
    var succeeds = false;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      if (!succeeds) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
      } else {
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(bytes);
      }
      await request.response.close();
    });
    final url = 'http://127.0.0.1:${server.port}/guide.png';

    try {
      await tester.pumpWidget(_ReadingFixture(
        image: GuideInlineImage(
          imagePath: url,
          contentIdentity: url,
        ),
      ));
      await _waitFor(tester, () => requests == 1);
      await _waitFor(
          tester,
          () => find
              .byKey(const ValueKey('guide-image-network'))
              .evaluate()
              .isNotEmpty);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('guide-image-retry')), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(requests, 1);
      succeeds = true;
      await tester.tap(find.byKey(const ValueKey('guide-image-retry')));
      await _waitFor(tester, () => requests == 2);
      await _expectRawImage(tester, 320, 480);
      expect(requests, 2);
      expect(find.byKey(const ValueKey('guide-image-retry')), findsNothing);
      expect(tester.getSize(find.byType(RawImage)), const Size(320, 480));
      expect(find.text('前文'), findsOneWidget);
      expect(find.text('后文'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(requests, 2);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await server.close(force: true);
      imageCache.clear();
      imageCache.clearLiveImages();
    }
  }, skip: !Platform.isWindows);

  testWidgets('切换游戏后旧响应不覆盖新图，每个地址只自动请求一次', (tester) async {
    final oldBytes = await _png(200, 100);
    final newBytes = await _png(120, 240);
    final oldRequest = Completer<void>();
    final newRequest = Completer<void>();
    var oldRequests = 0;
    var newRequests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path == '/old.png') {
        oldRequests++;
        await oldRequest.future;
        request.response.add(oldBytes);
      } else {
        newRequests++;
        await newRequest.future;
        request.response.add(newBytes);
      }
      await request.response.close();
    });
    final fixtureKey = GlobalKey<_ReadingFixtureState>();

    try {
      await tester.pumpWidget(_ReadingFixture(
        key: fixtureKey,
        image: GuideInlineImage(
          imagePath: 'http://127.0.0.1:${server.port}/old.png',
          contentIdentity: 'old',
        ),
      ));
      await _waitFor(tester, () => oldRequests == 1);
      final state = fixtureKey.currentState!;
      state.focusNode.requestFocus();
      state.scrollController.jumpTo(100);
      await tester.pump();

      await tester.pumpWidget(_ReadingFixture(
        key: fixtureKey,
        image: GuideInlineImage(
          imagePath: 'http://127.0.0.1:${server.port}/new.png',
          contentIdentity: 'new',
        ),
      ));
      await _waitFor(tester, () => newRequests == 1);
      newRequest.complete();
      await _expectRawImage(tester, 120, 240);
      oldRequest.complete();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      expect(oldRequests, 1);
      expect(newRequests, 1);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image?.width, 120);
      expect(tester.getSize(find.byType(RawImage)), const Size(120, 240));
      expect(find.byType(GuideInlineImage), findsOneWidget);
      _expectReadingContext(state);
    } finally {
      if (!oldRequest.isCompleted) oldRequest.complete();
      if (!newRequest.isCompleted) newRequest.complete();
      await tester.pumpWidget(const SizedBox.shrink());
      await server.close(force: true);
      imageCache.clear();
      imageCache.clearLiveImages();
    }
  }, skip: !Platform.isWindows);
}
