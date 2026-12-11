import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import '../models/archive_item.dart';
import '../models/media_mode.dart';
import '../models/source_models.dart';

/// Legado JSON Book Source adapter (inspired by AzukiReader / Legado).
///
/// Supports importing standard Legado `bookSources.json` objects or arrays,
/// evaluating JSONPath (`$.items`), CSS selector rules (`tag.class@attr`),
/// and regex cleanup rules (`##pattern##replacement`).
class LegadoSourceAdapter {
  LegadoSourceAdapter({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Normalize Legado 2.0 / 笔书阁 flat fields into standard Legado 3.0 nested rule maps
  /// so both legacy v2 and modern v3 book sources execute cleanly.
  static Map<String, dynamic> normalizeV2ToV3(Map<String, dynamic> raw) {
    final normalized = Map<String, dynamic>.from(raw);
    if ((normalized['searchUrl'] == null ||
            normalized['searchUrl'].toString().trim().isEmpty) &&
        normalized['ruleSearchUrl'] != null) {
      normalized['searchUrl'] = normalized['ruleSearchUrl']
          .toString()
          .replaceAll('searchKey', '{{key}}')
          .replaceAll('searchPage', '{{page}}');
    }
    if ((normalized['exploreUrl'] == null ||
            normalized['exploreUrl'].toString().trim().isEmpty) &&
        normalized['ruleFindUrl'] != null) {
      normalized['exploreUrl'] = normalized['ruleFindUrl'];
    }
    if (normalized['ruleSearch'] is! Map &&
        (normalized.containsKey('ruleSearchList') ||
            normalized.containsKey('ruleSearchName'))) {
      normalized['ruleSearch'] = {
        'bookList': normalized['ruleSearchList'] ?? '',
        'name': normalized['ruleSearchName'] ?? '',
        'author': normalized['ruleSearchAuthor'] ?? '',
        'bookUrl': normalized['ruleSearchNoteUrl'] ?? '',
        'coverUrl': normalized['ruleSearchCoverUrl'] ?? '',
        'intro': normalized['ruleSearchIntroduce'] ?? '',
        'lastChapter': normalized['ruleSearchLastChapter'] ?? '',
      };
    }
    if (normalized['ruleExplore'] is! Map &&
        normalized.containsKey('ruleFindList')) {
      normalized['ruleExplore'] = {
        'bookList': normalized['ruleFindList'] ?? '',
        'name': normalized['ruleFindName'] ?? normalized['ruleSearchName'] ?? '',
        'author':
            normalized['ruleFindAuthor'] ?? normalized['ruleSearchAuthor'] ?? '',
        'bookUrl':
            normalized['ruleFindNoteUrl'] ??
            normalized['ruleSearchNoteUrl'] ??
            '',
        'coverUrl':
            normalized['ruleFindCoverUrl'] ??
            normalized['ruleSearchCoverUrl'] ??
            '',
        'intro': normalized['ruleFindIntroduce'] ?? '',
      };
    }
    if (normalized['ruleBookInfo'] is! Map &&
        (normalized.containsKey('ruleBookName') ||
            normalized.containsKey('ruleChapterUrl'))) {
      normalized['ruleBookInfo'] = {
        'name': normalized['ruleBookName'] ?? '',
        'author': normalized['ruleBookAuthor'] ?? '',
        'intro': normalized['ruleIntroduce'] ?? '',
        'coverUrl': normalized['ruleCoverUrl'] ?? '',
        'tocUrl': normalized['ruleChapterUrl'] ?? '',
      };
    }
    if (normalized['ruleToc'] is! Map &&
        normalized.containsKey('ruleChapterList')) {
      normalized['ruleToc'] = {
        'chapterList': normalized['ruleChapterList'] ?? '',
        'chapterName': normalized['ruleChapterName'] ?? '',
        'chapterUrl': normalized['ruleContentUrl'] ?? '',
      };
    }
    if (normalized['ruleContent'] is! Map &&
        normalized.containsKey('ruleBookContent')) {
      normalized['ruleContent'] = {
        'content': normalized['ruleBookContent'] ?? '',
        'nextContentUrl': normalized['ruleContentUrlNext'] ?? '',
      };
    }
    return normalized;
  }

  /// Convert a single Legado 2.0/3.0 or 笔书阁 JSON bookSource object into a unified SourceDefinition.
  static SourceDefinition fromLegadoJson(
    Map<String, dynamic> raw, {
    String? originUrl,
    String? subscriptionName,
  }) {
    final normalized = normalizeV2ToV3(raw);
    final name = normalized['bookSourceName']?.toString().trim();
    final url = normalized['bookSourceUrl']?.toString().trim() ?? '';
    final group = normalized['bookSourceGroup']?.toString().trim() ?? '';
    final comment = normalized['bookSourceComment']?.toString().trim() ?? '';
    final rawType = normalized['bookSourceType'];
    final type = rawType is int
        ? rawType
        : (rawType?.toString().toUpperCase() == 'IMAGE'
              ? 2
              : int.tryParse(rawType?.toString() ?? '0') ?? 0);

    // Legado bookSourceType: 0 = text novel, 1 = audio book, 2 = image/manga
    final modes = type == 2 ? [MediaMode.manga] : [MediaMode.novel];
    final safeId =
        'legado_${url.isNotEmpty ? url.hashCode.abs() : (name ?? 'src').hashCode.abs()}';

    return SourceDefinition(
      id: safeId,
      name: (name != null && name.isNotEmpty) ? name : 'Legado 书源',
      protocol: SourceProtocol.legado,
      mediaModes: modes,
      version: '1.0.0',
      author: group.isNotEmpty ? group : 'Legado / 笔书阁',
      description: comment.isNotEmpty
          ? comment
          : (url.isNotEmpty ? url : 'Legado JSON 规则书源'),
      enabled: normalized['enabled'] as bool? ?? true,
      mature:
          group.contains('18') ||
          group.toLowerCase().contains('nsfw') ||
          group.contains('成人'),
      originUrl: originUrl,
      subscriptionName: subscriptionName,
      config: normalized,
      importedAt: DateTime.now(),
    );
  }

  /// Evaluate a simple JSONPath expression like `$.data.items` or `$.title`.
  static dynamic evalJsonPath(dynamic root, String rule) {
    final clean = rule.trim();
    if (!clean.startsWith(r'$')) return null;
    final path = clean.substring(1).replaceFirst(RegExp(r'^\.'), '');
    if (path.isEmpty) return root;

    dynamic current = root;
    for (final segment in path.split('.')) {
      if (current == null) return null;
      final indexMatch = RegExp(r'^([^\[]+)\[(\d+)\]$').firstMatch(segment);
      if (indexMatch != null) {
        final key = indexMatch.group(1)!;
        final idx = int.parse(indexMatch.group(2)!);
        if (current is Map && current.containsKey(key)) {
          current = current[key];
          if (current is List && idx < current.length) {
            current = current[idx];
          } else {
            return null;
          }
        } else {
          return null;
        }
      } else if (current is Map && current.containsKey(segment)) {
        current = current[segment];
      } else {
        return null;
      }
    }
    return current;
  }

  /// Evaluate a CSS selector rule with optional `@attr` / `@text` / `##regex##rep`.
  static String evalHtmlRule(dom.Element element, String rule) {
    var expr = rule.trim();
    if (expr.isEmpty) return '';

    String? regexPattern;
    String regexReplacement = '';
    if (expr.contains('##')) {
      final parts = expr.split('##');
      expr = parts[0].trim();
      if (parts.length > 1) regexPattern = parts[1];
      if (parts.length > 2) regexReplacement = parts[2];
    }

    String attr = 'text';
    if (expr.contains('@')) {
      final idx = expr.lastIndexOf('@');
      attr = expr.substring(idx + 1).trim();
      expr = expr.substring(0, idx).trim();
    }

    final target = expr.isEmpty ? element : element.querySelector(expr);
    if (target == null) return '';

    var result = switch (attr) {
      'text' || 'textNodes' => target.text.trim(),
      'html' => target.innerHtml.trim(),
      _ => target.attributes[attr]?.trim() ?? '',
    };

    if (regexPattern != null && regexPattern.isNotEmpty) {
      result = result.replaceAll(RegExp(regexPattern), regexReplacement);
    }
    return result;
  }

  /// Execute a real search request against a Legado bookSource (for JSON/HTML rules).
  Future<List<MediaArchiveItem>> search(
    SourceDefinition source,
    String keyword, {
    int page = 1,
  }) async {
    final rawSearchUrl = source.config['searchUrl']?.toString().trim() ?? '';
    final baseUrl = source.config['bookSourceUrl']?.toString().trim() ?? '';
    if (rawSearchUrl.isEmpty ||
        baseUrl.contains('example.invalid') ||
        rawSearchUrl.contains('example.invalid')) {
      return const [];
    }
    if (rawSearchUrl.startsWith('@js:')) {
      throw const FormatException('该书源使用动态 JS 搜索脚本，请在已启用 JS 运行时的环境中执行');
    }

    final resolvedUrl = rawSearchUrl
        .split(',')
        .first
        .replaceAll('{{key}}', Uri.encodeQueryComponent(keyword))
        .replaceAll('{{page}}', page.toString())
        .replaceAll('{{searchPage}}', page.toString());

    final uri = resolvedUrl.startsWith('http')
        ? Uri.parse(resolvedUrl)
        : Uri.parse(baseUrl).resolve(resolvedUrl);

    final response = await _client
        .get(uri, headers: {'User-Agent': 'OmniArchive/0.1', ...source.defaultHeaders})
        .timeout(const Duration(seconds: 15));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw FormatException('Legado 书源请求失败（HTTP ${response.statusCode}）');
    }

    final ruleSearch = source.config['ruleSearch'];
    if (ruleSearch is! Map) return const [];
    final listRule = ruleSearch['bookList']?.toString().trim() ?? '';
    if (listRule.isEmpty) return const [];

    final items = <MediaArchiveItem>[];
    if (listRule.startsWith(r'$')) {
      final decoded = jsonDecode(response.body);
      final list = evalJsonPath(decoded, listRule);
      if (list is List) {
        var i = 1;
        for (final entry in list) {
          final name =
              evalJsonPath(entry, ruleSearch['name']?.toString() ?? '')
                  ?.toString()
                  .trim() ??
              '';
          if (name.isEmpty) continue;
          final author =
              evalJsonPath(entry, ruleSearch['author']?.toString() ?? '')
                  ?.toString()
                  .trim() ??
              '未知作者';
          final cover =
              evalJsonPath(entry, ruleSearch['coverUrl']?.toString() ?? '')
                  ?.toString()
                  .trim();
          final intro =
              evalJsonPath(entry, ruleSearch['intro']?.toString() ?? '')
                  ?.toString()
                  .trim() ??
              '';
          items.add(
            MediaArchiveItem(
              id: 'legado_${source.id}_${name.hashCode}_$i',
              numericCode: 10000 + i,
              mode: source.mediaModes.first,
              title: name,
              creator: author,
              sourceId: source.id,
              sourceLabel: source.name,
              description: intro,
              coverUrl: (cover != null && cover.isNotEmpty) ? cover : null,
            ),
          );
          i++;
        }
      }
    } else {
      final doc = html_parser.parse(response.body);
      final nodes = doc.querySelectorAll(listRule);
      var i = 1;
      for (final node in nodes) {
        final name = evalHtmlRule(node, ruleSearch['name']?.toString() ?? '');
        if (name.isEmpty) continue;
        final author = evalHtmlRule(
          node,
          ruleSearch['author']?.toString() ?? '',
        );
        final cover = evalHtmlRule(
          node,
          ruleSearch['coverUrl']?.toString() ?? '',
        );
        final intro = evalHtmlRule(node, ruleSearch['intro']?.toString() ?? '');
        items.add(
          MediaArchiveItem(
            id: 'legado_${source.id}_${name.hashCode}_$i',
            numericCode: 20000 + i,
            mode: source.mediaModes.first,
            title: name,
            creator: author.isNotEmpty ? author : '未知作者',
            sourceId: source.id,
            sourceLabel: source.name,
            description: intro,
            coverUrl: cover.isNotEmpty ? uri.resolve(cover).toString() : null,
          ),
        );
        i++;
      }
    }
    return items;
  }
}
