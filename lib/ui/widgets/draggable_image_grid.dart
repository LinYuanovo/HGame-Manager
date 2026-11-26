import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/models.dart';
import '../theme/app_theme.dart';
import 'app_reorder_grid.dart';

class DraggableImageGrid extends StatefulWidget {
  final List<GameImage> images;
  final int coverIndex;
  final Function(List<GameImage>) onReorder;
  final Future<void> Function(int index) onDelete;
  final Function(int index) onTap;

  const DraggableImageGrid({
    super.key,
    required this.images,
    this.coverIndex = 0,
    required this.onReorder,
    required this.onDelete,
    required this.onTap,
  });

  @override
  State<DraggableImageGrid> createState() => _DraggableImageGridState();
}

class _DraggableImageGridState extends State<DraggableImageGrid> {
  final _focusNodes = <String, FocusNode>{};

  @override
  void didUpdateWidget(DraggableImageGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    final paths = widget.images.map((image) => image.imagePath).toSet();
    for (final path in _focusNodes.keys.toList()) {
      if (!paths.contains(path)) _focusNodes.remove(path)?.dispose();
    }
  }

  @override
  void dispose() {
    for (final node in _focusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  FocusNode _node(GameImage image) =>
      _focusNodes.putIfAbsent(image.imagePath, FocusNode.new);

  Widget _image(BuildContext context, GameImage image,
      {bool feedback = false}) {
    final selected = widget.coverIndex.clamp(0, widget.images.length - 1);
    final isCover = image.imagePath == widget.images[selected].imagePath;
    final focused = !feedback && _node(image).hasPrimaryFocus;
    final borderWidth =
        isCover ? GlassConstants.spacingMicro : GlassConstants.spacingHairline;
    final index = widget.images.indexOf(image);
    final tile = Semantics(
      button: !feedback,
      selected: isCover,
      label: '图片 ${index + 1}',
      child: GestureDetector(
        onTap: feedback
            ? null
            : () {
                _node(image).requestFocus();
                widget.onTap(index);
              },
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(GlassConstants.radiusSmall),
            border: Border.all(
              color: isCover || focused
                  ? AppTheme.getPrimaryColor(context)
                  : AppTheme.getBorderColor(context),
              width: borderWidth,
            ),
          ),
          child: Padding(
            padding: EdgeInsets.all(borderWidth),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                  GlassConstants.radiusSmall - borderWidth),
              child: Stack(fit: StackFit.expand, children: [
                Image.file(
                  File(image.imagePath),
                  frameBuilder: appImageFrameBuilder,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => ColoredBox(
                    color: AppTheme.getBackgroundColor(context),
                    child: const Center(
                      child: Icon(Icons.broken_image,
                          size: GlassConstants.iconLarge),
                    ),
                  ),
                ),
                if (isCover)
                  Positioned(
                    top: GlassConstants.spacingTiny,
                    left: GlassConstants.spacingTiny,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: AppTheme.getPrimaryColor(context),
                        borderRadius:
                            BorderRadius.circular(GlassConstants.radiusTiny),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: GlassConstants.spacingTight,
                          vertical: GlassConstants.spacingMicro,
                        ),
                        child: Text(
                          '封面',
                          style: TextStyle(
                            fontSize: GlassConstants.fontBadge,
                            color: AppTheme.getTextColorOnPrimary(context),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (!feedback)
                  Positioned(
                    top: GlassConstants.spacingTiny,
                    right: GlassConstants.spacingTiny,
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppTheme.getOverlayColor(context)),
                        child: AppMiniIconButton(
                          icon: Icons.close,
                          tooltip: '移除图片',
                          color: AppTheme.lightForegroundColor,
                          onTap: () => widget.onDelete(index),
                        )),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
    if (feedback) return tile;
    return Focus(
        focusNode: _node(image),
        onFocusChange: (_) {
          if (mounted) setState(() {});
        },
        onKeyEvent: (node, event) {
          if (!node.hasPrimaryFocus ||
              event is! KeyDownEvent ||
              (event.logicalKey != LogicalKeyboardKey.enter &&
                  event.logicalKey != LogicalKeyboardKey.space)) {
            return KeyEventResult.ignored;
          }
          widget.onTap(index);
          return KeyEventResult.handled;
        },
        child: tile);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.images.isEmpty) {
      return Container(
        height: LayoutConstants.galleryEmptyHeight,
        decoration: BoxDecoration(
          color: AppTheme.getBackgroundColor(context),
          borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
          border: Border.all(color: AppTheme.getBorderColor(context)),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_photo_alternate_outlined,
                  size: GlassConstants.iconPlaceholder,
                  color: AppTheme.getTextSecondary(context)),
              const SizedBox(height: GlassConstants.spacingSmall),
              Text('暂无图片，点击添加', style: AppTypography.supporting(context)),
            ],
          ),
        ),
      );
    }
    return AppReorderGrid<GameImage>(
      items: widget.images,
      itemId: (image) => image.imagePath,
      columns: LayoutConstants.galleryGridColumns,
      aspectRatio: LayoutConstants.galleryTileAspect,
      itemFocusNode: _node,
      onReorder: widget.onReorder,
      itemBuilder: (context, image) => _image(context, image),
      feedbackBuilder: (context, image) =>
          _image(context, image, feedback: true),
    );
  }
}
