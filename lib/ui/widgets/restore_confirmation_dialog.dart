import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

Future<bool?> showRestoreConfirmationDialog({
  required BuildContext context,
  required String message,
  required String savePath,
}) {
  return showGlassDialog<bool>(
    context: context,
    child: Builder(
      builder: (dialogContext) => SizedBox(
        width: GlassConstants.dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('确认还原', style: AppTypography.dialogTitle(dialogContext)),
              const SizedBox(height: GlassConstants.spacingCompact),
              Flexible(
                child: SingleChildScrollView(
                  child: Text(
                    '$message\n\n如果已有存档，将先创建「还原前备份」。\n\n目标路径：$savePath',
                    style: AppTypography.supporting(dialogContext),
                  ),
                ),
              ),
              const SizedBox(height: GlassConstants.spacingComfortable),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: GlassConstants.spacingSmall,
                overflowSpacing: GlassConstants.spacingSmall,
                children: [
                  TextButton(
                    style: AppButtonStyles.muted(dialogContext),
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('取消'),
                  ),
                  ElevatedButton(
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    style: AppButtonStyles.solid(
                        color: AppTheme.warningColor, compact: true),
                    child: const Text('确认还原'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
