import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class AppFormCheckbox extends StatelessWidget {
  const AppFormCheckbox(
      {super.key,
      required this.label,
      required this.description,
      required this.value,
      required this.onChanged});

  final String label;
  final String description;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
        value: value,
        onChanged:
            onChanged == null ? null : (next) => onChanged!(next == true),
        title: Text(label, style: AppTypography.control(context)),
        subtitle: Text(description,
            style: AppTypography.supporting(context).copyWith(
                fontSize: GlassConstants.fontSmall,
                height: AppTypography.compactHeight)),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        activeColor: AppTheme.getPrimaryColor(context),
        checkColor: AppTheme.getTextColorOnPrimary(context),
        side: BorderSide(color: AppTheme.getTextSecondary(context)),
        checkboxShape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(GlassConstants.radiusTiny)),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(GlassConstants.radiusMedium)),
        overlayColor: AppButtonStyles.controlOverlay(context),
      );
}
