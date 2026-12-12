import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../models/archive_item.dart';
import '../models/media_mode.dart';
import '../models/source_models.dart';
import '../reader/text_processing_service.dart';
import 'android_js_bridge.dart';
import 'hpp_runtime_client.dart';
import 'native_direct_runtime.dart';
import 'remote_image_headers.dart';
import 'source_health_service.dart';
import 'wenku8_adapter.dart';

class SourceFeedTab {
  const SourceFeedTab({required this.id, required this.label});
  final String id;
  final String label;
}

class SourceFeedResult {
  const SourceFeedResult({
    required this.tabs,
    required this.sectionTitle,
    required this.items,
    this.nextCursor,
  });

  final List<SourceFeedTab> tabs;
  final String sectionTitle;
  final List<MediaArchiveItem> items;
  final String? nextCursor;
}

class AggregatedFeedResult {
  const AggregatedFeedResult({
    required this.items,
    required this.respondedSourceCount,
    required this.queriedSourceCount,
    this.errors = const [],
  });

  final List<MediaArchiveItem> items;
  final int respondedSourceCount;
  final int queriedSourceCount;
  final List<String> errors;
}

class SearchProgressSnapshot {
  const SearchProgressSnapshot({
    required this.items,
    required this.completedCount,
    required this.totalTargeted,
    required this.hitSourceCount,
    required this.errorCount,
    required this.sourceHitCounts,
    required this.done,
  });

  final List<MediaArchiveItem> items;
  final int completedCount;
  final int totalTargeted;
  final int hitSourceCount;
  final int errorCount;
  final Map<String, int> sourceHitCounts;
  final bool done;
}

/// Unified remote execution facade spanning ALL 4 OmniArchive protocols:
/// - `hghubHpp`  -> `/api/hpp/run`    (Video & Anime)
/// - `veneraJs`  -> `/api/venera/run` (Manga)
/// - `legado`    -> `/api/legado/run` (Novel & Legado Manga)
/// - `wenku8`    -> `/api/wenku8/run` (Light Novel Wenku8 XML)
class MediaRuntimeClient {
  MediaRuntimeClient({
    http.Client? client,
    HppRuntimeClient? hppClient,
    NativeDirectRuntime? directRuntime,
    this.health,
  }) : _client = client ?? http.Client(),
       _hpp = hppClient ?? HppRuntimeClient(client: client),
       _direct = directRuntime ?? NativeDirectRuntime(client: client);

  final http.Client _client;
  final HppRuntimeClient _hpp;
  final NativeDirectRuntime _direct;
  final SourceHealthService? health;
  int _activePageResolvers = 0;
  final Queue<Completer<void>> _pageResolverWaiters = Queue<Completer<void>>();
  final Map<String, Future<String>> _inflightVeneraPages = {};

  /// True on standalone Android/iOS/Desktop builds when no external runtime server
  /// (`HPP_RUNTIME_URL`) is configured; executes MacCMS, Legado, Wenku8, M3U &
  /// Kazumi directly on-device in Dart without needing a local Node server.
  bool get _useDirectNative =>
      !kIsWeb && HppRuntimeClient.configuredRuntimeBase.isEmpty;

  Uri _endpointUri(String path) {
    if (HppRuntimeClient.configuredRuntimeBase.isNotEmpty) {
      return Uri.parse(HppRuntimeClient.configuredRuntimeBase).resolve(path);
    }
    if (kIsWeb) return Uri.base.resolve(path);
    return Uri.parse('http://127.0.0.1:8765').resolve(path);
  }

  String _resolveUrl(String raw) {
    if (raw.isEmpty) return '';
    if (raw.startsWith('http://') ||
        raw.startsWith('https://') ||
        raw.startsWith('data:')) {
      return raw;
    }
    return _endpointUri(raw).toString();
  }

  Future<Map<String, dynamic>> _runVenera(Map<String, dynamic> payload) async {
    final data = _useDirectNative
        ? (AndroidJsBridge.isSupported
              ? await AndroidJsBridge.runVenera(payload)
              : throw const FormatException(
                  'Venera JS 漫画源需要 JS 运行时；当前平台可导入 Legado 漫画源，或构建时通过 HPP_RUNTIME_URL 连接局域网运行时。',
                ))
        : await _postJson('/api/venera/run', payload);
    RemoteImageHeaders.registerAll(data['coverHeaders']);
    RemoteImageHeaders.registerAll(data['imageHeaders']);
    return data;
  }

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    final res = await _client
        .post(
          _endpointUri(path),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 30));

    final decoded = jsonDecode(
      utf8.decode(res.bodyBytes, allowMalformed: true),
    );
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('运行时返回了非 JSON 响应');
    }
    if (decoded['ok'] != true) {
      throw FormatException(
        decoded['error']?.toString() ?? '数据源执行失败（HTTP ${res.statusCode}）',
      );
    }
    final data = decoded['data'];
    return data is Map<String, dynamic> ? data : const {};
  }

  static const _palettes = [
    (Color(0xFF1F242B), Color(0xFF566375)),
    (Color(0xFF283A3E), Color(0xFF6B8A91)),
    (Color(0xFF3E2D28), Color(0xFF8C695B)),
    (Color(0xFF2B3A2E), Color(0xFF6B856E)),
    (Color(0xFF1F2735), Color(0xFF5D769C)),
    (Color(0xFF3A2838), Color(0xFF9C7097)),
  ];

  (Color, Color) _paletteFor(String key) =>
      _palettes[key.hashCode.abs() % _palettes.length];

  /// Normalize movie/series/anime/comic titles for cross-source deduplication & source switching.
  static String normalizeMediaTitle(String raw) {
    var s = TextProcessingService.toSimplified(raw.trim()).toLowerCase();
    // Strip trailing bracketed quality/edition tags like [4K], (HD), 【国语】
    s = s.replaceAll(RegExp(r'[\[\(（【][^\]\)）】]{0,18}[\]\)）】]'), '');
    // Strip common quality suffixes
    s = s.replaceAll(
      RegExp(
        r'\b(4k|2160p|1080p|720p|hd|bd|ts|tc|uhd|hdr|web-?dl|remux)\b',
        caseSensitive: false,
      ),
      '',
    );
    s = s.replaceAll(RegExp(r'(高清|蓝光|超清|抢先版|未删减|无修|中字|国语|粤语|双语)'), '');
    // Keep CJK characters, Kana, Hangul, ASCII letters, and digits (preserving season numbers!)
    s = s.replaceAll(RegExp(r'[^\u4e00-\u9fa5\u3040-\u30ff\uac00-\ud7afa-z0-9]'), '');
    return s;
  }

  /// Scores and sorts merged search results so exact / prefix / multi-source
  /// title matches always appear at the top instead of getting buried by loose
  /// recommendations from noisy sources.
  static List<MediaArchiveItem> rankSearchResults(
    List<MediaArchiveItem> items,
    String query,
  ) {
    final normQ = normalizeMediaTitle(query);
    final rawQ = TextProcessingService.toSimplified(query.trim()).toLowerCase();
    if (normQ.isEmpty && rawQ.isEmpty) return items;
    final tokens = rawQ
        .split(RegExp(r'\s+'))
        .map(normalizeMediaTitle)
        .where((t) => t.isNotEmpty)
        .toList();

    int scoreOf(MediaArchiveItem item) {
      final normTitle = normalizeMediaTitle(item.title);
      final simpCreator =
          TextProcessingService.toSimplified(item.creator).toLowerCase();
      final simpTags = item.tags
          .map((t) => TextProcessingService.toSimplified(t).toLowerCase())
          .join(' ');
      final simpDesc =
          TextProcessingService.toSimplified(item.description).toLowerCase();

      var score = 0;
      if (normQ.isNotEmpty) {
        if (normTitle == normQ) {
          score += 1000;
        } else if (normTitle.startsWith(normQ)) {
          score += 560;
        } else if (normTitle.contains(normQ)) {
          score += 320;
        } else if (normQ.length >= 2 && normQ.contains(normTitle) && normTitle.length >= 2) {
          score += 200;
        }
      }
      if (score == 0 && tokens.length > 1) {
        final matched = tokens.where(normTitle.contains).length;
        if (matched == tokens.length) {
          score += 260;
        } else if (matched > 0) {
          score += 80 * matched;
        }
      }
      if (rawQ.isNotEmpty) {
        if (simpCreator.contains(rawQ)) score += 140;
        if (simpTags.contains(rawQ)) score += 70;
        if (score == 0 && simpDesc.contains(rawQ)) score += 40;
      }
      // Reward consensus across multiple sources
      if (item.alternateSources.length > 1) {
        score += (item.alternateSources.length - 1) * 45;
      }
      // Prefer items with cover artwork slightly on ties
      if (item.coverUrl != null && item.coverUrl!.isNotEmpty) {
        score += 10;
      }
      // Shorter title tie-breaker (prefer main series over long spin-offs)
      score -= (normTitle.length > 40 ? 40 : normTitle.length);
      return score;
    }

    final indexed = [
      for (var i = 0; i < items.length; i++) (item: items[i], score: scoreOf(items[i]), idx: i),
    ];
    indexed.sort((a, b) {
      final diff = b.score.compareTo(a.score);
      return diff != 0 ? diff : a.idx.compareTo(b.idx);
    });
    return [for (final e in indexed) e.item];
  }

  /// True concurrent worker-pool search (no lock-step batch stalls!) that
  /// streams deduplicated, relevance-ranked results as each source responds.
  Future<SearchProgressSnapshot> searchAggregatedSources(
    List<SourceDefinition> sources, {
    required String query,
    MediaMode? scope,
    int concurrency = 6,
    Duration perSourceTimeout = const Duration(seconds: 10),
    bool Function()? isCancelled,
    void Function(SearchProgressSnapshot snapshot)? onUpdate,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || sources.isEmpty) {
      return const SearchProgressSnapshot(
        items: [],
        completedCount: 0,
        totalTargeted: 0,
        hitSourceCount: 0,
        errorCount: 0,
        sourceHitCounts: {},
        done: true,
      );
    }

    final perSourceByMode = <MediaMode, List<List<MediaArchiveItem>>>{};
    final sourceHitCounts = <String, int>{};
    var completed = 0;
    var hits = 0;
    var errors = 0;
    var nextIndex = 0;

    SearchProgressSnapshot buildSnapshot({required bool done}) {
      final merged = <MediaArchiveItem>[
        for (final modeGroup in perSourceByMode.values)
          ...deduplicateAndMergeItems(modeGroup),
      ];
      return SearchProgressSnapshot(
        items: rankSearchResults(merged, trimmed),
        completedCount: completed,
        totalTargeted: sources.length,
        hitSourceCount: hits,
        errorCount: errors,
        sourceHitCounts: Map<String, int>.unmodifiable(sourceHitCounts),
        done: done,
      );
    }

    Future<void> worker() async {
      while (true) {
        if (isCancelled?.call() == true) return;
        if (nextIndex >= sources.length) return;
        final src = sources[nextIndex++];
        final targetMode = scope ?? src.mediaModes.first;
        final sw = Stopwatch()..start();
        try {
          final list = await search(
            src,
            query: trimmed,
            mode: targetMode,
          ).timeout(perSourceTimeout);
          sw.stop();
          if (isCancelled?.call() == true) return;
          if (list.isNotEmpty) {
            health?.recordSuccess(
              src.id,
              latencyMs: sw.elapsedMilliseconds,
              itemCount: list.length,
            );
            hits++;
            sourceHitCounts[src.name] =
                (sourceHitCounts[src.name] ?? 0) + list.length;
            perSourceByMode
                .putIfAbsent(targetMode, () => <List<MediaArchiveItem>>[])
                .add(list);
          }
        } catch (e) {
          sw.stop();
          if (isCancelled?.call() == true) return;
          errors++;
          health?.recordFailure(
            src.id,
            latencyMs: sw.elapsedMilliseconds,
            error: e.toString().replaceFirst('FormatException: ', ''),
          );
        } finally {
          completed++;
          if (isCancelled?.call() != true) {
            onUpdate?.call(
              buildSnapshot(done: completed >= sources.length),
            );
          }
        }
      }
    }

    final workerCount =
        sources.length < concurrency ? sources.length : concurrency;
    await Future.wait([for (var w = 0; w < workerCount; w++) worker()]);
    return buildSnapshot(done: true);
  }

  /// Merge items returned by multiple video/anime sources into ONE deduplicated catalog,
  /// attaching every matching source to `alternateSources` for instant in-player switching.
  static List<MediaArchiveItem> deduplicateAndMergeItems(
    List<List<MediaArchiveItem>> perSourceLists,
  ) {
    // Round-robin interleave across sources so every source's featured titles surface early.
    final interleaved = <MediaArchiveItem>[];
    final maxLen = perSourceLists.fold<int>(
      0,
      (m, list) => list.length > m ? list.length : m,
    );
    for (var i = 0; i < maxLen; i++) {
      for (final list in perSourceLists) {
        if (i < list.length) interleaved.add(list[i]);
      }
    }

    final merged = <MediaArchiveItem>[];
    final keyToIndex = <String, int>{};

    for (final item in interleaved) {
      final norm = normalizeMediaTitle(item.title);
      final key = norm.isNotEmpty ? norm : item.id;
      final candidate = item.remoteId != null && item.remoteId!.isNotEmpty
          ? PlaybackSourceCandidate(
              sourceId: item.sourceId,
              sourceLabel: item.sourceLabel,
              remoteId: item.remoteId!,
              title: item.title,
              badge: item.badge,
            )
          : null;

      final existingIdx = keyToIndex[key];
      if (existingIdx == null) {
        keyToIndex[key] = merged.length;
        merged.add(
          candidate != null && item.alternateSources.isEmpty
              ? item.copyWith(alternateSources: [candidate])
              : item,
        );
      } else if (candidate != null) {
        final existing = merged[existingIdx];
        final alreadyHas = existing.alternateSources.any(
          (c) => c.sourceId == candidate.sourceId,
        );
        final updatedAlts = alreadyHas
            ? existing.alternateSources
            : [...existing.alternateSources, candidate];
        final betterCover =
            (existing.coverUrl == null || existing.coverUrl!.isEmpty) &&
                (item.coverUrl != null && item.coverUrl!.isNotEmpty)
            ? item.coverUrl
            : existing.coverUrl;
        merged[existingIdx] = existing.copyWith(
          coverUrl: betterCover,
          alternateSources: updatedAlts,
        );
      }
    }
    return merged;
  }

  /// Concurrently aggregates enabled sources for ANY mode (Novel / Manga / Video / Anime)
  /// into ONE unified, deduplicated catalog — with health-ranked ordering, bounded concurrency,
  /// and optional progressive [onPartial] callbacks so the UI renders as soon as the fastest
  /// source responds instead of waiting for slow/broken sources to time out.
  Future<AggregatedFeedResult> fetchAggregatedFeed(
    List<SourceDefinition> sources, {
    required MediaMode mode,
    List<String> categoryKeywords = const [],
    int maxSources = 8,
    int concurrency = 8,
    Duration perSourceTimeout = const Duration(seconds: 7),
    bool earlyFinishOnEnough = true,
    void Function(AggregatedFeedResult partial)? onPartial,
  }) async {
    final ranked = health != null ? health!.rankSources(sources) : sources;
    final targets = ranked.take(maxSources).toList();
    if (targets.isEmpty) {
      return const AggregatedFeedResult(
        items: [],
        respondedSourceCount: 0,
        queriedSourceCount: 0,
      );
    }

    final perSourceItems = <List<MediaArchiveItem>>[];
    final errors = <String>[];
    var responded = 0;
    var nextIndex = 0;
    var finished = false;
    final doneSignal = Completer<void>();

    void finishNow() {
      if (!finished) {
        finished = true;
        if (!doneSignal.isCompleted) doneSignal.complete();
      }
    }

    Future<void> worker() async {
      while (true) {
        if (finished || nextIndex >= targets.length) return;
        final src = targets[nextIndex++];
        final sw = Stopwatch()..start();
        try {
          final home = await fetchFeed(
            src,
            mode: mode,
          ).timeout(perSourceTimeout);
          sw.stop();
          health?.recordSuccess(
            src.id,
            latencyMs: sw.elapsedMilliseconds,
            itemCount: home.items.length,
          );
          if (finished) return;

          var chosenItems = home.items;
          if (categoryKeywords.isNotEmpty) {
            SourceFeedTab? matchedTab;
            for (final tab in home.tabs) {
              final lbl = tab.label.toLowerCase();
              if (categoryKeywords.any((kw) => lbl.contains(kw))) {
                matchedTab = tab;
                break;
              }
            }
            if (matchedTab != null) {
              final catRes = await fetchFeed(
                src,
                mode: mode,
                tabId: matchedTab.id,
              ).timeout(perSourceTimeout);
              if (catRes.items.isNotEmpty) {
                chosenItems = catRes.items;
              }
            } else {
              // Match against item metadata when source exposes no matching tab
              chosenItems = [
                for (final it in home.items)
                  if (categoryKeywords.any(
                    (kw) =>
                        '${it.title} ${it.creator} ${it.tags.join(' ')} ${it.statusLabel} ${it.badge} ${it.description}'
                            .toLowerCase()
                            .contains(kw),
                  ))
                    it,
              ];
              if (chosenItems.isEmpty &&
                  mode == MediaMode.anime &&
                  src.mediaModes.length == 1 &&
                  src.mediaModes.first == MediaMode.anime &&
                  categoryKeywords.contains('动漫')) {
                chosenItems = home.items;
              }
            }
          }

          if (chosenItems.isNotEmpty && !finished) {
            responded++;
            perSourceItems.add(chosenItems);
            final merged = deduplicateAndMergeItems(perSourceItems);
            onPartial?.call(
              AggregatedFeedResult(
                items: merged,
                respondedSourceCount: responded,
                queriedSourceCount: targets.length,
                errors: List.unmodifiable(errors),
              ),
            );
            // Once 3+ fast sources have delivered 24+ deduplicated items, return
            // immediately instead of stalling the spinner on dead/slow hosts!
            if (earlyFinishOnEnough && responded >= 3 && merged.length >= 24) {
              finishNow();
              return;
            }
          }
        } catch (e) {
          sw.stop();
          final msg = e.toString().replaceFirst('FormatException: ', '');
          health?.recordFailure(
            src.id,
            latencyMs: sw.elapsedMilliseconds,
            error: msg,
          );
          if (!finished) {
            errors.add('${src.name}: $msg');
          }
        }
      }
    }

    final workerCount =
        targets.length < concurrency ? targets.length : concurrency;
    unawaited(
      Future.wait([
        for (var w = 0; w < workerCount; w++) worker(),
      ]).whenComplete(finishNow),
    );
    await doneSignal.future;

    return AggregatedFeedResult(
      items: deduplicateAndMergeItems(perSourceItems),
      respondedSourceCount: responded,
      queriedSourceCount: targets.length,
      errors: List.unmodifiable(errors),
    );
  }

  /// Backward-compatible alias for Video & Anime aggregated discovery.
  Future<AggregatedFeedResult> fetchAggregatedVideoFeed(
    List<SourceDefinition> sources, {
    required MediaMode mode,
    List<String> categoryKeywords = const [],
  }) => fetchAggregatedFeed(
    sources,
    mode: mode,
    categoryKeywords: categoryKeywords,
    maxSources: 6,
  );

  /// Searches other enabled sources (any mode: Novel / Manga / Video / Anime) by title
  /// using a true non-blocking worker pool with streaming [onMatch] callbacks and
  /// early termination once [stopAfterMatches] healthy matches arrive.
  Future<List<PlaybackSourceCandidate>> findAlternateSourcesForTitle(
    List<SourceDefinition> sources, {
    required String title,
    required MediaMode mode,
    Set<String> excludeSourceIds = const {},
    int maxSources = 18,
    int concurrency = 8,
    int stopAfterMatches = 5,
    Duration perSourceTimeout = const Duration(seconds: 6),
    void Function(List<PlaybackSourceCandidate> matches)? onMatch,
    bool Function()? isCancelled,
  }) async {
    final cleanQuery = title
        .replaceAll(RegExp(r'[\[\(（【][^\]\)）】]{0,18}[\]\)）】]'), '')
        .trim();
    final targetNorm = normalizeMediaTitle(cleanQuery);
    if (cleanQuery.isEmpty || targetNorm.isEmpty) return const [];

    final filtered = [
      for (final s in sources)
        if (!excludeSourceIds.contains(s.id) &&
            s.protocol != SourceProtocol.local)
          s,
    ];
    final ranked = health != null ? health!.rankSources(filtered) : filtered;
    final targets = ranked.take(maxSources).toList();
    if (targets.isEmpty) return const [];

    final scored = <({PlaybackSourceCandidate cand, int score})>[];
    final seenIds = <String>{};
    var nextIndex = 0;
    var finished = false;
    final doneSignal = Completer<void>();

    void finishNow() {
      if (!finished) {
        finished = true;
        if (!doneSignal.isCompleted) doneSignal.complete();
      }
    }

    List<PlaybackSourceCandidate> currentSorted() {
      final copy = [...scored]..sort((a, b) => b.score.compareTo(a.score));
      return [for (final e in copy) e.cand];
    }

    Future<void> worker() async {
      while (true) {
        if (finished ||
            isCancelled?.call() == true ||
            nextIndex >= targets.length) {
          return;
        }
        final src = targets[nextIndex++];
        final sw = Stopwatch()..start();
        try {
          final results = await search(
            src,
            query: cleanQuery,
            mode: mode,
          ).timeout(perSourceTimeout);
          sw.stop();
          if (results.isNotEmpty) {
            health?.recordSuccess(
              src.id,
              latencyMs: sw.elapsedMilliseconds,
              itemCount: results.length,
            );
          }
          if (finished || isCancelled?.call() == true) return;
          MediaArchiveItem? best;
          var bestScore = 0;
          for (final item in results) {
            if (item.remoteId == null || item.remoteId!.isEmpty) continue;
            final norm = normalizeMediaTitle(item.title);
            if (norm.isEmpty) continue;
            var score = 0;
            if (norm == targetNorm) {
              score = 100;
            } else if (norm.startsWith(targetNorm) ||
                targetNorm.startsWith(norm)) {
              score = 70;
            } else if (norm.contains(targetNorm) ||
                targetNorm.contains(norm)) {
              score = 45;
            }
            if (score > bestScore) {
              bestScore = score;
              best = item;
            }
          }
          if (best != null && bestScore >= 45 && seenIds.add(src.id)) {
            scored.add((
              cand: PlaybackSourceCandidate(
                sourceId: src.id,
                sourceLabel: src.name,
                remoteId: best.remoteId!,
                title: best.title,
                badge: best.badge,
              ),
              score: bestScore,
            ));
            final snapshot = currentSorted();
            onMatch?.call(snapshot);
            if (stopAfterMatches > 0 && scored.length >= stopAfterMatches) {
              finishNow();
              return;
            }
          }
        } catch (e) {
          sw.stop();
          health?.recordFailure(
            src.id,
            latencyMs: sw.elapsedMilliseconds,
            error: e.toString().replaceFirst('FormatException: ', ''),
          );
        }
      }
    }

    final workerCount =
        targets.length < concurrency ? targets.length : concurrency;
    unawaited(
      Future.wait([
        for (var w = 0; w < workerCount; w++) worker(),
      ]).whenComplete(finishNow),
    );
    await doneSignal.future;

    return currentSorted();
  }

  // ==========================================================================
  // 1. UNIFIED FEED / EXPLORE (ALL 4 MODES)
  // ==========================================================================

  Future<SourceFeedResult> fetchFeed(
    SourceDefinition source, {
    required MediaMode mode,
    String? tabId,
    String? cursor,
  }) async {
    switch (source.protocol) {
      case SourceProtocol.hghubHpp:
        final res = await _hpp.fetchHome(
          source,
          mode: mode,
          categoryId: tabId,
          cursor: cursor,
        );
        return SourceFeedResult(
          tabs: [
            for (final c in res.categories)
              SourceFeedTab(id: c.id, label: c.label),
          ],
          sectionTitle: res.sectionTitle,
          items: res.items,
          nextCursor: res.nextCursor,
        );

      case SourceProtocol.veneraJs:
        final data = await _runVenera({
          'script': source.config['script']?.toString() ?? '',
          'remoteScriptUrl':
              source.config['remoteScriptUrl']?.toString() ??
              source.originUrl ??
              '',
          'action': 'explore',
          'params': {
            'tabIndex': int.tryParse(tabId ?? '0') ?? 0,
            'page': int.tryParse(cursor ?? '1') ?? 1,
          },
        });
        final tabsRaw = data['tabs'] as List? ?? const [];
        final itemsRaw = data['items'] as List? ?? const [];
        return SourceFeedResult(
          tabs: [
            for (final t in tabsRaw)
              if (t is Map)
                SourceFeedTab(
                  id: t['id']?.toString() ?? '0',
                  label: t['label']?.toString() ?? '探索',
                ),
          ],
          sectionTitle: data['sectionTitle']?.toString() ?? source.name,
          items: [
            for (var i = 0; i < itemsRaw.length; i++)
              if (itemsRaw[i] is Map)
                _mapVeneraItem(
                  Map<String, dynamic>.from(itemsRaw[i] as Map),
                  source: source,
                  ordinal: i,
                ),
          ],
        );

      case SourceProtocol.legado:
        final data = _useDirectNative
            ? await _direct.runLegado(
                config: source.config,
                action: 'explore',
                params: {
                  'tabIndex': int.tryParse(tabId ?? '0') ?? 0,
                  'page': int.tryParse(cursor ?? '1') ?? 1,
                },
              )
            : await _postJson('/api/legado/run', {
                'config': source.config,
                'action': 'explore',
                'params': {
                  'tabIndex': int.tryParse(tabId ?? '0') ?? 0,
                  'page': int.tryParse(cursor ?? '1') ?? 1,
                },
              });
        final tabsRaw = data['tabs'] as List? ?? const [];
        final itemsRaw = data['items'] as List? ?? const [];
        return SourceFeedResult(
          tabs: [
            for (final t in tabsRaw)
              if (t is Map)
                SourceFeedTab(
                  id: t['id']?.toString() ?? '0',
                  label: t['label']?.toString() ?? '发现',
                ),
          ],
          sectionTitle: data['sectionTitle']?.toString() ?? source.name,
          items: [
            for (var i = 0; i < itemsRaw.length; i++)
              if (itemsRaw[i] is Map)
                _mapLegadoItem(
                  Map<String, dynamic>.from(itemsRaw[i] as Map),
                  source: source,
                  mode: mode,
                  ordinal: i,
                ),
          ],
        );

      case SourceProtocol.wenku8:
        if (_useDirectNative) {
          return _direct.fetchWenku8FeedDirect(source, tabId: tabId);
        }
        final sort = tabId ?? 'lastupdate';
        final data = await _postJson('/api/wenku8/run', {
          'config': source.config,
          'defaultHeaders': source.defaultHeaders,
          'wenkuAction': 'action=novellist&sort=$sort&page=1&t=0',
        });
        final xml = data['raw']?.toString() ?? '';
        final items = Wenku8SourceAdapter.parseSearchXml(xml, source: source)
            .map(
              (item) => item.copyWith(
                remoteId: item.numericCode.toString(),
                detailLoaded: false,
                coverUrl: item.coverUrl != null
                    ? _endpointUri(
                        '/api/proxy/image?url=${Uri.encodeQueryComponent(item.coverUrl!)}',
                      ).toString()
                    : null,
              ),
            )
            .toList();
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

      case SourceProtocol.macCms:
        final apiUrl =
            source.config['apiUrl']?.toString() ?? source.originUrl ?? '';
        final data = _useDirectNative
            ? await _direct.runMacCms(
                apiUrl: apiUrl,
                action: 'home',
                config: source.config,
                params: {
                  if (tabId != null && tabId.isNotEmpty) 'tabId': tabId,
                  'page': int.tryParse(cursor ?? '1') ?? 1,
                },
              )
            : await _postJson('/api/maccms/run', {
                'config': source.config,
                'apiUrl': apiUrl,
                'action': 'home',
                'params': {
                  if (tabId != null && tabId.isNotEmpty) 'tabId': tabId,
                  'page': int.tryParse(cursor ?? '1') ?? 1,
                },
              });
        final tabsRaw = data['tabs'] as List? ?? const [];
        final itemsRaw = data['items'] as List? ?? const [];
        return SourceFeedResult(
          tabs: [
            for (final t in tabsRaw)
              if (t is Map)
                SourceFeedTab(
                  id: t['id']?.toString() ?? '',
                  label: t['label']?.toString() ?? '分类',
                ),
          ],
          sectionTitle: data['sectionTitle']?.toString() ?? source.name,
          items: [
            for (var i = 0; i < itemsRaw.length; i++)
              if (itemsRaw[i] is Map)
                _mapMacCmsItem(
                  Map<String, dynamic>.from(itemsRaw[i] as Map),
                  source: source,
                  mode: mode,
                  ordinal: i,
                ),
          ],
        );

      case SourceProtocol.kazumi:
        if (_useDirectNative) {
          return SourceFeedResult(
            tabs: const [],
            sectionTitle: source.name,
            items: const [],
          );
        }
        final data = await _postJson('/api/kazumi/run', {
          'config': source.config,
          'action': 'home',
        });
        return SourceFeedResult(
          tabs: const [],
          sectionTitle: data['sectionTitle']?.toString() ?? source.name,
          items: const [],
        );

      case SourceProtocol.m3u:
        return _buildM3uFeed(source, mode: mode, tabId: tabId);

      case SourceProtocol.local:
        return const SourceFeedResult(
          tabs: [],
          sectionTitle: '本地归档',
          items: [],
        );
    }
  }

  // ==========================================================================
  // 2. UNIFIED SEARCH (ALL 4 PROTOCOLS)
  // ==========================================================================

  Future<List<MediaArchiveItem>> search(
    SourceDefinition source, {
    required String query,
    required MediaMode mode,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final altQuery = TextProcessingService.alternateScriptQuery(trimmed);

    Future<List<MediaArchiveItem>> runWithQuery(String q) async {
      switch (source.protocol) {
        case SourceProtocol.hghubHpp:
          return _hpp.search(source, query: q, mode: mode);

        case SourceProtocol.veneraJs:
          if (_useDirectNative && !AndroidJsBridge.isSupported) return const [];
          final data = await _runVenera({
            'script': source.config['script']?.toString() ?? '',
            'remoteScriptUrl':
                source.config['remoteScriptUrl']?.toString() ??
                source.originUrl ??
                '',
            'action': 'search',
            'params': {
              'query': q,
              if (altQuery.isNotEmpty && altQuery != q) 'altQuery': altQuery,
              'page': 1,
            },
          });
          final itemsRaw = data['items'] as List? ?? const [];
          return [
            for (var i = 0; i < itemsRaw.length; i++)
              if (itemsRaw[i] is Map)
                _mapVeneraItem(
                  Map<String, dynamic>.from(itemsRaw[i] as Map),
                  source: source,
                  ordinal: i,
                ),
          ];

        case SourceProtocol.legado:
          final data = _useDirectNative
              ? await _direct.runLegado(
                  config: source.config,
                  action: 'search',
                  params: {'query': q, 'page': 1},
                )
              : await _postJson('/api/legado/run', {
                  'config': source.config,
                  'action': 'search',
                  'params': {'query': q, 'page': 1},
                });
          final itemsRaw = data['items'] as List? ?? const [];
          return [
            for (var i = 0; i < itemsRaw.length; i++)
              if (itemsRaw[i] is Map)
                _mapLegadoItem(
                  Map<String, dynamic>.from(itemsRaw[i] as Map),
                  source: source,
                  mode: mode,
                  ordinal: i,
                ),
          ];

        case SourceProtocol.wenku8:
          final wenkuAction =
              'action=search&searchtype=articlename&searchkey=${Uri.encodeQueryComponent(q)}';
          final xml = _useDirectNative
              ? await _direct.runWenku8(
                  source: source,
                  wenkuAction: wenkuAction,
                )
              : (await _postJson('/api/wenku8/run', {
                    'config': source.config,
                    'defaultHeaders': source.defaultHeaders,
                    'wenkuAction': wenkuAction,
                  }))['raw']?.toString() ??
                  '';
          return Wenku8SourceAdapter.parseSearchXml(xml, source: source)
              .map(
                (item) => item.copyWith(
                  remoteId: item.numericCode.toString(),
                  detailLoaded: false,
                  coverUrl: item.coverUrl != null
                      ? (_useDirectNative
                            ? item.coverUrl
                            : _endpointUri(
                                '/api/proxy/image?url=${Uri.encodeQueryComponent(item.coverUrl!)}',
                              ).toString())
                      : null,
                ),
              )
              .toList();

        case SourceProtocol.macCms:
          final apiUrl =
              source.config['apiUrl']?.toString() ?? source.originUrl ?? '';
          final data = _useDirectNative
              ? await _direct.runMacCms(
                  apiUrl: apiUrl,
                  action: 'search',
                  config: source.config,
                  params: {'query': q},
                )
              : await _postJson('/api/maccms/run', {
                  'config': source.config,
                  'apiUrl': apiUrl,
                  'action': 'search',
                  'params': {'query': q},
                });
          final itemsRaw = data['items'] as List? ?? const [];
          return [
            for (var i = 0; i < itemsRaw.length; i++)
              if (itemsRaw[i] is Map)
                _mapMacCmsItem(
                  Map<String, dynamic>.from(itemsRaw[i] as Map),
                  source: source,
                  mode: mode,
                  ordinal: i,
                ),
          ];

        case SourceProtocol.kazumi:
          final data = _useDirectNative
              ? await _direct.runKazumi(
                  config: source.config,
                  action: 'search',
                  params: {'query': q},
                )
              : await _postJson('/api/kazumi/run', {
                  'config': source.config,
                  'action': 'search',
                  'params': {'query': q},
                });
          final itemsRaw = data['items'] as List? ?? const [];
          return [
            for (var i = 0; i < itemsRaw.length; i++)
              if (itemsRaw[i] is Map)
                _mapKazumiItem(
                  Map<String, dynamic>.from(itemsRaw[i] as Map),
                  source: source,
                  ordinal: i,
                ),
          ];

        case SourceProtocol.m3u:
          final lower = TextProcessingService.toSimplified(q).toLowerCase();
          final all = _buildM3uFeed(source, mode: mode).items;
          return [
            for (final it in all)
              if (TextProcessingService.toSimplified(it.title)
                      .toLowerCase()
                      .contains(lower) ||
                  TextProcessingService.toSimplified(it.category)
                      .toLowerCase()
                      .contains(lower))
                it,
          ];

        case SourceProtocol.local:
          return const [];
      }
    }

    final primary = await runWithQuery(trimmed);
    // Venera already runs altQuery inside its JS context; for other online
    // protocols, retry once with Traditional/Simplified variant when 0 hits.
    if (primary.isEmpty &&
        altQuery.isNotEmpty &&
        altQuery != trimmed &&
        source.protocol != SourceProtocol.veneraJs &&
        source.protocol != SourceProtocol.m3u &&
        source.protocol != SourceProtocol.local) {
      try {
        return await runWithQuery(altQuery);
      } catch (_) {}
    }
    return primary;
  }

  // ==========================================================================
  // 3. UNIFIED DETAIL & TOC LOADING (ALL 4 PROTOCOLS)
  // ==========================================================================

  Future<MediaArchiveItem> fetchDetail(
    SourceDefinition source,
    MediaArchiveItem item,
  ) async {
    final remoteId = item.remoteId;
    if (remoteId == null || remoteId.isEmpty) return item;

    switch (source.protocol) {
      case SourceProtocol.hghubHpp:
        return _hpp.fetchDetail(source, item);

      case SourceProtocol.veneraJs:
        final data = await _runVenera({
          'script': source.config['script']?.toString() ?? '',
          'remoteScriptUrl':
              source.config['remoteScriptUrl']?.toString() ??
              source.originUrl ??
              '',
          'action': 'detail',
          'params': {'id': remoteId},
        });
        final groupsRaw = data['groups'] as List? ?? const [];
        final lines = <MediaTrackLine>[];
        for (var i = 0; i < groupsRaw.length; i++) {
          final g = groupsRaw[i];
          if (g is! Map) continue;
          final label = g['label']?.toString() ?? '章节目录';
          final chs = g['chapters'] as List? ?? const [];
          final entries = <MediaEntry>[];
          for (var j = 0; j < chs.length; j++) {
            final c = chs[j];
            if (c is! Map) continue;
            entries.add(
              MediaEntry(
                id: c['id']?.toString() ?? '$j',
                index: j,
                title: c['title']?.toString() ?? '第 ${j + 1} 话',
                lineName: label,
              ),
            );
          }
          if (entries.isNotEmpty) {
            lines.add(
              MediaTrackLine(
                id: g['id']?.toString() ?? 'g_$i',
                label: label,
                entries: entries,
              ),
            );
          }
        }
        final coverRaw = data['cover']?.toString() ?? '';
        final tagsRaw = data['tags'] as List? ?? const [];
        return item.copyWith(
          title: data['title']?.toString().isNotEmpty == true
              ? data['title'].toString()
              : item.title,
          description: data['description']?.toString().isNotEmpty == true
              ? data['description'].toString()
              : item.description,
          coverUrl: coverRaw.isNotEmpty ? _resolveUrl(coverRaw) : item.coverUrl,
          tags: tagsRaw.isNotEmpty
              ? [for (final t in tagsRaw) t.toString()]
              : item.tags,
          lines: lines.isNotEmpty ? lines : item.lines,
          detailLoaded: true,
        );

      case SourceProtocol.legado:
        final data = _useDirectNative
            ? await _direct.runLegado(
                config: source.config,
                action: 'detail',
                params: {'id': remoteId},
              )
            : await _postJson('/api/legado/run', {
                'config': source.config,
                'action': 'detail',
                'params': {'id': remoteId},
              });
        final chRaw = data['chapters'] as List? ?? const [];
        final entries = <MediaEntry>[
          for (var i = 0; i < chRaw.length; i++)
            if (chRaw[i] is Map)
              MediaEntry(
                id: (chRaw[i] as Map)['id']?.toString() ?? 'ch_$i',
                index: i,
                title: (chRaw[i] as Map)['title']?.toString() ?? '第 ${i + 1} 章',
                lineName: source.name,
              ),
        ];
        final coverRaw = data['cover']?.toString() ?? '';
        return item.copyWith(
          title: data['title']?.toString().isNotEmpty == true
              ? data['title'].toString()
              : item.title,
          creator: data['author']?.toString().isNotEmpty == true
              ? data['author'].toString()
              : item.creator,
          description: data['intro']?.toString().isNotEmpty == true
              ? data['intro'].toString()
              : item.description,
          coverUrl: coverRaw.isNotEmpty ? _resolveUrl(coverRaw) : item.coverUrl,
          lines: entries.isNotEmpty
              ? [MediaTrackLine(id: 'toc', label: '目录章节', entries: entries)]
              : item.lines,
          detailLoaded: true,
        );

      case SourceProtocol.wenku8:
        Future<String> callWenku(String action) async {
          if (_useDirectNative) {
            return _direct.runWenku8(source: source, wenkuAction: action);
          }
          final res = await _postJson('/api/wenku8/run', {
            'config': source.config,
            'defaultHeaders': source.defaultHeaders,
            'wenkuAction': action,
          });
          return res['raw']?.toString() ?? '';
        }

        final results = await Future.wait([
          callWenku('action=book&do=list&aid=$remoteId&t=0'),
          callWenku('action=book&do=intro&aid=$remoteId&t=0')
              .catchError((_) => ''),
        ]);
        final entries = Wenku8SourceAdapter.parseChaptersXml(results[0]);
        final intro = Wenku8SourceAdapter.parseIntroXml(results[1]);
        return item.copyWith(
          description: intro.isNotEmpty ? intro : item.description,
          lines: entries.isNotEmpty
              ? [MediaTrackLine(id: 'wenku8_toc', label: '分卷目录', entries: entries)]
              : item.lines,
          detailLoaded: true,
        );

      case SourceProtocol.macCms:
        final apiUrl =
            source.config['apiUrl']?.toString() ?? source.originUrl ?? '';
        final data = _useDirectNative
            ? await _direct.runMacCms(
                apiUrl: apiUrl,
                action: 'detail',
                config: source.config,
                params: {'id': remoteId},
              )
            : await _postJson('/api/maccms/run', {
                'config': source.config,
                'apiUrl': apiUrl,
                'action': 'detail',
                'params': {'id': remoteId},
              });
        final mapped = _mapMacCmsItem(
          data,
          source: source,
          mode: item.mode,
          ordinal: 0,
        );
        return item.copyWith(
          title: mapped.title.isNotEmpty ? mapped.title : item.title,
          coverUrl: mapped.coverUrl ?? item.coverUrl,
          description: mapped.description.isNotEmpty
              ? mapped.description
              : item.description,
          tags: mapped.tags.isNotEmpty ? mapped.tags : item.tags,
          lines: mapped.lines.isNotEmpty ? mapped.lines : item.lines,
          detailLoaded: true,
        );

      case SourceProtocol.kazumi:
        final data = _useDirectNative
            ? await _direct.runKazumi(
                config: source.config,
                action: 'detail',
                params: {'id': remoteId},
              )
            : await _postJson('/api/kazumi/run', {
                'config': source.config,
                'action': 'detail',
                'params': {'id': remoteId},
              });
        final lines = _mapPlaylists(data['playlists'] as List? ?? const []);
        return item.copyWith(
          lines: lines.isNotEmpty ? lines : item.lines,
          detailLoaded: true,
        );

      case SourceProtocol.m3u:
      case SourceProtocol.local:
        return item;
    }
  }

  // ==========================================================================
  // 4. ON-DEMAND CHAPTER CONTENT (NOVEL) & PAGE IMAGES (MANGA) & STREAMS (VIDEO)
  // ==========================================================================

  Future<String> loadNovelChapterContent(
    SourceDefinition source, {
    required MediaArchiveItem item,
    required MediaEntry chapter,
  }) async {
    if (source.protocol == SourceProtocol.legado) {
      final data = _useDirectNative
          ? await _direct.runLegado(
              config: source.config,
              action: 'content',
              params: {'chapterUrl': chapter.id},
            )
          : await _postJson('/api/legado/run', {
              'config': source.config,
              'action': 'content',
              'params': {'chapterUrl': chapter.id},
            });
      return data['content']?.toString() ?? '';
    }
    if (source.protocol == SourceProtocol.wenku8) {
      final rawText = _useDirectNative
          ? await _direct.runWenku8(
              source: source,
              wenkuAction:
                  'action=book&do=text&aid=${item.remoteId}&cid=${chapter.id}',
            )
          : (await _postJson('/api/wenku8/run', {
                'config': source.config,
                'defaultHeaders': source.defaultHeaders,
                'wenkuAction':
                    'action=book&do=text&aid=${item.remoteId}&cid=${chapter.id}',
              }))['raw']?.toString() ??
              '';
      final normalized = Wenku8SourceAdapter.normalizeBody(rawText);
      return normalized.replaceAllMapped(
        RegExp(r'<!--image-->(/api/[^<\s]+)<!--image-->'),
        (m) => '<!--image-->${_resolveUrl(m.group(1)!)}<!--image-->',
      );
    }
    return chapter.contentText ?? '';
  }

  Future<List<String>> loadMangaChapterImages(
    SourceDefinition source, {
    required MediaArchiveItem item,
    required MediaEntry chapter,
  }) async {
    if (source.protocol == SourceProtocol.veneraJs) {
      final data = await _runVenera({
        'script': source.config['script']?.toString() ?? '',
        'remoteScriptUrl':
            source.config['remoteScriptUrl']?.toString() ??
            source.originUrl ??
            '',
        'action': 'chapter',
        'params': {
          'comicId': item.remoteId ?? '',
          'epId': chapter.id,
        },
      });
      final list = data['images'] as List? ?? const [];
      if (data['lazyOnImageLoad'] == true) {
        return [
          for (final u in list)
            Uri(
              scheme: 'venera-page',
              host: 'resolve',
              queryParameters: {
                'src': source.id,
                'comic': item.remoteId ?? '',
                'ep': chapter.id,
                'raw': u.toString(),
              },
            ).toString(),
        ];
      }
      return [for (final u in list) _resolveUrl(u.toString())];
    }
    if (source.protocol == SourceProtocol.legado) {
      final data = _useDirectNative
          ? await _direct.runLegado(
              config: source.config,
              action: 'content',
              params: {'chapterUrl': chapter.id},
            )
          : await _postJson('/api/legado/run', {
              'config': source.config,
              'action': 'content',
              'params': {'chapterUrl': chapter.id},
            });
      final list = data['images'] as List? ?? const [];
      return [for (final u in list) _resolveUrl(u.toString())];
    }
    return chapter.imageUrls;
  }

  /// Lazily resolves a single `venera-page://` token (runs `onImageLoad`,
  /// optional `onResponse` DRM decryption, and `onLoadFailed` header rotation)
  /// with bounded concurrency (max 3 simultaneous QuickJS page calls).
  Future<String> resolveVeneraPageImage(
    SourceDefinition source, {
    required String token,
    required String comicId,
    required String epId,
    required String rawUrl,
  }) {
    final cached = RemoteImageHeaders.resolvedVeneraPage(token);
    if (cached != null) return Future<String>.value(cached);
    final existing = _inflightVeneraPages[token];
    if (existing != null) return existing;

    final future = () async {
      while (_activePageResolvers >= 3) {
        final waiter = Completer<void>();
        _pageResolverWaiters.addLast(waiter);
        await waiter.future;
      }
      _activePageResolvers++;
      try {
        final data = await _runVenera({
          'script': source.config['script']?.toString() ?? '',
          'remoteScriptUrl':
              source.config['remoteScriptUrl']?.toString() ??
              source.originUrl ??
              '',
          'action': 'image',
          'params': {
            'rawUrl': rawUrl,
            'comicId': comicId,
            'epId': epId,
          },
        });
        final dataUri = data['dataUri']?.toString() ?? '';
        if (dataUri.startsWith('data:image/')) {
          RemoteImageHeaders.cacheResolvedVeneraPage(token, dataUri);
          return dataUri;
        }
        final url = data['url']?.toString() ?? rawUrl;
        final resolvedUrl = _resolveUrl(url);
        final rawHdrs = data['headers'];
        if (rawHdrs is Map && resolvedUrl.isNotEmpty) {
          final parsed = <String, String>{};
          for (final e in rawHdrs.entries) {
            final k = e.key?.toString().trim() ?? '';
            final v = e.value?.toString().trim() ?? '';
            if (k.isNotEmpty && v.isNotEmpty) parsed[k] = v;
          }
          if (parsed.isNotEmpty) {
            RemoteImageHeaders.register(resolvedUrl, parsed);
          }
        }
        RemoteImageHeaders.cacheResolvedVeneraPage(token, resolvedUrl);
        return resolvedUrl;
      } finally {
        _activePageResolvers--;
        if (_pageResolverWaiters.isNotEmpty) {
          _pageResolverWaiters.removeFirst().complete();
        }
        unawaited(_inflightVeneraPages.remove(token));
      }
    }();
    _inflightVeneraPages[token] = future;
    return future;
  }

  Future<List<HppPlaybackStream>> resolveVideoPlayback(
    SourceDefinition source, {
    required String mediaId,
    required String episodeId,
  }) async {
    if (source.protocol == SourceProtocol.kazumi) {
      if (_useDirectNative) {
        return _direct.resolveKazumiPlaybackDirect(
          episodeId,
          headers: source.defaultHeaders,
        );
      }
      final data = await _postJson('/api/kazumi/run', {
        'config': source.config,
        'action': 'playback',
        'params': {'episodeId': episodeId},
      });
      final streamsRaw = data['streams'] as List? ?? const [];
      return [
        for (final raw in streamsRaw)
          if (raw is Map)
            HppPlaybackStream(
              playUrl: _resolveUrl(raw['playUrl']?.toString() ?? ''),
              rawUrl: raw['rawUrl']?.toString() ?? '',
              format: raw['format']?.toString() ?? 'hls',
              headers: raw['headers'] is Map
                  ? {
                      for (final e in (raw['headers'] as Map).entries)
                        e.key.toString(): e.value.toString(),
                    }
                  : const {},
              label: raw['label']?.toString() ?? 'HLS',
            ),
      ];
    }
    if (source.protocol == SourceProtocol.macCms) {
      // XBPQ or MacCMS HTML webpage fallback -> sniff real m3u8/mp4 stream!
      return _direct.resolveKazumiPlaybackDirect(
        episodeId,
        headers: source.defaultHeaders,
      );
    }
    return _hpp.resolvePlayback(source, mediaId: mediaId, episodeId: episodeId);
  }

  List<MediaTrackLine> _mapPlaylists(List<dynamic> rawPlaylists) {
    final lines = <MediaTrackLine>[];
    for (var i = 0; i < rawPlaylists.length; i++) {
      final pl = rawPlaylists[i];
      if (pl is! Map) continue;
      final label = pl['label']?.toString().trim() ?? '线路 ${i + 1}';
      final epsRaw = pl['episodes'] as List? ?? const [];
      final entries = <MediaEntry>[];
      for (var j = 0; j < epsRaw.length; j++) {
        final ep = epsRaw[j];
        if (ep is! Map) continue;
        final rawStream = ep['streamUrl']?.toString().trim() ?? '';
        entries.add(
          MediaEntry(
            id: ep['id']?.toString() ?? 'ep_${j + 1}',
            index: j,
            title: ep['label']?.toString().trim() ?? '第 ${j + 1} 集',
            streamUrl: rawStream.isNotEmpty ? _resolveUrl(rawStream) : null,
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
    return lines;
  }

  MediaArchiveItem _mapMacCmsItem(
    Map<String, dynamic> raw, {
    required SourceDefinition source,
    required MediaMode mode,
    required int ordinal,
  }) {
    final remoteId = raw['id']?.toString() ?? '';
    final title = raw['title']?.toString().trim() ?? '未命名影片';
    final badge = raw['badge']?.toString().trim() ?? '';
    final coverRaw = raw['cover']?.toString().trim() ?? '';
    final tagsRaw = raw['tags'] as List? ?? const [];
    final lines = _mapPlaylists(raw['playlists'] as List? ?? const []);
    final palette = _paletteFor(title);
    return MediaArchiveItem(
      id: 'cms_${source.id}_${remoteId.hashCode.abs()}_$ordinal',
      numericCode: 60000 + (remoteId.hashCode.abs() % 29000),
      mode: mode,
      title: title,
      creator: source.name,
      sourceId: source.id,
      sourceLabel: source.name,
      statusLabel: badge.isNotEmpty ? badge : 'MacCMS',
      year: raw['year']?.toString() ?? '',
      rating: raw['rating']?.toString() ?? '',
      badge: badge.isNotEmpty ? badge : 'CMS',
      description: raw['description']?.toString().isNotEmpty == true
          ? raw['description'].toString()
          : '来自 ${source.name} 的影视采集条目。',
      tags: [for (final t in tagsRaw) t.toString()],
      coverUrl: coverRaw.isNotEmpty ? _resolveUrl(coverRaw) : null,
      accentColor: palette.$1,
      secondaryColor: palette.$2,
      lines: lines,
      remoteId: remoteId,
      detailLoaded: lines.isNotEmpty,
    );
  }

  MediaArchiveItem _mapKazumiItem(
    Map<String, dynamic> raw, {
    required SourceDefinition source,
    required int ordinal,
  }) {
    final remoteId = raw['id']?.toString() ?? '';
    final title = raw['title']?.toString().trim() ?? '未命名番剧';
    final palette = _paletteFor(title);
    return MediaArchiveItem(
      id: 'kz_${source.id}_${remoteId.hashCode.abs()}_$ordinal',
      numericCode: 70000 + (remoteId.hashCode.abs() % 19000),
      mode: MediaMode.anime,
      title: title,
      creator: source.name,
      sourceId: source.id,
      sourceLabel: source.name,
      statusLabel: 'Kazumi 番剧源',
      badge: 'KZ',
      description: '来自 ${source.name} 的番剧条目，点击加载多线路选集。',
      accentColor: palette.$1,
      secondaryColor: palette.$2,
      remoteId: remoteId,
      detailLoaded: false,
    );
  }

  SourceFeedResult _buildM3uFeed(
    SourceDefinition source, {
    required MediaMode mode,
    String? tabId,
  }) {
    final rawChannels = source.config['channels'] as List? ?? const [];
    final groups = <String, List<Map<String, String>>>{};
    for (final raw in rawChannels) {
      if (raw is! Map) continue;
      final group = raw['group']?.toString().trim().isNotEmpty == true
          ? raw['group'].toString().trim()
          : '默认片单';
      groups.putIfAbsent(group, () => []).add({
        'title': raw['title']?.toString() ?? '频道',
        'url': raw['url']?.toString() ?? '',
        'logo': raw['logo']?.toString() ?? '',
        'group': group,
      });
    }
    final tabs = [
      for (final g in groups.keys) SourceFeedTab(id: g, label: g),
    ];
    final activeChannels = (tabId != null && groups.containsKey(tabId))
        ? groups[tabId]!
        : [for (final list in groups.values) ...list];

    final items = <MediaArchiveItem>[];
    for (var i = 0; i < activeChannels.length && i < 80; i++) {
      final ch = activeChannels[i];
      final title = ch['title']!;
      final rawStream = ch['url']!;
      if (rawStream.isEmpty) continue;
      final proxied = _useDirectNative
          ? rawStream
          : _endpointUri(
              '/api/proxy/media?url=${Uri.encodeQueryComponent(rawStream)}',
            ).toString();
      final logo = ch['logo'] ?? '';
      final palette = _paletteFor(title);
      items.add(
        MediaArchiveItem(
          id: 'm3u_${source.id}_${rawStream.hashCode.abs()}_$i',
          numericCode: 80000 + (i % 9000),
          mode: mode,
          title: title,
          creator: ch['group'] ?? source.name,
          sourceId: source.id,
          sourceLabel: source.name,
          statusLabel: ch['group'] ?? 'M3U 直播流',
          badge: 'M3U',
          category: ch['group'] ?? '默认',
          description: 'M3U 片单直链播放：$rawStream',
          coverUrl: logo.isNotEmpty
              ? (_useDirectNative
                    ? logo
                    : _endpointUri(
                        '/api/proxy/image?url=${Uri.encodeQueryComponent(logo)}',
                      ).toString())
              : null,
          accentColor: palette.$1,
          secondaryColor: palette.$2,
          lines: [
            MediaTrackLine(
              id: 'm3u_live',
              label: ch['group'] ?? '默认流',
              entries: [
                MediaEntry(
                  id: rawStream,
                  index: 0,
                  title: title,
                  streamUrl: proxied,
                  lineName: source.name,
                ),
              ],
            ),
          ],
          remoteId: rawStream,
          detailLoaded: true,
        ),
      );
    }

    return SourceFeedResult(
      tabs: tabs,
      sectionTitle: tabId ?? source.name,
      items: items,
    );
  }

  // ==========================================================================
  // MAPPERS
  // ==========================================================================

  MediaArchiveItem _mapVeneraItem(
    Map<String, dynamic> raw, {
    required SourceDefinition source,
    required int ordinal,
  }) {
    final remoteId = raw['id']?.toString() ?? '';
    final title = raw['title']?.toString().trim() ?? '未命名漫画';
    final sub = raw['subtitle']?.toString().trim() ?? '';
    final coverRaw = raw['cover']?.toString().trim() ?? '';
    final tagsRaw = raw['tags'] as List? ?? const [];
    final palette = _paletteFor(title);
    return MediaArchiveItem(
      id: 'vn_${source.id}_${remoteId.hashCode.abs()}_$ordinal',
      numericCode: 30000 + (remoteId.hashCode.abs() % 19000),
      mode: MediaMode.manga,
      title: title,
      creator: sub.isNotEmpty ? sub : source.name,
      sourceId: source.id,
      sourceLabel: source.name,
      statusLabel: 'Venera 漫画源',
      badge: 'VN',
      description: raw['description']?.toString().isNotEmpty == true
          ? raw['description'].toString()
          : '来自 ${source.name} 的漫画条目，点击加载章节目录。',
      tags: [for (final t in tagsRaw) t.toString()],
      coverUrl: coverRaw.isNotEmpty ? _resolveUrl(coverRaw) : null,
      accentColor: palette.$1,
      secondaryColor: palette.$2,
      remoteId: remoteId,
      detailLoaded: false,
    );
  }

  MediaArchiveItem _mapLegadoItem(
    Map<String, dynamic> raw, {
    required SourceDefinition source,
    required MediaMode mode,
    required int ordinal,
  }) {
    final remoteId = raw['id']?.toString() ?? '';
    final title = raw['title']?.toString().trim() ?? '未命名书籍';
    final author = raw['author']?.toString().trim() ?? '未知作者';
    final coverRaw = raw['cover']?.toString().trim() ?? '';
    final lastCh = raw['lastChapter']?.toString().trim() ?? '';
    final palette = _paletteFor(title);
    return MediaArchiveItem(
      id: 'lg_${source.id}_${remoteId.hashCode.abs()}_$ordinal',
      numericCode: 10000 + (remoteId.hashCode.abs() % 19000),
      mode: mode,
      title: title,
      creator: author,
      sourceId: source.id,
      sourceLabel: source.name,
      statusLabel: lastCh.isNotEmpty ? lastCh : 'Legado 书源',
      badge: 'LG',
      description: raw['intro']?.toString().isNotEmpty == true
          ? raw['intro'].toString()
          : '来自 ${source.name} 的在线书目，点击加载目录开始阅读。',
      coverUrl: coverRaw.isNotEmpty ? _resolveUrl(coverRaw) : null,
      accentColor: palette.$1,
      secondaryColor: palette.$2,
      remoteId: remoteId,
      detailLoaded: false,
    );
  }
}
