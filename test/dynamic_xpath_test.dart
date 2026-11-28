import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:hgame_manager/core/utils/app_settings.dart';
import 'package:hgame_manager/core/utils/dynamic_page_detector.dart';
import 'package:hgame_manager/scraper/html_parser.dart';
import 'package:hgame_manager/scraper/xpath_evaluator.dart';

const _renderedPerfectlifeHtml = '''
<html>
  <body>
    <div id="app">
      <div class="app">
        <main id="main-content">
          <div class="container">
            <div class="post-detail-page">
              <div class="post-layout">
                <article class="post-main">
                  <h1 id="post-title" class="article-title">
                    Sample release v1.0.5.1 / alternate title
                  </h1>
                </article>
              </div>
            </div>
          </div>
        </main>
      </div>
    </div>
  </body>
</html>
''';

const _applicationShellHtml = '''
<html>
  <body>
    <div id="app"><div class="app"><main id="main-content"></main></div></div>
  </body>
</html>
''';

void main() {
  group('动态站点 XPath 解析', () {
    test('HTTP 200 前端应用壳会触发浏览器兜底判断', () {
      expect(looksLikeClientRenderedPage(_applicationShellHtml), isTrue);
    });

    test('已包含真实标题的静态 HTML 不会无条件触发浏览器', () {
      expect(looksLikeClientRenderedPage(_renderedPerfectlifeHtml), isFalse);
    });

    test('渲染后的 perfectlife 结构支持绝对路径、属性查询和标题提取', () {
      final document = html_parser.parse(_renderedPerfectlifeHtml);

      expect(
        XPathEvaluator.queryText(
          document,
          '/html/body/div[1]/div/main/div/div/div/article/h1',
        ),
        'Sample release v1.0.5.1 / alternate title',
      );
      expect(
        XPathEvaluator.queryText(document, '//*[@id="post-title"]'),
        'Sample release v1.0.5.1 / alternate title',
      );
      expect(
        XPathEvaluator.queryText(document, '//h1[@id="post-title"]'),
        'Sample release v1.0.5.1 / alternate title',
      );
    });

    test('浏览器返回 HTML 后可继续使用 XpathParser 解析', () {
      final parser = XpathParser('perfectlife.cc', {
        'title': '/html/body/div[1]/div/main/div/div/div/article/h1',
      });
      final info = parser.parseGameInfo(
        html_parser.parse(_renderedPerfectlifeHtml),
        'https://perfectlife.cc/posts/9305',
      );

      // 解析器会从标题中提取版本号并分离存储（与其他站点解析器行为一致）
      expect(info?.title, 'Sample release / alternate title');
      expect(info?.version, 'V1.0.5.1');
    });

    test('contains() 条件会排除前置的不同 class 元素', () {
      final document = html_parser.parse('''
        <html><body>
          <h1 class="banner">Banner title</h1>
          <h1 class="article-title">Article title</h1>
        </body></html>
      ''');

      expect(
        XPathEvaluator.queryText(
          document,
          '//h1[contains(@class, "article-title")]',
        ),
        'Article title',
      );
    });

    test('文本字段读取所选属性，缺失属性时继续找下一项', () {
      final document = html_parser.parse('''<html><head>
        <meta name="title"><meta name="title" content="Example title">
        <meta name="summary" content="Example description">
        </head><body><a data-tag="Puzzle">Other text</a></body></html>''');
      final parser = XpathParser('sample.test', {
        'title': '//meta[@name="title"]/@content',
        'description': '//meta[@name="summary"]/@content',
        'tags': '//a/@data-tag',
      });
      final game = parser.parseGameInfo(document, 'https://sample.test/item');
      expect(game?.title, 'Example title');
      expect(game?.description, 'Example description');
      expect(game?.tags, contains('Puzzle'));
      expect(game?.tags, isNot(contains('Other text')));
    });

    test('显式 text() 仅读取直接文本，元素选择仍保留后代正文', () {
      final document = html_parser.parse('<h1>First<b>Nested</b>Last</h1>');
      expect(XPathEvaluator.queryText(document, '//h1/text()'), 'First');
      expect(XPathEvaluator.queryAllTexts(document, '//h1/text()'),
          ['First', 'Last']);
      expect(XPathEvaluator.queryText(document, '//h1'), 'FirstNestedLast');
    });

    test('位置谓词在每个父节点组内计算', () {
      final document = html_parser.parse('''
        <html><body>
          <main>
            <div><h1>First group first</h1><h1>First group second</h1></div>
            <div><h1>Second group first</h1><h1>Second group second</h1></div>
          </main>
        </body></html>
      ''');

      expect(
        XPathEvaluator.queryAllTexts(document, '//div/h1[2]'),
        ['First group second', 'Second group second'],
      );
      expect(
        XPathEvaluator.queryText(document, '//main/div[2]/h1[1]'),
        'Second group first',
      );
    });

    test('后代结果按文档顺序去重并覆盖重叠祖先', () {
      final document = html_parser.parse('''
        <html><body>
          <section id="outer">
            <h1>Outer first</h1>
            <section id="inner"><div><h1>Nested</h1></div></section>
            <h1>Outer last</h1>
          </section>
          <section id="other"><div><h1>Other branch</h1></div></section>
        </body></html>
      ''');

      expect(
        XPathEvaluator.queryAllTexts(document, '//section//h1'),
        ['Outer first', 'Nested', 'Outer last', 'Other branch'],
      );
    });

    test('属性值中的引号和斜杠保留为字面值', () {
      final document = html_parser.parse('''
        <html><body>
          <a data-path="folder/with&quot;quote/item">Matched link</a>
          <a data-path="folder/other/item">Other link</a>
        </body></html>
      ''');
      expect(
        document.querySelector('a')?.attributes['data-path'],
        'folder/with"quote/item',
      );

      expect(
        XPathEvaluator.queryText(
          document,
          '''//a[@data-path='folder/with"quote/item']''',
        ),
        'Matched link',
      );
    });

    test('未知和不完整语法返回可读诊断', () {
      final document =
          html_parser.parse('<html><body><h1>Title</h1></body></html>');

      expect(
        () => XPathEvaluator.query(document, '//h1[starts-with(@class, "x")]'),
        throwsA(
          isA<XPathSyntaxException>().having(
            (error) => error.reason,
            'reason',
            contains('不支持的谓词'),
          ),
        ),
      );
      expect(
        () => XPathEvaluator.query(document, '//h1[contains(@class, "x"'),
        throwsA(isA<XPathSyntaxException>()),
      );
      expect(
        () => XPathEvaluator.query(document, '//h1[0]'),
        throwsA(isA<XPathSyntaxException>()),
      );
      expect(
        XPathEvaluator.queryAll(document, '//h1[2]'),
        isEmpty,
      );
    });

    test('配置逐字段校验返回首个非法字段并跳过空可选项', () {
      final error = XPathEvaluator.validateFields([
        const MapEntry('标题', '//h1'),
        const MapEntry('内容', ''),
        const MapEntry('图片', '//img[starts-with(@class, "cover")]'),
      ]);

      expect(error?.field, '图片');
      expect(error?.error.expression, '//img[starts-with(@class, "cover")]');
    });

    test('fallback 兼容入口不会改猜相邻索引', () {
      final document = html_parser.parse('''
        <html><body><main>
          <div><h1>Advertisement</h1></div>
          <div><h1>Article</h1></div>
        </main></body></html>
      ''');

      expect(
        XPathEvaluator.queryTextWithFallback(
          document,
          '/html/body/main/div[3]/h1',
        ),
        isNull,
      );
      expect(
        XPathEvaluator.queryTextWithFallback(
          document,
          '/html/body/main/div[2]/h1',
        ),
        'Article',
      );
    });
  });

  test('重载只替换 XPath 解析器，覆盖配置改名删除与并发重载', () async {
    final temporary =
        await Directory.systemTemp.createTemp('hgm_xpath_reload_');
    final settings = await AppSettings.loadFromFileForTest(
        '${temporary.path}${Platform.pathSeparator}settings.json');
    final native = _NativeParser('hgm-native-reload.test');
    ParserRegistry.register(native);
    addTearDown(() async {
      await settings.flush();
      AppSettings.invalidateCache();
      ParserRegistry.unregister(native.domain);
      await temporary.delete(recursive: true);
    });

    await settings.setString(
      'xpath_parsers',
      jsonEncode([
        {
          'domain': 'hgm-old-reload.test',
          'title': '//h1',
          'cookie': 'old-test-cookie',
        }
      ]),
    );
    await HtmlScraper.reloadXpathParsers();
    expect(
        (ParserRegistry.getParserForUrl('https://hgm-old-reload.test/')
                as XpathParser)
            .cookie,
        'old-test-cookie');

    await settings.setString(
      'xpath_parsers',
      jsonEncode([
        {
          'domain': 'hgm-new-reload.test',
          'title': '//h1',
          'cookie': 'new-test-cookie',
        }
      ]),
    );
    await Future.wait([
      HtmlScraper.reloadXpathParsers(),
      HtmlScraper.reloadXpathParsers(),
    ]);

    expect(
        ParserRegistry.getParserForUrl('https://hgm-old-reload.test/'), isNull);
    expect(
        (ParserRegistry.getParserForUrl('https://hgm-new-reload.test/')
                as XpathParser)
            .cookie,
        'new-test-cookie');
    expect(
        ParserRegistry.allParsers
            .whereType<XpathParser>()
            .where((parser) => parser.domain == 'hgm-new-reload.test'),
        hasLength(1));
    expect(ParserRegistry.allParsers, contains(same(native)));

    await settings.setString('xpath_parsers', jsonEncode([]));
    await HtmlScraper.reloadXpathParsers();
    expect(
        ParserRegistry.getParserForUrl('https://hgm-new-reload.test/'), isNull);
    expect(ParserRegistry.allParsers, contains(same(native)));
  });
}

class _NativeParser extends SiteParser {
  @override
  final String domain;

  _NativeParser(this.domain);

  @override
  GameMetadata parse(Document document, String url) => GameMetadata();
}
