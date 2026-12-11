import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/sample_archive_data.dart';
import '../models/archive_item.dart';
import '../models/media_mode.dart';
import '../models/source_models.dart';
import '../reader/text_processing_service.dart';
import '../sources/feed_cache_service.dart';
import '../sources/hpp_runtime_client.dart';
import '../sources/local_library_service.dart';
import '../sources/media_runtime_client.dart';
import '../sources/source_health_service.dart';
import '../sources/source_repository.dart';
import '../theme/archive_motion.dart';

/// Root application controller coordinating active MediaMode, unified library,
/// bookmarks, reading/watching progress, theme/performance preferences, and SourceRepository.
class AppController extends ChangeNotifier {
  AppController({
    SourceRepository? sourceRepository,
    SourceHealthService? sourceHealth,
    TextProcessingService? textProcessor,
    HppRuntimeClient? hppClient,
    MediaRuntimeClient? mediaRuntime,
    FeedCacheService? feedCache,
  }) : sourceRepository = sourceRepository ?? SourceRepository(),
       sourceHealth = sourceHealth ?? SourceHealthService(),
       textProcessor = textProcessor ?? TextProcessingService(),
       hppClient = hppClient ?? HppRuntimeClient(),
       feedCache = feedCache ?? FeedCacheService() {
    this.mediaRuntime =
        mediaRuntime ??
        MediaRuntimeClient(hppClient: this.hppClient, health: this.sourceHealth);
    _items.addAll(SampleArchiveData.buildInitialItems());
    this.sourceRepository.addListener(notifyListeners);
    this.sourceHealth.addListener(notifyListeners);
    this.textProcessor.addListener(notifyListeners);
  }

  static const _prefsModeKey = 'omni_archive_mode_v1';
  static const _prefsThemeKey = 'omni_archive_theme_v1';
  static const _prefsShelf3dKey = 'omni_archive_shelf3d_v1';
  static const _prefsDiscSpinKey = 'omni_archive_disc_spin_v1';
  static const _prefsReduceMotionKey = 'omni_archive_reduce_motion_v1';
  static const _prefsBookmarksKey = 'omni_archive_bookmarks_v1';
  static const _prefsRecentSearchesKey = 'omni_archive_recent_searches_v1';
  static const _prefsHistoryKey = 'omni_archive_history_v1';
  static const _prefsShelfItemsKey = 'omni_archive_shelf_items_v1';
  static const sampleSourceSelectionId = '__offline_sample__';

  final SourceRepository sourceRepository;
  final SourceHealthService sourceHealth;
  final TextProcessingService textProcessor;
  final HppRuntimeClient hppClient;
  final FeedCacheService feedCache;
  late final MediaRuntimeClient mediaRuntime;
  final Map<MediaMode, String> _selectedDiscoverySourceByMode = {};

  static bool isTemplatePlaceholderSource(SourceDefinition source) {
    if (source.id.endsWith('_template')) return true;
    bool hasExample(Object? v) =>
        v != null && v.toString().toLowerCase().contains('example.invalid');
    return hasExample(source.originUrl) ||
        hasExample(source.config['baseUrl']) ||
        hasExample(source.config['bookSourceUrl']) ||
        hasExample(source.config['endpoint']) ||
        hasExample(source.config['remoteScriptUrl']);
  }

  String? explicitDiscoverySourceId(MediaMode mode) =>
      _selectedDiscoverySourceByMode[mode];

  /// Resolves which live source DiscoveryPage should show for [mode].
  /// - Returns `null` if the user explicitly picked "离线示范", or if no real
  ///   (non-template) enabled online source exists for [mode].
  /// - Automatically picks the first real online source as soon as one is imported!
  SourceDefinition? resolveDiscoverySource(MediaMode mode) {
    final active = [
      for (final s in sourceRepository.activeSourcesFor(mode))
        if (s.protocol != SourceProtocol.local) s,
    ];
    final explicit = _selectedDiscoverySourceByMode[mode];
    if (explicit == sampleSourceSelectionId) return null;
    if (explicit != null) {
      for (final s in active) {
        if (s.id == explicit) return s;
      }
    }
    for (final s in active) {
      if (!isTemplatePlaceholderSource(s)) return s;
    }
    return null;
  }

  void selectDiscoverySource(MediaMode mode, String? sourceId) {
    final next = sourceId ?? sampleSourceSelectionId;
    if (_selectedDiscoverySourceByMode[mode] == next) return;
    _selectedDiscoverySourceByMode[mode] = next;
    notifyListeners();
  }

  /// Called after importing new sources so Discovery immediately switches away
  /// from offline samples to the freshly imported real sources.
  void activateImportedSources(List<SourceDefinition> imported) {
    var changed = false;
    for (final s in imported) {
      if (!s.enabled ||
          s.protocol == SourceProtocol.local ||
          isTemplatePlaceholderSource(s)) {
        continue;
      }
      if (s.mature && !sourceRepository.allowMature) continue;
      for (final m in s.mediaModes) {
        final cur = _selectedDiscoverySourceByMode[m];
        if (cur == null || cur == sampleSourceSelectionId) {
          _selectedDiscoverySourceByMode[m] = s.id;
          changed = true;
        }
      }
    }
    if (changed) notifyListeners();
  }

  SourceDefinition? findSourceById(String id) {
    for (final s in sourceRepository.allSources) {
      if (s.id == id) return s;
    }
    return null;
  }

  MediaMode _mode = MediaMode.novel;
  ThemeMode _themeMode = ThemeMode.system;
  PerformancePreferences _performance = const PerformancePreferences();
  final List<MediaArchiveItem> _items = [];
  final List<ArchiveBookmark> _bookmarks = [];
  final List<String> _recentSearches = [];
  final List<ArchiveHistoryRecord> _history = [];
  bool _shelfListOnly = false;
  bool _ready = false;

  MediaMode get mode => _mode;
  ThemeMode get themeMode => _themeMode;
  PerformancePreferences get performance => _performance;
  bool get shelfListOnly => _shelfListOnly;
  bool get ready => _ready;
  List<ArchiveBookmark> get bookmarks => List.unmodifiable(_bookmarks);
  List<String> get recentSearches => List.unmodifiable(_recentSearches);
  List<ArchiveHistoryRecord> get history => List.unmodifiable(_history);

  List<ArchiveHistoryRecord> historyForMode(MediaMode mode) => [
    for (final h in _history)
      if (h.mode == mode) h,
  ];

  List<MediaArchiveItem> itemsForMode(MediaMode mode) => [
    for (final item in _items)
      if (item.mode == mode) item,
  ];

  List<MediaArchiveItem> shelfItemsForMode(MediaMode mode) => [
    for (final item in _items)
      if (item.mode == mode && item.inShelf) item,
  ];

  MediaArchiveItem? findById(String id) {
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }

  List<MediaArchiveItem> searchItems(String query, {MediaMode? scope}) {
    final q = TextProcessingService.toSimplified(query.trim()).toLowerCase();
    if (q.isEmpty) return const [];
    return [
      for (final item in _items)
        if ((scope == null || item.mode == scope) &&
            (TextProcessingService.toSimplified(item.title)
                    .toLowerCase()
                    .contains(q) ||
                TextProcessingService.toSimplified(item.creator)
                    .toLowerCase()
                    .contains(q) ||
                TextProcessingService.toSimplified(item.description)
                    .toLowerCase()
                    .contains(q) ||
                item.tags.any(
                  (t) => TextProcessingService.toSimplified(t)
                      .toLowerCase()
                      .contains(q),
                )))
          item,
    ];
  }

  Future<void> initialize() async {
    if (_ready) return;
    // Load persistent discovery feed cache & persisted source health telemetry
    // BEFORE sourceRepository notifies listeners so DiscoveryPage renders cached
    // shelves on frame 1 and fastest proven sources always stay ranked #1!
    await Future.wait([
      feedCache.initialize(),
      sourceHealth.initialize(),
    ]);
    await sourceRepository.initialize();
    await textProcessor.initialize();
    final prefs = await SharedPreferences.getInstance();

    final savedMode = prefs.getString(_prefsModeKey);
    if (savedMode != null) _mode = MediaMode.fromKey(savedMode);

    final savedTheme = prefs.getString(_prefsThemeKey);
    if (savedTheme != null) {
      _themeMode = ThemeMode.values.firstWhere(
        (t) => t.name == savedTheme,
        orElse: () => ThemeMode.system,
      );
    }

    _performance = _performance.copyWith(
      shelf3d: prefs.getBool(_prefsShelf3dKey) ?? true,
      discSpin: prefs.getBool(_prefsDiscSpinKey) ?? true,
      reduceMotion: prefs.getBool(_prefsReduceMotionKey) ?? false,
    );

    final savedBookmarks = prefs.getString(_prefsBookmarksKey);
    if (savedBookmarks != null && savedBookmarks.isNotEmpty) {
      try {
        final decoded = jsonDecode(savedBookmarks) as List;
        _bookmarks
          ..clear()
          ..addAll(
            decoded.whereType<Map>().map(
              (m) => ArchiveBookmark.fromJson(Map<String, dynamic>.from(m)),
            ),
          );
      } catch (_) {
        // Ignore malformed bookmark cache.
      }
    }

    final savedSearches = prefs.getStringList(_prefsRecentSearchesKey);
    if (savedSearches != null) {
      _recentSearches
        ..clear()
        ..addAll(savedSearches.take(12));
    }

    final savedHistory = prefs.getString(_prefsHistoryKey);
    if (savedHistory != null && savedHistory.isNotEmpty) {
      try {
        final decoded = jsonDecode(savedHistory) as List;
        _history
          ..clear()
          ..addAll(
            decoded.whereType<Map>().map(
              (m) => ArchiveHistoryRecord.fromJson(
                Map<String, dynamic>.from(m),
              ),
            ),
          );
      } catch (_) {
        // Ignore malformed history cache.
      }
    }

    final savedShelf = prefs.getString(_prefsShelfItemsKey);
    if (savedShelf != null && savedShelf.isNotEmpty) {
      try {
        final decoded = jsonDecode(savedShelf) as List;
        for (final raw in decoded.whereType<Map>()) {
          final restored = MediaArchiveItem.fromJson(
            Map<String, dynamic>.from(raw),
          ).copyWith(inShelf: true);
          if (restored.id.isEmpty) continue;
          final idx = _items.indexWhere((i) => i.id == restored.id);
          if (idx >= 0) {
            _items[idx] = _items[idx].copyWith(
              inShelf: true,
              lastEntryIndex: restored.lastEntryIndex,
              progress: restored.progress,
            );
          } else {
            _items.insert(0, restored);
          }
        }
      } catch (_) {
        // Ignore malformed shelf cache.
      }
    }

    _ready = true;
    notifyListeners();
  }

  Future<void> setMode(MediaMode next) async {
    if (_mode == next) return;
    _mode = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsModeKey, next.name);
  }

  Future<void> setThemeMode(ThemeMode next) async {
    if (_themeMode == next) return;
    _themeMode = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsThemeKey, next.name);
  }

  Future<void> updatePerformance(PerformancePreferences next) async {
    _performance = next;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsShelf3dKey, next.shelf3d);
    await prefs.setBool(_prefsDiscSpinKey, next.discSpin);
    await prefs.setBool(_prefsReduceMotionKey, next.reduceMotion);
  }

  void setShelfListOnly(bool value) {
    if (_shelfListOnly == value) return;
    _shelfListOnly = value;
    notifyListeners();
  }

  void toggleInShelf(String itemId) {
    final idx = _items.indexWhere((i) => i.id == itemId);
    if (idx < 0) return;
    _items[idx] = _items[idx].copyWith(inShelf: !_items[idx].inShelf);
    _persistShelfItems();
    notifyListeners();
  }

  void _persistShelfItems() {
    final shelf = [
      for (final item in _items)
        if (item.inShelf) item.toJson(),
    ];
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setString(_prefsShelfItemsKey, jsonEncode(shelf)),
    );
  }

  void updateProgress(String itemId, {required int entryIndex, double? progress}) {
    final idx = _items.indexWhere((i) => i.id == itemId);
    if (idx < 0) return;
    final current = _items[idx];
    final total = current.primaryEntries.isEmpty ? 1 : current.primaryEntries.length;
    final computedProgress =
        progress ?? ((entryIndex + 1) / total).clamp(0.0, 1.0);
    _items[idx] = current.copyWith(
      lastEntryIndex: entryIndex,
      progress: computedProgress,
    );
    if (current.inShelf) {
      _persistShelfItems();
    }
    final entries = current.primaryEntries;
    final entryTitle = (entryIndex >= 0 && entryIndex < entries.length)
        ? entries[entryIndex].title
        : '第 ${entryIndex + 1} 项';
    _recordHistoryEntry(
      ArchiveHistoryRecord(
        itemId: current.id,
        title: current.title,
        mode: current.mode,
        sourceLabel: current.sourceLabel,
        entryIndex: entryIndex,
        entryTitle: entryTitle,
        updatedAt: DateTime.now(),
      ),
    );
    notifyListeners();
  }

  void _recordHistoryEntry(ArchiveHistoryRecord rec) {
    _history.removeWhere((h) => h.itemId == rec.itemId);
    _history.insert(0, rec);
    if (_history.length > 40) _history.removeRange(40, _history.length);
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setString(
        _prefsHistoryKey,
        jsonEncode([for (final h in _history) h.toJson()]),
      ),
    );
  }

  Future<void> clearHistory() async {
    _history.clear();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsHistoryKey);
  }

  Future<void> recordSearchQuery(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return;
    _recentSearches.remove(clean);
    _recentSearches.insert(0, clean);
    if (_recentSearches.length > 12) {
      _recentSearches.removeRange(12, _recentSearches.length);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_prefsRecentSearchesKey, _recentSearches);
  }

  Future<void> clearRecentSearches() async {
    _recentSearches.clear();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefsRecentSearchesKey);
  }

  void cacheEntryContent(
    String itemId, {
    int lineIndex = 0,
    required int entryIndex,
    String? contentText,
    List<String>? imageUrls,
  }) {
    final idx = _items.indexWhere((i) => i.id == itemId);
    if (idx < 0) return;
    final item = _items[idx];
    if (item.lines.isEmpty) return;
    final safeLine = lineIndex.clamp(0, item.lines.length - 1);
    final targetLine = item.lines[safeLine];
    if (entryIndex < 0 || entryIndex >= targetLine.entries.length) return;
    final old = targetLine.entries[entryIndex];
    final updatedEntry = MediaEntry(
      id: old.id,
      index: old.index,
      title: old.title,
      volumeTitle: old.volumeTitle,
      contentText: contentText ?? old.contentText,
      imageUrls: imageUrls ?? old.imageUrls,
      streamUrl: old.streamUrl,
      streamHeaders: old.streamHeaders,
      durationLabel: old.durationLabel,
      lineName: old.lineName,
    );
    final updatedEntries = [...targetLine.entries]..[entryIndex] = updatedEntry;
    final updatedLines = [...item.lines]
      ..[safeLine] = MediaTrackLine(
        id: targetLine.id,
        label: targetLine.label,
        entries: updatedEntries,
      );
    _items[idx] = item.copyWith(lines: updatedLines);
    notifyListeners();
  }

  /// All real (non-template) enabled online sources for [mode], sorted by health & latency.
  List<SourceDefinition> realOnlineSourcesFor(MediaMode mode) =>
      sourceHealth.rankSources(
        [
          for (final s in sourceRepository.activeSourcesFor(mode))
            if (s.protocol != SourceProtocol.local &&
                !isTemplatePlaceholderSource(s))
              s,
        ],
        skipOpenCircuitWhenAlternativesExist: false,
      );

  /// All real (non-template) enabled video/anime sources across both Cinema & Anime modes,
  /// ordered with [preferredMode] first so cross-source playback switching finds maximum hits.
  List<SourceDefinition> allPlaybackSwitchSources(MediaMode preferredMode) {
    final seen = <String>{};
    final out = <SourceDefinition>[];
    final modes = preferredMode == MediaMode.anime
        ? const [MediaMode.anime, MediaMode.video]
        : const [MediaMode.video, MediaMode.anime];
    for (final m in modes) {
      for (final s in realOnlineSourcesFor(m)) {
        if (seen.add(s.id)) out.add(s);
      }
    }
    return out;
  }

  void addImportedItem(MediaArchiveItem item) {
    final idx = _items.indexWhere((i) => i.id == item.id);
    if (idx >= 0) {
      // Preserve shelf, reading/watching state, and merged playback source candidates.
      final existing = _items[idx];
      final mergedAlts = <PlaybackSourceCandidate>[
        ...existing.alternateSources,
      ];
      for (final c in item.alternateSources) {
        if (!mergedAlts.any((e) => e.sourceId == c.sourceId)) {
          mergedAlts.add(c);
        }
      }
      _items[idx] = item.copyWith(
        inShelf: existing.inShelf || item.inShelf,
        lastEntryIndex: existing.lastEntryIndex,
        progress: existing.progress,
        alternateSources: mergedAlts,
      );
    } else {
      _items.insert(0, item);
    }
    notifyListeners();
  }

  Future<MediaArchiveItem?> importLocalFileForCurrentMode() async {
    final imported = await LocalLibraryService.pickAndImportForMode(_mode);
    if (imported != null) {
      addImportedItem(imported.copyWith(inShelf: true));
      _persistShelfItems();
    }
    return imported;
  }

  Future<void> addBookmark({
    required MediaArchiveItem item,
    required String entryTitle,
    required String excerpt,
  }) async {
    _bookmarks.insert(
      0,
      ArchiveBookmark(
        id: 'bm_${DateTime.now().microsecondsSinceEpoch}',
        itemId: item.id,
        itemTitle: item.title,
        mode: item.mode,
        entryTitle: entryTitle,
        excerpt: excerpt.trim(),
        createdAt: DateTime.now(),
      ),
    );
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsBookmarksKey,
      jsonEncode([for (final b in _bookmarks) b.toJson()]),
    );
  }

  Future<void> removeBookmark(String id) async {
    _bookmarks.removeWhere((b) => b.id == id);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsBookmarksKey,
      jsonEncode([for (final b in _bookmarks) b.toJson()]),
    );
  }

  /// Export all saved bookmarks/excerpts as Markdown (inspired by AzukiReader).
  String exportBookmarksMarkdown() {
    if (_bookmarks.isEmpty) return '# 档案摘录\n\n暂无保存的书签与摘录。';
    final buf = StringBuffer('# 档案书签与摘录\n\n');
    for (final bm in _bookmarks) {
      buf.writeln('## ${bm.itemTitle} · ${bm.entryTitle}');
      buf.writeln('- 模式：${bm.mode.label}');
      buf.writeln('- 记录时间：${bm.createdAt.toLocal().toString().substring(0, 16)}');
      buf.writeln('\n> ${bm.excerpt.replaceAll('\n', '\n> ')}\n');
    }
    return buf.toString();
  }

  @override
  void dispose() {
    sourceRepository.removeListener(notifyListeners);
    sourceHealth.removeListener(notifyListeners);
    textProcessor.removeListener(notifyListeners);
    super.dispose();
  }
}
