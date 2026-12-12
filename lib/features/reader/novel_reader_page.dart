import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/archive_item.dart';
import '../../core/models/media_mode.dart';
import '../../core/models/source_models.dart';
import '../../core/reader/novel_tts_service.dart';
import '../../core/reader/text_processing_service.dart';
import '../../core/sources/remote_image_headers.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';
import '../../core/theme/archive_motion.dart';
import '../../widgets/glass_dock.dart';
import '../../widgets/liquid_glass_ui.dart';

/// Matches original P5UEDGK/Wenku8_Flutter paper presets (`reader_preferences.dart`).
enum _ReaderPaper {
  milk('奶白', Color(0xFFF6F5EF), Color(0xFF30352F)),
  parchment('羊皮纸', Color(0xFFEDE2CA), Color(0xFF30352F)),
  sage('浅苔', Color(0xFFE4EBDD), Color(0xFF30352F)),
  warmPaper('暖白档案', Color(0xFFF4F3EF), Color(0xFF1D1C1A)),
  night('夜读', Color(0xFF191919), Color(0xFFF2F2F2));

  const _ReaderPaper(this.label, this.bg, this.ink);
  final String label;
  final Color bg;
  final Color ink;
}

enum _NovelReadMode {
  scroll('上下滚动'),
  paged('横排翻页');

  const _NovelReadMode(this.label);
  final String label;
}

class _ReaderPageSlice {
  const _ReaderPageSlice({
    required this.blocks,
    this.showHeader = false,
  });

  final List<String> blocks;
  final bool showHeader;
}

/// Wenku8 + AzukiReader + 笔书阁 inspired archival Novel Reader:
/// - Clean serif typography, paper presets, font size / line height / margins
/// - Inline Wenku8 `<!--image-->url<!--image-->` illustration renderer
/// - In-reader Book Source Switching (笔书阁 `ChangeBookSourceActivity` style)
/// - Replace / Purification rules + Simplified/Traditional script toggle (轻小说文库 OpenCC)
/// - In-chapter text find (`reader_find.dart`) + Batch pre-cache next 10 chapters
/// - Volume/Chapter TOC sheet, Bookmark/Excerpt capture (Markdown export), TTS bar
class NovelReaderPage extends StatefulWidget {
  const NovelReaderPage({
    super.key,
    required this.controller,
    required this.itemId,
    this.initialChapterIndex = 0,
  });

  final AppController controller;
  final String itemId;
  final int initialChapterIndex;

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage>
    with SingleTickerProviderStateMixin {
  static const _prefsKey = 'omni_archive_novel_reader_prefs_v1';
  static const List<String> _bodyFontFallback = [
    'PingFang SC',
    'Hiragino Sans GB',
    'Noto Sans CJK SC',
    'Roboto',
    'sans-serif',
  ];

  late int _chapterIndex;
  bool _chromeVisible = true;
  late final AnimationController _chromeController;
  final GlobalKey<SelectionAreaState> _selectionAreaKey =
      GlobalKey<SelectionAreaState>();
  bool _hasTextSelection = false;
  bool _scrollGesture = false;
  double _edgeDrag = 0;
  bool _boundaryQueued = false;
  late final NovelTtsService _tts;
  bool _pendingTtsAutoStart = false;
  double _fontSize = 19.0;
  double _lineHeight = 1.72;
  double _horizontalPadding = 26.0;
  double _paragraphGap = 12.0;
  bool _paragraphIndent = true;
  bool _tapPagingInScroll = false;
  _ReaderPaper _paper = _ReaderPaper.milk;
  _NovelReadMode _readMode = _NovelReadMode.scroll;
  final ScrollController _scrollController = ScrollController();
  PageController? _pageController;
  int _currentPageIndex = 0;

  // Cached pagination slices for `横排翻页` mode
  String _lastPaginationKey = '';
  List<_ReaderPageSlice> _cachedPages = const [];

  // Remote chapter loading & pre-cache
  bool _loadingChapter = false;
  String? _chapterError;
  int _requestToken = 0;
  bool _precaching = false;
  int _precachedDone = 0;
  int _precachedTotal = 0;

  // In-chapter find (`reader_find.dart`)
  bool _findVisible = false;
  final TextEditingController _findCtrl = TextEditingController();
  String _findQuery = '';

  @override
  void initState() {
    super.initState();
    _chapterIndex = widget.initialChapterIndex;
    _chromeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: ArchiveMotion.exit,
      value: 1,
    );
    _pageController = PageController();
    _tts = NovelTtsService()
      ..onChapterFinished = _handleTtsChapterFinished;
    unawaited(_loadReaderPrefs());
    unawaited(
      Future<void>.microtask(() {
        if (!mounted) return;
        final item = widget.controller.findById(widget.itemId);
        if (item != null) {
          unawaited(_ensureChapterLoaded(item, _chapterIndex));
        }
      }),
    );
  }

  List<String> _paragraphsForEntry(MediaEntry entry) {
    final processed = widget.controller.textProcessor.processChapterText(
      entry.contentText ?? '',
    );
    return processed
        .split('\n\n')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
  }

  Future<void> _startOrToggleTts(MediaArchiveItem item) async {
    if (_tts.isPlaying) {
      await _tts.pause();
      return;
    }
    if (_tts.isPaused && _tts.totalSegments > 0) {
      await _tts.resume();
      return;
    }
    final entries = item.primaryEntries;
    if (entries.isEmpty) return;
    final safeIdx = _chapterIndex.clamp(0, entries.length - 1);
    await _ensureChapterLoaded(item, safeIdx);
    if (!mounted) return;
    final refreshed = widget.controller.findById(widget.itemId) ?? item;
    final refreshedEntries = refreshed.primaryEntries;
    if (safeIdx >= refreshedEntries.length) return;
    final entry = refreshedEntries[safeIdx];
    final paragraphs = _paragraphsForEntry(entry);
    final title = widget.controller.textProcessor.processChapterText(entry.title);
    await _tts.startChapter(paragraphs: paragraphs, chapterTitle: title);
  }

  void _handleTtsChapterFinished() {
    if (!mounted) return;
    final item = widget.controller.findById(widget.itemId);
    if (item == null) return;
    final entries = item.primaryEntries;
    if (_chapterIndex + 1 < entries.length) {
      _pendingTtsAutoStart = true;
      _jumpToChapter(item, _chapterIndex + 1);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已朗读至全书最后一章')),
      );
    }
  }

  Future<void> _loadReaderPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty || !mounted) return;
      final m = jsonDecode(raw);
      if (m is! Map) return;
      setState(() {
        final paperName = m['paper']?.toString();
        if (paperName != null) {
          _paper = _ReaderPaper.values.firstWhere(
            (p) => p.name == paperName,
            orElse: () => _ReaderPaper.milk,
          );
        }
        final modeName = m['mode']?.toString();
        if (modeName != null) {
          _readMode = _NovelReadMode.values.firstWhere(
            (rm) => rm.name == modeName,
            orElse: () => _NovelReadMode.scroll,
          );
        }
        _fontSize = ((m['fontSize'] as num?)?.toDouble() ?? 19.0).clamp(14, 26);
        _lineHeight = ((m['lineHeight'] as num?)?.toDouble() ?? 1.72).clamp(
          1.4,
          2.3,
        );
        _horizontalPadding = ((m['pad'] as num?)?.toDouble() ?? 26.0).clamp(
          12,
          44,
        );
        _paragraphGap = ((m['paraGap'] as num?)?.toDouble() ?? 12.0).clamp(
          4,
          28,
        );
        _paragraphIndent = m['indent'] as bool? ?? true;
        _tapPagingInScroll = m['tapScroll'] as bool? ?? false;
      });
    } catch (_) {}
  }

  Future<void> _saveReaderPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode({
          'paper': _paper.name,
          'mode': _readMode.name,
          'fontSize': _fontSize,
          'lineHeight': _lineHeight,
          'pad': _horizontalPadding,
          'paraGap': _paragraphGap,
          'indent': _paragraphIndent,
          'tapScroll': _tapPagingInScroll,
        }),
      );
    } catch (_) {}
  }

  void _setChromeVisible(bool visible) {
    if (_chromeVisible == visible) return;
    setState(() => _chromeVisible = visible);
    final reduceMotion =
        widget.controller.performance.reduceMotion ||
        MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _chromeController.value = visible ? 1 : 0;
    } else if (visible) {
      unawaited(_chromeController.forward());
    } else {
      unawaited(_chromeController.reverse());
    }
  }

  void _clearSelection() {
    _selectionAreaKey.currentState?.selectableRegion.clearSelection();
    _hasTextSelection = false;
  }

  @override
  void dispose() {
    _chromeController.dispose();
    _tts.dispose();
    _scrollController.dispose();
    _pageController?.dispose();
    _findCtrl.dispose();
    super.dispose();
  }

  Future<void> _ensureChapterLoaded(
    MediaArchiveItem item,
    int index, {
    bool force = false,
  }) async {
    final entries = item.primaryEntries;
    if (index < 0 || index >= entries.length) return;
    final entry = entries[index];
    if (!force && (entry.contentText ?? '').trim().isNotEmpty) {
      if (_loadingChapter || _chapterError != null) {
        setState(() {
          _loadingChapter = false;
          _chapterError = null;
        });
      }
      if (_pendingTtsAutoStart && index == _chapterIndex) {
        _pendingTtsAutoStart = false;
        final paragraphs = _paragraphsForEntry(entry);
        final title = widget.controller.textProcessor.processChapterText(
          entry.title,
        );
        unawaited(_tts.startChapter(paragraphs: paragraphs, chapterTitle: title));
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
      final text = await widget.controller.mediaRuntime.loadNovelChapterContent(
        source,
        item: item,
        chapter: entry,
      );
      if (!mounted || token != _requestToken) return;
      if (text.trim().isEmpty) {
        setState(() {
          _loadingChapter = false;
          _chapterError = '该章节未解析到正文内容，可点击「换源」切换其他书源或重试。';
        });
        return;
      }
      widget.controller.cacheEntryContent(
        item.id,
        entryIndex: index,
        contentText: text,
      );
      setState(() {
        _loadingChapter = false;
        _chapterError = null;
      });
      if (_pendingTtsAutoStart && index == _chapterIndex) {
        _pendingTtsAutoStart = false;
        final refreshed = widget.controller.findById(widget.itemId) ?? item;
        if (index < refreshed.primaryEntries.length) {
          final loadedEntry = refreshed.primaryEntries[index];
          final paragraphs = _paragraphsForEntry(loadedEntry);
          final title = widget.controller.textProcessor.processChapterText(
            loadedEntry.title,
          );
          unawaited(
            _tts.startChapter(paragraphs: paragraphs, chapterTitle: title),
          );
        }
      }
    } catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _loadingChapter = false;
        _chapterError = e.toString().replaceFirst('FormatException: ', '');
      });
    }
  }

  Future<void> _precacheUpcoming(MediaArchiveItem item, int fromIndex) async {
    if (_precaching || item.remoteId == null) return;
    final source = widget.controller.findSourceById(item.sourceId);
    if (source == null || source.protocol == SourceProtocol.local) return;

    final entries = item.primaryEntries;
    final targets = <int>[];
    for (var i = fromIndex + 1; i < entries.length && targets.length < 20; i++) {
      if ((entries[i].contentText ?? '').trim().isEmpty) {
        targets.add(i);
      }
    }
    if (targets.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('后续 20 章已全部在缓存中')),
        );
      }
      return;
    }

    setState(() {
      _precaching = true;
      _precachedDone = 0;
      _precachedTotal = targets.length;
    });

    try {
      for (final idx in targets) {
        if (!mounted) break;
        try {
          final text = await widget.controller.mediaRuntime
              .loadNovelChapterContent(
                source,
                item: item,
                chapter: entries[idx],
              );
          if (text.trim().isNotEmpty) {
            widget.controller.cacheEntryContent(
              item.id,
              entryIndex: idx,
              contentText: text,
            );
          }
        } catch (_) {
          // Continue caching remaining chapters even if one fails.
        }
        if (mounted) {
          setState(() => _precachedDone++);
        }
      }
    } finally {
      if (mounted) {
        setState(() => _precaching = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已离线预缓存 $_precachedDone/$_precachedTotal 章')),
        );
      }
    }
  }

  void _jumpToChapter(
    MediaArchiveItem item,
    int nextIndex, {
    bool startAtLastPage = false,
  }) {
    final entries = item.primaryEntries;
    if (nextIndex < 0 || nextIndex >= entries.length) return;
    final resumeTts = _tts.isPlaying || _pendingTtsAutoStart;
    if (_tts.isActive) {
      unawaited(_tts.stop());
    }
    _pendingTtsAutoStart = resumeTts;
    setState(() {
      _chapterIndex = nextIndex;
      _chapterError = null;
      _currentPageIndex = 0;
      _lastPaginationKey = '';
    });
    widget.controller.updateProgress(item.id, entryIndex: nextIndex);
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    if (_pageController?.hasClients == true) {
      _pageController!.jumpToPage(0);
    }
    unawaited(_ensureChapterLoaded(item, nextIndex));
    if (startAtLastPage && _readMode == _NovelReadMode.paged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _cachedPages.isEmpty) return;
        final last = _cachedPages.length - 1;
        if (_pageController?.hasClients == true) {
          _pageController!.jumpToPage(last);
        }
        setState(() => _currentPageIndex = last);
      });
    }
  }

  List<_ReaderPageSlice> _computePages({
    required BuildContext context,
    required String cacheKey,
    required List<String> paragraphs,
    required double maxWidth,
    required double maxHeight,
  }) {
    if (_lastPaginationKey == cacheKey && _cachedPages.isNotEmpty) {
      return _cachedPages;
    }
    final textStyle = TextStyle(
      fontFamilyFallback: _bodyFontFallback,
      fontSize: _fontSize,
      height: _lineHeight,
      color: _paper.ink,
    );
    final scaler = MediaQuery.textScalerOf(context);
    final pages = <_ReaderPageSlice>[];
    var currentBlocks = <String>[];
    // Reserve top space on page 0 for chapter heading
    var isFirstPage = true;
    var usedHeight = 92.0;
    final paraGap = _paragraphGap;

    void flushPage() {
      if (currentBlocks.isNotEmpty || isFirstPage) {
        pages.add(
          _ReaderPageSlice(
            blocks: List<String>.unmodifiable(currentBlocks),
            showHeader: isFirstPage,
          ),
        );
        currentBlocks = <String>[];
        isFirstPage = false;
        usedHeight = 0;
      }
    }

    for (final rawBlock in paragraphs) {
      if (rawBlock.startsWith('<!--image-->') &&
          rawBlock.endsWith('<!--image-->')) {
        if (currentBlocks.isNotEmpty) flushPage();
        pages.add(_ReaderPageSlice(blocks: [rawBlock], showHeader: isFirstPage));
        isFirstPage = false;
        usedHeight = 0;
        continue;
      }
      var remaining = (_paragraphIndent && !rawBlock.startsWith('\u3000'))
          ? '\u3000\u3000$rawBlock'
          : rawBlock;

      while (remaining.isNotEmpty) {
        final available = (maxHeight - usedHeight).clamp(0.0, maxHeight);
        final painter = TextPainter(
          text: TextSpan(text: remaining, style: textStyle),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
        )..layout(maxWidth: maxWidth);

        if (painter.height + paraGap <= available) {
          currentBlocks.add(remaining);
          usedHeight += painter.height + paraGap;
          painter.dispose();
          break;
        }

        // Split paragraph cleanly along line metrics
        final metrics = painter.computeLineMetrics();
        if (metrics.isEmpty) {
          painter.dispose();
          break;
        }
        var fitHeight = 0.0;
        var fitLines = 0;
        for (final lm in metrics) {
          if (fitHeight + lm.height <= available) {
            fitHeight += lm.height;
            fitLines++;
          } else {
            break;
          }
        }
        if (fitLines == 0) {
          painter.dispose();
          if (currentBlocks.isNotEmpty || isFirstPage) {
            flushPage();
            continue;
          }
          // Even an empty page couldn't fit 1 line -> put at least 1 chunk
          currentBlocks.add(remaining);
          flushPage();
          break;
        }
        final pos = painter.getPositionForOffset(
          Offset(maxWidth, fitHeight - 2),
        );
        painter.dispose();
        final splitAt = pos.offset.clamp(1, remaining.length);
        currentBlocks.add(remaining.substring(0, splitAt).trimRight());
        remaining = remaining.substring(splitAt).trimLeft();
        flushPage();
      }
    }
    if (currentBlocks.isNotEmpty || pages.isEmpty) {
      pages.add(
        _ReaderPageSlice(
          blocks: List<String>.unmodifiable(currentBlocks),
          showHeader: isFirstPage,
        ),
      );
    }

    _lastPaginationKey = cacheKey;
    _cachedPages = pages;
    return pages;
  }

  void _handleReaderTap(
    TapUpDetails details, {
    required double width,
    required MediaArchiveItem item,
    required int safeIdx,
    required int pageCount,
  }) {
    // 1. If user has highlighted text via long-press SelectionArea, a tap clears it first.
    if (_hasTextSelection) {
      _clearSelection();
      return;
    }

    // 2. When chrome controls are open, tapping anywhere on the reading surface
    // (including left/right edges) smoothly dismisses chrome instead of turning pages.
    if (_chromeVisible) {
      _setChromeVisible(false);
      return;
    }

    final x = details.localPosition.dx;
    final leftZone = x < width * 0.28;
    final rightZone = x > width * 0.72;

    if (_readMode == _NovelReadMode.paged) {
      if (leftZone) {
        if (_currentPageIndex > 0) {
          unawaited(
            _pageController?.animateToPage(
              _currentPageIndex - 1,
              duration: const Duration(milliseconds: 240),
              curve: ArchiveMotion.ease,
            ),
          );
        } else if (safeIdx > 0) {
          _jumpToChapter(item, safeIdx - 1, startAtLastPage: true);
        }
        return;
      }
      if (rightZone) {
        if (_currentPageIndex + 1 < pageCount) {
          unawaited(
            _pageController?.animateToPage(
              _currentPageIndex + 1,
              duration: const Duration(milliseconds: 240),
              curve: ArchiveMotion.ease,
            ),
          );
        } else if (safeIdx + 1 < item.primaryEntries.length) {
          _jumpToChapter(item, safeIdx + 1);
        }
        return;
      }
    } else if (_tapPagingInScroll && (leftZone || rightZone)) {
      if (_scrollController.hasClients) {
        final vh = MediaQuery.sizeOf(context).height * 0.78;
        final delta = rightZone ? vh : -vh;
        final pos = _scrollController.position;
        if (rightZone &&
            pos.extentAfter <= 1 &&
            safeIdx + 1 < item.primaryEntries.length) {
          _jumpToChapter(item, safeIdx + 1);
          return;
        }
        if (leftZone && pos.pixels <= 1 && safeIdx > 0) {
          _jumpToChapter(item, safeIdx - 1);
          return;
        }
        final target = (_scrollController.offset + delta).clamp(
          0.0,
          pos.maxScrollExtent,
        );
        unawaited(
          _scrollController.animateTo(
            target,
            duration: const Duration(milliseconds: 220),
            curve: ArchiveMotion.ease,
          ),
        );
      }
      return;
    }

    // Default scroll mode (or center zone in paged mode): immediately reveal chrome!
    _setChromeVisible(true);
  }

  void _continueChapterFromEdge(MediaArchiveItem item, int safeIdx, int delta) {
    if (_boundaryQueued || _loadingChapter) return;
    final target = safeIdx + delta;
    if (target < 0 || target >= item.primaryEntries.length) return;
    _boundaryQueued = true;
    _scrollGesture = false;
    _edgeDrag = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _boundaryQueued = false;
      if (!mounted) return;
      _jumpToChapter(item, target);
    });
  }

  /// In-reader book source switcher (笔书阁 `ChangeBookSourceActivity` style)
  void _openChangeBookSourceSheet(MediaArchiveItem item) {
    final novelSources = widget.controller.realOnlineSourcesFor(MediaMode.novel);
    if (novelSources.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('尚未导入更多线上小说源，可在「源库」添加 Legado / 文库源')),
      );
      return;
    }

    final perf = widget.controller.performance;
    final isNight = _paper == _ReaderPaper.night;
    unawaited(
      showJellySheet<void>(
        context: context,
        reduceMotion: perf.reduceMotion,
        blurEnabled: perf.glassBlur,
        tintColor: isNight ? ArchiveDesign.darkSurface : _paper.bg,
        maxHeightFactor: 0.72,
        builder: (sheetCtx) => Theme(
          data: _paperTheme(context),
          child: _ChangeBookSourceSheet(
            controller: widget.controller,
            item: item,
            sources: novelSources,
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
                final detailed = await widget.controller.mediaRuntime
                    .fetchDetail(src, probe);
                final mergedAlts = [
                  ...item.alternateSources,
                  if (!item.alternateSources.any(
                    (c) => c.sourceId == candidate.sourceId,
                  ))
                    candidate,
                ];
                final updated = detailed.copyWith(
                  alternateSources: mergedAlts,
                );
                widget.controller.addImportedItem(updated);
                if (!mounted) return;
                final newLen = updated.primaryEntries.length;
                final nextIdx = newLen == 0
                    ? 0
                    : _chapterIndex.clamp(0, newLen - 1);
                setState(() {
                  _chapterIndex = nextIdx;
                  _loadingChapter = false;
                });
                unawaited(_ensureChapterLoaded(updated, nextIdx, force: true));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('已切换书源至「${candidate.sourceLabel}」'),
                  ),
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
        ),
      ),
    );
  }

  Future<void> _saveBookmark(MediaArchiveItem item, MediaEntry entry) async {
    final processed = widget.controller.textProcessor.processChapterText(
      entry.contentText ?? '',
    );
    final raw = processed.trim();
    final firstParagraph = raw.split('\n\n').firstWhere(
      (p) => p.trim().isNotEmpty && !p.startsWith('<!--image-->'),
      orElse: () => entry.title,
    );
    await widget.controller.addBookmark(
      item: item,
      entryTitle: entry.title,
      excerpt: firstParagraph,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已保存书签与首段摘录（可在设置页导出 Markdown）')),
    );
  }

  void _openTocSheet(MediaArchiveItem item) {
    final entries = item.primaryEntries;
    final perf = widget.controller.performance;
    unawaited(
      showJellySheet<void>(
        context: context,
        reduceMotion: perf.reduceMotion,
        blurEnabled: perf.glassBlur,
        tintColor: _paper == _ReaderPaper.night
            ? ArchiveDesign.darkSurface
            : _paper.bg,
        maxHeightFactor: 0.76,
        builder: (sheetCtx) => Theme(
          data: _paperTheme(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 14, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '目录 · ${item.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ArchiveDesign.serifTitle(
                          context,
                          size: 16,
                          color: _paper.ink,
                        ),
                      ),
                    ),
                    if (item.remoteId != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: LiquidGlassPill(
                          label: _precaching
                              ? '缓存 $_precachedDone/$_precachedTotal'
                              : '缓存后20章',
                          selected: false,
                          fontSize: 11.5,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          onTap: () {
                            if (_precaching) return;
                            Navigator.pop(sheetCtx);
                            unawaited(_precacheUpcoming(item, _chapterIndex));
                          },
                        ),
                      ),
                    ArchiveCode(
                      '${entries.length} CH',
                      color: _paper.ink.withValues(alpha: 0.56),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: _paper.ink.withValues(alpha: 0.08),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => Divider(
                    height: 1,
                    indent: 20,
                    endIndent: 20,
                    color: _paper.ink.withValues(alpha: 0.07),
                  ),
                  itemBuilder: (context, i) {
                    final cached =
                        (entries[i].contentText ?? '').trim().isNotEmpty;
                    final active = i == _chapterIndex;
                    return JellyTapSurface(
                      onTap: () {
                        Navigator.pop(sheetCtx);
                        _jumpToChapter(item, i);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 13,
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 34,
                              child: Text(
                                (i + 1).toString().padLeft(2, '0'),
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11.5,
                                  fontWeight: active
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: active
                                      ? _paper.ink
                                      : _paper.ink.withValues(alpha: 0.42),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    entries[i].title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: active
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: _paper.ink,
                                    ),
                                  ),
                                  if (entries[i].volumeTitle.isNotEmpty)
                                    Text(
                                      entries[i].volumeTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: _paper.ink.withValues(
                                          alpha: 0.5,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (cached)
                              Text(
                                '已缓存',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: _paper.ink.withValues(alpha: 0.45),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  ThemeData _paperTheme(BuildContext context) {
    final base = Theme.of(context);
    final isNight = _paper == _ReaderPaper.night;
    final brightness = isNight ? Brightness.dark : Brightness.light;
    final scheme = ColorScheme.fromSeed(
      seedColor: _paper.ink,
      brightness: brightness,
      surface: _paper.bg,
      onSurface: _paper.ink,
      primary: _paper.ink,
      onPrimary: _paper.bg,
    ).copyWith(
      surface: _paper.bg,
      onSurface: _paper.ink,
      onSurfaceVariant: _paper.ink.withValues(alpha: 0.64),
      outline: _paper.ink.withValues(alpha: 0.3),
      outlineVariant: _paper.ink.withValues(alpha: 0.14),
    );
    return base.copyWith(
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: _paper.bg,
      dividerColor: _paper.ink.withValues(alpha: 0.12),
    );
  }

  /// Authentic Wenku8_Flutter `showJellySheet` reader tools panel:
  /// - Slides up from bottom with drag-to-dismiss & live transparent slider preview
  /// - 4 segmented tabs: `排版` | `操作` | `书签` | `听书`
  Future<void> _openTypographySheet(
    MediaArchiveItem item,
    MediaEntry entry,
  ) async {
    final processor = widget.controller.textProcessor;
    final perf = widget.controller.performance;
    final previewing = ValueNotifier<bool>(false);
    var activeTab = 0;

    try {
      await showJellySheet<void>(
        context: context,
        reduceMotion: perf.reduceMotion,
        blurEnabled: perf.glassBlur,
        opacity: 0.80,
        tintColor: _paper == _ReaderPaper.night
            ? ArchiveDesign.darkSurface
            : _paper.bg,
        maxHeightFactor: 0.84,
        previewing: previewing,
        builder: (dialogCtx) => StatefulBuilder(
          builder: (context, setModalState) => ListenableBuilder(
            listenable: Listenable.merge([
              processor,
              widget.controller,
              _tts,
              previewing,
            ]),
            builder: (context, _) {
              final pTheme = _paperTheme(context);
              final mutedInk = _paper.ink.withValues(alpha: 0.58);
              final isPreview = previewing.value;

              return Theme(
                data: pTheme,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Header: `阅读设置` + close button (hidden during live preview)
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 140),
                      opacity: isPreview ? 0.0 : 1.0,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(22, 8, 14, 12),
                        child: Row(
                          children: [
                            Text(
                              '阅读设置',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.3,
                                color: _paper.ink,
                              ),
                            ),
                            const Spacer(),
                            JellyTapSurface(
                              pressedScale: 0.92,
                              borderRadius: 16,
                              onTap: () => Navigator.pop(dialogCtx),
                              child: Container(
                                width: 32,
                                height: 32,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _paper.ink.withValues(alpha: 0.06),
                                ),
                                child: Icon(
                                  CupertinoIcons.xmark,
                                  size: 15,
                                  color: _paper.ink.withValues(alpha: 0.72),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // 4-tab Wenku8 segmented bar
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 140),
                      opacity: isPreview ? 0.0 : 1.0,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        child: LiquidGlassSegmentedBar(
                          labels: const ['排版', '操作', '书签', '听书'],
                          selectedIndex: activeTab,
                          onChanged: (i) {
                            setModalState(() => activeTab = i);
                            if (i == 3 &&
                                _tts.engines.isEmpty &&
                                !_tts.loadingVoices) {
                              unawaited(_tts.refreshEnginesAndVoices());
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Scrollable active tab body
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 2, 20, 20),
                        child: switch (activeTab) {
                          0 => _buildTypographyTab(
                            setModalState: setModalState,
                            processor: processor,
                            mutedInk: mutedInk,
                            previewing: previewing,
                          ),
                          1 => _buildOperationsTab(
                            dialogCtx: dialogCtx,
                            setModalState: setModalState,
                            item: item,
                            processor: processor,
                            mutedInk: mutedInk,
                          ),
                          2 => _buildBookmarksTab(
                            dialogCtx: dialogCtx,
                            item: item,
                            entry: entry,
                            mutedInk: mutedInk,
                          ),
                          _ => _buildTtsTab(
                            setModalState: setModalState,
                            item: item,
                            entry: entry,
                            mutedInk: mutedInk,
                          ),
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
    } finally {
      previewing.dispose();
    }
  }

  Widget _glassSectionLabel(String text, Color mutedInk) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w500,
        color: mutedInk,
      ),
    ),
  );

  Widget _buildTypographyTab({
    required StateSetter setModalState,
    required TextProcessingService processor,
    required Color mutedInk,
    ValueNotifier<bool>? previewing,
  }) {
    final isPreview = previewing?.value ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedOpacity(
          duration: const Duration(milliseconds: 140),
          opacity: isPreview ? 0.0 : 1.0,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _glassSectionLabel('阅读方式', mutedInk),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final rm in _NovelReadMode.values)
                    LiquidGlassPill(
                      key: ValueKey('reader-mode-${rm.name}'),
                      label: rm.label,
                      selected: _readMode == rm,
                      onTap: () {
                        setState(() {
                          _readMode = rm;
                          _currentPageIndex = 0;
                          _lastPaginationKey = '';
                        });
                        setModalState(() {});
                        unawaited(_saveReaderPrefs());
                      },
                    ),
                ],
              ),
              const SizedBox(height: 18),

              _glassSectionLabel('阅读配色', mutedInk),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in _ReaderPaper.values)
                    LiquidGlassPill(
                      label: preset.label,
                      leadingDotColor: preset.bg,
                      selected: _paper == preset,
                      onTap: () {
                        setState(() => _paper = preset);
                        setModalState(() {});
                        unawaited(_saveReaderPrefs());
                      },
                    ),
                ],
              ),
              const SizedBox(height: 18),
            ],
          ),
        ),

        _glassSliderRow(
          label: '字体大小',
          valueLabel: '${_fontSize.round()} pt',
          value: _fontSize,
          min: 14,
          max: 26,
          mutedInk: mutedInk,
          onChangeStart: (_) => previewing?.value = true,
          onChangeEnd: (_) {
            previewing?.value = false;
            unawaited(_saveReaderPrefs());
          },
          onChanged: (v) {
            setState(() {
              _fontSize = v;
              _lastPaginationKey = '';
            });
            setModalState(() {});
          },
        ),
        const SizedBox(height: 10),
        _glassSliderRow(
          label: '行距',
          valueLabel: '${_lineHeight.toStringAsFixed(2)} 倍',
          value: _lineHeight,
          min: 1.4,
          max: 2.3,
          mutedInk: mutedInk,
          onChangeStart: (_) => previewing?.value = true,
          onChangeEnd: (_) {
            previewing?.value = false;
            unawaited(_saveReaderPrefs());
          },
          onChanged: (v) {
            setState(() {
              _lineHeight = v;
              _lastPaginationKey = '';
            });
            setModalState(() {});
          },
        ),
        const SizedBox(height: 10),
        _glassSliderRow(
          label: '页边距 · 左右',
          valueLabel: '${_horizontalPadding.round()} px',
          value: _horizontalPadding,
          min: 12,
          max: 44,
          mutedInk: mutedInk,
          onChangeStart: (_) => previewing?.value = true,
          onChangeEnd: (_) {
            previewing?.value = false;
            unawaited(_saveReaderPrefs());
          },
          onChanged: (v) {
            setState(() {
              _horizontalPadding = v;
              _lastPaginationKey = '';
            });
            setModalState(() {});
          },
        ),
        const SizedBox(height: 10),
        _glassSliderRow(
          label: '段落间距',
          valueLabel: '${_paragraphGap.round()} px',
          value: _paragraphGap,
          min: 4,
          max: 28,
          mutedInk: mutedInk,
          onChangeStart: (_) => previewing?.value = true,
          onChangeEnd: (_) {
            previewing?.value = false;
            unawaited(_saveReaderPrefs());
          },
          onChanged: (v) {
            setState(() {
              _paragraphGap = v;
              _lastPaginationKey = '';
            });
            setModalState(() {});
          },
        ),
        const SizedBox(height: 14),

        AnimatedOpacity(
          duration: const Duration(milliseconds: 140),
          opacity: isPreview ? 0.0 : 1.0,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '首行缩进（两格）',
                      style: TextStyle(fontSize: 13.5, color: _paper.ink),
                    ),
                  ),
                  LiquidGlassSwitch(
                    value: _paragraphIndent,
                    onChanged: (v) {
                      setState(() {
                        _paragraphIndent = v;
                        _lastPaginationKey = '';
                      });
                      setModalState(() {});
                      unawaited(_saveReaderPrefs());
                    },
                  ),
                ],
              ),
              const SizedBox(height: 18),

              _glassSectionLabel('简繁实时转换', mutedInk),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in TextScriptMode.values)
                    LiquidGlassPill(
                      label: m.label,
                      selected: processor.scriptMode == m,
                      onTap: () => unawaited(processor.setScriptMode(m)),
                    ),
                ],
              ),
              const SizedBox(height: 20),

              Center(
                child: LiquidGlassPill(
                  label: '恢复默认排版',
                  selected: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  onTap: () {
                    setState(() {
                      _fontSize = 19.0;
                      _lineHeight = 1.72;
                      _horizontalPadding = 26.0;
                      _paragraphGap = 12.0;
                      _paragraphIndent = true;
                      _paper = _ReaderPaper.milk;
                      _lastPaginationKey = '';
                    });
                    setModalState(() {});
                    unawaited(_saveReaderPrefs());
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildOperationsTab({
    required BuildContext dialogCtx,
    required StateSetter setModalState,
    required MediaArchiveItem item,
    required TextProcessingService processor,
    required Color mutedInk,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: LiquidGlassPill(
            label: '专注阅读 · 隐藏控件',
            selected: true,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
            onTap: () {
              Navigator.pop(dialogCtx);
              _setChromeVisible(false);
            },
          ),
        ),
        const SizedBox(height: 18),

        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '分区点按翻页',
                    style: TextStyle(fontSize: 13.5, color: _paper.ink),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '上下滚动模式下轻点屏幕左右边缘快速翻屏',
                    style: TextStyle(fontSize: 11.5, color: mutedInk),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            LiquidGlassSwitch(
              value: _tapPagingInScroll,
              onChanged: (v) {
                setState(() => _tapPagingInScroll = v);
                setModalState(() {});
                unawaited(_saveReaderPrefs());
              },
            ),
          ],
        ),
        const SizedBox(height: 18),

        _glassSectionLabel('快捷工具', mutedInk),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            LiquidGlassPill(
              label: '切换书源 · ${item.sourceLabel}',
              selected: false,
              onTap: () {
                Navigator.pop(dialogCtx);
                _openChangeBookSourceSheet(item);
              },
            ),
            LiquidGlassPill(
              label: _findVisible ? '关闭章内查找' : '章内查找',
              selected: _findVisible,
              onTap: () {
                Navigator.pop(dialogCtx);
                setState(() {
                  _findVisible = !_findVisible;
                  if (!_findVisible) {
                    _findCtrl.clear();
                    _findQuery = '';
                  }
                });
                _setChromeVisible(true);
              },
            ),
            if (item.remoteId != null)
              LiquidGlassPill(
                label: _precaching
                    ? '缓存中 $_precachedDone/$_precachedTotal'
                    : '缓存后续 20 章',
                selected: false,
                onTap: () {
                  if (_precaching) return;
                  Navigator.pop(dialogCtx);
                  unawaited(_precacheUpcoming(item, _chapterIndex));
                },
              ),
          ],
        ),
        const SizedBox(height: 20),

        Row(
          children: [
            Text(
              '正文净化替换规则',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: mutedInk,
              ),
            ),
            const Spacer(),
            LiquidGlassPill(
              label: '+ 新增规则',
              selected: false,
              fontSize: 12,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              onTap: () => _openAddReplaceRuleDialog(processor),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (final rule in processor.rules)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rule.name,
                        style: TextStyle(fontSize: 13.5, color: _paper.ink),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        rule.pattern,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 10.5,
                          color: mutedInk,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                LiquidGlassSwitch(
                  value: rule.enabled,
                  onChanged: (v) => unawaited(processor.toggleRule(rule.id, v)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildBookmarksTab({
    required BuildContext dialogCtx,
    required MediaArchiveItem item,
    required MediaEntry entry,
    required Color mutedInk,
  }) {
    final bookMarks = widget.controller.bookmarks
        .where((b) => b.itemId == item.id)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: LiquidGlassPill(
            label: '将当前位置存成书签',
            selected: true,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
            onTap: () => unawaited(_saveBookmark(item, entry)),
          ),
        ),
        const SizedBox(height: 18),
        if (bookMarks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: Text(
                '还没有书签，点击上方按钮保存当前章节与首段摘录。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: mutedInk),
              ),
            ),
          )
        else
          for (final bm in bookMarks)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.fromLTRB(14, 11, 8, 11),
              decoration: BoxDecoration(
                color: _paper.ink.withValues(alpha: 0.045),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        final idx = item.primaryEntries.indexWhere(
                          (e) => e.title == bm.entryTitle,
                        );
                        if (idx >= 0) {
                          Navigator.pop(dialogCtx);
                          _jumpToChapter(item, idx);
                        }
                      },
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bm.entryTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: _paper.ink,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            bm.excerpt,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.45,
                              color: mutedInk,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '删除书签',
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        unawaited(widget.controller.removeBookmark(bm.id)),
                    icon: Icon(
                      CupertinoIcons.trash,
                      size: 15,
                      color: mutedInk,
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildTtsTab({
    required StateSetter setModalState,
    required MediaArchiveItem item,
    required MediaEntry entry,
    required Color mutedInk,
  }) {
    final entries = item.primaryEntries;
    final safeIdx = entries.isEmpty
        ? 0
        : _chapterIndex.clamp(0, entries.length - 1);
    final liveEntry = entries.isEmpty ? entry : entries[safeIdx];
    final statusText = _tts.isPlaying
        ? '正在朗读 · 第 ${(_tts.currentSegmentIndex + 1).clamp(1, _tts.totalSegments.clamp(1, 9999))}/${_tts.totalSegments.clamp(1, 9999)} 段${_tts.sleepRemainingLabel.isNotEmpty ? ' · 剩余 ${_tts.sleepRemainingLabel}' : ''}'
        : _tts.isPaused
        ? '已暂停 · 点击继续朗读'
        : '使用系统文字转语音引擎实时朗读（支持自动连播下一章）';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _paper.ink.withValues(alpha: 0.045),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: _paper.ink,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                liveEntry.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: mutedInk),
              ),
              const SizedBox(height: 6),
              Text(
                statusText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: _paper.ink.withValues(alpha: 0.65),
                ),
              ),
            ],
          ),
        ),
        if (_tts.lastError != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _tts.lastError!,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: _paper.ink,
                  ),
                ),
                const SizedBox(height: 8),
                LiquidGlassPill(
                  label: '打开手机「文字转语音」设置',
                  selected: true,
                  fontSize: 11.5,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  onTap: () => unawaited(_tts.openSystemTtsSettings()),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),

        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            LiquidGlassPill(
              label: '上一章',
              selected: false,
              onTap: () {
                if (safeIdx > 0) _jumpToChapter(item, safeIdx - 1);
              },
            ),
            LiquidGlassPill(
              key: const ValueKey('tts-play-toggle'),
              label: _tts.isPlaying
                  ? '暂停听书'
                  : _tts.isPaused
                  ? '继续听书'
                  : '开始听书',
              selected: true,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
              onTap: () => unawaited(_startOrToggleTts(item)),
            ),
            if (_tts.isActive)
              LiquidGlassPill(
                label: '停止',
                selected: false,
                onTap: () => unawaited(_tts.stop()),
              ),
            LiquidGlassPill(
              label: '下一章',
              selected: false,
              onTap: () {
                if (safeIdx + 1 < entries.length) {
                  _jumpToChapter(item, safeIdx + 1);
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 18),

        _glassSliderRow(
          label: '朗读语速',
          valueLabel: '${_tts.speed.toStringAsFixed(1)}x',
          value: _tts.speed,
          min: 0.8,
          max: 2.0,
          mutedInk: mutedInk,
          onChanged: (v) => unawaited(_tts.setSpeed(v)),
        ),
        const SizedBox(height: 16),

        _glassSectionLabel('定时关闭', mutedInk),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mins in const [0, 15, 30, 60])
              LiquidGlassPill(
                label: mins == 0 ? '不定时' : '$mins 分钟',
                selected: _tts.sleepMinutes == mins,
                onTap: () => _tts.setSleepMinutes(mins),
              ),
          ],
        ),

        if (_tts.engines.isNotEmpty) ...[
          const SizedBox(height: 18),
          _glassSectionLabel('语音引擎', mutedInk),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final eng in _tts.engines)
                LiquidGlassPill(
                  label: eng.name,
                  selected: _tts.selectedEngineId == eng.id,
                  fontSize: 12,
                  onTap: () => unawaited(_tts.selectEngine(eng.id)),
                ),
            ],
          ),
        ],

        if (_tts.voices.isNotEmpty) ...[
          const SizedBox(height: 16),
          _glassSectionLabel('中文音色', mutedInk),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              LiquidGlassPill(
                label: '系统默认',
                selected: _tts.selectedVoiceId == null,
                fontSize: 12,
                onTap: () => unawaited(_tts.selectVoice(null)),
              ),
              for (final v in _tts.voices.take(10))
                LiquidGlassPill(
                  label: v.name,
                  selected: _tts.selectedVoiceId == v.id,
                  fontSize: 12,
                  onTap: () => unawaited(_tts.selectVoice(v.id)),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _openAddReplaceRuleDialog(TextProcessingService processor) async {
    final result = await showDialog<TextReplaceRule>(
      context: context,
      builder: (_) => const _AddReplaceRuleDialog(),
    );
    if (result != null) {
      await processor.addRule(result);
    }
  }

  Widget _glassSliderRow({
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required Color mutedInk,
    required ValueChanged<double> onChanged,
    ValueChanged<double>? onChangeStart,
    ValueChanged<double>? onChangeEnd,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 13, color: _paper.ink),
          ),
          const Spacer(),
          Text(
            valueLabel,
            style: TextStyle(
              fontSize: 12.5,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: mutedInk,
            ),
          ),
        ],
      ),
      const SizedBox(height: 2),
      LiquidGlassSlider(
        value: value,
        min: min,
        max: max,
        onChanged: onChanged,
        onChangeStart: onChangeStart,
        onChangeEnd: onChangeEnd,
      ),
    ],
  );

  /// Plain `Text`/`Text.rich` (never per-paragraph `SelectableText`!) so single
  /// taps anywhere on the page pass cleanly to `_handleReaderTap` while the
  /// outer `SelectionArea` still provides full native long-press text selection.
  Widget _buildParagraphWidget(String block) {
    final text = (_paragraphIndent && !block.startsWith('\u3000'))
        ? '\u3000\u3000$block'
        : block;
    final baseStyle = TextStyle(
      fontFamilyFallback: _bodyFontFallback,
      fontSize: _fontSize,
      height: _lineHeight,
      color: _paper.ink,
    );

    final q = _findQuery.trim();
    if (q.isEmpty || !text.toLowerCase().contains(q.toLowerCase())) {
      return Text(text, style: baseStyle);
    }

    final lowerBlock = text.toLowerCase();
    final lowerQ = q.toLowerCase();
    final spans = <TextSpan>[];
    var start = 0;
    while (true) {
      final hit = lowerBlock.indexOf(lowerQ, start);
      if (hit < 0) {
        if (start < text.length) {
          spans.add(TextSpan(text: text.substring(start)));
        }
        break;
      }
      if (hit > start) {
        spans.add(TextSpan(text: text.substring(start, hit)));
      }
      spans.add(
        TextSpan(
          text: text.substring(hit, hit + q.length),
          style: baseStyle.copyWith(
            backgroundColor: const Color(0xFFE7C558),
            color: const Color(0xFF1D1C1A),
            fontWeight: FontWeight.w700,
          ),
        ),
      );
      start = hit + q.length;
    }
    return Text.rich(TextSpan(style: baseStyle, children: spans));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([widget.controller, _tts]),
      builder: (context, _) {
        final item = widget.controller.findById(widget.itemId);
        if (item == null) {
          return const Scaffold(body: Center(child: Text('未找到小说档案')));
        }
        final entries = item.primaryEntries;
        final safeIdx = entries.isEmpty
            ? 0
            : _chapterIndex.clamp(0, entries.length - 1);
        final entry = entries.isEmpty
            ? const MediaEntry(
                id: 'empty',
                index: 0,
                title: '暂无章节',
                contentText: '',
              )
            : entries[safeIdx];

        final processedBody = widget.controller.textProcessor
            .processChapterText(entry.contentText ?? '');
        final paragraphs = processedBody
            .split('\n\n')
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty)
            .toList();

        final q = _findQuery.trim().toLowerCase();
        var findHitCount = 0;
        if (q.isNotEmpty) {
          for (final p in paragraphs) {
            if (p.startsWith('<!--image-->')) continue;
            var offset = 0;
            final lp = p.toLowerCase();
            while (true) {
              final hit = lp.indexOf(q, offset);
              if (hit < 0) break;
              findHitCount++;
              offset = hit + q.length;
            }
          }
        }

        final chapterTitleText = widget.controller.textProcessor
            .processChapterText(entry.title);
        final perf = widget.controller.performance;
        final isPagedReady =
            _readMode == _NovelReadMode.paged &&
            paragraphs.isNotEmpty &&
            !_loadingChapter &&
            _chapterError == null;

        final pTheme = _paperTheme(context);
        final mediaPad = MediaQuery.paddingOf(context);
        final topHeaderHeight = mediaPad.top + (_findVisible ? 124.0 : 74.0);
        final bottomDockHeight = mediaPad.bottom + 94.0;
        final isNight = _paper == _ReaderPaper.night;

        return Theme(
          data: pTheme,
          child: Scaffold(
            backgroundColor: _paper.bg,
            body: LayoutBuilder(
              builder: (context, constraints) {
                final viewW = constraints.maxWidth;
                final viewH = constraints.maxHeight;
                final pageSlices = isPagedReady
                    ? _computePages(
                        context: context,
                        cacheKey:
                            '${item.id}:$safeIdx:${paragraphs.length}:${viewW.round()}x${viewH.round()}:$_fontSize:$_lineHeight:$_horizontalPadding:$_paragraphGap:$_paragraphIndent:${widget.controller.textProcessor.scriptMode.name}',
                        paragraphs: paragraphs,
                        maxWidth: (viewW - _horizontalPadding * 2).clamp(
                          120.0,
                          viewW,
                        ),
                        maxHeight:
                            (viewH - mediaPad.top - mediaPad.bottom - 86).clamp(
                              180.0,
                              viewH,
                            ),
                      )
                    : const <_ReaderPageSlice>[];
                final safePageIdx = pageSlices.isEmpty
                    ? 0
                    : _currentPageIndex.clamp(0, pageSlices.length - 1);

                return Stack(
                  children: [
                    // Primary full-bleed reading surface: SelectionArea wraps
                    // plain Text so single taps ANYWHERE (edges or center) pass
                    // instantaneously to `_handleReaderTap` with zero swallowing.
                    SelectionArea(
                      key: _selectionAreaKey,
                      onSelectionChanged: (content) {
                        _hasTextSelection =
                            (content?.plainText ?? '').trim().isNotEmpty;
                      },
                      child: GestureDetector(
                        key: const ValueKey('reader-content-tap'),
                        behavior: HitTestBehavior.translucent,
                        onTapUp: (details) => _handleReaderTap(
                          details,
                          width: viewW,
                          item: item,
                          safeIdx: safeIdx,
                          pageCount: pageSlices.length,
                        ),
                        child: isPagedReady
                            ? PageView.builder(
                                key: ValueKey(
                                  'reader-paged-${item.id}-$safeIdx',
                                ),
                                controller: _pageController,
                                itemCount: pageSlices.length,
                                onPageChanged: (p) =>
                                    setState(() => _currentPageIndex = p),
                                itemBuilder: (context, pageIdx) {
                                  final slice = pageSlices[pageIdx];
                                  return Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      _horizontalPadding,
                                      mediaPad.top + 32,
                                      _horizontalPadding,
                                      mediaPad.bottom + 36,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (slice.showHeader) ...[
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  entry.volumeTitle.isEmpty
                                                      ? '第 ${safeIdx + 1} 章'
                                                      : entry.volumeTitle,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: _paper.ink
                                                        .withValues(
                                                          alpha: 0.55,
                                                        ),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              ArchiveCode(
                                                'CH.${(safeIdx + 1).toString().padLeft(3, '0')} / TEXT',
                                                color: _paper.ink.withValues(
                                                  alpha: 0.48,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            chapterTitleText,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: ArchiveDesign.serifTitle(
                                              context,
                                              size: _fontSize + 4,
                                              color: _paper.ink,
                                            ),
                                          ),
                                          const SizedBox(height: 18),
                                        ],
                                        for (final block in slice.blocks)
                                          if (block.startsWith('<!--image-->') &&
                                              block.endsWith('<!--image-->'))
                                            Expanded(
                                              child: Center(
                                                child: ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  child: Builder(
                                                    builder: (context) {
                                                      final imgUrl = block
                                                          .replaceFirst(
                                                            '<!--image-->',
                                                            '',
                                                          )
                                                          .replaceAll(
                                                            '<!--image-->',
                                                            '',
                                                          )
                                                          .trim();
                                                      return Image.network(
                                                        imgUrl,
                                                        headers:
                                                            RemoteImageHeaders
                                                                .headersFor(
                                                                  imgUrl,
                                                                ),
                                                        fit: BoxFit.contain,
                                                      );
                                                    },
                                                  ),
                                                ),
                                              ),
                                            )
                                          else
                                            Padding(
                                              padding: EdgeInsets.only(
                                                bottom: _paragraphGap,
                                              ),
                                              child: Text(
                                                block,
                                                style: TextStyle(
                                                  fontFamilyFallback:
                                                      _bodyFontFallback,
                                                  fontSize: _fontSize,
                                                  height: _lineHeight,
                                                  color: _paper.ink,
                                                ),
                                              ),
                                            ),
                                      ],
                                    ),
                                  );
                                },
                              )
                            : NotificationListener<ScrollNotification>(
                                onNotification: (notification) {
                                  if (notification.depth != 0) return false;
                                  if (notification is ScrollStartNotification &&
                                      notification.dragDetails != null) {
                                    _scrollGesture = true;
                                    _edgeDrag = 0;
                                  } else if (notification
                                          is OverscrollNotification &&
                                      notification.dragDetails != null &&
                                      _scrollGesture) {
                                    _edgeDrag += notification.overscroll;
                                    if (_edgeDrag.abs() > 48) {
                                      _continueChapterFromEdge(
                                        item,
                                        safeIdx,
                                        _edgeDrag > 0 ? 1 : -1,
                                      );
                                    }
                                  } else if (notification
                                      is ScrollEndNotification) {
                                    _scrollGesture = false;
                                    _edgeDrag = 0;
                                  }
                                  return false;
                                },
                                child: ListView(
                                  controller: _scrollController,
                                  physics: const ClampingScrollPhysics(
                                    parent: AlwaysScrollableScrollPhysics(),
                                  ),
                                  padding: EdgeInsets.fromLTRB(
                                    _horizontalPadding,
                                    mediaPad.top + (_findVisible ? 128 : 80),
                                    _horizontalPadding,
                                    mediaPad.bottom + 118,
                                  ),
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        entry.volumeTitle.isEmpty
                                            ? '第 ${safeIdx + 1} 章'
                                            : entry.volumeTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: _paper.ink.withValues(
                                            alpha: 0.56,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    ArchiveCode(
                                      'CH.${(safeIdx + 1).toString().padLeft(3, '0')} / TEXT',
                                      color: _paper.ink.withValues(
                                        alpha: 0.48,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  chapterTitleText,
                                  style: ArchiveDesign.serifTitle(
                                    context,
                                    size: _fontSize + 4,
                                    color: _paper.ink,
                                  ),
                                ),
                                const SizedBox(height: 22),
                                if (_loadingChapter && paragraphs.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 48,
                                    ),
                                    child: Column(
                                      children: [
                                        SizedBox(
                                          width: 22,
                                          height: 22,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 1.8,
                                            color: _paper.ink,
                                          ),
                                        ),
                                        const SizedBox(height: 14),
                                        Text(
                                          '正在从 ${item.sourceLabel} 解析本章正文...',
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: _paper.ink.withValues(
                                              alpha: 0.65,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                else if (_chapterError != null &&
                                    paragraphs.isEmpty)
                                  Container(
                                    padding: const EdgeInsets.all(18),
                                    decoration: BoxDecoration(
                                      color: _paper.ink.withValues(alpha: 0.04),
                                      borderRadius: BorderRadius.circular(18),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '正文加载失败',
                                          style: ArchiveDesign.serifTitle(
                                            context,
                                            size: 15,
                                            color: _paper.ink,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          _chapterError!,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: _paper.ink.withValues(
                                              alpha: 0.72,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 14),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            LiquidGlassPill(
                                              label: '重试加载',
                                              selected: true,
                                              onTap: () => unawaited(
                                                _ensureChapterLoaded(
                                                  item,
                                                  safeIdx,
                                                  force: true,
                                                ),
                                              ),
                                            ),
                                            LiquidGlassPill(
                                              label: '一键换源',
                                              selected: false,
                                              onTap: () =>
                                                  _openChangeBookSourceSheet(
                                                    item,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  )
                                else if (paragraphs.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 36,
                                    ),
                                    child: Column(
                                      children: [
                                        Text(
                                          '本章暂无已缓存正文。',
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            color: _paper.ink.withValues(
                                              alpha: 0.65,
                                            ),
                                          ),
                                        ),
                                        if (item.remoteId != null) ...[
                                          const SizedBox(height: 12),
                                          LiquidGlassPill(
                                            label: '从数据源拉取正文',
                                            selected: true,
                                            onTap: () => unawaited(
                                              _ensureChapterLoaded(
                                                item,
                                                safeIdx,
                                                force: true,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  )
                                else ...[
                                  for (var pIdx = 0; pIdx < paragraphs.length; pIdx++)
                                    if (paragraphs[pIdx].startsWith('<!--image-->') &&
                                        paragraphs[pIdx].endsWith('<!--image-->'))
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 14,
                                        ),
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          child: Builder(
                                            builder: (context) {
                                              final imgUrl = paragraphs[pIdx]
                                                  .replaceFirst(
                                                    '<!--image-->',
                                                    '',
                                                  )
                                                  .replaceAll(
                                                    '<!--image-->',
                                                    '',
                                                  )
                                                  .trim();
                                              return Image.network(
                                                imgUrl,
                                                headers:
                                                    RemoteImageHeaders
                                                        .headersFor(imgUrl),
                                                fit: BoxFit.contain,
                                                errorBuilder: (_, _, _) =>
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.all(
                                                            16,
                                                          ),
                                                      color: _paper.ink
                                                          .withValues(
                                                            alpha: 0.06,
                                                          ),
                                                      child: Text(
                                                        '[文库插图加载失败]',
                                                        style: TextStyle(
                                                          fontSize: 12,
                                                          color: _paper.ink
                                                              .withValues(
                                                                alpha: 0.6,
                                                              ),
                                                        ),
                                                      ),
                                                    ),
                                              );
                                            },
                                          ),
                                        ),
                                      )
                                    else
                                      Padding(
                                        padding: EdgeInsets.only(
                                          bottom: _paragraphGap + 4,
                                        ),
                                        child: AnimatedContainer(
                                          duration: const Duration(
                                            milliseconds: 220,
                                          ),
                                          padding: (_tts.isActive &&
                                                  _tts.currentParagraphIndex ==
                                                      pIdx)
                                              ? const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 6,
                                                )
                                              : EdgeInsets.zero,
                                          decoration: (_tts.isActive &&
                                                  _tts.currentParagraphIndex ==
                                                      pIdx)
                                              ? BoxDecoration(
                                                  color: _paper.ink.withValues(
                                                    alpha: 0.07,
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                )
                                              : null,
                                          child: _buildParagraphWidget(
                                            paragraphs[pIdx],
                                          ),
                                        ),
                                      ),
                                  if (entries.length > 1) ...[
                                    const SizedBox(height: 18),
                                    Divider(
                                      color: _paper.ink.withValues(alpha: 0.10),
                                    ),
                                    const SizedBox(height: 14),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Opacity(
                                          opacity: safeIdx > 0 ? 1 : 0.35,
                                          child: LiquidGlassPill(
                                            label: '← 上一章',
                                            selected: false,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 18,
                                              vertical: 10,
                                            ),
                                            onTap: () {
                                              if (safeIdx > 0) {
                                                _jumpToChapter(
                                                  item,
                                                  safeIdx - 1,
                                                );
                                              }
                                            },
                                          ),
                                        ),
                                        Opacity(
                                          opacity: safeIdx < entries.length - 1
                                              ? 1
                                              : 0.35,
                                          child: LiquidGlassPill(
                                            label: '下一章 →',
                                            selected: true,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 18,
                                              vertical: 10,
                                            ),
                                            onTap: () {
                                              if (safeIdx <
                                                  entries.length - 1) {
                                                _jumpToChapter(
                                                  item,
                                                  safeIdx + 1,
                                                );
                                              }
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ],
                            ),
                          ),
                      ),
                    ),

                    // Minimal Wenku8 bottom reading status strip (hidden when chrome is open)
                    if (!_chromeVisible)
                      Positioned(
                        left: _horizontalPadding,
                        right: _horizontalPadding,
                        bottom: mediaPad.bottom + 8,
                        child: IgnorePointer(
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  chapterTitleText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: _paper.ink.withValues(alpha: 0.45),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                isPagedReady
                                    ? '${safePageIdx + 1} / ${pageSlices.length}'
                                    : '${safeIdx + 1} / ${entries.length}',
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10.5,
                                  color: _paper.ink.withValues(alpha: 0.45),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                    // Synchronized Wenku8 ReaderEdgeBlur (top & bottom feathered progressive blur)
                    Positioned.fill(
                      child: AnimatedBuilder(
                        animation: _chromeController,
                        builder: (context, _) {
                          final strength = Curves.easeInOut.transform(
                            _chromeController.value,
                          );
                          if (strength <= 0.001) return const SizedBox.shrink();
                          return IgnorePointer(
                            child: Stack(
                              children: [
                                Positioned(
                                  top: 0,
                                  left: 0,
                                  right: 0,
                                  child: ProgressiveEdgeBlur(
                                    height: topHeaderHeight,
                                    color: _paper.bg,
                                    blurEnabled: perf.glassBlur,
                                    strength: strength,
                                  ),
                                ),
                                Positioned(
                                  bottom: 0,
                                  left: 0,
                                  right: 0,
                                  child: ProgressiveEdgeBlur(
                                    height: bottomDockHeight,
                                    fromBottom: true,
                                    color: _paper.bg,
                                    blurEnabled: perf.glassBlur,
                                    strength: strength,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),

                    // Top transparent centered Wenku8_Flutter chrome (`<` | Title + READ / code | `AA`)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: ReaderChromeLayer(
                        key: const ValueKey('reader-chrome-header'),
                        animation: _chromeController,
                        slide: const Offset(0, -1),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                16,
                                mediaPad.top + 6,
                                16,
                                4,
                              ),
                              child: ArchiveCenteredHeaderBar(
                                leading: GlassIconButton(
                                  icon: CupertinoIcons.back,
                                  label: '返回',
                                  color: _paper.ink,
                                  tintColor: isNight
                                      ? ArchiveDesign.darkSurface
                                      : _paper.bg,
                                  blurEnabled: perf.glassBlur,
                                  onPressed: () => Navigator.pop(context),
                                ),
                                title: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      item.title,
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: -0.2,
                                        color: _paper.ink,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      'READ / ${item.archiveCode}',
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 10.5,
                                        letterSpacing: 0.4,
                                        color: _paper.ink.withValues(
                                          alpha: 0.50,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                actions: [
                                  GlassIconButton(
                                    key: const ValueKey(
                                      'reader-settings-entry',
                                    ),
                                    icon: null,
                                    label: '阅读设置',
                                    color: _paper.ink,
                                    tintColor: isNight
                                        ? ArchiveDesign.darkSurface
                                        : _paper.bg,
                                    blurEnabled: perf.glassBlur,
                                    onPressed: () => unawaited(
                                      _openTypographySheet(item, entry),
                                    ),
                                    customChild: Text(
                                      'AA',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: -0.4,
                                        color: _paper.ink,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_findVisible)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  4,
                                  16,
                                  4,
                                ),
                                child: LiquidGlassSurface(
                                  borderRadius: 20,
                                  blurSigma: 20,
                                  opacity: 0.80,
                                  blurEnabled: perf.glassBlur,
                                  tintColor: isNight
                                      ? ArchiveDesign.darkSurface
                                      : _paper.bg,
                                  padding: const EdgeInsets.fromLTRB(
                                    14,
                                    4,
                                    6,
                                    4,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: TextField(
                                          controller: _findCtrl,
                                          autofocus: true,
                                          style: TextStyle(
                                            color: _paper.ink,
                                            fontSize: 13.5,
                                          ),
                                          decoration: InputDecoration(
                                            isDense: true,
                                            border: InputBorder.none,
                                            enabledBorder: InputBorder.none,
                                            focusedBorder: InputBorder.none,
                                            filled: false,
                                            hintText: '在当前章节中查找关键字...',
                                            hintStyle: TextStyle(
                                              color: _paper.ink.withValues(
                                                alpha: 0.45,
                                              ),
                                              fontSize: 13,
                                            ),
                                          ),
                                          onChanged: (v) =>
                                              setState(() => _findQuery = v),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      ArchiveCode(
                                        '$findHitCount 处',
                                        color: _paper.ink.withValues(
                                          alpha: 0.65,
                                        ),
                                      ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => setState(() {
                                          _findVisible = false;
                                          _findCtrl.clear();
                                          _findQuery = '';
                                        }),
                                        icon: Icon(
                                          CupertinoIcons.xmark,
                                          size: 15,
                                          color: _paper.ink,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),

                    // Optional TTS Listen floating glass bar
                    if (_tts.isActive)
                      AnimatedBuilder(
                        animation: _chromeController,
                        builder: (context, child) => Positioned(
                          left: 16,
                          right: 16,
                          bottom:
                              mediaPad.bottom +
                              20 +
                              66 *
                                  Curves.easeOutCubic.transform(
                                    _chromeController.value,
                                  ),
                          child: child!,
                        ),
                        child: LiquidGlassSurface(
                          borderRadius: 22,
                          blurSigma: 22,
                          opacity: 0.82,
                          blurEnabled: perf.glassBlur,
                          tintColor: isNight
                              ? ArchiveDesign.darkSurface
                              : _paper.bg,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: _tts.isPlaying ? '暂停' : '继续',
                                onPressed: () =>
                                    unawaited(_startOrToggleTts(item)),
                                icon: Icon(
                                  _tts.isPlaying
                                      ? CupertinoIcons.pause_fill
                                      : CupertinoIcons.play_fill,
                                  color: _paper.ink,
                                  size: 16,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  _tts.lastError ??
                                      '${_tts.isPlaying ? '正在朗读' : '已暂停'} · ${_tts.speed.toStringAsFixed(1)}x${_tts.sleepRemainingLabel.isNotEmpty ? ' · ${_tts.sleepRemainingLabel}' : ''}${_tts.currentPreviewText.isNotEmpty ? ' · ${_tts.currentPreviewText}' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: _paper.ink,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              LiquidGlassPill(
                                label: '${_tts.speed.toStringAsFixed(1)}x',
                                selected: false,
                                fontSize: 11.5,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                onTap: () {
                                  final next = _tts.speed >= 1.95
                                      ? 0.8
                                      : ((_tts.speed + 0.3) * 10).round() / 10;
                                  unawaited(_tts.setSpeed(next));
                                },
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                tooltip: '停止听书',
                                onPressed: () => unawaited(_tts.stop()),
                                icon: Icon(
                                  CupertinoIcons.xmark,
                                  color: _paper.ink.withValues(alpha: 0.7),
                                  size: 15,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                    // Signature Wenku8_Flutter floating milky-glass GlassDock!
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: EdgeInsets.only(bottom: mediaPad.bottom + 12),
                        child: ReaderChromeLayer(
                          key: const ValueKey('reader-chrome-dock'),
                          animation: _chromeController,
                          slide: const Offset(0, 1),
                          paintPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          child: GlassDock(
                            key: const ValueKey('reader-liquid-dock'),
                            selectedIndex: 1,
                            reduceMotion: perf.reduceMotion,
                            glassBlur: perf.glassBlur,
                            glassOpacity: perf.glassOpacity,
                            tintColor: isNight
                                ? ArchiveDesign.darkSurface
                                : _paper.bg,
                            items: [
                              GlassDockItem(
                                CupertinoIcons.arrow_left,
                                '上一章',
                                enabled: safeIdx > 0,
                              ),
                              GlassDockItem(
                                CupertinoIcons.book,
                                entries.isEmpty
                                    ? '目录'
                                    : '${safeIdx + 1} / ${entries.length}',
                                enabled: entries.isNotEmpty,
                                selectableOnDrag: false,
                              ),
                              GlassDockItem(
                                CupertinoIcons.arrow_right,
                                '下一章',
                                enabled: safeIdx + 1 < entries.length,
                              ),
                            ],
                            onSelected: (idx) {
                              if (idx == 0) {
                                if (safeIdx > 0) {
                                  _jumpToChapter(item, safeIdx - 1);
                                }
                              } else if (idx == 1) {
                                _openTocSheet(item);
                              } else {
                                if (safeIdx + 1 < entries.length) {
                                  _jumpToChapter(item, safeIdx + 1);
                                }
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _ChangeBookSourceSheet extends StatefulWidget {
  const _ChangeBookSourceSheet({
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
  State<_ChangeBookSourceSheet> createState() => _ChangeBookSourceSheetState();
}

class _ChangeBookSourceSheetState extends State<_ChangeBookSourceSheet> {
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
          mode: MediaMode.novel,
          excludeSourceIds: exclude,
          isCancelled: () => !mounted,
          onMatch: (partial) {
            if (!mounted) return;
            setState(() {
              for (final c in partial) {
                if (!_hits.any((h) => h.sourceId == c.sourceId)) {
                  _hits.add(c);
                }
              }
            });
          },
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
                    '切换书源 · ${widget.item.title}',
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
              const Text(
                '未在其他已启用书源中匹配到同名书籍。',
                style: TextStyle(fontSize: 12.5),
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

class _AddReplaceRuleDialog extends StatefulWidget {
  const _AddReplaceRuleDialog();

  @override
  State<_AddReplaceRuleDialog> createState() => _AddReplaceRuleDialogState();
}

class _AddReplaceRuleDialogState extends State<_AddReplaceRuleDialog> {
  final _nameCtrl = TextEditingController();
  final _patternCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();
  bool _isRegex = true;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _patternCtrl.dispose();
    _replaceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('新增正文净化替换规则'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: '规则名称',
                hintText: '例如：去除网站广告尾注',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _patternCtrl,
              decoration: const InputDecoration(
                labelText: '匹配内容 / 正则表达式',
                hintText: '例如：手机看小说请访问.*',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _replaceCtrl,
              decoration: const InputDecoration(
                labelText: '替换为（留空即删除）',
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('使用正则表达式', style: TextStyle(fontSize: 13)),
              value: _isRegex,
              onChanged: (v) => setState(() => _isRegex = v ?? true),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final pat = _patternCtrl.text.trim();
            if (pat.isEmpty) return;
            Navigator.pop(
              context,
              TextReplaceRule(
                id: 'rule_${DateTime.now().microsecondsSinceEpoch}',
                name: _nameCtrl.text.trim().isEmpty
                    ? pat
                    : _nameCtrl.text.trim(),
                pattern: pat,
                replacement: _replaceCtrl.text,
                isRegex: _isRegex,
                enabled: true,
              ),
            );
          },
          child: const Text('添加'),
        ),
      ],
    );
  }
}
