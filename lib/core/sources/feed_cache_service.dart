import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/archive_item.dart';
import '../models/media_mode.dart';
import 'media_runtime_client.dart';

/// Persistent disk cache for aggregated discovery feeds & ranking shelves.
///
/// Eliminates the annoying cold-start spinner where reopening the app re-fetches
/// every online source from scratch: cached shelves hydrate synchronously on
/// boot and stay warm until the user explicitly taps Refresh or modifies sources.
class FeedCacheService {
  static const _prefsKey = 'omni_archive_discovery_feed_cache_v1';
  static const _prefsSelectedCatsKey = 'omni_archive_discovery_cats_v1';
  static const int _maxBuckets = 24;
  static const int _maxItemsPerBucket = 48;

  final Map<String, _CachedFeedBucket> _buckets = {};
  final Map<MediaMode, String> _selectedCategories = {};
  bool _loaded = false;

  bool get isLoaded => _loaded;

  Future<void> initialize() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final key = entry.key.toString();
        final val = entry.value;
        if (val is! Map) continue;
        final bucket = _CachedFeedBucket.fromJson(
          Map<String, dynamic>.from(val),
        );
        if (bucket != null && bucket.result.items.isNotEmpty) {
          _buckets[key] = bucket;
        }
      }
      final catsRaw = prefs.getString(_prefsSelectedCatsKey);
      if (catsRaw != null && catsRaw.isNotEmpty) {
        final catsDecoded = jsonDecode(catsRaw);
        if (catsDecoded is Map) {
          for (final e in catsDecoded.entries) {
            final mode = MediaMode.fromKey(e.key.toString());
            final catId = e.value?.toString() ?? '';
            if (catId.isNotEmpty) {
              _selectedCategories[mode] = catId;
            }
          }
        }
      }
    } catch (_) {
      // Ignore corrupt cache gracefully; fresh fetch will rebuild it.
    }
  }

  AggregatedFeedResult? get(String key) => _buckets[key]?.result;

  DateTime? updatedAt(String key) => _buckets[key]?.savedAt;

  String? selectedCategoryFor(MediaMode mode) => _selectedCategories[mode];

  Future<void> setSelectedCategory(MediaMode mode, String catId) async {
    if (_selectedCategories[mode] == catId) return;
    _selectedCategories[mode] = catId;
    try {
      final prefs = await SharedPreferences.getInstance();
      final out = <String, String>{
        for (final e in _selectedCategories.entries) e.key.name: e.value,
      };
      await prefs.setString(_prefsSelectedCatsKey, jsonEncode(out));
    } catch (_) {}
  }

  String? cacheAgeLabel(String key) {
    final ts = _buckets[key]?.savedAt;
    if (ts == null) return null;
    final now = DateTime.now();
    final diff = now.difference(ts);
    if (diff.inMinutes < 1) return '刚刚缓存';
    if (diff.inHours < 24 && ts.day == now.day) {
      final hh = ts.hour.toString().padLeft(2, '0');
      final mm = ts.minute.toString().padLeft(2, '0');
      return '$hh:$mm 缓存';
    }
    return '${ts.month}/${ts.day} 缓存';
  }

  Future<void> put(String key, AggregatedFeedResult result) async {
    if (result.items.isEmpty) return;
    final trimmedResult = AggregatedFeedResult(
      items: result.items.take(_maxItemsPerBucket).toList(),
      respondedSourceCount: result.respondedSourceCount,
      queriedSourceCount: result.queriedSourceCount,
    );
    _buckets.remove(key);
    _buckets[key] = _CachedFeedBucket(
      savedAt: DateTime.now(),
      result: trimmedResult,
    );
    while (_buckets.length > _maxBuckets) {
      _buckets.remove(_buckets.keys.first);
    }
    await _persist();
  }

  Future<void> clear() async {
    _buckets.clear();
    _selectedCategories.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsKey);
    await prefs.remove(_prefsSelectedCatsKey);
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final out = <String, dynamic>{
        for (final e in _buckets.entries) e.key: e.value.toJson(),
      };
      await prefs.setString(_prefsKey, jsonEncode(out));
    } catch (_) {}
  }
}

class _CachedFeedBucket {
  const _CachedFeedBucket({required this.savedAt, required this.result});

  final DateTime savedAt;
  final AggregatedFeedResult result;

  Map<String, dynamic> toJson() => {
    'savedAt': savedAt.toIso8601String(),
    'responded': result.respondedSourceCount,
    'queried': result.queriedSourceCount,
    'items': [for (final it in result.items) _encodeItem(it)],
  };

  static _CachedFeedBucket? fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    if (rawItems is! List) return null;
    final items = <MediaArchiveItem>[];
    for (final raw in rawItems) {
      if (raw is Map) {
        final parsed = _decodeItem(Map<String, dynamic>.from(raw));
        if (parsed != null) items.add(parsed);
      }
    }
    if (items.isEmpty) return null;
    return _CachedFeedBucket(
      savedAt:
          DateTime.tryParse(json['savedAt']?.toString() ?? '') ?? DateTime.now(),
      result: AggregatedFeedResult(
        items: items,
        respondedSourceCount: (json['responded'] as num?)?.toInt() ?? 1,
        queriedSourceCount: (json['queried'] as num?)?.toInt() ?? 1,
      ),
    );
  }

  static Map<String, dynamic> _encodeItem(MediaArchiveItem it) => {
    'id': it.id,
    'code': it.numericCode,
    'mode': it.mode.name,
    'title': it.title,
    'creator': it.creator,
    'sourceId': it.sourceId,
    'sourceLabel': it.sourceLabel,
    'status': it.statusLabel,
    'badge': it.badge,
    'desc': it.description.length > 260
        ? '${it.description.substring(0, 260)}...'
        : it.description,
    'tags': it.tags.take(6).toList(),
    if (it.coverUrl != null && it.coverUrl!.isNotEmpty) 'cover': it.coverUrl,
    'accent': it.accentColor.toARGB32(),
    'secondary': it.secondaryColor.toARGB32(),
    if (it.year.isNotEmpty) 'year': it.year,
    if (it.rating.isNotEmpty) 'rating': it.rating,
    if (it.remoteId != null && it.remoteId!.isNotEmpty) 'remoteId': it.remoteId,
    if (it.alternateSources.isNotEmpty)
      'alts': [
        for (final a in it.alternateSources.take(8))
          {
            'sid': a.sourceId,
            'slbl': a.sourceLabel,
            'rid': a.remoteId,
            't': a.title,
            if (a.badge.isNotEmpty) 'b': a.badge,
          },
      ],
  };

  static MediaArchiveItem? _decodeItem(Map<String, dynamic> m) {
    final id = m['id']?.toString() ?? '';
    final title = m['title']?.toString() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    final altsRaw = m['alts'] as List? ?? const [];
    final alts = <PlaybackSourceCandidate>[
      for (final a in altsRaw)
        if (a is Map && (a['sid']?.toString().isNotEmpty ?? false))
          PlaybackSourceCandidate(
            sourceId: a['sid'].toString(),
            sourceLabel: a['slbl']?.toString() ?? '',
            remoteId: a['rid']?.toString() ?? '',
            title: a['t']?.toString() ?? title,
            badge: a['b']?.toString() ?? '',
          ),
    ];
    return MediaArchiveItem(
      id: id,
      numericCode: (m['code'] as num?)?.toInt() ?? 10001,
      mode: MediaMode.fromKey(m['mode']?.toString() ?? 'novel'),
      title: title,
      creator: m['creator']?.toString() ?? '',
      sourceId: m['sourceId']?.toString() ?? '',
      sourceLabel: m['sourceLabel']?.toString() ?? '',
      statusLabel: m['status']?.toString() ?? '',
      badge: m['badge']?.toString() ?? '',
      description: m['desc']?.toString() ?? '',
      tags: [
        for (final t in (m['tags'] as List? ?? const [])) t.toString(),
      ],
      coverUrl: m['cover']?.toString(),
      accentColor: Color((m['accent'] as num?)?.toInt() ?? 0xFF1F242B),
      secondaryColor: Color((m['secondary'] as num?)?.toInt() ?? 0xFF566375),
      year: m['year']?.toString() ?? '',
      rating: m['rating']?.toString() ?? '',
      remoteId: m['remoteId']?.toString(),
      alternateSources: alts,
      detailLoaded: false,
    );
  }
}
