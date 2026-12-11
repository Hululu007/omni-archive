import 'package:html/dom.dart' as dom;

/// Pure-Dart XPath 1.0 subset evaluator over `package:html` DOM trees.
///
/// Built to execute real-world **Legado** bookSource rules (`//div[...]`,
/// `@XPath:...`) and **Kazumi** anime rules (`searchList`, `searchName`,
/// `searchResult`, `chapterRoads`, `chapterResult`) 100% natively on-device.
class HtmlXPath {
  HtmlXPath._();

  static bool looksLikeXPath(String rawRule) {
    final s = rawRule.trim();
    if (s.isEmpty) return false;
    final lower = s.toLowerCase();
    return lower.startsWith('@xpath:') ||
        s.startsWith('//') ||
        s.startsWith('./') ||
        s.startsWith('/html') ||
        s.startsWith('/body') ||
        s.startsWith('(/');
  }

  static String stripPrefix(String rawRule) {
    var s = rawRule.trim();
    if (s.toLowerCase().startsWith('@xpath:')) {
      s = s.substring(7).trim();
    }
    return s;
  }

  /// Select matching DOM elements for [rawXPath] starting at [root].
  static List<dom.Element> selectElements(dom.Element? root, String rawXPath) {
    if (root == null) return const [];
    final expr = stripPrefix(rawXPath);
    if (expr.isEmpty) return [root];

    final branches = _splitTopLevel(expr, '|');
    if (branches.length > 1) {
      final out = <dom.Element>[];
      final seen = <dom.Element>{};
      for (final b in branches) {
        for (final el in selectElements(root, b.trim())) {
          if (seen.add(el)) out.add(el);
        }
      }
      return out;
    }

    final parsed = _parseSteps(expr);
    if (parsed.steps.isEmpty) return [root];

    var current = <dom.Element>[root];
    for (final step in parsed.steps) {
      final next = <dom.Element>[];
      final seen = <dom.Element>{};
      for (final node in current) {
        for (final candidate in _applyStep(node, step)) {
          if (seen.add(candidate)) next.add(candidate);
        }
      }
      current = next;
      if (current.isEmpty) break;
    }
    return current;
  }

  /// Evaluate [rawXPath] to extracted string(s) (handles `/@attr`, `/text()`,
  /// `//text()`, or element text / innerHtml).
  static List<String> selectStrings(
    dom.Element? root,
    String rawXPath, {
    bool preserveHtml = false,
  }) {
    if (root == null) return const [];
    final expr = stripPrefix(rawXPath);
    if (expr.isEmpty) return const [];

    final branches = _splitTopLevel(expr, '|');
    if (branches.length > 1) {
      final out = <String>[];
      for (final b in branches) {
        out.addAll(selectStrings(root, b.trim(), preserveHtml: preserveHtml));
      }
      return out;
    }

    final parsed = _parseSteps(expr);
    final elements = parsed.steps.isEmpty
        ? [root]
        : _runSteps(root, parsed.steps);
    if (elements.isEmpty) return const [];

    final attr = parsed.terminalAttr;
    if (attr != null) {
      return [
        for (final el in elements)
          if ((el.attributes[attr]?.trim() ?? '').isNotEmpty)
            el.attributes[attr]!.trim(),
      ];
    }
    if (parsed.terminalText) {
      final out = <String>[];
      for (final el in elements) {
        if (parsed.deepText) {
          final t = el.text.trim();
          if (t.isNotEmpty) out.add(t);
        } else {
          final own = StringBuffer();
          for (final n in el.nodes) {
            if (n is dom.Text) own.write(n.text);
          }
          final t = own.toString().trim();
          if (t.isNotEmpty) {
            out.add(t);
          } else if (el.text.trim().isNotEmpty) {
            out.add(el.text.trim());
          }
        }
      }
      return out;
    }
    return [
      for (final el in elements)
        (preserveHtml ? el.innerHtml : el.text).trim(),
    ].where((s) => s.isNotEmpty).toList();
  }

  static String selectString(
    dom.Element? root,
    String rawXPath, {
    bool preserveHtml = false,
    String separator = '\n',
  }) {
    final values = selectStrings(root, rawXPath, preserveHtml: preserveHtml);
    return values.join(separator).trim();
  }

  static List<dom.Element> _runSteps(dom.Element root, List<_XPathStep> steps) {
    var current = <dom.Element>[root];
    for (final step in steps) {
      final next = <dom.Element>[];
      final seen = <dom.Element>{};
      for (final node in current) {
        for (final candidate in _applyStep(node, step)) {
          if (seen.add(candidate)) next.add(candidate);
        }
      }
      current = next;
      if (current.isEmpty) break;
    }
    return current;
  }

  static ({
    List<_XPathStep> steps,
    String? terminalAttr,
    bool terminalText,
    bool deepText,
  })
  _parseSteps(String rawExpr) {
    var expr = rawExpr.trim();
    // Strip wrapping parentheses `((...))`
    while (expr.startsWith('(') && expr.endsWith(')')) {
      expr = expr.substring(1, expr.length - 1).trim();
    }

    String? terminalAttr;
    var terminalText = false;
    var deepText = false;

    // Extract terminal `/@attr` or `/text()` or `//text()`
    final attrMatch = RegExp(r'/@([A-Za-z0-9_:-]+)$').firstMatch(expr);
    if (attrMatch != null) {
      terminalAttr = attrMatch.group(1);
      expr = expr.substring(0, attrMatch.start).trim();
    } else if (expr.endsWith('//text()')) {
      terminalText = true;
      deepText = true;
      expr = expr.substring(0, expr.length - 8).trim();
    } else if (expr.endsWith('/text()')) {
      terminalText = true;
      expr = expr.substring(0, expr.length - 7).trim();
    } else if (expr.endsWith('/node()')) {
      expr = expr.substring(0, expr.length - 7).trim();
    } else if (expr == 'text()') {
      terminalText = true;
      expr = '';
    } else if (expr.startsWith('@') && !expr.contains('/')) {
      terminalAttr = expr.substring(1).trim();
      expr = '';
    }

    final steps = <_XPathStep>[];
    var i = 0;
    final len = expr.length;
    while (i < len) {
      var descendant = false;
      if (expr.startsWith('//', i)) {
        descendant = true;
        i += 2;
      } else if (expr[i] == '/') {
        i += 1;
      }
      if (i >= len) break;

      final start = i;
      var bracketDepth = 0;
      var quote = '';
      while (i < len) {
        final ch = expr[i];
        if (quote.isNotEmpty) {
          if (ch == quote) quote = '';
        } else if (ch == "'" || ch == '"') {
          quote = ch;
        } else if (ch == '[') {
          bracketDepth++;
        } else if (ch == ']') {
          if (bracketDepth > 0) bracketDepth--;
        } else if (ch == '/' && bracketDepth == 0) {
          break;
        }
        i++;
      }
      final rawStep = expr.substring(start, i).trim();
      if (rawStep.isEmpty || rawStep == '.') continue;
      steps.add(_parseSingleStep(rawStep, descendant: descendant));
    }

    return (
      steps: steps,
      terminalAttr: terminalAttr,
      terminalText: terminalText,
      deepText: deepText,
    );
  }

  static _XPathStep _parseSingleStep(
    String rawStep, {
    required bool descendant,
  }) {
    final predicates = <String>[];
    final tagEnd = rawStep.indexOf('[');
    final tag = (tagEnd < 0 ? rawStep : rawStep.substring(0, tagEnd)).trim();

    if (tagEnd >= 0) {
      var i = tagEnd;
      while (i < rawStep.length) {
        if (rawStep[i] != '[') {
          i++;
          continue;
        }
        final start = i + 1;
        var depth = 1;
        var quote = '';
        i++;
        while (i < rawStep.length && depth > 0) {
          final ch = rawStep[i];
          if (quote.isNotEmpty) {
            if (ch == quote) quote = '';
          } else if (ch == "'" || ch == '"') {
            quote = ch;
          } else if (ch == '[') {
            depth++;
          } else if (ch == ']') {
            depth--;
          }
          i++;
        }
        final pred = rawStep.substring(start, i - 1).trim();
        if (pred.isNotEmpty) predicates.add(pred);
      }
    }

    return _XPathStep(
      tag: tag.isEmpty ? '*' : tag,
      descendant: descendant,
      predicates: predicates,
    );
  }

  static List<dom.Element> _applyStep(dom.Element node, _XPathStep step) {
    if (step.tag == '..') {
      return node.parent != null ? [node.parent!] : const [];
    }

    final tagLower = step.tag.toLowerCase();
    final isWildcard = tagLower == '*' || tagLower == 'node()';
    final candidates = <dom.Element>[];

    if (step.descendant) {
      void collect(dom.Element el, {required bool includeSelf}) {
        if (includeSelf &&
            (isWildcard || el.localName?.toLowerCase() == tagLower)) {
          candidates.add(el);
        }
        for (final child in el.children) {
          collect(child, includeSelf: true);
        }
      }

      collect(node, includeSelf: false);
      // Fallback: if searching from a fragment root matching itself
      if (candidates.isEmpty &&
          (isWildcard || node.localName?.toLowerCase() == tagLower)) {
        candidates.add(node);
      }
    } else {
      for (final child in node.children) {
        if (isWildcard || child.localName?.toLowerCase() == tagLower) {
          candidates.add(child);
        }
      }
    }

    var filtered = candidates;
    for (final pred in step.predicates) {
      filtered = _applyPredicate(filtered, pred);
      if (filtered.isEmpty) break;
    }
    return filtered;
  }

  static List<dom.Element> _applyPredicate(
    List<dom.Element> nodes,
    String pred,
  ) {
    if (nodes.isEmpty) return const [];
    final p = pred.trim();

    // 1. Numeric index `[1]` (1-based in XPath!)
    final numIdx = int.tryParse(p);
    if (numIdx != null) {
      final zeroIdx = numIdx - 1;
      if (zeroIdx >= 0 && zeroIdx < nodes.length) return [nodes[zeroIdx]];
      return const [];
    }

    // 2. `[last()]` or `[last()-N]`
    if (p == 'last()') return [nodes.last];
    final lastMinus = RegExp(r'^last\(\)\s*-\s*(\d+)$').firstMatch(p);
    if (lastMinus != null) {
      final offset = int.parse(lastMinus.group(1)!);
      final idx = nodes.length - 1 - offset;
      if (idx >= 0 && idx < nodes.length) return [nodes[idx]];
      return const [];
    }

    // 3. `[position() > N]` / `>=` / `<` / `<=` / `=`
    final posMatch = RegExp(
      r'^position\(\)\s*(>=|<=|>|<|=|!=)\s*(\d+)$',
    ).firstMatch(p);
    if (posMatch != null) {
      final op = posMatch.group(1)!;
      final rhs = int.parse(posMatch.group(2)!);
      return [
        for (var i = 0; i < nodes.length; i++)
          if (_compareInt(i + 1, op, rhs)) nodes[i],
      ];
    }

    return [
      for (var i = 0; i < nodes.length; i++)
        if (_evalBooleanPredicate(nodes[i], p, i + 1, nodes.length)) nodes[i],
    ];
  }

  static bool _evalBooleanPredicate(
    dom.Element el,
    String rawPred,
    int pos1Based,
    int total,
  ) {
    final p = rawPred.trim();
    if (p.isEmpty) return true;

    // `or` has lower precedence than `and`
    final orParts = _splitKeyword(p, 'or');
    if (orParts.length > 1) {
      return orParts.any(
        (part) => _evalBooleanPredicate(el, part, pos1Based, total),
      );
    }

    final andParts = _splitKeyword(p, 'and');
    if (andParts.length > 1) {
      return andParts.every(
        (part) => _evalBooleanPredicate(el, part, pos1Based, total),
      );
    }

    // `not(...)`
    if (p.startsWith('not(') && p.endsWith(')')) {
      return !_evalBooleanPredicate(
        el,
        p.substring(4, p.length - 1),
        pos1Based,
        total,
      );
    }

    // `contains(target, 'needle')`
    final containsMatch = RegExp(
      r'''^contains\(\s*([^,]+?)\s*,\s*['"]([^'"]*)['"]\s*\)$''',
    ).firstMatch(p);
    if (containsMatch != null) {
      final lhs = _readPredicateTarget(el, containsMatch.group(1)!);
      final needle = containsMatch.group(2)!;
      return lhs.contains(needle);
    }

    // `starts-with(target, 'prefix')`
    final startsMatch = RegExp(
      r'''^starts-with\(\s*([^,]+?)\s*,\s*['"]([^'"]*)['"]\s*\)$''',
    ).firstMatch(p);
    if (startsMatch != null) {
      final lhs = _readPredicateTarget(el, startsMatch.group(1)!);
      final prefix = startsMatch.group(2)!;
      return lhs.startsWith(prefix);
    }

    // `target = 'val'` or `target != 'val'`
    final eqMatch = RegExp(
      r'''^(.+?)\s*(!=|=)\s*['"]([^'"]*)['"]$''',
    ).firstMatch(p);
    if (eqMatch != null) {
      final lhs = _readPredicateTarget(el, eqMatch.group(1)!);
      final op = eqMatch.group(2)!;
      final rhs = eqMatch.group(3)!;
      return op == '=' ? lhs == rhs : lhs != rhs;
    }

    // `position()` comparison inside compound predicate
    final posMatch = RegExp(
      r'^position\(\)\s*(>=|<=|>|<|=|!=)\s*(\d+)$',
    ).firstMatch(p);
    if (posMatch != null) {
      return _compareInt(
        pos1Based,
        posMatch.group(1)!,
        int.parse(posMatch.group(2)!),
      );
    }

    // Attribute existence `[@href]`
    if (p.startsWith('@')) {
      final attr = p.substring(1).trim();
      return el.attributes.containsKey(attr) &&
          (el.attributes[attr]?.trim().isNotEmpty ?? false);
    }

    // Child tag existence `[a]` or `[div/a]`
    return selectElements(el, './$p').isNotEmpty;
  }

  static String _readPredicateTarget(dom.Element el, String rawTarget) {
    final t = rawTarget.trim();
    if (t == '.' || t == 'text()' || t == 'string(.)') {
      return el.text.trim();
    }
    if (t.startsWith('@')) {
      return el.attributes[t.substring(1).trim()] ?? '';
    }
    return selectString(el, './$t');
  }

  static bool _compareInt(int lhs, String op, int rhs) => switch (op) {
    '>' => lhs > rhs,
    '>=' => lhs >= rhs,
    '<' => lhs < rhs,
    '<=' => lhs <= rhs,
    '=' => lhs == rhs,
    '!=' => lhs != rhs,
    _ => false,
  };

  static List<String> _splitTopLevel(String input, String sep) {
    final out = <String>[];
    var depth = 0;
    var quote = '';
    var start = 0;
    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (quote.isNotEmpty) {
        if (ch == quote) quote = '';
      } else if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '[' || ch == '(') {
        depth++;
      } else if (ch == ']' || ch == ')') {
        if (depth > 0) depth--;
      } else if (ch == sep && depth == 0) {
        out.add(input.substring(start, i));
        start = i + 1;
      }
    }
    out.add(input.substring(start));
    return out;
  }

  static List<String> _splitKeyword(String input, String kw) {
    final out = <String>[];
    var depth = 0;
    var quote = '';
    var start = 0;
    final token = ' $kw ';
    for (var i = 0; i <= input.length - token.length; i++) {
      final ch = input[i];
      if (quote.isNotEmpty) {
        if (ch == quote) quote = '';
      } else if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '[' || ch == '(') {
        depth++;
      } else if (ch == ']' || ch == ')') {
        if (depth > 0) depth--;
      } else if (depth == 0 &&
          input.substring(i, i + token.length).toLowerCase() == token) {
        out.add(input.substring(start, i));
        start = i + token.length;
        i += token.length - 1;
      }
    }
    out.add(input.substring(start));
    return out;
  }
}

class _XPathStep {
  const _XPathStep({
    required this.tag,
    required this.descendant,
    required this.predicates,
  });

  final String tag;
  final bool descendant;
  final List<String> predicates;
}
