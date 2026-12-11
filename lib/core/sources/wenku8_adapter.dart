import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../models/archive_item.dart';
import '../models/media_mode.dart';
import '../models/source_models.dart';

/// Wenku8 (轻小说文库) data source protocol adapter.
///
/// Mirrors Wenku8_Flutter's clean open-source boundary:
/// - Keeps full XML parsing for search, volume/chapter catalog, and body with
///   `<!--image-->...<!--image-->` illustration markers.
/// - Contains NO hardcoded private endpoints, keys, or proprietary runtime code.
/// - Users (or a personal preloaded bundle) supply their own endpoint/relay or
///   native Android `MethodChannel` bridge via SourceDefinition.config.
class Wenku8SourceAdapter {
  Wenku8SourceAdapter({http.Client? client}) : _client = client ?? http.Client();

  static const MethodChannel legacyNativeChannel = MethodChannel(
    'org.mewx.wenku8/legacy_api',
  );

  final http.Client _client;

  /// Parse Wenku8 XML chapter list (`<package><volume vid="..."><chapter cid="...">`).
  static List<MediaEntry> parseChaptersXml(String xmlSource) {
    final document = XmlDocument.parse(xmlSource);
    if (document.rootElement.name.local == 'error') {
      throw const FormatException('轻小说文库目录接口返回错误');
    }
    final seenIds = <String>{};
    final entries = <MediaEntry>[];
    var index = 0;

    for (final element in document.findAllElements('chapter')) {
      final cid = element.getAttribute('cid')?.trim() ?? '';
      if (cid.isEmpty || !seenIds.add(cid)) continue;
      final parent = element.parentElement;
      final volumeTitle = parent != null && parent.name.local == 'volume'
          ? parent.children
                .where((n) => n is XmlText || n is XmlCDATA)
                .map((n) => n.value ?? '')
                .join()
                .trim()
          : '';
      entries.add(
        MediaEntry(
          id: cid,
          index: index++,
          title: element.innerText.trim(),
          volumeTitle: volumeTitle,
          lineName: '轻小说文库',
        ),
      );
    }
    return entries;
  }

  /// Parse Wenku8 XML search/list result (`<result><item aid="...">`).
  static List<MediaArchiveItem> parseSearchXml(
    String xmlSource, {
    required SourceDefinition source,
  }) {
    final trimmed = xmlSource.trim();
    if (trimmed == '19') return const [];
    final document = XmlDocument.parse(trimmed);
    if (document.rootElement.name.local != 'result') {
      throw const FormatException('轻小说文库搜索接口返回了非列表 XML');
    }

    final items = <MediaArchiveItem>[];
    final imageBase = source.config['imageBaseUrl']?.toString().trim() ?? '';
    for (final item in document.findAllElements('item')) {
      final aidStr = item.getAttribute('aid')?.trim() ?? '';
      final aid = int.tryParse(aidStr);
      if (aid == null || aid <= 0) continue;

      final fields = <String, String>{};
      for (final data in item.findElements('data')) {
        final name = data.getAttribute('name')?.trim();
        final value = data.getAttribute('value')?.trim() ?? data.innerText.trim();
        if (name != null && name.isNotEmpty) {
          fields[name] = value;
        }
      }

      final title = fields['Title'] ?? fields['title'] ?? '文库档案 #$aid';
      final author = fields['Author'] ?? fields['author'] ?? '未知作者';
      final status = fields['BookStatus'] ?? '';
      final isComplete = status.contains('完结') || status == '1';
      final coverUrl = fields['Cover']?.isNotEmpty == true
          ? fields['Cover']
          : (imageBase.isNotEmpty
                ? '${imageBase.replaceAll(RegExp(r'/+$'), '')}/${aid ~/ 1000}/$aid/${aid}s.jpg'
                : null);

      items.add(
        MediaArchiveItem(
          id: 'wenku8_${source.id}_$aid',
          numericCode: aid,
          mode: MediaMode.novel,
          title: title,
          creator: author,
          sourceId: source.id,
          sourceLabel: source.name,
          statusLabel: isComplete ? '已完结' : '连载中',
          isComplete: isComplete,
          description: fields['IntroPreview'] ?? fields['intro'] ?? '',
          tags: (fields['Tags'] ?? '')
              .split(RegExp(r'[\s,，/]+'))
              .where((t) => t.isNotEmpty)
              .toList(),
          coverUrl: coverUrl,
        ),
      );
    }
    return items;
  }

  /// Normalize Wenku8 chapter text while keeping `<!--image-->url<!--image-->` tags intact.
  static String normalizeBody(String rawText) {
    final normalized = rawText
        .replaceAllMapped(
          RegExp(r'<!--image-->(.*?)<!--image-->', dotAll: true),
          (m) {
            final url = m.group(1)?.trim() ?? '';
            if (url.isEmpty) return '\n\n[插图]\n\n';
            return '\n\n<!--image-->$url<!--image-->\n\n';
          },
        )
        .replaceAll(RegExp(r'\r\n?'), '\n')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join('\n\n');
    return normalized;
  }

  /// Extract all illustration URLs embedded in a Wenku8 normalized chapter body.
  static List<String> extractIllustrationUrls(String body) {
    final matches = RegExp(
      r'<!--image-->(https?://[^<\s]+)<!--image-->',
      caseSensitive: false,
    ).allMatches(body);
    return [for (final m in matches) ?m.group(1)];
  }

  /// Dispatch an action payload to either user's configured HTTP relay or native bridge.
  Future<String> requestRaw(SourceDefinition source, String action) async {
    final transport = source.config['transport']?.toString() ?? 'http_relay';
    if (transport == 'native_channel') {
      final text = await legacyNativeChannel.invokeMethod<String>('request', {
        'action': action,
      });
      if (text == null || text.trim().isEmpty) {
        throw const FormatException('原生 Wenku8 通道返回空内容');
      }
      return text;
    }

    final baseUrl = source.config['baseUrl']?.toString().trim() ?? '';
    if (baseUrl.isEmpty || baseUrl.contains('example.invalid')) {
      throw const FormatException(
        '轻小说文库数据源尚未配置有效接口地址，请在「数据源中心」填入你的中继接口或原生通道配置。',
      );
    }

    final uri = Uri.parse(baseUrl);
    final method = (source.config['method']?.toString() ?? 'POST').toUpperCase();
    final headers = <String, String>{
      'User-Agent': 'OmniArchive/0.1',
      ...source.defaultHeaders,
    };

    final http.Response response;
    if (method == 'GET') {
      final getUri = uri.replace(
        queryParameters: {...uri.queryParameters, 'request': action},
      );
      response = await _client
          .get(getUri, headers: headers)
          .timeout(const Duration(seconds: 15));
    } else {
      response = await _client
          .post(uri, headers: headers, body: {'request': action})
          .timeout(const Duration(seconds: 15));
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw FormatException('轻小说文库接口请求失败（HTTP ${response.statusCode}）');
    }
    return response.body;
  }

  Future<List<MediaArchiveItem>> search(
    SourceDefinition source,
    String keyword,
  ) async {
    final xml = await requestRaw(source, 'action=search&searchtype=articlename&searchkey=$keyword');
    return parseSearchXml(xml, source: source);
  }

  Future<List<MediaEntry>> loadCatalog(
    SourceDefinition source,
    int aid,
  ) async {
    final xml = await requestRaw(source, 'action=book&do=list&aid=$aid');
    return parseChaptersXml(xml);
  }

  Future<String> loadChapterContent(
    SourceDefinition source,
    int aid,
    String cid,
  ) async {
    final raw = await requestRaw(source, 'action=book&do=text&aid=$aid&cid=$cid');
    return normalizeBody(raw);
  }
}
