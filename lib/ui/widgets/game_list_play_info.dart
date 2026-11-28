import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../theme/app_theme.dart';

class GameListPlayInfo extends StatelessWidget {
  final Game game;

  const GameListPlayInfo({super.key, required this.game});

  @override
  Widget build(BuildContext context) {
    String infoText;
    if (game.isPlayed) {
      infoText = '已玩 ${game.playCount}次';
    } else {
      infoText = '未游玩';
    }
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(infoText,
            style: TextStyle(
                fontSize: GlassConstants.fontBody,
                color: game.isPlayed
                    ? AppTheme.successColor
                    : AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.5))),
        if (game.lastPlayedTime != null) ...[
          const SizedBox(height: GlassConstants.spacingMicro),
          Text(_formatDate(game.lastPlayedTime!),
              style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.4))),
        ],
      ],
    );
  }
}

String _formatDate(DateTime date) {
  return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}
