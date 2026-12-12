import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/models/archive_item.dart';
import '../../core/models/media_mode.dart';
import '../../core/models/source_models.dart';
import '../../core/sources/media_runtime_client.dart';
import '../../core/sources/public_catalog_service.dart';
import '../../core/sources/wenku8_adapter.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';
import '../../widgets/archive_book_carousel.dart';
import '../../widgets/archive_cover_art.dart';
import '../../widgets/archive_disc_carousel.dart';
import '../../widgets/liquid_glass_ui.dart';
import '../detail/media_detail_page.dart';
import '../player/media_player_page.dart';

class _UnifiedCategory {
  const _UnifiedCategory({
    required this.id,
    required this.label,
    required this.keywords,
  });

  final String id;
  final String label;
  final List<String> keywords;
}

/// Unified 4-Mode Aggregated Discovery Page:
/// - ALL 4 modes (小说 / 漫画 / 影视 / 动漫) auto-aggregate & deduplicate across all
///   enabled sources with unified category pills (no manual source-by-source switching).
/// - Novel & Manga: 3D Oblique Bookshelf -> Dossier Detail (with 「换源」) -> Reader (with 「换源」).
/// - Video & Anime: 3D Square Jewel-Case Disc Rack -> Direct Single-Page Player (with 「切换播放源」).
class DiscoveryPage extends StatefulWidget {
  const DiscoveryPage({
    super.key,
    required this.controller,
    required this.onOpenSourceHub,
    this.onOpenSettings,
  });

  final AppController controller;
  final VoidCallback onOpenSourceHub;
  final VoidCallback? onOpenSettings;

  @override
  State<DiscoveryPage> createState() => _DiscoveryPageState();
}

class _DiscoveryPageState extends State<DiscoveryPage> {
  static const _novelCategories = [
    _UnifiedCategory(
      id: 'public_novel_yuepiao',
      label: '月票榜',
      keywords: [],
    ),
    _UnifiedCategory(
      id: 'public_novel_hotsales',
      label: '畅销榜',
      keywords: [],
    ),
    _UnifiedCategory(
      id: 'public_novel_douban',
      label: '豆瓣小说',
      keywords: [],
    ),
    _UnifiedCategory(
      id: 'public_novel_bgm',
      label: '高分榜',
      keywords: [],
    ),
    _UnifiedCategory(
      id: 'dedicated_light_novel',
      label: '轻小说',
      keywords: ['轻小说', '文库', '日轻', '异世界', 'light'],
    ),
  ];

  static const _wenku8Sorts = [
    (id: 'lastupdate', label: '最近更新'),
    (id: 'allvisit', label: '总人气'),
    (id: 'allvote', label: '总推荐'),
    (id: 'postdate', label: '最新入库'),
    (id: 'fullflag', label: '已完结'),
    (id: 'anime', label: '动画化'),
  ];

  static const _publicLnSorts = [
    (id: 'heat', label: '热门轻小说'),
    (id: 'rank', label: '轻小说评分榜'),
    (id: 'anime', label: '动画化原作'),
    (id: 'date', label: '新作推荐'),
  ];

  static const _mangaCategories = [
    _UnifiedCategory(id: 'all', label: '精选推荐', keywords: []),
    _UnifiedCategory(
      id: 'hot',
      label: '热门连载',
      keywords: ['热门', '人气', '排行', '更新', '连载', 'hot', 'latest', 'update'],
    ),
    _UnifiedCategory(
      id: 'jp',
      label: '日漫',
      keywords: ['日漫', '日本', '热血', '少年', '冒险', 'japan'],
    ),
    _UnifiedCategory(
      id: 'cn',
      label: '国漫',
      keywords: ['国漫', '国产', '古风', '修仙', '玄幻', 'china'],
    ),
    _UnifiedCategory(
      id: 'kr',
      label: '韩漫',
      keywords: ['韩漫', '韩国', '恋爱', '都市', 'korea'],
    ),
    _UnifiedCategory(
      id: 'done',
      label: '已完结',
      keywords: ['完结', '全本', 'complete', 'end'],
    ),
  ];

  static const _videoCategories = [
    _UnifiedCategory(id: 'all', label: '精选推荐', keywords: []),
    _UnifiedCategory(id: 'public_hot', label: '豆瓣热榜', keywords: []),
    _UnifiedCategory(id: 'movie', label: '电影', keywords: ['电影', 'movie']),
    _UnifiedCategory(
      id: 'drama',
      label: '剧集',
      keywords: ['电视剧', '连续剧', '剧集', '美剧', '韩剧', '日剧', '国产', 'series'],
    ),
    _UnifiedCategory(id: 'variety', label: '综艺', keywords: ['综艺', 'variety']),
    _UnifiedCategory(id: 'doc', label: '纪录片', keywords: ['纪录', '记录']),
  ];

  static const _animeCategories = [
    _UnifiedCategory(
      id: 'all',
      label: '全部番剧',
      keywords: ['动漫', '番剧', '动画', '日漫', '国漫'],
    ),
    _UnifiedCategory(id: 'public_calendar', label: '新番放送表', keywords: []),
    _UnifiedCategory(
      id: 'jp',
      label: '日漫',
      keywords: ['日韩动漫', '日本动漫', '日漫', '新番', '番剧'],
    ),
    _UnifiedCategory(
      id: 'cn',
      label: '国漫',
      keywords: ['国产动漫', '国漫', '大陆动漫'],
    ),
    _UnifiedCategory(
      id: 'movie',
      label: '剧场版',
      keywords: ['动画片', '动画电影', '剧场', 'ova'],
    ),
  ];

  // Unified aggregated feed state across ALL 4 modes
  final PublicCatalogService _publicCatalog = PublicCatalogService();
  final Map<String, AggregatedFeedResult> _aggCache = {};
  final Map<MediaMode, String> _selectedUnifiedCat = {};
  final Map<MediaMode, bool> _forceSampleMode = {};
  final Map<MediaMode, bool> _explicitPublicBrowse = {};
  final Set<String> _aggInFlight = {};
  final Map<String, String> _aggErrorByKey = {};
  String _selectedWenku8Sort = 'lastupdate';
  String _selectedPublicLnSort = 'heat';

  static bool _isPublicCategory(String catId) =>
      catId.startsWith('public_') || catId == 'dedicated_light_novel';

  List<_UnifiedCategory> _categoriesFor(MediaMode mode) => switch (mode) {
    MediaMode.novel => _novelCategories,
    MediaMode.manga => _mangaCategories,
    MediaMode.video => _videoCategories,
    MediaMode.anime => _animeCategories,
  };

  String _aggKey(
    MediaMode mode,
    String catId,
    String sourceSig, {
    List<SourceDefinition> realSources = const [],
  }) {
    if (catId == 'dedicated_light_novel') {
      final lnSources = realSources
          .where(Wenku8SourceAdapter.isDedicatedLightNovelSource)
          .toList();
      final hasWenku8 = lnSources.any(
        (s) => s.protocol == SourceProtocol.wenku8,
      );
      if (hasWenku8) {
        final lnSig = ([for (final s in lnSources) s.id]..sort()).join(',');
        return 'novel::ln_wenku8::$_selectedWenku8Sort::$lnSig';
      }
      if (lnSources.isNotEmpty) {
        final lnSig = ([for (final s in lnSources) s.id]..sort()).join(',');
        return 'novel::ln_sources::$lnSig';
      }
      return 'novel::ln_public::$_selectedPublicLnSort';
    }
    return _isPublicCategory(catId)
        ? '${mode.name}::$catId::public'
        : '${mode.name}::$catId::$sourceSig';
  }

  Future<void> _loadAggregated(
    MediaMode mode,
    List<SourceDefinition> sources, {
    required _UnifiedCategory category,
    required String sourceSig,
    bool forceRefresh = false,
  }) async {
    final key = _aggKey(mode, category.id, sourceSig, realSources: sources);
    if (!forceRefresh) {
      if (_aggCache.containsKey(key)) return;
      final diskCached = widget.controller.feedCache.get(key);
      if (diskCached != null && diskCached.items.isNotEmpty) {
        if (mounted) {
          setState(() => _aggCache[key] = diskCached);
        }
        return;
      }
    }
    if (_aggInFlight.contains(key)) return;

    setState(() {
      _aggInFlight.add(key);
      _aggErrorByKey.remove(key);
    });

    try {
      // Dedicated Light Novel pipeline (mirrors original Wenku8_Flutter):
      // 1. User's Wenku8 source (`SourceProtocol.wenku8`) with Wenku8 sort tabs
      // 2. User's dedicated Light Novel sources (哔哩轻小说 / 真白萌 / 轻小说文库 / 轻之国度)
      // 3. Dedicated Bangumi Light Novel catalog (15,800+ Japanese light novels)
      if (category.id == 'dedicated_light_novel') {
        final lnSources = sources
            .where(Wenku8SourceAdapter.isDedicatedLightNovelSource)
            .toList();
        final wenku8Sources = lnSources
            .where((s) => s.protocol == SourceProtocol.wenku8)
            .toList();

        AggregatedFeedResult result;
        if (wenku8Sources.isNotEmpty) {
          final feed = await widget.controller.mediaRuntime.fetchFeed(
            wenku8Sources.first,
            mode: MediaMode.novel,
            tabId: _selectedWenku8Sort,
          );
          result = AggregatedFeedResult(
            items: feed.items,
            respondedSourceCount: 1,
            queriedSourceCount: 1,
          );
        } else if (lnSources.isNotEmpty) {
          result = await widget.controller.mediaRuntime.fetchAggregatedFeed(
            lnSources,
            mode: MediaMode.novel,
            categoryKeywords: const ['轻小说', '文库', '最近更新', '热门', '最新'],
            maxSources: 6,
            concurrency: 6,
            onPartial: (partial) {
              if (partial.items.isNotEmpty) {
                unawaited(widget.controller.feedCache.put(key, partial));
              }
              if (!mounted) return;
              setState(() {
                _aggCache[key] = partial;
                _aggErrorByKey.remove(key);
              });
            },
          );
          // If dedicated Legado light-novel sources only support search (empty explore),
          // seamlessly back the discovery wall with Bangumi's dedicated Light Novel catalog!
          if (result.items.isEmpty) {
            final lnItems = await _publicCatalog.fetchBangumiLightNovels(
              sort: _selectedPublicLnSort,
              forceRefresh: forceRefresh,
            );
            result = AggregatedFeedResult(
              items: lnItems,
              respondedSourceCount: 1,
              queriedSourceCount: lnSources.length,
            );
          }
        } else {
          final lnItems = await _publicCatalog.fetchBangumiLightNovels(
            sort: _selectedPublicLnSort,
            forceRefresh: forceRefresh,
          );
          result = AggregatedFeedResult(
            items: lnItems,
            respondedSourceCount: 1,
            queriedSourceCount: 1,
          );
        }

        if (result.items.isNotEmpty) {
          unawaited(widget.controller.feedCache.put(key, result));
        }
        if (!mounted) return;
        setState(() {
          _aggInFlight.remove(key);
          _aggCache[key] = result;
          _aggErrorByKey.remove(key);
        });
        return;
      }

      // Public metadata ranking pills (Qidian / Douban / Bangumi)
      if (_isPublicCategory(category.id)) {
        final items = switch (category.id) {
          'public_novel_yuepiao' => await _publicCatalog.fetchQidianNovelRank(
            rankType: 'yuepiao',
            forceRefresh: forceRefresh,
          ),
          'public_novel_hotsales' => await _publicCatalog.fetchQidianNovelRank(
            rankType: 'hotsales',
            forceRefresh: forceRefresh,
          ),
          'public_novel_douban' => await _publicCatalog.fetchDoubanNovelRank(
            forceRefresh: forceRefresh,
          ),
          'public_novel_bgm' => await _publicCatalog.fetchBangumiNovelRank(
            forceRefresh: forceRefresh,
          ),
          'public_calendar' => await _publicCatalog.fetchBangumiCalendar(
            forceRefresh: forceRefresh,
          ),
          _ => await _publicCatalog.fetchDoubanHot(forceRefresh: forceRefresh),
        };
        final result = AggregatedFeedResult(
          items: items,
          respondedSourceCount: 1,
          queriedSourceCount: 1,
        );
        if (result.items.isNotEmpty) {
          unawaited(widget.controller.feedCache.put(key, result));
        }
        if (!mounted) return;
        setState(() {
          _aggInFlight.remove(key);
          _aggCache[key] = result;
          _aggErrorByKey.remove(key);
        });
        return;
      }

      var result = await widget.controller.mediaRuntime.fetchAggregatedFeed(
        sources,
        mode: mode,
        categoryKeywords: category.keywords,
        maxSources: 8,
        concurrency: 8,
        onPartial: (partial) {
          if (partial.items.isNotEmpty) {
            unawaited(widget.controller.feedCache.put(key, partial));
          }
          if (!mounted) return;
          setState(() {
            _aggCache[key] = partial;
            _aggErrorByKey.remove(key);
          });
        },
      );

      // Graceful metadata facade fallback: if search-only Video/Anime sources
      // (such as Kazumi anime rules) returned no home feed, automatically populate
      // the shelf with Bangumi / Douban so discovery is never blank!
      if (result.items.isEmpty &&
          (mode == MediaMode.anime || mode == MediaMode.video) &&
          category.id == 'all') {
        try {
          final fallbackItems = mode == MediaMode.anime
              ? await _publicCatalog.fetchBangumiCalendar()
              : await _publicCatalog.fetchDoubanHot();
          if (fallbackItems.isNotEmpty) {
            result = AggregatedFeedResult(
              items: fallbackItems,
              respondedSourceCount: 1,
              queriedSourceCount: sources.length,
            );
          }
        } catch (_) {}
      }

      if (result.items.isNotEmpty) {
        unawaited(widget.controller.feedCache.put(key, result));
      }
      if (!mounted) return;
      setState(() {
        _aggInFlight.remove(key);
        _aggCache[key] = result;
        if (result.items.isEmpty && result.errors.isNotEmpty) {
          _aggErrorByKey[key] = result.errors.first;
        } else {
          _aggErrorByKey.remove(key);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _aggInFlight.remove(key);
        _aggErrorByKey[key] = e.toString().replaceFirst('FormatException: ', '');
      });
    }
  }

  void _openItem(
    BuildContext context,
    MediaArchiveItem item, {
    String? heroTag,
  }) {
    widget.controller.addImportedItem(item);
    final Widget destination = item.mode.usesOpticalDisc
        ? MediaPlayerPage(
            controller: widget.controller,
            itemId: item.id,
            initialEpisodeIndex: item.lastEntryIndex,
          )
        : MediaDetailPage(
            controller: widget.controller,
            itemId: item.id,
            heroTag: heroTag,
          );
    unawaited(
      Navigator.of(context).push(buildWenkuPageRoute<void>(destination)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.controller.mode;
    final repo = widget.controller.sourceRepository;
    final activeSources = repo.activeSourcesFor(mode);
    final realSources = widget.controller.realOnlineSourcesFor(mode);
    final onlyTemplates =
        activeSources.any((s) => s.protocol != SourceProtocol.local) &&
        realSources.isEmpty;

    final categories = _categoriesFor(mode);
    final catId =
        _selectedUnifiedCat[mode] ??
        widget.controller.feedCache.selectedCategoryFor(mode) ??
        categories.first.id;
    final activeCategory = categories.firstWhere(
      (c) => c.id == catId,
      orElse: () => categories.first,
    );
    final isPublicCat = _isPublicCategory(activeCategory.id);
    final hasPublicPills = categories.any((c) => _isPublicCategory(c.id));

    // Order-independent signature so latency/health re-ranking never invalidates
    // the active aggregation key or triggers infinite reload loops!
    final sortedIds = [for (final s in realSources) s.id]..sort();
    final sourceSig = sortedIds.join(',');
    final aggKey = _aggKey(
      mode,
      activeCategory.id,
      sourceSig,
      realSources: realSources,
    );
    final aggResult = _aggCache[aggKey] ?? widget.controller.feedCache.get(aggKey);
    final cacheLabel = widget.controller.feedCache.cacheAgeLabel(aggKey);
    final dedicatedLnSources = mode == MediaMode.novel
        ? realSources
            .where(Wenku8SourceAdapter.isDedicatedLightNovelSource)
            .toList()
        : const <SourceDefinition>[];
    final hasWenku8Source = dedicatedLnSources.any(
      (s) => s.protocol == SourceProtocol.wenku8,
    );

    // Stay in offline sample mode when no real sources are imported yet UNLESS
    // the user explicitly tapped a public ranking chart (or already cached it).
    final explicitPublic = _explicitPublicBrowse[mode] ?? false;
    final useOfflineDemo =
        (_forceSampleMode[mode] ?? false) ||
        (realSources.isEmpty &&
            !(isPublicCat && (explicitPublic || aggResult != null)));

    final loading = !useOfflineDemo && _aggInFlight.contains(aggKey);
    final aggError = !useOfflineDemo ? _aggErrorByKey[aggKey] : null;

    if (widget.controller.ready &&
        !useOfflineDemo &&
        aggResult == null &&
        !loading &&
        aggError == null &&
        (isPublicCat || realSources.isNotEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          _loadAggregated(
            mode,
            realSources,
            category: activeCategory,
            sourceSig: sourceSig,
          ),
        );
      });
    }

    final items = useOfflineDemo
        ? widget.controller.itemsForMode(mode)
        : (aggResult?.items ?? const <MediaArchiveItem>[]);

    final perf = widget.controller.performance;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final isOptical = mode.usesOpticalDisc;

    final hiddenMatureForMode = repo.allowMature
        ? 0
        : repo.allSources
              .where((s) => s.mature && s.enabled && s.mediaModes.contains(mode))
              .length;

    final otherModesWithSources = <(MediaMode, int)>[];
    if (realSources.isEmpty) {
      for (final other in MediaMode.values) {
        if (other == mode) continue;
        final cnt = widget.controller.realOnlineSourcesFor(other).length;
        if (cnt > 0) otherModesWithSources.add((other, cnt));
      }
    }

    final String catalogNoun = switch (mode) {
      MediaMode.novel => '书库',
      MediaMode.manga => '漫库',
      MediaMode.video => '剧集库',
      MediaMode.anime => '番剧库',
    };

    final topInset = MediaQuery.paddingOf(context).top + 70;
    final bottomInset = MediaQuery.paddingOf(context).bottom + 116;

    return ListView(
      padding: EdgeInsets.fromLTRB(22, topInset, 22, bottomInset),
      children: [
        ArchiveSection(
          title: !useOfflineDemo ? activeCategory.label : mode.discoveryTitle,
          code: !useOfflineDemo
              ? (isPublicCat
                    ? '01 / CATALOG${cacheLabel != null ? ' · $cacheLabel' : ''}'
                    : '01 / CATALOG · ${aggResult?.respondedSourceCount ?? realSources.length} 源${cacheLabel != null ? ' · $cacheLabel' : ''}')
              : '01 / CATALOG',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!useOfflineDemo || realSources.isNotEmpty)
                IconButton(
                  tooltip: '手动刷新（平时读取本地缓存，不自动重载）',
                  onPressed: loading
                      ? null
                      : () {
                          setState(() => _forceSampleMode[mode] = false);
                          unawaited(
                            _loadAggregated(
                              mode,
                              realSources,
                              category: activeCategory,
                              sourceSig: sourceSig,
                              forceRefresh: true,
                            ),
                          );
                        },
                  icon: const Icon(CupertinoIcons.refresh, size: 16),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ),

        // Borderless Wenku8 soft pills (no heavy Material ChoiceChip outlines)
        if (realSources.isNotEmpty || hasPublicPills) ...[
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: [
                for (final cat in categories)
                  if (realSources.isNotEmpty || _isPublicCategory(cat.id))
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: LiquidGlassPill(
                        label: cat.label,
                        fontSize: 12.5,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 6.5,
                        ),
                        selected: !useOfflineDemo && activeCategory.id == cat.id,
                        onTap: () {
                          setState(() {
                            _forceSampleMode[mode] = false;
                            _selectedUnifiedCat[mode] = cat.id;
                            if (_isPublicCategory(cat.id)) {
                              _explicitPublicBrowse[mode] = true;
                            }
                          });
                          unawaited(
                            widget.controller.feedCache.setSelectedCategory(
                              mode,
                              cat.id,
                            ),
                          );
                          unawaited(
                            _loadAggregated(
                              mode,
                              realSources,
                              category: cat,
                              sourceSig: sourceSig,
                            ),
                          );
                        },
                      ),
                    ),
                if (useOfflineDemo && realSources.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: LiquidGlassPill(
                      label: '切回线上$catalogNoun',
                      fontSize: 12.5,
                      selected: false,
                      onTap: () {
                        setState(() => _forceSampleMode[mode] = false);
                        unawaited(
                          _loadAggregated(
                            mode,
                            realSources,
                            category: activeCategory,
                            sourceSig: sourceSig,
                            forceRefresh: true,
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],

        // Dedicated Light Novel sub-sort strip (Wenku8 NovelSort OR Bangumi Light Novel sub-sorts)
        if (!useOfflineDemo &&
            mode == MediaMode.novel &&
            activeCategory.id == 'dedicated_light_novel') ...[
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final sort in hasWenku8Source
                    ? _wenku8Sorts
                    : _publicLnSorts)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: LiquidGlassPill(
                      label: sort.label,
                      fontSize: 11.5,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 5,
                      ),
                      selected: hasWenku8Source
                          ? _selectedWenku8Sort == sort.id
                          : _selectedPublicLnSort == sort.id,
                      onTap: () {
                        setState(() {
                          if (hasWenku8Source) {
                            _selectedWenku8Sort = sort.id;
                          } else {
                            _selectedPublicLnSort = sort.id;
                          }
                        });
                        unawaited(
                          _loadAggregated(
                            mode,
                            realSources,
                            category: activeCategory,
                            sourceSig: sourceSig,
                          ),
                        );
                      },
                    ),
                  ),
                if (!hasWenku8Source)
                  LiquidGlassPill(
                    label: dedicatedLnSources.isEmpty
                        ? '配置轻小说文库源 →'
                        : '已接入 ${dedicatedLnSources.length} 个轻小说源',
                    fontSize: 11.5,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 5,
                    ),
                    selected: false,
                    onTap: widget.onOpenSourceHub,
                  ),
              ],
            ),
          ),
        ],

        if (loading) ...[
          const SizedBox(height: 10),
          const LinearProgressIndicator(minHeight: 2),
          if (aggResult == null) ...[
            const SizedBox(height: 12),
            ArchivePanel(
              child: Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isPublicCat
                              ? '正在拉取「${activeCategory.label}」最新榜单并缓存到本地...'
                              : '正在聚合 ${realSources.length} 个${mode.label}源并自动去重...',
                          style: ArchiveDesign.serifTitle(context, size: 13.5),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isPublicCat
                              ? '加载后会自动缓存，下次打开秒开不重刷；点进任意作品自动全网匹配书源/片源'
                              : (isOptical
                                    ? '点进任意剧集后，可在播放页内直接切换不同播放源'
                                    : '点进任意作品后，可在详情页或阅读器内一键换源'),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],

        if (aggError != null && items.isEmpty && !loading) ...[
          const SizedBox(height: 10),
          ArchivePanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      CupertinoIcons.exclamationmark_triangle,
                      size: 16,
                      color: scheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '当前已导入的${mode.label}源均未返回数据：$aggError',
                        style: TextStyle(fontSize: 12, color: scheme.onSurface),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => unawaited(
                        _loadAggregated(
                          mode,
                          realSources,
                          category: activeCategory,
                          sourceSig: sourceSig,
                          forceRefresh: true,
                        ),
                      ),
                      icon: const Icon(CupertinoIcons.refresh, size: 13),
                      label: const Text('重试', style: TextStyle(fontSize: 12)),
                    ),
                    TextButton(
                      onPressed: () =>
                          setState(() => _forceSampleMode[mode] = true),
                      child: const Text(
                        '查看离线示范',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],

        if (!useOfflineDemo &&
            aggResult != null &&
            aggResult.items.isEmpty &&
            !loading &&
            aggError == null) ...[
          const SizedBox(height: 10),
          ArchivePanel(
            child: Text(
              '「${activeCategory.label}」分类暂无聚合结果，可切换「精选推荐」或点击右上角搜索。',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        ],

        if (onlyTemplates) ...[
          const SizedBox(height: 10),
          ArchivePanel(
            onTap: widget.onOpenSourceHub,
            child: Text(
              '当前仅载入了离线格式模板（example.invalid），不会拉取线上数据；请前往「源库」导入真实${mode.shortEcosystemHint}。',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        ],

        if (hiddenMatureForMode > 0 && realSources.isEmpty) ...[
          const SizedBox(height: 10),
          ArchivePanel(
            onTap: widget.onOpenSettings ?? widget.onOpenSourceHub,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '已导入 $hiddenMatureForMode 个 18+ ${mode.label}源（默认隐藏）· 点此前往设置开启',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const Icon(CupertinoIcons.chevron_right, size: 14),
              ],
            ),
          ),
        ],

        if (otherModesWithSources.isNotEmpty) ...[
          const SizedBox(height: 10),
          ArchivePanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '已导入的线上源归类在其他模式：',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final entry in otherModesWithSources)
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          '切换到 ${entry.$1.label} (${entry.$2} 个源)',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        onPressed: () =>
                            unawaited(widget.controller.setMode(entry.$1)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 6),

        // Signature 3D Hero: Square CD Jewel Case Rack (Video/Anime) OR 3D Oblique Bookshelf (Novel/Manga)
        if (items.isNotEmpty)
          if (isOptical)
            ArchiveDiscCarousel(
              key: ValueKey(
                'disc-carousel-${mode.name}-${useOfflineDemo ? 'sample' : activeCategory.id}-${items.length}',
              ),
              items: items.take(24).toList(),
              shelf3d: perf.shelf3d,
              discSpin: perf.discSpin,
              reduceMotion: perf.reduceMotion,
              onOpen: (item) => _openItem(context, item),
            )
          else
            ArchiveBookCarousel(
              key: ValueKey(
                'book-carousel-${mode.name}-${useOfflineDemo ? 'sample' : activeCategory.id}-${items.length}',
              ),
              items: items.take(24).toList(),
              shelf3d: perf.shelf3d,
              reduceMotion: perf.reduceMotion,
              onOpen: (item) => _openItem(
                context,
                item,
                heroTag: 'shelf-cover-${item.id}',
              ),
            ),

        const SizedBox(height: 20),

        if (activeSources.isEmpty)
          ArchivePanel(
            onTap: widget.onOpenSourceHub,
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border.all(color: scheme.outline),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: const Icon(CupertinoIcons.tray_arrow_down, size: 15),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${mode.label}模式尚未导入线上数据源',
                        style: ArchiveDesign.serifTitle(context, size: 13.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '当前展示离线示范${isOptical ? '光盘' : '档案'} · 点此前往源库导入 ${mode.shortEcosystemHint}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(CupertinoIcons.chevron_right, size: 15),
              ],
            ),
          ),

        if (items.isNotEmpty) ...[
          const SizedBox(height: 24),
          ArchiveSection(
            title: !useOfflineDemo ? '更多${mode.label}' : '更多档案',
            code: '02 / ARCHIVE INDEX',
            trailing: ArchiveCode('${items.length}'),
          ),
          const SizedBox(height: 6),
          for (final item in items)
            JellyTapSurface(
              pressedScale: 0.985,
              onTap: () => _openItem(
                context,
                item,
                heroTag: isOptical ? null : 'row-cover-${item.id}',
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: Theme.of(context).dividerColor,
                      width: 0.6,
                    ),
                  ),
                ),
                child: isOptical
                    ? _buildOpticalListRow(context, item, dark, scheme)
                    : _buildBookListRow(context, item, scheme),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildOpticalListRow(
    BuildContext context,
    MediaArchiveItem item,
    bool dark,
    ColorScheme scheme,
  ) {
    return Row(
      children: [
        SizedBox(
          width: 64,
          height: 64,
          child: SquareJewelCaseFace(
            item: item,
            number: item.numericCode % 100,
            compact: true,
            dark: dark,
          ),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (item.badge.isNotEmpty) ...[
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 112),
                      child: ArchiveCode(item.badge, inverse: true),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: item.alternateSources.length > 1
                        ? ArchiveCode('${item.alternateSources.length} 播放源可切')
                        : ArchiveCode(item.sourceLabel),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ArchiveDesign.serifTitle(context, size: 15),
              ),
              const SizedBox(height: 2),
              Text(
                item.statusLabel.isNotEmpty
                    ? item.statusLabel
                    : item.subtitleLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Icon(CupertinoIcons.play_circle, size: 19, color: scheme.onSurface),
      ],
    );
  }

  Widget _buildBookListRow(
    BuildContext context,
    MediaArchiveItem item,
    ColorScheme scheme,
  ) {
    return Row(
      children: [
        Hero(
          tag: 'row-cover-${item.id}',
          child: SizedBox(
            width: 56,
            height: 76,
            child: ArchiveCoverArt(item: item, compact: true),
          ),
        ),
        const SizedBox(width: 13),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (item.badge.isNotEmpty) ...[
                    ArchiveCode(
                      item.badge,
                      inverse:
                          item.badge.startsWith('TOP 01') ||
                          item.badge.startsWith('TOP 02') ||
                          item.badge.startsWith('TOP 03') ||
                          item.badge.startsWith('★'),
                    ),
                    const SizedBox(width: 6),
                  ] else ...[
                    ArchiveCode(item.archiveCode),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: item.alternateSources.length > 1
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: ArchiveCode(
                              '${item.alternateSources.length} 源可换',
                              inverse: true,
                            ),
                          )
                        : ArchiveCode(item.sourceLabel),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                item.title,
                maxLines: 1,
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
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (item.description.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  item.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Icon(
          CupertinoIcons.chevron_right,
          size: 17,
          color: scheme.onSurfaceVariant,
        ),
      ],
    );
  }
}
