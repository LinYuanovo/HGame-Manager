import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

class ReviewPreviewButton extends StatefulWidget {
  const ReviewPreviewButton(
      {super.key,
      required this.review,
      required this.onTap,
      required this.onDoubleTap});

  final String review;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  @override
  State<ReviewPreviewButton> createState() => _ReviewPreviewButtonState();
}

class _ReviewPreviewButtonState extends State<ReviewPreviewButton> {
  final _portal = OverlayPortalController();
  final _focus = FocusNode();
  final _anchor = GlobalKey();
  Timer? _openTimer;
  Timer? _closeTimer;
  ModalRoute<dynamic>? _route;
  ScrollPosition? _scroll;
  bool _overButton = false;
  bool _overCard = false;
  bool _focusIntent = false;
  bool _hoverSuppressed = false;
  bool _checkScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    final scroll = Scrollable.maybeOf(context)?.position;
    if (!identical(scroll, _scroll)) {
      _scroll?.removeListener(_onScroll);
      _scroll = scroll;
      _scroll?.addListener(_onScroll);
    }
    if (_route?.isCurrent == false) _scheduleVisibilityCheck();
  }

  @override
  void didUpdateWidget(ReviewPreviewButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.review.trim().isEmpty && oldWidget.review != widget.review) {
      _scheduleVisibilityCheck();
    }
  }

  void _scheduleVisibilityCheck() {
    if (_checkScheduled) return;
    _checkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      if (mounted &&
          (_route?.isCurrent == false ||
              widget.review.trim().isEmpty ||
              !_anchorVisible)) {
        _hide();
      }
    });
  }

  void _onScroll() {
    if (_openTimer != null || _portal.isShowing) _scheduleVisibilityCheck();
  }

  bool get _anchorVisible {
    final box = _anchor.currentContext?.findRenderObject();
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        box.size.isEmpty) {
      return false;
    }
    var rect = MatrixUtils.transformRect(
        box.getTransformTo(null), Offset.zero & box.size);
    RenderObject child = box;
    while (child.parent != null && !rect.isEmpty) {
      final parent = child.parent!;
      if (parent is RenderOffstage && parent.offstage) return false;
      final clip = parent.describeApproximatePaintClip(child);
      if (clip != null) {
        rect = rect.intersect(
            MatrixUtils.transformRect(parent.getTransformTo(null), clip));
      }
      child = parent;
    }
    return rect.isFinite && !rect.isEmpty;
  }

  bool get _interested =>
      (_overButton && !_hoverSuppressed) || _overCard || _focusIntent;

  void _updateIntent() {
    if (_interested) {
      _closeTimer?.cancel();
      _closeTimer = null;
      if (_portal.isShowing ||
          _openTimer != null ||
          widget.review.trim().isEmpty) {
        return;
      }
      _openTimer = Timer(GlassConstants.reviewPreviewOpenDelay, () {
        _openTimer = null;
        if (!mounted ||
            !_interested ||
            _route?.isCurrent == false ||
            !_anchorVisible) {
          return;
        }
        _portal.show();
        FocusManager.instance.addEarlyKeyEventHandler(_onPreviewKey);
      });
    } else {
      _openTimer?.cancel();
      _openTimer = null;
      if (_portal.isShowing) {
        _closeTimer ??= Timer(GlassConstants.reviewPreviewCloseDelay, _hide);
      }
    }
  }

  void _hide() {
    _openTimer?.cancel();
    _closeTimer?.cancel();
    _openTimer = _closeTimer = null;
    _overCard = _focusIntent = false;
    _hoverSuppressed = _overButton;
    if (_portal.isShowing) {
      FocusManager.instance.removeEarlyKeyEventHandler(_onPreviewKey);
      _portal.hide();
    }
  }

  KeyEventResult _onPreviewKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        _route?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    _hide();
    return KeyEventResult.handled;
  }

  void _activate(VoidCallback action) {
    _hide();
    action();
  }

  @override
  void dispose() {
    _openTimer?.cancel();
    _closeTimer?.cancel();
    FocusManager.instance.removeEarlyKeyEventHandler(_onPreviewKey);
    _scroll?.removeListener(_onScroll);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppTheme.getPrimaryColor(context);
    return OverlayPortal.overlayChildLayoutBuilder(
      controller: _portal,
      overlayChildBuilder: (context, info) {
        final anchor = MatrixUtils.transformRect(
            info.childPaintTransform, Offset.zero & info.childSize);
        return CustomSingleChildLayout(
            delegate: _ReviewPlacement(anchor, MediaQuery.paddingOf(context)),
            child: MouseRegion(
              onEnter: (_) {
                _overCard = true;
                _updateIntent();
              },
              onExit: (_) {
                _overCard = false;
                _updateIntent();
              },
              child: AppEntrance(
                  child: GlassContainer(
                key: const ValueKey('review-preview-card'),
                color: AppTheme.getSurfaceColor(context),
                border: Border.all(color: AppTheme.getBorderColor(context)),
                padding: const EdgeInsets.all(GlassConstants.spacingCompact),
                child: ClipRect(
                    child: SingleChildScrollView(
                        physics: const NeverScrollableScrollPhysics(),
                        child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                Icon(Icons.comment_outlined,
                                    size: GlassConstants.iconCompact,
                                    color: accent),
                                const SizedBox(
                                    width: GlassConstants.spacingTight),
                                Flexible(
                                    child: Text('评论预览',
                                        style: AppTypography.control(context)))
                              ]),
                              const SizedBox(
                                  height: GlassConstants.spacingSmall),
                              Text(widget.review,
                                  maxLines: LayoutConstants
                                      .reviewPreviewMaxLines,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.supporting(context)
                                      .copyWith(
                                          color: AppTheme.getTextPrimary(
                                              context))),
                            ]))),
              )),
            ));
      },
      child: MouseRegion(
        key: _anchor,
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          _overButton = true;
          _hoverSuppressed = false;
          _updateIntent();
        },
        onExit: (_) {
          _overButton = false;
          _hoverSuppressed = false;
          _updateIntent();
        },
        child: TapRegion(
            onTapOutside: (_) {
              if (!_overCard && (_portal.isShowing || _openTimer != null)) {
                _hide();
              }
            },
            child: Semantics(
              button: true,
              label: '评论',
              hint: '查看完整评论，双击复制',
              child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: const ValueKey('review-preview-trigger'),
                    focusNode: _focus,
                    onFocusChange: (focused) {
                      _focusIntent = focused;
                      _updateIntent();
                    },
                    onTap: () => _activate(widget.onTap),
                    onDoubleTap: () => _activate(widget.onDoubleTap),
                    overlayColor: AppButtonStyles.controlOverlay(context),
                    borderRadius:
                        BorderRadius.circular(GlassConstants.radiusCompact),
                    child: Ink(
                      decoration: BoxDecoration(
                          color: AppTheme.getSurfaceColor(context),
                          borderRadius: BorderRadius.circular(
                              GlassConstants.radiusCompact),
                          border: Border.all(
                              color: AppTheme.getBorderColor(context))),
                      padding: const EdgeInsets.symmetric(
                          horizontal: GlassConstants.spacingSmall,
                          vertical: GlassConstants.spacingTiny),
                      child: ExcludeSemantics(
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.comment_outlined,
                            size: GlassConstants.iconCompact, color: accent),
                        const SizedBox(width: GlassConstants.spacingTiny),
                        Text('评论',
                            style: AppTypography.control(context).copyWith(
                                fontSize: GlassConstants.fontSmall,
                                color: accent))
                      ])),
                    ),
                  )),
            )),
      ),
    );
  }
}

class _ReviewPlacement extends SingleChildLayoutDelegate {
  const _ReviewPlacement(this.anchor, this.padding);
  final Rect anchor;
  final EdgeInsets padding;
  static const _gap = GlassConstants.spacingSmall;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final width = math.min(LayoutConstants.reviewPreviewWidth,
        math.max(0.0, size.width - padding.horizontal - _gap * 2));
    final room = math.max(anchor.top - padding.top,
            size.height - padding.bottom - anchor.bottom) -
        _gap * 2;
    return BoxConstraints.tightFor(width: width)
        .copyWith(maxHeight: math.max(0.0, room));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = padding.left + _gap;
    final top = padding.top + _gap;
    final bottom = size.height - padding.bottom - _gap;
    final below = anchor.bottom + _gap;
    final desired = below + childSize.height <= bottom
        ? below
        : anchor.top - _gap - childSize.height;
    return Offset(
        anchor.left
            .clamp(
                left,
                math.max(
                    left, size.width - padding.right - _gap - childSize.width))
            .toDouble(),
        desired
            .clamp(top, math.max(top, bottom - childSize.height))
            .toDouble());
  }

  @override
  bool shouldRelayout(_ReviewPlacement oldDelegate) =>
      anchor != oldDelegate.anchor || padding != oldDelegate.padding;
}
