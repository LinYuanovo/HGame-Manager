import 'dart:ui' show SemanticsValidationResult;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'app_control_row.dart';

class GameTitleEditor extends StatelessWidget {
  const GameTitleEditor({
    super.key,
    required this.field,
    required this.onRestore,
    this.restoreLabel = '恢复使用抓取名称',
    this.helperText,
    this.errorText,
  });

  final TextField field;
  final VoidCallback? onRestore;
  final String? restoreLabel;
  final String? helperText;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    final input = Semantics(
      validationResult: errorText == null
          ? SemanticsValidationResult.none
          : SemanticsValidationResult.invalid,
      child: field,
    );
    Widget controls = input;
    if (restoreLabel != null) {
      final children = [
        Expanded(child: input),
        const SizedBox(width: GlassConstants.spacingCompact),
        OutlinedButton.icon(
          style: AppButtonStyles.inputAction,
          onPressed: onRestore,
          icon: const Icon(Icons.restore, size: GlassConstants.iconAction),
          label: Text(restoreLabel!),
        ),
      ];
      controls = field.maxLines == 1
          ? AppControlRow(children: children)
          : IntrinsicHeight(
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children));
    }
    final message = errorText ?? helperText;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      controls,
      if (message != null)
        Padding(
          padding: const EdgeInsets.only(
              left: GlassConstants.spacingMedium,
              top: GlassConstants.spacingTiny),
          child: Semantics(
              liveRegion: errorText != null,
              child: Text(message,
                  style: AppTypography.supporting(context).copyWith(
                      color: errorText == null ? null : AppTheme.errorColor))),
        ),
    ]);
  }
}
