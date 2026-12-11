import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/archive_item.dart';
import '../models/media_mode.dart';
import '../models/source_models.dart';
import 'android_js_bridge.dart';

class HppCategory {
  const HppCategory({required this.id, required this.label});
  final String id;
  final String label;
}

class HppHomeResult {
  const HppHomeResult({
    required this.categories,
    required this.sectionTitle,
    required this.items,
    this.nextCursor,
  });

  final List<HppCategory> categories;
  final String sectionTitle;
  final List<MediaArchiveItem> items;
  final String? nextCursor;
}

class HppPlaybackStream {
  const HppPlaybackStream({
    required this.playUrl,
    required this.rawUrl,
    required this.format,
    required this.headers,
    this.label = '',
  });

  final String playUrl;
  final String rawUrl;
  final String format;
  final Map<String, String> headers;
  final String label;
}

/// Executes imported HGhub HPP 1.0 JS plugins against the local Web Preview
/// HPP runtime server (`/api/hpp/run`) or an externally configured runtime URL.
class HppRuntimeClient {
  HppRuntimeClient({http.Client? client}) : _client = client ?? http.Client();

  static const String configuredRuntimeBase = String.fromEnvironment(
    'HPP_RUNTIME_URL',
    defaultValue: '',
  );

  final http.Client _client;

  Uri _endpointUri(String path) {
    if (configuredRuntimeBase.isNotEmpty) {
      return Uri.parse(configuredRuntimeBase).resolve(path);
    }
    if (kIsWeb) {
      return Uri.base.resolve(path);
    }
    return Uri.parse('http://127.0.0.1:8765').resolve(path);
  }

  String _resolveMediaUrl(String raw) {
    if (raw.isEmpty) return '';
    if (raw.startsWith('http://') || raw.startsWith('https://')) return raw;
    return _endpointUri(raw).toString();
  }

  Future<Map<String, dynamic>> _invoke(
    SourceDefinition source, {
    required String action,
    Map<String, dynamic> params = const {},
  }) async {
    final payload = {
      'pluginId': source.config['pluginId']?.toString() ?? source.id,
      'script': source.config['script']?.toString() ?? '',
      'remoteScriptUrl':
          source.config['remoteScriptUrl']?.toString() ??
          source.originUrl ??
          '',
      'defaultHeaders': source.defaultHeaders,
      'action': action,
      'params': params,
    };

    if (!kIsWeb && configuredRuntimeBase.isEmpty) {
      if (AndroidJsBridge.isSupported) {
        return AndroidJsBridge.runHpp(payload);
      }
      throw const FormatException(
        'HGhub HPP JS 插件需要 JS 运行时；当前平台可导入苹果 CMS v10 / TVBox JSON / M3U 影视源，或在构建时配置 HPP_RUNTIME_URL。',
      );
    }

    final uri = _endpointUri('/api/hpp/run');

    final response = await _client
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 30));

    final decoded = jsonDecode(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('HPP 运行时返回了非 JSON 响应');
    }
    if (decoded['ok'] != true) {
      throw FormatException(
        decoded['error']?.toString() ?? 'HPP 插件执行失败（HTTP ${response.statusCode}）',
      );
    }
    final data = decoded['data'];
    return data is Map<String, dynamic> ? data : const {};
  }

  static const _palettePairs = [
    (Color(0xFF1A222B), Color(0xFF4A6885)),
    (Color(0xFF2B2724), Color(0xFF837563)),
    (Color(0xFF1E2D40), Color(0xFF6B93C2)),
    (Color(0xFF213130), Color(0xFF537D7A)),
    (Color(0xFF362635), Color(0xFF936D90)),
    (Color(0xFF273326), Color(0xFF688A65)),
  ];

  MediaArchiveItem _mapItem(
    Map<String, dynamic> raw, {
    required SourceDefinition source,
    required MediaMode mode,
    required int ordinal,
  }) {
    final remoteId = raw['id']?.toString() ?? '';
    final title = raw['title']?.toString().trim() ?? '未命名影片';
    final badge = raw['badge']?.toString().trim() ?? '';
    final coverRaw = raw['cover']?.toString().trim() ?? '';
    final cover = coverRaw.isNotEmpty ? _resolveMediaUrl(coverRaw) : null;
    final pair = _palettePairs[title.hashCode.abs() % _palettePairs.length];
    final numeric = 50000 + (remoteId.hashCode.abs() % 40000);

    return MediaArchiveItem(
      id: 'hpp_${source.id}_${remoteId.hashCode.abs()}_$ordinal',
      numericCode: numeric,
      mode: mode,
      title: title,
      creator: source.name,
      sourceId: source.id,
      sourceLabel: source.name,
      statusLabel: badge.isNotEmpty ? badge : (raw['type']?.toString() ?? '在线源'),
      badge: badge.isNotEmpty ? badge : 'HPP',
      description: raw['description']?.toString() ?? '来自 ${source.name} 的实时片源，点击加载多线路与选集。',
      coverUrl: cover,
      accentColor: pair.$1,
      secondaryColor: pair.$2,
      remoteId: remoteId,
      detailLoaded: false,
    );
  }

  Future<HppHomeResult> fetchHome(
    SourceDefinition source, {
    required MediaMode mode,
    String? categoryId,
    String? cursor,
  }) async {
    final data = await _invoke(
      source,
      action: 'home',
      params: {
        if (categoryId != null && categoryId.isNotEmpty)
          'categoryId': categoryId,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
    );

    final catsRaw = data['categories'] as List? ?? const [];
    final categories = [
      for (final c in catsRaw)
        if (c is Map)
          HppCategory(
            id: c['id']?.toString() ?? '',
            label: c['label']?.toString() ?? '',
          ),
    ];

    final itemsRaw = data['items'] as List? ?? const [];
    final items = <MediaArchiveItem>[];
    for (var i = 0; i < itemsRaw.length; i++) {
      final raw = itemsRaw[i];
      if (raw is Map) {
        items.add(
          _mapItem(
            Map<String, dynamic>.from(raw),
            source: source,
            mode: mode,
            ordinal: i,
          ),
        );
      }
    }

    return HppHomeResult(
      categories: categories,
      sectionTitle: data['sectionTitle']?.toString() ?? source.name,
      items: items,
      nextCursor: data['next']?.toString(),
    );
  }

  Future<List<MediaArchiveItem>> search(
    SourceDefinition source, {
    required String query,
    required MediaMode mode,
    String? cursor,
  }) async {
    final data = await _invoke(
      source,
      action: 'search',
      params: {
        'query': query,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
    );
    final itemsRaw = data['items'] as List? ?? const [];
    final items = <MediaArchiveItem>[];
    for (var i = 0; i < itemsRaw.length; i++) {
      final raw = itemsRaw[i];
      if (raw is Map) {
        items.add(
          _mapItem(
            Map<String, dynamic>.from(raw),
            source: source,
            mode: mode,
            ordinal: i,
          ),
        );
      }
    }
    return items;
  }

  Future<MediaArchiveItem> fetchDetail(
    SourceDefinition source,
    MediaArchiveItem item,
  ) async {
    final remoteId = item.remoteId;
    if (remoteId == null || remoteId.isEmpty) return item;

    final data = await _invoke(
      source,
      action: 'detail',
      params: {'id': remoteId},
    );

    final playlistsRaw = data['playlists'] as List? ?? const [];
    final lines = <MediaTrackLine>[];
    for (var i = 0; i < playlistsRaw.length; i++) {
      final pl = playlistsRaw[i];
      if (pl is! Map) continue;
      final label = pl['label']?.toString().trim() ?? '线路 ${i + 1}';
      final epsRaw = pl['episodes'] as List? ?? const [];
      final entries = <MediaEntry>[];
      for (var j = 0; j < epsRaw.length; j++) {
        final ep = epsRaw[j];
        if (ep is! Map) continue;
        entries.add(
          MediaEntry(
            id: ep['id']?.toString() ?? 'ep_${j + 1}',
            index: j,
            title: ep['label']?.toString().trim() ?? '第 ${j + 1} 集',
            lineName: label,
          ),
        );
      }
      if (entries.isNotEmpty) {
        lines.add(
          MediaTrackLine(
            id: pl['id']?.toString() ?? 'line_${i + 1}',
            label: label,
            entries: entries,
          ),
        );
      }
    }

    final coverRaw = data['cover']?.toString().trim() ?? '';
    final cover = coverRaw.isNotEmpty ? _resolveMediaUrl(coverRaw) : item.coverUrl;
    final desc = data['description']?.toString().trim();
    final tagsRaw = data['tags'];
    final tags = tagsRaw is List
        ? [for (final t in tagsRaw) t.toString()]
        : item.tags;

    return item.copyWith(
      title: data['title']?.toString().trim().isNotEmpty == true
          ? data['title'].toString().trim()
          : item.title,
      coverUrl: cover,
      description: (desc != null && desc.isNotEmpty) ? desc : item.description,
      tags: tags,
      lines: lines.isNotEmpty ? lines : item.lines,
      detailLoaded: true,
    );
  }

  Future<List<HppPlaybackStream>> resolvePlayback(
    SourceDefinition source, {
    required String mediaId,
    required String episodeId,
  }) async {
    final data = await _invoke(
      source,
      action: 'playback',
      params: {'mediaId': mediaId, 'episodeId': episodeId},
    );

    final streamsRaw = data['streams'] as List? ?? const [];
    final streams = <HppPlaybackStream>[];
    for (final raw in streamsRaw) {
      if (raw is! Map) continue;
      final playUrlRaw = raw['playUrl']?.toString() ?? raw['url']?.toString() ?? '';
      if (playUrlRaw.isEmpty) continue;
      final headersRaw = raw['headers'];
      final headers = <String, String>{};
      if (headersRaw is Map) {
        for (final e in headersRaw.entries) {
          headers[e.key.toString()] = e.value.toString();
        }
      }
      streams.add(
        HppPlaybackStream(
          playUrl: _resolveMediaUrl(playUrlRaw),
          rawUrl: raw['rawUrl']?.toString() ?? raw['url']?.toString() ?? '',
          format: raw['format']?.toString().toLowerCase() ?? 'hls',
          headers: headers,
          label: raw['label']?.toString() ?? raw['quality']?.toString() ?? '',
        ),
      );
    }
    return streams;
  }
}
