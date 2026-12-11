import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/media_mode.dart';
import '../models/source_models.dart';
import 'source_importer.dart';

/// Build-time switches separating Personal Preloaded builds from Open-Source Clean builds.
///
/// - Open-source release (default): `personal_bundle.json` is gitignored and absent,
///   so the app starts cleanly with zero third-party URLs and invites users to import
///   their own sources via the in-app Source Hub.
/// - Personal build: place your exported JSON at `assets/sources/personal_bundle.json`
///   (gitignored) or pass `--dart-define=PERSONAL_BUNDLE_URL=https://...` along with
///   `--dart-define=PRELOAD_PERSONAL_SOURCES=true`.
abstract final class SourceBuildConfig {
  static const bool ossCleanBuild = bool.fromEnvironment(
    'OSS_CLEAN_BUILD',
    defaultValue: false,
  );
  static const bool preloadPersonalSources = bool.fromEnvironment(
    'PRELOAD_PERSONAL_SOURCES',
    defaultValue: false,
  );
  static const String personalBundleUrl = String.fromEnvironment(
    'PERSONAL_BUNDLE_URL',
    defaultValue: '',
  );
  static const String personalBundleAssetPath =
      'assets/sources/personal_bundle.json';
  static const String templateBundleAssetPath =
      'assets/sources/example_bundle.template.json';
}

/// Manages all imported sources, subscriptions, personal preloading, and OSS export.
class SourceRepository extends ChangeNotifier {
  SourceRepository({
    SourceImporter? importer,
    AssetBundle? assetBundle,
    bool? enablePersonalPreload,
  }) : _importer = importer ?? SourceImporter(),
       _assetBundle = assetBundle ?? rootBundle,
       _enablePersonalPreload =
           enablePersonalPreload ??
           (!SourceBuildConfig.ossCleanBuild &&
               (SourceBuildConfig.preloadPersonalSources ||
                   SourceBuildConfig.personalBundleUrl.isNotEmpty));

  static const _prefsSourcesKey = 'omni_archive_sources_v1';
  static const _prefsSubsKey = 'omni_archive_subscriptions_v1';
  static const _prefsMatureKey = 'omni_archive_allow_mature_v1';
  static const _prefsPreloadedKey = 'omni_archive_personal_preloaded_v1';

  final SourceImporter _importer;
  final AssetBundle _assetBundle;
  final bool _enablePersonalPreload;

  final List<SourceDefinition> _sources = [];
  final List<SourceSubscription> _subscriptions = [];
  bool _allowMature = false;
  bool _personalBundleDetected = false;
  bool _initialized = false;

  bool get initialized => _initialized;
  bool get allowMature => _allowMature;
  bool get personalBundleDetected => _personalBundleDetected;
  bool get isOpenSourceCleanState =>
      SourceBuildConfig.ossCleanBuild || !_personalBundleDetected;

  List<SourceDefinition> get allSources => List.unmodifiable(_sources);
  List<SourceSubscription> get subscriptions => List.unmodifiable(_subscriptions);

  /// Visible sources honoring the mature/adult gate (same policy as hghub-plugins).
  List<SourceDefinition> visibleSources({MediaMode? mode}) => [
    for (final s in _sources)
      if ((_allowMature || !s.mature) && (mode == null || s.supportsMode(mode)))
        s,
  ];

  List<SourceDefinition> activeSourcesFor(MediaMode mode) => [
    for (final s in visibleSources(mode: mode))
      if (s.enabled) s,
  ];

  Future<void> initialize() async {
    if (_initialized) return;
    final prefs = await SharedPreferences.getInstance();
    _allowMature = prefs.getBool(_prefsMatureKey) ?? false;

    final savedJson = prefs.getString(_prefsSourcesKey);
    if (savedJson != null && savedJson.isNotEmpty) {
      try {
        final list = jsonDecode(savedJson) as List;
        _sources
          ..clear()
          ..addAll(
            list.whereType<Map>().map(
              (m) => SourceDefinition.fromJson(Map<String, dynamic>.from(m)),
            ),
          );
      } catch (_) {
        // Ignore corrupted storage and start clean.
      }
    }

    final subsJson = prefs.getString(_prefsSubsKey);
    if (subsJson != null && subsJson.isNotEmpty) {
      try {
        final list = jsonDecode(subsJson) as List;
        _subscriptions
          ..clear()
          ..addAll(
            list.whereType<Map>().map(
              (m) => SourceSubscription.fromJson(Map<String, dynamic>.from(m)),
            ),
          );
      } catch (_) {
        // Ignore corrupted subscription storage.
      }
    }

    // Attempt personal bundle preload ONLY when explicitly enabled for personal builds.
    final alreadyPreloaded = prefs.getBool(_prefsPreloadedKey) ?? false;
    if (_enablePersonalPreload && !SourceBuildConfig.ossCleanBuild) {
      await _tryLoadPersonalBundle(
        prefs: prefs,
        forceImport: !alreadyPreloaded && _sources.isEmpty,
      );
    }

    _initialized = true;
    notifyListeners();
  }

  Future<void> _tryLoadPersonalBundle({
    required SharedPreferences prefs,
    required bool forceImport,
  }) async {
    try {
      final raw = await _assetBundle.loadString(
        SourceBuildConfig.personalBundleAssetPath,
      );
      if (raw.trim().isNotEmpty) {
        _personalBundleDetected = true;
        if (forceImport || SourceBuildConfig.preloadPersonalSources) {
          final parsed = _importer.parsePayload(raw);
          _mergeSources(
            [
              for (final s in parsed.sources)
                s.copyWith(isPersonalPreload: true),
            ],
          );
          await prefs.setBool(_prefsPreloadedKey, true);
          await _persist();
        }
        return;
      }
    } catch (_) {
      // Expected in open-source clean builds where personal_bundle.json is absent.
    }

    if (SourceBuildConfig.personalBundleUrl.isNotEmpty &&
        (forceImport || SourceBuildConfig.preloadPersonalSources)) {
      try {
        final parsed = await _importer.importFromUrl(
          SourceBuildConfig.personalBundleUrl,
        );
        _personalBundleDetected = true;
        _mergeSources(
          [
            for (final s in parsed.sources) s.copyWith(isPersonalPreload: true),
          ],
          subscription: parsed.subscription,
        );
        await prefs.setBool(_prefsPreloadedKey, true);
        await _persist();
      } catch (_) {
        // Offline or unreachable personal bundle URL; continue gracefully.
      }
    }
  }

  Future<SourceImportResult> importFromText(
    String rawText, {
    String? originUrl,
  }) async {
    final result = _importer.parsePayload(rawText, originUrl: originUrl);
    _mergeSources(
      result.sources,
      subscription: result.subscription,
      extraSubscriptions: result.extraSubscriptions,
    );
    await _persist();
    notifyListeners();
    return result;
  }

  Future<SourceImportResult> importFromUrl(String url) async {
    final result = await _importer.importFromUrl(url);
    _mergeSources(
      result.sources,
      subscription: result.subscription,
      extraSubscriptions: result.extraSubscriptions,
    );
    await _persist();
    notifyListeners();
    return result;
  }

  /// Load the safe, offline RFC-2606 schema template so open-source users can
  /// inspect how all 4 protocols (Wenku8 / Legado / Venera / HGhub) are structured.
  Future<SourceImportResult> importExampleTemplate() async {
    final raw = await _assetBundle.loadString(
      SourceBuildConfig.templateBundleAssetPath,
    );
    return importFromText(raw);
  }

  /// Add or update a dedicated Wenku8 light novel data source configuration.
  Future<SourceDefinition> upsertWenku8Source({
    required String name,
    required String transport,
    required String baseUrl,
    String imageBaseUrl = '',
    String method = 'POST',
    Map<String, String> headers = const {},
  }) async {
    final source = SourceDefinition(
      id: 'wenku8_${baseUrl.isEmpty ? transport : baseUrl.hashCode.abs()}',
      name: name.trim().isEmpty ? '轻小说文库' : name.trim(),
      protocol: SourceProtocol.wenku8,
      mediaModes: const [MediaMode.novel],
      version: '1.0.0',
      author: 'user',
      description: transport == 'native_channel'
          ? '原生运行库通道（org.mewx.wenku8/legacy_api）'
          : 'HTTP 接口：$baseUrl',
      enabled: true,
      defaultHeaders: headers,
      config: {
        'transport': transport,
        'baseUrl': baseUrl.trim(),
        'imageBaseUrl': imageBaseUrl.trim(),
        'method': method,
      },
      importedAt: DateTime.now(),
    );
    _mergeSources([source]);
    await _persist();
    notifyListeners();
    return source;
  }

  Future<SourceImportResult> refreshSubscription(SourceSubscription sub) async {
    final result = await _importer.importFromUrl(sub.url);
    _mergeSources(result.sources, subscription: result.subscription ?? sub);
    await _persist();
    notifyListeners();
    return result;
  }

  Future<void> toggleSourceEnabled(String id, bool enabled) async {
    final idx = _sources.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    _sources[idx] = _sources[idx].copyWith(enabled: enabled);
    await _persist();
    notifyListeners();
  }

  Future<int> setSourcesEnabled(Iterable<String> ids, bool enabled) async {
    final target = ids.toSet();
    if (target.isEmpty) return 0;
    var changed = 0;
    for (var i = 0; i < _sources.length; i++) {
      if (target.contains(_sources[i].id) && _sources[i].enabled != enabled) {
        _sources[i] = _sources[i].copyWith(enabled: enabled);
        changed++;
      }
    }
    if (changed > 0) {
      await _persist();
      notifyListeners();
    }
    return changed;
  }

  Future<void> updateSourceModes(String id, List<MediaMode> modes) async {
    if (modes.isEmpty) return;
    final idx = _sources.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    _sources[idx] = _sources[idx].copyWith(mediaModes: modes);
    await _persist();
    notifyListeners();
  }

  Future<void> removeSource(String id) async {
    _sources.removeWhere((s) => s.id == id);
    await _persist();
    notifyListeners();
  }

  Future<void> removeSubscription(String id) async {
    _subscriptions.removeWhere((s) => s.id == id);
    await _persist();
    notifyListeners();
  }

  Future<void> setAllowMature(bool allow) async {
    if (_allowMature == allow) return;
    _allowMature = allow;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefsMatureKey, allow);
    notifyListeners();
  }

  /// Export all currently imported sources as a `personal_bundle.json` string
  /// (ready for backup or baking into your personal preloaded build).
  String exportPersonalBundleJson({
    String bundleName = 'OmniArchive 个人预置数据源包',
    bool includeMature = false,
  }) {
    final list = [
      for (final s in _sources)
        if (includeMature || !s.mature) s.copyWith(isPersonalPreload: false),
    ];
    final bundle = SourceBundle(
      name: bundleName,
      description: '可放置于 assets/sources/personal_bundle.json（已 gitignore）用于自用预装版，或分享给其他设备一键导入。',
      exportedAt: DateTime.now().toUtc(),
      sources: list,
    );
    return const JsonEncoder.withIndent('  ').convert(bundle.toJson());
  }

  /// Clear all imported sources to test or reset to the clean open-source state.
  Future<void> resetToOpenSourceClean() async {
    _sources.clear();
    _subscriptions.clear();
    await _persist();
    notifyListeners();
  }

  void _mergeSources(
    List<SourceDefinition> incoming, {
    SourceSubscription? subscription,
    List<SourceSubscription> extraSubscriptions = const [],
  }) {
    for (final src in incoming) {
      final idx = _sources.indexWhere((s) => s.id == src.id);
      if (idx >= 0) {
        _sources[idx] = src;
      } else {
        _sources.add(src);
      }
    }
    final allSubs = <SourceSubscription>[
      if (subscription != null) subscription,
      ...extraSubscriptions,
    ];
    for (final sub in allSubs) {
      final idx = _subscriptions.indexWhere((s) => s.url == sub.url);
      if (idx >= 0) {
        _subscriptions[idx] = sub;
      } else {
        _subscriptions.add(sub);
      }
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsSourcesKey,
      jsonEncode([for (final s in _sources) s.toJson()]),
    );
    await prefs.setString(
      _prefsSubsKey,
      jsonEncode([for (final s in _subscriptions) s.toJson()]),
    );
  }
}
