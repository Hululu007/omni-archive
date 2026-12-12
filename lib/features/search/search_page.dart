import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/models/archive_item.dart';
import '../../core/models/source_models.dart';
import '../../core/sources/media_runtime_client.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';
import '../../widgets/archive_cover_art.dart';
import '../../widgets/liquid_glass_ui.dart';
import '../detail/media_detail_page.dart';
import '../player/media_player_page.dart';

/// Unified cross-mode & multi-source streaming search page with relevance
/// ranking, Simplified/Traditional fallback, source filtering, and deep scan.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  static const int _pageBatchSize = 18;

  final TextEditingController _queryController = TextEditingController();
  Timer? _debounce;
  bool _allModes = false;
  bool _searchingRemote = false;
  int _searchToken = 0;

  String _lastSearchedQuery = '';
  bool _lastSearchedAllModes = false;
  final List<MediaArchiveItem> _remoteResults = [];
  List<SourceDefinition> _rankedPool = const [];
  int _searchedOffset = 0;
  int _completedCount = 0;
  int _totalTargeted = 0;
  int _hitSourceCount = 0;
  int _errorCount = 0;
  Map<String, int> _sourceHitCounts = const {};
  String? _selectedSourceFilter;
  String? _remoteNote;

  List<SourceDefinition> _collectRunnableSources() {
    final scope = _allModes ? null : widget.controller.mode;
    final activeSources = scope == null
        ? widget.controller.sourceRepository
              .visibleSources()
              .where((s) => s.enabled)
              .toList()
        : widget.controller.sourceRepository.activeSourcesFor(scope);
    final runnable = [
      for (final s in activeSources)
        if (s.protocol != SourceProtocol.local &&
            !AppController.isTemplatePlaceholderSource(s))
          s,
    ];
    return widget.controller.sourceHealth.rankSources(runnable);
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    setState(() {
      if (value.trim().isEmpty) {
        _searchToken++;
        _searchingRemote = false;
        _remoteResults.clear();
        _sourceHitCounts = const {};
        _selectedSourceFilter = null;
        _remoteNote = null;
        _lastSearchedQuery = '';
      }
    });
    final trimmed = value.trim();
    if (trimmed.length >= 2) {
      _debounce = Timer(const Duration(milliseconds: 650), () {
        if (!mounted) return;
        if (_queryController.text.trim() == trimmed &&
            (_lastSearchedQuery != trimmed ||
                _lastSearchedAllModes != _allModes)) {
          unawaited(_runRemoteSearch());
        }
      });
    }
  }

  Future<void> _runRemoteSearch({bool loadMore = false}) async {
    _debounce?.cancel();
    final q = _queryController.text.trim();
    if (q.isEmpty) return;

    final scope = _allModes ? null : widget.controller.mode;
    if (!loadMore) {
      unawaited(widget.controller.recordSearchQuery(q));
      _rankedPool = _collectRunnableSources();
      _searchedOffset = 0;
      _selectedSourceFilter = null;
    }

    if (_rankedPool.isEmpty) {
      setState(() {
        _searchingRemote = false;
        _remoteResults.clear();
        _sourceHitCounts = const {};
        _remoteNote = '当前范围未启用线上数据源，仅检索本地归档。';
      });
      return;
    }

    final start = _searchedOffset;
    final batchTargets = _rankedPool.skip(start).take(_pageBatchSize).toList();
    if (batchTargets.isEmpty) return;

    final token = ++_searchToken;
    final existingResults = loadMore
        ? List<MediaArchiveItem>.from(_remoteResults)
        : <MediaArchiveItem>[];
    final existingHits = loadMore
        ? Map<String, int>.from(_sourceHitCounts)
        : <String, int>{};
    final priorCompleted = loadMore ? _completedCount : 0;
    final priorHitSources = loadMore ? _hitSourceCount : 0;
    final priorErrors = loadMore ? _errorCount : 0;

    setState(() {
      _searchingRemote = true;
      _lastSearchedQuery = q;
      _lastSearchedAllModes = _allModes;
      _totalTargeted = priorCompleted + batchTargets.length;
      if (!loadMore) {
        _remoteResults.clear();
        _completedCount = 0;
        _hitSourceCount = 0;
        _errorCount = 0;
        _sourceHitCounts = const {};
      }
      _remoteNote = null;
    });

    final snapshot = await widget.controller.mediaRuntime
        .searchAggregatedSources(
          batchTargets,
          query: q,
          scope: scope,
          concurrency: 6,
          perSourceTimeout: const Duration(seconds: 10),
          isCancelled: () => !mounted || token != _searchToken,
          onUpdate: (partial) {
            if (!mounted || token != _searchToken) return;
            final merged = existingResults.isEmpty
                ? partial.items
                : MediaRuntimeClient.rankSearchResults(
                    MediaRuntimeClient.deduplicateAndMergeItems([
                      existingResults,
                      partial.items,
                    ]),
                    q,
                  );
            final mergedHits = Map<String, int>.from(existingHits);
            for (final e in partial.sourceHitCounts.entries) {
              mergedHits[e.key] = (mergedHits[e.key] ?? 0) + e.value;
            }
            setState(() {
              _remoteResults
                ..clear()
                ..addAll(merged);
              _completedCount = priorCompleted + partial.completedCount;
              _hitSourceCount = priorHitSources + partial.hitSourceCount;
              _errorCount = priorErrors + partial.errorCount;
              _sourceHitCounts = mergedHits;
            });
          },
        );

    if (!mounted || token != _searchToken) return;
    _searchedOffset = start + batchTargets.length;

    final finalMerged = existingResults.isEmpty
        ? snapshot.items
        : MediaRuntimeClient.rankSearchResults(
            MediaRuntimeClient.deduplicateAndMergeItems([
              existingResults,
              snapshot.items,
            ]),
            q,
          );
    final finalHits = Map<String, int>.from(existingHits);
    for (final e in snapshot.sourceHitCounts.entries) {
      finalHits[e.key] = (finalHits[e.key] ?? 0) + e.value;
    }

    setState(() {
      _searchingRemote = false;
      _remoteResults
        ..clear()
        ..addAll(finalMerged);
      _completedCount = priorCompleted + snapshot.completedCount;
      _hitSourceCount = priorHitSources + snapshot.hitSourceCount;
      _errorCount = priorErrors + snapshot.errorCount;
      _sourceHitCounts = finalHits;
      if (finalMerged.isEmpty && _errorCount > 0) {
        _remoteNote =
            '前 $_completedCount 个源暂无命中（$_errorCount 个超时或不可达），可尝试缩短关键词、切换「全四模式」或点击下方继续检索更多源。';
      } else if (finalMerged.isEmpty) {
        _remoteNote = '前 $_completedCount 个源未匹配到结果，试试更简短的书名核心词或切换「全四模式」。';
      }
    });
  }

  void _setAllModes(bool allModes) {
    if (_allModes == allModes) return;
    setState(() => _allModes = allModes);
    if (_queryController.text.trim().isNotEmpty) {
      unawaited(_runRemoteSearch());
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _queryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.controller.mode;
    final query = _queryController.text.trim();
    final localMatches = widget.controller.searchItems(
      query,
      scope: _allModes ? null : mode,
    );

    // Deduplicate local matches against streamed remote results
    final remoteKeys = <String>{
      for (final r in _remoteResults)
        '${r.mode.name}:${MediaRuntimeClient.normalizeMediaTitle(r.title)}',
    };
    final uniqueLocal = [
      for (final l in localMatches)
        if (!remoteKeys.contains(
          '${l.mode.name}:${MediaRuntimeClient.normalizeMediaTitle(l.title)}',
        ))
          l,
    ];

    final allCombined = MediaRuntimeClient.rankSearchResults(
      [..._remoteResults, ...uniqueLocal],
      query,
    );

    final filtered = _selectedSourceFilter == null
        ? allCombined
        : [
            for (final item in allCombined)
              if (item.sourceLabel == _selectedSourceFilter ||
                  item.alternateSources.any(
                    (a) => a.sourceLabel == _selectedSourceFilter,
                  ))
                item,
          ];

    final remainingCount = (_rankedPool.length - _searchedOffset).clamp(
      0,
      _rankedPool.length,
    );
    final sortedSources = _sourceHitCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _queryController,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onChanged: _onQueryChanged,
                  onSubmitted: (_) => unawaited(_runRemoteSearch()),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: _allModes
                        ? '搜书名、漫名、片名或作者...'
                        : '搜${mode.label}名称、作者（支持简繁）...',
                    prefixIcon: const Icon(CupertinoIcons.search, size: 17),
                    suffixIcon: query.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _debounce?.cancel();
                              _searchToken++;
                              _queryController.clear();
                              setState(() {
                                _searchingRemote = false;
                                _remoteResults.clear();
                                _sourceHitCounts = const {};
                                _selectedSourceFilter = null;
                                _remoteNote = null;
                                _lastSearchedQuery = '';
                              });
                            },
                            icon: const Icon(
                              CupertinoIcons.xmark_circle,
                              size: 17,
                            ),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: query.isEmpty
                    ? null
                    : () {
                        FocusScope.of(context).unfocus();
                        unawaited(_runRemoteSearch());
                      },
                child: const Text(
                  '搜索',
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ChoiceChip(
                    label: Text('仅${mode.label}', maxLines: 1, softWrap: false),
                    selected: !_allModes,
                    onSelected: (_) => _setAllModes(false),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('全四模式', maxLines: 1, softWrap: false),
                    selected: _allModes,
                    onSelected: (_) => _setAllModes(true),
                  ),
                ],
              ),
              if (query.isNotEmpty && _totalTargeted > 0)
                ArchiveCode(
                  _searchingRemote
                      ? '检索 $_completedCount/$_totalTargeted 源 · 命中 ${allCombined.length} 条'
                      : '已检 $_completedCount/${_rankedPool.length} 源 · $_hitSourceCount 源命中 · ${allCombined.length} 条',
                ),
            ],
          ),
          if (_searchingRemote) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              minHeight: 2.5,
              value: _totalTargeted > 0
                  ? (_completedCount / _totalTargeted).clamp(0.05, 1.0)
                  : null,
            ),
          ],
          if (sortedSources.length > 1) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '全部 (${allCombined.length})',
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      selected: _selectedSourceFilter == null,
                      onSelected: (_) =>
                          setState(() => _selectedSourceFilter = null),
                    ),
                  ),
                  for (final entry in sortedSources)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          '${entry.key} (${entry.value})',
                          maxLines: 1,
                          softWrap: false,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        selected: _selectedSourceFilter == entry.key,
                        onSelected: (_) => setState(
                          () => _selectedSourceFilter =
                              _selectedSourceFilter == entry.key
                              ? null
                              : entry.key,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (_remoteNote != null) ...[
            const SizedBox(height: 8),
            ArchiveCode(_remoteNote!),
          ],
          const SizedBox(height: 12),
          if (query.isEmpty) ...[
            if (widget.controller.recentSearches.isNotEmpty) ...[
              Row(
                children: [
                  const ArchiveCode('RECENT SEARCHES / 最近搜索'),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      unawaited(widget.controller.clearRecentSearches());
                      setState(() {});
                    },
                    child: const Text('清空', style: TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final recent in widget.controller.recentSearches)
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(recent, style: const TextStyle(fontSize: 12)),
                      onPressed: () {
                        _queryController.text = recent;
                        _queryController.selection = TextSelection.collapsed(
                          offset: recent.length,
                        );
                        setState(() {});
                        unawaited(_runRemoteSearch());
                      },
                    ),
                ],
              ),
              const SizedBox(height: 14),
            ],
            ArchivePanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const ArchiveCode('SEARCH / TIPS'),
                  const SizedBox(height: 6),
                  Text(
                    '输入关键词即会自动并发检索已启用的线上源，最快源返回立即展示、按相关度置顶，并自动做简繁体互补匹配与多源去重合并。',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.55,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ] else if (filtered.isEmpty && _searchingRemote) ...[
            ArchivePanel(
              child: Row(
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '正在并发检索 $_totalTargeted 个线上源，最快结果将在 2–3 秒内显示...',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (filtered.isEmpty) ...[
            ArchivePanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('未找到匹配结果'),
                  const SizedBox(height: 6),
                  Text(
                    '建议：使用作品核心词（如「海贼王」「鬼灭」「凡人」），切换「全四模式」，或点击下方继续检索更多源。',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (_lastSearchedQuery != query) ...[
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: () => unawaited(_runRemoteSearch()),
                      icon: const Icon(CupertinoIcons.search, size: 15),
                      label: Text('立即线上检索「$query」'),
                    ),
                  ],
                ],
              ),
            ),
          ] else ...[
            for (final item in filtered)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: ArchivePanel(
                  padding: const EdgeInsets.all(10),
                  onTap: () {
                    if (widget.controller.findById(item.id) == null) {
                      widget.controller.addImportedItem(item);
                    }
                    final Widget page = item.mode.usesOpticalDisc
                        ? MediaPlayerPage(
                            controller: widget.controller,
                            itemId: item.id,
                            initialEpisodeIndex: item.lastEntryIndex,
                          )
                        : MediaDetailPage(
                            controller: widget.controller,
                            itemId: item.id,
                          );
                    unawaited(
                      Navigator.of(context).push(
                        buildWenkuPageRoute<void>(
                          page,
                          reduceMotion:
                              widget.controller.performance.reduceMotion,
                        ),
                      ),
                    );
                  },
                  child: Row(
                    children: [
                      SizedBox(
                        width: 52,
                        height: 68,
                        child: ArchiveCoverArt(item: item, compact: true),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                ArchiveCode(item.mode.badgeCode, inverse: true),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: item.alternateSources.length > 1
                                      ? ArchiveCode(
                                          '${item.alternateSources.length} 源可换 · ${item.sourceLabel}',
                                        )
                                      : ArchiveCode(item.sourceLabel),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: ArchiveDesign.serifTitle(context, size: 15),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.subtitleLine,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
          if (query.isNotEmpty && !_searchingRemote && remainingCount > 0) ...[
            const SizedBox(height: 8),
            Center(
              child: OutlinedButton.icon(
                onPressed: () => unawaited(_runRemoteSearch(loadMore: true)),
                icon: const Icon(CupertinoIcons.search, size: 15),
                label: Text(
                  '继续检索更多源（剩余 $remainingCount 个）',
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(fontSize: 12.5),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
