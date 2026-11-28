import 'package:html/dom.dart';
import '../core/services/app_logger.dart';

enum _PredicateKind { position, attributeEquals, attributeContains }

class _XPathPredicate {
  final _PredicateKind kind;
  final int? position;
  final String? attribute;
  final String? value;

  const _XPathPredicate.position(this.position)
      : kind = _PredicateKind.position,
        attribute = null,
        value = null;

  const _XPathPredicate.attributeEquals(this.attribute, this.value)
      : kind = _PredicateKind.attributeEquals,
        position = null;

  const _XPathPredicate.attributeContains(this.attribute, this.value)
      : kind = _PredicateKind.attributeContains,
        position = null;
}

class _XPathStep {
  final String name;
  final bool descendant;
  final List<_XPathPredicate> predicates;

  const _XPathStep(this.name, this.descendant, this.predicates);

  bool get isWildcard => name == '*';
}

class _XPathQuery {
  final List<_XPathStep> steps;
  final String? attribute;
  final bool directText;

  const _XPathQuery(this.steps, this.attribute, this.directText);
}

class XPathSyntaxException implements Exception {
  final String expression;
  final String reason;

  const XPathSyntaxException(this.expression, this.reason);

  @override
  String toString() => 'XPath 语法错误：$reason（$expression）';
}

class XPathFieldSyntaxError {
  final String field;
  final XPathSyntaxException error;

  const XPathFieldSyntaxError(this.field, this.error);
}

/// Evaluates the XPath subset used by custom site configurations:
/// absolute child/descendant paths, element names and `*`, positive positions,
/// attribute equality/contains predicates, and terminal `/text()` or `/@name`.
class XPathEvaluator {
  static const int _maxCacheSize = 128;
  static const bool _traceEnabled = false;
  static final Map<String, _XPathQuery> _parseCache = {};

  static void validate(String xpath) {
    _parse(xpath);
  }

  static XPathFieldSyntaxError? validateFields(
      Iterable<MapEntry<String, String>> fields) {
    for (final field in fields) {
      if (field.value.trim().isEmpty) continue;
      try {
        validate(field.value);
      } on XPathSyntaxException catch (error) {
        return XPathFieldSyntaxError(field.key, error);
      }
    }
    return null;
  }

  static List<Element> queryAll(Document doc, String xpath) {
    final parsed = _parse(xpath);
    if (parsed.attribute != null || parsed.directText) return [];
    return _queryElements(doc, parsed);
  }

  static List<Element> _queryElements(Document doc, _XPathQuery parsed) {
    final root = doc.documentElement ?? doc.body;
    if (root == null) return [];

    var current = <Element>[];
    final first = parsed.steps.first;
    if (first.descendant) {
      current = _descendantMatches(root, first, includeRoot: true);
    } else {
      if (!_matchesName(root, first)) return [];
      current = _applyPredicates([root], first.predicates);
    }

    for (final step in parsed.steps.skip(1)) {
      final next = <Element>[];
      for (final parent in current) {
        if (step.descendant) {
          next.addAll(_descendantMatches(parent, step));
        } else {
          final children =
              parent.children.where((child) => _matchesName(child, step));
          next.addAll(_applyPredicates(children.toList(), step.predicates));
        }
      }
      current = _documentOrder(root, next);
      if (current.isEmpty) break;
    }
    _traceLog('[queryAll] ${current.length} elements');
    return current;
  }

  static Element? query(Document doc, String xpath) {
    final results = queryAll(doc, xpath);
    return results.isEmpty ? null : results.first;
  }

  static String? queryText(Document doc, String xpath) =>
      _textValues(doc, _parse(xpath)).firstOrNull;

  /// 保留旧调用接口，仅执行配置的 XPath，不再猜测相邻位置。
  static Element? queryWithFallback(Document doc, String xpath) =>
      query(doc, xpath);

  static String? queryTextWithFallback(Document doc, String xpath) =>
      queryText(doc, xpath);

  static List<String> queryAllAttributesWithFallback(
          Document doc, String xpath) =>
      queryAllAttributes(doc, xpath);

  static String? queryAttribute(Document doc, String xpath) {
    final parsed = _parse(xpath);
    return parsed.attribute == null
        ? null
        : _textValues(doc, parsed).firstOrNull;
  }

  static List<String> queryAllTexts(Document doc, String xpath) =>
      _textValues(doc, _parse(xpath)).where((text) => text.isNotEmpty).toList();

  static List<String> queryAllAttributes(Document doc, String xpath) {
    final parsed = _parse(xpath);
    return parsed.attribute == null
        ? []
        : _textValues(doc, parsed).where((value) => value.isNotEmpty).toList();
  }

  static Iterable<String> _textValues(Document doc, _XPathQuery parsed) sync* {
    for (final element in _queryElements(doc, parsed)) {
      if (parsed.attribute != null) {
        final value = element.attributes[parsed.attribute];
        if (value != null) yield value.trim();
      } else if (parsed.directText) {
        for (final node in element.nodes.whereType<Text>()) {
          final text = node.text.trim();
          if (text.isNotEmpty) yield text;
        }
      } else {
        yield _elementToText(element).trim();
      }
    }
  }

  static List<Element> _descendantMatches(Element root, _XPathStep step,
      {bool includeRoot = false}) {
    final matches = <Element>{};
    void visit(Element parent) {
      final matchingChildren =
          parent.children.where((child) => _matchesName(child, step)).toList();
      matches.addAll(_applyPredicates(matchingChildren, step.predicates));
      for (final child in parent.children) {
        visit(child);
      }
    }

    if (includeRoot && _matchesName(root, step)) {
      matches.addAll(_applyPredicates([root], step.predicates));
    }
    visit(root);
    return _documentOrder(root, matches);
  }

  static List<Element> _documentOrder(Element root, Iterable<Element> nodes) {
    final selected = nodes.toSet();
    final ordered = <Element>[];
    void visit(Element element) {
      if (selected.remove(element)) ordered.add(element);
      for (final child in element.children) {
        visit(child);
      }
    }

    visit(root);
    return ordered;
  }

  static bool _matchesName(Element element, _XPathStep step) =>
      step.isWildcard || element.localName == step.name;

  static List<Element> _applyPredicates(
      List<Element> candidates, List<_XPathPredicate> predicates) {
    var result = candidates;
    for (final predicate in predicates) {
      switch (predicate.kind) {
        case _PredicateKind.position:
          final index = predicate.position! - 1;
          result = index >= 0 && index < result.length ? [result[index]] : [];
          break;
        case _PredicateKind.attributeEquals:
          result = result
              .where((element) =>
                  element.attributes[predicate.attribute] == predicate.value)
              .toList();
          break;
        case _PredicateKind.attributeContains:
          result = result
              .where((element) =>
                  element.attributes[predicate.attribute]
                      ?.contains(predicate.value!) ==
                  true)
              .toList();
          break;
      }
      if (result.isEmpty) break;
    }
    return result;
  }

  static String _elementToText(Element element) {
    final buffer = StringBuffer();
    for (final node in element.nodes) {
      if (node is Text) {
        buffer.write(node.text);
      } else if (node is Element) {
        if (node.localName == 'br') {
          buffer.write('\n');
        } else {
          buffer.write(_elementToText(node));
        }
      }
    }
    return buffer.toString();
  }

  static _XPathQuery _parse(String xpath) {
    final expression = xpath.trim();
    if (expression.isEmpty) {
      throw XPathSyntaxException(xpath, '表达式不能为空');
    }
    final cached = _parseCache[expression];
    if (cached != null) return cached;

    var path = expression;
    String? attribute;
    final directText = path.endsWith('/text()');
    final attributeSuffix = RegExp(r'/@([A-Za-z_][\w:.-]*)$').firstMatch(path);
    if (attributeSuffix != null) {
      attribute = attributeSuffix.group(1);
      path = path.substring(0, attributeSuffix.start);
    } else if (directText) {
      path = path.substring(0, path.length - '/text()'.length);
    }

    if (!path.startsWith('/')) {
      throw XPathSyntaxException(expression, '仅支持以 / 或 // 开头的路径');
    }
    final initialDescendant = path.startsWith('//');
    var index = initialDescendant ? 2 : 1;
    var descendant = initialDescendant;
    final segments = <_XPathStep>[];
    var buffer = StringBuffer();
    var quote = '';
    var bracketDepth = 0;

    void addSegment() {
      final segment = buffer.toString().trim();
      if (segment.isEmpty) {
        throw XPathSyntaxException(expression, '路径包含空节点');
      }
      segments.add(_parseSegment(segment, descendant, expression));
      buffer = StringBuffer();
    }

    while (index < path.length) {
      final character = path[index];
      if (quote.isNotEmpty) {
        buffer.write(character);
        if (character == quote) quote = '';
      } else if (character == '"' || character == "'") {
        quote = character;
        buffer.write(character);
      } else if (character == '[') {
        bracketDepth++;
        buffer.write(character);
      } else if (character == ']') {
        bracketDepth--;
        if (bracketDepth < 0) {
          throw XPathSyntaxException(expression, '谓词缺少开括号');
        }
        buffer.write(character);
      } else if (character == '/' && bracketDepth == 0) {
        addSegment();
        if (index + 1 < path.length && path[index + 1] == '/') {
          descendant = true;
          index++;
        } else {
          descendant = false;
        }
      } else {
        buffer.write(character);
      }
      index++;
    }
    if (quote.isNotEmpty) {
      throw XPathSyntaxException(expression, '属性值引号未闭合');
    }
    if (bracketDepth != 0) {
      throw XPathSyntaxException(expression, '谓词括号未闭合');
    }
    addSegment();
    final parsed =
        _XPathQuery(List.unmodifiable(segments), attribute, directText);
    if (_parseCache.length >= _maxCacheSize) {
      _parseCache.remove(_parseCache.keys.first);
    }
    _parseCache[expression] = parsed;
    return parsed;
  }

  static _XPathStep _parseSegment(
      String segment, bool descendant, String expression) {
    final nameMatch = RegExp(r'^([A-Za-z_][\w:.-]*|\*)').firstMatch(segment);
    if (nameMatch == null) {
      throw XPathSyntaxException(expression, '节点名称无效：$segment');
    }
    final name = nameMatch.group(1)!;
    var remaining = segment.substring(nameMatch.end).trim();
    final predicates = <_XPathPredicate>[];
    while (remaining.isNotEmpty) {
      if (!remaining.startsWith('[')) {
        throw XPathSyntaxException(expression, '不支持的节点语法：$segment');
      }
      final close = _findPredicateEnd(remaining, expression);
      final content = remaining.substring(1, close).trim();
      predicates.add(_parsePredicate(content, expression));
      remaining = remaining.substring(close + 1).trim();
    }
    return _XPathStep(name, descendant, List.unmodifiable(predicates));
  }

  static int _findPredicateEnd(String expression, String wholeExpression) {
    var quote = '';
    var parentheses = 0;
    for (var index = 1; index < expression.length; index++) {
      final character = expression[index];
      if (quote.isNotEmpty) {
        if (character == quote) quote = '';
      } else if (character == '"' || character == "'") {
        quote = character;
      } else if (character == '(') {
        parentheses++;
      } else if (character == ')') {
        parentheses--;
        if (parentheses < 0) {
          throw XPathSyntaxException(wholeExpression, '函数括号不匹配');
        }
      } else if (character == ']' && parentheses == 0) {
        return index;
      } else if (character == '[' && parentheses == 0) {
        throw XPathSyntaxException(wholeExpression, '谓词括号嵌套无效');
      }
    }
    throw XPathSyntaxException(wholeExpression, '谓词缺少闭括号');
  }

  static _XPathPredicate _parsePredicate(String content, String expression) {
    final position = RegExp(r'^([1-9]\d*)$').firstMatch(content);
    if (position != null) {
      final value = int.tryParse(position.group(1)!);
      if (value == null) {
        throw XPathSyntaxException(expression, '位置索引超出范围');
      }
      return _XPathPredicate.position(value);
    }

    final attribute = r'([A-Za-z_][\w:.-]*)';
    final literal = r'''("[^"]*"|'[^']*')''';
    final equality =
        RegExp('^@$attribute\\s*=\\s*$literal\$').firstMatch(content);
    if (equality != null) {
      return _XPathPredicate.attributeEquals(
          equality.group(1), _unquote(equality.group(2)!));
    }

    final contains =
        RegExp('^contains\\s*\\(\\s*@$attribute\\s*,\\s*$literal\\s*\\)\$')
            .firstMatch(content);
    if (contains != null) {
      return _XPathPredicate.attributeContains(
          contains.group(1), _unquote(contains.group(2)!));
    }
    throw XPathSyntaxException(expression, '不支持的谓词：[$content]');
  }

  static String _unquote(String value) => value.substring(1, value.length - 1);

  static void _traceLog(String message) {
    if (_traceEnabled) AppLogger.instance.info('XPath', message);
  }
}
