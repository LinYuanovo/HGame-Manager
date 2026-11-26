import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/scrape_review_item.dart';
import '../utils/app_settings.dart';
import 'providers.dart';

final scrapeReviewEnabledProvider = Provider<bool>((ref) =>
    ref
        .watch(sharedPreferencesProvider)
        .getBool(AppSettings.scrapeReviewEnabledKey) ??
    true);

/// 只在当前应用运行期间记住提示是否展示。
class ScrapeReviewSession {
  bool _hintShown = false;

  bool takeSettingsHint() {
    if (_hintShown) return false;
    _hintShown = true;
    return true;
  }
}

final scrapeReviewSessionProvider = Provider((ref) => ScrapeReviewSession());

/// 本次运行内保留候选，关闭表单或切换页面后可继续确认。
final scrapeReviewItemsProvider =
    StateProvider<List<ScrapeReviewItem>>((ref) => []);
