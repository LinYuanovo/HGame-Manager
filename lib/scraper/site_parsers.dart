import 'package:html/dom.dart';
import 'html_parser.dart';
import 'parse_utils.dart';
import 'dlsite_parser.dart';
import 'rich_text_extractor.dart';
import '../core/services/app_logger.dart';
import '../core/utils/app_settings.dart';

const kValidSeriesTypes = ['RPG', 'ADV', 'ACT', 'SLG', 'AVG', 'FPS', 'TPS'];

List<String> _dedupeStrings(Iterable<String> values) {
  final result = <String>[];
  final seen = <String>{};
  for (final value in values) {
    if (value.isNotEmpty && seen.add(value)) {
      result.add(value);
    }
  }
  return result;
}

String? normalizeSeries(String? series) {
  if (series == null || series.isEmpty) return null;
  final upper = series.toUpperCase().trim();
  // Direct match
  if (kValidSeriesTypes.contains(upper)) return upper;
  // Try to find a valid type that's contained in the series name
  for (final valid in kValidSeriesTypes) {
    if (upper.contains(valid)) return valid;
  }
  // No match found - don't create a series tag
  return null;
}

/// Helper class for tracking section marker positions in text.
class _MarkerPos {
  final String marker;
  final int pos;
  _MarkerPos(this.marker, this.pos);
}

class _ParsedGameTitle {
  final String title;
  final String? version;
  final List<String> tags;
  final String? category;

  const _ParsedGameTitle({
    required this.title,
    required this.version,
    required this.tags,
    required this.category,
  });
}

_ParsedGameTitle _parseGameTitle(String rawTitle) {
  final tags = extractBracketsFromTitle(rawTitle) ?? [];
  final cleanTitle = rawTitle
      .replaceAll(RegExp(r'【[^】]*】'), '')
      .replaceAll(RegExp(r'\[[^\]]*\]'), '')
      .trim();
  final version = extractVersion(cleanTitle);
  return _ParsedGameTitle(
    title: version == null ? cleanTitle : removeVersionFromTitle(cleanTitle),
    version: version,
    tags: tags,
    category: normalizeSeries(tags.isNotEmpty ? tags.first : null),
  );
}

_ParsedGameTitle? _parseOptionalGameTitle(String? rawTitle) {
  final title = rawTitle?.trim();
  if (title == null || title.isEmpty) return null;
  return _parseGameTitle(title);
}

void _attachUnzipCodeToLastDownload(
    List<DownloadLink> downloads, String? unzipCode) {
  if (unzipCode == null) return;
  if (downloads.isEmpty) {
    downloads.add(DownloadLink(url: '', unzipCode: unzipCode));
    return;
  }
  final last = downloads.last;
  downloads[downloads.length - 1] = DownloadLink(
    url: last.url,
    label: last.label,
    provider: last.provider,
    password: last.password,
    unzipCode: unzipCode,
  );
}

/// Parser for ACG嘤嘤怪 (acgyyg.ru / acgying.com)
/// WordPress + LoLiMeow theme with structured post content using badge spans.
class AcgYingParser extends SiteParser {
  @override
  String get domain => 'acgyyg';

  @override
  GameInfo? parseGameInfo(Document document, String url) {
    final titleEl = document.querySelector('h3.post-title');
    final parsedTitle = _parseOptionalGameTitle(titleEl?.text);
    final tags = parsedTitle?.tags ?? <String>[];
    final category = parsedTitle?.category;

    final postContent = document.querySelector('div.post-content');
    String? description;
    String? descriptionHtml;
    List<String> features = [];
    String? changelog;
    final screenshots = <String>[];
    final downloads = <DownloadLink>[];
    String? unzipCode;

    if (postContent != null) {
      final richIntro = RichTextExtractor.extractDescription(postContent, url);
      final fullText = _extractTextWithImages(postContent);
      final sections = _splitSections(fullText);

      description = richIntro.plainText.isNotEmpty
          ? richIntro.plainText
          : sections['游戏介绍'];
      descriptionHtml = richIntro.html.isNotEmpty ? richIntro.html : null;
      final featuresText = sections['游戏特点'];
      if (featuresText != null) {
        features = featuresText
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toList();
      }
      changelog = sections['更新内容'];

      final linksSection = sections['链接'];
      if (linksSection != null) {
        downloads.addAll(extractDownloadLinks(linksSection));
      }

      unzipCode = extractUnzipCode(fullText);

      final images = postContent.querySelectorAll('img');
      for (final img in images) {
        final src = RichTextExtractor.resolveImageUrl(img, url) ?? '';
        if (src.isNotEmpty && src.contains('wp-content/uploads')) {
          screenshots.add(src);
        }
      }
      for (final imgUrl in richIntro.imageUrls) {
        if (!screenshots.contains(imgUrl)) screenshots.add(imgUrl);
      }
    }

    final postMeta = document.querySelector('div.post-meta');
    String? publishDate;
    if (postMeta != null) {
      final dateMatch =
          RegExp(r'(\d{4}-\d{2}-\d{2})').firstMatch(postMeta.text);
      if (dateMatch != null) {
        publishDate = dateMatch.group(1);
      }
    }

    _attachUnzipCodeToLastDownload(downloads, unzipCode);
    if (parsedTitle == null &&
        description == null &&
        descriptionHtml == null &&
        features.isEmpty &&
        changelog == null &&
        screenshots.isEmpty &&
        downloads.isEmpty) {
      return null;
    }

    return GameInfo(
      title: parsedTitle?.title,
      version: parsedTitle?.version,
      tags: tags,
      category: category,
      description: description,
      descriptionHtml: descriptionHtml,
      features: features,
      changelog: changelog,
      screenshots: _dedupeStrings(screenshots),
      downloads: downloads,
      publishDate: publishDate,
      sourceUrl: url,
    );
  }

  @override
  GameMetadata parse(Document document, String url) =>
      GameMetadata.fromGameInfo(parseGameInfo(document, url), sourceUrl: url);

  /// Extract text from container with inline image markers.
  String _extractTextWithImages(Element container) {
    final buffer = StringBuffer();
    for (final child in container.children) {
      _processElement(child, buffer);
    }
    return buffer.toString().trim();
  }

  void _processElement(Element element, StringBuffer buffer) {
    final tag = element.localName;

    if (tag == 'img') {
      final src = element.attributes['src'] ?? '';
      if (src.isNotEmpty &&
          src.contains('wp-content/uploads') &&
          !src.endsWith('.svg')) {
        buffer.writeln('[图片:$src]');
      }
    } else if (tag == 'br') {
      buffer.writeln();
    } else if (tag == 'p' || tag == 'div') {
      final img = element.querySelector('img');
      if (img != null) {
        final src = img.attributes['src'] ?? '';
        if (src.isNotEmpty &&
            src.contains('wp-content/uploads') &&
            !src.endsWith('.svg')) {
          final text = element.text.trim();
          if (text.isNotEmpty && text != src) {
            buffer.writeln(text);
          }
          buffer.writeln('[图片:$src]');
        } else {
          buffer.writeln(element.text.trim());
        }
      } else {
        buffer.writeln(element.text.trim());
      }
    } else if (tag == 'h3' || tag == 'h4') {
      buffer.writeln(element.text.trim());
    } else {
      for (final child in element.children) {
        _processElement(child, buffer);
      }
    }
  }

  /// Split full text into sections based on section markers.
  /// Returns a map from section name to its content text.
  /// If no "游戏介绍" marker is found, content before the first recognized
  /// marker (or the entire text when nothing matches) is used as intro.
  Map<String, String> _splitSections(String fullText) {
    final markers = ['游戏介绍：', '游戏特点：', '更新内容：', '链接：'];
    final result = <String, String>{};

    // Find all marker positions
    final positions = <_MarkerPos>[];
    for (final marker in markers) {
      var searchFrom = 0;
      while (true) {
        final index = fullText.indexOf(marker, searchFrom);
        if (index == -1) break;
        positions.add(_MarkerPos(marker, index));
        searchFrom = index + marker.length;
      }
    }
    positions.sort((a, b) => a.pos.compareTo(b.pos));

    // Extract content between markers
    for (var i = 0; i < positions.length; i++) {
      final contentStart = positions[i].pos + positions[i].marker.length;
      final contentEnd =
          i + 1 < positions.length ? positions[i + 1].pos : fullText.length;
      final content = fullText.substring(contentStart, contentEnd).trim();
      if (content.isNotEmpty) {
        // Store with marker name (without colon)
        final name = positions[i].marker.replaceAll('：', '');
        result[name] = content;
      }
    }

    // Intelligent fallback: if no "游戏介绍" section was found
    if (!result.containsKey('游戏介绍')) {
      if (positions.isEmpty) {
        // No markers at all — treat entire text as intro
        final trimmed = fullText.trim();
        if (trimmed.isNotEmpty) {
          result['游戏介绍'] = trimmed;
        }
      } else {
        // Use content before the first recognized marker as intro
        final introText = fullText.substring(0, positions.first.pos).trim();
        if (introText.isNotEmpty) {
          result['游戏介绍'] = introText;
        }
      }
    } else if (positions.isNotEmpty) {
      // "游戏介绍" found — merge any text before the first marker into it
      final preText = fullText.substring(0, positions.first.pos).trim();
      if (preText.isNotEmpty) {
        result['游戏介绍'] = '$preText\n\n${result['游戏介绍']}';
      }
    }

    return result;
  }
}

/// Parser for 飞雪ACG (feixueacg.org)
/// Discuz! X3.4 forum with structured thread content.
class FeiXueAcgParser extends SiteParser {
  @override
  String get domain => 'feixueacg';

  @override
  GameInfo? parseGameInfo(Document document, String url) {
    final titleEl = document.querySelector('span#thread_subject');
    final parsedTitle = _parseOptionalGameTitle(titleEl?.text);
    final tags = parsedTitle?.tags ?? <String>[];
    var category = parsedTitle?.category;

    final typeOption = document.querySelector('div.typeoption table');
    final platforms = <String>[];
    if (typeOption != null) {
      for (final row in typeOption.querySelectorAll('tr')) {
        final th = row.querySelector('th');
        final td = row.querySelector('td');
        if (th != null && td != null) {
          final label = th.text.trim();
          final value = td.text.trim().replaceAll('\u00A0', '').trim();
          if (value.isEmpty) continue;
          switch (label) {
            case '游玩平台':
              platforms.add(value);
              if (!tags.contains(value)) tags.add(value);
            case '游戏类型':
              final normalized = normalizeSeries(value);
              if (normalized != null && category == null) {
                category = normalized;
                tags.insert(0, normalized);
              }
              if (!tags.contains(value)) tags.add(value);
            case '游戏语言':
            case '偏好类型':
            case 'XP口味':
              if (!tags.contains(value)) tags.add(value);
          }
        }
      }
    }

    final postContent = document.querySelector('td.t_f');
    String? description;
    String? descriptionHtml;
    String? changelog;
    final screenshots = <String>[];
    final downloads = <DownloadLink>[];
    String? unzipCode;

    // 先从签名区域提取解压码
    final signDiv = document.querySelector('div.sign');
    if (signDiv != null) {
      unzipCode = extractUnzipCode(signDiv.text);
    }

    if (postContent != null) {
      for (final tipDiv
          in postContent.querySelectorAll('div.tip, div.tip_4, div.aimg_tip')) {
        tipDiv.remove();
      }
      for (final script in postContent.querySelectorAll('script')) {
        script.remove();
      }

      final showhideDiv = postContent.querySelector('div.showhide');
      if (showhideDiv != null) {
        var showhideText = showhideDiv.text;
        showhideText = showhideText.replaceAll('本帖隱藏的內容', '').trim();

        // 过滤掉优惠码、VIP相关文本
        final lines =
            showhideText.split('\n').where((l) => l.trim().isNotEmpty).toList();
        final filteredLines = <String>[];
        for (final line in lines) {
          final trimmedLine = line.trim();
          if (trimmedLine.contains('优惠码')) continue;
          if (trimmedLine.contains('VIP') || trimmedLine.contains('免飞猫'))
            continue;
          filteredLines.add(trimmedLine);
        }
        showhideText = filteredLines.join('\n');

        downloads.addAll(extractDownloadLinks(showhideText));
      }

      for (final lockedDiv in postContent.querySelectorAll('div.locked')) {
        lockedDiv.remove();
      }
      for (final showhide in postContent.querySelectorAll('div.showhide')) {
        showhide.remove();
      }

      var fullText = _extractTextWithImages(postContent);
      fullText = fullText.replaceAll(
          RegExp(
              r'[\w.]+\.\w+\s*\([^)]*KB[^)]*\)[^\n]*下載附件[^\n]*(?:\d+\s*天前|\d{4}-\d{1,2}-\d{1,2}\s+\d{1,2}:\d{2})\s*上傳'),
          '');
      fullText = fullText.replaceAll(
          RegExp(r'[\w.]+\.\w+\s*\([^)]*KB[^)]*\)[^\n]*下載附件'), '');

      final uploadMarker =
          RegExp(r'(?:\d+\s*天前|\d{4}-\d{1,2}-\d{1,2}\s+\d{1,2}:\d{2})\s*上傳');
      final allMarkers = uploadMarker.allMatches(fullText).toList();
      if (allMarkers.isNotEmpty) {
        fullText = fullText.substring(allMarkers.last.end).trim();
      }

      fullText = fullText.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();

      // 应用基本噪音过滤
      fullText = filterCommonNoise(fullText);

      final richIntro = RichTextExtractor.extractDescription(postContent, url);
      if (richIntro.isNotEmpty) {
        description = filterDescription(
          richIntro.plainText,
          unzipCodeFromSign: unzipCode,
        );
        if (description.isEmpty) description = null;
        descriptionHtml = richIntro.html.isNotEmpty ? richIntro.html : null;
      }

      final images = postContent.querySelectorAll('img.zoom, ignore_js_op img');
      final imageList =
          images.isEmpty ? postContent.querySelectorAll('img') : images;
      for (final img in imageList) {
        final src = RichTextExtractor.resolveImageUrl(img, url) ?? '';
        if (src.isNotEmpty && !screenshots.contains(src)) {
          screenshots.add(src);
        }
      }
      for (final imgUrl in richIntro.imageUrls) {
        if (!screenshots.contains(imgUrl)) screenshots.add(imgUrl);
      }

      if (downloads.isEmpty) {
        downloads.addAll(extractDownloadLinks(fullText));
      }

      // 先提取解压码，然后在过滤描述时排除它
      // 尝试多个可能的section名称
      description ??= _extractSection(fullText, '概要') ??
          _extractSection(fullText, '游戏介绍') ??
          _extractSection(fullText, '游戏简介') ??
          _extractSection(fullText, '简介');
      if (description != null) {
        description =
            filterDescription(description, unzipCodeFromSign: unzipCode);
        if (description.isEmpty) description = null;
      }

      // 兜底：如果没有匹配到任何section，使用过滤后的全文作为游戏介绍
      if (description == null && fullText.trim().isNotEmpty) {
        final filtered =
            filterDescription(fullText.trim(), unzipCodeFromSign: unzipCode);
        if (filtered.trim().length > 20) {
          description = filtered;
        }
      }

      // 提取更新日志
      changelog = _extractSection(fullText, '更新日志') ??
          _extractSection(fullText, '更新内容');
      if (changelog != null) {
        changelog = filterCommonNoise(changelog);
        if (changelog.isEmpty) changelog = null;
      }
    }

    final ptgLinks = document.querySelectorAll('div.ptg a');
    for (final a in ptgLinks) {
      final tag = a.text.trim();
      if (tag.isNotEmpty && !tags.contains(tag)) {
        tags.add(tag);
      }
    }

    _attachUnzipCodeToLastDownload(downloads, unzipCode);
    if (parsedTitle == null &&
        tags.isEmpty &&
        platforms.isEmpty &&
        description == null &&
        descriptionHtml == null &&
        changelog == null &&
        screenshots.isEmpty &&
        downloads.isEmpty) {
      return null;
    }

    return GameInfo(
      title: parsedTitle?.title,
      version: parsedTitle?.version,
      tags: tags,
      category: category,
      description: description,
      descriptionHtml: descriptionHtml,
      changelog: changelog,
      screenshots: _dedupeStrings(screenshots),
      downloads: downloads,
      platforms: platforms,
      sourceUrl: url,
    );
  }

  @override
  GameMetadata parse(Document document, String url) =>
      GameMetadata.fromGameInfo(parseGameInfo(document, url), sourceUrl: url);

  /// Extract text from container with inline image markers.
  String _extractTextWithImages(Element container) {
    final buffer = StringBuffer();
    for (final node in container.nodes) {
      if (node is Element) {
        final tag = node.localName;
        if (tag == 'img') {
          final src = node.attributes['zoomfile'] ??
              node.attributes['file'] ??
              node.attributes['src'] ??
              '';
          if (src.isNotEmpty &&
              !src.contains('static/image') &&
              !src.endsWith('.svg') &&
              !src.endsWith('.ico')) {
            buffer.writeln('[图片:$src]');
          }
        } else if (tag == 'br') {
          buffer.writeln();
        } else if (tag == 'div' || tag == 'p') {
          final imgs = node.querySelectorAll('img');
          if (imgs.isNotEmpty) {
            for (final img in imgs) {
              final src = img.attributes['zoomfile'] ??
                  img.attributes['file'] ??
                  img.attributes['src'] ??
                  '';
              if (src.isNotEmpty &&
                  !src.contains('static/image') &&
                  !src.endsWith('.svg') &&
                  !src.endsWith('.ico')) {
                buffer.writeln('[图片:$src]');
              }
            }
          }
          final text = node.text.trim();
          if (text.isNotEmpty) {
            buffer.writeln(text);
          }
        } else {
          final text = node.text.trim();
          if (text.isNotEmpty) {
            buffer.writeln(text);
          }
        }
      } else if (node is Text) {
        final text = node.text.trim();
        if (text.isNotEmpty) {
          buffer.writeln(text);
        }
      }
    }
    return buffer.toString().trim();
  }

  /// Extract text after a section label until the next recognizable section.
  String? _extractSection(String fullText, String sectionName) {
    // Try with Chinese colon first, then English colon
    final patterns = ['$sectionName：', '$sectionName:'];
    int? contentStart;
    for (final pattern in patterns) {
      final index = fullText.indexOf(pattern);
      if (index != -1) {
        contentStart = index + pattern.length;
        break;
      }
    }
    if (contentStart == null) return null;

    // Find next section or end
    // 使用行首匹配，避免匹配到"本次更新内容："中的"更新内容："
    final nextSectionMatch = RegExp(
      r'(?:^|\n)\s*(游戏介绍[：:]|游戏特点[：:]|更新日志[：:]|更新内容[：:]|链接[：:]|下载链接[：:]|解压码[：:]|解压密码[：:])',
      multiLine: true,
    ).firstMatch(fullText.substring(contentStart));

    final contentEnd = nextSectionMatch != null
        ? contentStart + nextSectionMatch.start
        : fullText.length;

    return fullText.substring(contentStart, contentEnd).trim();
  }
}

/// Parser for 维咔ACG / VikACG (vikacg.com / weika)
/// Nuxt.js/Vue.js SPA with SSR-rendered content.
class VikAcgParser extends SiteParser {
  @override
  String get domain => 'vikacg';

  Element _findContentContainer(Document document) {
    const selectors = [
      '.prose',
      '.article-content',
      'article',
      '.content',
      '.p-4',
      'main',
    ];
    for (final selector in selectors) {
      final el = document.querySelector(selector);
      if (el != null &&
          (el.text.trim().isNotEmpty || el.querySelector('img') != null))
        return el;
    }
    return document.body ?? document.documentElement!;
  }

  @override
  GameInfo? parseGameInfo(Document document, String url) {
    final ogTitle = document.querySelector('meta[property="og:title"]');
    var rawTitle = ogTitle?.attributes['content']?.trim() ?? '';
    if (rawTitle.isEmpty) {
      rawTitle = document.querySelector('title')?.text.trim() ?? '';
    }

    final dashIndex = rawTitle.lastIndexOf(' - ');
    if (dashIndex > 0) {
      rawTitle = rawTitle.substring(0, dashIndex).trim();
    }
    final parsedTitle = _parseOptionalGameTitle(rawTitle);
    final tags = parsedTitle?.tags ?? <String>[];
    final category = parsedTitle?.category;

    final ogDesc = document.querySelector('meta[property="og:description"]') ??
        document.querySelector('meta[name="description"]');
    String? description = ogDesc?.attributes['content']?.trim();

    final tagMetas = document.querySelectorAll('meta[property="article:tag"]');
    for (final meta in tagMetas) {
      final tag = meta.attributes['content']?.trim() ?? '';
      if (tag.isNotEmpty && !tags.contains(tag)) {
        tags.add(tag);
      }
    }

    final tagLinks = document.querySelectorAll('a[href^="/post/tag/"]');
    for (final a in tagLinks) {
      var tag = a.text.trim();
      if (tag.startsWith('#')) tag = tag.substring(1).trim();
      if (tag.isNotEmpty && !tags.contains(tag)) {
        tags.add(tag);
      }
    }

    final screenshots = <String>[];
    final ogImage = document.querySelector('meta[property="og:image"]');
    if (ogImage != null) {
      final imgUrl = ogImage.attributes['content'];
      if (imgUrl != null && imgUrl.isNotEmpty) {
        screenshots.add(imgUrl);
      }
    }

    final contentImages = document.querySelectorAll(
      'img.render-arco-image, div.arco-image img',
    );
    for (final img in contentImages) {
      final src = img.attributes['src'] ?? '';
      if (src.isNotEmpty && !screenshots.contains(src)) {
        screenshots.add(src);
      }
    }

    final contentContainer = _findContentContainer(document);
    final richIntro =
        RichTextExtractor.extractFullContent(contentContainer, url);
    if (richIntro.plainText.isNotEmpty) description = richIntro.plainText;
    for (final imageUrl in richIntro.imageUrls) {
      if (!screenshots.contains(imageUrl)) screenshots.add(imageUrl);
    }
    final downloads =
        _extractVikDownloadLinks(contentContainer, richIntro.plainText, url);
    final unzipCode = extractUnzipCode(richIntro.plainText);
    if (unzipCode != null) {
      downloads.add(DownloadLink(url: '', unzipCode: unzipCode));
    }
    if (parsedTitle == null &&
        tags.isEmpty &&
        (description == null || description.isEmpty) &&
        richIntro.html.isEmpty &&
        screenshots.isEmpty &&
        downloads.isEmpty) {
      return null;
    }
    return GameInfo(
      title: parsedTitle?.title,
      version: parsedTitle?.version,
      tags: tags,
      category: category,
      description: description,
      descriptionHtml: richIntro.html.isNotEmpty ? richIntro.html : null,
      screenshots: _dedupeStrings(screenshots),
      downloads: downloads,
      sourceUrl: url,
    );
  }

  List<DownloadLink> _extractVikDownloadLinks(
      Element container, String text, String baseUrl) {
    final results = extractDownloadLinks(text);
    final seen = results.map((d) => d.url).toSet();
    // URL query 中的提取码参数（pwd/pass_code）补入 password
    for (var i = 0; i < results.length; i++) {
      final d = results[i];
      if (d.password != null) continue;
      final query = Uri.tryParse(d.url)?.queryParameters ?? const {};
      final pwd = query['pwd'] ?? query['pass_code'];
      if (pwd != null && pwd.isNotEmpty) {
        results[i] = DownloadLink(
          url: d.url,
          label: d.label,
          provider: d.provider,
          password: pwd,
          unzipCode: d.unzipCode,
        );
      }
    }
    // 锚点补充纯文本中未出现的下载链接；/external 是维咔外链跳转，不是下载地址
    for (final anchor in container.querySelectorAll('a[href]')) {
      final href = anchor.attributes['href']!.trim();
      final uri = Uri.tryParse(baseUrl)?.resolve(href);
      if (uri == null || !const ['https', 'http'].contains(uri.scheme)) {
        continue;
      }
      if (uri.path == '/external') continue;
      final url = uri.toString();
      if (!isDownloadLink(url) && uri.host != 'mypikpak.com') continue;
      // 正文纯文本中链接与后续文字粘连时 URL 会带脏尾巴，
      // 锚点 href 是服务端原始地址，存在前缀关系时以锚点为准修正
      final covered = results.indexWhere((d) =>
          d.url == url || d.url.startsWith(url) || url.startsWith(d.url));
      if (covered >= 0) {
        final d = results[covered];
        if (d.url != url) {
          seen.remove(d.url);
          seen.add(url);
          results[covered] = DownloadLink(
            url: url,
            label: d.label,
            provider: detectProvider(url),
            password: d.password ??
                uri.queryParameters['pwd'] ??
                uri.queryParameters['pass_code'],
            unzipCode: d.unzipCode,
          );
        }
        continue;
      }
      seen.add(url);
      results.add(DownloadLink(
        url: url,
        provider: detectProvider(url),
        password:
            uri.queryParameters['pwd'] ?? uri.queryParameters['pass_code'],
      ));
    }
    return results;
  }

  @override
  GameMetadata parse(Document document, String url) =>
      GameMetadata.fromGameInfo(parseGameInfo(document, url), sourceUrl: url);
}

/// Register all site parsers into the ParserRegistry.
/// Called by HtmlScraper._ensureRegistered() to guarantee registration.
void registerAllParsers() {
  final existingDomains =
      ParserRegistry.allParsers.map((p) => p.domain).toSet();
  if (!existingDomains.contains('acgyyg'))
    ParserRegistry.register(AcgYingParser());
  if (!existingDomains.contains('vikacg'))
    ParserRegistry.register(VikAcgParser());
  if (!existingDomains.contains('feixueacg'))
    ParserRegistry.register(FeiXueAcgParser());
  if (!existingDomains.contains('dlsite'))
    ParserRegistry.register(DlsiteParser());
  if (!existingDomains.contains('yyg'))
    ParserRegistry.register(_AliasParser('acgying', AcgYingParser()));
  if (!existingDomains.contains('vik'))
    ParserRegistry.register(_AliasParser('weika', VikAcgParser()));
  AppLogger.instance.info('Scraper',
      'Registered ${ParserRegistry.allParsers.length} site parsers (including aliases): AcgYing/acgying, VikAcg/weika, FeiXueAcg, Dlsite');
}

Future<void> registerCustomDomainParsers() async {
  final prefs = await AppSettings.load();

  final domainAcgying = prefs.getString('domain_acgying') ?? '';
  if (domainAcgying.isNotEmpty) {
    ParserRegistry.register(
        _AliasParser(domainAcgying.toLowerCase(), AcgYingParser()));
    AppLogger.instance.info(
        'Scraper', 'Registered custom domain for AcgYing: $domainAcgying');
  }

  final domainFeixue = prefs.getString('domain_feixue') ?? '';
  if (domainFeixue.isNotEmpty) {
    ParserRegistry.register(
        _AliasParser(domainFeixue.toLowerCase(), FeiXueAcgParser()));
    AppLogger.instance
        .info('Scraper', 'Registered custom domain for FeiXue: $domainFeixue');
  }

  final domainVikacg = prefs.getString('domain_vikacg') ?? '';
  if (domainVikacg.isNotEmpty) {
    ParserRegistry.register(
        _AliasParser(domainVikacg.toLowerCase(), VikAcgParser()));
    AppLogger.instance
        .info('Scraper', 'Registered custom domain for VikAcg: $domainVikacg');
  }
}

/// A lightweight wrapper that delegates to another parser under a different domain alias.
class _AliasParser extends SiteParser {
  final String _domain;
  final SiteParser _delegate;

  _AliasParser(this._domain, this._delegate);

  @override
  String get domain => _domain;

  @override
  GameInfo? parseGameInfo(Document document, String url) =>
      _delegate.parseGameInfo(document, url);

  @override
  GameMetadata parse(Document document, String url) =>
      _delegate.parse(document, url);
}
