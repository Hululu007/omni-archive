import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../models/source_models.dart';
import 'android_js_bridge.dart';
import 'hpp_runtime_client.dart';
import 'html_xpath.dart';
import 'media_runtime_client.dart';
import 'wenku8_adapter.dart';

/// Pure-Dart standalone runtime for Android / iOS / Desktop when no local Node
/// dev server is attached.
///
/// Directly executes HTTP/JSON/HTML/XML protocols on-device with zero backend:
/// - MacCMS v10 / TVBox HTTP (`macCms`)
/// - Legado 2.0/3.0 & 笔书阁 JSON (`legado`, JSONPath + CSS + Regex rules)
/// - Wenku8 HTTP/Relay XML (`wenku8`)
/// - Kazumi Anime rules (`kazumi`, basic HTML search/detail/m3u8 sniffing)
class NativeDirectRuntime {
  NativeDirectRuntime({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;
  final Map<String, Map<String, String>> _hostCookies = {};

  static const _defaultUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  void _saveCookies(Uri uri, Map<String, String> responseHeaders) {
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return;
    final rawSetCookie = responseHeaders['set-cookie'];
    if (rawSetCookie == null || rawSetCookie.trim().isEmpty) return;
    // Split multiple Set-Cookie headers joined by `, ` without splitting on
    // `Expires=Thu, 01 Jan 1970 ...` dates.
    final parts = rawSetCookie.split(RegExp(r',(?=\s*[A-Za-z0-9_.~-]+=)'));
    final jar = _hostCookies.putIfAbsent(host, () => <String, String>{});
    for (final raw in parts) {
      final firstSeg = raw.split(';').first.trim();
      final eq = firstSeg.indexOf('=');
      if (eq <= 0) continue;
      final name = firstSeg.substring(0, eq).trim();
      final value = firstSeg.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      if (value.isEmpty ||
          raw.toLowerCase().contains('max-age=0')) {
        jar.remove(name);
      } else {
        jar[name] = value;
      }
    }
  }

  void _attachCookies(Uri uri, Map<String, String> headers) {
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return;
    final jar = _hostCookies[host];
    if (jar == null || jar.isEmpty) return;
    final hasCookie = headers.keys.any((k) => k.toLowerCase() == 'cookie');
    if (hasCookie) return;
    headers['Cookie'] = [
      for (final e in jar.entries) '${e.key}=${e.value}',
    ].join('; ');
  }

  /// Parses Legado request option blocks such as `{"method":"POST","body":"..."}`
  /// as well as relaxed JS-style single-quoted or bare-key blocks common in
  /// community bookSource collections (`{'method':'POST','charset':'gbk'}`).
  static Map<String, dynamic>? parseLegadoRequestOptions(String rawOpts) {
    final trimmed = rawOpts.trim();
    if (trimmed.isEmpty) return null;
    try {
      final strict = jsonDecode(trimmed);
      if (strict is Map) return Map<String, dynamic>.from(strict);
    } catch (_) {}

    // Convert single-quoted JS string literals to JSON double-quoted strings.
    final sb = StringBuffer();
    var inSingle = false;
    var inDouble = false;
    var escaped = false;
    for (var i = 0; i < trimmed.length; i++) {
      final ch = trimmed[i];
      if (inSingle) {
        if (escaped) {
          if (ch == "'") {
            sb.write("'");
          } else {
            sb.write(r'\');
            sb.write(ch);
          }
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == "'") {
          sb.write('"');
          inSingle = false;
        } else if (ch == '"') {
          sb.write(r'\"');
        } else {
          sb.write(ch);
        }
        continue;
      }
      if (inDouble) {
        sb.write(ch);
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inDouble = false;
        }
        continue;
      }
      if (ch == "'") {
        sb.write('"');
        inSingle = true;
      } else if (ch == '"') {
        sb.write('"');
        inDouble = true;
      } else {
        sb.write(ch);
      }
    }
    var normalized = sb.toString();
    // Quote bare object keys (e.g. `{method: "POST", body: "..."}`)
    normalized = normalized.replaceAllMapped(
      RegExp(r'([{,]\s*)([A-Za-z_][A-Za-z0-9_-]*)(\s*:)'),
      (m) => '${m.group(1)}"${m.group(2)}"${m.group(3)}',
    );
    // Remove trailing commas before `}` or `]`
    normalized = normalized.replaceAll(RegExp(r',\s*([}\]])'), r'$1');
    try {
      final relaxed = jsonDecode(normalized);
      if (relaxed is Map) return Map<String, dynamic>.from(relaxed);
    } catch (_) {}
    return null;
  }

  Future<String> _decodeResponseBytes(
    List<int> bytes,
    Map<String, String> responseHeaders,
  ) async {
    final ct = (responseHeaders['content-type'] ?? '').toLowerCase();
    final isGbkHeader =
        ct.contains('gbk') || ct.contains('gb2312') || ct.contains('gb18030');
    if (isGbkHeader && AndroidJsBridge.isSupported) {
      final gbk = await AndroidJsBridge.decodeGbk(bytes);
      if (gbk != null) return gbk;
    }
    final utf8Text = utf8.decode(bytes, allowMalformed: true);
    final headLen = utf8Text.length < 1200 ? utf8Text.length : 1200;
    final head = utf8Text.substring(0, headLen).toLowerCase();
    final isGbkMeta =
        head.contains('charset=gbk') ||
        head.contains('charset="gbk"') ||
        head.contains('charset=gb2312') ||
        head.contains('charset="gb2312"') ||
        head.contains('charset=gb18030');
    if (isGbkMeta && AndroidJsBridge.isSupported) {
      final gbk = await AndroidJsBridge.decodeGbk(bytes);
      if (gbk != null) return gbk;
    }
    return utf8Text;
  }

  Future<String> _httpGetText(
    String url, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 9),
  }) async {
    final uri = Uri.parse(url);
    final reqHeaders = <String, String>{'User-Agent': _defaultUa, ...headers};
    _attachCookies(uri, reqHeaders);
    final res = await _client
        .get(uri, headers: reqHeaders)
        .timeout(timeout);
    _saveCookies(uri, res.headers);
    if (res.statusCode < 200 || res.statusCode >= 400) {
      throw FormatException('HTTP ${res.statusCode}');
    }
    return _decodeResponseBytes(res.bodyBytes, res.headers);
  }

  Future<String> _httpRequestText(
    String rawSpec, {
    String? baseUrl,
    Map<String, String> defaultHeaders = const {},
    Duration timeout = const Duration(seconds: 9),
  }) async {
    var urlPart = rawSpec.trim();
    var method = 'GET';
    String? body;
    String? reqCharset;
    final headers = <String, String>{'User-Agent': _defaultUa, ...defaultHeaders};

    final commaMatch = RegExp(r',\s*\{').firstMatch(urlPart);
    if (commaMatch != null && commaMatch.start > 0) {
      final braceIdx = urlPart.indexOf('{', commaMatch.start);
      final optsStr = urlPart.substring(braceIdx).trim();
      urlPart = urlPart.substring(0, commaMatch.start).trim();
      final opts = parseLegadoRequestOptions(optsStr);
      if (opts != null) {
        if (opts['method'] != null) {
          method = opts['method'].toString().toUpperCase();
        }
        if (opts['body'] != null) {
          body = opts['body'].toString();
        }
        if (opts['charset'] != null) {
          reqCharset = opts['charset'].toString().trim();
        }
        if (opts['headers'] is Map) {
          for (final e in (opts['headers'] as Map).entries) {
            headers[e.key.toString()] = e.value.toString();
          }
        }
      }
    }

    final resolved = _resolveAbsUrl(urlPart, baseUrl);
    final uri = Uri.parse(resolved);
    _attachCookies(uri, headers);
    final http.Response res;
    if (method == 'POST') {
      final trimmedBody = (body ?? '').trim();
      final isJsonBody =
          trimmedBody.startsWith('{') || trimmedBody.startsWith('[');
      final csLower = (reqCharset ?? '').toLowerCase();
      final isGbkCs =
          csLower.contains('gbk') ||
          csLower.contains('gb2312') ||
          csLower.contains('gb18030');
      headers.putIfAbsent(
        'Content-Type',
        () => isJsonBody
            ? 'application/json; charset=utf-8'
            : (isGbkCs
                  ? 'application/x-www-form-urlencoded'
                  : 'application/x-www-form-urlencoded; charset=utf-8'),
      );
      // Pass raw bytes so `package:http` never fails on non-UTF8 charsets.
      res = await _client
          .post(uri, headers: headers, body: utf8.encode(body ?? ''))
          .timeout(timeout);
    } else {
      res = await _client
          .get(uri, headers: headers)
          .timeout(timeout);
    }
    _saveCookies(uri, res.headers);
    if (res.statusCode < 200 || res.statusCode >= 400) {
      throw FormatException('HTTP ${res.statusCode}');
    }
    return _decodeResponseBytes(res.bodyBytes, res.headers);
  }

  static String _resolveAbsUrl(String raw, String? baseUrl) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) return 'https:$trimmed';
    if (baseUrl != null && baseUrl.isNotEmpty) {
      try {
        return Uri.parse(baseUrl).resolve(trimmed).toString();
      } catch (_) {}
    }
    return trimmed;
  }

  // ============================================================================
  // 1. MACCMS v10 / TVBOX HTTP API (VIDEO & ANIME)
  // ============================================================================

  static final RegExp _matureCategoryRe = RegExp(
    r'伦理|福利|成人|里番|午夜|色情|情色|18\+|写真|美女|三级|无码|有码|av|nsfw|理论片',
    caseSensitive: false,
  );

  static bool isDirectPlayableStreamUrl(String url) {
    final lower = url.trim().toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return false;
    }
    return lower.contains('.m3u8') ||
        lower.contains('.mp4') ||
        lower.contains('.flv') ||
        lower.contains('.mkv') ||
        lower.contains('.webm') ||
        lower.contains('.ts?') ||
        lower.endsWith('.ts') ||
        lower.contains('/hls/') ||
        lower.contains('m3u8');
  }

  Future<Map<String, dynamic>> runMacCms({
    required String apiUrl,
    required String action,
    Map<String, dynamic> params = const {},
    Map<String, dynamic> config = const {},
  }) async {
    if (config['driver']?.toString() == 'xbpq') {
      return runXbpq(config: config, action: action, params: params);
    }

    final cleanApi = apiUrl.trim();
    if (cleanApi.isEmpty) {
      throw const FormatException('MacCMS 接口地址为空');
    }

    final allowedCats = <String>{
      if (config['categories'] is List)
        for (final c in config['categories'] as List)
          if (c.toString().trim().isNotEmpty) c.toString().trim(),
    };

    bool isTabAllowed(String label) {
      if (_matureCategoryRe.hasMatch(label)) return false;
      if (allowedCats.isEmpty) return true;
      return allowedCats.any((c) => label.contains(c) || c.contains(label));
    }

    bool isVodAllowed(Map<String, dynamic> item) {
      final tags = (item['tags'] as List? ?? const []).join(' ');
      final title = item['title']?.toString() ?? '';
      if (_matureCategoryRe.hasMatch('$tags $title')) return false;
      return true;
    }

    String buildUrl(Map<String, String> q) {
      final base = Uri.parse(cleanApi);
      return base
          .replace(queryParameters: {...base.queryParameters, ...q})
          .toString();
    }

    if (action == 'home') {
      final tabId = params['tabId']?.toString() ?? '';
      final page = (params['page'] ?? 1).toString();
      final listUrl = buildUrl({
        'ac': 'videolist',
        'pg': page,
        if (tabId.isNotEmpty) 't': tabId,
      });
      final catsUrl = buildUrl({'ac': 'list'});

      final results = await Future.wait([
        _httpGetText(listUrl),
        _httpGetText(catsUrl).catchError((_) => ''),
      ]);
      final listPayload = _parseMacCmsPayload(results[0]);
      final catPayload = results[1].isNotEmpty
          ? _parseMacCmsPayload(results[1])
          : listPayload;
      final rawTabs = catPayload.tabs.isNotEmpty
          ? catPayload.tabs
          : listPayload.tabs;
      final tabs = [
        for (final t in rawTabs)
          if (isTabAllowed(t['label'] ?? '')) t,
      ];
      final items = [
        for (final it in listPayload.items)
          if (isVodAllowed(it)) it,
      ];
      return {
        'tabs': tabs,
        'sectionTitle': tabs
            .where((t) => t['id'] == tabId)
            .map((t) => t['label'])
            .firstOrNull ?? '最新更新',
        'items': items,
      };
    }

    if (action == 'search') {
      final query = params['query']?.toString().trim() ?? '';
      if (query.isEmpty) return const {'items': <dynamic>[]};
      // Prefer `ac=detail` (returns full play URLs on most MacCMS v10 APIs),
      // falling back to `ac=videolist` and `ac=list` for older endpoints.
      Object? lastError;
      for (final ac in const ['detail', 'videolist', 'list']) {
        try {
          final raw = await _httpGetText(
            buildUrl({'ac': ac, 'wd': query}),
            timeout: const Duration(seconds: 10),
          );
          final parsed = _parseMacCmsPayload(raw);
          final clean = [
            for (final it in parsed.items)
              if (isVodAllowed(it)) it,
          ];
          if (clean.isNotEmpty) {
            return {'items': clean};
          }
        } catch (e) {
          lastError = e;
        }
      }
      if (lastError != null) throw lastError;
      return const {'items': <dynamic>[]};
    }

    if (action == 'detail') {
      final id = params['id']?.toString().trim() ?? '';
      final raw = await _httpGetText(buildUrl({'ac': 'detail', 'ids': id}));
      final parsed = _parseMacCmsPayload(raw);
      if (parsed.items.isEmpty) {
        throw const FormatException('MacCMS 未返回该剧集详情');
      }
      return parsed.items.first;
    }

    return const {};
  }

  // ============================================================================
  // 1B. TVBOX `type: 3` DECLARATIVE `csp_XBPQ` SCRAPER ENGINE
  // ============================================================================

  final Map<String, Map<String, dynamic>> _xbpqRuleCache = {};

  Future<Map<String, dynamic>> _resolveXbpqRule(
    Map<String, dynamic> config,
  ) async {
    if (config['xbpq'] is Map) {
      return Map<String, dynamic>.from(config['xbpq'] as Map);
    }
    final url = config['xbpqUrl']?.toString().trim() ?? '';
    if (url.isEmpty) {
      throw const FormatException('XBPQ 规则缺少配置内容');
    }
    final cached = _xbpqRuleCache[url];
    if (cached != null) return cached;
    final raw = await _httpGetText(url, timeout: const Duration(seconds: 12));
    final decoded = jsonDecode(raw.trim());
    if (decoded is! Map) {
      throw const FormatException('XBPQ 远程规则不是有效 JSON 对象');
    }
    final rule = Map<String, dynamic>.from(decoded);
    _xbpqRuleCache[url] = rule;
    return rule;
  }

  /// XBPQ `&&` before/after substring extraction (standard TVBox XBPQ DSL).
  List<String> _xbpqExtractAll(String source, String pattern) {
    final pat = pattern.trim();
    if (source.isEmpty || pat.isEmpty) return const [];
    final parts = pat.split('&&');
    if (parts.length < 2) return const [];
    final startTok = parts.first;
    final endTok = parts[1];
    final out = <String>[];
    var pos = 0;
    while (pos < source.length) {
      final s = startTok.isEmpty ? pos : source.indexOf(startTok, pos);
      if (s < 0) break;
      final bodyStart = s + startTok.length;
      final e = endTok.isEmpty
          ? source.length
          : source.indexOf(endTok, bodyStart);
      if (e < 0) break;
      final chunk = source.substring(bodyStart, e).trim();
      if (chunk.isNotEmpty) out.add(chunk);
      pos = e + endTok.length;
      if (startTok.isEmpty && endTok.isEmpty) break;
    }
    return out;
  }

  String _xbpqExtractFirst(String source, String pattern) {
    final list = _xbpqExtractAll(source, pattern);
    return list.isEmpty ? '' : list.first;
  }

  Future<Map<String, dynamic>> runXbpq({
    required Map<String, dynamic> config,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    final rule = await _resolveXbpqRule(config);
    final homeUrl = rule['主页url']?.toString().trim() ?? '';
    final headers = <String, String>{
      if (rule['请求头']?.toString().trim().isNotEmpty == true)
        'User-Agent': rule['请求头'].toString().trim(),
      if (homeUrl.isNotEmpty) 'Referer': homeUrl,
    };

    List<Map<String, dynamic>> parseCards(String html, String baseUrl, {bool isSearch = false}) {
      final arrayPat = (isSearch ? rule['搜索数组'] : null)?.toString().trim() ??
          rule['数组']?.toString().trim() ??
          '';
      final titlePat = (isSearch ? rule['搜索标题'] : null)?.toString().trim() ??
          rule['标题']?.toString().trim() ??
          'title="&&"';
      final urlPat = (isSearch ? rule['搜索链接'] : null)?.toString().trim() ??
          rule['链接']?.toString().trim() ??
          'href="&&"';
      final picPat = (isSearch ? rule['搜索图片'] : null)?.toString().trim() ??
          rule['图片']?.toString().trim() ??
          'data-original="&&"';
      final subPat = (isSearch ? rule['搜索副标题'] : null)?.toString().trim() ??
          rule['副标题']?.toString().trim() ??
          '';
      final urlPrefix = rule['链接前缀']?.toString() ?? '';
      final urlSuffix = rule['链接后缀']?.toString() ?? '';

      final blocks = arrayPat.isNotEmpty
          ? _xbpqExtractAll(html, arrayPat)
          : const <String>[];
      final out = <Map<String, dynamic>>[];
      for (final b in blocks) {
        final rawTitle = _xbpqExtractFirst(b, titlePat)
            .replaceAll(RegExp(r'<[^>]+>'), '')
            .trim();
        var rawHref = _xbpqExtractFirst(b, urlPat).trim();
        if (rawTitle.isEmpty || rawHref.isEmpty) continue;
        if (urlPrefix.isNotEmpty && !rawHref.startsWith('http')) {
          rawHref = '$urlPrefix$rawHref$urlSuffix';
        }
        final absUrl = _resolveAbsUrl(rawHref, baseUrl);
        final rawPic = _xbpqExtractFirst(b, picPat).trim();
        final badge = subPat.isNotEmpty
            ? _xbpqExtractFirst(b, subPat)
                .replaceAll(RegExp(r'<[^>]+>'), '')
                .trim()
            : '';
        out.add({
          'id': absUrl,
          'title': rawTitle,
          'cover': _resolveAbsUrl(rawPic, baseUrl),
          'badge': badge,
          'year': '',
          'rating': '',
          'description': '',
          'tags': const <String>[],
          'playlists': const <dynamic>[],
        });
      }
      return out;
    }

    if (action == 'home') {
      final catsRaw = rule['分类']?.toString().trim() ?? '';
      final tabs = <Map<String, String>>[];
      if (catsRaw.isNotEmpty) {
        for (final seg in catsRaw.split('#')) {
          final pair = seg.split(r'$');
          if (pair.length >= 2) {
            final lbl = pair[0].trim();
            final id = pair[1].trim();
            if (lbl.isNotEmpty && id.isNotEmpty && !_matureCategoryRe.hasMatch(lbl)) {
              tabs.add({'id': id, 'label': lbl});
            }
          }
        }
      }
      final tabId = params['tabId']?.toString() ?? '';
      final catTpl = rule['分类url']?.toString().trim() ?? '';
      final page = (params['page'] ?? 1).toString();
      var targetUrl = homeUrl;
      if (tabId.isNotEmpty && catTpl.isNotEmpty) {
        targetUrl = catTpl
            .replaceAll('{cateId}', tabId)
            .replaceAll('{catePg}', page)
            .replaceAll('{area}', '')
            .replaceAll('{by}', '')
            .replaceAll('{class}', '')
            .replaceAll('{lang}', '')
            .replaceAll('{letter}', '')
            .replaceAll('{year}', '')
            .split(';;')
            .first;
      }
      if (targetUrl.isEmpty) {
        return {'tabs': tabs, 'sectionTitle': 'XBPQ', 'items': const <dynamic>[]};
      }
      final html = await _httpGetText(targetUrl, headers: headers);
      return {
        'tabs': tabs,
        'sectionTitle': tabs
                .where((t) => t['id'] == tabId)
                .map((t) => t['label'])
                .firstOrNull ??
            '推荐',
        'items': parseCards(html, targetUrl),
      };
    }

    if (action == 'search') {
      final query = params['query']?.toString().trim() ?? '';
      final searchTpl = rule['搜索url']?.toString().trim() ?? '';
      if (query.isEmpty || searchTpl.isEmpty) {
        return const {'items': <dynamic>[]};
      }
      final targetUrl = searchTpl
          .replaceAll('{wd}', Uri.encodeQueryComponent(query))
          .replaceAll('{pg}', '1')
          .split(';;')
          .first;
      final abs = _resolveAbsUrl(targetUrl, homeUrl);
      final html = await _httpGetText(abs, headers: headers);
      return {'items': parseCards(html, abs, isSearch: true)};
    }

    if (action == 'detail') {
      final idUrl = params['id']?.toString().trim() ?? '';
      if (idUrl.isEmpty) throw const FormatException('XBPQ 详情地址为空');
      final html = await _httpGetText(idUrl, headers: headers);
      final lineNames = <String>[];
      final lineArrayPat = rule['线路数组']?.toString().trim() ?? '';
      final lineTitlePat = rule['线路标题']?.toString().trim() ?? '';
      if (lineArrayPat.isNotEmpty) {
        for (final lb in _xbpqExtractAll(html, lineArrayPat)) {
          final t = (lineTitlePat.isNotEmpty ? _xbpqExtractFirst(lb, lineTitlePat) : lb)
              .replaceAll(RegExp(r'<[^>]+>'), '')
              .trim();
          if (t.isNotEmpty) lineNames.add(t);
        }
      }
      final playArrayPat = rule['播放数组']?.toString().trim() ?? '';
      final playItemPat = rule['播放列表']?.toString().trim() ?? '<a&&/a>';
      final playTitlePat = rule['播放标题']?.toString().trim() ?? '>&&<';
      final playUrlPat = rule['播放链接']?.toString().trim() ?? 'href="&&"';
      final playPrefix = rule['播放链接前缀']?.toString() ?? '';

      final playBlocks = playArrayPat.isNotEmpty
          ? _xbpqExtractAll(html, playArrayPat)
          : [html];
      final playlists = <Map<String, dynamic>>[];
      for (var i = 0; i < playBlocks.length; i++) {
        final eps = <Map<String, dynamic>>[];
        final links = _xbpqExtractAll(playBlocks[i], playItemPat);
        for (var j = 0; j < links.length; j++) {
          final epTitle = _xbpqExtractFirst(links[j], playTitlePat)
              .replaceAll(RegExp(r'<[^>]+>'), '')
              .trim();
          var epHref = _xbpqExtractFirst(links[j], playUrlPat).trim();
          if (epHref.isEmpty) continue;
          if (playPrefix.isNotEmpty && !epHref.startsWith('http')) {
            epHref = '$playPrefix$epHref';
          }
          final absEp = _resolveAbsUrl(epHref, idUrl);
          eps.add({
            'id': absEp,
            'label': epTitle.isNotEmpty ? epTitle : '第${j + 1}集',
            'streamUrl': absEp,
          });
        }
        if (eps.isNotEmpty) {
          playlists.add({
            'id': 'xbpq_line_$i',
            'label': i < lineNames.length ? lineNames[i] : '播放线路 ${i + 1}',
            'episodes': eps,
          });
        }
      }
      final desc = rule['简介']?.toString().trim().isNotEmpty == true
          ? _xbpqExtractFirst(html, rule['简介'].toString())
                .replaceAll(RegExp(r'<[^>]+>'), '')
                .trim()
          : '';
      return {
        'id': idUrl,
        'title': '',
        'cover': '',
        'badge': '',
        'year': '',
        'rating': '',
        'description': desc,
        'tags': const <String>[],
        'playlists': playlists,
      };
    }

    return const {};
  }

  ({List<Map<String, String>> tabs, List<Map<String, dynamic>> items})
  _parseMacCmsPayload(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.startsWith('<')) {
      return _parseMacCmsXml(trimmed);
    }
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map) {
      throw const FormatException('MacCMS 返回了非 JSON 对象');
    }
    final tabs = <Map<String, String>>[];
    if (decoded['class'] is List) {
      for (final c in decoded['class'] as List) {
        if (c is! Map) continue;
        final id = c['type_id']?.toString() ?? '';
        final label = c['type_name']?.toString().trim() ?? '';
        if (id.isNotEmpty && label.isNotEmpty) {
          tabs.add({'id': id, 'label': label});
        }
      }
    }
    final items = <Map<String, dynamic>>[];
    if (decoded['list'] is List) {
      for (final v in decoded['list'] as List) {
        if (v is! Map) continue;
        items.add(_normalizeMacCmsVod(Map<String, dynamic>.from(v)));
      }
    }
    return (tabs: tabs, items: items);
  }

  ({List<Map<String, String>> tabs, List<Map<String, dynamic>> items})
  _parseMacCmsXml(String xmlText) {
    final doc = XmlDocument.parse(xmlText);
    final tabs = <Map<String, String>>[];
    for (final ty in doc.findAllElements('ty')) {
      final id = ty.getAttribute('id') ?? '';
      final label = ty.innerText.trim();
      if (id.isNotEmpty && label.isNotEmpty) {
        tabs.add({'id': id, 'label': label});
      }
    }
    final items = <Map<String, dynamic>>[];
    for (final v in doc.findAllElements('video')) {
      String textOf(String tag) =>
          v.findElements(tag).firstOrNull?.innerText.trim() ?? '';
      final ddList = v.findAllElements('dd').toList();
      final playFrom = ddList
          .map((d) => d.getAttribute('flag') ?? '默认线路')
          .join(r'$$$');
      final playUrl = ddList.map((d) => d.innerText.trim()).join(r'$$$');
      items.add(
        _normalizeMacCmsVod({
          'vod_id': textOf('id'),
          'vod_name': textOf('name'),
          'vod_pic': textOf('pic'),
          'vod_remarks': textOf('note'),
          'vod_year': textOf('year'),
          'type_name': textOf('type'),
          'vod_content': textOf('des'),
          'vod_play_from': playFrom,
          'vod_play_url': playUrl,
        }),
      );
    }
    return (tabs: tabs, items: items);
  }

  Map<String, dynamic> _normalizeMacCmsVod(Map<String, dynamic> v) {
    final rawDesc = (v['vod_content'] ?? v['vod_blurb'] ?? '')
        .toString()
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final playFroms = (v['vod_play_from'] ?? '')
        .toString()
        .split(r'$$$')
        .map((s) => s.trim())
        .toList();
    final playGroups = (v['vod_play_url'] ?? '')
        .toString()
        .split(r'$$$')
        .map((s) => s.trim())
        .toList();

    final playlists = <Map<String, dynamic>>[];
    for (var i = 0; i < playGroups.length; i++) {
      final group = playGroups[i];
      if (group.isEmpty) continue;
      final lineLabel =
          (i < playFroms.length && playFroms[i].isNotEmpty)
          ? playFroms[i]
          : '线路 ${i + 1}';
      final episodes = <Map<String, dynamic>>[];
      final parts = group.split('#');
      for (var j = 0; j < parts.length; j++) {
        final seg = parts[j].trim();
        if (seg.isEmpty) continue;
        final dollar = seg.indexOf(r'$');
        final epLabel = dollar >= 0 ? seg.substring(0, dollar).trim() : '第${j + 1}集';
        final epUrl = dollar >= 0 ? seg.substring(dollar + 1).trim() : seg;
        if (epUrl.isEmpty) continue;
        episodes.add({
          'id': epUrl,
          'label': epLabel.isNotEmpty ? epLabel : '第${j + 1}集',
          'streamUrl': epUrl,
        });
      }
      if (episodes.isNotEmpty) {
        playlists.add({
          'id': 'cms_line_$i',
          'label': lineLabel,
          'episodes': episodes,
        });
      }
    }

    // Keep pure direct-stream lines (.m3u8 / .mp4 / .flv) and strip unplayable
    // HTML webpage lines (e.g. `qq`, `youku`, `bfyun`, `lzyun`) whenever at least
    // one direct stream line exists!
    final directLines = [
      for (final p in playlists)
        if ((p['episodes'] as List).any(
          (e) => isDirectPlayableStreamUrl(e['streamUrl']?.toString() ?? ''),
        ))
          p,
    ];
    final effectivePlaylists =
        directLines.isNotEmpty ? directLines : playlists;

    // Prefer `.m3u8` HLS lines first among playable lines
    effectivePlaylists.sort((a, b) {
      final aHasM3u8 = (a['episodes'] as List).any(
        (e) => (e['streamUrl'] as String).toLowerCase().contains('.m3u8'),
      );
      final bHasM3u8 = (b['episodes'] as List).any(
        (e) => (e['streamUrl'] as String).toLowerCase().contains('.m3u8'),
      );
      if (aHasM3u8 == bHasM3u8) return 0;
      return aHasM3u8 ? -1 : 1;
    });

    final tags = <String>[
      if ((v['type_name'] ?? '').toString().trim().isNotEmpty)
        v['type_name'].toString().trim(),
      if ((v['vod_area'] ?? '').toString().trim().isNotEmpty)
        v['vod_area'].toString().trim(),
      if ((v['vod_year'] ?? '').toString().trim().isNotEmpty)
        v['vod_year'].toString().trim(),
    ];

    return {
      'id': (v['vod_id'] ?? '').toString(),
      'title': (v['vod_name'] ?? '未命名影片').toString().trim(),
      'cover': (v['vod_pic'] ?? '').toString().trim(),
      'badge': (v['vod_remarks'] ?? '').toString().trim(),
      'year': (v['vod_year'] ?? '').toString().trim(),
      'rating': (v['vod_score'] ?? '').toString().trim(),
      'description': rawDesc,
      'tags': tags,
      'playlists': effectivePlaylists,
    };
  }

  // ============================================================================
  // 2. WENKU8 DIRECT HTTP / RELAY XML
  // ============================================================================

  Future<String> runWenku8({
    required SourceDefinition source,
    required String wenkuAction,
  }) async {
    final transport = source.config['transport']?.toString().trim() ?? 'http_relay';
    final normalizedAction = wenkuAction.contains('&t=')
        ? wenkuAction
        : '$wenkuAction&t=0';

    if (transport == 'native_channel') {
      final text = await Wenku8SourceAdapter.legacyNativeChannel
          .invokeMethod<String>('request', {'action': normalizedAction});
      if (text == null || text.trim().isEmpty) {
        throw const FormatException('原生 Wenku8 通道未返回数据，请确认构建包含原生运行库或改用 HTTP 中继');
      }
      return text;
    }

    final baseUrl = source.config['baseUrl']?.toString().trim() ?? '';
    if (baseUrl.isEmpty) {
      throw const FormatException('请先在「源库 → 轻小说文库」填写接口或中转地址');
    }
    final method =
        source.config['method']?.toString().trim().toUpperCase() ?? 'POST';
    final encoded = base64Encode(utf8.encode(normalizedAction));
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final headers = <String, String>{
      'User-Agent': _defaultUa,
      ...source.defaultHeaders,
    };
    final http.Response res;
    if (method == 'GET') {
      final base = Uri.parse(baseUrl);
      final uri = base.replace(
        queryParameters: {
          ...base.queryParameters,
          'request': encoded,
          'appver': '1.30',
          'timetoken': '$nowMs',
        },
      );
      res = await _client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 18));
    } else {
      headers.putIfAbsent(
        'Content-Type',
        () => 'application/x-www-form-urlencoded; charset=utf-8',
      );
      res = await _client
          .post(
            Uri.parse(baseUrl),
            headers: headers,
            body:
                '&appver=1.30&request=${Uri.encodeQueryComponent(encoded)}&timetoken=$nowMs',
          )
          .timeout(const Duration(seconds: 18));
    }
    if (res.statusCode < 200 || res.statusCode >= 400) {
      throw FormatException('文库接口返回 HTTP ${res.statusCode}');
    }
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  // ============================================================================
  // 3. LEGADO 2.0 / 3.0 & 笔书阁 PURE-DART RUNTIME (NOVEL & MANGA)
  // ============================================================================

  Map<String, String> _legadoHeaders(Map<String, dynamic> cfg) {
    final raw = cfg['header']?.toString().trim() ?? '';
    if (raw.isEmpty) return const {};
    final m = parseLegadoRequestOptions(raw);
    if (m != null) {
      return {
        for (final e in m.entries) e.key: e.value.toString(),
      };
    }
    return const {};
  }

  List<({String label, String url})> _parseLegadoExploreTabs(
    Map<String, dynamic> cfg,
  ) {
    final raw = cfg['exploreUrl']?.toString().trim() ?? '';
    if (raw.isEmpty) return const [];
    final tabs = <({String label, String url})>[];
    if (raw.startsWith('[')) {
      try {
        final arr = jsonDecode(raw);
        if (arr is List) {
          for (final e in arr) {
            if (e is Map && (e['url']?.toString().trim().isNotEmpty ?? false)) {
              tabs.add((
                label: e['title']?.toString().trim() ?? '发现',
                url: e['url'].toString().trim(),
              ));
            }
          }
          return tabs;
        }
      } catch (_) {}
    }
    for (final line in raw.split(RegExp(r'\r?\n|&&'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final idx = trimmed.indexOf('::');
      if (idx > 0) {
        final label = trimmed.substring(0, idx).trim();
        final url = trimmed.substring(idx + 2).trim();
        if (url.isNotEmpty) tabs.add((label: label, url: url));
      } else if (trimmed.startsWith('http') || trimmed.startsWith('/')) {
        tabs.add((label: '发现', url: trimmed));
      }
    }
    return tabs;
  }

  Future<String> _maybeEvalJsSnippet(
    String value,
    String? rawRule, {
    required String baseUrl,
    required Map<String, dynamic> sourceConfig,
    String key = '',
    int page = 1,
  }) async {
    if (rawRule == null || !AndroidJsBridge.isSupported) return value;
    final trimmed = rawRule.trim();
    String? jsCode;
    final tagMatch = RegExp(
      r'<js>([\s\S]*?)</js>',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (tagMatch != null) {
      jsCode = tagMatch.group(1)?.trim();
    } else {
      final atJs = trimmed.indexOf('@js:');
      if (atJs >= 0) {
        jsCode = trimmed.substring(atJs + 4).trim();
      }
    }
    if (jsCode == null || jsCode.isEmpty) return value;
    try {
      return await AndroidJsBridge.evalLegadoJs(
        script: jsCode,
        result: value,
        baseUrl: baseUrl,
        source: sourceConfig,
        key: key,
        page: page,
      );
    } catch (_) {
      return value;
    }
  }

  Future<Map<String, dynamic>> runLegado({
    required Map<String, dynamic> config,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    final baseUrl = config['bookSourceUrl']?.toString().trim() ?? '';
    final headers = _legadoHeaders(config);

    if (action == 'explore') {
      final rawExplore = config['exploreUrl']?.toString().trim() ?? '';
      var effectiveConfig = config;
      if (AndroidJsBridge.isSupported &&
          (rawExplore.contains('<js>') || rawExplore.startsWith('@js:'))) {
        final evaluated = await _maybeEvalJsSnippet(
          '',
          rawExplore,
          baseUrl: baseUrl,
          sourceConfig: config,
        );
        if (evaluated.trim().isNotEmpty) {
          effectiveConfig = {...config, 'exploreUrl': evaluated};
        }
      }
      final tabs = _parseLegadoExploreTabs(effectiveConfig);
      if (tabs.isEmpty) {
        // Many Legado / 笔书阁 bookSource collections omit `exploreUrl` and
        // provide `searchUrl` only; fall back to `checkKeyWord` / popular term
        // so the Novel 3D bookshelf still populates live books automatically.
        final searchTpl = config['searchUrl']?.toString().trim() ?? '';
        if (searchTpl.isNotEmpty) {
          final searchRule = config['ruleSearch'] is Map
              ? Map<String, dynamic>.from(config['ruleSearch'] as Map)
              : const <String, dynamic>{};
          final seedKey =
              searchRule['checkKeyWord']?.toString().trim().isNotEmpty == true
              ? searchRule['checkKeyWord'].toString().trim()
              : '重生';
          final fallback = await runLegado(
            config: config,
            action: 'search',
            params: {'query': seedKey, 'page': params['page'] ?? 1},
          );
          return {
            'tabs': const <dynamic>[],
            'sectionTitle': config['bookSourceName'] ?? '书源精选',
            'items': fallback['items'] ?? const <dynamic>[],
          };
        }
        return {
          'tabs': const <dynamic>[],
          'sectionTitle': config['bookSourceName'] ?? '书源',
          'items': const <dynamic>[],
        };
      }
      final tabIdx = ((params['tabIndex'] as int?) ?? 0).clamp(0, tabs.length - 1);
      final page = (params['page'] ?? 1).toString();
      final tab = tabs[tabIdx];
      final targetUrl = tab.url.replaceAll('{{page}}', page);
      final raw = await _httpRequestText(targetUrl, baseUrl: baseUrl, defaultHeaders: headers);
      final rule = (config['ruleExplore'] is Map && (config['ruleExplore'] as Map).isNotEmpty)
          ? Map<String, dynamic>.from(config['ruleExplore'] as Map)
          : (config['ruleSearch'] is Map
                ? Map<String, dynamic>.from(config['ruleSearch'] as Map)
                : const <String, dynamic>{});
      final items = _extractLegadoBookList(raw, rule, baseUrl: baseUrl);
      return {
        'tabs': [
          for (var i = 0; i < tabs.length; i++) {'id': '$i', 'label': tabs[i].label},
        ],
        'sectionTitle': tab.label,
        'items': items,
      };
    }

    if (action == 'search') {
      final query = params['query']?.toString().trim() ?? '';
      var searchTpl = config['searchUrl']?.toString().trim() ?? '';
      if (query.isEmpty || searchTpl.isEmpty) return const {'items': <dynamic>[]};
      final pageNum = (params['page'] is int)
          ? params['page'] as int
          : int.tryParse(params['page']?.toString() ?? '1') ?? 1;
      final page = pageNum.toString();

      // If searchUrl itself starts with `@js:` or `<js>`, run QuickJS with
      // `key` and `page` bound first so dynamic search URL builders work!
      if (AndroidJsBridge.isSupported &&
          (searchTpl.startsWith('@js:') ||
              searchTpl.toLowerCase().startsWith('<js>'))) {
        final evaluated = await _maybeEvalJsSnippet(
          query,
          searchTpl,
          baseUrl: baseUrl,
          sourceConfig: config,
          key: query,
          page: pageNum,
        );
        if (evaluated.trim().isNotEmpty) {
          searchTpl = evaluated.trim();
        }
      }

      // Detect `"charset": "gbk"` / `'charset':'gbk'` inside searchUrl options
      final wantsGbk = RegExp(
        r'''["']?charset["']?\s*[:=]\s*["']?(?:gbk|gb2312|gb18030)''',
        caseSensitive: false,
      ).hasMatch(searchTpl);
      var encodedKey = Uri.encodeQueryComponent(query);
      if (wantsGbk && AndroidJsBridge.isSupported) {
        final gbkKey = await AndroidJsBridge.encodeGbkUrl(query);
        if (gbkKey != null && gbkKey.isNotEmpty) {
          encodedKey = gbkKey;
        }
      }
      // Avoid percent-encoding `{{key}}` when placed inside a JSON body string
      final commaMatch = RegExp(r',\s*\{').firstMatch(searchTpl);
      String targetUrl;
      if (commaMatch != null && commaMatch.start > 0) {
        final urlPart = searchTpl
            .substring(0, commaMatch.start)
            .replaceAll('{{key}}', encodedKey)
            .replaceAll('{{page}}', page);
        final optsPart = searchTpl.substring(commaMatch.start);
        final looksJsonBody =
            optsPart.contains(r'\"') ||
            optsPart.contains('application/json') ||
            optsPart.contains("application/json");
        final keyForOpts = looksJsonBody
            ? query.replaceAll('"', r'\"')
            : encodedKey;
        targetUrl =
            '$urlPart${optsPart.replaceAll('{{key}}', keyForOpts).replaceAll('{{page}}', page)}';
      } else {
        targetUrl = searchTpl
            .replaceAll('{{key}}', encodedKey)
            .replaceAll('{{page}}', page);
      }
      if (AndroidJsBridge.isSupported &&
          (targetUrl.contains('<js>') || targetUrl.contains('@js:'))) {
        targetUrl = await _maybeEvalJsSnippet(
          query,
          targetUrl,
          baseUrl: baseUrl,
          sourceConfig: config,
          key: query,
          page: pageNum,
        );
      }
      final raw = await _httpRequestText(targetUrl, baseUrl: baseUrl, defaultHeaders: headers);
      final rule = config['ruleSearch'] is Map
          ? Map<String, dynamic>.from(config['ruleSearch'] as Map)
          : const <String, dynamic>{};
      final items = _extractLegadoBookList(raw, rule, baseUrl: baseUrl);
      return {'items': items};
    }

    if (action == 'detail') {
      final bookUrl = params['id']?.toString().trim() ?? '';
      final raw = await _httpRequestText(bookUrl, baseUrl: baseUrl, defaultHeaders: headers);
      final infoRule = config['ruleBookInfo'] is Map
          ? Map<String, dynamic>.from(config['ruleBookInfo'] as Map)
          : const <String, dynamic>{};
      final tocRule = config['ruleToc'] is Map
          ? Map<String, dynamic>.from(config['ruleToc'] as Map)
          : const <String, dynamic>{};

      final title = _evalRuleString(raw, infoRule['name']?.toString(), baseUrl: bookUrl);
      final author = _evalRuleString(raw, infoRule['author']?.toString(), baseUrl: bookUrl);
      final intro = _evalRuleString(raw, infoRule['intro']?.toString(), baseUrl: bookUrl);
      final cover = _resolveAbsUrl(
        _evalRuleString(raw, infoRule['coverUrl']?.toString(), baseUrl: bookUrl),
        bookUrl,
      );

      var tocRaw = raw;
      var tocBase = bookUrl;
      final tocUrlExpr = infoRule['tocUrl']?.toString().trim() ?? '';
      if (tocUrlExpr.isNotEmpty) {
        final tocUrl = _resolveAbsUrl(
          _evalRuleString(raw, tocUrlExpr, baseUrl: bookUrl),
          bookUrl,
        );
        if (tocUrl.isNotEmpty && tocUrl != bookUrl) {
          tocRaw = await _httpRequestText(tocUrl, baseUrl: bookUrl, defaultHeaders: headers);
          tocBase = tocUrl;
        }
      }

      var chapters = _extractLegadoChapters(tocRaw, tocRule, baseUrl: tocBase);
      final rawChList = tocRule['chapterList']?.toString().trim() ?? '';
      if (chapters.isEmpty &&
          AndroidJsBridge.isSupported &&
          (rawChList.contains('<js>') || rawChList.contains('@js:'))) {
        final jsOut = await _maybeEvalJsSnippet(
          tocRaw,
          rawChList,
          baseUrl: tocBase,
          sourceConfig: config,
        );
        if (jsOut.trim().startsWith('[')) {
          try {
            final arr = jsonDecode(jsOut.trim());
            if (arr is List) {
              final nameKey = tocRule['chapterName']?.toString().trim() ?? '';
              final urlKey = tocRule['chapterUrl']?.toString().trim() ?? '';
              chapters = [
                for (final entry in arr)
                  if (entry is Map)
                    () {
                      final t = _evalJsonField(
                        entry,
                        nameKey.isNotEmpty ? nameKey : 'name',
                      );
                      final u = _resolveAbsUrl(
                        _evalJsonField(
                          entry,
                          urlKey.isNotEmpty ? urlKey : 'url',
                        ),
                        tocBase,
                      );
                      return {'id': u, 'title': t};
                    }(),
              ].where((c) => c['id']!.isNotEmpty && c['title']!.isNotEmpty).toList();
            }
          } catch (_) {}
        }
      }

      // Follow paginated TOC (`ruleToc.nextTocUrl`) across up to 12 pages
      final nextTocRule = tocRule['nextTocUrl']?.toString().trim() ?? '';
      if (nextTocRule.isNotEmpty && chapters.isNotEmpty) {
        final visitedToc = <String>{tocBase};
        final seenChUrls = <String>{for (final c in chapters) c['id'] ?? ''};
        var curRaw = tocRaw;
        var curUrl = tocBase;
        for (var p = 0; p < 12; p++) {
          final nextRaw = _evalRuleString(curRaw, nextTocRule, baseUrl: curUrl);
          final nextUrl = _resolveAbsUrl(nextRaw, curUrl);
          if (nextUrl.isEmpty ||
              nextUrl == curUrl ||
              !visitedToc.add(nextUrl)) {
            break;
          }
          try {
            curRaw = await _httpRequestText(
              nextUrl,
              baseUrl: curUrl,
              defaultHeaders: headers,
            );
            curUrl = nextUrl;
            final more = _extractLegadoChapters(curRaw, tocRule, baseUrl: curUrl);
            var added = 0;
            for (final c in more) {
              if (seenChUrls.add(c['id'] ?? '')) {
                chapters.add(c);
                added++;
              }
            }
            if (added == 0) break;
          } catch (_) {
            break;
          }
        }
      }

      return {
        'title': title,
        'author': author,
        'intro': intro,
        'cover': cover,
        'chapters': chapters,
      };
    }

    if (action == 'content') {
      final chapterUrl = params['chapterUrl']?.toString().trim() ?? '';
      final contentRule = config['ruleContent'] is Map
          ? Map<String, dynamic>.from(config['ruleContent'] as Map)
          : const <String, dynamic>{};
      final expr = contentRule['content']?.toString().trim() ?? '';
      final nextPageRule = contentRule['nextContentUrl']?.toString().trim() ?? '';
      final replaceRegex = contentRule['replaceRegex']?.toString().trim() ?? '';

      final allParagraphChunks = <String>[];
      final allImages = <String>[];
      final visitedPages = <String>{};
      var currentUrl = chapterUrl;

      for (var pageIdx = 0; pageIdx < 8; pageIdx++) {
        if (currentUrl.isEmpty || !visitedPages.add(currentUrl)) break;
        final raw = pageIdx == 0
            ? await _httpRequestText(
                currentUrl,
                baseUrl: baseUrl,
                defaultHeaders: headers,
              )
            : await _httpRequestText(
                currentUrl,
                baseUrl: chapterUrl,
                defaultHeaders: headers,
              ).catchError((_) => '');
        if (raw.isEmpty) break;

        var extracted = expr.isNotEmpty
            ? _evalRuleString(raw, expr, baseUrl: currentUrl, preserveHtml: true)
            : raw;
        if (expr.contains('<js>') || expr.contains('@js:')) {
          extracted = await _maybeEvalJsSnippet(
            extracted.isEmpty ? raw : extracted,
            expr,
            baseUrl: currentUrl,
            sourceConfig: config,
          );
        }
        allImages.addAll(_extractImgSrcs(extracted, baseUrl: currentUrl));
        var cleanChunk = _htmlToCleanParagraphs(extracted);
        if (replaceRegex.isNotEmpty) {
          cleanChunk = _applyRegexCleanup(cleanChunk, replaceRegex);
        }
        if (cleanChunk.isNotEmpty) {
          allParagraphChunks.add(cleanChunk);
        }

        if (nextPageRule.isEmpty) break;
        final nextRaw = _evalRuleString(raw, nextPageRule, baseUrl: currentUrl);
        final nextUrl = _resolveAbsUrl(nextRaw, currentUrl);
        if (nextUrl.isEmpty ||
            nextUrl == currentUrl ||
            visitedPages.contains(nextUrl) ||
            !_looksLikeSameChapterNextPage(chapterUrl, nextUrl)) {
          break;
        }
        currentUrl = nextUrl;
      }

      return {
        'content': allParagraphChunks.join('\n\n'),
        'images': allImages,
      };
    }

    return const {};
  }

  List<Map<String, dynamic>> _extractLegadoBookList(
    String raw,
    Map<String, dynamic> rule, {
    required String baseUrl,
  }) {
    final listRule = rule['bookList']?.toString().trim() ?? '';
    if (listRule.isEmpty) return const [];
    final items = <Map<String, dynamic>>[];

    final trimmed = raw.trim();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final json = jsonDecode(trimmed);
        final list = _evalJsonList(json, listRule);
        if (list.isNotEmpty) {
          for (final entry in list) {
            final name = _evalJsonField(entry, rule['name']?.toString());
            final bookUrl = _resolveAbsUrl(
              _evalJsonField(entry, rule['bookUrl']?.toString()),
              baseUrl,
            );
            if (name.isEmpty || bookUrl.isEmpty) continue;
            items.add({
              'id': bookUrl,
              'title': name,
              'author': _evalJsonField(entry, rule['author']?.toString()),
              'cover': _resolveAbsUrl(
                _evalJsonField(entry, rule['coverUrl']?.toString()),
                baseUrl,
              ),
              'intro': _evalJsonField(entry, rule['intro']?.toString()),
            });
          }
          return items;
        }
      } catch (_) {}
    }

    final doc = html_parser.parse(raw);
    final nodes = _selectHtmlNodes(doc.documentElement, listRule);
    for (final node in nodes) {
      final name = _evalNodeField(node, rule['name']?.toString());
      final bookUrl = _resolveAbsUrl(
        _evalNodeField(node, rule['bookUrl']?.toString()),
        baseUrl,
      );
      if (name.isEmpty || bookUrl.isEmpty) continue;
      items.add({
        'id': bookUrl,
        'title': name,
        'author': _evalNodeField(node, rule['author']?.toString()),
        'cover': _resolveAbsUrl(
          _evalNodeField(node, rule['coverUrl']?.toString()),
          baseUrl,
        ),
        'intro': _evalNodeField(node, rule['intro']?.toString()),
      });
    }
    return items;
  }

  List<Map<String, String>> _extractLegadoChapters(
    String raw,
    Map<String, dynamic> rule, {
    required String baseUrl,
  }) {
    final rawListRule = rule['chapterList']?.toString().trim() ?? '';
    if (rawListRule.isEmpty) return const [];
    final reverseOrder = rawListRule.startsWith('-');
    final listRule = (reverseOrder || rawListRule.startsWith('+'))
        ? rawListRule.substring(1).trim()
        : rawListRule;
    final out = <Map<String, String>>[];
    final trimmed = raw.trim();

    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final json = jsonDecode(trimmed);
        final list = _evalJsonList(json, listRule);
        if (list.isNotEmpty) {
          for (final entry in list) {
            final title = _evalJsonField(entry, rule['chapterName']?.toString());
            final url = _resolveAbsUrl(
              _evalJsonField(entry, rule['chapterUrl']?.toString()),
              baseUrl,
            );
            if (title.isNotEmpty && url.isNotEmpty) {
              out.add({'id': url, 'title': title});
            }
          }
          return reverseOrder ? out.reversed.toList() : out;
        }
      } catch (_) {}
    }

    final doc = html_parser.parse(raw);
    final nodes = _selectHtmlNodes(doc.documentElement, listRule);
    for (final node in nodes) {
      final title = _evalNodeField(node, rule['chapterName']?.toString());
      final url = _resolveAbsUrl(
        _evalNodeField(node, rule['chapterUrl']?.toString()),
        baseUrl,
      );
      if (title.isNotEmpty && url.isNotEmpty) {
        out.add({'id': url, 'title': title});
      }
    }
    return reverseOrder ? out.reversed.toList() : out;
  }

  // Enhanced Legado JSONPath + CSS/Legado-Chain + Regex evaluator
  String _stripJsonPrefix(String raw) {
    var s = raw.trim();
    if (s.toLowerCase().startsWith('@json:')) {
      s = s.substring(6).trim();
    }
    return s;
  }

  List<dynamic> _evalJsonList(dynamic root, String rawRule) {
    final cleaned = _stripJsonPrefix(rawRule.split('##').first.trim());
    for (final branch in cleaned.split('||')) {
      final expr = branch.trim();
      if (expr.isEmpty) continue;
      final val = _evalJsonPath(root, expr);
      if (val is List && val.isNotEmpty) return val;
    }
    return const [];
  }

  dynamic _evalJsonPath(dynamic root, String path) {
    var clean = _stripJsonPrefix(path);
    if (clean.isEmpty || clean == r'$' || clean == r'$.*' || clean == r'$[*]') {
      if (root is Map && (clean == r'$.*' || clean == r'$[*]')) {
        return root.values.toList();
      }
      return root;
    }

    // Handle recursive descent `$..key` or `$..key.*`
    if (clean.startsWith(r'$..')) {
      var tail = clean.substring(3).trim();
      var expandWildcard = false;
      if (tail.endsWith('.*') || tail.endsWith('[*]')) {
        expandWildcard = true;
        tail = tail.replaceFirst(RegExp(r'(\.\*|\[\*\])$'), '');
      }
      final collected = <dynamic>[];
      void walk(dynamic node) {
        if (node is Map) {
          if (node.containsKey(tail)) {
            final v = node[tail];
            if (expandWildcard && v is List) {
              collected.addAll(v);
            } else if (expandWildcard && v is Map) {
              collected.addAll(v.values);
            } else if (v != null) {
              collected.add(v);
            }
          }
          for (final v in node.values) {
            walk(v);
          }
        } else if (node is List) {
          for (final item in node) {
            walk(item);
          }
        }
      }

      walk(root);
      if (collected.isEmpty) return null;
      if (!expandWildcard && collected.length == 1) return collected.first;
      return collected;
    }

    if (clean.startsWith(r'$.')) {
      clean = clean.substring(2);
    } else if (clean.startsWith(r'$')) {
      clean = clean.substring(1);
    }
    if (clean.isEmpty) return root;

    dynamic cur = root;
    for (final seg in clean.split('.')) {
      if (cur == null || seg.isEmpty) return null;
      if (seg == '*' || seg == '[*]') {
        if (cur is List) return cur;
        if (cur is Map) return cur.values.toList();
        return null;
      }
      final bracket = RegExp(r'^([^\[]*)\[(\d+)\]$').firstMatch(seg);
      if (bracket != null) {
        final key = bracket.group(1)!;
        final idx = int.parse(bracket.group(2)!);
        if (key.isNotEmpty && cur is Map) cur = cur[key];
        if (cur is List && idx < cur.length) {
          cur = cur[idx];
        } else {
          return null;
        }
      } else if (cur is Map) {
        cur = cur[seg];
      } else {
        return null;
      }
    }
    return cur;
  }

  String _applyRegexCleanup(String value, String rawRule) {
    final parts = rawRule.split('##');
    if (parts.length < 2) return value;
    final pat = parts[1];
    final rep = parts.length >= 3 ? parts[2] : '';
    if (pat.isEmpty) return value;
    try {
      return value.replaceAll(RegExp(pat), rep).trim();
    } catch (_) {
      return value;
    }
  }

  String _evalJsonField(dynamic item, String? rawRule) {
    if (rawRule == null || rawRule.trim().isEmpty) return '';
    var rule = rawRule.trim();

    // Support URL/text templates like `http://host/info?id={{$.novelid}}` or `/book/{$.bookId}`
    if (rule.contains(r'{{$.') || rule.contains(r'{$.')) {
      var out = rule.replaceAllMapped(RegExp(r'\{\{(\$\.[^}]+)\}\}'), (m) {
        final v = _evalJsonPath(item, m.group(1)!);
        return v?.toString().trim() ?? '';
      });
      out = out.replaceAllMapped(RegExp(r'\{(\$\.[^}]+)\}'), (m) {
        final v = _evalJsonPath(item, m.group(1)!);
        return v?.toString().trim() ?? '';
      });
      return out.trim();
    }

    // Handle simple inline `@js:"prefix" + result` / `encodeURIComponent(result)`
    String? jsSuffix;
    final jsIdx = rule.indexOf('@js:');
    if (jsIdx >= 0) {
      jsSuffix = rule.substring(jsIdx + 4).trim();
      rule = rule.substring(0, jsIdx).trim();
    }
    final mainRule = _stripJsonPrefix(rule.split('##').first.trim());
    var str = '';
    for (final branch in mainRule.split('||')) {
      final b = branch.trim();
      if (b.isEmpty) continue;
      final val = _evalJsonPath(item, b);
      final candidate = val == null ? '' : val.toString().trim();
      if (candidate.isNotEmpty) {
        str = candidate;
        break;
      }
    }
    str = _applyRegexCleanup(str, rule);

    if (jsSuffix != null && str.isNotEmpty) {
      final concat = RegExp(
        r'''^["']([^"']+)["']\s*\+\s*(encodeURIComponent\()?result\)?''',
      ).firstMatch(jsSuffix);
      if (concat != null) {
        final prefix = concat.group(1)!;
        final encode = concat.group(2) != null;
        str = '$prefix${encode ? Uri.encodeComponent(str) : str}';
      }
    }
    return str;
  }

  /// Step-by-step Legado HTML selector evaluator supporting:
  /// - `||` fallback & `&&` union
  /// - `@` chain traversal (`class.grid@tag.tr`, `tag.td.0@tag.a`, `.co-by@p`)
  /// - Legado shorthand (`class.foo`, `id.bar`, `tag.a`) and standard CSS
  /// - Positive/negative indices (`a.1`, `span.-1`, `tag.div.12`, `class.intro.0`)
  /// - Exclude indices (`tag.p!0`, `li!0:1`)
  /// - Self-match fallback (`a` on an `<a>` element)
  List<dom.Element> _selectHtmlNodes(dom.Element? root, String rawRule) {
    if (root == null) return const [];
    var clean = rawRule.split('##').first.trim();
    if (clean.isEmpty) return [root];
    if (clean.startsWith('@css:')) {
      final css = clean.substring(5).trim();
      try {
        return root.querySelectorAll(css);
      } catch (_) {
        return const [];
      }
    }
    if (HtmlXPath.looksLikeXPath(clean)) {
      return HtmlXPath.selectElements(root, clean);
    }
    if (clean.startsWith('-') || clean.startsWith('+')) {
      clean = clean.substring(1).trim();
    }

    // Handle `||` fallback branches
    if (clean.contains('||')) {
      for (final branch in clean.split('||')) {
        final hits = _selectHtmlNodes(root, branch.trim());
        if (hits.isNotEmpty) return hits;
      }
      return const [];
    }

    // Handle `&&` union branches
    if (clean.contains('&&')) {
      final union = <dom.Element>[];
      for (final branch in clean.split('&&')) {
        union.addAll(_selectHtmlNodes(root, branch.trim()));
      }
      return union;
    }

    var current = <dom.Element>[root];
    for (final rawStep in clean.split('@')) {
      final step = rawStep.trim();
      if (step.isEmpty) continue;
      if (_legadoAttrTokens.contains(step) || step.startsWith('js:')) {
        break;
      }
      final next = <dom.Element>[];
      for (final el in current) {
        next.addAll(_evalSingleLegadoStep(el, step));
      }
      current = next;
      if (current.isEmpty) break;
    }
    return current;
  }

  static const Set<String> _legadoAttrTokens = {
    'text',
    'textNodes',
    'ownText',
    'html',
    'all',
    'href',
    'src',
    'alt',
    'title',
    'data-src',
    'data-original',
  };

  List<dom.Element> _evalSingleLegadoStep(dom.Element root, String step) {
    // 1. Parse optional `!0:1` exclude suffix
    Set<int>? excludedIndices;
    var expr = step;
    final exclMatch = RegExp(r'!(-?\d+(?::-?\d+)*)$').firstMatch(expr);
    if (exclMatch != null) {
      excludedIndices = {
        for (final p in exclMatch.group(1)!.split(':'))
          if (int.tryParse(p) != null) int.parse(p),
      };
      expr = expr.substring(0, exclMatch.start).trim();
    }

    // 2. Parse optional trailing `.0` / `.1` / `.-1` index
    int? pickIndex;
    final idxMatch = RegExp(r'\.(-?\d+)$').firstMatch(expr);
    if (idxMatch != null) {
      pickIndex = int.tryParse(idxMatch.group(1)!);
      expr = expr.substring(0, idxMatch.start).trim();
    }

    // 3. Convert Legado shorthand prefixes to CSS selector
    String css;
    if (expr.startsWith('class.')) {
      final cls = expr.substring(6).trim().split(RegExp(r'\s+')).first;
      css = '.$cls';
    } else if (expr.startsWith('id.')) {
      css = '#${expr.substring(3).trim()}';
    } else if (expr.startsWith('tag.')) {
      css = expr.substring(4).trim();
    } else if (expr == 'children') {
      return _applyLegadoIndices(root.children, pickIndex, excludedIndices);
    } else {
      css = expr;
    }
    if (css.isEmpty) return [root];

    List<dom.Element> hits;
    try {
      hits = root.querySelectorAll(css);
    } catch (_) {
      hits = const [];
    }

    // Legado self-matching fallback: e.g. `bookList: ".list-4 a"`, `bookUrl: "a@href"`
    if (hits.isEmpty && _elementMatchesSimpleCss(root, css)) {
      hits = [root];
    }

    return _applyLegadoIndices(hits, pickIndex, excludedIndices);
  }

  bool _elementMatchesSimpleCss(dom.Element el, String css) {
    final c = css.trim();
    if (c.isEmpty) return false;
    if (c.startsWith('.')) {
      return el.classes.contains(c.substring(1));
    }
    if (c.startsWith('#')) {
      return el.id == c.substring(1);
    }
    if (RegExp(r'^[a-zA-Z][a-zA-Z0-9]*$').hasMatch(c)) {
      return el.localName?.toLowerCase() == c.toLowerCase();
    }
    return false;
  }

  List<dom.Element> _applyLegadoIndices(
    List<dom.Element> list,
    int? pickIndex,
    Set<int>? excludedIndices,
  ) {
    if (list.isEmpty) return const [];
    var result = list;
    if (excludedIndices != null && excludedIndices.isNotEmpty) {
      final len = list.length;
      final normalizedExcl = {
        for (final i in excludedIndices) i < 0 ? len + i : i,
      };
      result = [
        for (var i = 0; i < len; i++)
          if (!normalizedExcl.contains(i)) list[i],
      ];
    }
    if (pickIndex != null) {
      final resolved = pickIndex < 0 ? result.length + pickIndex : pickIndex;
      if (resolved >= 0 && resolved < result.length) {
        return [result[resolved]];
      }
      return const [];
    }
    return result;
  }

  String _evalNodeField(
    dom.Element node,
    String? rawRule, {
    bool preserveHtml = false,
  }) {
    if (rawRule == null || rawRule.trim().isEmpty) return '';
    final rule = rawRule.trim();
    final main = rule.split('##').first.trim();

    // Support `||` fallback between field rules
    if (main.contains('||')) {
      for (final branch in main.split('||')) {
        final v = _evalSingleNodeField(
          node,
          branch.trim(),
          preserveHtml: preserveHtml,
        );
        if (v.isNotEmpty) return _applyRegexCleanup(v, rule);
      }
      return '';
    }

    // Support `&&` concatenation between field rules
    if (main.contains('&&')) {
      final parts = <String>[];
      for (final branch in main.split('&&')) {
        final v = _evalSingleNodeField(
          node,
          branch.trim(),
          preserveHtml: preserveHtml,
        );
        if (v.isNotEmpty) parts.add(v);
      }
      return _applyRegexCleanup(parts.join(' '), rule);
    }

    final single = _evalSingleNodeField(
      node,
      main,
      preserveHtml: preserveHtml,
    );
    return _applyRegexCleanup(single, rule);
  }

  String _evalSingleNodeField(
    dom.Element node,
    String main, {
    bool preserveHtml = false,
  }) {
    if (main.isEmpty) return '';
    if (HtmlXPath.looksLikeXPath(main)) {
      return HtmlXPath.selectString(node, main, preserveHtml: preserveHtml);
    }
    // Bare attribute shorthand like `href`, `src`, `text`, `@href`, `@text`
    final strippedAt = main.startsWith('@') ? main.substring(1).trim() : main;
    if (_legadoAttrTokens.contains(strippedAt)) {
      return _readElementAttr(node, strippedAt, preserveHtml: preserveHtml);
    }

    final parts = main.split('@');
    final last = parts.last.trim();
    String attr = preserveHtml ? 'html' : 'text';
    String selectorExpr = main;
    if (_legadoAttrTokens.contains(last)) {
      attr = last;
      selectorExpr = parts.length > 1
          ? parts.sublist(0, parts.length - 1).join('@').trim()
          : '';
    }

    final targets = selectorExpr.isEmpty
        ? [node]
        : _selectHtmlNodes(node, selectorExpr);
    if (targets.isEmpty) return '';

    if (preserveHtml || attr == 'html') {
      return targets.map((e) => e.innerHtml).join('\n').trim();
    }
    if (attr == 'text' || attr == 'textNodes' || attr == 'ownText') {
      // Join multiple matched nodes (e.g. `.co-by@p@text`) cleanly
      return targets
          .map((e) => _readElementAttr(e, attr, preserveHtml: false))
          .where((s) => s.isNotEmpty)
          .join('\n')
          .trim();
    }
    return _readElementAttr(targets.first, attr, preserveHtml: false);
  }

  String _readElementAttr(
    dom.Element target,
    String attr, {
    required bool preserveHtml,
  }) {
    if (attr == 'html' || preserveHtml) {
      return target.innerHtml.trim();
    }
    if (attr == 'ownText') {
      final buf = StringBuffer();
      for (final n in target.nodes) {
        if (n is dom.Text) buf.write(n.text);
      }
      return buf.toString().trim();
    }
    if (attr == 'text' || attr == 'textNodes' || attr == 'all') {
      return target.text.trim();
    }
    return target.attributes[attr]?.trim() ?? '';
  }

  String _evalRuleString(
    String raw,
    String? rawRule, {
    required String baseUrl,
    bool preserveHtml = false,
  }) {
    if (rawRule == null || rawRule.trim().isEmpty) return '';
    final trimmed = raw.trim();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final v = _evalJsonField(jsonDecode(trimmed), rawRule);
        if (v.isNotEmpty) return v;
      } catch (_) {}
    }
    final doc = html_parser.parse(raw);
    if (doc.documentElement == null) return '';
    return _evalNodeField(
      doc.documentElement!,
      rawRule,
      preserveHtml: preserveHtml,
    );
  }

  List<String> _extractImgSrcs(String html, {required String baseUrl}) {
    final doc = html_parser.parse(html);
    final imgs = <String>[];
    for (final img in doc.querySelectorAll('img')) {
      final raw =
          img.attributes['data-original'] ??
          img.attributes['data-src'] ??
          img.attributes['src'] ??
          '';
      final abs = _resolveAbsUrl(raw, baseUrl);
      if (abs.isNotEmpty) imgs.add(abs);
    }
    return imgs;
  }

  String _htmlToCleanParagraphs(String html) {
    final doc = html_parser.parse(html);
    for (final bad in doc.querySelectorAll('script, style, noscript, iframe, nav, footer')) {
      bad.remove();
    }
    final raw = (doc.body?.innerHtml ?? html)
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</(p|div|li|h[1-6]|tr|blockquote)>', caseSensitive: false), '\n\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"');
    final lines = [
      for (final l in raw.split(RegExp(r'\r?\n')))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    return lines.join('\n\n');
  }

  /// Guards against following `nextContentUrl` into the *next chapter* when a
  /// site uses the same "下一页/下一章" link button at the end of a chapter.
  static bool _looksLikeSameChapterNextPage(String firstUrl, String nextUrl) {
    final u1 = Uri.tryParse(firstUrl);
    final u2 = Uri.tryParse(nextUrl);
    if (u1 == null || u2 == null) return true;
    if (u1.host.toLowerCase() != u2.host.toLowerCase()) return false;
    final p1 = u1.path.replaceFirst(RegExp(r'\.html?$', caseSensitive: false), '');
    final p2 = u2.path.replaceFirst(RegExp(r'\.html?$', caseSensitive: false), '');
    // Common multi-page patterns: `/12345_2`, `/12345-2`, `/12345/2`, `?page=2`
    if (p2.startsWith('${p1}_') ||
        p2.startsWith('$p1-') ||
        p2.startsWith('$p1/')) {
      return true;
    }
    if (u1.path == u2.path && u2.query != u1.query) return true;
    // Strip trailing `_N` / `-N` page suffix from both paths and compare stem
    final stem1 = p1.replaceFirst(RegExp(r'[_-]\d+$'), '');
    final stem2 = p2.replaceFirst(RegExp(r'[_-]\d+$'), '');
    return stem1.isNotEmpty && stem1 == stem2;
  }

  // ============================================================================
  // 4. KAZUMI ANIME NATIVE XPATH ENGINE + ANDROID HEADLESS WEBVIEW SNIFFER
  // ============================================================================

  Future<Map<String, dynamic>> runKazumi({
    required Map<String, dynamic> config,
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    final baseUrl = config['baseURL']?.toString().trim() ?? '';
    final ua = config['userAgent']?.toString().trim().isNotEmpty == true
        ? config['userAgent'].toString().trim()
        : _defaultUa;
    final headers = <String, String>{
      'User-Agent': ua,
      if (baseUrl.isNotEmpty) 'Referer': baseUrl,
    };

    if (action == 'home') {
      return {
        'tabs': const <dynamic>[],
        'sectionTitle': config['name']?.toString() ?? 'Kazumi 番剧源',
        'items': const <dynamic>[],
      };
    }

    if (action == 'search') {
      final query = params['query']?.toString().trim() ?? '';
      final searchTpl = config['searchURL']?.toString().trim() ?? '';
      final listXPath = config['searchList']?.toString().trim() ?? '';
      final nameXPath = config['searchName']?.toString().trim() ?? '';
      final resultXPath = config['searchResult']?.toString().trim() ?? '';
      if (query.isEmpty || searchTpl.isEmpty || listXPath.isEmpty) {
        return const {'items': <dynamic>[]};
      }
      final searchUrl = _resolveAbsUrl(
        searchTpl.replaceAll('@keyword', Uri.encodeQueryComponent(query)),
        baseUrl,
      );
      final usePost = config['usePost'] == true;
      final String html;
      if (usePost) {
        final uri = Uri.parse(searchUrl);
        final res = await _client
            .post(
              uri.replace(query: ''),
              headers: {
                ...headers,
                'Content-Type':
                    'application/x-www-form-urlencoded; charset=utf-8',
              },
              body: uri.query,
            )
            .timeout(const Duration(seconds: 15));
        html = await _decodeResponseBytes(res.bodyBytes, res.headers);
      } else {
        html = await _httpGetText(searchUrl, headers: headers);
      }
      final doc = html_parser.parse(html);
      final nodes = HtmlXPath.selectElements(doc.documentElement, listXPath);
      final items = <Map<String, dynamic>>[];
      for (final node in nodes) {
        final title = nameXPath.isNotEmpty
            ? HtmlXPath.selectString(node, nameXPath)
            : node.text.trim();
        final href = resultXPath.isNotEmpty
            ? HtmlXPath.selectString(node, resultXPath)
            : (node.attributes['href'] ??
                  node.querySelector('a')?.attributes['href'] ??
                  '');
        final absUrl = _resolveAbsUrl(href, baseUrl.isNotEmpty ? baseUrl : searchUrl);
        if (title.isEmpty || absUrl.isEmpty) continue;
        final imgEl = node.querySelector('img');
        final cover = _resolveAbsUrl(
          imgEl?.attributes['data-original'] ??
              imgEl?.attributes['data-src'] ??
              imgEl?.attributes['src'] ??
              '',
          baseUrl.isNotEmpty ? baseUrl : searchUrl,
        );
        items.add({
          'id': absUrl,
          'title': title,
          'cover': cover,
          'badge': config['name']?.toString() ?? 'Kazumi',
        });
      }
      return {'items': items};
    }

    if (action == 'detail') {
      final detailUrl = _resolveAbsUrl(
        params['id']?.toString().trim() ?? '',
        baseUrl,
      );
      if (detailUrl.isEmpty) return const {'playlists': <dynamic>[]};
      final html = await _httpGetText(detailUrl, headers: headers);
      final doc = html_parser.parse(html);
      final roadsXPath = config['chapterRoads']?.toString().trim() ?? '';
      final resultXPath = config['chapterResult']?.toString().trim() ?? '';
      final roadNodes = roadsXPath.isNotEmpty
          ? HtmlXPath.selectElements(doc.documentElement, roadsXPath)
          : <dom.Element>[if (doc.documentElement != null) doc.documentElement!];

      final playlists = <Map<String, dynamic>>[];
      for (var i = 0; i < roadNodes.length; i++) {
        final road = roadNodes[i];
        final epNodes = resultXPath.isNotEmpty
            ? HtmlXPath.selectElements(road, resultXPath)
            : road.querySelectorAll('a');
        final episodes = <Map<String, dynamic>>[];
        for (var j = 0; j < epNodes.length; j++) {
          final el = epNodes[j];
          final rawHref = el.attributes['href'] ??
              el.querySelector('a')?.attributes['href'] ??
              '';
          final absEp = _resolveAbsUrl(rawHref, baseUrl.isNotEmpty ? baseUrl : detailUrl);
          if (absEp.isEmpty) continue;
          final lbl = el.text.trim();
          episodes.add({
            'id': absEp,
            'label': lbl.isNotEmpty ? lbl : '第${j + 1}集',
            'streamUrl': absEp,
          });
        }
        if (episodes.isNotEmpty) {
          playlists.add({
            'id': 'kazumi_road_${i + 1}',
            'label': '播放列表 ${i + 1}',
            'episodes': episodes,
          });
        }
      }
      return {'playlists': playlists};
    }

    return const {};
  }

  /// Resolves a playable video stream from an episode HTML page (Kazumi / XBPQ /
  /// MacCMS fallback):
  /// 1. Direct `.m3u8`/`.mp4` URL -> return immediately
  /// 2. Fast static HTML regex sniff (for simple sites)
  /// 3. Native Android Headless WebView Sniffer (for JS-rendered players!)
  Future<List<HppPlaybackStream>> resolveKazumiPlaybackDirect(
    String episodeUrl, {
    Map<String, String> headers = const {},
  }) async {
    final cleanUrl = episodeUrl.trim();
    if (isDirectPlayableStreamUrl(cleanUrl)) {
      return [
        HppPlaybackStream(
          playUrl: cleanUrl,
          rawUrl: cleanUrl,
          format: cleanUrl.toLowerCase().contains('m3u8') ? 'hls' : 'mp4',
          headers: headers,
          label: '直链',
        ),
      ];
    }

    // Fast path: static HTML source sniff
    try {
      final html = await _httpGetText(
        cleanUrl,
        headers: headers,
        timeout: const Duration(seconds: 8),
      );
      final normalized = html.replaceAll(r'\/', '/');
      final m = RegExp(
        r'''https?://[^\s"'<>\\]+\.(?:m3u8|mp4)(?:\?[^\s"'<>\\]*)?''',
        caseSensitive: false,
      ).firstMatch(normalized);
      if (m != null) {
        final stream = m.group(0)!;
        return [
          HppPlaybackStream(
            playUrl: stream,
            rawUrl: stream,
            format: stream.toLowerCase().contains('m3u8') ? 'hls' : 'mp4',
            headers: {'Referer': cleanUrl, ...headers},
            label: '直链嗅探',
          ),
        ];
      }
    } catch (_) {}

    // Primary path for JS-rendered players: headless Android WebView sniffer!
    if (AndroidJsBridge.isSupported) {
      final sniffed = await AndroidJsBridge.sniffVideo(
        cleanUrl,
        headers: headers,
        timeoutMs: 14000,
      );
      final playUrl = sniffed?['playUrl']?.toString().trim() ?? '';
      if (playUrl.isNotEmpty) {
        final hdrs = <String, String>{};
        if (sniffed?['headers'] is Map) {
          for (final e in (sniffed!['headers'] as Map).entries) {
            final k = e.key.toString().trim();
            final v = e.value?.toString().trim() ?? '';
            if (k.isNotEmpty && v.isNotEmpty) hdrs[k] = v;
          }
        }
        return [
          HppPlaybackStream(
            playUrl: playUrl,
            rawUrl: playUrl,
            format: sniffed?['format']?.toString() ??
                (playUrl.toLowerCase().contains('m3u8') ? 'hls' : 'mp4'),
            headers: hdrs,
            label: 'WebView 嗅探',
          ),
        ];
      }
    }

    throw const FormatException('未能嗅探到该集的可播放 m3u8/mp4 视频流，建议切换其他播放源');
  }

  /// Helper to run Wenku8 feed/search/detail/content natively on Android.
  Future<SourceFeedResult> fetchWenku8FeedDirect(
    SourceDefinition source, {
    String? tabId,
  }) async {
    final sort = tabId ?? 'lastupdate';
    final xml = await runWenku8(
      source: source,
      wenkuAction: 'action=novellist&sort=$sort&page=1&t=0',
    );
    final items = Wenku8SourceAdapter.parseSearchXml(xml, source: source);
    return SourceFeedResult(
      tabs: const [
        SourceFeedTab(id: 'lastupdate', label: '最近更新'),
        SourceFeedTab(id: 'allvisit', label: '总人气'),
        SourceFeedTab(id: 'allvote', label: '总推荐'),
        SourceFeedTab(id: 'postdate', label: '最新入库'),
        SourceFeedTab(id: 'fullflag', label: '已完结'),
        SourceFeedTab(id: 'anime', label: '动画化'),
      ],
      sectionTitle: source.name,
      items: items,
    );
  }
}
