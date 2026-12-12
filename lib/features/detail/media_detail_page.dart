import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/models/archive_item.dart';
import '../../core/models/media_mode.dart';
import '../../core/models/source_models.dart';
import '../../core/sources/wenku8_adapter.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';
import '../../widgets/archive_cover_art.dart';
import '../../widgets/archive_disc_carousel.dart';
import '../../widgets/liquid_glass_ui.dart';
import '../player/media_player_page.dart';
import '../reader/manga_reader_page.dart';
import '../reader/novel_reader_page.dart';

/// Archival dossier page shared by all 4 modes:
/// - Novel / Manga: framed archival book cover + volume/chapter list
/// - Video / Anime: slipcase + spinning optical disc hero + multi-line episode picker
class MediaDetailPage extends StatefulWidget {
  const MediaDetailPage({
    super.key,
    required this.controller,
    required this.itemId,
    this.heroTag,
  });

  final AppController controller;
  final String itemId;
  final String? heroTag;

  @override
  State<MediaDetailPage> createState() => _MediaDetailPageState();
}

class _MediaDetailPageState extends State<MediaDetailPage>
    with SingleTickerProviderStateMixin {
  int _selectedLineIndex = 0;
  bool _loadingDetail = false;
  String? _loadingHint;
  String? _detailError;
  late final AnimationController _discSpin;
  final Set<String> _expandedVolumes = {};
  bool _volumesInitialized = false;

  @override
  void initState() {
    super.initState();
    _discSpin = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    );
    final item = widget.controller.findById(widget.itemId);
    if (item != null &&
        item.mode.usesOpticalDisc &&
        widget.controller.performance.discSpin &&
        !widget.controller.performance.reduceMotion) {
      unawaited(_discSpin.repeat());
    }
    if (item != null && !item.detailLoaded && item.remoteId != null) {
      unawaited(
        Future<void>.microtask(() {
          if (mounted) unawaited(_loadRemoteDetail(item));
        }),
      );
    }
  }

  Future<void> _loadRemoteDetail(MediaArchiveItem item) async {
    // Public ranking facade items (Qidian / Douban / Bangumi novel rankings):
    // automatically search all enabled novel/manga sources by title and bind
    // the fastest matching source with real chapters while filling 「换源」!
    if (item.sourceId.startsWith('public_')) {
      final rawPool = widget.controller.realOnlineSourcesFor(item.mode);
      // For Light Novel catalog items, prioritize dedicated Wenku8 / Light Novel sources first!
      final pool = item.sourceId == 'public_light_novel'
          ? [
              for (final s in rawPool)
                if (Wenku8SourceAdapter.isDedicatedLightNovelSource(s)) s,
              for (final s in rawPool)
                if (!Wenku8SourceAdapter.isDedicatedLightNovelSource(s)) s,
            ]
          : rawPool;
      if (pool.isEmpty) {
        if (!mounted) return;
        setState(() {
          _loadingDetail = false;
          _loadingHint = null;
          _detailError =
              '「${item.sourceLabel}」提供榜单书目与简介；请先在「源库」导入${item.mode.label}源（如 XIU2 / Legado 书源），点开即可自动匹配章节阅读。';
        });
        return;
      }
      setState(() {
        _loadingDetail = true;
        _loadingHint = '正在极速匹配「${item.title}」的可用书源...';
        _detailError = null;
      });
      var boundDetail = false;
      var bindingBusy = false;
      final triedSourceIds = <String>{};
      var latestMatches = <PlaybackSourceCandidate>[];
      String? lastErr;

      Future<void> tryBindNext() async {
        if (boundDetail || bindingBusy || !mounted) return;
        bindingBusy = true;
        try {
          while (!boundDetail && mounted) {
            PlaybackSourceCandidate? nextCand;
            for (final c in latestMatches) {
              if (!triedSourceIds.contains(c.sourceId)) {
                nextCand = c;
                break;
              }
            }
            if (nextCand == null) break;
            triedSourceIds.add(nextCand.sourceId);
            final src = widget.controller.findSourceById(nextCand.sourceId);
            if (src == null) continue;
            if (mounted && !boundDetail) {
              setState(() {
                _loadingHint = '已命中「${nextCand!.sourceLabel}」，正在拉取目录...';
              });
            }
            try {
              final probe = item.copyWith(
                sourceId: nextCand.sourceId,
                sourceLabel: nextCand.sourceLabel,
                remoteId: nextCand.remoteId,
                detailLoaded: false,
              );
              final detailed = await widget.controller.mediaRuntime
                  .fetchDetail(src, probe)
                  .timeout(const Duration(seconds: 8));
              if (detailed.primaryEntries.isEmpty) {
                lastErr = '${nextCand.sourceLabel} 返回空目录';
                continue;
              }
              boundDetail = true;
              final mergedAlts = <PlaybackSourceCandidate>[
                ...latestMatches,
                for (final c in detailed.alternateSources)
                  if (!latestMatches.any((m) => m.sourceId == c.sourceId)) c,
              ];
              final merged = detailed.copyWith(
                coverUrl: (item.coverUrl != null && item.coverUrl!.isNotEmpty)
                    ? item.coverUrl
                    : detailed.coverUrl,
                description: detailed.description.trim().length >= 16
                    ? detailed.description
                    : item.description,
                badge: item.badge.isNotEmpty ? item.badge : detailed.badge,
                rating: item.rating.isNotEmpty ? item.rating : detailed.rating,
                alternateSources: mergedAlts,
              );
              widget.controller.addImportedItem(merged);
              if (mounted) {
                setState(() {
                  _loadingDetail = false;
                  _loadingHint = null;
                  _detailError = null;
                });
              }
              return;
            } catch (e) {
              lastErr = e.toString().replaceFirst('FormatException: ', '');
            }
          }
        } finally {
          bindingBusy = false;
        }
      }

      try {
        final matches = await widget.controller.mediaRuntime
            .findAlternateSourcesForTitle(
              pool,
              title: item.title,
              mode: item.mode,
              maxSources: 24,
              concurrency: 8,
              stopAfterMatches: 5,
              perSourceTimeout: const Duration(seconds: 5),
              isCancelled: () => !mounted,
              onMatch: (partial) {
                latestMatches = partial;
                if (boundDetail) {
                  // Silently enrich 「换源」 list with additional matches
                  final cur = widget.controller.findById(item.id);
                  if (cur != null) {
                    final mergedAlts = <PlaybackSourceCandidate>[
                      ...cur.alternateSources,
                      for (final c in partial)
                        if (!cur.alternateSources
                            .any((e) => e.sourceId == c.sourceId))
                          c,
                    ];
                    widget.controller.addImportedItem(
                      cur.copyWith(alternateSources: mergedAlts),
                    );
                  }
                } else {
                  unawaited(tryBindNext());
                }
              },
            );
        latestMatches = matches;
        if (!boundDetail && matches.isNotEmpty) {
          await tryBindNext();
        }
        if (boundDetail) {
          // Final pass to ensure all discovered matches are in 「换源」
          final cur = widget.controller.findById(item.id);
          if (cur != null && matches.isNotEmpty) {
            final mergedAlts = <PlaybackSourceCandidate>[
              ...cur.alternateSources,
              for (final c in matches)
                if (!cur.alternateSources.any((e) => e.sourceId == c.sourceId))
                  c,
            ];
            widget.controller.addImportedItem(
              cur.copyWith(alternateSources: mergedAlts),
            );
          }
          return;
        }
        if (!mounted) return;
        if (matches.isEmpty) {
          setState(() {
            _loadingDetail = false;
            _loadingHint = null;
            _detailError =
                '已在当前 ${pool.length} 个${item.mode.label}源中检索「${item.title}」，暂未命中可用目录；可点右上角「换源」重试或在源库扩充书源。';
          });
          return;
        }
        widget.controller.addImportedItem(
          item.copyWith(alternateSources: matches),
        );
        setState(() {
          _loadingDetail = false;
          _loadingHint = null;
          _detailError =
              '已找到 ${matches.length} 个候选源，但目录读取失败（${lastErr ?? '连接超时'}），请点右上角「换源」切换其他书源。';
        });
      } catch (e) {
        if (!mounted || boundDetail) return;
        setState(() {
          _loadingDetail = false;
          _loadingHint = null;
          _detailError = e.toString().replaceFirst('FormatException: ', '');
        });
      }
      return;
    }

    final source = widget.controller.findSourceById(item.sourceId);
    if (source == null || source.protocol == SourceProtocol.local) return;
    setState(() {
      _loadingDetail = true;
      _loadingHint = null;
      _detailError = null;
    });
    try {
      final detailed = await widget.controller.mediaRuntime.fetchDetail(
        source,
        item,
      );
      final preservedAlts = [
        ...item.alternateSources,
        for (final c in detailed.alternateSources)
          if (!item.alternateSources.any((e) => e.sourceId == c.sourceId)) c,
      ];
      widget.controller.addImportedItem(
        detailed.copyWith(alternateSources: preservedAlts),
      );
      if (!mounted) return;
      setState(() {
        _loadingDetail = false;
        _loadingHint = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingDetail = false;
        _loadingHint = null;
        _detailError = e.toString().replaceFirst('FormatException: ', '');
      });
    }
  }

  void _openSwitchSourceSheet(MediaArchiveItem item) {
    final sources = widget.controller.realOnlineSourcesFor(item.mode);
    if (sources.isEmpty && item.alternateSources.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('尚未导入更多线上${item.mode.label}源')),
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: LiquidGlassSurface(
          borderRadius: 28,
          blurSigma: 24,
          opacity: 0.86,
          child: _DossierSourceSwitchSheet(
            controller: widget.controller,
            item: item,
            sources: sources,
            onSelected: (candidate) async {
              Navigator.pop(sheetCtx);
              final src = widget.controller.findSourceById(candidate.sourceId);
              if (src == null) return;
              final probe = item.copyWith(
                sourceId: candidate.sourceId,
                sourceLabel: candidate.sourceLabel,
                remoteId: candidate.remoteId,
                detailLoaded: false,
              );
              await _loadRemoteDetail(probe);
              if (!mounted) return;
              setState(() {
                _selectedLineIndex = 0;
                _volumesInitialized = false;
              });
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('已切换至「${candidate.sourceLabel}」')),
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _discSpin.dispose();
    super.dispose();
  }

  void _openEntry(MediaArchiveItem item, int lineIndex, int entryIndex) {
    widget.controller.updateProgress(item.id, entryIndex: entryIndex);
    final Widget destination = switch (item.mode) {
      MediaMode.novel => NovelReaderPage(
        controller: widget.controller,
        itemId: item.id,
        initialChapterIndex: entryIndex,
      ),
      MediaMode.manga => MangaReaderPage(
        controller: widget.controller,
        itemId: item.id,
        initialLineIndex: lineIndex,
        initialChapterIndex: entryIndex,
      ),
      MediaMode.video || MediaMode.anime => MediaPlayerPage(
        controller: widget.controller,
        itemId: item.id,
        initialLineIndex: lineIndex,
        initialEpisodeIndex: entryIndex,
      ),
    };
    unawaited(
      Navigator.of(context).push(buildWenkuPageRoute<void>(destination)),
    );
  }

  void _openCoverPreview(MediaArchiveItem item) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.86),
      builder: (ctx) => GestureDetector(
        onTap: () => Navigator.pop(ctx),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320, maxHeight: 480),
              child: AspectRatio(
                aspectRatio: 118 / 166,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ArchiveCoverArt(item: item),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<_DetailDirectoryRow> _buildDirectoryRows(List<MediaEntry> entries) {
    final distinctVolumes = <String>{
      for (final e in entries)
        if (e.volumeTitle.trim().isNotEmpty) e.volumeTitle.trim(),
    };
    if (distinctVolumes.length <= 1) {
      return [
        for (var i = 0; i < entries.length; i++)
          _DetailDirectoryRow.chapter(i, entries[i]),
      ];
    }

    // Group contiguous chapters by volume title (exact Wenku8 `_directory()` behavior).
    final volumes = <({String key, String title, List<(int, MediaEntry)> items})>[];
    for (var i = 0; i < entries.length; i++) {
      final title = entries[i].volumeTitle.trim().isEmpty
          ? '正文'
          : entries[i].volumeTitle.trim();
      if (volumes.isEmpty || volumes.last.title != title) {
        volumes.add((
          key: 'vol_${volumes.length}_$title',
          title: title,
          items: [(i, entries[i])],
        ));
      } else {
        volumes.last.items.add((i, entries[i]));
      }
    }

    if (!_volumesInitialized && volumes.isNotEmpty) {
      _volumesInitialized = true;
      _expandedVolumes.add(volumes.first.key);
    }

    final rows = <_DetailDirectoryRow>[];
    for (final v in volumes) {
      rows.add(_DetailDirectoryRow.volume(v.key, v.title, v.items.length));
      if (_expandedVolumes.contains(v.key)) {
        for (final (idx, entry) in v.items) {
          rows.add(_DetailDirectoryRow.chapter(idx, entry));
        }
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final item = widget.controller.findById(widget.itemId);
        if (item == null) {
          return const Scaffold(body: Center(child: Text('未找到该档案条目')));
        }
        final scheme = Theme.of(context).colorScheme;
        final dark = Theme.of(context).brightness == Brightness.dark;
        final perf = widget.controller.performance;
        final lines = item.lines;
        final safeLineIdx = lines.isEmpty
            ? 0
            : _selectedLineIndex.clamp(0, lines.length - 1);
        final entries = lines.isEmpty
            ? const <MediaEntry>[]
            : lines[safeLineIdx].entries;
        final continueIdx = entries.isEmpty
            ? 0
            : item.lastEntryIndex.clamp(0, entries.length - 1);
        final topPad = MediaQuery.paddingOf(context).top;
        final bottomPad = MediaQuery.paddingOf(context).bottom;
        final canSwitchSources = !item.mode.usesOpticalDisc &&
            (widget.controller.realOnlineSourcesFor(item.mode).isNotEmpty ||
                item.alternateSources.length > 1);
        final cachedChapters = entries
            .where((e) => (e.contentText ?? '').trim().isNotEmpty)
            .length;
        final directoryRows = _buildDirectoryRows(entries);
        final primaryCtaLabel = _loadingDetail
            ? '正在加载目录'
            : _detailError != null
            ? '重试加载目录'
            : item.mode.usesOpticalDisc
            ? (item.progress > 0
                  ? '继续播放 · 第 ${continueIdx + 1} 集'
                  : '立即播放 · 第 1 集')
            : (item.progress > 0
                  ? '继续阅读 · 第 ${continueIdx + 1} 章'
                  : '开始阅读 · 第 1 章');

        return Scaffold(
          body: Stack(
            children: [
              const ArchiveBackdrop(),
              CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      24,
                      topPad + 68,
                      24,
                      0,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 1:1 Wenku8_Flutter DetailPage header block
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (item.mode.usesOpticalDisc)
                                _buildDiscHero(item, dark)
                              else
                                GestureDetector(
                                  onTap: () => _openCoverPreview(item),
                                  child: _wrapHeroIfTagged(
                                    tag: widget.heroTag,
                                    child: Container(
                                      width: 118,
                                      height: 166,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(
                                          ArchiveDesign.coverRadius,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: dark ? 0.40 : 0.12,
                                            ),
                                            blurRadius: 16,
                                            offset: const Offset(0, 7),
                                          ),
                                        ],
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: ArchiveCoverArt(item: item),
                                    ),
                                  ),
                                ),
                              const SizedBox(width: 22),
                              Expanded(
                                child: Padding(
                                  // Exact Wenku8 `top: 28` alignment beside tall cover
                                  padding: const EdgeInsets.only(top: 28),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.title,
                                        maxLines: 4,
                                        overflow: TextOverflow.ellipsis,
                                        style: ArchiveDesign.serifTitle(
                                          context,
                                          size: 23,
                                          weight: FontWeight.w700,
                                          height: 1.3,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              item.creator.isNotEmpty
                                                  ? item.creator
                                                  : item.sourceLabel,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 14,
                                                color: scheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 5),
                                          Icon(
                                            CupertinoIcons.chevron_right,
                                            size: 11,
                                            color: scheme.onSurfaceVariant
                                                .withValues(alpha: 0.72),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 18),
                                      if (_loadingDetail) ...[
                                        const WenkuShimmerBar(
                                          width: 116,
                                          height: 13,
                                        ),
                                        const SizedBox(height: 10),
                                        ArchiveCode(
                                          item.archiveCode,
                                          inverse: true,
                                        ),
                                      ] else ...[
                                        Text(
                                          _detailError != null
                                              ? '目录暂未载入'
                                              : [
                                                  if (item.statusLabel.isNotEmpty)
                                                    item.statusLabel,
                                                  if (entries.isNotEmpty)
                                                    '${entries.length} ${item.mode.usesOpticalDisc ? '集' : '章'}',
                                                ].join('  ·  '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        ArchiveCode(
                                          item.archiveCode,
                                          inverse: true,
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          item.mode == MediaMode.novel &&
                                                  entries.isNotEmpty
                                              ? '缓存 $cachedChapters / ${entries.length} 章${item.alternateSources.length > 1 ? ' · ${item.alternateSources.length} 源' : ''}'
                                              : (item.alternateSources.length > 1
                                                    ? '${item.sourceLabel} · ${item.alternateSources.length} 源可换'
                                                    : item.sourceLabel),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: scheme.onSurfaceVariant
                                                .withValues(alpha: 0.85),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 32),

                          if (_loadingDetail) ...[
                            WenkuDetailSkeleton(hint: _loadingHint),
                          ] else if (_detailError != null) ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 20),
                              child: Column(
                                children: [
                                  Text(
                                    _detailError!,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      height: 1.6,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 8,
                                    alignment: WrapAlignment.center,
                                    children: [
                                      LiquidGlassPill(
                                        label: '重试加载',
                                        selected: true,
                                        onTap: () =>
                                            unawaited(_loadRemoteDetail(item)),
                                      ),
                                      if (canSwitchSources)
                                        LiquidGlassPill(
                                          label: '切换书源',
                                          selected: false,
                                          onTap: () =>
                                              _openSwitchSourceSheet(item),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ] else ...[
                            if (item.tags.isNotEmpty) ...[
                              Wrap(
                                spacing: 7,
                                runSpacing: 7,
                                children: [
                                  for (final tag in item.tags)
                                    DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: scheme.onSurface.withValues(
                                          alpha: dark ? 0.08 : 0.055,
                                        ),
                                        borderRadius: BorderRadius.circular(7),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        child: Text(
                                          tag,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: scheme.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 24),
                            ],

                            const ArchiveSection(
                              title: '简介',
                              code: '01 / SYNOPSIS',
                            ),
                            const SizedBox(height: 13),
                            Text(
                              item.description.isEmpty
                                  ? '暂无简介。'
                                  : item.description,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.75,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),

                            const SizedBox(height: 32),
                            ArchiveSection(
                              title: item.mode.usesOpticalDisc
                                  ? '选集与线路'
                                  : '目录',
                              code: item.mode.usesOpticalDisc
                                  ? '02 / TRACKLIST'
                                  : '02 / CONTENTS',
                            ),

                            if (lines.length > 1) ...[
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (var i = 0; i < lines.length; i++)
                                    LiquidGlassPill(
                                      label: lines[i].label,
                                      fontSize: 12,
                                      selected: i == safeLineIdx,
                                      onTap: () => setState(() {
                                        _selectedLineIndex = i;
                                        _volumesInitialized = false;
                                        _expandedVolumes.clear();
                                      }),
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 7),
                            if (entries.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                ),
                                child: Text(
                                  '暂无章节',
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  // Authentic Wenku8 lazy directory: collapsible volumes + airy hairline chapter rows
                  if (!_loadingDetail &&
                      _detailError == null &&
                      directoryRows.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      sliver: SliverList.builder(
                        itemCount: directoryRows.length,
                        itemBuilder: (context, rowIdx) {
                          final row = directoryRows[rowIdx];
                          if (row.isVolume) {
                            final expanded = _expandedVolumes.contains(
                              row.volumeKey!,
                            );
                            return InkWell(
                              onTap: () => setState(() {
                                if (!_expandedVolumes.add(row.volumeKey!)) {
                                  _expandedVolumes.remove(row.volumeKey!);
                                }
                              }),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 19,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        row.volumeTitle!,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                          color: scheme.onSurface,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      '${row.volumeCount} 章',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Icon(
                                      expanded
                                          ? CupertinoIcons.chevron_down
                                          : CupertinoIcons.chevron_right,
                                      size: 14,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }

                          final i = row.chapterIndex!;
                          final ep = row.entry!;
                          final isResume =
                              item.progress > 0 && i == item.lastEntryIndex;
                          return InkWell(
                            onTap: () => _openEntry(item, safeLineIdx, i),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    color: Theme.of(context).dividerColor,
                                    width: 0.6,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 36,
                                    child: Text(
                                      (i + 1).toString().padLeft(2, '0'),
                                      style: TextStyle(
                                        color: scheme.onSurfaceVariant,
                                        fontSize: 12,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      ep.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: isResume
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  if (isResume) ...[
                                    const SizedBox(width: 8),
                                    Text(
                                      '上次阅读',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: 8),
                                  Icon(
                                    item.mode.usesOpticalDisc
                                        ? CupertinoIcons.play_circle
                                        : CupertinoIcons.chevron_right,
                                    size: 14,
                                    color: scheme.onSurfaceVariant.withValues(
                                      alpha: 0.72,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),

                  SliverToBoxAdapter(
                    child: SizedBox(height: bottomPad + 104),
                  ),
                ],
              ),

              // Top progressive-blur transparent floating header (exact Wenku8 dead-center title)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ProgressiveEdgeBlur(
                  height: topPad + 72,
                  blurEnabled: perf.glassBlur,
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    child: ArchiveCenteredHeaderBar(
                      leading: IconButton(
                        tooltip: '返回',
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(
                          CupertinoIcons.back,
                          size: 21,
                          color: scheme.onSurface,
                        ),
                      ),
                      title: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item.mode.usesOpticalDisc ? '影视详情' : '图书详情',
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ArchiveDesign.serifTitle(
                              context,
                              size: 14,
                              weight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          ArchiveCode(item.archiveCode),
                        ],
                      ),
                      actions: [
                        if (canSwitchSources)
                          IconButton(
                            tooltip: '换源',
                            onPressed: () => _openSwitchSourceSheet(item),
                            icon: Icon(
                              CupertinoIcons.arrow_2_circlepath,
                              size: 19,
                              color: scheme.onSurface,
                            ),
                          ),
                        IconButton(
                          tooltip: item.inShelf ? '移出收藏' : '加入书架/碟架',
                          onPressed: () =>
                              widget.controller.toggleInShelf(item.id),
                          icon: Icon(
                            item.inShelf
                                ? CupertinoIcons.bookmark_fill
                                : CupertinoIcons.bookmark,
                            size: 19,
                            color: scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Bottom feathered underlay + Floating Liquid Glass Capsule (`开始阅读 · 第 1 章`)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ProgressiveEdgeBlur(
                  height: bottomPad + 92,
                  fromBottom: true,
                  blurEnabled: perf.glassBlur,
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Center(
                      child: LiquidGlassCapsuleButton(
                        key: const ValueKey('detail-primary-action'),
                        blurEnabled: perf.glassBlur,
                        loading: _loadingDetail,
                        onPressed: _detailError != null
                            ? () => unawaited(_loadRemoteDetail(item))
                            : entries.isEmpty
                            ? null
                            : () => _openEntry(item, safeLineIdx, continueIdx),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              item.mode.usesOpticalDisc
                                  ? CupertinoIcons.play
                                  : CupertinoIcons.book,
                              size: 17,
                            ),
                            const SizedBox(width: 9),
                            Text(
                              primaryCtaLabel,
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _wrapHeroIfTagged({required String? tag, required Widget child}) {
    if (tag == null) return child;
    return Hero(tag: tag, child: child);
  }

  Widget _buildDiscHero(MediaArchiveItem item, bool dark) {
    return ArchiveRegistration(
      inset: -4,
      child: SizedBox(
        width: 124,
        height: 124,
        child: AnimatedBuilder(
          animation: _discSpin,
          builder: (context, _) => SquareJewelCaseFace(
            item: item,
            number: item.numericCode % 100,
            rotationRadians: _discSpin.value * math.pi * 2,
            dark: dark,
          ),
        ),
      ),
    );
  }
}

class _DetailDirectoryRow {
  const _DetailDirectoryRow.volume(
    this.volumeKey,
    this.volumeTitle,
    this.volumeCount,
  ) : chapterIndex = null,
      entry = null;

  const _DetailDirectoryRow.chapter(this.chapterIndex, this.entry)
    : volumeKey = null,
      volumeTitle = null,
      volumeCount = null;

  final String? volumeKey;
  final String? volumeTitle;
  final int? volumeCount;
  final int? chapterIndex;
  final MediaEntry? entry;

  bool get isVolume => volumeKey != null;
}

class _DossierSourceSwitchSheet extends StatefulWidget {
  const _DossierSourceSwitchSheet({
    required this.controller,
    required this.item,
    required this.sources,
    required this.onSelected,
  });

  final AppController controller;
  final MediaArchiveItem item;
  final List<SourceDefinition> sources;
  final ValueChanged<PlaybackSourceCandidate> onSelected;

  @override
  State<_DossierSourceSwitchSheet> createState() =>
      _DossierSourceSwitchSheetState();
}

class _DossierSourceSwitchSheetState extends State<_DossierSourceSwitchSheet> {
  bool _loading = true;
  late List<PlaybackSourceCandidate> _hits;

  @override
  void initState() {
    super.initState();
    _hits = [...widget.item.alternateSources];
    unawaited(_search());
  }

  Future<void> _search() async {
    final exclude = {for (final c in _hits) c.sourceId};
    final found = await widget.controller.mediaRuntime
        .findAlternateSourcesForTitle(
          widget.sources,
          title: widget.item.title,
          mode: widget.item.mode,
          excludeSourceIds: exclude,
        );
    if (!mounted) return;
    setState(() {
      for (final c in found) {
        if (!_hits.any((h) => h.sourceId == c.sourceId)) {
          _hits.add(c);
        }
      }
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '切换${widget.item.mode.label}源 · ${widget.item.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ArchiveDesign.serifTitle(context, size: 15.5),
                  ),
                ),
                const SizedBox(width: 8),
                ArchiveCode('${_hits.length} 命中'),
              ],
            ),
            const SizedBox(height: 10),
            if (_loading) ...[
              const LinearProgressIndicator(minHeight: 2),
              const SizedBox(height: 10),
            ],
            if (!_loading && _hits.isEmpty)
              Text(
                '未在其他已启用${widget.item.mode.label}源中匹配到同名作品。',
                style: const TextStyle(fontSize: 12.5),
              )
            else if (_hits.isNotEmpty)
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _hits.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final hit = _hits[i];
                    final isCurrent = hit.sourceId == widget.item.sourceId;
                    return ListTile(
                      dense: true,
                      title: Text(hit.sourceLabel),
                      subtitle: Text(
                        hit.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      trailing: isCurrent
                          ? const ArchiveCode('当前源', inverse: true)
                          : const Icon(CupertinoIcons.chevron_right, size: 14),
                      onTap: () => widget.onSelected(hit),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
