import '../../scraper/parse_utils.dart';
import 'models.dart';
import '../services/scrape_apply_service.dart';

enum ScrapeReviewDecision { pending, keep, discard }

/// 抓取只产生候选资料，用户确认后才应用到游戏。
class ScrapeReviewItem {
  final Game originalGame;
  final ScrapeMode mode;
  Game game;
  GameInfo? candidate;
  String? fetchError;
  ScrapeReviewDecision decision = ScrapeReviewDecision.pending;
  bool applied = false;
  String? applyError;
  String? moveError;
  bool recoveryRequired = false;
  String? customTitle;
  bool titleEdited = false;
  bool wasPresented = false;
  final List<String> notices = [];

  ScrapeReviewItem({
    required this.game,
    this.candidate,
    this.fetchError,
    this.mode = ScrapeMode.scraperCenter,
  })  : originalGame = game,
        customTitle = game.customTitle;

  String get suggestedTitle => ScrapeApplyService.stripVersionFromTitle(
      candidate?.title ?? '', candidate?.version);

  String get displayTitle => customTitle ?? suggestedTitle;

  void editTitle(String value) {
    customTitle = value;
    titleEdited = true;
  }

  void restoreTitle() {
    customTitle = null;
    titleEdited = true;
  }

  bool get hasCandidate => candidate?.title?.trim().isNotEmpty == true;
  bool get canKeep => hasCandidate && displayTitle.trim().isNotEmpty;

  String get status {
    if (recoveryRequired) return '需要恢复';
    if (applied) return '已保存';
    if (applyError != null) return '保存失败';
    if (decision == ScrapeReviewDecision.discard) return '已放弃';
    if (!hasCandidate) return '抓取失败';
    if (!canKeep) return '名称待填写';
    if (decision == ScrapeReviewDecision.keep) return '待保存';
    return '待确认';
  }
}
