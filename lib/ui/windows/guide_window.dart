import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart' hide WindowCaptionButton;

import '../../core/utils/app_settings.dart';
import '../../core/utils/app_paths.dart';
import '../../core/services/app_logger.dart';
import '../../core/utils/app_version.dart';
import '../../core/utils/guide_window_state.dart';
import '../../core/utils/media_reference_parser.dart';
import '../theme/app_theme.dart';
import '../widgets/window_caption_button.dart';
import '../widgets/picture_motion.dart';
import 'guide_inline_image.dart';

/// 攻略浮窗子窗口入口。
///
/// desktop_multi_window 创建的子窗口会以新引擎运行 main()，
/// 入口参数固定为 {"multi_window", windowId, arguments}。
Future<void> runGuideWindow(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();

  final windowId = args.length > 1 ? args[1] : '';
  Map<String, dynamic> arguments = {};
  if (args.length > 2 && args[2].isNotEmpty) {
    try {
      final decoded = jsonDecode(args[2]);
      if (decoded is Map<String, dynamic>) arguments = decoded;
    } catch (_) {}
  }

  appVersion = arguments['appVersion'] as String? ?? appVersion;
  final root = arguments['dataRoot'];
  if (root is! String) throw const FormatException('攻略浮窗缺少主窗口数据目录');
  await AppPaths.useRootFromMainWindow(root);
  await AppLogger.instance.init(channel: 'guide_$windowId');
  _setupGuideWindowErrorHandling();
  final prefs = await AppSettings.load();
  await _loadCustomFonts(prefs);

  runApp(GuideWindowApp(
    windowId: windowId,
    arguments: arguments,
    prefs: prefs,
  ));
}

/// 与主窗口一致地加载自定义字体
Future<void> _loadCustomFonts(AppSettings prefs) async {
  final customFonts = prefs.getString('custom_fonts') ?? '';
  if (customFonts.isEmpty) return;
  for (final fontPath in customFonts.split(',')) {
    if (fontPath.isEmpty) continue;
    try {
      final fontFile = File(fontPath);
      if (await fontFile.exists()) {
        final fontName = fontPath
            .split(RegExp(r'[/\\]'))
            .last
            .replaceAll(RegExp(r'\.ttf$', caseSensitive: false), '');
        final fontData = await fontFile.readAsBytes();
        final fontLoader = FontLoader(fontName);
        fontLoader.addFont(Future.value(ByteData.view(fontData.buffer)));
        await fontLoader.load();
      }
    } catch (e, stackTrace) {
      AppLogger.instance.error('GuideWindow', '自定义字体加载失败', e, stackTrace);
    }
  }
}

/// 子窗口错误过滤：吞掉 Windows 平台已知的无害引擎噪音
///（键盘状态断言、无障碍桥接等），其余异常写入独立浮窗日志。
/// 与 main.dart 的 _isWindowsKeyboardStateAssertion 保持同族过滤。
void _setupGuideWindowErrorHandling() {
  FlutterError.onError = (details) {
    if (_isHarmlessWindowsNoise(details.exceptionAsString())) return;
    AppLogger.instance
        .error('GuideWindow', details.exceptionAsString(), null, details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    if (_isHarmlessWindowsNoise(error.toString())) return true;
    AppLogger.instance.error('GuideWindow', '浮窗异步异常', error, stackTrace);
    return true;
  };
}

bool _isHarmlessWindowsNoise(String message) {
  return message.contains('accessibility_bridge.cc') ||
      message.contains('Failed to update ui::AXTree') ||
      message.contains('AXTree') ||
      message.contains(
        'Attempted to send a key down event when no keys are in keysPressed',
      ) ||
      message.contains(
        'A KeyDownEvent is dispatched, but the state shows that the physical key is already pressed',
      );
}

class GuideWindowApp extends StatefulWidget {
  final String windowId;
  final Map<String, dynamic> arguments;
  final AppSettings prefs;

  const GuideWindowApp({
    super.key,
    required this.windowId,
    required this.arguments,
    required this.prefs,
  });

  @override
  State<GuideWindowApp> createState() => _GuideWindowAppState();
}

class _GuideWindowAppState extends State<GuideWindowApp> {
  late final _reduceMotion = ValueNotifier<bool>(
      widget.prefs.getBool(AppSettings.reduceMotionKey) ?? false);

  @override
  void dispose() {
    _reduceMotion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fontFamily = widget.prefs.getString('font_family') ?? '';
    final isDark = widget.prefs.getString(AppSettings.themeModeKey) == 'dark';
    return ValueListenableBuilder<bool>(
      valueListenable: _reduceMotion,
      builder: (context, reduceMotion, _) => MaterialApp(
        title: '攻略',
        builder: (context, child) =>
            AppMotionVisibility(reduceMotion: reduceMotion, child: child!),
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme(
            fontFamily: fontFamily.isEmpty ? null : fontFamily),
        darkTheme: AppTheme.darkTheme(
            fontFamily: fontFamily.isEmpty ? null : fontFamily),
        themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
        home: GuideWindowPage(
          windowId: widget.windowId,
          arguments: widget.arguments,
          fontSize: widget.prefs.getDouble('detail_font_size') ??
              GlassConstants.fontControl,
          onReduceMotionChanged: (value) => _reduceMotion.value = value,
        ),
      ),
    );
  }
}

class GuideWindowPage extends StatefulWidget {
  final String windowId;
  final Map<String, dynamic> arguments;
  final double fontSize;
  final ValueChanged<bool>? onReduceMotionChanged;

  const GuideWindowPage({
    super.key,
    required this.windowId,
    required this.arguments,
    required this.fontSize,
    this.onReduceMotionChanged,
  });

  @override
  State<GuideWindowPage> createState() => _GuideWindowPageState();
}

class _GuideWindowPageState extends State<GuideWindowPage> with WindowListener {
  final _scrollController = ScrollController();

  GuideWindowState _state = GuideWindowState();
  String _title = '';
  String _content = '';
  String _gameKey = '';
  String _mainWindowId = '';
  bool _alwaysOnTop = false;
  bool _isMaximized = false;
  bool _closing = false;
  bool _settingsOpen = false;
  double _opacity = 1.0;
  double? _fontSizeOverride;
  Timer? _boundsSaveTimer;
  Timer? _scrollSaveTimer;
  int _contentRevision = 0;
  late final Future<void> _windowReady;

  double get _fontSize => _fontSizeOverride ?? widget.fontSize;

  @override
  void initState() {
    super.initState();
    _applyArguments(widget.arguments);
    _windowReady = _initWindow();
    _scrollController.addListener(_onScroll);
  }

  void _applyArguments(Map<String, dynamic> args) {
    _title = args['title'] as String? ?? '';
    _content = args['content'] as String? ?? '';
    _gameKey = args['gameKey'] as String? ?? '';
    _mainWindowId = args['mainWindowId'] as String? ?? '';
  }

  Future<void> _initWindow() async {
    try {
      await _registerMethodHandler();
    } catch (e) {
      // 消息通道注册失败不阻塞浮窗展示（仅失去主窗口联动能力）
      debugPrint('[GuideWindow] register method handler error: $e');
    }

    _state = await GuideWindowState.load();
    _alwaysOnTop = _state.alwaysOnTop;
    _opacity = _state.opacity ?? 1.0;
    _fontSizeOverride = _state.fontSize;

    await windowManager.setTitleBarStyle(TitleBarStyle.hidden);
    await windowManager.setMinimumSize(const Size(
      GuideWindowState.minWidth,
      GuideWindowState.minHeight,
    ));
    await windowManager.setSize(Size(
      _state.width ?? GuideWindowState.defaultWidth,
      _state.height ?? GuideWindowState.defaultHeight,
    ));
    if (_state.x != null && _state.y != null) {
      await windowManager.setPosition(Offset(_state.x!, _state.y!));
    } else {
      await windowManager.center();
    }
    if (_alwaysOnTop) {
      await windowManager.setAlwaysOnTop(true);
    }
    if (_opacity < 1.0) {
      await windowManager.setOpacity(_opacity);
    }

    windowManager.addListener(this);
    await windowManager.setPreventClose(true);

    await windowManager.show();
    await windowManager.focus();

    if (mounted) setState(() {});
    _restoreScroll();
  }

  /// 注册来自主窗口的消息处理
  Future<void> _registerMethodHandler() async {
    if (widget.windowId.isEmpty) return;
    final controller = WindowController.fromWindowId(widget.windowId);
    await controller.setWindowMethodHandler((call) async {
      await _windowReady;
      if (!mounted) return false;
      switch (call.method) {
        case 'updateContent':
          final args = (call.arguments as Map?)?.cast<String, dynamic>();
          if (args != null) {
            _scrollSaveTimer?.cancel();
            _saveScrollRatio();
            setState(() {
              _title = args['title'] as String? ?? _title;
              _content = args['content'] as String? ?? '';
              _gameKey = args['gameKey'] as String? ?? _gameKey;
            });
            _contentRevision++;
            _restoreScroll();
          }
          return true;
        case 'scroll':
          final args = (call.arguments as Map?)?.cast<String, dynamic>();
          final delta = (args?['delta'] as num?)?.toDouble() ?? 0;
          _scrollBy(delta);
          return true;
        case 'togglePin':
          await _togglePin();
          return true;
        case 'setReduceMotion':
          final args = (call.arguments as Map?)?.cast<String, dynamic>();
          widget.onReduceMotionChanged
              ?.call(args?['enabled'] as bool? ?? false);
          return true;
        case 'closeWindow':
          unawaited(Future<void>.delayed(Duration.zero, _handleClose));
          return true;
        case 'focus':
          await windowManager.show();
          await windowManager.focus();
          return true;
      }
      return null;
    });
  }

  void _scrollBy(double delta) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final target =
        (_scrollController.offset + delta).clamp(0.0, position.maxScrollExtent);
    AppMotion.scrollTo(context, _scrollController, target);
  }

  Future<void> _togglePin() async {
    _alwaysOnTop = !_alwaysOnTop;
    await windowManager.setAlwaysOnTop(_alwaysOnTop);
    _state.alwaysOnTop = _alwaysOnTop;
    await _state.save();
    if (mounted) setState(() {});
  }

  Future<void> _toggleMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  void _onScroll() {
    _scrollSaveTimer?.cancel();
    _scrollSaveTimer = Timer(const Duration(milliseconds: 500), () {
      _saveScrollRatio();
    });
  }

  void _saveScrollRatio() {
    if (!_scrollController.hasClients || _gameKey.isEmpty) return;
    final max = _scrollController.position.maxScrollExtent;
    if (max <= 0) return;
    _state.scrollPositions[_gameKey] =
        (_scrollController.offset / max).clamp(0.0, 1.0);
    _state.save();
  }

  /// 恢复当前游戏的滚动位置（内容布局需要时间，做多次尝试）
  void _restoreScroll() {
    final revision = _contentRevision;
    final ratio = _state.scrollRatioFor(_gameKey);
    if (ratio <= 0) {
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
      return;
    }
    var retries = 0;
    void attempt() {
      if (!mounted ||
          revision != _contentRevision ||
          !_scrollController.hasClients) {
        return;
      }
      final max = _scrollController.position.maxScrollExtent;
      if (max <= 0) {
        if (retries < 10) {
          retries++;
          Future.delayed(const Duration(milliseconds: 100), attempt);
        }
        return;
      }
      _scrollController.jumpTo((ratio * max).clamp(0.0, max));
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => attempt());
  }

  void _scheduleSaveBounds() {
    _boundsSaveTimer?.cancel();
    _boundsSaveTimer = Timer(const Duration(milliseconds: 500), () async {
      if (await windowManager.isMaximized()) return;
      final size = await windowManager.getSize();
      final position = await windowManager.getPosition();
      _state.width = size.width;
      _state.height = size.height;
      _state.x = position.dx;
      _state.y = position.dy;
      await _state.save();
    });
  }

  /// 请求关闭浮窗：保存状态后走系统 WM_CLOSE 流程，让 Windows 正常销毁窗口。
  ///
  /// 注意：不能使用 windowManager.destroy()——其 Windows 实现是
  /// PostQuitMessage(0)，会退出整个进程消息循环，导致主程序被一并关闭。
  Future<void> _handleClose() async {
    if (_closing) return;
    _closing = true;
    _boundsSaveTimer?.cancel();
    _scrollSaveTimer?.cancel();
    _saveScrollRatio();
    await _state.save();
    // 通知主窗口浮窗已关闭
    if (_mainWindowId.isNotEmpty) {
      try {
        await WindowController.fromWindowId(_mainWindowId)
            .invokeMethod('guideWindowClosed');
      } catch (_) {}
    }
    windowManager.removeListener(this);
    AppLogger.instance.info('GuideWindow', '关闭攻略浮窗');
    await AppLogger.instance
        .flush()
        .timeout(const Duration(seconds: 2), onTimeout: () {});
    // 解除拦截后重新触发关闭，由系统驱动窗口销毁（引擎随窗口安全销毁）
    await windowManager.setPreventClose(false);
    await windowManager.close();
  }

  @override
  void onWindowClose() {
    _handleClose();
  }

  @override
  void onWindowResize() => _scheduleSaveBounds();

  @override
  void onWindowMove() => _scheduleSaveBounds();

  @override
  void onWindowMaximize() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _isMaximized = true);
    });
  }

  @override
  void onWindowUnmaximize() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _isMaximized = false);
    });
  }

  @override
  void dispose() {
    _boundsSaveTimer?.cancel();
    _scrollSaveTimer?.cancel();
    _scrollController.dispose();
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.getBackgroundColor(context),
      // stretch 让内容占满整宽：默认 center 在宽松约束下会把内容块水平居中
      body: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTitleBar(),
              Expanded(
                child: SingleChildScrollView(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(GlassConstants.spacingMedium),
                  child: _buildGuideContent(),
                ),
              ),
            ],
          ),
          if (_settingsOpen) ...[
            // 点击其他区域自动关闭并保存
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _closeSettingsPanel,
                child: const SizedBox.expand(),
              ),
            ),
            Positioned(
              top: 44,
              right: 8,
              child: _buildSettingsPanel(),
            ),
          ],
        ],
      ),
    );
  }

  void _toggleSettingsPanel() {
    if (_settingsOpen) {
      _closeSettingsPanel();
    } else {
      setState(() => _settingsOpen = true);
    }
  }

  /// 关闭设置面板并保存透明度/字号
  void _closeSettingsPanel() {
    if (!_settingsOpen) return;
    setState(() => _settingsOpen = false);
    _state.opacity = _opacity;
    _state.fontSize = _fontSizeOverride;
    _state.save();
  }

  Widget _buildSettingsPanel() {
    return Container(
      width: 260,
      padding: const EdgeInsets.fromLTRB(
          GlassConstants.spacingMedium,
          GlassConstants.spacingCompact,
          GlassConstants.spacingMedium,
          GlassConstants.spacingMedium),
      decoration: BoxDecoration(
        color: AppTheme.getSurfaceColor(context),
        borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
        border: Border.all(color: AppTheme.getBorderColor(context)),
        boxShadow: [
          BoxShadow(
            color: AppTheme.getShadowColor(context),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildSliderRow(
            label: '透明度',
            value: _opacity,
            min: 0.3,
            max: 1.0,
            valueText: '${(_opacity * 100).round()}%',
            onChanged: (v) {
              setState(() => _opacity = v);
              windowManager.setOpacity(v);
            },
          ),
          const SizedBox(height: GlassConstants.spacingSmall),
          _buildSliderRow(
            label: '文字大小',
            value: _fontSize,
            min: 10,
            max: 24,
            valueText: '${_fontSize.round()}',
            onChanged: (v) => setState(() => _fontSizeOverride = v),
          ),
        ],
      ),
    );
  }

  Widget _buildSliderRow({
    required String label,
    required double value,
    required double min,
    required double max,
    required String valueText,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 60,
          child: Text(
            label,
            style: TextStyle(
              fontSize: GlassConstants.fontBody,
              color: AppTheme.getTextPrimary(context),
            ),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 36,
          child: Text(
            valueText,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: GlassConstants.fontSmall,
              color: AppTheme.getTextSecondary(context),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTitleBar() {
    return GestureDetector(
      onPanStart: (_) => windowManager.startDragging(),
      onDoubleTap: _toggleMaximize,
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: AppTheme.getSurfaceColor(context).withValues(alpha: 0.7),
          border: Border(
            bottom: BorderSide(
              color: AppTheme.getBorderColor(context).withValues(alpha: 0.3),
            ),
          ),
        ),
        child: Row(
          children: [
            const SizedBox(width: GlassConstants.spacingCompact),
            Icon(Icons.menu_book,
                size: GlassConstants.iconSmall,
                color: AppTheme.getPrimaryColor(context)),
            const SizedBox(width: GlassConstants.spacingSmall),
            Expanded(
              child: Text(
                _title.isEmpty ? '攻略' : '$_title - 攻略',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  fontWeight: AppTypography.semibold,
                  color: AppTheme.getTextPrimary(context),
                ),
              ),
            ),
            WindowCaptionButton(
              icon: Icons.tune,
              iconSize: GlassConstants.iconInline,
              tooltip: '透明度 / 文字大小',
              isActive: _settingsOpen,
              onPressed: _toggleSettingsPanel,
            ),
            WindowCaptionButton(
              icon: _alwaysOnTop ? Icons.push_pin : Icons.push_pin_outlined,
              iconSize: GlassConstants.iconInline,
              tooltip: _alwaysOnTop ? '取消置顶' : '置顶',
              isActive: _alwaysOnTop,
              onPressed: _togglePin,
            ),
            WindowCaptionButton(
              icon: Icons.remove,
              tooltip: '最小化',
              onPressed: () => windowManager.minimize(),
            ),
            WindowCaptionButton(
              icon: _isMaximized ? Icons.filter_none : Icons.crop_square,
              iconSize: GlassConstants.iconBadge,
              tooltip: _isMaximized ? '还原' : '最大化',
              onPressed: _toggleMaximize,
            ),
            WindowCaptionButton(
              icon: Icons.close,
              tooltip: '关闭',
              isClose: true,
              onPressed: _handleClose,
            ),
          ],
        ),
      ),
    );
  }

  /// 只读攻略内容渲染：文本段落 + 图片，与详情页攻略展示保持一致
  Widget _buildGuideContent() {
    if (_content.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingXLarge),
          child: Text(
            '暂无攻略内容',
            style: TextStyle(
              fontSize: GlassConstants.fontControl,
              color: AppTheme.getTextSecondary(context),
            ),
          ),
        ),
      );
    }

    final widgets = <Widget>[];
    var imageIndex = 0;
    var textBuffer = <String>[];

    void flushText() {
      if (textBuffer.isEmpty) return;
      widgets.add(
        SelectableText(
          textBuffer.join('\n'),
          style: TextStyle(
            fontSize: _fontSize,
            height: AppTypography.readingHeight,
            color: AppTheme.getTextPrimary(context),
          ),
        ),
      );
      textBuffer = [];
    }

    for (final line in _content.split('\n')) {
      final imagePath = MediaReferenceParser.parseImageLine(line);
      if (imagePath != null) {
        flushText();
        widgets.add(_buildImage(imagePath, imageIndex++));
      } else if (MediaReferenceParser.parseVideoLine(line) != null) {
        // 浮窗不播放视频，跳过视频标签行
      } else {
        textBuffer.add(line.trimRight());
      }
    }
    flushText();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }

  Widget _buildImage(String imagePath, int index) {
    return GuideInlineImage(
      key: ValueKey('guide-inline-image:$index'),
      imagePath: imagePath,
      contentIdentity: (_gameKey, index),
      imageBuilder: (context, provider, onError) {
        final image = Image(
          image: provider,
          frameBuilder: appImageFrameBuilder,
          fit: BoxFit.contain,
          errorBuilder: onError,
        );
        return ClipRRect(
          borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
          child: PictureOrigin(
            origins: _pictures,
            identity: imagePath,
            child: image,
            onOpen: (tag) {
              final viewport = MediaQuery.sizeOf(context);
              final sourceBounds =
                  _pictures.visibleBounds(imagePath, preferred: tag);
              final imageSize =
                  _pictures.intrinsicImageSize(imagePath, preferred: tag) ??
                      sourceBounds?.size;
              final targetBounds = imageSize == null
                  ? null
                  : pictureTargetRect(
                      viewport,
                      imageSize,
                      Size(560, viewport.height * 0.8),
                    );
              final transitionDuration = sourceBounds == null ||
                      targetBounds == null
                  ? null
                  : AppMotion.frameAlignedDuration(
                      context,
                      pictureFlightDuration(
                        sourceBounds,
                        targetBounds,
                        minimum: AppMotion.duration(context, AppMotion.medium),
                      ),
                    );
              final reverseTransitionDuration = sourceBounds == null ||
                      targetBounds == null
                  ? null
                  : AppMotion.frameAlignedDuration(
                      context,
                      pictureFlightDuration(
                        sourceBounds,
                        targetBounds,
                        minimum: AppMotion.duration(context, AppMotion.fast),
                      ),
                    );
              showPictureDialog<void>(
                context,
                (dialogContext) => Dialog(
                  child: Stack(children: [
                    Center(
                        child: InteractiveViewer(
                            child: pictureHero(dialogContext, tag, image))),
                    Positioned(
                      top: GlassConstants.spacingSmall,
                      right: GlassConstants.spacingSmall,
                      child: IconButton(
                        tooltip: '关闭图片',
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  ]),
                ),
                transitionDuration: transitionDuration,
                reverseTransitionDuration: reverseTransitionDuration,
              );
            },
          ),
        );
      },
    );
  }

  final _pictures = PictureOrigins();
}
