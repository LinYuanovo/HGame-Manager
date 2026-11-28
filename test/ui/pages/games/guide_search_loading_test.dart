import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/services/fan2d_service.dart';
import 'package:hgame_manager/core/services/pilipili_service.dart';
import 'package:hgame_manager/ui/pages/games/guide_search_dialog.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';
import 'package:hgame_manager/ui/widgets/app_dropdown.dart';

void main() {
  Future<void> openSearch(WidgetTester tester, _DelayedGuides service,
      {ValueChanged<String?>? onResult, _DelayedArticles? articles}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        fan2dServiceProvider.overrideWithValue(service),
        pilipiliServiceProvider
            .overrideWithValue(articles ?? _DelayedArticles()),
      ],
      child: MaterialApp(
        home: Scaffold(body: Builder(builder: (context) {
          return TextButton(
            onPressed: () async {
              final result = await showAppDialog<String>(
                context: context,
                builder: (_) => GuideSearchDialog(
                  game: Game(path: 'sample'),
                  initialKeyword: '攻略',
                ),
              );
              onResult?.call(result);
            },
            child: const Text('打开攻略'),
          );
        })),
      ),
    ));
    await tester.tap(find.text('打开攻略'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('pilipili'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2DFan').last);
    await tester.pumpAndSettle();
  }

  testWidgets('未提交与编辑草稿不冒充结果，空结果保留已提交词', (tester) async {
    final service = _DelayedGuides();
    await openSearch(tester, service);
    expect(find.text('输入关键词并选择来源后搜索'), findsOneWidget);
    expect(find.text('无搜索结果'), findsNothing);
    expect(service.searchCalls, 0);

    await tester.enterText(find.byType(TextField), '编辑草稿');
    await tester.pump();
    expect(find.text('输入关键词并选择来源后搜索'), findsOneWidget);
    expect(service.searchCalls, 0);
    await tester.tap(find.text('搜索'));
    expect(service.keywords, ['编辑草稿']);
    service.searchResults.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('无搜索结果'), findsOneWidget);
    expect(find.textContaining('编辑草稿'), findsWidgets);
    expect(find.textContaining('2DFan'), findsWidgets);
  });

  testWidgets('搜索失败保留词与来源并显示重试，原始异常不进入界面', (tester) async {
    final service = _DelayedGuides();
    await openSearch(tester, service);
    await tester.tap(find.text('搜索'));
    service.searchResults.completeError(StateError('内部地址与凭据'));
    await tester.pumpAndSettle();
    expect(find.text('搜索失败，请检查网络或稍后重试。'), findsOneWidget);
    expect(find.textContaining('内部地址与凭据'), findsNothing);
    expect(find.text('重试'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(
        tester
            .widget<AppDropdown<GuideSource>>(
                find.byType(AppDropdown<GuideSource>))
            .value,
        GuideSource.fan2d);

    service.searchResults = Completer<List<Fan2dGuideResult>>();
    await tester.tap(find.text('重试'));
    expect(service.keywords, ['攻略', '攻略']);
    service.searchResults.complete([
      Fan2dGuideResult(title: '重试结果', guideUrl: 'https://example.invalid/retry')
    ]);
    await tester.pumpAndSettle();
    expect(find.text('重试结果'), findsOneWidget);
    expect(find.text('搜索失败，请检查网络或稍后重试。'), findsNothing);
  });

  testWidgets('失败后的重试使用原提交词，编辑草稿不改变上下文', (tester) async {
    final service = _DelayedGuides();
    await openSearch(tester, service);
    await tester.tap(find.text('搜索'));
    service.searchResults.completeError(StateError('失败'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '未提交的新草稿');
    await tester.pump();
    service.searchResults = Completer<List<Fan2dGuideResult>>();
    await tester.tap(find.text('重试'));
    expect(service.keywords, ['攻略', '攻略']);
    service.searchResults.complete([]);
    await tester.pumpAndSettle();
    expect(find.textContaining('已提交：攻略'), findsOneWidget);
  });

  testWidgets('旧词迟到响应不错贴到新提交，编辑文本不触发请求', (tester) async {
    final service = _DelayedGuides();
    final articles = _DelayedArticles();
    await openSearch(tester, service, articles: articles);
    await tester.tap(find.text('搜索'));
    final stale = service.searchResults;
    service.searchResults = Completer<List<Fan2dGuideResult>>();
    await tester.enterText(find.byType(TextField), '新提交词');
    await tester.pump();
    expect(service.searchCalls, 1);
    final source = tester.widget<AppDropdown<GuideSource>>(
        find.byType(AppDropdown<GuideSource>));
    expect(source.value, GuideSource.fan2d);
    await tester.tap(find.byType(AppDropdown<GuideSource>));
    await tester.pump();
    await tester.pump(AppMotion.medium);
    await tester.tap(find.text('pilipili').last);
    await tester.pump();
    await tester.pump(AppMotion.fast);
    await tester.pump();
    expect(
        tester
            .widget<AppDropdown<GuideSource>>(
                find.byType(AppDropdown<GuideSource>))
            .value,
        GuideSource.pilipili);
    await tester.tap(find.text('搜索'));
    expect(articles.keywords, ['新提交词']);
    stale.complete([
      Fan2dGuideResult(
          title: '旧词迟到结果', guideUrl: 'https://example.invalid/stale')
    ]);
    await tester.pump();
    expect(find.text('旧词迟到结果'), findsNothing);
    expect(find.byType(AppSkeleton), findsOneWidget);
    articles.results.complete([
      PilipiliSearchResult(
          title: '新来源结果', articleId: 1, author: '', viewCount: 0, summary: '')
    ]);
    await tester.pumpAndSettle();
    expect(find.text('新来源结果'), findsOneWidget);
    expect(find.text('旧词迟到结果'), findsNothing);
  });

  testWidgets('同一来源改词后，旧响应不显示为新词结果', (tester) async {
    final service = _DelayedGuides();
    await openSearch(tester, service);
    await tester.tap(find.text('搜索'));
    final stale = service.searchResults;
    stale.complete([
      Fan2dGuideResult(title: '旧词结果', guideUrl: 'https://example.invalid/stale')
    ]);
    await tester.pumpAndSettle();
    expect(find.text('旧词结果'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '第二提交词');
    await tester.pump();
    expect(find.text('旧词结果'), findsOneWidget);
    service.searchResults = Completer<List<Fan2dGuideResult>>();
    await tester.tap(find.text('搜索'));
    expect(service.keywords, ['攻略', '第二提交词']);
    service.searchResults.complete([]);
    await tester.pumpAndSettle();
    expect(find.text('旧词结果'), findsNothing);
    expect(find.textContaining('第二提交词'), findsWidgets);
  });

  testWidgets('攻略搜索等待时回车不重复请求，来源保持当前请求一致', (tester) async {
    final service = _DelayedGuides();
    await openSearch(tester, service);
    await tester.showKeyboard(find.byType(TextField));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.showKeyboard(find.byType(TextField));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(service.searchCalls, 1);
    expect(find.byType(TextField).hitTestable(), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isFalse);
    expect(
        tester
            .widget<AppDropdown<GuideSource>>(
                find.byType(AppDropdown<GuideSource>))
            .onChanged,
        isNotNull);
    service.searchResults.complete([]);
    await tester.pumpAndSettle();
    expect(find.byType(AppSkeleton), findsNothing);
    expect(find.text('无搜索结果'), findsOneWidget);
  });

  testWidgets('攻略正文获取保持结果并显示忙碌，失败后可重试并只返回一次', (tester) async {
    final service = _DelayedGuides();
    final returned = <String?>[];
    await openSearch(tester, service, onResult: returned.add);
    await tester.tap(find.text('搜索'));
    service.searchResults.complete([
      Fan2dGuideResult(
          title: '示例攻略', guideUrl: 'https://example.invalid/guide'),
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('示例攻略'));
    await tester.pump();
    expect(find.text('正在获取攻略及图片…'), findsOneWidget);
    expect(find.text('示例攻略'), findsOneWidget);
    await tester.tap(find.text('示例攻略'));
    await tester.pump();
    expect(service.contentCalls, 1);
    service.content.completeError(StateError('内容请求失败'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('正在获取攻略及图片…'), findsNothing);
    expect(find.text('示例攻略'), findsOneWidget);
    service.content = Completer<Fan2dGuideScrapeResult>();
    await tester.tap(find.text('示例攻略'));
    service.content.complete(Fan2dGuideScrapeResult(content: '攻略正文'));
    await tester.pumpAndSettle();
    expect(service.contentCalls, 2);
    expect(returned, ['攻略正文']);
    expect(find.text('打开攻略'), findsOneWidget);
  });

  testWidgets('关闭攻略窗口时到达的结果不再弹出选择窗口', (tester) async {
    final service = _DelayedGuides();
    final returned = <String?>[];
    await openSearch(tester, service, onResult: returned.add);
    await tester.tap(find.text('搜索'));
    service.searchResults.complete([
      Fan2dGuideResult(
          title: '示例攻略', guideUrl: 'https://example.invalid/guide'),
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('示例攻略'));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    service.content.complete(Fan2dGuideScrapeResult(walkthroughs: [
      Fan2dWalkthrough(title: '攻略一', url: 'https://example.invalid/one'),
      Fan2dWalkthrough(title: '攻略二', url: 'https://example.invalid/two'),
    ]));
    await tester.pumpAndSettle();
    expect(returned, [null]);
    expect(find.text('选择攻略'), findsNothing);
    expect(find.text('打开攻略'), findsOneWidget);
  });

  testWidgets('改选另一条攻略时迟到的正文不覆盖当前选择', (tester) async {
    final service = _DelayedGuides();
    final returned = <String?>[];
    await openSearch(tester, service, onResult: returned.add);
    await tester.tap(find.text('搜索'));
    service.searchResults.complete([
      Fan2dGuideResult(title: '攻略甲', guideUrl: 'https://example.invalid/one'),
      Fan2dGuideResult(title: '攻略乙', guideUrl: 'https://example.invalid/two'),
    ]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('攻略甲'));
    await tester.pump();
    final earlier = service.content;
    service.content = Completer<Fan2dGuideScrapeResult>();
    await tester.tap(find.text('攻略乙'));
    await tester.pump();
    expect(service.contentCalls, 2);
    earlier.complete(Fan2dGuideScrapeResult(content: '甲正文'));
    await tester.pump();
    expect(returned, isEmpty);
    service.content.complete(Fan2dGuideScrapeResult(content: '乙正文'));
    await tester.pumpAndSettle();
    expect(returned, ['乙正文']);
  });
}

class _DelayedGuides extends Fake implements Fan2dService {
  var searchResults = Completer<List<Fan2dGuideResult>>();
  var content = Completer<Fan2dGuideScrapeResult>();
  var searchCalls = 0;
  var contentCalls = 0;
  final keywords = <String>[];

  @override
  Future<List<Fan2dGuideResult>> searchGuides(String keyword) {
    searchCalls++;
    keywords.add(keyword);
    return searchResults.future;
  }

  @override
  Future<Fan2dGuideScrapeResult> scrapeGuideContent(String url) {
    contentCalls++;
    return content.future;
  }
}

class _DelayedArticles extends Fake implements PilipiliService {
  final results = Completer<List<PilipiliSearchResult>>();
  final keywords = <String>[];

  @override
  Future<List<PilipiliSearchResult>> searchArticles(String keyword,
      {int page = 1}) {
    keywords.add(keyword);
    return results.future;
  }
}
