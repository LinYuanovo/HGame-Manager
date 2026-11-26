import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/models.dart';
import '../../../core/providers/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/game_list_widget.dart';
import '../categories/tag_games_page.dart';
import 'save_path_scan_controller.dart';

class ClearedPage extends ConsumerStatefulWidget {
  const ClearedPage({super.key});

  @override
  ConsumerState<ClearedPage> createState() => _ClearedPageState();
}

class _ClearedPageState extends ConsumerState<ClearedPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  bool _isScanning = false;
  String _scanProgress = '';
  String? _scanResult;
  List<Game> _selectedGames = [];

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final gamesAsync = ref.watch(clearedGamesProvider);
    return Column(
      children: [
        GlassAppBar(
          title: Text(
            _selectedGames.isNotEmpty ? '已选 ${_selectedGames.length} 项' : '通关',
            style: TextStyle(
                fontSize: GlassConstants.fontHeading,
                fontWeight: AppTypography.semibold,
                color: AppTheme.getTextPrimary(context)),
          ),
        ),
        if (_scanResult != null)
          Semantics(
              liveRegion: true,
              child: Text(_scanResult!,
                  style: TextStyle(color: AppTheme.getTextSecondary(context)))),
        Expanded(
          child: gamesAsync.when(
            data: (games) {
              if (games.isEmpty) {
                return const EmptyStateWidget(
                  icon: Icons.emoji_events_outlined,
                  message: '暂无通关游戏',
                  subMessage: '在游戏列表中右键标记通关',
                );
              }
              return Material(
                color: Colors.transparent,
                child: GameListWidget(
                  games: games,
                  contextMenuMode: ContextMenuMode.played,
                  isClearedPage: true,
                  routeIndex: 5,
                  onScanSavePaths: _isScanning ? null : _scanSavePaths,
                  scanProgress: _scanProgress,
                  onSelectionChanged: (selected) {
                    setState(() => _selectedGames = selected);
                  },
                  onTagTap: (tag) {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) =>
                            TagGamesPage(tagId: tag.id!, tagName: tag.name)));
                  },
                ),
              );
            },
            loading: () => const GameListSkeleton(),
            error: (error, _) => AppLoadError(
                message: '通关游戏加载失败，请重试。',
                onRetry: () => ref.invalidate(clearedGamesProvider)),
          ),
        ),
      ],
    );
  }

  Future<void> _scanSavePaths() async {
    setState(() {
      _isScanning = true;
      _scanResult = null;
    });

    try {
      final result = await scanGameSavePaths(
        candidates: List.of(ref.read(clearedGamesProvider).value ?? const []),
        selectedGames: _selectedGames,
        repository: ref.read(gameRepositoryProvider),
        saveService: ref.read(savePathServiceProvider),
        eligibility: ref.read(savePathScanEligibilityProvider),
        onProgress: (processed, total) {
          if (mounted) setState(() => _scanProgress = '$processed/$total');
        },
      );

      if (mounted) {
        ref.invalidate(clearedGamesProvider);
        setState(() => _scanResult = result.summary);
        AppTheme.showGlassToast(context, message: result.summary);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _scanResult = '扫描失败：$e');
        AppTheme.showGlassToast(context,
            message: '扫描失败: $e',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isScanning = false;
          _scanProgress = '';
        });
      }
    }
  }
}
