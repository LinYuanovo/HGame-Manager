import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;

import '../../../core/models/models.dart';
import '../../../core/providers/providers.dart';
import '../../../core/repositories/game_repository.dart';
import '../../../core/services/save_path_service.dart';
import '../../../core/utils/app_settings.dart';
import '../../../core/utils/game_path_utils.dart';

final savePathScanEligibilityProvider =
    Provider<SavePathScanEligibility>((ref) => SavePathScanEligibility(
          directoryExists: (game) => Directory(game.path).exists(),
          clearedRoot: (game) => AppSettings.getClearedPathForGame(game.path),
          currentGame: ref.watch(gameRepositoryProvider).getGameById,
        ));

class SavePathScanResult {
  final int total;
  final int discovered;
  final int existing;
  final int notFound;
  final int backupOnly;
  final int missing;

  const SavePathScanResult({
    required this.total,
    required this.discovered,
    required this.existing,
    required this.notFound,
    required this.backupOnly,
    required this.missing,
  });

  String get summary => '扫描完成：候选 $total 项，已有存档 $existing 项，新增 $discovered 项，'
      '未找到 $notFound 项，仅备份跳过 $backupOnly 项，本体缺失跳过 $missing 项';
}

class SavePathScanEligibility {
  final Future<bool> Function(Game game) directoryExists;
  final Future<String> Function(Game game) clearedRoot;
  final Future<Game?> Function(int id) currentGame;

  const SavePathScanEligibility({
    required this.directoryExists,
    required this.clearedRoot,
    required this.currentGame,
  });
}

Future<SavePathScanResult> scanGameSavePaths({
  required List<Game> candidates,
  required List<Game> selectedGames,
  required GameRepository repository,
  required SavePathService saveService,
  required void Function(int processed, int total) onProgress,
  SavePathScanEligibility? eligibility,
}) async {
  final targets = List.of(candidates);
  if (selectedGames.isNotEmpty) {
    Object identity(Game game) =>
        game.id ?? GamePathUtils.comparisonKey(game.path);
    final selected = selectedGames.map(identity).toSet();
    targets.removeWhere((game) => !selected.contains(identity(game)));
  }
  final readGame = eligibility?.currentGame ?? repository.getGameById;
  var discovered = 0;
  var existing = 0;
  var notFound = 0;
  var backupOnly = 0;
  var missing = 0;
  for (var index = 0; index < targets.length; index++) {
    onProgress(index + 1, targets.length);
    final candidate = targets[index];
    final id = candidate.id;
    final game = id == null ? candidate : await readGame(id);
    if (game == null) {
      missing++;
      continue;
    }
    final exists = eligibility == null
        ? await Directory(game.path).exists()
        : await eligibility.directoryExists(game);
    if (!exists) {
      missing++;
      continue;
    }
    if (game.isCleared) {
      final root = eligibility == null
          ? await AppSettings.getClearedPathForGame(game.path)
          : await eligibility.clearedRoot(game);
      final parent = path.windows.dirname(game.path);
      final recorded = game.clearedBackupPath;
      final backupDir = path.windows.basename(parent).toLowerCase() == 'backup';
      if ((recorded != null && path.windows.equals(recorded, game.path)) ||
          (backupDir &&
              ((root.isNotEmpty &&
                      path.windows
                          .equals(path.windows.dirname(parent), root)) ||
                  path.windows
                          .basename(path.windows.dirname(parent))
                          .toLowerCase() ==
                      'cleared'))) {
        backupOnly++;
        continue;
      }
    }
    if (id == null) {
      missing++;
      continue;
    }
    if (game.savePath?.isNotEmpty == true) {
      existing++;
      continue;
    }
    final savePath =
        await saveService.scanWithConfidence(game.path, game.title);
    if (savePath == null) {
      notFound++;
      continue;
    }
    final current = await readGame(id);
    if (current == null || !path.windows.equals(current.path, game.path)) {
      missing++;
      continue;
    }
    if (current.savePath?.isNotEmpty == true) {
      existing++;
      continue;
    }
    await repository.updateSavePath(id, savePath);
    discovered++;
  }
  return SavePathScanResult(
    total: targets.length,
    discovered: discovered,
    existing: existing,
    notFound: notFound,
    backupOnly: backupOnly,
    missing: missing,
  );
}
