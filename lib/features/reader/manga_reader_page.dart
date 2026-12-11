import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/models/archive_item.dart';
import '../../core/models/media_mode.dart';
import '../../core/models/source_models.dart';
import '../../core/sources/remote_image_headers.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';

enum _MangaReadingMode {
  waterfall('瀑布流条漫'),
  rtlPaged('日漫右→左'),
  ltrPaged('单页左→右');

  const _MangaReadingMode(this.label);
  final String label;
}

/// Venera-Next-inspired Manga Reader:
/// - Waterfall continuous cross-chapter scrolling / RTL / LTR paged modes
/// - Night Dimmer software luminance overlay
/// - Double-page spread split toggle
/// - Renders both network/local images and crisp procedural sample storyboard panels
class MangaReaderPage extends StatefulWidget {
  const MangaReaderPage({
    super.key,
    required this.controller,
    required this.itemId,
    this.initialLineIndex = 0,
    this.initialChapterIndex = 0,
  });

  final AppController controller;
  final String itemId;
  final int initialLineIndex;
  final int initialChapterIndex;

  @override
  State<MangaReaderPage> createState() => _MangaReaderPageState();
}

class _MangaReaderPageState extends State<MangaReaderPage> {
  late int _lineIndex;
  late int _chapterIndex;
  _MangaReadingMode _readingMode = _MangaReadingMode.waterfall;
  bool _chromeVisible = true;
  bool _splitDoublePages = false;
  double _nightDimmer = 0.0;
  int _currentPageIndex = 0;
  bool _loadingChapter = false;
  String? _chapterError;
  int _requestToken = 0;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _lineIndex = widget.initialLineIndex;
    _chapterIndex = widget.initialChapterIndex;
    unawaited(
      Future<void>.microtask(() {
        if (!mounted) return;
        final item = widget.controller.findById(widget.itemId);
        if (item != null) {
          unawaited(_ensureChapterLoaded(item, _lineIndex, _chapterIndex));
        }
      }),
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  List<MediaEntry> _entriesFor(MediaArchiveItem item) {
    if (item.lines.isEmpty) return const [];
    final safeLine = _lineIndex.clamp(0, item.lines.length - 1);
    return item.lines[safeLine].entries;
  }

  Future<void> _ensureChapterLoaded(
    MediaArchiveItem item,
    int lineIdx,
    int chapterIdx, {
    bool force = false,
  }) async {
    if (item.lines.isEmpty) return;
    final safeLine = lineIdx.clamp(0, item.lines.length - 1);
    final entries = item.lines[safeLine].entries;
    if (chapterIdx < 0 || chapterIdx >= entries.length) return;
    final entry = entries[chapterIdx];
    if (!force && entry.imageUrls.isNotEmpty) {
      if (_loadingChapter || _chapterError != null) {
        setState(() {
          _loadingChapter = false;
          _chapterError = null;
        });
      }
      return;
    }
    if (item.remoteId == null || item.remoteId!.isEmpty) return;
    final source = widget.controller.findSourceById(item.sourceId);
    if (source == null || source.protocol == SourceProtocol.local) return;

    final token = ++_requestToken;
    setState(() {
      _loadingChapter = true;
      _chapterError = null;
    });
    try {
      final images = await widget.controller.mediaRuntime
          .loadMangaChapterImages(source, item: item, chapter: entry);
      if (!mounted || token != _requestToken) return;
      if (images.isEmpty) {
        setState(() {
          _loadingChapter = false;
          _chapterError = '该话未解析到漫画图页，可能是源站防盗链或需要登录。';
        });
        return;
      }
      widget.controller.cacheEntryContent(
        item.id,
        lineIndex: safeLine,
        entryIndex: chapterIdx,
        imageUrls: images,
      );
      setState(() {
        _loadingChapter = false;
        _chapterError = null;
      });
    } catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _loadingChapter = false;
        _chapterError = e.toString().replaceFirst('FormatException: ', '');
      });
    }
  }

  void _setChapter(MediaArchiveItem item, int idx) {
    final entries = _entriesFor(item);
    if (idx < 0 || idx >= entries.length) return;
    setState(() {
      _chapterIndex = idx;
      _currentPageIndex = 0;
      _chapterError = null;
    });
    widget.controller.updateProgress(item.id, entryIndex: idx);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    unawaited(_ensureChapterLoaded(item, _lineIndex, idx));
  }

  /// In-reader Manga source switcher (matching Novel 「换源」 & Video 「切换播放源」)
  void _openChangeMangaSourceSheet(MediaArchiveItem item) {
    final mangaSources = widget.controller.realOnlineSourcesFor(MediaMode.manga);
    if (mangaSources.isEmpty && item.alternateSources.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('尚未导入更多线上漫画源，可在「源库」添加 Venera / Legado 漫画源')),
      );
      return;
    }

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF20201E),
      builder: (sheetCtx) => _ChangeMangaSourceSheet(
        controller: widget.controller,
        item: item,
        sources: mangaSources,
        onSelected: (candidate) async {
          Navigator.pop(sheetCtx);
          final src = widget.controller.findSourceById(candidate.sourceId);
          if (src == null) return;
          setState(() {
            _loadingChapter = true;
            _chapterError = null;
          });
          try {
            final probe = item.copyWith(
              sourceId: candidate.sourceId,
              sourceLabel: candidate.sourceLabel,
              remoteId: candidate.remoteId,
              detailLoaded: false,
            );
            final detailed = await widget.controller.mediaRuntime.fetchDetail(
              src,
              probe,
            );
            final mergedAlts = [
              ...item.alternateSources,
              if (!item.alternateSources.any((c) => c.sourceId == candidate.sourceId))
                candidate,
            ];
            final updated = detailed.copyWith(alternateSources: mergedAlts);
            widget.controller.addImportedItem(updated);
            if (!mounted) return;
            final newEntries = updated.primaryEntries;
            final nextIdx = newEntries.isEmpty
                ? 0
                : _chapterIndex.clamp(0, newEntries.length - 1);
            setState(() {
              _lineIndex = 0;
              _chapterIndex = nextIdx;
              _currentPageIndex = 0;
              _loadingChapter = false;
            });
            unawaited(_ensureChapterLoaded(updated, 0, nextIdx, force: true));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('已切换漫画源至「${candidate.sourceLabel}」')),
            );
          } catch (e) {
            if (!mounted) return;
            setState(() {
              _loadingChapter = false;
              _chapterError =
                  '换源失败：${e.toString().replaceFirst('FormatException: ', '')}';
            });
          }
        },
      ),
    );
  }

  void _openTocSheet(
    MediaArchiveItem item,
    List<MediaEntry> entries,
    int safeIdx,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF20201E),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '话次目录 · ${item.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ArchiveDesign.serifTitle(
                        context,
                        size: 15,
                        color: ArchiveDesign.milk,
                      ),
                    ),
                  ),
                  ArchiveCode(
                    '${entries.length} EP',
                    color: ArchiveDesign.darkMuted,
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Colors.white12),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: entries.length,
                separatorBuilder: (_, _) =>
                    const Divider(height: 1, color: Colors.white10),
                itemBuilder: (context, i) => ListTile(
                  dense: true,
                  leading: ArchiveCode(
                    (i + 1).toString().padLeft(2, '0'),
                    color: i == safeIdx
                        ? ArchiveDesign.ink
                        : ArchiveDesign.darkMuted,
                    inverse: i == safeIdx,
                  ),
                  title: Text(
                    entries[i].title,
                    style: TextStyle(
                      color: ArchiveDesign.milk,
                      fontWeight: i == safeIdx
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(context);
                    _setChapter(item, i);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final item = widget.controller.findById(widget.itemId);
        if (item == null) {
          return const Scaffold(body: Center(child: Text('未找到漫画档案')));
        }
        final safeLineIdx = item.lines.isEmpty
            ? 0
            : _lineIndex.clamp(0, item.lines.length - 1);
        final entries = _entriesFor(item);
        final safeIdx = entries.isEmpty
            ? 0
            : _chapterIndex.clamp(0, entries.length - 1);
        final entry = entries.isEmpty
            ? const MediaEntry(id: 'empty', index: 0, title: '暂无话次')
            : entries[safeIdx];
        final pages = entry.imageUrls;

        return Scaffold(
          backgroundColor: const Color(0xFF141413),
          body: SafeArea(
            child: Stack(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _chromeVisible = !_chromeVisible),
                  child: _loadingChapter && pages.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 26,
                                height: 26,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: ArchiveDesign.milk,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                '正在从 ${item.sourceLabel} 解析漫画图页...',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        )
                      : _chapterError != null && pages.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _chapterError!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: ArchiveDesign.milk,
                                        side: const BorderSide(
                                          color: Colors.white30,
                                        ),
                                      ),
                                      onPressed: () => unawaited(
                                        _ensureChapterLoaded(
                                          item,
                                          safeLineIdx,
                                          safeIdx,
                                          force: true,
                                        ),
                                      ),
                                      icon: const Icon(
                                        CupertinoIcons.refresh,
                                        size: 15,
                                      ),
                                      label: const Text('重试加载'),
                                    ),
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: ArchiveDesign.milk,
                                        side: const BorderSide(
                                          color: Colors.white30,
                                        ),
                                      ),
                                      onPressed: () =>
                                          _openChangeMangaSourceSheet(item),
                                      icon: const Icon(
                                        CupertinoIcons.arrow_2_circlepath,
                                        size: 15,
                                      ),
                                      label: const Text('一键换源'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        )
                      : pages.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  '该章节暂无图片，导入 Venera JS 漫画源或本地 CBZ 文件后可阅读',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Colors.white70),
                                ),
                                if (item.remoteId != null) ...[
                                  const SizedBox(height: 12),
                                  OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: ArchiveDesign.milk,
                                      side: const BorderSide(
                                        color: Colors.white30,
                                      ),
                                    ),
                                    onPressed: () => unawaited(
                                      _ensureChapterLoaded(
                                        item,
                                        safeLineIdx,
                                        safeIdx,
                                        force: true,
                                      ),
                                    ),
                                    child: const Text('拉取本话图页'),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      : (_readingMode == _MangaReadingMode.waterfall
                            ? ListView.builder(
                                controller: _scrollController,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 64,
                                ),
                                itemCount: pages.length + 1,
                                itemBuilder: (context, index) {
                                  if (index == pages.length) {
                                    return _buildCrossChapterFooter(
                                      item,
                                      safeIdx,
                                      entries.length,
                                    );
                                  }
                                  return _MangaPageTile(
                                    key: ValueKey(pages[index]),
                                    controller: widget.controller,
                                    rawUrl: pages[index],
                                    pageNumber: index + 1,
                                    totalPages: pages.length,
                                    accent: item.accentColor,
                                    secondary: item.secondaryColor,
                                  );
                                },
                              )
                            : PageView.builder(
                                key: ValueKey(
                                  'manga-page-view-$safeLineIdx-$safeIdx',
                                ),
                                reverse:
                                    _readingMode == _MangaReadingMode.rtlPaged,
                                itemCount: pages.length,
                                onPageChanged: (i) =>
                                    setState(() => _currentPageIndex = i),
                                itemBuilder: (context, index) =>
                                    InteractiveViewer(
                                      minScale: 1.0,
                                      maxScale: 3.5,
                                      child: Center(
                                        child: _MangaPageTile(
                                          key: ValueKey(pages[index]),
                                          controller: widget.controller,
                                          rawUrl: pages[index],
                                          pageNumber: index + 1,
                                          totalPages: pages.length,
                                          accent: item.accentColor,
                                          secondary: item.secondaryColor,
                                        ),
                                      ),
                                    ),
                              )),
                ),

                // Venera-Next night dimmer overlay (does not change OS brightness)
                if (_nightDimmer > 0.01)
                  IgnorePointer(
                    child: ColoredBox(
                      color: Colors.black.withValues(
                        alpha: _nightDimmer * 0.65,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),

                // Top bar
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 200),
                  top: _chromeVisible ? 0 : -68,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 58,
                    color: const Color(0xFF141413).withValues(alpha: 0.90),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(
                            CupertinoIcons.back,
                            color: ArchiveDesign.milk,
                          ),
                        ),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${item.title} · ${entry.title}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: ArchiveDesign.milk,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              ArchiveCode(
                                '${item.sourceLabel} · ${_readingMode.label}',
                                color: ArchiveDesign.darkMuted,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '换源（切换其他漫画源）',
                          onPressed: () => _openChangeMangaSourceSheet(item),
                          icon: const Icon(
                            CupertinoIcons.arrow_2_circlepath,
                            color: ArchiveDesign.milk,
                            size: 18,
                          ),
                        ),
                        IconButton(
                          tooltip: '话次目录',
                          onPressed: entries.isEmpty
                              ? null
                              : () => _openTocSheet(item, entries, safeIdx),
                          icon: const Icon(
                            CupertinoIcons.list_bullet,
                            color: ArchiveDesign.milk,
                            size: 19,
                          ),
                        ),
                        IconButton(
                          tooltip: '阅读器设置',
                          onPressed: _openSettingsSheet,
                          icon: const Icon(
                            CupertinoIcons.slider_horizontal_3,
                            color: ArchiveDesign.milk,
                            size: 20,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Bottom chapter/page control strip
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 200),
                  bottom: _chromeVisible ? 14 : -76,
                  left: 16,
                  right: 16,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E1C).withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: '上一话',
                          onPressed: safeIdx > 0
                              ? () => _setChapter(item, safeIdx - 1)
                              : null,
                          icon: const Icon(
                            CupertinoIcons.chevron_left,
                            color: ArchiveDesign.milk,
                            size: 16,
                          ),
                        ),
                        Expanded(
                          child: GestureDetector(
                            onTap: entries.isEmpty
                                ? null
                                : () => _openTocSheet(item, entries, safeIdx),
                            child: Center(
                              child: ArchiveCode(
                                'EP.${(safeIdx + 1).toString().padLeft(2, '0')} / ${entries.length.toString().padLeft(2, '0')}  ·  P.${pages.isEmpty ? 0 : _currentPageIndex + 1}/${pages.length}',
                                color: ArchiveDesign.milk,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '下一话',
                          onPressed: safeIdx < entries.length - 1
                              ? () => _setChapter(item, safeIdx + 1)
                              : null,
                          icon: const Icon(
                            CupertinoIcons.chevron_right,
                            color: ArchiveDesign.milk,
                            size: 16,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildCrossChapterFooter(
    MediaArchiveItem item,
    int safeIdx,
    int totalChapters,
  ) {
    final hasNext = safeIdx < totalChapters - 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 48),
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: ArchiveDesign.milk,
          side: BorderSide(color: ArchiveDesign.milk.withValues(alpha: 0.3)),
          padding: const EdgeInsets.symmetric(vertical: 14),
        ),
        onPressed: hasNext ? () => _setChapter(item, safeIdx + 1) : null,
        icon: const Icon(CupertinoIcons.arrow_down_circle, size: 17),
        label: Text(hasNext ? '跨章无缝连读：继续下一话' : '已读至最新话'),
      ),
    );
  }

  void _openSettingsSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF20201E),
      builder: (context) => StatefulBuilder(
        builder: (context, setModalState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const ArchiveCode(
                  'VENERA READER / SETTINGS',
                  color: ArchiveDesign.darkMuted,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final m in _MangaReadingMode.values)
                      ChoiceChip(
                        label: Text(m.label),
                        selected: _readingMode == m,
                        onSelected: (_) {
                          setState(() => _readingMode = m);
                          setModalState(() {});
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    '拆分双页跨页图',
                    style: TextStyle(color: ArchiveDesign.milk, fontSize: 13.5),
                  ),
                  subtitle: const Text(
                    '纵向连续模式自动将宽幅跨页拆成上下两页',
                    style: TextStyle(
                      color: ArchiveDesign.darkMuted,
                      fontSize: 11.5,
                    ),
                  ),
                  value: _splitDoublePages,
                  onChanged: (v) {
                    setState(() => _splitDoublePages = v);
                    setModalState(() {});
                  },
                ),
                Row(
                  children: [
                    const Text(
                      '夜间调光',
                      style: TextStyle(
                        color: ArchiveDesign.milk,
                        fontSize: 13,
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: _nightDimmer,
                        onChanged: (v) {
                          setState(() => _nightDimmer = v);
                          setModalState(() {});
                        },
                      ),
                    ),
                    ArchiveCode(
                      '${(_nightDimmer * 100).round()}%',
                      color: ArchiveDesign.darkMuted,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MangaPageTile extends StatefulWidget {
  const _MangaPageTile({
    super.key,
    required this.controller,
    required this.rawUrl,
    required this.pageNumber,
    required this.totalPages,
    required this.accent,
    required this.secondary,
  });

  final AppController controller;
  final String rawUrl;
  final int pageNumber;
  final int totalPages;
  final Color accent;
  final Color secondary;

  @override
  State<_MangaPageTile> createState() => _MangaPageTileState();
}

class _MangaPageTileState extends State<_MangaPageTile> {
  String? _resolvedUrl;
  bool _resolving = false;
  String? _resolveError;
  int _mirrorIdx = 0;
  int _retryNonce = 0;

  @override
  void initState() {
    super.initState();
    _initSource();
  }

  @override
  void didUpdateWidget(covariant _MangaPageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rawUrl != widget.rawUrl) {
      _resolvedUrl = null;
      _resolving = false;
      _resolveError = null;
      _mirrorIdx = 0;
      _retryNonce = 0;
      _initSource();
    }
  }

  void _initSource() {
    if (!widget.rawUrl.startsWith('venera-page://')) {
      _resolvedUrl = widget.rawUrl;
      return;
    }
    final cached = RemoteImageHeaders.resolvedVeneraPage(widget.rawUrl);
    if (cached != null) {
      _resolvedUrl = cached;
      return;
    }
    unawaited(_resolveLazyVeneraPage());
  }

  Future<void> _resolveLazyVeneraPage() async {
    final uri = Uri.tryParse(widget.rawUrl);
    if (uri == null) {
      if (mounted) setState(() => _resolveError = '无效图片令牌');
      return;
    }
    final srcId = uri.queryParameters['src'] ?? '';
    final comicId = uri.queryParameters['comic'] ?? '';
    final epId = uri.queryParameters['ep'] ?? '';
    final raw = uri.queryParameters['raw'] ?? '';
    final source = widget.controller.findSourceById(srcId);
    if (source == null || raw.isEmpty) {
      if (mounted) setState(() => _resolveError = '漫画源不存在');
      return;
    }
    setState(() {
      _resolving = true;
      _resolveError = null;
      _mirrorIdx = 0;
    });
    try {
      final result = await widget.controller.mediaRuntime
          .resolveVeneraPageImage(
            source,
            token: widget.rawUrl,
            comicId: comicId,
            epId: epId,
            rawUrl: raw,
          );
      if (!mounted) return;
      setState(() {
        _resolvedUrl = result;
        _resolving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _resolving = false;
        _resolveError = e.toString().replaceFirst('FormatException: ', '');
      });
    }
  }

  Widget _buildLoader() {
    return SizedBox(
      height: 360,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: ArchiveDesign.milk,
              ),
            ),
            const SizedBox(height: 10),
            ArchiveCode(
              'P.${widget.pageNumber.toString().padLeft(2, '0')} / ${widget.totalPages.toString().padLeft(2, '0')}',
              color: ArchiveDesign.darkMuted,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(String label) {
    return SizedBox(
      height: 220,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 12.5),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: ArchiveDesign.milk,
                side: const BorderSide(color: Colors.white24),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
              ),
              onPressed: () {
                if (widget.rawUrl.startsWith('venera-page://')) {
                  unawaited(_resolveLazyVeneraPage());
                } else {
                  setState(() {
                    _mirrorIdx = 0;
                    _retryNonce++;
                  });
                }
              },
              icon: const Icon(CupertinoIcons.refresh, size: 14),
              label: const Text('重试本页', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_resolving) return _buildLoader();
    if (_resolveError != null) {
      return _buildError('第 ${widget.pageNumber} 页解析失败：$_resolveError');
    }

    final effectiveUrl = _resolvedUrl ?? widget.rawUrl;
    final dataBytes = RemoteImageHeaders.decodeDataImageUri(effectiveUrl);
    if (dataBytes != null) {
      return Image.memory(
        dataBytes,
        fit: BoxFit.fitWidth,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _buildError('第 ${widget.pageNumber} 页解码失败'),
      );
    }

    if (effectiveUrl.startsWith('http://') ||
        effectiveUrl.startsWith('https://') ||
        effectiveUrl.startsWith('/')) {
      final candidates = RemoteImageHeaders.candidateUrlsFor(effectiveUrl);
      final safeMirror = _mirrorIdx.clamp(0, candidates.length - 1);
      final activeUrl = candidates[safeMirror];
      return Image.network(
        activeUrl,
        key: ValueKey('$activeUrl#$_retryNonce'),
        headers: RemoteImageHeaders.headersFor(activeUrl),
        fit: BoxFit.fitWidth,
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : _buildLoader(),
        errorBuilder: (_, _, _) {
          if (safeMirror + 1 < candidates.length) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _mirrorIdx == safeMirror) {
                setState(() => _mirrorIdx = safeMirror + 1);
              }
            });
            return _buildLoader();
          }
          return _buildError('第 ${widget.pageNumber} 页加载失败');
        },
      );
    }

    // Crisp monochrome archival manga storyboard plate for offline sample items
    final parts = effectiveUrl.split('/');
    final header = parts.length >= 5 ? parts[4] : '分镜 ${widget.pageNumber}';
    final caption = parts.length >= 6 ? parts[5] : effectiveUrl;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ArchiveDesign.milk,
        border: Border.all(color: Colors.black87, width: 1.5),
      ),
      child: AspectRatio(
        aspectRatio: 0.72,
        child: Column(
          children: [
            Row(
              children: [
                ArchiveCode(
                  'PANEL ${widget.pageNumber.toString().padLeft(2, '0')} / ${widget.totalPages.toString().padLeft(2, '0')}',
                  color: ArchiveDesign.ink,
                ),
                const Spacer(),
                ArchiveCode(header, color: ArchiveDesign.muted),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              flex: 5,
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [widget.accent, widget.secondary],
                  ),
                  border: Border.all(color: ArchiveDesign.ink, width: 1.4),
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(18),
                child: Text(
                  caption,
                  textAlign: TextAlign.center,
                  style: ArchiveDesign.serifTitle(
                    context,
                    size: 18,
                    color: ArchiveDesign.milk,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              flex: 3,
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: ArchiveDesign.background,
                        border: Border.all(color: ArchiveDesign.ink, width: 1.2),
                      ),
                      alignment: Alignment.center,
                      child: const ArchiveCode(
                        'SCREEN TONE / A',
                        color: ArchiveDesign.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: ArchiveDesign.spinePaper,
                        border: Border.all(color: ArchiveDesign.ink, width: 1.2),
                      ),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        '「示范分镜 · 支持导入 Venera JS 源与本地 CBZ」',
                        textAlign: TextAlign.center,
                        style: ArchiveDesign.serifTitle(
                          context,
                          size: 11.5,
                          color: ArchiveDesign.ink,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChangeMangaSourceSheet extends StatefulWidget {
  const _ChangeMangaSourceSheet({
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
  State<_ChangeMangaSourceSheet> createState() =>
      _ChangeMangaSourceSheetState();
}

class _ChangeMangaSourceSheetState extends State<_ChangeMangaSourceSheet> {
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
          mode: MediaMode.manga,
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
                    '切换漫画源 · ${widget.item.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ArchiveDesign.serifTitle(
                      context,
                      size: 15.5,
                      color: ArchiveDesign.milk,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ArchiveCode('${_hits.length} 命中', color: ArchiveDesign.darkMuted),
              ],
            ),
            const SizedBox(height: 10),
            if (_loading) ...[
              const LinearProgressIndicator(minHeight: 2),
              const SizedBox(height: 10),
            ],
            if (!_loading && _hits.isEmpty)
              const Text(
                '未在其他已启用漫画源中匹配到同名漫画。',
                style: TextStyle(fontSize: 12.5, color: Colors.white70),
              )
            else if (_hits.isNotEmpty)
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _hits.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: Colors.white12),
                  itemBuilder: (context, i) {
                    final hit = _hits[i];
                    final isCurrent = hit.sourceId == widget.item.sourceId;
                    return ListTile(
                      dense: true,
                      title: Text(
                        hit.sourceLabel,
                        style: const TextStyle(color: ArchiveDesign.milk),
                      ),
                      subtitle: Text(
                        hit.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.white60,
                        ),
                      ),
                      trailing: isCurrent
                          ? const ArchiveCode(
                              '当前源',
                              color: ArchiveDesign.ink,
                              inverse: true,
                            )
                          : const Icon(
                              CupertinoIcons.chevron_right,
                              size: 14,
                              color: Colors.white60,
                            ),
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
