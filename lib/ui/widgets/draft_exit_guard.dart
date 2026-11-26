import 'package:flutter/material.dart';

import '../controllers/window_controller.dart';
import '../theme/app_theme.dart';

class DraftExitGuard extends StatefulWidget {
  final String subject;
  final bool Function() isDirty;
  final bool Function() isBusy;
  final bool Function()? onBackFirst;
  final Future<void> Function()? onDiscard;
  final Widget child;

  const DraftExitGuard({
    super.key,
    this.subject = '当前表单',
    required this.isDirty,
    required this.isBusy,
    this.onBackFirst,
    this.onDiscard,
    required this.child,
  });

  @override
  State<DraftExitGuard> createState() => DraftExitGuardState();
}

class DraftExitGuardState extends State<DraftExitGuard> implements WindowDraft {
  bool _deciding = false;

  @override
  void initState() {
    super.initState();
    WindowController.registerDraft(this);
  }

  @override
  void dispose() {
    WindowController.unregisterDraft(this);
    super.dispose();
  }

  @override
  bool get blocksWindowClose => !mounted || _deciding || widget.isBusy();

  Future<bool> _ask() async {
    if (!widget.isDirty()) return true;
    final discard = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
              maxWidth: LayoutConstants.compactFormDialogWidth),
          child: GlassContainer(
            key: const ValueKey('draft-dialog'),
            padding: const EdgeInsets.all(GlassConstants.spacingLarge),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('放弃未保存的修改？',
                    style: AppTypography.dialogTitle(dialogContext)),
                const SizedBox(height: GlassConstants.spacingSmall),
                Text('${widget.subject}有未保存的修改。',
                    style: TextStyle(
                        color: AppTheme.getTextSecondary(dialogContext))),
                const SizedBox(height: GlassConstants.spacingComfortable),
                Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: GlassConstants.spacingSmall,
                      runSpacing: GlassConstants.spacingSmall,
                      children: [
                        TextButton(
                          key: const ValueKey('draft-continue'),
                          autofocus: true,
                          style: AppButtonStyles.muted(dialogContext),
                          onPressed: () => Navigator.pop(dialogContext, false),
                          child: const Text('继续编辑'),
                        ),
                        ElevatedButton(
                          key: const ValueKey('draft-discard'),
                          style: AppButtonStyles.tinted(dialogContext,
                              color: AppTheme.errorColor),
                          onPressed: () => Navigator.pop(dialogContext, true),
                          child: const Text('放弃修改'),
                        ),
                      ],
                    )),
              ],
            ),
          ),
        ),
      ),
    );
    return discard == true && mounted && !widget.isBusy();
  }

  Future<bool> _finishDiscard() async {
    final discard = widget.onDiscard;
    if (discard == null) return true;
    try {
      await discard();
      return mounted;
    } catch (_) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '未能清理草稿，请检查文件后重试。', iconColor: AppTheme.errorColor);
      }
      return false;
    }
  }

  Future<bool> confirmDiscard() async {
    if (blocksWindowClose) return false;
    _deciding = true;
    try {
      return await _ask() &&
          mounted &&
          !widget.isBusy() &&
          await _finishDiscard();
    } finally {
      _deciding = false;
    }
  }

  Future<void> requestClose() async {
    if (blocksWindowClose || ModalRoute.of(context)?.isCurrent == false) return;
    if (widget.onBackFirst?.call() == true) return;
    if (await confirmDiscard() &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  @override
  Future<bool> approveWindowClose() async {
    if (blocksWindowClose || widget.onBackFirst?.call() == true) return false;
    _deciding = true;
    try {
      return await _ask();
    } finally {
      _deciding = false;
    }
  }

  @override
  Future<bool> finishWindowClose() => _finishDiscard();

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) requestClose();
        },
        child: widget.child,
      );
}
