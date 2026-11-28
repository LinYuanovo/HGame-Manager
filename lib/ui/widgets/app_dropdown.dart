import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// 菜单按内容定宽；鼠标点击定位，键盘打开时与选择框右边缘对齐。
class AppDropdown<T> extends StatefulWidget {
  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final bool isExpanded;
  final bool isDense;
  final double? width;
  final double? height;
  final EdgeInsetsGeometry padding;
  final Widget? hint;
  final Widget? icon;
  final TextStyle? textStyle;
  final double? menuMaxHeight;

  const AppDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.isExpanded = false,
    this.isDense = false,
    this.width,
    this.height,
    this.padding = const EdgeInsets.symmetric(
        horizontal: GlassConstants.spacingCompact,
        vertical: GlassConstants.spacingTiny),
    this.hint,
    this.icon,
    this.textStyle,
    this.menuMaxHeight,
  });

  @override
  State<AppDropdown<T>> createState() => _AppDropdownState<T>();
}

class _AppDropdownState<T> extends State<AppDropdown<T>>
    with WidgetsBindingObserver {
  final _focusNode = FocusNode();
  Offset? _pointerPosition;
  _DropdownRoute<T>? _route;
  bool get _enabled => widget.onChanged != null && widget.items.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _removeMenu() {
    final route = _route;
    _route = null;
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }

  @override
  void didChangeMetrics() => _removeMenu();

  @override
  void didUpdateWidget(covariant AppDropdown<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final route = _route;
    if (route == null) return;
    if (!_enabled ||
        oldWidget.value != widget.value ||
        !route.matchesOptions(widget.items)) {
      _removeMenu();
    } else if (!identical(route.items, widget.items)) {
      route.items = widget.items;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isCurrent) route.changedExternalState();
      });
    }
  }

  @override
  void dispose() {
    _removeMenu();
    WidgetsBinding.instance.removeObserver(this);
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _open([Offset? pointer]) async {
    if (!_enabled || _route != null) return;
    final navigator = Navigator.of(context);
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final box = context.findRenderObject()! as RenderBox;
    final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    _focusNode.requestFocus();
    final route = _DropdownRoute<T>(
      anchor: rect,
      pointer: pointer == null ? null : overlay.globalToLocal(pointer),
      items: widget.items,
      selected: widget.items.indexWhere((item) => item.value == widget.value),
      style: AppTypography.control(context).merge(widget.textStyle),
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      media: MediaQuery.of(context),
      animationStyle: AppMotion.overlayStyle(context),
      maxHeight: widget.menuMaxHeight ?? LayoutConstants.dropdownMaxHeight,
      label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    );
    setState(() => _route = route);
    final selected = await navigator.push<int>(route);
    if (!mounted || _route != route) return;
    setState(() => _route = null);
    if (selected != null) {
      final item = widget.items[selected];
      item.onTap?.call();
      if (mounted) widget.onChanged?.call(item.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = AppTypography.control(context).merge(widget.textStyle);
    final selected = widget.items.where((item) => item.value == widget.value);
    final padding = widget.padding.resolve(Directionality.of(context)) +
        const EdgeInsets.all(GlassConstants.spacingHairline);
    final radius = BorderRadius.circular(GlassConstants.radiusMedium);
    final inputTheme = Theme.of(context).inputDecorationTheme;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowDown): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.arrowUp): ActivateIntent(),
      },
      child: Semantics(
        button: true,
        enabled: _enabled,
        expanded: _route != null,
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: Material(
            color: inputTheme.fillColor ?? AppTheme.getInputFillColor(context),
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: inputTheme.enabledBorder?.borderSide ??
                  BorderSide(color: AppTheme.getBorderColor(context)),
            ),
            clipBehavior: Clip.antiAlias,
            animationDuration: AppMotion.duration(context, AppMotion.fast),
            child: InkWell(
              focusNode: _focusNode,
              canRequestFocus: _enabled,
              borderRadius: radius,
              overlayColor: AppButtonStyles.controlOverlay(context),
              hoverDuration: AppMotion.duration(context, AppMotion.fast),
              splashFactory:
                  AppMotion.reduced(context) ? NoSplash.splashFactory : null,
              onTapDown: _enabled
                  ? (details) => _pointerPosition = details.globalPosition
                  : null,
              onTapCancel: () => _pointerPosition = null,
              onTap: _enabled
                  ? () {
                      final pointer = _pointerPosition;
                      _pointerPosition = null;
                      _open(pointer);
                    }
                  : null,
              child: Padding(
                padding: padding,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      minHeight: widget.isDense
                          ? LayoutConstants.compactDropdownContentHeight
                          : kMinInteractiveDimension),
                  child: DefaultTextStyle(
                    style: _enabled
                        ? style
                        : style.copyWith(
                            color: AppTheme.getTextSecondary(context)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    child: Row(
                      mainAxisSize: widget.isExpanded || widget.width != null
                          ? MainAxisSize.max
                          : MainAxisSize.min,
                      children: [
                        Flexible(
                          fit: widget.isExpanded || widget.width != null
                              ? FlexFit.tight
                              : FlexFit.loose,
                          child: selected.isNotEmpty
                              ? selected.first.child
                              : widget.hint ?? const SizedBox.shrink(),
                        ),
                        const SizedBox(width: GlassConstants.spacingSmall),
                        widget.icon ??
                            Icon(Icons.arrow_drop_down,
                                size: GlassConstants.iconControl,
                                color: AppTheme.getTextSecondary(context)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DropdownRoute<T> extends PopupRoute<int> {
  _DropdownRoute(
      {required this.anchor,
      required this.pointer,
      required this.items,
      required this.selected,
      required this.style,
      required this.themes,
      required this.media,
      required this.animationStyle,
      required this.maxHeight,
      required this.label})
      : super(traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop);

  final Rect anchor;
  final Offset? pointer;
  List<DropdownMenuItem<T>> items;
  final int selected;
  final TextStyle style;
  final CapturedThemes themes;
  final MediaQueryData media;
  final AnimationStyle animationStyle;
  final double maxHeight;
  final String label;
  CurvedAnimation? _fade;

  bool matchesOptions(List<DropdownMenuItem<T>> updated) {
    if (identical(items, updated)) return true;
    if (items.length != updated.length) return false;
    for (var index = 0; index < items.length; index++) {
      if (items[index].value != updated[index].value ||
          items[index].enabled != updated[index].enabled) {
        return false;
      }
    }
    return true;
  }

  @override
  Animation<double> createAnimation() => _fade ??= CurvedAnimation(
      parent: super.createAnimation(),
      curve: animationStyle.curve!,
      reverseCurve: animationStyle.reverseCurve);

  @override
  void dispose() {
    _fade?.dispose();
    super.dispose();
  }

  @override
  Duration get transitionDuration => animationStyle.duration!;
  @override
  Duration get reverseTransitionDuration => animationStyle.reverseDuration!;
  @override
  bool get barrierDismissible => true;
  @override
  Color? get barrierColor => null;
  @override
  String get barrierLabel => label;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    return themes.wrap(MediaQuery(
      data: MediaQuery.of(context).copyWith(
          textScaler: media.textScaler,
          disableAnimations: media.disableAnimations,
          accessibleNavigation: media.accessibleNavigation),
      child: Builder(
          builder: (context) => CustomSingleChildLayout(
                delegate: _DropdownLayout(
                    anchor,
                    pointer,
                    maxHeight,
                    MediaQuery.paddingOf(context) +
                        MediaQuery.viewInsetsOf(context)),
                child: FadeTransition(
                  opacity: animation,
                  child: _DropdownMenu<T>(
                      items: items, selected: selected, style: style),
                ),
              )),
    ));
  }
}

class _DropdownLayout extends SingleChildLayoutDelegate {
  _DropdownLayout(this.anchor, this.pointer, this.maxHeight, this.insets);
  final Rect anchor;
  final Offset? pointer;
  final double maxHeight;
  final EdgeInsets insets;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(
            0,
            constraints.maxWidth -
                insets.horizontal -
                GlassConstants.spacingSmall * 2),
        maxHeight: math.max(
            0,
            math.min(
                maxHeight,
                constraints.maxHeight -
                    insets.vertical -
                    GlassConstants.spacingSmall * 2)),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = insets.left + GlassConstants.spacingSmall;
    final top = insets.top + GlassConstants.spacingSmall;
    final right = math.max(
        left,
        size.width -
            insets.right -
            GlassConstants.spacingSmall -
            childSize.width);
    final bottom = math.max(
        top,
        size.height -
            insets.bottom -
            GlassConstants.spacingSmall -
            childSize.height);
    // 没有点击位置时，使用右边缘减去菜单实际宽度，而非把左边缘放在选择框右侧。
    final x = pointer?.dx ?? anchor.right - childSize.width;
    final y = pointer?.dy ?? anchor.bottom + GlassConstants.spacingTiny;
    return Offset(x.clamp(left, right), y.clamp(top, bottom));
  }

  @override
  bool shouldRelayout(_DropdownLayout old) =>
      anchor != old.anchor ||
      pointer != old.pointer ||
      maxHeight != old.maxHeight ||
      insets != old.insets;
}

class _DropdownMenu<T> extends StatefulWidget {
  const _DropdownMenu(
      {required this.items, required this.selected, required this.style});
  final List<DropdownMenuItem<T>> items;
  final int selected;
  final TextStyle style;
  @override
  State<_DropdownMenu<T>> createState() => _DropdownMenuState<T>();
}

class _DropdownMenuState<T> extends State<_DropdownMenu<T>> {
  late final _nodes = List.generate(widget.items.length, (_) => FocusNode());
  late int _focused =
      widget.selected >= 0 && widget.items[widget.selected].enabled
          ? widget.selected
          : widget.items.indexWhere((item) => item.enabled);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _focused >= 0) _focus(_focused);
    });
  }

  void _focus(int index) {
    _focused = index;
    _nodes[index].requestFocus();
    _nodes[index].context?.findRenderObject()?.showOnScreen();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.tab) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    final backwards = key == LogicalKeyboardKey.arrowUp;
    if (backwards ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.home ||
        key == LogicalKeyboardKey.end) {
      final enabled = [
        for (var i = 0; i < widget.items.length; i++)
          if (widget.items[i].enabled) i
      ];
      if (enabled.isEmpty) return KeyEventResult.handled;
      final index = key == LogicalKeyboardKey.home
          ? enabled.first
          : key == LogicalKeyboardKey.end
              ? enabled.last
              : enabled[(enabled.indexOf(_focused) + (backwards ? -1 : 1)) %
                  enabled.length];
      _focus(index);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        onKeyEvent: _key,
        child: IntrinsicWidth(
          child: Material(
            key: const ValueKey('app-dropdown-menu'),
            color: AppTheme.getSurfaceColor(context),
            animationDuration: AppMotion.duration(context, AppMotion.fast),
            elevation: PopupMenuTheme.of(context).elevation ?? 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              side: BorderSide(color: AppTheme.getBorderColor(context)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(GlassConstants.spacingTiny),
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < widget.items.length; i++) ...[
                      if (i > 0)
                        const SizedBox(height: GlassConstants.spacingMicro),
                      Semantics(
                        selected: i == widget.selected,
                        child: TextButton(
                          key: ValueKey('app-dropdown-item-$i'),
                          focusNode: _nodes[i],
                          onFocusChange: (focused) {
                            if (focused) _focused = i;
                          },
                          onPressed: widget.items[i].enabled
                              ? () => Navigator.of(context).pop(i)
                              : null,
                          clipBehavior: Clip.antiAlias,
                          style: AppButtonStyles.dropdown(context,
                              selected: i == widget.selected),
                          child: DefaultTextStyle.merge(
                              style: widget.style.copyWith(
                                  color: !widget.items[i].enabled
                                      ? AppTheme.getTextSecondary(context)
                                      : i == widget.selected
                                          ? AppTheme.getPrimaryColor(context)
                                          : widget.style.color),
                              maxLines: null,
                              overflow: TextOverflow.visible,
                              child: widget.items[i].child),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}
