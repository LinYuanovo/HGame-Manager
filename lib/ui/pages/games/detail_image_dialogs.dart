import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/models/models.dart';
import '../../theme/app_theme.dart';
import '../../widgets/picture_motion.dart';

class DetailImageViewerDialog extends StatefulWidget {
  final List<GameImage> images;
  final int initialIndex;
  final Object? Function(String) anchorFor;

  const DetailImageViewerDialog(
      {super.key,
      required this.images,
      required this.initialIndex,
      required this.anchorFor});

  @override
  State<DetailImageViewerDialog> createState() => _ImageViewerDialogState();
}

class _ImageViewerDialogState extends State<DetailImageViewerDialog> {
  late int _currentIndex;
  late FocusNode _focusNode;
  double _scale = 1.0;
  bool _panning = false;
  Offset _offset = Offset.zero;
  static const double _minScale = 0.2;
  static const double _maxScale = 5.0;
  static const double _scaleStep = 0.2;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _focusNode = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _previous() {
    if (_currentIndex > 0) {
      setState(() {
        _currentIndex--;
        _scale = 1.0;
        _offset = Offset.zero;
      });
    }
  }

  void _next() {
    if (_currentIndex < widget.images.length - 1) {
      setState(() {
        _currentIndex++;
        _scale = 1.0;
        _offset = Offset.zero;
      });
    }
  }

  void _close() {
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).pop();
  }

  void _handleScale(double delta, Offset focalOffset) {
    setState(() {
      final oldScale = _scale;
      if (delta > 0) {
        _scale = (_scale + _scaleStep).clamp(_minScale, _maxScale);
      } else {
        _scale = (_scale - _scaleStep).clamp(_minScale, _maxScale);
      }
      if (_scale <= 1.0) {
        _offset = Offset.zero;
      } else {
        final ratio = _scale / oldScale;
        _offset = focalOffset + (_offset - focalOffset) * ratio;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    final viewerW = screenSize.width * 0.8;
    final viewerH = screenSize.height * 0.8;
    final isDraggable = _scale > 1.0;

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            _close();
            return KeyEventResult.handled;
          } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _previous();
            return KeyEventResult.handled;
          } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _next();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: EdgeInsets.zero,
        child: GestureDetector(
          onTap: _close,
          child: Container(
            width: screenSize.width,
            height: screenSize.height,
            color: Colors.transparent,
            alignment: Alignment.center,
            child: GestureDetector(
              onTap: () {},
              child: Container(
                width: viewerW,
                height: viewerH,
                decoration: BoxDecoration(
                  color:
                      AppTheme.getSurfaceColor(context).withValues(alpha: 0.95),
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusLarge),
                  border: Border.all(
                      color: AppTheme.getBorderColor(context)
                          .withValues(alpha: 0.3)),
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.getShadowColor(context),
                      blurRadius: 30,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Row(
                        children: [
                          SizedBox(
                            width: 60,
                            child: GestureDetector(
                              onTap: _previous,
                              child: Container(
                                color: Colors.transparent,
                                alignment: Alignment.center,
                                child: _currentIndex > 0
                                    ? Icon(Icons.chevron_left,
                                        size: GlassConstants.iconPlaceholder,
                                        color: AppTheme.getDetailTextPrimary(
                                                context)
                                            .withValues(alpha: 0.5))
                                    : const SizedBox.shrink(),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Listener(
                              onPointerSignal: (pointerSignal) {
                                if (pointerSignal is PointerScrollEvent) {
                                  final box = pointerSignal.localPosition;
                                  final center =
                                      Offset((viewerW - 120) / 2, viewerH / 2);
                                  _handleScale(
                                      pointerSignal.scrollDelta.dy > 0 ? -1 : 1,
                                      box - center);
                                }
                              },
                              child: GestureDetector(
                                onScaleStart: (_) =>
                                    setState(() => _panning = true),
                                onScaleEnd: (_) =>
                                    setState(() => _panning = false),
                                onScaleUpdate: (details) {
                                  if (isDraggable &&
                                      details.pointerCount == 1) {
                                    setState(() {
                                      _offset += details.focalPointDelta;
                                      final scaledW = (viewerW - 120) * _scale;
                                      final scaledH = (viewerH - 80) * _scale;
                                      double maxDx = 0, maxDy = 0;
                                      if (scaledW > viewerW - 120)
                                        maxDx = (scaledW - (viewerW - 120)) / 2;
                                      if (scaledH > viewerH - 80)
                                        maxDy = (scaledH - (viewerH - 80)) / 2;
                                      _offset = Offset(
                                        _offset.dx.clamp(-maxDx, maxDx),
                                        _offset.dy.clamp(-maxDy, maxDy),
                                      );
                                    });
                                  }
                                },
                                child: Container(
                                  color: Colors.transparent,
                                  padding: const EdgeInsets.symmetric(
                                      vertical: GlassConstants.spacingPage),
                                  child: Center(
                                    child: widget.images.isNotEmpty &&
                                            _currentIndex < widget.images.length
                                        ? AnimatedContainer(
                                            key: ValueKey(widget
                                                .images[_currentIndex]
                                                .imagePath),
                                            duration: _panning
                                                ? Duration.zero
                                                : AppMotion.duration(
                                                    context, AppMotion.fast),
                                            curve: AppMotion.curve,
                                            transform: Matrix4.identity()
                                              ..translateByDouble(
                                                  _offset.dx, _offset.dy, 0, 1)
                                              ..scaleByDouble(
                                                  _scale, _scale, 1, 1),
                                            transformAlignment:
                                                Alignment.center,
                                            child: AppMotionValue(
                                              begin: 0,
                                              target: 1,
                                              duration: AppMotion.fast,
                                              builder:
                                                  (context, value, child) =>
                                                      Opacity(
                                                          opacity: value,
                                                          child: child),
                                              child: pictureHero(
                                                  context,
                                                  widget.anchorFor(widget
                                                      .images[_currentIndex]
                                                      .imagePath),
                                                  _buildViewerImage(widget
                                                      .images[_currentIndex]
                                                      .imagePath)),
                                            ),
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 60,
                            child: GestureDetector(
                              onTap: _next,
                              child: Container(
                                color: Colors.transparent,
                                alignment: Alignment.center,
                                child: _currentIndex < widget.images.length - 1
                                    ? Icon(Icons.chevron_right,
                                        size: GlassConstants.iconPlaceholder,
                                        color: AppTheme.getDetailTextPrimary(
                                                context)
                                            .withValues(alpha: 0.5))
                                    : const SizedBox.shrink(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Close button
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: _close,
                          borderRadius:
                              BorderRadius.circular(GlassConstants.radiusLarge),
                          child: Container(
                            padding: const EdgeInsets.all(
                                GlassConstants.spacingSmall),
                            decoration: BoxDecoration(
                              color: AppTheme.getBackgroundColor(context)
                                  .withValues(alpha: 0.5),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(Icons.close,
                                size: GlassConstants.iconSection,
                                color: AppTheme.getDetailTextPrimary(context)),
                          ),
                        ),
                      ),
                    ),
                    // Counter
                    Positioned(
                      top: 12,
                      left: 16,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: GlassConstants.spacingInline,
                            vertical: GlassConstants.spacingTiny),
                        decoration: BoxDecoration(
                          color: AppTheme.getBackgroundColor(context)
                              .withValues(alpha: 0.5),
                          borderRadius:
                              BorderRadius.circular(GlassConstants.radiusSmall),
                        ),
                        child: Text(
                            '${_currentIndex + 1} / ${widget.images.length}',
                            style: TextStyle(
                                color: AppTheme.getDetailTextPrimary(context),
                                fontSize: GlassConstants.fontBody)),
                      ),
                    ),
                    // Zoom percentage
                    Positioned(
                      top: 12,
                      left: 100,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: GlassConstants.spacingInline,
                            vertical: GlassConstants.spacingTiny),
                        decoration: BoxDecoration(
                          color: AppTheme.getBackgroundColor(context)
                              .withValues(alpha: 0.5),
                          borderRadius:
                              BorderRadius.circular(GlassConstants.radiusSmall),
                        ),
                        child: Text('${(_scale * 100).round()}%',
                            style: TextStyle(
                                color: AppTheme.getDetailTextPrimary(context),
                                fontSize: GlassConstants.fontBody)),
                      ),
                    ),
                    // Reset button
                    if (_scale != 1.0)
                      Positioned(
                        top: 12,
                        left: 160,
                        child: GestureDetector(
                          onTap: () => setState(() {
                            _scale = 1.0;
                            _offset = Offset.zero;
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: GlassConstants.spacingInline,
                                vertical: GlassConstants.spacingTiny),
                            decoration: BoxDecoration(
                              color: AppTheme.getBackgroundColor(context)
                                  .withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(
                                  GlassConstants.radiusSmall),
                            ),
                            child: Text('重置',
                                style: TextStyle(
                                    color: AppTheme.getPrimaryColor(context),
                                    fontSize: GlassConstants.fontBody)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildViewerImage(String imagePath) {
    if (_isRemoteImagePath(imagePath)) {
      final url = imagePath.startsWith('//') ? 'https:$imagePath' : imagePath;
      return CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.contain,
        placeholder: (_, __) =>
            const AppSkeleton(layout: SkeletonLayout.image, label: '正在加载图片'),
        fadeInDuration: AppMotion.duration(context, AppMotion.fast),
        fadeOutDuration: AppMotion.duration(context, AppMotion.fast),
        errorWidget: (_, __, ___) => _buildBrokenImageIcon(),
        httpHeaders: const {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
          'Referer': 'https://www.dlsite.com/',
        },
      );
    }

    return Image.file(
      File(imagePath),
      frameBuilder: appImageFrameBuilder,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => _buildBrokenImageIcon(),
    );
  }

  Widget _buildBrokenImageIcon() {
    return Icon(
      Icons.broken_image,
      size: GlassConstants.iconEmptyState,
      color: AppTheme.getDetailTextPrimary(context).withValues(alpha: 0.3),
    );
  }

  bool _isRemoteImagePath(String imagePath) =>
      imagePath.startsWith('http://') ||
      imagePath.startsWith('https://') ||
      imagePath.startsWith('//');
}

class DetailImageSelectionDialog extends StatelessWidget {
  final List<GameImage> images;

  const DetailImageSelectionDialog({super.key, required this.images});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.getSurfaceColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(GlassConstants.radiusLarge),
      ),
      child: Container(
        width: MediaQuery.of(context).size.width * 0.5,
        height: 400,
        padding: const EdgeInsets.all(GlassConstants.spacingLarge),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.photo_library,
                    color: AppTheme.getPrimaryColor(context),
                    size: GlassConstants.iconMedium),
                const SizedBox(width: GlassConstants.spacingCompact),
                Expanded(
                  child: Text(
                    '选择图片',
                    style: AppTypography.dialogTitle(context),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            Text(
              '选择一张图片插入到内容中',
              style: TextStyle(
                  fontSize: GlassConstants.fontSmall,
                  color: AppTheme.getTextSecondary(context)),
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            Expanded(
              child: GridView.builder(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                  childAspectRatio: 16 / 9,
                ),
                itemCount: images.length,
                itemBuilder: (context, index) {
                  final image = images[index];
                  return GestureDetector(
                    onTap: () => Navigator.pop(context, image),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius:
                            BorderRadius.circular(GlassConstants.radiusSmall),
                        border: Border.all(
                            color: AppTheme.getBorderColor(context)
                                .withValues(alpha: 0.3)),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                            GlassConstants.radiusSmall - 1),
                        child: Image.file(
                          File(image.imagePath),
                          frameBuilder: appImageFrameBuilder,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(
                            color: AppTheme.getBackgroundColor(context)
                                .withValues(alpha: 0.3),
                            child: const Center(
                                child: Icon(Icons.broken_image,
                                    size: GlassConstants.iconLarge)),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
