import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

enum GuideImageFailure { missing, decode, network }

class GuideInlineImage extends StatefulWidget {
  const GuideInlineImage(
      {super.key,
      required this.imagePath,
      this.contentIdentity = '',
      this.imageProvider,
      this.imageBuilder});

  final String imagePath;
  final Object contentIdentity;
  final ImageProvider? imageProvider;
  final Widget Function(BuildContext, ImageProvider, ImageErrorWidgetBuilder)?
      imageBuilder;

  @override
  State<GuideInlineImage> createState() => _GuideInlineImageState();
}

class _GuideInlineImageState extends State<GuideInlineImage> {
  late ImageProvider _provider;
  GuideImageFailure? _failure;
  int _generation = 0;
  bool _retrying = false;

  bool get _remote =>
      widget.imagePath.startsWith('https://') ||
      widget.imagePath.startsWith('http://');

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(GuideInlineImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contentIdentity != widget.contentIdentity ||
        oldWidget.imagePath != widget.imagePath ||
        oldWidget.imageProvider != widget.imageProvider) {
      _load();
    }
  }

  void _load() {
    _generation++;
    _retrying = false;
    _failure = null;
    if (widget.imageProvider case final supplied?) {
      _provider = supplied;
    } else if (_remote) {
      _provider = NetworkImage(widget.imagePath);
    } else {
      final file = File(widget.imagePath);
      _provider = FileImage(file);
      if (!file.existsSync()) _failure = GuideImageFailure.missing;
    }
  }

  Future<void> _retry() async {
    if (_retrying) return;
    final generation = _generation;
    setState(() => _retrying = true);
    try {
      await _provider.evict();
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _retrying = false);
      }
      return;
    }
    if (mounted && generation == _generation) setState(_load);
  }

  @override
  Widget build(BuildContext context) {
    final generation = _generation;
    final failure = _failure;
    Widget failed(BuildContext context, Object error, StackTrace? stack) {
      final reason =
          _remote ? GuideImageFailure.network : GuideImageFailure.decode;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _generation && _failure == null) {
          setState(() => _failure = reason);
        }
      });
      return const SizedBox.shrink();
    }

    return Padding(
        padding:
            const EdgeInsets.symmetric(vertical: GlassConstants.spacingSmall),
        child: Align(
            alignment: Alignment.centerLeft,
            child: failure == null
                ? (widget.imageBuilder?.call(context, _provider, failed) ??
                    Image(
                        image: _provider,
                        fit: BoxFit.contain,
                        frameBuilder: appImageFrameBuilder,
                        errorBuilder: failed))
                : Semantics(
                    key: ValueKey('guide-image-${failure.name}'),
                    liveRegion: true,
                    child: GlassContainer(
                        enableBlur: false,
                        boxShadow: const [],
                        padding: const EdgeInsets.symmetric(
                            horizontal: GlassConstants.spacingCompact,
                            vertical: GlassConstants.spacingSmall),
                        child: Wrap(
                            spacing: GlassConstants.spacingSmall,
                            runSpacing: GlassConstants.spacingTiny,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Icon(
                                  failure == GuideImageFailure.network
                                      ? Icons.cloud_off_outlined
                                      : Icons.broken_image_outlined,
                                  size: GlassConstants.iconControl,
                                  color: AppTheme.getTextSecondary(context)),
                              Text(
                                  switch (failure) {
                                    GuideImageFailure.missing =>
                                      '配图文件不存在，请到详情检查配图',
                                    GuideImageFailure.decode =>
                                      '配图无法读取，修复后可重新加载',
                                    GuideImageFailure.network =>
                                      '配图暂时无法载入，请检查网络或稍后重试',
                                  },
                                  style: AppTypography.supporting(context)),
                              TextButton.icon(
                                  key: const ValueKey('guide-image-retry'),
                                  onPressed: _retrying ? null : _retry,
                                  style: AppButtonStyles.muted(context),
                                  icon: const Icon(Icons.refresh,
                                      size: GlassConstants.iconSmall),
                                  label: Text(_retrying ? '正在加载' : '重新加载'))
                            ])))));
  }
}
