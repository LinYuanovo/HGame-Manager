import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'layout_reflow.dart';

class AppReorderGrid<T extends Object> extends StatefulWidget {
  const AppReorderGrid(
      {super.key,
      required this.items,
      required this.itemId,
      required this.columns,
      required this.aspectRatio,
      this.padding = EdgeInsets.zero,
      required this.itemBuilder,
      required this.feedbackBuilder,
      required this.onReorder,
      this.enabled = true,
      this.itemFocusNode});

  final List<T> items;
  final Object Function(T) itemId;
  final int columns;
  final double aspectRatio;
  final EdgeInsets padding;
  final Widget Function(BuildContext, T) itemBuilder;
  final Widget Function(BuildContext, T) feedbackBuilder;
  final ValueChanged<List<T>> onReorder;
  final bool enabled;
  final FocusNode Function(T)? itemFocusNode;

  @override
  State<AppReorderGrid<T>> createState() => _AppReorderGridState<T>();
}

class _AppReorderGridState<T extends Object> extends State<AppReorderGrid<T>> {
  final _viewport = GlobalKey();
  final _scroll = ScrollController();
  final _nodes = <Object, FocusNode>{};
  final _captureFocus = FocusNode(skipTraversal: true);
  final _held = ValueNotifier<Object?>(null);
  EdgeDraggingAutoScroller? _autoScroll;
  List<T>? _preview;
  List<Object>? _origin;
  int? _destination;
  int? _pointer;
  Offset? _position;

  List<T> get _items => _preview ?? widget.items;
  FocusNode _focusFor(T item) =>
      widget.itemFocusNode?.call(item) ??
      _nodes.putIfAbsent(widget.itemId(item), FocusNode.new);

  @override
  void didUpdateWidget(AppReorderGrid<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = widget.items.map(widget.itemId).toList();
    if (_held.value != null && (!widget.enabled || !listEquals(ids, _origin))) {
      _clearDrag();
    }
    final removed = _nodes.keys.toSet()..removeAll(ids);
    for (final id in removed) {
      _nodes.remove(id)?.dispose();
    }
  }

  @override
  void dispose() {
    _autoScroll?.stopAutoScroll();
    _held.dispose();
    _captureFocus.dispose();
    _scroll.dispose();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _clearDrag() {
    _autoScroll?.stopAutoScroll();
    _held.value = null;
    _origin = null;
    _preview = null;
    _destination = null;
  }

  void _start(T item, BuildContext tile) {
    _autoScroll = EdgeDraggingAutoScroller(Scrollable.of(tile),
        velocityScalar: GlassConstants.reorderEdgeVelocity,
        onScrollViewScrolled: _updatePosition);
    setState(() {
      _origin = widget.items.map(widget.itemId).toList();
      _held.value = widget.itemId(item);
    });
    _captureFocus.requestFocus();
    _updatePosition();
  }

  void _updatePosition() {
    final pointer = _position;
    final box = _viewport.currentContext?.findRenderObject() as RenderBox?;
    if (!mounted ||
        _held.value == null ||
        pointer == null ||
        box == null ||
        !box.hasSize) {
      return;
    }
    final local = box.globalToLocal(pointer);
    int? next;
    if ((Offset.zero & box.size).contains(local)) {
      const gap = GlassConstants.spacingSmall;
      final width = (box.size.width -
              widget.padding.horizontal -
              gap * (widget.columns - 1)) /
          widget.columns;
      if (width <= 0) return;
      final across = local.dx - widget.padding.left;
      final down = local.dy + _scroll.offset - widget.padding.top;
      final column =
          (across / (width + gap)).floor().clamp(0, widget.columns - 1);
      final row = (down / (width / widget.aspectRatio + gap))
          .floor()
          .clamp(0, widget.items.length);
      final slot = row * widget.columns +
          column +
          (across - column * (width + gap) >= width / 2 ? 1 : 0);
      final from = _origin!.indexOf(_held.value!);
      final index =
          (slot > from ? slot - 1 : slot).clamp(0, widget.items.length - 1);
      if (index != from) next = index;
      _autoScroll?.startAutoScrollIfNecessary(Rect.fromCenter(
          center: pointer,
          width: GlassConstants.spacingSmall.clamp(0, box.size.width),
          height: GlassConstants.spacingPage.clamp(0, box.size.height)));
    } else {
      _autoScroll?.stopAutoScroll();
    }
    if (next == _destination) return;
    setState(() {
      _destination = next;
      _preview = next == null
          ? null
          : _moved(widget.items, _origin!.indexOf(_held.value!), next);
    });
  }

  List<T> _moved(List<T> source, int from, int to) {
    final result = List<T>.of(source);
    result.insert(to, result.removeAt(from));
    return result;
  }

  void _refocus(Object id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.enabled || _held.value != null) return;
      final index =
          widget.items.indexWhere((item) => widget.itemId(item) == id);
      if (index < 0) return;
      final node = _focusFor(widget.items[index]);
      if (node.context == null && _scroll.hasClients) {
        final box = _viewport.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) return;
        const gap = GlassConstants.spacingSmall;
        final width = (box.size.width -
                widget.padding.horizontal -
                gap * (widget.columns - 1)) /
            widget.columns;
        final offset = widget.padding.top +
            (index ~/ widget.columns) * (width / widget.aspectRatio + gap);
        _scroll.jumpTo(offset.clamp(0, _scroll.position.maxScrollExtent));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && node.context != null) node.requestFocus();
        });
      } else if (node.context case final attached?) {
        node.requestFocus();
        Scrollable.ensureVisible(attached,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        Scrollable.ensureVisible(attached,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
      }
    });
  }

  void _finish({bool accept = false}) {
    final id = _held.value;
    if (id == null) return;
    final result = _preview;
    setState(_clearDrag);
    if (accept && result != null) widget.onReorder(result);
    _refocus(id);
  }

  KeyEventResult _key(T item, KeyEvent event) {
    if (!widget.enabled ||
        _held.value != null ||
        event is KeyUpEvent ||
        !HardwareKeyboard.instance.isControlPressed) {
      return KeyEventResult.ignored;
    }
    final from = widget.items
        .indexWhere((entry) => widget.itemId(entry) == widget.itemId(item));
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      LogicalKeyboardKey.arrowUp => -widget.columns,
      LogicalKeyboardKey.arrowDown => widget.columns,
      _ => 0,
    };
    if (delta == 0 || from < 0) return KeyEventResult.ignored;
    final to = from + delta;
    if (to >= 0 && to < widget.items.length) {
      widget.onReorder(_moved(widget.items, from, to));
      _refocus(widget.itemId(item));
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Focus(
        focusNode: _captureFocus,
        onKeyEvent: (_, event) {
          if (_held.value == null ||
              event is! KeyDownEvent ||
              event.logicalKey != LogicalKeyboardKey.escape) {
            return KeyEventResult.ignored;
          }
          _finish();
          return KeyEventResult.handled;
        },
        child: Listener(
            onPointerDown: (event) {
              if (_pointer == null) {
                _pointer = event.pointer;
                _position = event.position;
              }
            },
            onPointerMove: (event) {
              if (_pointer == event.pointer) {
                _position = event.position;
                _updatePosition();
              }
            },
            onPointerUp: (event) {
              if (_pointer == event.pointer) _pointer = null;
            },
            onPointerCancel: (event) {
              if (_pointer == event.pointer) {
                _pointer = null;
                _finish();
              }
            },
            child: DragTarget<T>(
                onWillAcceptWithDetails: (details) =>
                    widget.enabled && widget.items.contains(details.data),
                onAcceptWithDetails: (details) {
                  if (_held.value == widget.itemId(details.data)) {
                    _finish(accept: true);
                  }
                },
                builder: (context, candidates, rejected) => GridView.builder(
                    key: _viewport,
                    controller: _scroll,
                    padding: widget.padding,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: widget.columns,
                        mainAxisSpacing: GlassConstants.spacingSmall,
                        crossAxisSpacing: GlassConstants.spacingSmall,
                        childAspectRatio: widget.aspectRatio),
                    itemCount: items.length,
                    findChildIndexCallback: (key) {
                      if (key is! ValueKey<Object>) return null;
                      final index = items.indexWhere(
                          (item) => widget.itemId(item) == key.value);
                      return index < 0 ? null : index;
                    },
                    itemBuilder: (tile, index) => _tile(tile, items[index])))));
  }

  Widget _tile(BuildContext tile, T item) {
    final id = widget.itemId(item);
    final node = widget.itemFocusNode?.call(item);
    final moving = _held.value == id;
    final card = widget.itemBuilder(tile, item);
    return LayoutReflow(
        key: ValueKey<Object>(id),
        revision: _items,
        animate: !moving,
        child: Focus(
            focusNode: node == null ? _focusFor(item) : null,
            canRequestFocus: node == null && widget.enabled,
            skipTraversal: node != null,
            onKeyEvent: (_, event) => _key(item, event),
            child: LayoutBuilder(builder: (context, constraints) {
              return MouseRegion(
                  cursor: !widget.enabled
                      ? MouseCursor.defer
                      : _held.value != null
                          ? SystemMouseCursors.grabbing
                          : SystemMouseCursors.grab,
                  child: Stack(fit: StackFit.expand, children: [
                    Draggable<T>(
                        data: item,
                        maxSimultaneousDrags:
                            widget.enabled && _held.value == null ? 1 : 0,
                        dragAnchorStrategy: pointerDragAnchorStrategy,
                        onDragStarted: () => _start(item, tile),
                        onDraggableCanceled: (_, __) => _finish(),
                        feedback: ValueListenableBuilder<Object?>(
                            valueListenable: _held,
                            child: SizedBox.fromSize(
                                size: constraints.biggest,
                                child: DefaultTextStyle(
                                    style: DefaultTextStyle.of(context).style,
                                    child:
                                        widget.feedbackBuilder(context, item))),
                            builder: (context, active, child) {
                              if (active != id) return const SizedBox.shrink();
                              return FractionalTranslation(
                                  translation:
                                      GlassConstants.reorderFeedbackAnchor,
                                  child: Transform.scale(
                                      scale:
                                          GlassConstants.reorderFeedbackScale,
                                      alignment: Alignment.bottomCenter,
                                      child: child));
                            }),
                        child: moving
                            ? DecoratedBox(
                                decoration: BoxDecoration(
                                    color:
                                        AppButtonStyles.controlOverlay(context)
                                            .resolve({WidgetState.hovered}),
                                    borderRadius: BorderRadius.circular(
                                        GlassConstants.radiusSmall)))
                            : card),
                    if (moving && _destination != null)
                      Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: SizedBox(
                              key: const ValueKey('reorder-insertion'),
                              width: GlassConstants.spacingMicro,
                              height: constraints.maxHeight,
                              child: DecoratedBox(
                                  decoration: BoxDecoration(
                                      color: AppTheme.getPrimaryColor(context),
                                      borderRadius: BorderRadius.circular(
                                          GlassConstants.radiusIndicator)))))
                  ]));
            })));
  }
}
