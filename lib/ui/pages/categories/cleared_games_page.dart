import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/game_list_widget.dart';

class ClearedGamesPage extends ConsumerStatefulWidget {
  const ClearedGamesPage({super.key});

  @override
  ConsumerState<ClearedGamesPage> createState() => _ClearedGamesPageState();
}

class _ClearedGamesPageState extends ConsumerState<ClearedGamesPage> {
  @override
  Widget build(BuildContext context) {
    final gamesAsync = ref.watch(clearedGamesProvider);

    return Shortcuts(
      shortcuts: {
        LogicalKeySet(LogicalKeyboardKey.escape): const _DismissPageIntent(),
      },
      child: Actions(
        actions: {
          _DismissPageIntent: CallbackAction<_DismissPageIntent>(
            onInvoke: (_) {
              Navigator.of(context).pop();
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Column(
              children: [
                GlassAppBar(
                  title: Row(
                    children: [
                      IconButton(
                        icon: Icon(Icons.arrow_back,
                            size: GlassConstants.iconControl,
                            color: AppTheme.getTextSecondary(context)),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: GlassConstants.spacingSmall),
                      Icon(Icons.emoji_events,
                          size: GlassConstants.iconControl,
                          color: AppTheme.getStarColor(context)),
                      const SizedBox(width: GlassConstants.spacingSmall),
                      Text('已通关',
                          style: TextStyle(
                              fontSize: GlassConstants.fontSection,
                              fontWeight: AppTypography.semibold,
                              color: AppTheme.getTextPrimary(context))),
                    ],
                  ),
                ),
                Expanded(
                  child: Material(
                    color: Colors.transparent,
                    child: gamesAsync.when(
                      data: (games) {
                        if (games.isEmpty) {
                          return Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.emoji_events_outlined,
                                    size: GlassConstants.iconEmptyState,
                                    color: AppTheme.getTextSecondary(context)
                                        .withValues(alpha: 0.3)),
                                const SizedBox(
                                    height: GlassConstants.spacingMedium),
                                Text('暂无已通关游戏',
                                    style: TextStyle(
                                        color:
                                            AppTheme.getTextSecondary(context)
                                                .withValues(alpha: 0.6),
                                        fontSize: GlassConstants.fontTitle)),
                                const SizedBox(
                                    height: GlassConstants.spacingSmall),
                                Text('右键点击游戏选择"标记已通关"',
                                    style: TextStyle(
                                        color:
                                            AppTheme.getTextSecondary(context)
                                                .withValues(alpha: 0.4),
                                        fontSize: GlassConstants.fontBody)),
                              ],
                            ),
                          );
                        }
                        return GameListWidget(
                          games: games,
                          contextMenuMode: ContextMenuMode.played,
                          isClearedPage: true,
                          onTagTap: (tag) {
                            // 已通关页面不支持标签跳转
                          },
                        );
                      },
                      loading: () => const GameListSkeleton(),
                      error: (error, _) => AppLoadError(
                          message: '通关游戏加载失败，请重试。',
                          onRetry: () => ref.invalidate(clearedGamesProvider)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DismissPageIntent extends Intent {
  const _DismissPageIntent();
}
