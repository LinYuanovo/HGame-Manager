import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 单行表单的输入框与按钮共享可见高度，并随当前字体增高。
class AppControlRow extends StatelessWidget {
  const AppControlRow({
    super.key,
    required this.children,
    this.compact = false,
    this.mainAxisSize = MainAxisSize.max,
    this.mainAxisAlignment = MainAxisAlignment.start,
  });

  final List<Widget> children;
  final bool compact;
  final MainAxisSize mainAxisSize;
  final MainAxisAlignment mainAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final elevated = theme.elevatedButtonTheme.style;
    final direction = Directionality.of(context);
    return Theme(
      data: theme.copyWith(
        elevatedButtonTheme: ElevatedButtonThemeData(
            style: elevated?.copyWith(
          padding: WidgetStateProperty.resolveWith((states) => elevated.padding
              ?.resolve(states)
              ?.resolve(direction)
              .copyWith(top: 0, bottom: 0)),
        )),
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          isDense: false,
          visualDensity: VisualDensity.standard,
          contentPadding: theme.inputDecorationTheme.contentPadding
              ?.resolve(direction)
              .copyWith(
                  top: GlassConstants.spacingSmall,
                  bottom: GlassConstants.spacingSmall),
        ),
      ),
      child: SizedBox(
        height: AppControlMetrics.height(context, compact: compact),
        child: Row(
          mainAxisSize: mainAxisSize,
          mainAxisAlignment: mainAxisAlignment,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}
