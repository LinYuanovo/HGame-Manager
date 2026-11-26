import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/windows/guide_inline_image.dart';

class _DelayedImageProvider extends ImageProvider<_DelayedImageProvider> {
  _DelayedImageProvider({this.delayEviction = false});

  final bool delayEviction;
  final eviction = Completer<void>();
  final attempts = <Completer<ImageInfo>>[];
  int evictionCount = 0;

  int get loadCount => attempts.length;

  @override
  Future<_DelayedImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  Future<bool> evict({
    ImageCache? cache,
    ImageConfiguration configuration = ImageConfiguration.empty,
  }) async {
    evictionCount++;
    if (delayEviction) await eviction.future;
    return super.evict(cache: cache, configuration: configuration);
  }

  @override
  ImageStreamCompleter loadImage(
    _DelayedImageProvider key,
    ImageDecoderCallback decode,
  ) {
    final attempt = Completer<ImageInfo>();
    attempts.add(attempt);
    return OneFrameImageStreamCompleter(attempt.future);
  }
}

Future<void> _pumpImage(
  WidgetTester tester,
  _DelayedImageProvider provider, {
  Object contentIdentity = 'first',
  String imagePath = 'missing.png',
  bool useImageBuilder = false,
}) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.lightTheme(),
    home: Scaffold(
      body: GuideInlineImage(
        imagePath: imagePath,
        contentIdentity: contentIdentity,
        imageProvider: provider,
        imageBuilder: useImageBuilder
            ? (_, provider, onError) => Image(
                  key: const ValueKey('original-image'),
                  image: provider,
                  errorBuilder: onError,
                )
            : null,
      ),
    ),
  ));
}

Future<void> _expectFailure(WidgetTester tester, String name) async {
  for (var attempt = 0; attempt < 10; attempt++) {
    await tester.pump();
    if (find.byKey(ValueKey('guide-image-$name')).evaluate().isNotEmpty) {
      expect(find.byKey(const ValueKey('guide-image-retry')), findsOneWidget);
      expect(tester.takeException(), isNull);
      return;
    }
  }
  fail('未显示 $name 配图错误');
}

void main() {
  testWidgets('注入替身首次自动加载，失败后才显示重试且不暴露原始错误', (tester) async {
    final provider = _DelayedImageProvider();
    await _pumpImage(tester, provider, imagePath: 'https://example.invalid/a');
    expect(provider.loadCount, 1);
    expect(find.byKey(const ValueKey('guide-image-retry')), findsNothing);
    provider.attempts.single.completeError(StateError('原始错误和秘密地址'));
    await _expectFailure(tester, 'network');
    expect(find.textContaining('原始错误'), findsNothing);
    expect(find.textContaining('example.invalid'), findsNothing);
  });

  testWidgets('替身不走本地文件检查，真实流错误显示解码提示', (tester) async {
    final provider = _DelayedImageProvider();
    await _pumpImage(tester, provider, useImageBuilder: true);
    expect(provider.loadCount, 1);
    expect(find.byKey(const ValueKey('original-image')), findsOneWidget);
    provider.attempts.single.completeError(StateError('损坏图片'));
    await _expectFailure(tester, 'decode');
    expect(find.byKey(const ValueKey('original-image')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('guide-image-retry')));
    await tester.pump();
    expect(provider.evictionCount, 1);
    expect(provider.loadCount, 2);
    expect(find.byKey(const ValueKey('guide-image-retry')), findsNothing);
  });

  testWidgets('同内容重建不重复请求，失败后仅手动重试一次', (tester) async {
    final provider = _DelayedImageProvider();
    await _pumpImage(tester, provider);
    await _pumpImage(tester, provider);
    expect(provider.loadCount, 1);
    provider.attempts.single.completeError(StateError('暂时失败'));
    await _expectFailure(tester, 'decode');
    await tester.pump(const Duration(seconds: 2));
    expect(provider.loadCount, 1);
    await tester.tap(find.byKey(const ValueKey('guide-image-retry')));
    await tester.pump();
    expect(provider.evictionCount, 1);
    expect(provider.loadCount, 2);
  });

  testWidgets('重试期间换游戏，迟到的驱逐和错误都不覆盖新图', (tester) async {
    final provider = _DelayedImageProvider(delayEviction: true);
    await _pumpImage(tester, provider);
    provider.attempts.single.completeError(StateError('旧图失败'));
    await _expectFailure(tester, 'decode');
    await tester.tap(find.byKey(const ValueKey('guide-image-retry')));
    await tester.pump();

    final nextProvider = _DelayedImageProvider();
    await _pumpImage(
      tester,
      nextProvider,
      contentIdentity: 'second',
      useImageBuilder: true,
    );
    expect(nextProvider.loadCount, 1);
    expect(provider.loadCount, 1);
    provider.eviction.complete();
    await tester.pump();
    expect(provider.loadCount, 1);
    expect(find.byKey(const ValueKey('original-image')), findsOneWidget);

    nextProvider.attempts.single.completeError(StateError('新图失败'));
    await _expectFailure(tester, 'decode');
  });
}
