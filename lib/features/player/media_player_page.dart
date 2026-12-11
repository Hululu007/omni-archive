import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../core/models/archive_item.dart';
import '../../core/models/media_mode.dart';
import '../../core/models/source_models.dart';
import '../../core/sources/hpp_runtime_client.dart';
import '../../core/sources/native_direct_runtime.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';
import '../../widgets/archive_disc_carousel.dart';
import 'web_video_surface.dart';

/// Unified Single-Page Cinema & Anime Watch Screen (大师兄影视 style):
/// - Real VideoPlayer position / duration / buffered progress bar with smooth scrubbing
/// - True landscape fullscreen mode (`immersiveSticky`), screen lock, aspect fit toggle,
///   playback speed selector (0.5x–2.0x), double-tap ±10s / play-pause, and in-fullscreen
///   episode & source drawers
/// - Built-in cross-source 「切换播放源」 bar + multi-line routes + 正序/倒序 24-ep grid
class MediaPlayerPage extends StatefulWidget {
  const MediaPlayerPage({
    super.key,
    required this.controller,
    required this.itemId,
    this.initialLineIndex = 0,
    this.initialEpisodeIndex = 0,
  });

  final AppController controller;
  final String itemId;
  final int initialLineIndex;
  final int initialEpisodeIndex;

  @override
  State<MediaPlayerPage> createState() => _MediaPlayerPageState();
}

class _MediaPlayerPageState extends State<MediaPlayerPage>
    with SingleTickerProviderStateMixin {
  static const int _segmentSize = 24;
  static const List<double> _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  late int _lineIndex;
  late int _episodeIndex;
  bool _playing = true;
  double _speed = 1.0;
  int _webSkipTrigger = 0;

  // Offline sample clock (only used when item.isSample)
  double _simulatedSeconds = 162;
  static const double _simulatedTotal = 1440;

  // Real VideoPlayer position / duration / buffer state
  int _videoPositionMs = 0;
  int _videoDurationMs = 0;
  int _videoBufferedMs = 0;
  bool _videoBuffering = false;
  bool _isScrubbing = false;
  double _scrubMs = 0;
  int _lastTickUiMs = 0;
  bool _autoAdvanced = false;

  // Cinema HUD, Fullscreen, Fit & Gesture Feedback
  bool _isFullscreen = false;
  bool _controlsVisible = true;
  bool _screenLocked = false;
  bool _fitCover = false;
  String? _stageFeedback;
  Timer? _hudHideTimer;
  Timer? _feedbackTimer;

  // Playback diagnostics & fallback trail
  final List<String> _diagnosticLog = [];
  int? _lastResolveMs;

  // Cross-source switching & detail cache
  String? _activeSourceId;
  String? _activeRemoteId;
  List<PlaybackSourceCandidate> _candidates = const [];
  final Map<String, MediaArchiveItem> _detailBySourceId = {};
  bool _loadingDetail = false;
  String? _detailError;
  bool _searchingAlternates = false;

  // Episode grid controls
  bool _reverseOrder = false;
  int _segmentIndex = 0;
  bool _showSynopsis = false;

  // Playback stream state
  bool _resolvingStream = false;
  List<HppPlaybackStream> _resolvedStreams = const [];
  int _selectedStreamIndex = 0;
  VideoPlayerController? _videoController;
  String? _videoError;
  Timer? _simTimer;
  int _requestToken = 0;
  late final AnimationController _discSpin;

  @override
  void initState() {
    super.initState();
    _lineIndex = widget.initialLineIndex;
    _episodeIndex = widget.initialEpisodeIndex;
    _discSpin = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    );
    unawaited(_discSpin.repeat());
    unawaited(Future<void>.microtask(_bootstrap));
  }

  void _recordDiag(String line) {
    final ts = DateTime.now().toIso8601String().substring(11, 19);
    _diagnosticLog.insert(0, '[$ts] $line');
    if (_diagnosticLog.length > 24) _diagnosticLog.removeLast();
  }

  void _showStageFeedback(String text) {
    _feedbackTimer?.cancel();
    if (!mounted) return;
    setState(() => _stageFeedback = text);
    _feedbackTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) setState(() => _stageFeedback = null);
    });
  }

  void _scheduleHudAutoHide() {
    _hudHideTimer?.cancel();
    if (!_controlsVisible || !_playing || _isScrubbing || _screenLocked) return;
    _hudHideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _playing && !_isScrubbing) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    if (_screenLocked) {
      setState(() => _controlsVisible = !_controlsVisible);
      if (_controlsVisible) _scheduleHudAutoHide();
      return;
    }
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) {
      _scheduleHudAutoHide();
    } else {
      _hudHideTimer?.cancel();
    }
  }

  Future<void> _enterFullscreen() async {
    if (_isFullscreen) return;
    setState(() {
      _isFullscreen = true;
      _controlsVisible = true;
    });
    if (!kIsWeb) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    _scheduleHudAutoHide();
  }

  Future<void> _exitFullscreen() async {
    if (!_isFullscreen) return;
    setState(() {
      _isFullscreen = false;
      _screenLocked = false;
      _controlsVisible = true;
    });
    await _restoreSystemChrome();
  }

  Future<void> _restoreSystemChrome() async {
    if (kIsWeb) return;
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  Future<void> _bootstrap() async {
    if (!mounted) return;
    final item = widget.controller.findById(widget.itemId);
    if (item == null) return;

    final initialCandidates = <PlaybackSourceCandidate>[];
    if (item.remoteId != null && item.remoteId!.isNotEmpty) {
      initialCandidates.add(
        PlaybackSourceCandidate(
          sourceId: item.sourceId,
          sourceLabel: item.sourceLabel,
          remoteId: item.remoteId!,
          title: item.title,
          badge: item.badge,
        ),
      );
    }
    for (final alt in item.alternateSources) {
      if (!initialCandidates.any((c) => c.sourceId == alt.sourceId)) {
        initialCandidates.add(alt);
      }
    }

    setState(() {
      _activeSourceId = item.sourceId;
      _activeRemoteId = item.remoteId;
      _candidates = initialCandidates;
    });
    _recordDiag('打开剧集「${item.title}」· 初始源 ${item.sourceLabel}');

    // Public metadata catalog card (Bangumi 新番表 / 豆瓣热榜):
    if (item.sourceId.startsWith('public_')) {
      final availableSources = widget.controller.allPlaybackSwitchSources(
        item.mode,
      );
      if (availableSources.isEmpty) {
        setState(() {
          _detailError =
              '「${item.sourceLabel}」仅提供高清片单；请先在「源库」导入影视/动漫源（TVBox / 苹果 CMS / Kazumi / HGhub），点开即可自动匹配播放线路。';
        });
        return;
      }
      setState(() {
        _loadingDetail = true;
        _searchingAlternates = true;
        _detailError = null;
      });
      _recordDiag('正在极速匹配「${item.title}」的播放线路...');
      var startedPlayback = false;
      try {
        final matched = await widget.controller.mediaRuntime
            .findAlternateSourcesForTitle(
              availableSources,
              title: item.title,
              mode: item.mode,
              maxSources: 20,
              concurrency: 8,
              stopAfterMatches: 5,
              perSourceTimeout: const Duration(seconds: 5),
              isCancelled: () => !mounted,
              onMatch: (partial) {
                if (!mounted) return;
                setState(() => _candidates = partial);
                if (!startedPlayback && partial.isNotEmpty) {
                  startedPlayback = true;
                  widget.controller.addImportedItem(
                    item.copyWith(alternateSources: partial),
                  );
                  unawaited(_loadSourceDetailAndPlay(partial.first));
                }
              },
            );
        if (!mounted) return;
        setState(() {
          _searchingAlternates = false;
          if (!startedPlayback) _loadingDetail = false;
          _candidates = matched;
        });
        if (matched.isEmpty) {
          setState(() {
            _detailError =
                '在已导入的 ${availableSources.length} 个源中暂未匹配到《${item.title}》，可在搜索页更换关键词或在「源库」导入更多源。';
          });
          return;
        }
        widget.controller.addImportedItem(
          item.copyWith(alternateSources: matched),
        );
        if (!startedPlayback) {
          await _loadSourceDetailAndPlay(matched.first);
        }
      } catch (e) {
        if (!mounted || startedPlayback) return;
        setState(() {
          _loadingDetail = false;
          _searchingAlternates = false;
          _detailError = '匹配播放源失败：$e';
        });
      }
      return;
    }

    if (!item.isSample && item.remoteId != null) {
      unawaited(_discoverAlternateSources(item));
    }

    if (item.detailLoaded && item.lines.isNotEmpty) {
      _detailBySourceId[item.sourceId] = item;
      await _loadCurrentEpisode();
    } else if (item.remoteId != null && item.remoteId!.isNotEmpty) {
      await _loadSourceDetailAndPlay(
        PlaybackSourceCandidate(
          sourceId: item.sourceId,
          sourceLabel: item.sourceLabel,
          remoteId: item.remoteId!,
          title: item.title,
          badge: item.badge,
        ),
      );
    } else {
      await _loadCurrentEpisode();
    }
  }

  Future<void> _discoverAlternateSources(
    MediaArchiveItem item, {
    bool forceRefresh = false,
  }) async {
    if (_searchingAlternates) return;
    final allSources = widget.controller.allPlaybackSwitchSources(item.mode);
    final exclude = forceRefresh
        ? <String>{if (_activeSourceId != null) _activeSourceId!}
        : {for (final c in _candidates) c.sourceId};
    final remaining = [
      for (final s in allSources)
        if (!exclude.contains(s.id)) s,
    ];
    if (remaining.isEmpty) return;

    if (mounted) setState(() => _searchingAlternates = true);
    try {
      final found = await widget.controller.mediaRuntime
          .findAlternateSourcesForTitle(
            remaining,
            title: item.title,
            mode: item.mode,
            excludeSourceIds: exclude,
            isCancelled: () => !mounted,
          );
      if (!mounted) return;
      final merged = [..._candidates];
      for (final c in found) {
        if (!merged.any((e) => e.sourceId == c.sourceId)) {
          merged.add(c);
        }
      }
      setState(() {
        _candidates = merged;
        _searchingAlternates = false;
      });
      widget.controller.addImportedItem(item.copyWith(alternateSources: merged));
    } catch (_) {
      if (mounted) setState(() => _searchingAlternates = false);
    }
  }

  Future<void> _loadSourceDetailAndPlay(
    PlaybackSourceCandidate candidate, {
    bool forceRefresh = false,
  }) async {
    final baseItem = widget.controller.findById(widget.itemId);
    if (baseItem == null) return;

    final token = ++_requestToken;
    setState(() {
      _activeSourceId = candidate.sourceId;
      _activeRemoteId = candidate.remoteId;
      _lineIndex = 0;
      _detailError = null;
      _videoError = null;
    });

    if (!forceRefresh && _detailBySourceId.containsKey(candidate.sourceId)) {
      final cached = _detailBySourceId[candidate.sourceId]!;
      _clampEpisodeFor(cached);
      await _loadCurrentEpisode();
      return;
    }

    final source = widget.controller.findSourceById(candidate.sourceId);
    if (source == null || source.protocol == SourceProtocol.local) {
      await _loadCurrentEpisode();
      return;
    }

    setState(() {
      _loadingDetail = true;
      _resolvedStreams = const [];
    });

    try {
      final probe = baseItem.copyWith(
        sourceId: candidate.sourceId,
        sourceLabel: candidate.sourceLabel,
        remoteId: candidate.remoteId,
        detailLoaded: false,
      );
      final detailed = await widget.controller.mediaRuntime.fetchDetail(
        source,
        probe,
      );
      if (!mounted || token != _requestToken) return;
      _detailBySourceId[candidate.sourceId] = detailed;

      if (!baseItem.detailLoaded || candidate.sourceId == baseItem.sourceId) {
        widget.controller.addImportedItem(
          detailed.copyWith(
            sourceId: baseItem.sourceId,
            sourceLabel: baseItem.sourceLabel,
            remoteId: baseItem.remoteId,
            alternateSources: _candidates,
          ),
        );
      }

      setState(() {
        _loadingDetail = false;
        _detailError = detailed.lines.isEmpty
            ? '「${candidate.sourceLabel}」暂未解析到可播放选集，请切换其他播放源。'
            : null;
      });
      _clampEpisodeFor(detailed);
      if (detailed.lines.isNotEmpty) {
        await _loadCurrentEpisode();
      }
    } catch (e) {
      if (!mounted || token != _requestToken) return;
      setState(() {
        _loadingDetail = false;
        _detailError =
            '「${candidate.sourceLabel}」加载剧集失败：${e.toString().replaceFirst('FormatException: ', '')}';
      });
    }
  }

  void _clampEpisodeFor(MediaArchiveItem activeItem) {
    final lines = activeItem.lines;
    if (lines.isEmpty) return;
    final safeLine = _lineIndex.clamp(0, lines.length - 1);
    final entries = lines[safeLine].entries;
    if (entries.isEmpty) return;
    final clampedEp = _episodeIndex.clamp(0, entries.length - 1);
    if (mounted) {
      setState(() {
        _lineIndex = safeLine;
        _episodeIndex = clampedEp;
        _segmentIndex = clampedEp ~/ _segmentSize;
      });
    }
  }

  MediaArchiveItem? _activeDetailedItem(MediaArchiveItem? baseItem) {
    if (baseItem == null) return null;
    final sid = _activeSourceId ?? baseItem.sourceId;
    return _detailBySourceId[sid] ?? baseItem;
  }

  MediaEntry? _currentEntry(MediaArchiveItem? activeItem) {
    if (activeItem == null || activeItem.lines.isEmpty) return null;
    final line =
        activeItem.lines[_lineIndex.clamp(0, activeItem.lines.length - 1)];
    if (line.entries.isEmpty) return null;
    return line.entries[_episodeIndex.clamp(0, line.entries.length - 1)];
  }

  void _disposeVideoController() {
    final ctrl = _videoController;
    _videoController = null;
    if (ctrl != null) {
      ctrl.removeListener(_onVideoControllerTick);
      unawaited(ctrl.dispose());
    }
  }

  void _onVideoControllerTick() {
    final ctrl = _videoController;
    if (ctrl == null || !mounted) return;
    final v = ctrl.value;
    if (v.hasError && _videoError == null) {
      setState(() {
        _videoError = '视频解码或流播放出错：${v.errorDescription ?? '请尝试切换播放源'}';
        _videoBuffering = false;
      });
      return;
    }

    final posMs = v.position.inMilliseconds;
    final durMs = v.duration.inMilliseconds;
    var bufMs = 0;
    if (v.buffered.isNotEmpty) {
      bufMs = v.buffered.last.end.inMilliseconds;
    }

    // Auto-advance to next episode when current episode finishes cleanly
    if (durMs > 10000 &&
        posMs >= durMs - 600 &&
        !v.isPlaying &&
        !_isScrubbing &&
        !_autoAdvanced) {
      _autoAdvanced = true;
      _playNextEpisodeIfAvailable();
      return;
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final stateChanged =
        v.isPlaying != _playing ||
        v.isBuffering != _videoBuffering ||
        (durMs > 0 && _videoDurationMs == 0);
    if (stateChanged || nowMs - _lastTickUiMs >= 250) {
      _lastTickUiMs = nowMs;
      setState(() {
        _videoPositionMs = posMs;
        if (durMs > 0) _videoDurationMs = durMs;
        _videoBufferedMs = bufMs;
        _videoBuffering = v.isBuffering;
        _playing = v.isPlaying;
      });
    }
  }

  void _playNextEpisodeIfAvailable() {
    final baseItem = widget.controller.findById(widget.itemId);
    final activeItem = _activeDetailedItem(baseItem);
    if (baseItem == null || activeItem == null || activeItem.lines.isEmpty) {
      return;
    }
    final entries =
        activeItem.lines[_lineIndex.clamp(0, activeItem.lines.length - 1)]
            .entries;
    if (_episodeIndex + 1 >= entries.length) return;
    _selectEpisode(baseItem, _episodeIndex + 1);
  }

  void _selectEpisode(MediaArchiveItem baseItem, int epIndex) {
    setState(() {
      _episodeIndex = epIndex;
      _segmentIndex = epIndex ~/ _segmentSize;
    });
    widget.controller.updateProgress(baseItem.id, entryIndex: epIndex);
    unawaited(_loadCurrentEpisode());
  }

  Future<void> _loadCurrentEpisode() async {
    _simTimer?.cancel();
    _disposeVideoController();
    final token = ++_requestToken;

    if (mounted) {
      setState(() {
        _videoError = null;
        _resolvedStreams = const [];
        _selectedStreamIndex = 0;
        _videoPositionMs = 0;
        _videoDurationMs = 0;
        _videoBufferedMs = 0;
        _videoBuffering = false;
        _isScrubbing = false;
        _autoAdvanced = false;
        _playing = true;
      });
    }

    final baseItem = widget.controller.findById(widget.itemId);
    final activeItem = _activeDetailedItem(baseItem);
    final entry = _currentEntry(activeItem);
    if (baseItem == null || activeItem == null || entry == null) return;

    // 1. Direct playable stream URL already present on entry (.m3u8 / .mp4)
    final rawEntryUrl = entry.streamUrl ?? '';
    final isDirectPlayable =
        rawEntryUrl.startsWith('/') ||
        NativeDirectRuntime.isDirectPlayableStreamUrl(rawEntryUrl);
    if (rawEntryUrl.isNotEmpty && isDirectPlayable) {
      final format = rawEntryUrl.toLowerCase().contains('m3u8') ? 'hls' : 'mp4';
      setState(() {
        _resolvedStreams = [
          HppPlaybackStream(
            playUrl: rawEntryUrl,
            rawUrl: rawEntryUrl,
            format: format,
            headers: entry.streamHeaders,
            label: entry.lineName,
          ),
        ];
      });
      if (!kIsWeb) {
        _initNativeVideo(_resolvedStreams.first);
      }
      return;
    }

    // 2. Remote HGhub / Kazumi / XBPQ / HTML play-page -> resolve or WebView-sniff
    final activeSrcId = _activeSourceId ?? activeItem.sourceId;
    final activeRemId = _activeRemoteId ?? activeItem.remoteId;
    final source = widget.controller.findSourceById(activeSrcId);
    final needsSniff =
        source != null &&
        (source.protocol == SourceProtocol.hghubHpp ||
            source.protocol == SourceProtocol.kazumi ||
            (source.protocol == SourceProtocol.macCms &&
                rawEntryUrl.startsWith('http')));
    if (needsSniff && activeRemId != null && activeRemId.isNotEmpty) {
      setState(() => _resolvingStream = true);
      final sw = Stopwatch()..start();
      try {
        final streams = await widget.controller.mediaRuntime
            .resolveVideoPlayback(
              source,
              mediaId: activeRemId,
              episodeId: rawEntryUrl.startsWith('http')
                  ? rawEntryUrl
                  : entry.id,
            );
        sw.stop();
        if (!mounted || token != _requestToken) return;
        if (streams.isEmpty) {
          widget.controller.sourceHealth.recordFailure(
            source.id,
            latencyMs: sw.elapsedMilliseconds,
            error: '解析返回空流',
          );
          _recordDiag('源「${source.name}」解析空流 (${sw.elapsedMilliseconds}ms)');
          setState(() {
            _resolvingStream = false;
            _lastResolveMs = sw.elapsedMilliseconds;
            _videoError = '「${source.name}」该集未解析到播放流，请切换其他播放源或线路。';
          });
          return;
        }
        widget.controller.sourceHealth.recordSuccess(
          source.id,
          latencyMs: sw.elapsedMilliseconds,
          itemCount: streams.length,
        );
        _recordDiag(
          '源「${source.name}」解析成功 · ${streams.first.format.toUpperCase()} (${sw.elapsedMilliseconds}ms)',
        );
        setState(() {
          _resolvingStream = false;
          _lastResolveMs = sw.elapsedMilliseconds;
          _resolvedStreams = streams;
          _selectedStreamIndex = 0;
          _playing = true;
        });
        if (!kIsWeb) {
          _initNativeVideo(streams.first);
        }
      } catch (e) {
        sw.stop();
        if (!mounted || token != _requestToken) return;
        final msg = e.toString().replaceFirst('FormatException: ', '');
        widget.controller.sourceHealth.recordFailure(
          source.id,
          latencyMs: sw.elapsedMilliseconds,
          error: msg,
        );
        _recordDiag('源「${source.name}」失败 ($msg)');
        setState(() {
          _resolvingStream = false;
          _lastResolveMs = sw.elapsedMilliseconds;
          _videoError = '「${source.name}」解析失败：$msg';
        });
      }
      return;
    }

    // 3. Offline sample item -> simulated optical disc playback timer
    _simTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || !_playing || _isScrubbing) return;
      setState(() {
        _simulatedSeconds = (_simulatedSeconds + _speed).clamp(
          0,
          _simulatedTotal,
        );
      });
    });
  }

  void _switchToNextSource() {
    if (_candidates.length < 2) return;
    final curIdx = _candidates.indexWhere((c) => c.sourceId == _activeSourceId);
    final next = _candidates[(curIdx + 1) % _candidates.length];
    unawaited(_loadSourceDetailAndPlay(next));
  }

  void _initNativeVideo(HppPlaybackStream stream) {
    _disposeVideoController();
    final url = stream.rawUrl.isNotEmpty ? stream.rawUrl : stream.playUrl;
    final ctrl = VideoPlayerController.networkUrl(
      Uri.parse(url),
      httpHeaders: stream.headers,
    );
    _videoController = ctrl;
    ctrl.addListener(_onVideoControllerTick);
    setState(() {
      _videoBuffering = true;
      _videoPositionMs = 0;
      _videoDurationMs = 0;
      _videoBufferedMs = 0;
      _autoAdvanced = false;
    });
    unawaited(
      ctrl
          .initialize()
          .then((_) {
            if (!mounted || _videoController != ctrl) return;
            unawaited(ctrl.setPlaybackSpeed(_speed));
            if (_playing) unawaited(ctrl.play());
            setState(() {
              _videoDurationMs = ctrl.value.duration.inMilliseconds;
              _videoPositionMs = ctrl.value.position.inMilliseconds;
              _videoBuffering = ctrl.value.isBuffering;
            });
            _scheduleHudAutoHide();
          })
          .catchError((Object e) {
            if (!mounted || _videoController != ctrl) return;
            setState(() {
              _videoBuffering = false;
              _videoError = '原生播放器初始化失败：$e';
            });
          }),
    );
  }

  void _togglePlay() {
    final next = !_playing;
    setState(() => _playing = next);
    if (next) {
      unawaited(_discSpin.repeat());
      unawaited(_videoController?.play());
      _scheduleHudAutoHide();
    } else {
      _discSpin.stop();
      unawaited(_videoController?.pause());
      _hudHideTimer?.cancel();
    }
  }

  void _seekRelative(int deltaSeconds) {
    final ctrl = _videoController;
    if (ctrl != null && ctrl.value.isInitialized) {
      final totalMs = ctrl.value.duration.inMilliseconds;
      final curMs = ctrl.value.position.inMilliseconds;
      final nextMs = (curMs + deltaSeconds * 1000).clamp(
        0,
        totalMs > 0 ? totalMs : curMs + deltaSeconds * 1000,
      );
      unawaited(ctrl.seekTo(Duration(milliseconds: nextMs)));
      setState(() => _videoPositionMs = nextMs);
    } else if (!kIsWeb) {
      setState(() {
        _simulatedSeconds = (_simulatedSeconds + deltaSeconds).clamp(
          0,
          _simulatedTotal,
        );
      });
    }
    _showStageFeedback(
      deltaSeconds > 0 ? '快进 +${deltaSeconds}s' : '快退 ${deltaSeconds}s',
    );
  }

  void _skipIntro() {
    if (kIsWeb && _resolvedStreams.isNotEmpty) {
      setState(() => _webSkipTrigger++);
    } else {
      _seekRelative(85);
    }
    _showStageFeedback('已跳过片头 +85s');
  }

  void _setSpeed(double nextSpeed) {
    setState(() => _speed = nextSpeed);
    unawaited(_videoController?.setPlaybackSpeed(nextSpeed));
    _showStageFeedback('倍速 ${nextSpeed}x');
    _scheduleHudAutoHide();
  }

  void _openSpeedSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1D1D1B),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ArchiveCode(
                'PLAYBACK SPEED / 倍速播放',
                color: ArchiveDesign.darkMuted,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final s in _speeds)
                    ChoiceChip(
                      label: Text(
                        '${s}x',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      selected: (_speed - s).abs() < 0.01,
                      onSelected: (_) {
                        Navigator.pop(ctx);
                        _setSpeed(s);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openFullscreenEpisodesSheet(
    MediaArchiveItem baseItem,
    List<MediaEntry> entries,
    int safeEpIdx,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF181816),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ArchiveCode(
                    'EPISODES / 选集 (${entries.length})',
                    color: ArchiveDesign.darkMuted,
                  ),
                  const Spacer(),
                  if (_candidates.length > 1)
                    TextButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _openFullscreenSourcesSheet();
                      },
                      child: const Text(
                        '切换播放源',
                        style: TextStyle(
                          color: ArchiveDesign.milk,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Flexible(
                child: GridView.builder(
                  shrinkWrap: true,
                  itemCount: entries.length,
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 112,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 2.4,
                  ),
                  itemBuilder: (_, i) {
                    final active = i == safeEpIdx;
                    return Material(
                      color: active
                          ? ArchiveDesign.milk
                          : const Color(0xFF252522),
                      borderRadius: BorderRadius.circular(5),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(5),
                        onTap: () {
                          Navigator.pop(ctx);
                          _selectEpisode(baseItem, i);
                        },
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              entries[i].title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: active
                                    ? ArchiveDesign.ink
                                    : ArchiveDesign.milk,
                              ),
                            ),
                          ),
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

  void _openFullscreenSourcesSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF181816),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ArchiveCode(
                'SWITCH SOURCE / 切换播放源',
                color: ArchiveDesign.darkMuted,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final cand in _candidates)
                    _SourceSwitchPill(
                      label: cand.sourceLabel,
                      badge: cand.badge,
                      selected: cand.sourceId == _activeSourceId,
                      onTap: () {
                        Navigator.pop(ctx);
                        unawaited(_loadSourceDetailAndPlay(cand));
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatDurationMs(int ms) {
    final totalSec = (ms / 1000).floor().clamp(0, 86400 * 10);
    final hrs = totalSec ~/ 3600;
    final mins = (totalSec % 3600) ~/ 60;
    final secs = totalSec % 60;
    final mStr = mins.toString().padLeft(2, '0');
    final sStr = secs.toString().padLeft(2, '0');
    if (hrs > 0) {
      return '${hrs.toString().padLeft(2, '0')}:$mStr:$sStr';
    }
    return '$mStr:$sStr';
  }

  void _openDiagnosticsSheet(
    String activeSourceName,
    HppPlaybackStream? activeStream,
  ) {
    final healthRec = _activeSourceId != null
        ? widget.controller.sourceHealth.recordFor(_activeSourceId!)
        : null;
    final streamUrl = activeStream?.rawUrl.isNotEmpty == true
        ? activeStream!.rawUrl
        : (activeStream?.playUrl ?? '');

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1D1D1B),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ArchiveCode(
                'PLAYBACK DIAGNOSTICS / CAST & STREAM',
                color: ArchiveDesign.darkMuted,
              ),
              const SizedBox(height: 12),
              Text(
                '当前播放源：$activeSourceName'
                '${healthRec != null ? '（${healthRec.badgeLabel}）' : ''}',
                style: const TextStyle(color: ArchiveDesign.milk, fontSize: 13),
              ),
              const SizedBox(height: 4),
              Text(
                '协议格式：${activeStream?.format.toUpperCase() ?? '离线光盘模拟'}'
                '${_lastResolveMs != null ? ' · 解析耗时 ${_lastResolveMs}ms' : ''}',
                style: const TextStyle(
                  color: ArchiveDesign.darkMuted,
                  fontSize: 12,
                ),
              ),
              if (streamUrl.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: SelectableText(
                    streamUrl,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Colors.white70,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: ArchiveDesign.milk,
                    side: const BorderSide(color: Colors.white24),
                  ),
                  onPressed: () {
                    unawaited(Clipboard.setData(ClipboardData(text: streamUrl)));
                    Navigator.pop(context);
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      const SnackBar(
                        content: Text('已复制流地址，可粘贴到 IINA / PotPlayer / 投屏端播放'),
                      ),
                    );
                  },
                  icon: const Icon(CupertinoIcons.doc_on_clipboard, size: 14),
                  label: const Text('复制直链（外置播放器 / 投屏）'),
                ),
              ],
              if (_diagnosticLog.isNotEmpty) ...[
                const SizedBox(height: 14),
                const ArchiveCode(
                  'FALLBACK & EVENT TRACE',
                  color: ArchiveDesign.darkMuted,
                ),
                const SizedBox(height: 6),
                for (final line in _diagnosticLog.take(8))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      line,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: Colors.white60,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _simTimer?.cancel();
    _hudHideTimer?.cancel();
    _feedbackTimer?.cancel();
    _disposeVideoController();
    _discSpin.dispose();
    if (_isFullscreen) {
      unawaited(_restoreSystemChrome());
    }
    super.dispose();
  }

  Widget _buildRealProgressBar({
    required bool hasNativeVideo,
    required MediaEntry? entry,
    bool compact = false,
  }) {
    final totalMs = hasNativeVideo
        ? (_videoDurationMs > 0 ? _videoDurationMs : 1)
        : (_simulatedTotal * 1000).round();
    final rawPosMs = hasNativeVideo
        ? _videoPositionMs
        : (_simulatedSeconds * 1000).round();
    final currentMs = (_isScrubbing ? _scrubMs.round() : rawPosMs).clamp(
      0,
      totalMs,
    );
    final bufferedFrac = (hasNativeVideo && totalMs > 0)
        ? (_videoBufferedMs / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return Row(
      children: [
        IconButton(
          key: const ValueKey('player-play-toggle'),
          visualDensity: compact
              ? VisualDensity.compact
              : VisualDensity.standard,
          onPressed: _togglePlay,
          icon: Icon(
            _playing ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill,
            color: ArchiveDesign.milk,
            size: compact ? 18 : 20,
          ),
        ),
        SizedBox(
          width: totalMs >= 3600000 ? 54 : 38,
          child: Text(
            _formatDurationMs(currentMs),
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 11,
              color: ArchiveDesign.milk,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (bufferedFrac > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: bufferedFrac,
                      minHeight: 3,
                      backgroundColor: Colors.transparent,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        Colors.white38,
                      ),
                    ),
                  ),
                ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
                  activeTrackColor: ArchiveDesign.milk,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: ArchiveDesign.milk,
                ),
                child: Slider(
                  key: const ValueKey('player-progress-slider'),
                  value: currentMs.toDouble(),
                  min: 0,
                  max: totalMs.toDouble(),
                  onChangeStart: (v) {
                    _hudHideTimer?.cancel();
                    setState(() {
                      _isScrubbing = true;
                      _scrubMs = v;
                    });
                  },
                  onChanged: (v) {
                    setState(() => _scrubMs = v);
                  },
                  onChangeEnd: (v) {
                    final targetMs = v.round();
                    setState(() {
                      _isScrubbing = false;
                      if (hasNativeVideo) {
                        _videoPositionMs = targetMs;
                      } else {
                        _simulatedSeconds = targetMs / 1000.0;
                      }
                    });
                    if (hasNativeVideo && _videoController != null) {
                      unawaited(
                        _videoController!.seekTo(
                          Duration(milliseconds: targetMs),
                        ),
                      );
                    }
                    _scheduleHudAutoHide();
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: totalMs >= 3600000 ? 54 : 38,
          child: Text(
            hasNativeVideo && _videoDurationMs > 0
                ? _formatDurationMs(_videoDurationMs)
                : (entry?.durationLabel.isNotEmpty == true
                      ? entry!.durationLabel
                      : _formatDurationMs(totalMs)),
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 11,
              color: ArchiveDesign.darkMuted,
            ),
          ),
        ),
        IconButton(
          key: const ValueKey('player-fullscreen-toggle'),
          tooltip: _isFullscreen ? '退出全屏' : '全屏横屏播放',
          visualDensity: VisualDensity.compact,
          onPressed: () =>
              unawaited(_isFullscreen ? _exitFullscreen() : _enterFullscreen()),
          icon: Icon(
            _isFullscreen
                ? CupertinoIcons.fullscreen_exit
                : CupertinoIcons.fullscreen,
            color: ArchiveDesign.milk,
            size: 18,
          ),
        ),
      ],
    );
  }

  Widget _buildCinemaStage({
    required MediaArchiveItem baseItem,
    required MediaEntry? entry,
    required List<MediaEntry> entries,
    required int safeEpIdx,
    required HppPlaybackStream? activeStream,
    required String activeSourceName,
    required bool hasNativeVideo,
    required bool hasWebVideo,
    required String? stageError,
  }) {
    final showProgressOverlay = !hasWebVideo && (hasNativeVideo || baseItem.isSample);

    Widget videoSurface;
    if (_loadingDetail || _resolvingStream) {
      videoSurface = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(
              strokeWidth: 2,
              color: ArchiveDesign.milk,
            ),
            const SizedBox(height: 12),
            Text(
              _loadingDetail
                  ? '正在从「$activeSourceName」加载剧集目录...'
                  : '正在通过「$activeSourceName」解析视频流...',
              style: const TextStyle(color: ArchiveDesign.milk, fontSize: 12.5),
            ),
          ],
        ),
      );
    } else if (hasWebVideo) {
      videoSurface = WebVideoSurface(
        url: activeStream!.playUrl,
        format: activeStream.format,
        playbackRate: _speed,
        playing: _playing,
        skipTrigger: _webSkipTrigger,
      );
    } else if (hasNativeVideo) {
      final ctrl = _videoController!;
      final rawRatio = ctrl.value.aspectRatio;
      final aspect = (rawRatio.isFinite && rawRatio > 0.2) ? rawRatio : 16 / 9;
      videoSurface = _fitCover
          ? SizedBox.expand(
              child: FittedBox(
                fit: BoxFit.cover,
                clipBehavior: Clip.hardEdge,
                child: SizedBox(
                  width: ctrl.value.size.width > 0
                      ? ctrl.value.size.width
                      : 1600,
                  height: ctrl.value.size.height > 0
                      ? ctrl.value.size.height
                      : 900,
                  child: VideoPlayer(ctrl),
                ),
              ),
            )
          : Center(
              child: AspectRatio(
                aspectRatio: aspect,
                child: VideoPlayer(ctrl),
              ),
            );
    } else {
      videoSurface = _buildOpticalDeckStage(baseItem, entry);
    }

    return Container(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            videoSurface,

            // Tap to toggle HUD + Double-tap left/center/right (-10s / play / +10s)
            if (!hasWebVideo && !_loadingDetail && !_resolvingStream && stageError == null)
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _toggleControls,
                onDoubleTapDown: (details) {
                  if (_screenLocked) return;
                  final x = details.localPosition.dx;
                  final w = constraints.maxWidth;
                  if (x < w * 0.30) {
                    _seekRelative(-10);
                  } else if (x > w * 0.70) {
                    _seekRelative(10);
                  } else {
                    _togglePlay();
                  }
                },
                onDoubleTap: () {},
              ),

            // Buffering indicator over live video
            if (hasNativeVideo && _videoBuffering && stageError == null)
              const IgnorePointer(
                child: Center(
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: ArchiveDesign.milk,
                  ),
                ),
              ),

            // Gesture / speed / seek feedback pill
            if (_stageFeedback != null)
              IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.74),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.white24),
                    ),
                    child: Text(
                      _stageFeedback!,
                      style: const TextStyle(
                        color: ArchiveDesign.milk,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),

            // Screen lock button when locked in fullscreen
            if (_isFullscreen && _screenLocked && _controlsVisible)
              Positioned(
                left: 20,
                top: 0,
                bottom: 0,
                child: Center(
                  child: IconButton.filled(
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: ArchiveDesign.milk,
                    ),
                    tooltip: '解除锁屏',
                    onPressed: () {
                      setState(() => _screenLocked = false);
                      _scheduleHudAutoHide();
                    },
                    icon: const Icon(CupertinoIcons.lock_fill, size: 20),
                  ),
                ),
              ),

            // Fullscreen / Stage Overlay HUD
            if (showProgressOverlay &&
                _controlsVisible &&
                !_screenLocked &&
                !_loadingDetail &&
                !_resolvingStream &&
                stageError == null) ...[
              // Top bar in fullscreen
              if (_isFullscreen)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 10, 14, 18),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black87, Colors.transparent],
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => unawaited(_exitFullscreen()),
                            icon: const Icon(
                              CupertinoIcons.back,
                              color: ArchiveDesign.milk,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              entry != null
                                  ? '${baseItem.title} · ${entry.title}'
                                  : baseItem.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: ArchiveDesign.milk,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              setState(() => _fitCover = !_fitCover);
                              _showStageFeedback(_fitCover ? '画面：铺满裁剪' : '画面：原比例适应');
                            },
                            child: Text(
                              _fitCover ? '铺满' : '适应',
                              style: const TextStyle(
                                color: ArchiveDesign.milk,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _openSpeedSheet,
                            child: Text(
                              '${_speed}x',
                              style: const TextStyle(
                                color: ArchiveDesign.milk,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                          if (entries.length > 1)
                            TextButton(
                              onPressed: () => _openFullscreenEpisodesSheet(
                                baseItem,
                                entries,
                                safeEpIdx,
                              ),
                              child: const Text(
                                '选集',
                                style: TextStyle(
                                  color: ArchiveDesign.milk,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          if (_candidates.length > 1)
                            TextButton(
                              onPressed: _openFullscreenSourcesSheet,
                              child: const Text(
                                '换源',
                                style: TextStyle(
                                  color: ArchiveDesign.milk,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          IconButton(
                            tooltip: '锁屏防误触',
                            onPressed: () => setState(() {
                              _screenLocked = true;
                              _controlsVisible = true;
                            }),
                            icon: const Icon(
                              CupertinoIcons.lock_open,
                              color: ArchiveDesign.milk,
                              size: 18,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // Bottom HUD overlay in fullscreen (with -10s/+10s, speed, skip intro, next ep)
              if (_isFullscreen)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 18, 12, 8),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Colors.black87, Colors.transparent],
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _buildRealProgressBar(
                            hasNativeVideo: hasNativeVideo,
                            entry: entry,
                            compact: true,
                          ),
                          Row(
                            children: [
                              const SizedBox(width: 8),
                              TextButton.icon(
                                onPressed: () => _seekRelative(-10),
                                icon: const Icon(
                                  CupertinoIcons.gobackward_10,
                                  size: 15,
                                  color: ArchiveDesign.milk,
                                ),
                                label: const Text(
                                  '-10s',
                                  style: TextStyle(
                                    color: ArchiveDesign.milk,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: () => _seekRelative(10),
                                icon: const Icon(
                                  CupertinoIcons.goforward_10,
                                  size: 15,
                                  color: ArchiveDesign.milk,
                                ),
                                label: const Text(
                                  '+10s',
                                  style: TextStyle(
                                    color: ArchiveDesign.milk,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                              TextButton(
                                onPressed: _skipIntro,
                                child: const Text(
                                  '跳过片头 +85s',
                                  style: TextStyle(
                                    color: ArchiveDesign.milk,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              if (safeEpIdx < entries.length - 1)
                                TextButton.icon(
                                  onPressed: () =>
                                      _selectEpisode(baseItem, safeEpIdx + 1),
                                  icon: const Icon(
                                    CupertinoIcons.chevron_right_2,
                                    size: 13,
                                    color: ArchiveDesign.milk,
                                  ),
                                  label: const Text(
                                    '下一集',
                                    style: TextStyle(
                                      color: ArchiveDesign.milk,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              // Portrait quick fullscreen & speed overlay corner pills
              if (!_isFullscreen)
                Positioned(
                  right: 10,
                  bottom: 8,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _StageQuickPill(
                        label: '${_speed}x',
                        onTap: _openSpeedSheet,
                      ),
                      const SizedBox(width: 6),
                      _StageQuickPill(
                        icon: CupertinoIcons.fullscreen,
                        label: '全屏',
                        onTap: () => unawaited(_enterFullscreen()),
                      ),
                    ],
                  ),
                ),
            ],

            if (stageError != null && !_loadingDetail && !_resolvingStream)
              Center(
                child: Container(
                  margin: const EdgeInsets.all(16),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        stageError,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.center,
                        children: [
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: ArchiveDesign.milk,
                              side: const BorderSide(color: Colors.white30),
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () {
                              if (_detailError != null &&
                                  _activeSourceId != null &&
                                  _activeRemoteId != null) {
                                unawaited(
                                  _loadSourceDetailAndPlay(
                                    PlaybackSourceCandidate(
                                      sourceId: _activeSourceId!,
                                      sourceLabel: activeSourceName,
                                      remoteId: _activeRemoteId!,
                                    ),
                                    forceRefresh: true,
                                  ),
                                );
                              } else {
                                unawaited(_loadCurrentEpisode());
                              }
                            },
                            child: const Text('重试当前源'),
                          ),
                          if (_candidates.length > 1)
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: ArchiveDesign.milk,
                                foregroundColor: ArchiveDesign.ink,
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: _switchToNextSource,
                              child: const Text('切换下一播放源'),
                            ),
                        ],
                      ),
                    ],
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
    return PopScope<void>(
      canPop: !_isFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isFullscreen) {
          unawaited(_exitFullscreen());
        }
      },
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final baseItem = widget.controller.findById(widget.itemId);
          if (baseItem == null) {
            return const Scaffold(body: Center(child: Text('未找到影视/动漫档案')));
          }
          final activeItem = _activeDetailedItem(baseItem)!;
          final lines = activeItem.lines;
          final safeLineIdx = lines.isEmpty
              ? 0
              : _lineIndex.clamp(0, lines.length - 1);
          final entries = lines.isEmpty
              ? const <MediaEntry>[]
              : lines[safeLineIdx].entries;
          final safeEpIdx = entries.isEmpty
              ? 0
              : _episodeIndex.clamp(0, entries.length - 1);
          final entry = entries.isEmpty ? null : entries[safeEpIdx];
          final activeStream = _resolvedStreams.isNotEmpty
              ? _resolvedStreams[_selectedStreamIndex.clamp(
                  0,
                  _resolvedStreams.length - 1,
                )]
              : null;
          final activeSourceName =
              _candidates
                  .where((c) => c.sourceId == _activeSourceId)
                  .map((c) => c.sourceLabel)
                  .firstOrNull ??
              activeItem.sourceLabel;

          final hasNativeVideo =
              !kIsWeb &&
              _videoController != null &&
              _videoController!.value.isInitialized;
          final hasWebVideo = kIsWeb && activeStream != null;
          final stageError = _detailError ?? _videoError;

          // True fullscreen landscape cinema scaffold
          if (_isFullscreen) {
            return Scaffold(
              backgroundColor: Colors.black,
              body: _buildCinemaStage(
                baseItem: baseItem,
                entry: entry,
                entries: entries,
                safeEpIdx: safeEpIdx,
                activeStream: activeStream,
                activeSourceName: activeSourceName,
                hasNativeVideo: hasNativeVideo,
                hasWebVideo: hasWebVideo,
                stageError: stageError,
              ),
            );
          }

          // Episode ordering & range segmentation
          final totalEps = entries.length;
          final segmentCount = totalEps == 0
              ? 0
              : ((totalEps - 1) ~/ _segmentSize) + 1;
          final safeSeg = segmentCount == 0
              ? 0
              : _segmentIndex.clamp(0, segmentCount - 1);

          final orderedIndices = _reverseOrder
              ? [for (var i = totalEps - 1; i >= 0; i--) i]
              : [for (var i = 0; i < totalEps; i++) i];
          final segStart = safeSeg * _segmentSize;
          final segEnd = math.min(
            segStart + _segmentSize,
            orderedIndices.length,
          );
          final visibleEpIndices = totalEps > _segmentSize
              ? orderedIndices.sublist(segStart, segEnd)
              : orderedIndices;

          return Scaffold(
            backgroundColor: const Color(0xFF121211),
            appBar: AppBar(
              backgroundColor: const Color(0xFF121211),
              foregroundColor: ArchiveDesign.milk,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry != null
                        ? '${baseItem.title} · ${entry.title}'
                        : baseItem.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  ArchiveCode(
                    '$activeSourceName${entry != null && entry.lineName.isNotEmpty ? ' · ${entry.lineName}' : ''}',
                    color: ArchiveDesign.darkMuted,
                  ),
                ],
              ),
              actions: [
                TextButton(
                  key: const ValueKey('player-speed-btn'),
                  onPressed: _openSpeedSheet,
                  child: Text(
                    '${_speed}x',
                    style: const TextStyle(
                      color: ArchiveDesign.milk,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '全屏播放',
                  onPressed: () => unawaited(_enterFullscreen()),
                  icon: const Icon(CupertinoIcons.fullscreen, size: 18),
                ),
                IconButton(
                  tooltip: '播放诊断与外链复制',
                  onPressed: () =>
                      _openDiagnosticsSheet(activeSourceName, activeStream),
                  icon: const Icon(CupertinoIcons.waveform_path_ecg, size: 18),
                ),
                IconButton(
                  tooltip: baseItem.inShelf ? '移出碟架收藏' : '加入碟架收藏',
                  onPressed: () => widget.controller.toggleInShelf(baseItem.id),
                  icon: Icon(
                    baseItem.inShelf
                        ? CupertinoIcons.bookmark_fill
                        : CupertinoIcons.bookmark,
                    size: 18,
                  ),
                ),
              ],
            ),
            body: ListView(
              padding: const EdgeInsets.only(bottom: 40),
              children: [
                // 1. 16:9 Cinema Stage
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: _buildCinemaStage(
                    baseItem: baseItem,
                    entry: entry,
                    entries: entries,
                    safeEpIdx: safeEpIdx,
                    activeStream: activeStream,
                    activeSourceName: activeSourceName,
                    hasNativeVideo: hasNativeVideo,
                    hasWebVideo: hasWebVideo,
                    stageError: stageError,
                  ),
                ),

                // 2. Real Progress Bar + Title + Quick Controls
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 14, 14),
                  color: const Color(0xFF1A1A18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!hasWebVideo && (hasNativeVideo || baseItem.isSample))
                        _buildRealProgressBar(
                          hasNativeVideo: hasNativeVideo,
                          entry: entry,
                        ),

                      // Title + Expandable Synopsis Header
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    activeItem.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ArchiveDesign.serifTitle(
                                      context,
                                      size: 17,
                                      color: ArchiveDesign.milk,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                      if (activeItem.rating.isNotEmpty)
                                        '评分 ${activeItem.rating}',
                                      if (activeItem.statusLabel.isNotEmpty)
                                        activeItem.statusLabel,
                                      if (activeItem.tags.isNotEmpty)
                                        activeItem.tags.take(3).join(' / '),
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: ArchiveDesign.darkMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: ArchiveDesign.darkMuted,
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => setState(
                                () => _showSynopsis = !_showSynopsis,
                              ),
                              icon: Icon(
                                _showSynopsis
                                    ? CupertinoIcons.chevron_up
                                    : CupertinoIcons.chevron_down,
                                size: 13,
                              ),
                              label: const Text(
                                '简介',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),

                      if (_showSynopsis) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF222220),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: Colors.white10),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 68,
                                height: 68,
                                child: SquareJewelCaseFace(
                                  item: activeItem,
                                  number: baseItem.numericCode % 100,
                                  compact: true,
                                  dark: true,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  activeItem.description.isNotEmpty
                                      ? activeItem.description
                                      : '暂无简介。',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    height: 1.55,
                                    color: Colors.white70,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: ArchiveDesign.milk,
                                side: const BorderSide(color: Colors.white24),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: _skipIntro,
                              icon: const Icon(
                                CupertinoIcons.forward_end,
                                size: 13,
                              ),
                              label: const Text(
                                '跳过片头 +85s',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: ArchiveDesign.milk,
                                side: const BorderSide(color: Colors.white24),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: _openSpeedSheet,
                              icon: const Icon(
                                CupertinoIcons.speedometer,
                                size: 13,
                              ),
                              label: Text(
                                '倍速 ${_speed}x',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: ArchiveDesign.milk,
                                side: const BorderSide(color: Colors.white24),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => unawaited(_enterFullscreen()),
                              icon: const Icon(
                                CupertinoIcons.fullscreen,
                                size: 13,
                              ),
                              label: const Text(
                                '全屏',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                            if (safeEpIdx < entries.length - 1)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: ArchiveDesign.milk,
                                  side: const BorderSide(color: Colors.white24),
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: () =>
                                    _selectEpisode(baseItem, safeEpIdx + 1),
                                icon: const Icon(
                                  CupertinoIcons.chevron_right_2,
                                  size: 13,
                                ),
                                label: const Text(
                                  '下一集',
                                  style: TextStyle(fontSize: 11.5),
                                ),
                              ),
                            if (_resolvedStreams.length > 1)
                              for (var i = 0; i < _resolvedStreams.length; i++)
                                ChoiceChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(
                                    _resolvedStreams[i].label.isNotEmpty
                                        ? _resolvedStreams[i].label
                                        : '清晰度 ${i + 1} (${_resolvedStreams[i].format.toUpperCase()})',
                                    style: const TextStyle(fontSize: 11),
                                  ),
                                  selected: i == _selectedStreamIndex,
                                  onSelected: (_) {
                                    setState(() => _selectedStreamIndex = i);
                                    if (!kIsWeb) {
                                      _initNativeVideo(_resolvedStreams[i]);
                                    }
                                  },
                                ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // 3. 「切换播放源」Section
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text(
                            '切换播放源',
                            maxLines: 1,
                            softWrap: false,
                            style: TextStyle(
                              color: ArchiveDesign.milk,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ArchiveCode(
                              _searchingAlternates
                                  ? '正在全源检索换源...'
                                  : '${_candidates.isEmpty ? 1 : _candidates.length} SOURCES',
                              color: ArchiveDesign.darkMuted,
                            ),
                          ),
                          if (!baseItem.isSample)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: ArchiveDesign.darkMuted,
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: _searchingAlternates
                                  ? null
                                  : () => unawaited(
                                      _discoverAlternateSources(
                                        baseItem,
                                        forceRefresh: true,
                                      ),
                                    ),
                              icon: _searchingAlternates
                                  ? const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.5,
                                        color: ArchiveDesign.milk,
                                      ),
                                    )
                                  : const Icon(
                                      CupertinoIcons.arrow_2_circlepath,
                                      size: 13,
                                    ),
                              label: const Text(
                                '全源换源',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_candidates.isNotEmpty)
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final cand in _candidates)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: _SourceSwitchPill(
                                    label: cand.sourceLabel,
                                    badge: cand.badge,
                                    selected: cand.sourceId == _activeSourceId,
                                    onTap: () => unawaited(
                                      _loadSourceDetailAndPlay(cand),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        )
                      else
                        Text(
                          '当前为离线示范盘（导入多个视频源后，将在此自动列出全部可切换的播放源）',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: ArchiveDesign.darkMuted.withValues(
                              alpha: 0.85,
                            ),
                          ),
                        ),

                      if (lines.length > 1) ...[
                        const SizedBox(height: 14),
                        const ArchiveCode(
                          '线路 / PLAYLIST ROUTES',
                          color: ArchiveDesign.darkMuted,
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (var i = 0; i < lines.length; i++)
                                Padding(
                                  padding: const EdgeInsets.only(right: 7),
                                  child: ChoiceChip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(
                                      lines[i].label,
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    selected: i == safeLineIdx,
                                    onSelected: (_) {
                                      final nextEntries = lines[i].entries;
                                      final preservedEp = nextEntries.isEmpty
                                          ? 0
                                          : safeEpIdx.clamp(
                                              0,
                                              nextEntries.length - 1,
                                            );
                                      setState(() {
                                        _lineIndex = i;
                                        _episodeIndex = preservedEp;
                                      });
                                      unawaited(_loadCurrentEpisode());
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),

                // 4. 「选集」Grid
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '选集 · 共 $totalEps 集',
                            style: const TextStyle(
                              color: ArchiveDesign.milk,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const Spacer(),
                          if (totalEps > 1)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: ArchiveDesign.darkMuted,
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => setState(() {
                                _reverseOrder = !_reverseOrder;
                                _segmentIndex = 0;
                              }),
                              icon: Icon(
                                _reverseOrder
                                    ? CupertinoIcons.sort_down
                                    : CupertinoIcons.sort_up,
                                size: 14,
                              ),
                              label: Text(
                                _reverseOrder ? '倒序' : '正序',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                        ],
                      ),

                      if (segmentCount > 1) ...[
                        const SizedBox(height: 6),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (var s = 0; s < segmentCount; s++)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: ChoiceChip(
                                    visualDensity: VisualDensity.compact,
                                    label: Text(
                                      '${s * _segmentSize + 1}-${math.min((s + 1) * _segmentSize, totalEps)}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                    selected: s == safeSeg,
                                    onSelected: (_) =>
                                        setState(() => _segmentIndex = s),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 10),
                      if (totalEps == 0 && !_loadingDetail)
                        const Text(
                          '当前播放源暂无可选集数，请在上方切换其他播放源。',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        )
                      else
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: visibleEpIndices.length,
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 104,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                                childAspectRatio: 2.35,
                              ),
                          itemBuilder: (context, gridIdx) {
                            final origIdx = visibleEpIndices[gridIdx];
                            final ep = entries[origIdx];
                            final isPlayingEp = origIdx == safeEpIdx;
                            final isWatched = origIdx < baseItem.lastEntryIndex;
                            return Material(
                              color: isPlayingEp
                                  ? ArchiveDesign.milk
                                  : const Color(0xFF1F1F1D),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(5),
                                side: BorderSide(
                                  color: isPlayingEp
                                      ? ArchiveDesign.milk
                                      : (isWatched
                                            ? Colors.white24
                                            : Colors.white12),
                                  width: 0.8,
                                ),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(5),
                                onTap: () => _selectEpisode(baseItem, origIdx),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      if (isPlayingEp) ...[
                                        const Icon(
                                          CupertinoIcons.play_fill,
                                          size: 10,
                                          color: ArchiveDesign.ink,
                                        ),
                                        const SizedBox(width: 4),
                                      ],
                                      Flexible(
                                        child: Text(
                                          ep.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: isPlayingEp
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                            color: isPlayingEp
                                                ? ArchiveDesign.ink
                                                : (isWatched
                                                      ? Colors.white54
                                                      : ArchiveDesign.milk),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildOpticalDeckStage(MediaArchiveItem item, MediaEntry? entry) {
    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          colors: [
            item.accentColor.withValues(alpha: 0.7),
            const Color(0xFF0E0E0D),
          ],
        ),
      ),
      child: Center(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedBuilder(
              animation: _discSpin,
              builder: (context, _) => CustomPaint(
                size: const Size(120, 120),
                painter: OpticalDiscPainter(
                  accentColor: item.accentColor,
                  secondaryColor: item.secondaryColor,
                  codeLabel: item.archiveCode,
                  discFormat: item.mode == MediaMode.anime
                      ? 'BLU-RAY'
                      : 'OPTICAL',
                  rotationRadians: _discSpin.value * math.pi * 2,
                  dark: true,
                ),
              ),
            ),
            const SizedBox(width: 20),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ArchiveCode(
                    _playing
                        ? 'OPTICAL DECK / SPINNING'
                        : 'OPTICAL DECK / PAUSED',
                    color: ArchiveDesign.milk,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    entry?.title ?? item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ArchiveDesign.serifTitle(
                      context,
                      size: 16,
                      color: ArchiveDesign.milk,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '当前为离线示范盘；在「源库」导入视频源后，\n将在此直接播放并支持全屏、倍速与一键换源。',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.45,
                      color: ArchiveDesign.milk.withValues(alpha: 0.65),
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

class _StageQuickPill extends StatelessWidget {
  const _StageQuickPill({this.icon, required this.label, required this.onTap});

  final IconData? icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.58),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 12, color: ArchiveDesign.milk),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: const TextStyle(
                  color: ArchiveDesign.milk,
                  fontSize: 11,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceSwitchPill extends StatelessWidget {
  const _SourceSwitchPill({
    required this.label,
    required this.badge,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String badge;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? ArchiveDesign.milk : const Color(0xFF1F1F1D),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: selected ? ArchiveDesign.milk : Colors.white24,
          width: 0.85,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? const Color(0xFF1B8A5A)
                      : Colors.white38,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? ArchiveDesign.ink : ArchiveDesign.milk,
                ),
              ),
              if (badge.isNotEmpty) ...[
                const SizedBox(width: 5),
                Text(
                  badge,
                  style: TextStyle(
                    fontSize: 10,
                    fontFamily: 'monospace',
                    color: selected ? Colors.black54 : Colors.white54,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
