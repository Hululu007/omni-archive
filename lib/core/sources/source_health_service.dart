import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/media_mode.dart';
import '../models/source_models.dart';
import 'media_runtime_client.dart';

enum SourceHealthStatus { untested, healthy, degraded, broken }

/// Per-source telemetry & circuit-breaker snapshot inspired by:
/// - 动漫共和国 `HeartbeatProber` / `FirmBreaker` / `RoutedAttempt`
/// - 笔书阁 `CheckSourceService`
@immutable
class SourceHealthRecord {
  const SourceHealthRecord({
    required this.sourceId,
    this.status = SourceHealthStatus.untested,
    this.latencyMs,
    this.lastItemCount,
    this.consecutiveFailures = 0,
    this.circuitOpenUntil,
    this.lastError,
    this.checkedAt,
  });

  final String sourceId;
  final SourceHealthStatus status;
  final int? latencyMs;
  final int? lastItemCount;
  final int consecutiveFailures;
  final DateTime? circuitOpenUntil;
  final String? lastError;
  final DateTime? checkedAt;

  bool get isCircuitOpen =>
      circuitOpenUntil != null && DateTime.now().isBefore(circuitOpenUntil!);

  /// Lower score = higher priority when aggregating or auto-switching sources.
  int get routingPriority {
    if (isCircuitOpen || status == SourceHealthStatus.broken) return 100000;
    if (status == SourceHealthStatus.degraded) return 50000 + (latencyMs ?? 3000);
    if (status == SourceHealthStatus.healthy) return latencyMs ?? 500;
    return 10000; // Untested sources sit between proven healthy and degraded.
  }

  String get badgeLabel {
    switch (status) {
      case SourceHealthStatus.untested:
        return '未检测';
      case SourceHealthStatus.healthy:
        final ms = latencyMs != null ? '${latencyMs}ms' : 'OK';
        final cnt = lastItemCount != null ? ' · $lastItemCount项' : '';
        return '$ms$cnt';
      case SourceHealthStatus.degraded:
        final ms = latencyMs != null ? '${latencyMs}ms' : '';
        return '空结果${ms.isNotEmpty ? ' ($ms)' : ''}';
      case SourceHealthStatus.broken:
        return isCircuitOpen ? '熔断冷却中' : '不可用';
    }
  }

  Map<String, dynamic> toJson() => {
    'id': sourceId,
    'st': status.name,
    if (latencyMs != null) 'ms': latencyMs,
    if (lastItemCount != null) 'cnt': lastItemCount,
    'fail': consecutiveFailures,
    if (circuitOpenUntil != null) 'co': circuitOpenUntil!.toIso8601String(),
    if (lastError != null && lastError!.isNotEmpty) 'err': lastError,
    if (checkedAt != null) 'at': checkedAt!.toIso8601String(),
  };

  static SourceHealthRecord? fromJson(Map<String, dynamic> m) {
    final id = m['id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final stName = m['st']?.toString() ?? 'untested';
    final status = SourceHealthStatus.values.firstWhere(
      (s) => s.name == stName,
      orElse: () => SourceHealthStatus.untested,
    );
    return SourceHealthRecord(
      sourceId: id,
      status: status,
      latencyMs: (m['ms'] as num?)?.toInt(),
      lastItemCount: (m['cnt'] as num?)?.toInt(),
      consecutiveFailures: (m['fail'] as num?)?.toInt() ?? 0,
      circuitOpenUntil: DateTime.tryParse(m['co']?.toString() ?? ''),
      lastError: m['err']?.toString(),
      checkedAt: DateTime.tryParse(m['at']?.toString() ?? ''),
    );
  }
}

/// Manages source health probing, latency scoring, and circuit-breaking across all 4 protocols.
class SourceHealthService extends ChangeNotifier {
  static const _prefsKey = 'omni_archive_source_health_v1';
  static const Duration _baseCooldown = Duration(minutes: 3);

  final Map<String, SourceHealthRecord> _records = {};
  bool _persisting = false;
  bool _persistDirty = false;
  bool _initialized = false;
  bool _probingAll = false;
  int _probedCount = 0;
  int _probeTotal = 0;

  bool get probingAll => _probingAll;
  int get probedCount => _probedCount;
  int get probeTotal => _probeTotal;

  /// Restores persisted latency & failure telemetry so fastest proven sources
  /// stay ranked #1 immediately on cold start instead of re-hitting slow/dead sites.
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final now = DateTime.now();
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final rec = SourceHealthRecord.fromJson(
          Map<String, dynamic>.from(entry),
        );
        if (rec == null) continue;
        // Drop stale records older than 7 days
        if (rec.checkedAt != null &&
            now.difference(rec.checkedAt!) > const Duration(days: 7)) {
          continue;
        }
        _records[rec.sourceId] = rec;
      }
    } catch (_) {}
  }

  void _schedulePersist() {
    if (_persisting) {
      _persistDirty = true;
      return;
    }
    unawaited(_persistNow());
  }

  Future<void> _persistNow() async {
    if (_persisting) {
      _persistDirty = true;
      return;
    }
    _persisting = true;
    try {
      do {
        _persistDirty = false;
        final prefs = await SharedPreferences.getInstance();
        final payload = [
          for (final r in _records.values.take(600)) r.toJson(),
        ];
        await prefs.setString(_prefsKey, jsonEncode(payload));
      } while (_persistDirty);
    } catch (_) {
    } finally {
      _persisting = false;
    }
  }

  SourceHealthRecord recordFor(String sourceId) =>
      _records[sourceId] ?? SourceHealthRecord(sourceId: sourceId);

  void recordSuccess(
    String sourceId, {
    required int latencyMs,
    required int itemCount,
  }) {
    _records[sourceId] = SourceHealthRecord(
      sourceId: sourceId,
      status: itemCount > 0
          ? SourceHealthStatus.healthy
          : SourceHealthStatus.degraded,
      latencyMs: latencyMs,
      lastItemCount: itemCount,
      consecutiveFailures: 0,
      circuitOpenUntil: null,
      lastError: null,
      checkedAt: DateTime.now(),
    );
    _schedulePersist();
    notifyListeners();
  }

  void recordFailure(
    String sourceId, {
    required String error,
    int? latencyMs,
  }) {
    final prev = _records[sourceId];
    final failures = (prev?.consecutiveFailures ?? 0) + 1;
    // Open circuit after 2 consecutive failures (or immediate network hard failure)
    // with exponential backoff capped at 12 minutes.
    final cooldownMultiplier = failures >= 2 ? (1 << (failures - 2).clamp(0, 2)) : 0;
    final openUntil = cooldownMultiplier > 0
        ? DateTime.now().add(_baseCooldown * cooldownMultiplier)
        : null;
    _records[sourceId] = SourceHealthRecord(
      sourceId: sourceId,
      status: SourceHealthStatus.broken,
      latencyMs: latencyMs,
      lastItemCount: 0,
      consecutiveFailures: failures,
      circuitOpenUntil: openUntil,
      lastError: error,
      checkedAt: DateTime.now(),
    );
    _schedulePersist();
    notifyListeners();
  }

  void resetAll() {
    _records.clear();
    _schedulePersist();
    notifyListeners();
  }

  /// Sorts sources by health status & measured latency, optionally deprioritizing
  /// or skipping open-circuit broken sources when healthy alternatives exist.
  List<SourceDefinition> rankSources(
    List<SourceDefinition> sources, {
    bool skipOpenCircuitWhenAlternativesExist = true,
  }) {
    final ranked = [...sources]
      ..sort((a, b) {
        final pa = recordFor(a.id).routingPriority;
        final pb = recordFor(b.id).routingPriority;
        return pa.compareTo(pb);
      });

    if (!skipOpenCircuitWhenAlternativesExist) return ranked;
    final nonTripped = [
      for (final s in ranked)
        if (!recordFor(s.id).isCircuitOpen) s,
    ];
    return nonTripped.isNotEmpty ? nonTripped : ranked;
  }

  /// Probe a single source against live runtime (`fetchFeed` or fallback probe) and record latency.
  Future<SourceHealthRecord> probeSource(
    SourceDefinition source, {
    required MediaRuntimeClient runtime,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final mode = source.mediaModes.isNotEmpty
          ? source.mediaModes.first
          : MediaMode.video;
      final res = await runtime
          .fetchFeed(source, mode: mode)
          .timeout(const Duration(seconds: 6));
      sw.stop();
      recordSuccess(
        source.id,
        latencyMs: sw.elapsedMilliseconds,
        itemCount: res.items.length,
      );
    } catch (e) {
      sw.stop();
      recordFailure(
        source.id,
        latencyMs: sw.elapsedMilliseconds,
        error: e.toString().replaceFirst('FormatException: ', ''),
      );
    }
    return recordFor(source.id);
  }

  /// Concurrently probes all enabled non-template sources using a true
  /// non-blocking worker pool (no slow-source batch stalls!).
  Future<({int healthy, int degraded, int broken})> probeAll(
    List<SourceDefinition> sources, {
    required MediaRuntimeClient runtime,
    int concurrency = 10,
  }) async {
    if (_probingAll) return (healthy: 0, degraded: 0, broken: 0);
    _probingAll = true;
    _probedCount = 0;
    _probeTotal = sources.length;
    notifyListeners();

    var healthy = 0;
    var degraded = 0;
    var broken = 0;
    var nextIndex = 0;

    try {
      Future<void> worker() async {
        while (true) {
          if (nextIndex >= sources.length) return;
          final src = sources[nextIndex++];
          final rec = await probeSource(src, runtime: runtime);
          if (rec.status == SourceHealthStatus.healthy) {
            healthy++;
          } else if (rec.status == SourceHealthStatus.degraded) {
            degraded++;
          } else {
            broken++;
          }
          _probedCount++;
          notifyListeners();
        }
      }

      final workerCount =
          sources.length < concurrency ? sources.length : concurrency;
      await Future.wait([for (var w = 0; w < workerCount; w++) worker()]);
      await _persistNow();
    } finally {
      _probingAll = false;
      notifyListeners();
    }
    return (healthy: healthy, degraded: degraded, broken: broken);
  }
}
