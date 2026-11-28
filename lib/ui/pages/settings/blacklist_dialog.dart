import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/providers.dart';
import '../../theme/app_theme.dart';

class BlacklistDialog extends ConsumerStatefulWidget {
  const BlacklistDialog({super.key});

  @override
  ConsumerState<BlacklistDialog> createState() => _BlacklistDialogState();
}

class _BlacklistDialogState extends ConsumerState<BlacklistDialog> {
  List<String> _paths = [];

  @override
  void initState() {
    super.initState();
    _loadBlacklist();
  }

  void _loadBlacklist() {
    final prefs = ref.read(sharedPreferencesProvider);
    final str = prefs.getString('game_blacklist') ?? '';
    _paths = str.split('\n').where((s) => s.trim().isNotEmpty).toList();
  }

  Future<void> _removePath(int index) async {
    setState(() {
      _paths.removeAt(index);
    });
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString('game_blacklist', _paths.join('\n'));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(GlassConstants.spacingDialog),
      child: SizedBox(
        width: 600,
        height: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.block,
                    color: AppTheme.warningOrange,
                    size: GlassConstants.iconSection),
                const SizedBox(width: GlassConstants.spacingCompact),
                Text(
                  '黑名单管理',
                  style: TextStyle(
                    fontSize: GlassConstants.fontHeading,
                    fontWeight: AppTypography.bold,
                    color: AppTheme.getTextPrimary(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            Text(
              '黑名单中的路径在扫描游戏库时将被跳过，不会自动入库',
              style: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.6),
                fontSize: GlassConstants.fontSmall,
              ),
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            Expanded(
              child: _paths.isEmpty
                  ? Center(
                      child: Text(
                        '黑名单为空',
                        style: TextStyle(
                          color: AppTheme.getTextSecondary(context)
                              .withValues(alpha: 0.5),
                          fontSize: GlassConstants.fontControl,
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: _paths.length,
                      separatorBuilder: (_, __) => Divider(
                        height: 1,
                        color: AppTheme.getBorderColor(context)
                            .withValues(alpha: 0.2),
                      ),
                      itemBuilder: (_, index) {
                        final path = _paths[index];
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: GlassConstants.spacingTiny),
                          leading: Icon(Icons.folder_outlined,
                              size: GlassConstants.iconAction,
                              color: AppTheme.getTextSecondary(context)),
                          title: Text(
                            path,
                            style: TextStyle(
                                fontSize: GlassConstants.fontBody,
                                color: AppTheme.getTextPrimary(context)),
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.close,
                                size: GlassConstants.iconSmall,
                                color: AppTheme.errorColor),
                            tooltip: '移除',
                            onPressed: () => _removePath(index),
                          ),
                        );
                      },
                    ),
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('关闭'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
