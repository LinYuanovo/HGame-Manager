import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../theme/app_theme.dart';

class DetailInfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color? valueColor;
  final bool isPath;
  final bool isLink;

  const DetailInfoRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.valueColor,
    this.isPath = false,
    this.isLink = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon,
            size: GlassConstants.iconInline,
            color: AppTheme.getDetailTextPrimary(context)),
        const SizedBox(width: GlassConstants.spacingSmall),
        Text('$label:',
            style: TextStyle(
                fontSize: GlassConstants.fontSmall,
                color: AppTheme.getDetailTextPrimary(context))),
        const SizedBox(width: GlassConstants.spacingTight),
        Expanded(
          child: isLink
              ? InkWell(
                  onTap: () async {
                    try {
                      await launchUrl(Uri.parse(value));
                    } catch (_) {
                      // 外部浏览器打开失败时静默处理
                    }
                  },
                  child: Text(value,
                      style: TextStyle(
                          fontSize: GlassConstants.fontSmall,
                          color: AppTheme.getPrimaryColor(context),
                          decoration: TextDecoration.underline),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                )
              : SelectableText(
                  value,
                  contextMenuBuilder: buildAppEditableTextContextMenu,
                  style: TextStyle(
                      fontSize: GlassConstants.fontSmall,
                      color:
                          valueColor ?? AppTheme.getDetailTextPrimary(context)),
                  maxLines: isPath ? 2 : 1,
                ),
        ),
      ],
    );
  }
}
