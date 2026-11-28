import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/services/app_logger.dart';
import '../../core/services/app_update_service.dart';
import '../theme/app_theme.dart';

enum AppUpdateTaskPhase { downloading, verifying, ready, installReady, failed }

final appUpdateProgressController = AppUpdateProgressController();

class AppUpdateTaskState {
  final String version;
  final AppUpdateTaskPhase phase;
  final AppUpdateDownloadProgress progress;
  final String? failureMessage;

  const AppUpdateTaskState({
    required this.version,
    required this.phase,
    this.progress = const AppUpdateDownloadProgress(receivedBytes: 0),
    this.failureMessage,
  });
}

typedef AppUpdateInstall = Future<void> Function(
  ValueChanged<AppUpdateDownloadProgress> onProgress,
  VoidCallback onVerifying,
  Future<void> Function() onVerified,
);

class AppUpdateProgressController extends ValueNotifier<AppUpdateTaskState?> {
  AppUpdateProgressController() : super(null);

  Future<bool> Function()? _retry;
  VoidCallback? _onManualDownload;
  bool _disposed = false;

  bool get isRunning =>
      value != null && value!.phase != AppUpdateTaskPhase.failed;

  Future<bool> run({
    required String version,
    required AppUpdateInstall install,
    required Future<void> Function() onInstalled,
    VoidCallback? onManualDownload,
  }) async {
    if (_disposed || isRunning) return false;
    _retry = () => run(
          version: version,
          install: install,
          onInstalled: onInstalled,
          onManualDownload: onManualDownload,
        );
    _onManualDownload = onManualDownload;
    var progress = const AppUpdateDownloadProgress(receivedBytes: 0);
    void publish(AppUpdateTaskPhase phase) {
      if (_disposed) return;
      value = AppUpdateTaskState(
        version: version,
        phase: phase,
        progress: progress,
      );
    }

    publish(AppUpdateTaskPhase.downloading);
    try {
      await install(
        (next) {
          progress = next;
          publish(AppUpdateTaskPhase.downloading);
        },
        () => publish(AppUpdateTaskPhase.verifying),
        () async {
          publish(AppUpdateTaskPhase.ready);
          await WidgetsBinding.instance.endOfFrame.timeout(
            AppMotion.fast,
            onTimeout: () {},
          );
          await Future<void>.delayed(AppMotion.fast);
        },
      );
    } catch (error, stackTrace) {
      AppLogger.instance.error('AppUpdate', '准备更新失败', error, stackTrace);
      if (_disposed) return false;
      final message = error is AppUpdateManualDownloadRequired
          ? error.toString()
          : switch (value?.phase) {
              AppUpdateTaskPhase.ready => '无法启动安装程序，请重试。',
              AppUpdateTaskPhase.verifying => '更新包校验失败，请重试。',
              _ => '更新包下载失败，请重试。',
            };
      value = AppUpdateTaskState(
        version: version,
        phase: AppUpdateTaskPhase.failed,
        progress: progress,
        failureMessage: message,
      );
      return false;
    }

    if (_disposed) return false;
    _retry = null;
    _onManualDownload = null;
    publish(AppUpdateTaskPhase.installReady);
    try {
      await onInstalled();
    } catch (error, stackTrace) {
      AppLogger.instance.error('AppUpdate', '关闭主窗口失败', error, stackTrace);
    }
    return true;
  }

  void _dismissFailure() {
    if (value?.phase != AppUpdateTaskPhase.failed) return;
    _retry = null;
    _onManualDownload = null;
    value = null;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class AppUpdateProgressHost extends StatefulWidget {
  final Widget child;
  final AppUpdateProgressController? controller;

  const AppUpdateProgressHost({
    super.key,
    required this.child,
    this.controller,
  });

  @override
  State<AppUpdateProgressHost> createState() => _AppUpdateProgressHostState();
}

class _AppUpdateProgressHostState extends State<AppUpdateProgressHost> {
  final _anchor = LayerLink();

  @override
  Widget build(BuildContext context) {
    final progressController = widget.controller ?? appUpdateProgressController;
    return Stack(
      fit: StackFit.expand,
      children: [
        GlassToastAnchor(link: _anchor, child: widget.child),
        ValueListenableBuilder<AppUpdateTaskState?>(
          valueListenable: progressController,
          builder: (context, state, _) {
            if (state == null) return const SizedBox.shrink();
            final failed = state.phase == AppUpdateTaskPhase.failed;
            return Positioned.fill(
              top: LayoutConstants.titleBarHeight,
              left: GlassConstants.spacingMedium,
              right: GlassConstants.spacingMedium,
              child: Align(
                alignment: Alignment.topCenter,
                child: CompositedTransformFollower(
                  link: _anchor,
                  targetAnchor: Alignment.bottomCenter,
                  followerAnchor: Alignment.topCenter,
                  offset: const Offset(0, GlassConstants.spacingSmall),
                  child: IgnorePointer(
                    ignoring: !failed,
                    child: AppEntrance(
                      child: AppUpdateProgressToast(
                        state: state,
                        onRetry: () {
                          final retry = progressController._retry;
                          if (retry != null) unawaited(retry());
                        },
                        onManualDownload: progressController._onManualDownload,
                        onClose: progressController._dismissFailure,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class AppUpdateProgressToast extends StatelessWidget {
  final AppUpdateTaskState state;
  final VoidCallback onRetry;
  final VoidCallback? onManualDownload;
  final VoidCallback onClose;

  const AppUpdateProgressToast({
    super.key,
    required this.state,
    required this.onRetry,
    required this.onManualDownload,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final (title, icon, color) = switch (state.phase) {
      AppUpdateTaskPhase.downloading => (
          '正在下载更新 v${state.version}',
          Icons.download_outlined,
          AppTheme.getPrimaryColor(context),
        ),
      AppUpdateTaskPhase.verifying => (
          '正在校验更新包',
          Icons.fact_check_outlined,
          AppTheme.getPrimaryColor(context),
        ),
      AppUpdateTaskPhase.ready => (
          '更新包校验通过',
          Icons.check_circle_outline,
          AppTheme.successColor,
        ),
      AppUpdateTaskPhase.installReady => (
          '安装已就绪',
          Icons.system_update_alt,
          AppTheme.successColor,
        ),
      AppUpdateTaskPhase.failed => (
          '更新准备失败',
          Icons.error_outline,
          AppTheme.errorColor,
        ),
    };
    final failed = state.phase == AppUpdateTaskPhase.failed;
    final fraction = state.phase == AppUpdateTaskPhase.downloading
        ? state.progress.fraction
        : 1.0;
    final message = switch (state.phase) {
      AppUpdateTaskPhase.downloading => _downloadMessage(state.progress),
      AppUpdateTaskPhase.verifying => '下载完成，正在检查文件完整性。',
      AppUpdateTaskPhase.ready => '正在启动安装程序。',
      AppUpdateTaskPhase.installReady => '关闭软件后继续安装。',
      AppUpdateTaskPhase.failed => state.failureMessage!,
    };
    return SizedBox(
      width: LayoutConstants.updateToastWidth,
      child: Material(
        type: MaterialType.transparency,
        child: GlassContainer(
          padding: const EdgeInsets.all(GlassConstants.spacingMedium),
          borderRadius: GlassConstants.radiusMedium,
          color: AppTheme.getCardDefaultColor(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: GlassConstants.iconAction, color: color),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        title,
                        style: AppTypography.control(context)
                            .copyWith(fontWeight: AppTypography.semibold),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: GlassConstants.spacingSmall),
              if (state.phase == AppUpdateTaskPhase.downloading ||
                  state.phase == AppUpdateTaskPhase.verifying) ...[
                AppLinearProgress(
                  value: fraction,
                  minHeight: GlassConstants.spacingTiny,
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusIndicator),
                  valueColor: AlwaysStoppedAnimation(color),
                  backgroundColor: AppTheme.getBorderColor(context),
                ),
                const SizedBox(height: GlassConstants.spacingSmall),
              ],
              Text(message, style: AppTypography.supporting(context)),
              if (failed) ...[
                const SizedBox(height: GlassConstants.spacingControl),
                Wrap(
                  spacing: GlassConstants.spacingSmall,
                  runSpacing: GlassConstants.spacingSmall,
                  children: [
                    OutlinedButton.icon(
                      onPressed: onRetry,
                      style: AppButtonStyles.outline(
                          color: AppTheme.getPrimaryColor(context)),
                      icon: const Icon(Icons.refresh,
                          size: GlassConstants.iconSmall),
                      label: const Text('重试'),
                    ),
                    if (onManualDownload != null)
                      TextButton(
                        onPressed: onManualDownload,
                        child: const Text('网盘下载'),
                      ),
                    TextButton(
                      onPressed: onClose,
                      style: AppButtonStyles.muted(context),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _downloadMessage(AppUpdateDownloadProgress progress) {
  final received = _formatBytes(progress.receivedBytes);
  final total = progress.totalBytes;
  final fraction = progress.fraction;
  if (total == null || fraction == null) return '$received（总量未知）';
  final bytes = '$received / ${_formatBytes(total)}';
  return '${(fraction * 100).toStringAsFixed(1)}%（$bytes）';
}

String _formatBytes(int bytes) {
  if (bytes >= 1 << 20) {
    return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1 << 10) {
    return '${(bytes / (1 << 10)).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}
