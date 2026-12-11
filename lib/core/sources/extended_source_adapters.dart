import 'dart:convert';

import '../models/media_mode.dart';
import '../models/source_models.dart';
import 'hghub_adapter.dart';

/// Extended mainstream source adapters:
/// 1. TVBox / 影视仓 JSON (`sites` / `urls` multi-repo, with JSONC comment stripping)
/// 2. MacCMS / 苹果 CMS v10 API (`api.php/provide/vod/` JSON/XML endpoints)
/// 3. Kazumi Anime Rule JSON (`baseURL` / `searchURL` / `chapterRoads`)
/// 4. M3U / M3U8 Live & VOD playlists (`#EXTM3U` / `#EXTINF`)
class ExtendedSourceAdapters {
  /// Unpack common TVBox / 影视仓 obfuscation wrappers before JSON parsing:
  /// 1. `**` image-steganography (`<PNG/JPG binary>**<base64 JSON>`)
  /// 2. Pure Base64-encoded JSON (`eyJ...`)
  static String unpackTvBoxPayload(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return trimmed;
    final strippedHead = stripJsonComments(trimmed).trim();
    if (strippedHead.startsWith('{') || strippedHead.startsWith('[')) {
      return trimmed;
    }

    // 1. TVBox `**` image-stego delimiter (e.g. `<image bytes>**<base64>`)
    final stegoIdx = rawInput.indexOf('**');
    if (stegoIdx >= 0 && stegoIdx + 2 < rawInput.length) {
      final b64Candidate = rawInput
          .substring(stegoIdx + 2)
          .replaceAll(RegExp(r'\s+'), '');
      final decoded = _tryDecodeBase64Json(b64Candidate);
      if (decoded != null) return decoded;
    }

    // 2. Pure Base64 JSON config
    final compact = trimmed.replaceAll(RegExp(r'\s+'), '');
    if (compact.length >= 16 &&
        RegExp(r'^[A-Za-z0-9+/=_-]+$').hasMatch(compact)) {
      final decoded = _tryDecodeBase64Json(compact);
      if (decoded != null) return decoded;
    }

    return trimmed;
  }

  static String? _tryDecodeBase64Json(String compactB64) {
    if (compactB64.length < 8) return null;
    try {
      var normalized = compactB64.replaceAll('-', '+').replaceAll('_', '/');
      final rem = normalized.length % 4;
      if (rem != 0) normalized += '=' * (4 - rem);
      final bytes = base64Decode(normalized);
      final text = utf8.decode(bytes, allowMalformed: true).trim();
      final uncommented = stripJsonComments(text).trim();
      if (uncommented.startsWith('{') || uncommented.startsWith('[')) {
        return text;
      }
    } catch (_) {}
    return null;
  }

  /// Strip `//` line comments and `/* ... */` block comments outside JSON strings
  /// (very common in TVBox / 影视仓 configuration files).
  static String stripJsonComments(String input) {
    final out = StringBuffer();
    var inString = false;
    var escaped = false;
    var i = 0;
    final len = input.length;

    while (i < len) {
      final ch = input[i];
      if (inString) {
        out.write(ch);
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        i++;
        continue;
      }

      if (ch == '"') {
        inString = true;
        out.write(ch);
        i++;
        continue;
      }

      if (ch == '/' && i + 1 < len && input[i + 1] == '/') {
        i += 2;
        while (i < len && input[i] != '\n') {
          i++;
        }
        continue;
      }

      if (ch == '/' && i + 1 < len && input[i + 1] == '*') {
        i += 2;
        while (i + 1 < len && !(input[i] == '*' && input[i + 1] == '/')) {
          i++;
        }
        i += 2;
        continue;
      }

      out.write(ch);
      i++;
    }
    return out.toString();
  }

  // ============================================================================
  // 1. TVBox / 影视仓 & MacCMS v10
  // ============================================================================

  static bool looksLikeTvBoxConfig(Map<String, dynamic> json) =>
      json['sites'] is List || json['urls'] is List;

  static bool looksLikeMacCmsResponse(Map<String, dynamic> json) {
    final list = json['list'];
    if (list is List && list.isNotEmpty) {
      final first = list.first;
      if (first is Map &&
          (first.containsKey('vod_id') || first.containsKey('vod_name'))) {
        return true;
      }
    }
    final cls = json['class'];
    if (cls is List && cls.isNotEmpty) {
      final first = cls.first;
      if (first is Map &&
          (first.containsKey('type_id') || first.containsKey('type_name'))) {
        return true;
      }
    }
    return false;
  }

  /// Extract usable HTTP MacCMS / JSON / XML VOD sites from a TVBox / 影视仓 config JSON.
  static ({
    String name,
    List<SourceDefinition> sources,
    List<({String name, String url})> nestedRepoUrls,
  })
  fromTvBoxConfig(Map<String, dynamic> json, {String? originUrl}) {
    final subName = originUrl != null
        ? 'TVBox / 影视仓 (${Uri.tryParse(originUrl)?.host ?? '订阅'})'
        : 'TVBox / 影视仓配置';
    final sources = <SourceDefinition>[];
    final nested = <({String name, String url})>[];

    if (json['urls'] is List) {
      for (final raw in json['urls'] as List) {
        if (raw is! Map) continue;
        final u = raw['url']?.toString().trim() ?? '';
        final n = raw['name']?.toString().trim() ?? '子仓';
        if (u.startsWith('http://') || u.startsWith('https://')) {
          nested.add((name: n, url: u));
        }
      }
    }

    if (json['sites'] is List) {
      final seenApis = <String>{};
      for (final raw in json['sites'] as List) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final key = m['key']?.toString().trim() ?? '';
        final name = m['name']?.toString().trim() ?? key;
        var api = m['api']?.toString().trim() ?? '';
        final type = m['type'] is int
            ? m['type'] as int
            : int.tryParse(m['type']?.toString() ?? '') ?? -1;

        // 1) Support standard HTTP MacCMS v10 JSON (type=1) / XML (type=0) endpoints.
        // 2) Support declarative TVBox `type=3` `csp_XBPQ` scraper configs (no Android .jar needed!).
        final isXbpq = type == 3 &&
            api.toLowerCase().contains('xbpq') &&
            m['ext'] != null;
        if (isXbpq) {
          Map<String, dynamic>? xbpqRule;
          String? xbpqExtUrl;
          final rawExt = m['ext'];
          if (rawExt is Map) {
            xbpqRule = Map<String, dynamic>.from(rawExt);
          } else if (rawExt is String) {
            final extStr = rawExt.trim();
            if (extStr.startsWith('{')) {
              try {
                final dec = jsonDecode(stripJsonComments(extStr));
                if (dec is Map) xbpqRule = Map<String, dynamic>.from(dec);
              } catch (_) {}
            } else if (extStr.startsWith('http://') ||
                extStr.startsWith('https://')) {
              xbpqExtUrl = extStr;
            } else if (extStr.startsWith('./') &&
                originUrl != null &&
                originUrl.startsWith('http')) {
              try {
                xbpqExtUrl = Uri.parse(originUrl).resolve(extStr).toString();
              } catch (_) {}
            }
          }
          if (xbpqRule != null || xbpqExtUrl != null) {
            final dedupKey = 'xbpq_${key.isNotEmpty ? key : name}_${xbpqExtUrl ?? xbpqRule?['主页url'] ?? ''}';
            if (!seenApis.add(dedupKey.toLowerCase())) continue;
            final inferred = HghubHppAdapter.inferMediaModes(
              id: key,
              name: name,
              description: '',
            );
            final modes =
                inferred.length == 1 && inferred.first == MediaMode.anime
                ? const [MediaMode.anime]
                : const [MediaMode.video, MediaMode.anime];
            final mature = RegExp(
              r'18\+|福利|伦理|成人|av|nsfw|里番|色',
              caseSensitive: false,
            ).hasMatch('$key $name');
            sources.add(
              SourceDefinition(
                id: 'xbpq_${dedupKey.hashCode.abs()}',
                name: name.isNotEmpty ? name : 'XBPQ 规则源',
                protocol: SourceProtocol.macCms,
                mediaModes: modes,
                version: '1.0.0',
                author: 'TVBox / XBPQ',
                description: xbpqExtUrl != null
                    ? 'XBPQ 声明式规则 · $xbpqExtUrl'
                    : 'XBPQ 声明式规则 · ${xbpqRule?['主页url'] ?? name}',
                enabled: true,
                mature: mature,
                originUrl: xbpqExtUrl ?? xbpqRule?['主页url']?.toString() ?? originUrl,
                subscriptionName: subName,
                config: {
                  'driver': 'xbpq',
                  if (xbpqRule != null) 'xbpq': xbpqRule,
                  if (xbpqExtUrl != null) 'xbpqUrl': xbpqExtUrl,
                  'key': key,
                  'searchable': (m['searchable'] ?? 1) != 0,
                },
                importedAt: DateTime.now(),
              ),
            );
          }
          continue;
        }

        final isHttpApi =
            api.startsWith('http://') || api.startsWith('https://');
        if (!isHttpApi || (type != 0 && type != 1 && !api.contains('vod'))) {
          continue;
        }
        // Clean accidental duplicate slashes in path (e.g. `provide//vod`)
        api = api.replaceAllMapped(
          RegExp(r'(?<!:)//+'),
          (_) => '/',
        );
        if (!seenApis.add(api.toLowerCase())) continue;

        final inferred = HghubHppAdapter.inferMediaModes(
          id: key,
          name: name,
          description: '',
        );
        // MacCMS v10 VOD sites carry both live-action Film/TV AND Anime
        // categories (`国产动漫` / `日韩动漫`), so attach both Video & Anime modes.
        final modes =
            inferred.length == 1 && inferred.first == MediaMode.anime
            ? const [MediaMode.anime]
            : const [MediaMode.video, MediaMode.anime];
        final mature = RegExp(
          r'18\+|福利|伦理|成人|av|nsfw|里番|色',
          caseSensitive: false,
        ).hasMatch('$key $name');

        sources.add(
          SourceDefinition(
            id: 'maccms_${api.hashCode.abs()}',
            name: name.isNotEmpty ? name : 'MacCMS 源',
            protocol: SourceProtocol.macCms,
            mediaModes: modes,
            version: '1.0.0',
            author: 'TVBox / MacCMS',
            description: 'MacCMS 采集接口 · $api',
            enabled: true,
            mature: mature,
            originUrl: api,
            subscriptionName: subName,
            config: {
              'apiUrl': api,
              'cmsType': type == 0 ? 'xml' : 'json',
              'key': key,
              'searchable': (m['searchable'] ?? 1) != 0,
              if (m['categories'] is List) 'categories': m['categories'],
            },
            importedAt: DateTime.now(),
          ),
        );
      }
    }

    return (name: subName, sources: sources, nestedRepoUrls: nested);
  }

  /// Create a MacCMS v10 source directly when the user imports an `api.php/provide/vod/` URL.
  static SourceDefinition fromMacCmsEndpoint(
    Map<String, dynamic> sampleResponse, {
    required String apiUrl,
  }) {
    final uri = Uri.tryParse(apiUrl);
    final host = uri?.host ?? 'maccms';
    final cleanApi = uri != null
        ? uri.replace(queryParameters: const {}).toString().replaceAll(
            RegExp(r'\?$'),
            '',
          )
        : apiUrl;

    final clsRaw = sampleResponse['class'] as List? ?? const [];
    final catNames = [
      for (final c in clsRaw)
        if (c is Map && c['type_name'] != null) c['type_name'].toString(),
    ];
    final hasAnime = catNames.any(
      (n) => n.contains('动漫') || n.contains('番剧') || n.contains('动画'),
    );
    final hasVideo = catNames.any(
      (n) => n.contains('电影') || n.contains('剧') || n.contains('综艺'),
    );
    final modes = (hasAnime && hasVideo)
        ? const [MediaMode.video, MediaMode.anime]
        : (hasAnime ? const [MediaMode.anime] : const [MediaMode.video]);

    return SourceDefinition(
      id: 'maccms_${cleanApi.hashCode.abs()}',
      name: 'MacCMS ($host)',
      protocol: SourceProtocol.macCms,
      mediaModes: modes,
      version: '1.0.0',
      author: host,
      description: catNames.isNotEmpty
          ? '苹果 CMS v10 · 分类：${catNames.take(5).join(' / ')}'
          : '苹果 CMS v10 采集接口 · $cleanApi',
      enabled: true,
      originUrl: cleanApi,
      config: {
        'apiUrl': cleanApi,
        'cmsType': 'json',
      },
      importedAt: DateTime.now(),
    );
  }

  // ============================================================================
  // 2. Kazumi Anime Rule JSON
  // ============================================================================

  static bool looksLikeKazumiRule(Map<String, dynamic> json) =>
      json.containsKey('baseURL') &&
      (json.containsKey('searchURL') ||
          json.containsKey('searchList') ||
          json.containsKey('chapterRoads'));

  static SourceDefinition fromKazumiRule(
    Map<String, dynamic> raw, {
    String? originUrl,
    String? subscriptionName,
  }) {
    final name = raw['name']?.toString().trim() ?? 'Kazumi 番剧源';
    final baseUrl = raw['baseURL']?.toString().trim() ?? '';
    final version = raw['version']?.toString().trim() ?? '1.0.0';
    return SourceDefinition(
      id: 'kazumi_${(baseUrl.isNotEmpty ? baseUrl : name).hashCode.abs()}',
      name: name,
      protocol: SourceProtocol.kazumi,
      mediaModes: const [MediaMode.anime],
      version: version,
      author: 'Kazumi 规则',
      description: baseUrl.isNotEmpty
          ? 'Kazumi 动漫规则 · $baseUrl'
          : 'Kazumi 番剧 XPath 规则',
      enabled: true,
      originUrl: originUrl ?? baseUrl,
      subscriptionName: subscriptionName,
      config: raw,
      importedAt: DateTime.now(),
    );
  }

  // ============================================================================
  // 3. M3U / M3U8 Live & VOD Playlists
  // ============================================================================

  static bool looksLikeM3u(String text) {
    final trimmed = text.trimLeft();
    return trimmed.startsWith('#EXTM3U') || trimmed.contains('#EXTINF:');
  }

  static SourceDefinition fromM3uText(String text, {String? originUrl}) {
    final lines = text.split(RegExp(r'\r?\n'));
    final channels = <Map<String, String>>[];
    String? pendingTitle;
    String pendingGroup = '默认频道';
    String pendingLogo = '';

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTINF:')) {
        final logoMatch = RegExp(r'tvg-logo="([^"]*)"').firstMatch(line);
        final groupMatch = RegExp(r'group-title="([^"]*)"').firstMatch(line);
        pendingLogo = logoMatch?.group(1)?.trim() ?? '';
        pendingGroup = groupMatch?.group(1)?.trim().isNotEmpty == true
            ? groupMatch!.group(1)!.trim()
            : '默认片单';
        final comma = line.lastIndexOf(',');
        pendingTitle = comma >= 0 ? line.substring(comma + 1).trim() : '未命名频道';
      } else if (!line.startsWith('#') &&
          (line.startsWith('http://') || line.startsWith('https://'))) {
        channels.add({
          'title': (pendingTitle != null && pendingTitle.isNotEmpty)
              ? pendingTitle
              : '流媒体 ${channels.length + 1}',
          'group': pendingGroup,
          'logo': pendingLogo,
          'url': line,
        });
        pendingTitle = null;
        pendingLogo = '';
      }
    }

    if (channels.isEmpty) {
      throw const FormatException('M3U 片单中未解析到有效的 HTTP/HTTPS 播放流地址');
    }

    final host = originUrl != null ? (Uri.tryParse(originUrl)?.host ?? '') : '';
    final name = host.isNotEmpty ? 'M3U 片单 ($host)' : 'M3U 直播 / 影视片单';
    final groups = {for (final c in channels) c['group'] ?? ''};
    final hasAnime = groups.any(
      (g) => g.contains('动漫') || g.contains('番剧') || g.contains('动画'),
    );

    return SourceDefinition(
      id: 'm3u_${(originUrl ?? text.substring(0, text.length.clamp(0, 120))).hashCode.abs()}',
      name: name,
      protocol: SourceProtocol.m3u,
      mediaModes: hasAnime
          ? const [MediaMode.video, MediaMode.anime]
          : const [MediaMode.video],
      version: '1.0.0',
      author: 'M3U 播放列表',
      description: '共解析 ${channels.length} 条播放流 · ${groups.length} 个分组',
      enabled: true,
      originUrl: originUrl,
      config: {'channels': channels},
      importedAt: DateTime.now(),
    );
  }
}
