import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

class SettingsSwitchTile extends StatelessWidget {
  const SettingsSwitchTile(
      {super.key,
      required this.title,
      required this.description,
      required this.value,
      required this.onChanged});

  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title, style: AppTypography.control(context)),
        subtitle: Text(description, style: AppTypography.settingHint(context)),
        value: value,
        onChanged: onChanged,
      );
}
