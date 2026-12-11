import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/media_mode.dart';
import '../models/source_models.dart';
import '../reader/text_processing_service.dart';
import 'android_js_bridge.dart';
import 'extended_source_adapters.dart';
import 'hghub_adapter.dart';
import 'legado_adapter.dart';
import 'venera_adapter.dart';

class SourceImportResult {
  const SourceImportResult({
    required this.sources,
    required this.detectedLabel,
    this.subscription,
    this.extraSubscriptions = const [],
    this.replaceRules = const [],
    this.txtTocRules = const [],
    this.httpTtsConfigs = const [],
    this.nestedRepoUrls = const [],
    this.nestedRuleUrls = const [],
  });

  final List<SourceDefinition> sources;
  final String detectedLabel;
  final SourceSubscription? subscription;
  final List<SourceSubscription> extraSubscriptions;
  final List<TextReplaceRule> replaceRules;
  final List<TxtTocRule> txtTocRules;
  final List<HttpTtsConfig> httpTtsConfigs;
  final List<({String name, String url})> nestedRepoUrls;
  final List<({String name, String url})> nestedRuleUrls;

  bool get hasAuxiliaryRules =>
      replaceRules.isNotEmpty ||
      txtTocRules.isNotEmpty ||
      httpTtsConfigs.isNotEmpty;
}

/// Auto-detects and imports EVERY mainstream open source payload across all 4 modes:
/// - Novel:
///   - OmniArchive unified bundle JSON (`omni-archive-bundle/v1`)
///   - Wenku8 config JSON (`protocol: "wenku8"`)
///   - Legado 2.0 / 3.0 & 笔书阁 `bookSource.json` (single object or array)
///   - Auxiliary novel rule JSONs: `replaceRules.json`, `txtTocRule.json`, `httpTTS.json`
/// - Manga:
///   - Venera / Venera-Next `ComicSource` `.js` or repo `index.json` (`url` / `fileName`)
///   - Legado image/manga sources (`bookSourceType: 2`)
/// - Video & Anime:
///   - HGhub HPP 1.0 `.js` plugin or subscription manifest (`manifest.json` / `subs/*.json`)
///   - TVBox / 影视仓 JSON (`sites` & multi-repo `urls`, with JSONC `//` comment support)
///   - MacCMS / 苹果 CMS v10 API URL (`api.php/provide/vod/`)
///   - Kazumi anime rule JSON (single object or array)
///   - M3U / M3U8 live & VOD playlists (`#EXTM3U` / `#EXTINF`)
class SourceImporter {
  SourceImporter({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  /// Normalize common browser-copied repo links (e.g. GitHub `/blob/` pages),
  /// strip surrounding quotes/punctuation, and extract clean HTTP(S) URLs.
  static String normalizeImportUrl(String rawUrl) {
    var trimmed = rawUrl.trim();
    // Extract the first http(s) URL if user pasted extra text/quotes around it.
    final extracted = RegExp(
      r'''https?://[^\s"'<>，。！？；（）【】《》]+''',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (extracted != null) {
      trimmed = extracted.group(0)!;
      // Strip trailing Chinese prose accidentally glued after `.json`/`.js`/`.m3u`
      // while preserving Chinese path segments like `/精校书源合集.json`.
      trimmed = trimmed.replaceFirstMapped(
        RegExp(
          r'(\.(?:json|js|m3u8?|txt|xml))[\u4e00-\u9fa5].*$',
          caseSensitive: false,
        ),
        (m) => m.group(1)!,
      );
    }
    final ghBlob = RegExp(
      r'^https?://github\.com/([^/]+)/([^/]+)/blob/(.+)$',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (ghBlob != null) {
      return 'https://raw.githubusercontent.com/${ghBlob.group(1)}/${ghBlob.group(2)}/${ghBlob.group(3)}';
    }
    return trimmed;
  }

  /// Build ordered mirror fallback URLs for jsDelivr / GitHub Raw links so
  /// mainland-China Android devices can still import `cdn.jsdelivr.net` or
  /// `raw.githubusercontent.com` seamlessly when the primary CDN host is blocked.
  static List<String> candidateFetchUrls(String normalizedUrl) {
    final candidates = <String>[normalizedUrl];
    void addUnique(String u) {
      if (!candidates.contains(u)) candidates.add(u);
    }

    // Match jsDelivr GitHub URL: https://<host>.jsdelivr.net/gh/<owner>/<repo>@<ref>/<path>
    final jsdMatch = RegExp(
      r'^https?://(?:cdn|fastly|gcore|testingcf)\.jsdelivr\.net/gh/([^/]+)/([^/@]+)@([^/]+)/(.+)$',
      caseSensitive: false,
    ).firstMatch(normalizedUrl);
    if (jsdMatch != null) {
      final owner = jsdMatch.group(1)!;
      final repo = jsdMatch.group(2)!;
      final ref = jsdMatch.group(3)!;
      final path = jsdMatch.group(4)!;
      addUnique('https://fastly.jsdelivr.net/gh/$owner/$repo@$ref/$path');
      addUnique('https://testingcf.jsdelivr.net/gh/$owner/$repo@$ref/$path');
      addUnique('https://gcore.jsdelivr.net/gh/$owner/$repo@$ref/$path');
      addUnique('https://jsd.onmicrosoft.cn/gh/$owner/$repo@$ref/$path');
      addUnique('https://raw.githubusercontent.com/$owner/$repo/$ref/$path');
      return candidates;
    }

    // Match raw.githubusercontent.com/<owner>/<repo>/<ref>/<path>
    final rawGhMatch = RegExp(
      r'^https?://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$',
      caseSensitive: false,
    ).firstMatch(normalizedUrl);
    if (rawGhMatch != null) {
      final owner = rawGhMatch.group(1)!;
      final repo = rawGhMatch.group(2)!;
      final ref = rawGhMatch.group(3)!;
      final path = rawGhMatch.group(4)!;
      addUnique('https://fastly.jsdelivr.net/gh/$owner/$repo@$ref/$path');
      addUnique('https://jsd.onmicrosoft.cn/gh/$owner/$repo@$ref/$path');
      addUnique('https://testingcf.jsdelivr.net/gh/$owner/$repo@$ref/$path');
      addUnique('https://gcore.jsdelivr.net/gh/$owner/$repo@$ref/$path');
    }
    return candidates;
  }

  /// Fetch a remote URL (JSON subscription, MacCMS endpoint, M3U, JS plugin, or bundle) and parse it.
  Future<SourceImportResult> importFromUrl(
    String rawUrl, {
    int depth = 0,
  }) async {
    final url = normalizeImportUrl(rawUrl);
    final uri = Uri.tryParse(url);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const FormatException('请输入有效的 HTTP / HTTPS 订阅、接口或插件地址');
    }

    final candidates = candidateFetchUrls(url);
    http.Response? okResponse;
    String resolvedUrl = url;
    String lastError = '网络请求失败';

    for (final candidateUrl in candidates) {
      final candidateUri = Uri.parse(candidateUrl);
      // On Web preview, route remote subscription/plugin fetches through the local
      // dev proxy so GitHub Raw / jsDelivr / third-party hosts avoid browser CORS blocks.
      final fetchUri = kIsWeb
          ? Uri.base.resolve(
              '/api/proxy/fetch?url=${Uri.encodeQueryComponent(candidateUrl)}',
            )
          : candidateUri;
      try {
        final response = await _client
            .get(fetchUri, headers: const {'User-Agent': _defaultUserAgent})
            .timeout(Duration(seconds: candidates.length > 1 ? 10 : 20));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          okResponse = response;
          resolvedUrl = candidateUrl;
          break;
        }
        lastError = 'HTTP ${response.statusCode} (${candidateUri.host})';
      } catch (e) {
        lastError = '${candidateUri.host}: $e';
      }
    }

    if (okResponse == null) {
      throw FormatException('远程拉取失败（已尝试 ${candidates.length} 条线路）：$lastError');
    }

    // Preserve exact bytes for TVBox `**` image-steganography (PNG/JPG header + `**` + Base64)
    // and TVBox `2423...` AES-128 hex wrappers before UTF-8 decoding.
    var body = utf8.decode(okResponse.bodyBytes, allowMalformed: true);
    final latinBody = latin1.decode(okResponse.bodyBytes, allowInvalid: true);
    final unpackedLatin = ExtendedSourceAdapters.unpackTvBoxPayload(latinBody);
    if (unpackedLatin != latinBody.trim()) {
      body = unpackedLatin;
    } else if (body.trim().startsWith('2423') &&
        AndroidJsBridge.isSupported) {
      final decrypted = await AndroidJsBridge.decryptTvBoxAes(body.trim());
      if (decrypted != null && decrypted.trim().isNotEmpty) {
        body = decrypted;
      }
    }
    final parsed = parsePayload(body, originUrl: resolvedUrl);
    final resolvedUri = Uri.parse(resolvedUrl);

    // If a Kazumi rules index (`KazumiRules/main/index.json`) points to individual
    // `<name>.json` rule files, fetch them concurrently and merge into one result.
    if (parsed.sources.isEmpty &&
        parsed.nestedRuleUrls.isNotEmpty &&
        depth < 1) {
      final merged = <SourceDefinition>[];
      final targets = parsed.nestedRuleUrls.take(24).toList();
      const concurrency = 6;
      for (var i = 0; i < targets.length; i += concurrency) {
        final batch = targets.skip(i).take(concurrency).toList();
        await Future.wait([
          for (final item in batch)
            () async {
              try {
                final subRes = await importFromUrl(item.url, depth: depth + 1);
                merged.addAll(subRes.sources);
              } catch (_) {
                // Skip unreachable rule entry quietly.
              }
            }(),
        ]);
      }
      if (merged.isNotEmpty) {
        return SourceImportResult(
          sources: merged,
          detectedLabel: 'Kazumi 动漫规则索引（${merged.length} 源）',
          subscription: SourceSubscription(
            id: 'sub_${resolvedUrl.hashCode.abs()}',
            name: 'Kazumi 番剧规则订阅 (${resolvedUri.host})',
            url: resolvedUrl,
            protocol: SourceProtocol.kazumi,
            lastUpdatedAt: DateTime.now(),
            sourceCount: merged.length,
          ),
        );
      }
    }

    // If a TVBox multi-repo JSON (`{ "urls": [...] }`) had no direct `sites`,
    // automatically pull the first healthy sub-repo AND save the remaining
    // sub-repos into `extraSubscriptions` so users can 1-tap switch anytime.
    if (parsed.sources.isEmpty &&
        parsed.nestedRepoUrls.isNotEmpty &&
        depth < 1) {
      final allSubEntries = parsed.nestedRepoUrls.take(12).toList();
      final backupSubs = <SourceSubscription>[
        for (final sub in allSubEntries)
          SourceSubscription(
            id: 'sub_${sub.url.hashCode.abs()}',
            name: '多仓 · ${sub.name}',
            url: sub.url,
            protocol: SourceProtocol.macCms,
            lastUpdatedAt: DateTime.now(),
            sourceCount: 0,
          ),
      ];
      for (final sub in allSubEntries.take(6)) {
        try {
          final subRes = await importFromUrl(sub.url, depth: depth + 1);
          if (subRes.sources.isNotEmpty) {
            final extras = [
              for (final b in backupSubs)
                if (b.url != sub.url) b,
            ];
            return SourceImportResult(
              sources: subRes.sources,
              detectedLabel:
                  'TVBox 多仓「${sub.name}」（另存 ${extras.length} 个备用仓）',
              subscription: SourceSubscription(
                id: 'sub_${sub.url.hashCode.abs()}',
                name: '多仓 · ${sub.name}',
                url: sub.url,
                protocol: SourceProtocol.macCms,
                lastUpdatedAt: DateTime.now(),
                sourceCount: subRes.sources.length,
              ),
              extraSubscriptions: extras,
            );
          }
        } catch (_) {
          // Try next sub-repo
        }
      }
    }

    return parsed;
  }

  /// Auto-detect and parse raw text/file contents without hitting the network.
  SourceImportResult parsePayload(
    String rawText, {
    String? originUrl,
  }) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('导入内容为空');
    }

    // 1. M3U / M3U8 Playlists (`#EXTM3U` or `#EXTINF:`)
    if (ExtendedSourceAdapters.looksLikeM3u(trimmed)) {
      final src = ExtendedSourceAdapters.fromM3uText(
        trimmed,
        originUrl: originUrl,
      );
      return SourceImportResult(
        sources: [src],
        detectedLabel: 'M3U / M3U8 直播与影视片单',
        subscription: originUrl != null
            ? SourceSubscription(
                id: 'sub_${originUrl.hashCode.abs()}',
                name: src.name,
                url: originUrl,
                protocol: SourceProtocol.m3u,
                lastUpdatedAt: DateTime.now(),
                sourceCount: 1,
              )
            : null,
      );
    }

    // 2. Unpack TVBox `**` image-stego or Base64 JSON wrappers, then check JS plugins
    final unpacked = ExtendedSourceAdapters.unpackTvBoxPayload(trimmed);
    final uncommented = ExtendedSourceAdapters.stripJsonComments(unpacked).trim();
    if (!uncommented.startsWith('{') && !uncommented.startsWith('[')) {
      if (HghubHppAdapter.looksLikeHppScript(trimmed)) {
        final source = HghubHppAdapter.fromJsScript(
          trimmed,
          originUrl: originUrl,
        );
        return SourceImportResult(
          sources: [source],
          detectedLabel: 'HGhub HPP 1.0 单文件插件',
        );
      }
      if (VeneraSourceAdapter.looksLikeComicSourceJs(trimmed)) {
        final source = VeneraSourceAdapter.fromJsScript(
          trimmed,
          originUrl: originUrl,
        );
        return SourceImportResult(
          sources: [source],
          detectedLabel: 'Venera ComicSource 漫画源',
        );
      }
      throw const FormatException(
        '无法识别的内容格式。支持 Legado/笔书阁 JSON、Wenku8、Venera .js/index.json、HGhub HPP .js/订阅、TVBox/苹果CMS JSON、Kazumi 规则、M3U 片单以及净化/TTS/分章规则。',
      );
    }

    // 3. JSON / JSONC formats
    final dynamic decoded;
    try {
      decoded = jsonDecode(uncommented);
    } on FormatException catch (e) {
      throw FormatException('JSON 解析失败：${e.message}');
    }

    if (decoded is Map<String, dynamic>) {
      // 3a. OmniArchive unified bundle
      if (decoded['schema']?.toString().startsWith('omni-archive-bundle') ==
              true ||
          decoded['sources'] is List) {
        final bundle = SourceBundle.fromJson(decoded);
        return SourceImportResult(
          sources: [
            for (final s in bundle.sources)
              s.copyWith(
                originUrl: s.originUrl ?? originUrl,
                subscriptionName: s.subscriptionName ?? bundle.name,
                importedAt: DateTime.now(),
              ),
          ],
          detectedLabel: 'OmniArchive 统一数据源包（${bundle.name}）',
          subscription: originUrl != null
              ? SourceSubscription(
                  id: 'sub_${originUrl.hashCode.abs()}',
                  name: bundle.name,
                  url: originUrl,
                  protocol: SourceProtocol.wenku8,
                  lastUpdatedAt: DateTime.now(),
                  sourceCount: bundle.sources.length,
                )
              : null,
        );
      }

      // 3b. HGhub subscription manifest (`manifest.json`, `subs/vod.json`, `subs/18.json`)
      if (HghubHppAdapter.looksLikeSubscriptionManifest(decoded)) {
        final parsed = HghubHppAdapter.fromManifestJson(
          decoded,
          manifestUrl: originUrl ?? '',
        );
        return SourceImportResult(
          sources: parsed.sources,
          detectedLabel: 'HGhub HPP 1.0 订阅清单（${parsed.name}）',
          subscription: originUrl != null
              ? SourceSubscription(
                  id: 'sub_${originUrl.hashCode.abs()}',
                  name: parsed.name,
                  url: originUrl,
                  protocol: SourceProtocol.hghubHpp,
                  lastUpdatedAt: DateTime.now(),
                  sourceCount: parsed.sources.length,
                )
              : null,
        );
      }

      // 3c. TVBox / 影视仓 config JSON (`sites` / `urls`)
      if (ExtendedSourceAdapters.looksLikeTvBoxConfig(decoded)) {
        final parsed = ExtendedSourceAdapters.fromTvBoxConfig(
          decoded,
          originUrl: originUrl,
        );
        if (parsed.sources.isEmpty && parsed.nestedRepoUrls.isEmpty) {
          throw const FormatException(
            '该 TVBox 配置中未发现可直接执行的 HTTP MacCMS/JSON 站点（仅含 Android 私有 jar 爬虫）。',
          );
        }
        return SourceImportResult(
          sources: parsed.sources,
          detectedLabel: 'TVBox / 影视仓配置（${parsed.name}）',
          nestedRepoUrls: parsed.nestedRepoUrls,
          subscription: originUrl != null && parsed.sources.isNotEmpty
              ? SourceSubscription(
                  id: 'sub_${originUrl.hashCode.abs()}',
                  name: parsed.name,
                  url: originUrl,
                  protocol: SourceProtocol.macCms,
                  lastUpdatedAt: DateTime.now(),
                  sourceCount: parsed.sources.length,
                )
              : null,
        );
      }

      // 3d. Direct MacCMS / 苹果 CMS v10 API JSON response
      if (ExtendedSourceAdapters.looksLikeMacCmsResponse(decoded)) {
        if (originUrl == null || originUrl.isEmpty) {
          throw const FormatException(
            '检测到苹果 CMS 接口返回数据，请通过「URL 订阅导入」直接填入 api.php/provide/vod/ 接口地址。',
          );
        }
        final src = ExtendedSourceAdapters.fromMacCmsEndpoint(
          decoded,
          apiUrl: originUrl,
        );
        return SourceImportResult(
          sources: [src],
          detectedLabel: '苹果 CMS v10 采集源（${src.name}）',
        );
      }

      // 3e. Single Kazumi anime rule object
      if (ExtendedSourceAdapters.looksLikeKazumiRule(decoded)) {
        final src = ExtendedSourceAdapters.fromKazumiRule(
          decoded,
          originUrl: originUrl,
        );
        return SourceImportResult(
          sources: [src],
          detectedLabel: 'Kazumi 动漫规则（${src.name}）',
        );
      }

      // 3f. Single Wenku8 source descriptor
      if (decoded['protocol']?.toString().toLowerCase() == 'wenku8' ||
          decoded.containsKey('wenku8BaseUrl')) {
        final source = SourceDefinition(
          id: decoded['id']?.toString() ?? 'wenku8_custom',
          name: decoded['name']?.toString() ?? '轻小说文库',
          protocol: SourceProtocol.wenku8,
          mediaModes: const [MediaMode.novel],
          version: decoded['version']?.toString() ?? '1.0.0',
          author: decoded['author']?.toString() ?? 'user',
          description:
              decoded['description']?.toString() ?? '轻小说文库 XML 数据源配置',
          enabled: decoded['enabled'] as bool? ?? true,
          originUrl: originUrl,
          config: decoded['config'] is Map
              ? Map<String, dynamic>.from(decoded['config'] as Map)
              : decoded,
          importedAt: DateTime.now(),
        );
        return SourceImportResult(
          sources: [source],
          detectedLabel: '轻小说文库数据源配置',
        );
      }

      // 3g. Single Legado 2.0/3.0 / 笔书阁 book source object
      if (decoded.containsKey('bookSourceName') ||
          decoded.containsKey('bookSourceUrl')) {
        final source = LegadoSourceAdapter.fromLegadoJson(
          decoded,
          originUrl: originUrl,
        );
        return SourceImportResult(
          sources: [source],
          detectedLabel: 'Legado / 笔书阁单条书源',
        );
      }

      // 3h. Wrapped Venera index JSON object (`{ list: [...] }` or `{ configs: [...] }`)
      final wrappedList = decoded['list'] ?? decoded['configs'];
      if (wrappedList is List) {
        final maps = [
          for (final item in wrappedList)
            if (item is Map) Map<String, dynamic>.from(item),
        ];
        if (maps.any(
          (m) =>
              m.containsKey('key') &&
              (m.containsKey('url') ||
                  m.containsKey('fileName') ||
                  m.containsKey('file')),
        )) {
          final subName =
              decoded['name']?.toString().trim().isNotEmpty == true
              ? decoded['name'].toString().trim()
              : (originUrl != null
                    ? 'Venera 漫画源仓库 (${Uri.tryParse(originUrl)?.host ?? 'URL'})'
                    : 'Venera 漫画源列表');
          final sources = [
            for (final m in maps)
              if (m.containsKey('key'))
                VeneraSourceAdapter.fromIndexEntry(
                  m,
                  manifestUrl: originUrl ?? '',
                  subscriptionName: subName,
                ),
          ];
          return SourceImportResult(
            sources: sources,
            detectedLabel: 'Venera 漫画源仓库索引',
            subscription: originUrl != null
                ? SourceSubscription(
                    id: 'sub_${originUrl.hashCode.abs()}',
                    name: subName,
                    url: originUrl,
                    protocol: SourceProtocol.veneraJs,
                    lastUpdatedAt: DateTime.now(),
                    sourceCount: sources.length,
                  )
                : null,
          );
        }
      }

      // 3i. Single auxiliary novel rule object (ReplaceRule / TxtTocRule / HttpTTS)
      final singleAux = _tryParseAuxRuleList([decoded]);
      if (singleAux != null) return singleAux;
    }

    if (decoded is List) {
      final maps = [
        for (final item in decoded)
          if (item is Map) Map<String, dynamic>.from(item),
      ];
      if (maps.isEmpty) {
        throw const FormatException('JSON 列表为空，未包含任何数据源条目');
      }

      // 3j. Legado / 笔书阁 bookSources.json array
      if (maps.any(
        (m) =>
            m.containsKey('bookSourceName') || m.containsKey('bookSourceUrl'),
      )) {
        final subName = originUrl != null
            ? 'Legado 书源订阅 (${Uri.tryParse(originUrl)?.host ?? 'URL'})'
            : 'Legado / 笔书阁导入书源';
        final sources = [
          for (final m in maps)
            if (m.containsKey('bookSourceName') ||
                m.containsKey('bookSourceUrl'))
              LegadoSourceAdapter.fromLegadoJson(
                m,
                originUrl: originUrl,
                subscriptionName: subName,
              ),
        ];
        return SourceImportResult(
          sources: sources,
          detectedLabel: 'Legado / 笔书阁书源合集',
          subscription: originUrl != null
              ? SourceSubscription(
                  id: 'sub_${originUrl.hashCode.abs()}',
                  name: subName,
                  url: originUrl,
                  protocol: SourceProtocol.legado,
                  lastUpdatedAt: DateTime.now(),
                  sourceCount: sources.length,
                )
              : null,
        );
      }

      // 3k. Kazumi anime rule array
      if (maps.any(ExtendedSourceAdapters.looksLikeKazumiRule)) {
        final subName = originUrl != null
            ? 'Kazumi 番剧规则订阅 (${Uri.tryParse(originUrl)?.host ?? 'URL'})'
            : 'Kazumi 番剧规则集';
        final sources = [
          for (final m in maps)
            if (ExtendedSourceAdapters.looksLikeKazumiRule(m))
              ExtendedSourceAdapters.fromKazumiRule(
                m,
                originUrl: originUrl,
                subscriptionName: subName,
              ),
        ];
        return SourceImportResult(
          sources: sources,
          detectedLabel: 'Kazumi 动漫番剧规则集',
          subscription: originUrl != null
              ? SourceSubscription(
                  id: 'sub_${originUrl.hashCode.abs()}',
                  name: subName,
                  url: originUrl,
                  protocol: SourceProtocol.kazumi,
                  lastUpdatedAt: DateTime.now(),
                  sourceCount: sources.length,
                )
              : null,
        );
      }

      // 3k2. Kazumi rules repository `index.json` (`[{ name, version, useNativePlayer, ... }]`)
      if (maps.any(
        (m) =>
            m.containsKey('name') &&
            (m.containsKey('useNativePlayer') ||
                m.containsKey('antiCrawlerEnabled')),
      )) {
        final baseUri = originUrl != null ? Uri.tryParse(originUrl) : null;
        if (baseUri == null) {
          throw const FormatException(
            'Kazumi 规则索引（index.json）需通过「URL 订阅导入」传入完整链接，以便自动拉取各条番剧规则 JSON。',
          );
        }
        final ruleUrls = <({String name, String url})>[
          for (final m in maps)
            if ((m['name']?.toString().trim() ?? '').isNotEmpty)
              (
                name: m['name'].toString().trim(),
                url: baseUri
                    .resolve(
                      '${Uri.encodeComponent(m['name'].toString().trim())}.json',
                    )
                    .toString(),
              ),
        ];
        return SourceImportResult(
          sources: const [],
          detectedLabel: 'Kazumi 动漫规则索引（${ruleUrls.length} 项）',
          nestedRuleUrls: ruleUrls,
        );
      }

      // 3l. Venera comic source index JSON array (`url` or `fileName`)
      if (maps.any(
        (m) =>
            m.containsKey('key') &&
            (m.containsKey('url') ||
                m.containsKey('fileName') ||
                m.containsKey('file')),
      )) {
        final subName = originUrl != null
            ? 'Venera 漫画源仓库 (${Uri.tryParse(originUrl)?.host ?? 'URL'})'
            : 'Venera 漫画源列表';
        final sources = [
          for (final m in maps)
            if (m.containsKey('key'))
              VeneraSourceAdapter.fromIndexEntry(
                m,
                manifestUrl: originUrl ?? '',
                subscriptionName: subName,
              ),
        ];
        return SourceImportResult(
          sources: sources,
          detectedLabel: 'Venera 漫画源仓库索引',
          subscription: originUrl != null
              ? SourceSubscription(
                  id: 'sub_${originUrl.hashCode.abs()}',
                  name: subName,
                  url: originUrl,
                  protocol: SourceProtocol.veneraJs,
                  lastUpdatedAt: DateTime.now(),
                  sourceCount: sources.length,
                )
              : null,
        );
      }

      // 3m. Auxiliary JSON arrays (`replaceRules.json`, `txtTocRule.json`, `httpTTS.json`)
      final aux = _tryParseAuxRuleList(maps);
      if (aux != null) return aux;
    }

    throw const FormatException(
      '无法识别的数据源结构。支持：Legado/笔书阁书源、Wenku8、Venera 漫画源、HGhub 插件/订阅、TVBox/苹果CMS、Kazumi 动漫规则、M3U 片单以及净化/分章/HTTP TTS 规则。',
    );
  }

  SourceImportResult? _tryParseAuxRuleList(List<Map<String, dynamic>> maps) {
    // 1. Replace / Purification Rules (`replaceRules.json` from Legado / 笔书阁)
    if (maps.any(
      (m) => m.containsKey('pattern') && m.containsKey('replacement'),
    )) {
      final rules = [
        for (final m in maps)
          if ((m['pattern']?.toString().trim() ?? '').isNotEmpty)
            TextReplaceRule.fromJson(m),
      ];
      if (rules.isNotEmpty) {
        return SourceImportResult(
          sources: const [],
          replaceRules: rules,
          detectedLabel: 'Legado / 笔书阁正文净化替换规则（${rules.length} 条）',
        );
      }
    }

    // 2. HTTP TTS Voice Configs (`httpTTS.json` from Legado / 笔书阁)
    if (maps.any(
      (m) =>
          m.containsKey('url') &&
          (m['url'].toString().contains('speakText') ||
              (m['contentType']?.toString().toLowerCase().contains('audio') ??
                  false)),
    )) {
      final tts = [
        for (final m in maps)
          if ((m['url']?.toString().trim() ?? '').isNotEmpty)
            HttpTtsConfig.fromJson(m),
      ];
      if (tts.isNotEmpty) {
        return SourceImportResult(
          sources: const [],
          httpTtsConfigs: tts,
          detectedLabel: 'HTTP TTS 朗读语音源（${tts.length} 条）',
        );
      }
    }

    // 3. TXT TOC Chapter Rules (`txtTocRule.json` from Legado / 笔书阁)
    if (maps.any((m) => m.containsKey('rule') && m.containsKey('name'))) {
      final tocRules = [
        for (final m in maps)
          if ((m['rule']?.toString().trim() ?? '').isNotEmpty)
            TxtTocRule.fromJson(m),
      ];
      if (tocRules.isNotEmpty) {
        return SourceImportResult(
          sources: const [],
          txtTocRules: tocRules,
          detectedLabel: 'TXT 自动分章目录规则（${tocRules.length} 条）',
        );
      }
    }

    return null;
  }
}
