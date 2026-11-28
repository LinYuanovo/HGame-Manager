import 'app_logger.dart';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as path;
import '../models/models.dart';
import '../models/rename_rule.dart';
import '../repositories/game_repository.dart';
import '../utils/app_settings.dart';
import 'dlsite_service.dart';
import 'game_move_service.dart';
import 'folder_move_progress.dart';
import '../utils/game_data_paths.dart';
import '../utils/game_path_utils.dart';
import 'game_tag_edit_service.dart';

class FolderRenameService {
  final GameRepository _gameRepository;
  final DlsiteService _dlsiteService;

  FolderRenameService({
    GameRepository? gameRepository,
    DlsiteService? dlsiteService,
  })  : _gameRepository = gameRepository ?? GameRepository(),
        _dlsiteService = dlsiteService ?? DlsiteService();

  /// 加载重命名规则配置
  static Future<List<RenameRule>> loadRules() async {
    final prefs = await AppSettings.load();
    final raw = prefs.getString(AppSettings.renameRulesKey);

    if (raw != null && raw.isNotEmpty) {
      try {
        final List<dynamic> list = jsonDecode(raw);
        return list
            .map((m) => RenameRule.fromJson(m as Map<String, dynamic>))
            .toList();
      } catch (_) {
        // JSON解析失败时使用默认配置
      }
    }

    return RenameRule.defaultRules();
  }

  /// 从游戏数据中提取指定规则的值
  static String? _extractRuleValue(String ruleId, Game game,
      {String? Function(String)? dlsiteIdExtractor}) {
    switch (ruleId) {
      case 'game_id':
        if (game.sourceUrl != null && game.sourceUrl!.isNotEmpty) {
          String? id;
          if (dlsiteIdExtractor != null) {
            id = dlsiteIdExtractor(game.sourceUrl!);
          } else {
            id = DlsiteService().normalizeId(game.sourceUrl!);
          }
          if (id == null || id.isEmpty) {
            final steamMatch = RegExp(r'store\.steampowered\.com/app/(\d+)')
                .firstMatch(game.sourceUrl!);
            if (steamMatch != null) {
              id = steamMatch.group(1);
            }
          }
          return id;
        }
        return null;
      case 'maker':
        return game.maker;
      case 'series':
        for (final tag in game.tags) {
          if (tag.type == Tag.typeSeries) {
            return tag.name;
          }
        }
        return null;
      case 'title':
        return game.title;
      case 'version':
        return game.version;
      default:
        return null;
    }
  }

  /// 根据规则列表构建备份文件夹名称
  static String buildNameFromRules(
    List<RenameRule> rules,
    Game game, {
    String? Function(String)? dlsiteIdExtractor,
  }) {
    final parts = <String>[];

    // 按排序顺序处理规则
    final sortedRules = List<RenameRule>.from(rules)
      ..sort((a, b) => a.order.compareTo(b.order));

    for (final rule in sortedRules) {
      if (!rule.enabled) continue;

      final value = _extractRuleValue(rule.id, game,
          dlsiteIdExtractor: dlsiteIdExtractor);
      if (value != null && value.isNotEmpty) {
        parts.add(rule.wrapContent(value));
      }
    }

    return parts
        .join(' ')
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'[. ]+$'), '');
  }

  /// 构建备份文件夹名称（异步版本，供外部直接调用）
  /// 使用配置的规则构建名称
  static Future<String?> buildBackupFolderName(
    Game game, {
    String? Function(String)? dlsiteIdExtractor,
  }) async {
    final title = game.title;
    if (title == null || title.isEmpty) return null;

    final rules = await loadRules();
    final name =
        buildNameFromRules(rules, game, dlsiteIdExtractor: dlsiteIdExtractor);
    return name.isEmpty ? null : name;
  }

  /// 同步版本的buildBackupFolderName（用于不能async的场景）
  /// 使用默认规则，不读取配置
  static String? buildBackupFolderNameSync(
    Game game, {
    String? Function(String)? dlsiteIdExtractor,
  }) {
    final title = game.title;
    if (title == null || title.isEmpty) return null;

    // 使用默认规则
    final rules = RenameRule.defaultRules();
    final name =
        buildNameFromRules(rules, game, dlsiteIdExtractor: dlsiteIdExtractor);
    return name.isEmpty ? null : name;
  }

  /// 根据用户配置的规则构建新的游戏文件夹名称
  Future<String?> buildNewFolderName(Game game) {
    return buildBackupFolderName(
      game,
      dlsiteIdExtractor: (url) => _dlsiteService.normalizeId(url),
    );
  }

  static void validateFolderName(String name) {
    if (name.isEmpty ||
        name.length > 255 ||
        RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)',
                caseSensitive: false)
            .hasMatch(name)) {
      throw const FormatException('命名规则生成了无效的 Windows 文件夹名称，请调整游戏名称或命名规则');
    }
  }

  /// 本体名称保存后同步已关联的独立备份，避免将本体记录改指向备份目录。
  Future<void> syncRelatedBackupName(Game previous, Game updated) async {
    if (previous.title == updated.title) return;
    final oldPath = await _gameRepository.findBackupPathForGame(previous);
    if (oldPath == null ||
        GamePathUtils.comparisonKey(oldPath) ==
            GamePathUtils.comparisonKey(previous.path) ||
        GamePathUtils.comparisonKey(oldPath) ==
            GamePathUtils.comparisonKey(updated.path)) return;
    final name = await buildNewFolderName(updated);
    if (name == null) return;
    validateFolderName(name);
    final newPath = path.join(path.dirname(oldPath), name);
    if (oldPath == newPath) return;
    final oldMetadata = await GameDataPaths.existingMetadataFile(oldPath);
    // 查找备份也用于只读封面兜底；修改目录时要求明确引用或标题精确匹配。
    if (previous.clearedBackupPath != oldPath) {
      if (!await oldMetadata.exists()) return;
      final data =
          jsonDecode(await oldMetadata.readAsString()) as Map<String, dynamic>;
      if (data['title'] != previous.title) return;
    }
    final backupRecord = await _gameRepository.getStoredGameByPath(oldPath);
    if (backupRecord != null) {
      await GameTagEditService(repository: _gameRepository).saveTags(
          backupRecord.copyWith(
              title: updated.title,
              customTitle: updated.customTitle,
              scrapedTitle: updated.scrapedTitle),
          backupRecord.tags,
          destinationPath: newPath);
    } else {
      await GameMoveService(gameRepository: _gameRepository)
          .moveGameFolderCrossDrive(
              gameId: null, oldPath: oldPath, newPath: newPath);
    }
    if (updated.isCleared && updated.clearedBackupPath == oldPath) {
      await _gameRepository.updateClearedStatus(updated.id!, true,
          clearedBackupPath: newPath);
    }
    final file = await GameDataPaths.existingMetadataFile(newPath);
    if (backupRecord == null && await file.exists()) {
      final metadata =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      metadata.addAll({
        'title': updated.title,
        'custom_title': updated.customTitle,
        'scraped_title': updated.scrapedTitle
      });
      final temporary = File('${file.path}.rename.tmp');
      await temporary.writeAsString(jsonEncode(metadata), flush: true);
      await temporary.rename(file.path);
    }
  }

  /// 重命名单个游戏文件夹
  Future<String?> renameGameFolder(Game game) async {
    final newName = await buildNewFolderName(game);
    if (newName == null) {
      AppLogger.instance.info('FolderRename',
          '[FolderRename] Cannot build name for game: ${game.title}');
      return null;
    }

    final oldPath = game.path;
    validateFolderName(newName);
    final parentDir = path.dirname(oldPath);
    final newPath = path.join(parentDir, newName);

    if (oldPath == newPath) {
      AppLogger.instance.info(
          'FolderRename', '[FolderRename] Already correctly named: $oldPath');
      return null;
    }

    if (await Directory(newPath).exists()) {
      AppLogger.instance.info(
          'FolderRename', '[FolderRename] Target already exists: $newPath');
      throw const FolderMoveException('目标文件夹已存在，请调整名称后重试');
    }

    AppLogger.instance
        .info('FolderRename', '[FolderRename] Renaming: $oldPath -> $newPath');

    try {
      await GameMoveService(gameRepository: _gameRepository)
          .moveGameFolderCrossDrive(
        gameId: game.id!,
        oldPath: oldPath,
        newPath: newPath,
      );
      AppLogger.instance
          .info('FolderRename', '[FolderRename] Success: $newPath');
      return newPath;
    } catch (e, stackTrace) {
      AppLogger.instance
          .error('FolderRename', '[FolderRename] Failed: $e', e, stackTrace);
      rethrow;
    }
  }

  /// 计算可以重命名的游戏数量（预览）
  Future<int> countRenamableGames() async {
    final games = await _gameRepository.getAllGames();
    int count = 0;

    for (final game in games) {
      final newName = await buildNewFolderName(game);
      if (newName == null) continue;

      final oldPath = game.path;
      final parentDir = path.dirname(oldPath);
      final newPath = path.join(parentDir, newName);

      if (oldPath == newPath) continue;
      if (await Directory(newPath).exists()) continue;

      count++;
    }

    return count;
  }

  /// 批量重命名所有游戏文件夹
  Future<int> renameAllGameFolders() async {
    final games = await _gameRepository.getAllGames();
    int renamed = 0;

    const batchSize = 10;
    for (var i = 0; i < games.length; i += batchSize) {
      final batch = games.skip(i).take(batchSize).toList();
      final results = await Future.wait(
        batch.map((game) async {
          if (game.id == null) return false;
          try {
            final result = await renameGameFolder(game);
            return result != null;
          } catch (_) {
            return false;
          }
        }),
      );
      renamed += results.where((r) => r).length;
    }

    AppLogger.instance.info('FolderRename',
        '[FolderRename] Renamed $renamed/${games.length} games');
    return renamed;
  }
}
