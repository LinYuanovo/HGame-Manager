import 'package:flutter/material.dart';

import '../controllers/window_controller.dart';
import '../theme/app_theme.dart';

enum _DraftExitAction { continueEditing, discard, saveAndClose }

class DraftExitGuard extends StatefulWidget {
  final String subject;
  final bool Function() isDirty;
  final bool Function() isBusy;
  final bool Function()? onBackFirst;
  final Future<void> Function()? onDiscard;
  final Future<bool> Function()? onSave;
  final VoidCallback? onClose;
  final Widget child;

  const DraftExitGuard({
    super.key,
    this.subject = '当前表单',
    required this.isDirty,
    required this.isBusy,
    this.onBackFirst,
    this.onDiscard,
    this.onSave,
    this.onClose,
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

  Future<_DraftExitAction> _ask() async {
    if (!widget.isDirty()) return _DraftExitAction.discard;
    final hasSave = widget.onSave != null;
    final action = await showAppDialog<_DraftExitAction>(
      context: context,
      barrierColor: AppTheme.getDialogBarrierColor(context),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
              maxWidth: LayoutConstants.compactFormDialogWidth),
          child: GlassContainer(
            key: const ValueKey('draft-dialog'),
            borderRadius: GlassConstants.radiusLarge,
            blur: GlassConstants.blurLarge,
            color: AppTheme.getSurfaceColor(dialogContext),
            border: Border.all(color: AppTheme.getBorderColor(dialogContext)),
            padding: const EdgeInsets.all(GlassConstants.spacingLarge),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('放弃未保存的修改？',
                            style: AppTypography.dialogTitle(dialogContext)),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.pop(
                            dialogContext, _DraftExitAction.continueEditing),
                        icon: Icon(Icons.close,
                            size: GlassConstants.iconControl,
                            color: AppTheme.getTextSecondary(dialogContext)),
                      ),
                    ],
                  ),
                  const SizedBox(height: GlassConstants.spacingMedium),
                  Text(
                    '${widget.subject}有未保存的修改。',
                    style: TextStyle(
                      fontSize: GlassConstants.fontControl,
                      height: AppTypography.bodyHeight,
                      color: AppTheme.getTextPrimary(dialogContext),
                    ),
                  ),
                  const SizedBox(height: GlassConstants.spacingLarge),
                  OverflowBar(
                    alignment: MainAxisAlignment.end,
                    overflowAlignment: OverflowBarAlignment.end,
                    spacing: GlassConstants.spacingSmall,
                    overflowSpacing: GlassConstants.spacingSmall,
                    children: [
                      TextButton(
                        key: const ValueKey('draft-continue'),
                        autofocus: true,
                        onPressed: () => Navigator.pop(
                            dialogContext, _DraftExitAction.continueEditing),
                        child: const Text('继续编辑'),
                      ),
                      OutlinedButton(
                        key: const ValueKey('draft-discard'),
                        style:
                            AppButtonStyles.outline(color: AppTheme.errorColor),
                        onPressed: () => Navigator.pop(
                            dialogContext, _DraftExitAction.discard),
                        child: const Text('放弃修改'),
                      ),
                      if (hasSave)
                        ElevatedButton(
                          key: const ValueKey('draft-save'),
                          style: AppButtonStyles.solid(
                              color: AppTheme.getPrimaryColor(dialogContext)),
                          onPressed: () => Navigator.pop(
                              dialogContext, _DraftExitAction.saveAndClose),
                          child: const Text('保存并关闭'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted || widget.isBusy()) return _DraftExitAction.continueEditing;
    return action ?? _DraftExitAction.continueEditing;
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

  Future<bool> _finishSave() async {
    final save = widget.onSave;
    if (save == null) return false;
    try {
      final saved = await save();
      return saved && mounted;
    } catch (_) {
      return false;
    }
  }

  Future<bool> confirmDiscard() async {
    if (blocksWindowClose) return false;
    _deciding = true;
    try {
      final action = await _ask();
      if (!mounted || widget.isBusy()) return false;
      return switch (action) {
        _DraftExitAction.continueEditing => false,
        _DraftExitAction.discard => await _finishDiscard(),
        _DraftExitAction.saveAndClose => await _finishSave(),
      };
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
      final close = widget.onClose;
      if (close != null) {
        close();
      } else {
        Navigator.of(context).pop();
      }
    }
  }

  @override
  Future<bool> approveWindowClose() async {
    if (blocksWindowClose || widget.onBackFirst?.call() == true) return false;
    _deciding = true;
    try {
      final action = await _ask();
      if (!mounted || widget.isBusy()) return false;
      return switch (action) {
        _DraftExitAction.continueEditing => false,
        _DraftExitAction.discard => true,
        _DraftExitAction.saveAndClose => await _finishSave(),
      };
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
