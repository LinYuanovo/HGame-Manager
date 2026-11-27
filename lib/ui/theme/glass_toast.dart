part of 'app_theme.dart';

class GlassToastAnchor extends InheritedWidget {
  const GlassToastAnchor({super.key, required this.link, required super.child});

  final LayerLink link;

  @override
  bool updateShouldNotify(GlassToastAnchor oldWidget) => link != oldWidget.link;
}

class _GlassNotice {
  const _GlassNotice(this.message, this.icon, this.color, this.maxLines,
      this.duration, this.label, this.action, this.route);

  final String message;
  final IconData icon;
  final Color color;
  final int? maxLines;
  final Duration duration;
  final String? label;
  final VoidCallback? action;
  final ModalRoute<dynamic>? route;
}

class _GlassToastQueue {
  _GlassToastQueue(this.overlay);

  static final _queues = Expando<_GlassToastQueue>();
  static _GlassToastQueue of(OverlayState overlay) =>
      _queues[overlay] ??= _GlassToastQueue(overlay);

  final OverlayState overlay;
  final _waiting = <_GlassNotice>[];
  _GlassNotice? _current;
  OverlayEntry? _entry;

  VoidCallback add(_GlassNotice notice) {
    if (notice.route?.isActive == false) return () {};
    final route = notice.route;
    if (route != null) {
      final owner = WeakReference(this);
      final item = WeakReference(notice);
      route.popped.then((_) {
        final pending = item.target;
        if (pending != null) owner.target?.remove(pending);
      });
    }
    if (_current?.action == null) {
      _show(notice);
    } else {
      if (notice.action == null) {
        _waiting.removeWhere((item) => item.action == null);
      }
      final status = _waiting.indexWhere((item) => item.action == null);
      _waiting.insert(
          notice.action != null && status >= 0 ? status : _waiting.length,
          notice);
    }
    return () => remove(notice);
  }

  void _show(_GlassNotice next) {
    _current = next;
    if (_entry != null) {
      _entry!.markNeedsBuild();
      return;
    }
    final entry = OverlayEntry(builder: (context) {
      final item = _current;
      if (item == null) return const SizedBox.shrink();
      final notice = _GlassNoticeView(
          key: ObjectKey(item), notice: item, dismiss: () => remove(item));
      final anchor =
          context.dependOnInheritedWidgetOfExactType<GlassToastAnchor>();
      return Positioned(
          top: LayoutConstants.titleBarHeight,
          left: GlassConstants.spacingMedium,
          right: GlassConstants.spacingMedium,
          child: Center(
              child: anchor == null ||
                      Overlay.of(context, rootOverlay: true) != overlay
                  ? notice
                  : CompositedTransformTarget(
                      link: anchor.link, child: notice)));
    });
    _entry = entry;
    overlay.insert(entry);
  }

  void remove(_GlassNotice notice) {
    if (!identical(_current, notice)) {
      _waiting.remove(notice);
      return;
    }
    while (overlay.mounted && _waiting.isNotEmpty) {
      final next = _waiting.removeAt(0);
      if (next.route?.isActive == false) continue;
      _show(next);
      return;
    }
    _current = null;
    _waiting.clear();
    final entry = _entry;
    _entry = null;
    if (overlay.mounted && entry != null) {
      entry.remove();
      entry.dispose();
    }
  }
}

class _GlassNoticeView extends StatefulWidget {
  const _GlassNoticeView(
      {super.key, required this.notice, required this.dismiss});
  final _GlassNotice notice;
  final VoidCallback dismiss;

  @override
  State<_GlassNoticeView> createState() => _GlassNoticeViewState();
}

class _GlassNoticeViewState extends State<_GlassNoticeView> {
  final _action = FocusNode();
  final _close = FocusNode();
  FocusNode? _returnTo;
  Timer? _timer;
  bool _hovered = false;
  bool _focused = false;
  bool _dismissed = false;

  bool get _interactive => widget.notice.action != null;

  @override
  void initState() {
    super.initState();
    if (_interactive) {
      _returnTo = FocusManager.instance.primaryFocus;
      FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    }
    _updateTimer();
  }

  void _updateTimer() {
    _timer?.cancel();
    if (!_dismissed && !_hovered && !_focused) {
      _timer = Timer(widget.notice.duration, _dismiss);
    }
  }

  void _dismiss({bool activate = false}) {
    if (_dismissed) return;
    _dismissed = true;
    _timer?.cancel();
    if ((_action.hasFocus || _close.hasFocus) &&
        _returnTo?.context?.mounted == true &&
        _returnTo!.canRequestFocus) {
      _returnTo!.requestFocus();
    }
    final action = widget.notice.action;
    widget.dismiss();
    if (activate && (widget.notice.route?.isCurrent ?? true)) action?.call();
  }

  KeyEventResult _onKey(KeyEvent event) {
    if (_dismissed ||
        !(widget.notice.route?.isCurrent ?? true) ||
        event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        (_action.hasFocus || _close.hasFocus)) {
      _dismiss();
      return KeyEventResult.handled;
    }
    if (event.logicalKey != LogicalKeyboardKey.tab ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final reverse = HardwareKeyboard.instance.isShiftPressed;
    if (!_action.hasFocus && !_close.hasFocus) {
      final focus = FocusManager.instance.primaryFocus;
      if (!identical(focus, _returnTo) || focus?.context == null) {
        return KeyEventResult.ignored;
      }
      (reverse ? _close : _action).requestFocus();
    } else if ((!reverse && _action.hasFocus) || (reverse && _close.hasFocus)) {
      (reverse ? _action : _close).requestFocus();
    } else {
      final origin = _returnTo;
      if (origin?.context?.mounted != true) return KeyEventResult.ignored;
      origin!.requestFocus();
      if (reverse) {
        origin.previousFocus();
      } else {
        origin.nextFocus();
      }
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_interactive) FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    _action.dispose();
    _close.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.notice;
    final content = AppEntrance(
        child: GlassContainer(
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingComfortable,
          vertical: GlassConstants.spacingSmall),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(item.icon, size: GlassConstants.iconAction, color: item.color),
        const SizedBox(width: GlassConstants.spacingSmall),
        Flexible(
            child: Semantics(
                liveRegion: true,
                child: Text(item.message,
                    style: AppTypography.control(context),
                    maxLines: item.maxLines,
                    overflow: TextOverflow.ellipsis))),
        if (_interactive) ...[
          const SizedBox(width: GlassConstants.spacingSmall),
          OutlinedButton(
              key: const ValueKey('glass-toast-action'),
              focusNode: _action,
              style: AppButtonStyles.outline(
                  color: AppTheme.getPrimaryColor(context)),
              onPressed: () => _dismiss(activate: true),
              child: Text(item.label!)),
          const SizedBox(width: GlassConstants.spacingSmall),
          IconButton(
              key: const ValueKey('glass-toast-close'),
              focusNode: _close,
              tooltip: '关闭提示',
              style: AppButtonStyles.iconTint(context),
              icon: const Icon(Icons.close, size: GlassConstants.iconSmall),
              onPressed: _dismiss),
        ],
      ]),
    ));
    if (!_interactive) return IgnorePointer(child: content);
    return Focus(
        canRequestFocus: false,
        onFocusChange: (focused) {
          _focused = focused;
          _updateTimer();
        },
        child: MouseRegion(
            onEnter: (_) {
              _hovered = true;
              _updateTimer();
            },
            onExit: (_) {
              _hovered = false;
              _updateTimer();
            },
            child: content));
  }
}
