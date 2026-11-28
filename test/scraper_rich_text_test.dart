import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/dom.dart' show Document;
import 'package:html/parser.dart' as html_parser;
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/scraped_image_reference_rewriter.dart';
import 'package:hgame_manager/scraper/html_parser.dart';
import 'package:hgame_manager/scraper/parse_utils.dart';
import 'package:hgame_manager/scraper/rich_text_extractor.dart';
import 'package:hgame_manager/scraper/site_parsers.dart';
import 'package:hgame_manager/scraper/xpath_evaluator.dart';
import 'package:hgame_manager/core/services/vikacg_service.dart';
import 'package:path/path.dart' as path;

void main() {
  test('606864 旧版正文（external 加密跳转）保留属性与六张图，下载链接丢弃', () async {
    final info = await _parseSample('test/fixtures/vikacg_606864.html',
        VikAcgParser(), 'https://www.vikacg.cc/p/606864');
    for (final text in [
      '塩糖俵',
      '2026年06月19日',
      'R18',
      '鼠标滚轮',
      'whl_packages10',
    ]) {
      expect(info.description, contains(text));
      expect(info.descriptionHtml, contains(text));
    }
    expect(info.unzipCode, '1040');
    expect(info.screenshots, hasLength(6));
    expect(info.description, contains('[图片:https://'));
    // 该 fixture 来自 API 识别前的旧版页面，下载链接全部是 /external
    // 加密跳转（无法解密），按现行规则直接丢弃，不进下载地址与正文
    expect(info.downloads.where((link) => link.url.isNotEmpty), isEmpty);
    expect(info.description, isNot(contains('网页链接(')));
  });

  group('非 Steam/DLsite 图文混排刮削', () {
    test('三个论坛解析器共享标题标签与版本拆分语义', () {
      const title = '【ADV/中文】Sample game v1.2 [试玩]';
      final cases = <(SiteParser, Document, String)>[
        (
          AcgYingParser(),
          html_parser.parse('<h3 class="post-title">$title</h3>'),
          'https://acgyyg.example/post/1',
        ),
        (
          FeiXueAcgParser(),
          html_parser.parse('<span id="thread_subject">$title</span>'),
          'https://feixueacg.example/thread/1',
        ),
        (
          VikAcgParser(),
          html_parser
              .parse('<meta property="og:title" content="$title - VikACG">'),
          'https://vikacg.example/post/1',
        ),
      ];

      for (final (parser, document, url) in cases) {
        final info = parser.parseGameInfo(document, url)!;
        final legacy = parser.parse(document, url);
        expect(info.title, 'Sample game');
        expect(info.version, 'V1.2');
        expect(info.tags, ['ADV', '中文']);
        expect(info.category, 'ADV');
        expect(legacy.title, info.title);
        expect(legacy.version, info.version);
        expect(legacy.tags, info.tags);
        expect(legacy.series, info.category);
      }
    });

    test('新旧模型共同字段往返并保留结构下载密码与解压码', () {
      const url = 'https://acgyyg.example/post/shared-fields';
      final parser = AcgYingParser();
      final document = html_parser.parse('''
        <h3 class="post-title">【ADV/中文】Sample game v1.2</h3>
        <div class="post-content">
          <p>游戏介绍：</p><p>Sample introduction.</p>
          <p>游戏特点：</p><p>Feature one<br>Feature two</p>
          <p>更新内容：</p><p>Sample changelog.</p>
          <p>链接：</p><p>备用：https://pan.baidu.com/s/shared 提取码: abc123</p>
          <p>解压码: zip123</p>
          <img src="https://cdn.example.test/wp-content/uploads/screenshot.png">
        </div>
      ''');

      final info = parser.parseGameInfo(document, url)!;
      final legacy = parser.parse(document, url);
      expect(legacy.title, info.title);
      expect(legacy.version, info.version);
      expect(legacy.tags, info.tags);
      expect(legacy.series, info.category);
      expect(legacy.intro, info.description);
      expect(legacy.features, info.features.join('\n'));
      expect(legacy.changelog, info.changelog);
      expect(legacy.imageUrls, info.screenshots);
      expect(legacy.downloadUrl, info.downloadUrl);

      final restored = legacy.toGameInfo();
      expect(restored.title, info.title);
      expect(restored.version, info.version);
      expect(restored.tags, info.tags);
      expect(restored.category, info.category);
      expect(restored.features.join('\n'), info.features.join('\n'));
      expect(restored.changelog, info.changelog);
      expect(restored.screenshots, info.screenshots);
      expect(restored.downloads, hasLength(1));
      expect(restored.downloads.single.url, 'https://pan.baidu.com/s/shared');
      expect(restored.downloads.single.password, 'abc123');
      expect(restored.downloads.single.unzipCode, 'zip123');

      final unzipOnly =
          GameMetadata(downloadUrl: '解压码: standalone').toGameInfo();
      expect(unzipOnly.downloads, hasLength(1));
      expect(unzipOnly.downloads.single.url, isEmpty);
      expect(unzipOnly.downloads.single.unzipCode, 'standalone');
    });

    test('飞雪投影保留旧模型中的平台标签和类型系列', () {
      const url = 'https://feixueacg.example/thread/legacy-fields';
      final parser = FeiXueAcgParser();
      final document = html_parser.parse('''
        <div class="typeoption"><table>
          <tr><th>游玩平台</th><td>Windows</td></tr>
          <tr><th>游戏类型</th><td>SLG</td></tr>
        </table></div>
        <table><tr><td class="t_f"><p>论坛正文示例。</p></td></tr></table>
      ''');

      final info = parser.parseGameInfo(document, url)!;
      final legacy = parser.parse(document, url);
      expect(info.platforms, ['Windows']);
      expect(info.tags, containsAll(['Windows', 'SLG']));
      expect(info.category, 'SLG');
      expect(legacy.tags, containsAll(['Windows', 'SLG']));
      expect(legacy.series, 'SLG');
    });

    test('标题缺失时三个论坛解析器仍返回有用部分资料', () {
      final cases = <(SiteParser, String, String)>[
        (
          AcgYingParser(),
          '<div class="post-content"><p>Partial introduction for the first forum.</p>'
              '<img src="/wp-content/uploads/partial.png"></div>',
          'https://acgyyg.example/post/partial',
        ),
        (
          FeiXueAcgParser(),
          '<table><tr><td class="t_f"><p>Partial introduction for the second forum.</p>'
              '<img src="/images/partial.png"></td></tr></table>',
          'https://feixueacg.example/thread/partial',
        ),
        (
          VikAcgParser(),
          '<article class="prose"><p>Partial introduction for the third forum.</p>'
              '<img src="https://cdn.example.test/partial.png"></article>',
          'https://vikacg.example/post/partial',
        ),
      ];

      for (final (parser, html, url) in cases) {
        final document = html_parser.parse(html);
        final info = parser.parseGameInfo(document, url)!;
        final legacy = parser.parse(document, url);
        expect(info.title, isNull);
        expect(info.description, contains('Partial introduction'));
        expect(legacy.title, isNull);
        expect(legacy.intro, info.description);
        expect(legacy.imageUrls, info.screenshots);
      }
    });

    test('未知站点的 legacy scrape 仍使用 Generic 解析器', () async {
      final temporary =
          await Directory.systemTemp.createTemp('hgm_generic_scrape_');
      AppSettings.invalidateCache();
      try {
        await AppSettings.loadFromFileForTest(
            '${temporary.path}${Platform.pathSeparator}settings.json');
        final metadata = HtmlScraper().scrape('''
          <html><head>
            <title>Generic sample</title>
            <meta name="description" content="Generic description">
          </head><body><img src="https://cdn.example.test/generic.png"></body></html>
        ''', 'https://unknown.example.test/post/1');

        expect(metadata, isNotNull);
        expect(metadata!.title, 'Generic sample');
        expect(metadata.intro, 'Generic description');
        expect(metadata.imageUrls, ['https://cdn.example.test/generic.png']);
      } finally {
        AppSettings.invalidateCache();
        final resolved = path.normalize(path.absolute(temporary.path));
        if (!path.isWithin(
                path.normalize(path.absolute(Directory.systemTemp.path)),
                resolved) ||
            !path.basename(resolved).startsWith('hgm_generic_scrape_')) {
          throw StateError('临时目录超出测试范围');
        }
        await temporary.delete(recursive: true);
      }
    });

    test('维咔 API 真实响应解析出完整正文、直链、解压码和标签', () {
      final raw =
          File('test/fixtures/vikacg_606864_api.json').readAsStringSync();
      final info = VikAcgService().parseApiResponse(
        jsonDecode(raw) as Map<String, dynamic>,
        'https://www.vikacg.cc/p/606864',
      );

      expect(info, isNotNull);
      expect(info!.title, contains('射幸電車'));
      for (final text in ['塩糖俵', '2026年06月19日', '鼠标滚轮', '备用']) {
        expect(info.description, contains(text));
      }
      expect(info.unzipCode, '1040');
      expect(info.screenshots, hasLength(6));
      expect(info.screenshots.first, contains('p0.picjs.xyz'));
      expect(info.tags, containsAll(['3D', 'SLG']));
      final directLinks =
          info.downloads.where((link) => link.url.isNotEmpty).toList();
      expect(directLinks, hasLength(6));
      expect(
        directLinks.map((link) => link.url),
        containsAll([
          contains('pan.xunlei.com'),
          contains('pan.baidu.com'),
          contains('mypikpak.com'),
        ]),
      );
      expect(
        directLinks
            .firstWhere((link) => link.url.contains('VOxWnsu28r5fSqLlZTPVteM'))
            .password,
        'zqgj',
      );
    });

    test('ACG 简介保留正文图文结构', () {
      const url = 'https://example.test/post/1';
      final document = html_parser.parse('''
        <html><body>
          <h3 class="post-title">Sample post</h3>
          <div class="post-content">
            <p>Sample introduction text.</p>
            <p>Another body paragraph.</p>
            <img src="/wp-content/uploads/figure.png">
          </div>
        </body></html>
      ''');
      final info = AcgYingParser().parseGameInfo(document, url)!;

      _expectRichDescription(info, containsText: 'Sample introduction text.');
      expect(info.descriptionHtml, contains('Another body paragraph.'));
      expect(info.descriptionHtml,
          contains('https://example.test/wp-content/uploads/figure.png'));
    });

    test('飞雪无简介标题时保留首楼文本与图片', () {
      const url = 'https://example.test/thread/1';
      final document = html_parser.parse('''
        <html><body>
          <span id="thread_subject">Sample forum thread</span>
          <table><tr><td class="t_f">
            <p>First floor body without a section heading.</p>
            <img src="/images/first-floor.png">
          </td></tr></table>
        </body></html>
      ''');
      final info = FeiXueAcgParser().parseGameInfo(document, url)!;

      _expectRichDescription(info, containsText: 'First floor body');
      expect(info.descriptionHtml,
          contains('https://example.test/images/first-floor.png'));
    });

    test('飞雪简介段保留正文后续图片', () {
      const url = 'https://example.test/thread/2';
      final document = html_parser.parse('''
        <html><body>
          <span id="thread_subject">Sample forum thread</span>
          <table><tr><td class="t_f">
            <p>游戏简介：</p>
            <p>Body starts at the introduction section.</p>
            <img src="/images/section-body.png">
          </td></tr></table>
        </body></html>
      ''');
      final info = FeiXueAcgParser().parseGameInfo(document, url)!;

      _expectRichDescription(info,
          containsText: 'Body starts at the introduction section.');
      expect(info.descriptionHtml,
          contains('https://example.test/images/section-body.png'));
    });

    test('维咔正文 HTML 优先于 meta 简介', () {
      const url = 'https://example.test/post/3';
      final document = html_parser.parse('''
        <html><head>
          <meta property="og:title" content="Sample post">
          <meta name="description" content="Metadata summary only.">
        </head><body>
          <article class="prose">
            <p>Rendered article body with full details.</p>
            <img class="render-arco-image" src="https://cdn.example.test/body.png">
          </article>
        </body></html>
      ''');
      final info = VikAcgParser().parseGameInfo(document, url)!;

      _expectRichDescription(info, containsText: 'Rendered article body');
      expect(info.description, isNot(contains('Metadata summary only.')));
      expect(info.descriptionHtml,
          contains('Rendered article body with full details.'));
      expect(info.screenshots, contains('https://cdn.example.test/body.png'));
    });

    test('维咔正文图片进入 HTML 与截图列表', () {
      const url = 'https://example.test/post/4';
      final document = html_parser.parse('''
        <html><head><meta property="og:title" content="Sample post"></head>
          <body><div class="article-content">
            <p>Sample body paragraph for image extraction.</p>
            <img src="https://cdn.example.test/figure-a.png">
            <img src="https://cdn.example.test/figure-b.png">
          </div></body>
        </html>
      ''');
      final info = VikAcgParser().parseGameInfo(document, url)!;

      _expectRichDescription(info, containsText: 'Sample body paragraph');
      expect(info.descriptionHtml,
          contains('https://cdn.example.test/figure-a.png'));
      expect(
          info.screenshots,
          containsAll([
            'https://cdn.example.test/figure-a.png',
            'https://cdn.example.test/figure-b.png',
          ]));
    });
    test('维咔 HTML 兜底保留完整属性、正文和下载链接', () {
      final document = html_parser.parse('''
        <html><head><meta property="og:title" content="秘密摸摸模拟器 - 维咔ACG"></head>
        <body><article>
          <p>迅雷：<a href="https://pan.xunlei.com/s/a">网页链接 (pan.xunlei.com)</a></p>
          <p>解压工具提取码：47x8</p>
          <p>解压码：1040</p>
          <p>社团名　塩糖俵</p><p>发售日　2026 年 06 月 19 日</p>
          <p>年龄指定　R18</p><p>作品形式　模拟</p>
          <p>分类　3D 作品 动画 触摸/抚摸</p>
          <p>动画风 3D 秘密摸摸模拟器！</p><p>对女孩子进行秘密的摸摸吧！</p>
        </article></body></html>
      ''');
      final info = VikAcgParser()
          .parseGameInfo(document, 'https://www.vikacg.cc/p/606864');

      expect(info, isNotNull);
      expect(info!.description, contains('社团名'));
      expect(info.description, contains('发售日'));
      expect(info.description, contains('对女孩子进行秘密的摸摸吧'));
      expect(info.descriptionHtml, contains('发售日'));
      expect(info.descriptionHtml, contains('对女孩子进行秘密的摸摸吧'));
      expect(info.downloadUrl, contains('https://pan.xunlei.com/s/a'));
      expect(info.unzipCode, '1040');
    });

    test('维咔 API 响应支持 data 嵌套和正文 HTML', () {
      final info = VikAcgService().parseApiResponse({
        'status': 'success',
        'data': {
          'id': 606864,
          'title': '秘密摸摸模拟器',
          'content': '<p>社团名　塩糖俵</p><p>发售日　2026 年 06 月 19 日</p>',
          'tags': ['3D 作品', '动画'],
        },
      }, 'https://www.vikacg.cc/p/606864');

      expect(info, isNotNull);
      expect(info!.description, contains('发售日'));
      expect(info.tags, contains('动画'));
    });

    test('自定义 XPath 描述按 DOM 顺序保留图文混排', () {
      final document = html_parser.parse('''
        <html>
          <body>
            <h1>[SLG/中文] 测试游戏 v1.0</h1>
            <article id="content">
              <p>游戏介绍：</p>
              <p>文本A<img data-src="/a.png">文本B</p>
              <p><img zoomfile="//cdn.example.com/b.jpg">文本C</p>
              <p>下载链接：</p>
              <p>https://pan.baidu.com/s/test 提取码: abcd</p>
            </article>
          </body>
        </html>
      ''');
      final parser = XpathParser('example.com', {
        'title': '//h1',
        'description': '//article[@id="content"]',
      });

      final info = parser.parseGameInfo(document, 'https://example.com/post/1');

      expect(info, isNotNull);
      _expectRichDescription(info!, containsText: '文本A');
      expect(info.description, contains('[图片:https://example.com/a.png]'));
      expect(info.description, contains('[图片:https://cdn.example.com/b.jpg]'));
      expect(
          info.description!.indexOf('文本A'),
          lessThan(
              info.description!.indexOf('[图片:https://example.com/a.png]')));
      expect(info.description!.indexOf('[图片:https://example.com/a.png]'),
          lessThan(info.description!.indexOf('文本B')));
      expect(info.descriptionHtml,
          contains('<img src="https://example.com/a.png">'));
      expect(info.descriptionHtml,
          contains('<img src="https://cdn.example.com/b.jpg">'));
      expect(info.descriptionHtml, isNot(contains('下载链接')));
      expect(info.downloadUrl, isEmpty);
    });

    test('自定义 XPath 未配置下载区域时不从内容 XPath 自动提取下载链接和解压码', () {
      final document = html_parser.parse('''
        <html>
          <body>
            <h1>[SLG/中文] 下载兜底测试 v1.0</h1>
            <article id="content">
              <p>游戏介绍：</p>
              <p>正文内容</p>
              <p>下载链接：</p>
              <p>https://pan.baidu.com/s/fallback 提取码: efgh</p>
              <p>解压码：zip123</p>
            </article>
          </body>
        </html>
      ''');
      final parser = XpathParser('example.com', {
        'title': '//h1',
        'description': '//article[@id="content"]',
      });

      final info = parser.parseGameInfo(document, 'https://example.com/post/1');

      expect(info, isNotNull);
      expect(info!.description, contains('正文内容'));
      expect(info.description, isNot(contains('下载链接')));
      expect(info.downloadUrl, isEmpty);
    });

    test('自定义 XPath 标签忽略命中的整块区域文本', () {
      final document = html_parser.parse('''
        <html>
          <body>
            <h1>[SLG/中文] 标签测试 v1.0</h1>
            <article id="content"><p>游戏介绍：</p><p>正文内容</p></article>
            <div id="tags">
              标签：
              <a>RPG</a>
              <a>动态CG</a>
              <a>中文</a>
            </div>
          </body>
        </html>
      ''');
      final parser = XpathParser('example.com', {
        'title': '//h1',
        'description': '//article[@id="content"]',
        'tags': '//div[@id="tags"]',
      });

      final info = parser.parseGameInfo(document, 'https://example.com/post/1');

      expect(info, isNotNull);
      expect(info!.tags, containsAll(['SLG', '中文']));
      expect(info.tags, contains('RPG'));
      expect(info.tags, contains('动态CG'));
      expect(info.tags.any((tag) => tag.length > 40), isFalse);
    });

    test('图片引用映射支持 HTML 转义后的 URL', () {
      const remote = 'https://img.example.com/a.jpg?x=1&y=2';
      const local = r'C:\Games\Test\HGMDatas\images\1.jpg';
      const html =
          '<p><img src="https://img.example.com/a.jpg?x=1&amp;y=2"></p>';

      final rewritten = ScrapedImageReferenceRewriter.replaceHtmlImages(
        html,
        {remote: local},
      );

      expect(rewritten, contains(local));
      expect(rewritten, isNot(contains('img.example.com')));
    });

    test('自定义 XPath 精确命中描述时保留富文本和图片', () {
      final document = html_parser.parse('''
        <html>
          <body>
            <h1>[SLG/中文] 下标偏移测试 v1.0</h1>
            <article id="content">
              <p>游戏介绍：</p>
              <p>正文<img src="/fallback.png">后续文本</p>
            </article>
          </body>
        </html>
      ''');
      final parser = XpathParser('example.com', {
        'title': '//h1',
        'description': '//article',
      });

      final info = parser.parseGameInfo(document, 'https://example.com/post/1');

      expect(info, isNotNull);
      expect(
          info!.description, contains('[图片:https://example.com/fallback.png]'));
      expect(info.descriptionHtml,
          contains('<img src="https://example.com/fallback.png">'));
      expect(info.screenshots, contains('https://example.com/fallback.png'));
    });

    test('XPath 图片属性查询使用准确位置与属性条件', () {
      final document = html_parser.parse('''
        <html>
          <body>
            <div class="content"><img src="https://cdn.example.com/a.jpg"></div>
          </body>
        </html>
      ''');

      final images = XPathEvaluator.queryAllAttributesWithFallback(
          document, '//div[@class="content"]//img/@src');

      expect(images, ['https://cdn.example.com/a.jpg']);
    });

    test('富文本提取保留游戏介绍前正文并跳过顶部网盘噪音', () {
      final document = html_parser.parse('''
        <html>
          <body>
            <article id="content">
              <p>通过网盘分享的文件：cv4207282</p>
              <p>网页链接(pan.baidu.com)提取码: 8686<br>--来自百度网盘超级会员v2的分享</p>
              <p>前置文本<img src="/before.jpg"></p>
              <p>游戏介绍：</p>
              <p>正文A<br>正文B</p>
              <p>下载链接：</p>
              <p>https://pan.baidu.com/s/test 提取码: abcd</p>
            </article>
          </body>
        </html>
      ''');
      final rich = RichTextExtractor.extractDescription(
        document.querySelector('#content')!,
        'https://example.com/post/1',
      );

      expect(rich.plainText, contains('前置文本'));
      expect(rich.plainText, contains('[图片:https://example.com/before.jpg]'));
      expect(rich.plainText, contains('正文A'));
      expect(rich.plainText.indexOf('前置文本'),
          lessThan(rich.plainText.indexOf('正文A')));
      expect(rich.html, contains('<img src="https://example.com/before.jpg">'));
      expect(rich.html, isNot(contains('通过网盘分享')));
      expect(rich.html, isNot(contains('下载链接')));
      expect(rich.html, isNot(contains('提取码')));
    });
  });
}

Future<GameInfo> _parseSample(
  String filePath,
  SiteParser parser,
  String url,
) async {
  final html = await File(filePath).readAsString();
  final document = html_parser.parse(html);
  final info = parser.parseGameInfo(document, url);
  expect(info, isNotNull, reason: '$filePath 应该能解析出 GameInfo');
  return info!;
}

void _expectRichDescription(
  GameInfo info, {
  required String containsText,
}) {
  expect(info.description, isNotNull);
  expect(info.description, isNotEmpty);
  expect(info.description, contains(containsText));
  expect(info.descriptionHtml, isNotNull);
  expect(info.descriptionHtml, isNotEmpty);
  expect(info.screenshots, isNotEmpty);
  expect(info.screenshots.toSet().length, info.screenshots.length);
}
