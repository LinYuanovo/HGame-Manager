import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/services/folder_move_progress.dart';
import '../theme/app_theme.dart';

class _MoveOutcome {
  FolderMoveResult? result;
  Object? error;
  StackTrace? stackTrace;
}

enum _MoveUiState { running, success, cancelled, failed }

Future<FolderMoveResult> runFolderMoveWithProgress({
  required BuildContext context,
  required String title,
  required Future<FolderMoveResult> Function(
    void Function(FolderMoveProgress progress) onProgress,
    bool Function() shouldCancel,
  ) task,
}) async {
  final outcome = _MoveOutcome();
  await showAppDialog<FolderMoveResult>(
    context: context,
    barrierDismissible: false,
    barrierColor: AppTheme.getDialogBarrierColor(context),
    builder: (dialogContext) => _FolderMoveProgressDialog(
      title: title,
      task: task,
      outcome: outcome,
    ),
  );
  if (outcome.error != null) {
    Error.throwWithStackTrace(
      outcome.error!,
      outcome.stackTrace ?? StackTrace.current,
    );
  }
  final result = outcome.result;
  if (result == null) throw const FolderMoveCancelledException();
  return result;
}

class _FolderMoveProgressDialog extends StatefulWidget {
  final String title;
  final Future<FolderMoveResult> Function(
    void Function(FolderMoveProgress progress) onProgress,
    bool Function() shouldCancel,
  ) task;
  final _MoveOutcome outcome;

  const _FolderMoveProgressDialog({
    required this.title,
    required this.task,
    required this.outcome,
  });

  @override
  State<_FolderMoveProgressDialog> createState() =>
      _FolderMoveProgressDialogState();
}

class _FolderMoveProgressDialogState extends State<_FolderMoveProgressDialog> {
  final ValueNotifier<FolderMoveProgress> _progress = ValueNotifier(
    const FolderMoveProgress(phase: FolderMovePhase.scanning),
  );

  bool _cancelRequested = false;
  bool _sawVerification = false;
  bool _openingDirectory = false;
  _MoveUiState _state = _MoveUiState.running;
  FolderMoveResult? _result;
  Object? _failure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    try {
      final result = await widget.task(
        (progress) {
          if (!mounted) return;
          if (progress.phase == FolderMovePhase.verifying) {
            _sawVerification = true;
          }
          _progress.value = progress;
        },
        () => _cancelRequested,
      );
      if (!mounted) return;
      widget.outcome.result = result;
      setState(() {
        _result = result;
        _state = _MoveUiState.success;
      });
    } on FolderMoveCancelledException catch (error, stackTrace) {
      if (!mounted) return;
      widget.outcome.error = error;
      widget.outcome.stackTrace = stackTrace;
      setState(() {
        _failure = error;
        _state = _MoveUiState.cancelled;
      });
    } catch (error, stackTrace) {
      if (!mounted) return;
      widget.outcome.error = error;
      widget.outcome.stackTrace = stackTrace;
      setState(() {
        _failure = error;
        _state = _MoveUiState.failed;
      });
    }
  }

  void _requestCancel() {
    if (_cancelRequested || !_canCancel(_progress.value.phase)) return;
    setState(() => _cancelRequested = true);
  }

  void _close() {
    if (!mounted) return;
    Navigator.of(context).pop(widget.outcome.result);
  }

  Future<void> _openRecoveryDirectory(String path) async {
    if (_openingDirectory) return;
    setState(() => _openingDirectory = true);
    var opened = false;
    try {
      if (await Directory(path).exists() && mounted) {
        opened = await launchUrl(Uri.directory(path, windows: true),
            mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      opened = false;
    } finally {
      if (mounted) {
        setState(() => _openingDirectory = false);
        if (!opened) {
          AppTheme.showGlassToast(context,
              message: '无法打开文件夹，请核对提示中的路径。', iconColor: AppTheme.errorColor);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final running = _state == _MoveUiState.running;
    final recoveryPath = switch (_failure) {
      FolderMoveException(filesMoved: true, :final recoveryDirectoryPath) =>
        recoveryDirectoryPath,
      _ => null,
    };
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(GlassConstants.spacingLarge),
      child: PopScope(
        canPop: false,
        child: GlassContainer(
          width: LayoutConstants.compactFormDialogWidth,
          color: Theme.of(context).brightness == Brightness.dark
              ? AppTheme.getSurfaceColor(context)
              : null,
          borderRadius: GlassConstants.radiusLarge,
          blur: GlassConstants.blurLarge,
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: ValueListenableBuilder<FolderMoveProgress>(
            valueListenable: _progress,
            child: Row(
              children: [
                Icon(
                  Icons.drive_file_move,
                  size: GlassConstants.iconSection,
                  color: AppTheme.getPrimaryColor(context),
                ),
                const SizedBox(width: GlassConstants.spacingInline),
                Expanded(
                  child: Text(widget.title,
                      style: AppTypography.dialogTitle(context)),
                ),
              ],
            ),
            builder: (context, progress, heading) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading!,
                const SizedBox(height: GlassConstants.spacingComfortable),
                Flexible(
                  child: SingleChildScrollView(
                    key: ValueKey(running),
                    primary: false,
                    child: running
                        ? _buildProgressBody(context, progress)
                        : _buildResultBody(context),
                  ),
                ),
                const SizedBox(height: GlassConstants.spacingControl),
                Align(
                  alignment: Alignment.centerRight,
                  child: running
                      ? OutlinedButton(
                          style: AppButtonStyles.outline(
                              color: AppTheme.getTextSecondary(context)),
                          onPressed:
                              _cancelRequested || !_canCancel(progress.phase)
                                  ? null
                                  : _requestCancel,
                          child: Text(_cancelRequested ? '正在取消…' : '取消'),
                        )
                      : OverflowBar(
                          alignment: MainAxisAlignment.end,
                          overflowAlignment: OverflowBarAlignment.end,
                          spacing: GlassConstants.spacingSmall,
                          overflowSpacing: GlassConstants.spacingSmall,
                          children: [
                            if (recoveryPath != null)
                              OutlinedButton.icon(
                                onPressed: _openingDirectory
                                    ? null
                                    : () =>
                                        _openRecoveryDirectory(recoveryPath),
                                style: AppButtonStyles.outline(
                                    color: AppTheme.getPrimaryColor(context)),
                                icon: const Icon(Icons.folder_open_outlined,
                                    size: GlassConstants.iconSmall),
                                label: const Text('打开所在文件夹'),
                              ),
                            ElevatedButton(
                              onPressed: _close,
                              style: AppButtonStyles.tinted(context),
                              child: Text(
                                  _state == _MoveUiState.success ? '完成' : '关闭'),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProgressBody(BuildContext context, FolderMoveProgress progress) {
    final primary = AppTheme.getPrimaryColor(context);
    final supporting = AppTypography.supporting(context);
    final hasTotal = (progress.bytesTotal > 0 || progress.filesTotal > 0) &&
        (progress.phase != FolderMovePhase.committing || _sawVerification);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: GlassConstants.spacingCompact,
          runSpacing: GlassConstants.spacingTight,
          children: [
            Text(_phaseLabel(progress.phase),
                style: AppTypography.control(context)),
            if (hasTotal || progress.phase == FolderMovePhase.scanning)
              Text(
                hasTotal
                    ? '${(progress.fraction * 100).toStringAsFixed(1)}%'
                    : '扫描中…',
                style: supporting.copyWith(
                  color: primary,
                  fontWeight: AppTypography.semibold,
                ),
              ),
          ],
        ),
        const SizedBox(height: GlassConstants.spacingInline),
        AppLinearProgress(
          value: hasTotal ? progress.fraction : null,
          minHeight: GlassConstants.spacingTight,
          backgroundColor: AppTheme.getBorderColor(context),
          valueColor: AlwaysStoppedAnimation<Color>(primary),
          borderRadius: BorderRadius.circular(GlassConstants.radiusIndicator),
        ),
        if (hasTotal) ...[
          const SizedBox(height: GlassConstants.spacingInline),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: GlassConstants.spacingCompact,
            runSpacing: GlassConstants.spacingTight,
            children: [
              Text(
                '已传 ${_formatBytes(progress.bytesDone)} / '
                '${_formatBytes(progress.bytesTotal)}',
                style: supporting,
              ),
              Text(
                '文件 ${progress.filesDone}/${progress.filesTotal}',
                style: supporting,
              ),
            ],
          ),
        ],
        if (progress.currentFile case final currentFile?) ...[
          const SizedBox(height: GlassConstants.spacingTight),
          Text(currentFile, style: supporting),
        ],
      ],
    );
  }

  Widget _buildResultBody(BuildContext context) {
    switch (_state) {
      case _MoveUiState.success:
        final result = _result!;
        return _statusView(
          context,
          icon: Icons.check_circle,
          iconColor: AppTheme.successColor,
          headline: '移动完成',
          details: [
            '共 ${result.fileCount} 个文件 · '
                '${_formatBytes(result.totalBytes)}'
                '${_sawVerification ? ' · 校验通过' : ''}',
            '耗时 ${result.elapsed.inSeconds} 秒',
          ],
          warning: result.warning,
        );
      case _MoveUiState.cancelled:
        final cancelError = _failure;
        final cancelCleanup = cancelError is FolderMoveCancelledException
            ? cancelError.cleanupWarning
            : null;
        return _statusView(
          context,
          icon: Icons.info_outline,
          iconColor: AppTheme.getPrimaryColor(context),
          headline: '已取消',
          details: const ['源目录未改动'],
          warning: cancelCleanup,
          warningIsError: cancelCleanup != null,
        );
      case _MoveUiState.failed:
        final failure = _failure;
        if (failure is FolderMoveException) {
          if (failure.filesMoved) {
            return _statusView(
              context,
              icon: Icons.warning_amber_rounded,
              iconColor: AppTheme.warningColor,
              headline: '文件已移动，记录未更新',
              details: [
                failure.message,
                '请到游戏详情页核对路径',
              ],
              warning: failure.cleanupWarning,
            );
          }
          return _statusView(
            context,
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor,
            headline: '移动失败',
            details: [
              failure.message,
              if (failure.relativePath != null) '文件：${failure.relativePath}',
              if (failure.bytesWritten != null && failure.expectedBytes != null)
                '已写入 ${_formatBytes(failure.bytesWritten!)} / '
                    '${_formatBytes(failure.expectedBytes!)}',
            ],
            warning: failure.cleanupWarning,
          );
        }
        return _statusView(
          context,
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor,
          headline: '移动失败',
          details: ['$failure'],
        );
      case _MoveUiState.running:
        return _buildProgressBody(context, _progress.value);
    }
  }

  Widget _statusView(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required String headline,
    required List<String> details,
    String? warning,
    bool warningIsError = false,
  }) {
    final supporting = AppTypography.supporting(context);
    final warningColor =
        warningIsError ? AppTheme.errorColor : AppTheme.warningColor;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          liveRegion: true,
          child: Row(
            children: [
              Icon(icon, color: iconColor, size: GlassConstants.iconLarge),
              const SizedBox(width: GlassConstants.spacingCompact),
              Expanded(
                child:
                    Text(headline, style: AppTypography.dialogTitle(context)),
              ),
            ],
          ),
        ),
        const SizedBox(height: GlassConstants.spacingControl),
        for (final detail in details)
          Padding(
            padding: const EdgeInsets.only(bottom: GlassConstants.spacingTight),
            child: Text(detail, style: supporting),
          ),
        if (warning != null)
          Padding(
            padding: const EdgeInsets.only(
                top: GlassConstants.spacingTiny,
                bottom: GlassConstants.spacingTight),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  size: GlassConstants.iconSmall,
                  color: warningColor,
                ),
                const SizedBox(width: GlassConstants.spacingTight),
                Expanded(
                  child: Text(
                    warning,
                    style: supporting.copyWith(color: warningColor),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

bool _canCancel(FolderMovePhase phase) => switch (phase) {
      FolderMovePhase.scanning ||
      FolderMovePhase.copying ||
      FolderMovePhase.verifying =>
        true,
      FolderMovePhase.committing ||
      FolderMovePhase.cleaning ||
      FolderMovePhase.done =>
        false,
    };

String _phaseLabel(FolderMovePhase phase) {
  switch (phase) {
    case FolderMovePhase.scanning:
      return '正在扫描文件…';
    case FolderMovePhase.copying:
      return '正在复制到目标位置';
    case FolderMovePhase.verifying:
      return '正在校验文件完整性';
    case FolderMovePhase.committing:
      return '正在提交移动变更';
    case FolderMovePhase.cleaning:
      return '正在清理源目录';
    case FolderMovePhase.done:
      return '完成';
  }
}

String _formatBytes(int bytes) {
  if (bytes >= 1 << 30) {
    return '${(bytes / (1 << 30)).toStringAsFixed(2)} GB';
  }
  if (bytes >= 1 << 20) {
    return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1 << 10) {
    return '${(bytes / (1 << 10)).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}
