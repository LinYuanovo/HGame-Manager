import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/models/models.dart';
import '../../../core/providers/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/game_list_widget.dart';
import '../categories/tag_games_page.dart';
import 'save_path_scan_controller.dart';

class PlayedPage extends ConsumerStatefulWidget {
  const PlayedPage({super.key});

  @override
  ConsumerState<PlayedPage> createState() => _PlayedPageState();
}

class _PlayedPageState extends ConsumerState<PlayedPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  bool _isScanning = false;
  String _scanProgress = '';
  String? _scanResult;
  ({int gameId, int sequence})? _locationRequest;
  int _locationSequence = 0;
  List<Game> _selectedGames = [];

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final gamesAsync = ref.watch(playedGamesProvider);

    return Column(
      children: [
        GlassAppBar(
          actions: [
            IconButton(
                tooltip: '定位最近游玩的游戏',
                icon: const Icon(Icons.my_location),
                onPressed: gamesAsync.valueOrNull?.any((game) =>
                            game.id != null && game.lastPlayedTime != null) ==
                        true
                    ? () {
                        final recent = gamesAsync.valueOrNull!
                            .where((game) =>
                                game.id != null && game.lastPlayedTime != null)
                            .toList()
                          ..sort((first, second) => second.lastPlayedTime!
                              .compareTo(first.lastPlayedTime!));
                        setState(() => _locationRequest = (
                              gameId: recent.first.id!,
                              sequence: ++_locationSequence
                            ));
                      }
                    : null)
          ],
          title: Text(
            _selectedGames.isNotEmpty ? '已选 ${_selectedGames.length} 项' : '已玩',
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
                  icon: Icons.sports_score_outlined,
                  message: '暂无已玩游戏',
                  subMessage: '在游戏列表中右键标记已玩',
                );
              }
              return Material(
                color: Colors.transparent,
                child: GameListWidget(
                  locationRequest: _locationRequest,
                  games: games,
                  contextMenuMode: ContextMenuMode.played,
                  routeIndex: 4,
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
                message: '已玩游戏加载失败，请重试。',
                onRetry: () => ref.invalidate(playedGamesProvider)),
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
        candidates: List.of(ref.read(playedGamesProvider).value ?? const []),
        selectedGames: _selectedGames,
        repository: ref.read(gameRepositoryProvider),
        saveService: ref.read(savePathServiceProvider),
        eligibility: ref.read(savePathScanEligibilityProvider),
        onProgress: (processed, total) {
          if (mounted) setState(() => _scanProgress = '$processed/$total');
        },
      );

      if (mounted) {
        ref.invalidate(playedGamesProvider);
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
