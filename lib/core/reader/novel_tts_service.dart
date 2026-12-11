import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'tts_platform.dart';

class TtsSegment {
  const TtsSegment({required this.paragraphIndex, required this.text});

  final int paragraphIndex;
  final String text;
}

/// Cross-platform novel TTS queue controller:
/// - Segments chapter paragraphs safely under Android TextToSpeech input limits
/// - Drives native Android TextToSpeech / Web SpeechSynthesis / macOS say
/// - Tracks active paragraph for live highlighting & auto-scroll
/// - Handles real speed changes, pause/resume, auto-next-chapter, and sleep timer
class NovelTtsService extends ChangeNotifier {
  NovelTtsService({TtsPlatformDriver? driver})
    : _driver = driver ?? createTtsPlatformDriver() {
    _driver.setCallbacks(
      onStart: _handleStart,
      onDone: _handleDone,
      onError: _handleError,
    );
  }

  final TtsPlatformDriver _driver;

  List<TtsSegment> _segments = const [];
  int _segmentIndex = 0;
  bool _isPlaying = false;
  bool _isPaused = false;
  double _speed = 1.1;
  int _sleepMinutes = 0;
  int _sleepRemainingSeconds = 0;
  Timer? _sleepTimer;
  String? _activeUtteranceId;
  int _runEpoch = 0;
  String? _lastError;
  bool _loadingVoices = false;

  List<TtsEngineInfo> _engines = const [];
  List<TtsVoiceInfo> _voices = const [];
  String? _selectedEngineId;
  String? _selectedVoiceId;

  VoidCallback? onChapterFinished;
  void Function(int paragraphIndex)? onParagraphChanged;

  bool get isPlaying => _isPlaying;
  bool get isPaused => _isPaused;
  bool get isActive => _isPlaying || _isPaused;
  double get speed => _speed;
  int get sleepMinutes => _sleepMinutes;
  int get sleepRemainingSeconds => _sleepRemainingSeconds;
  String? get lastError => _lastError;
  bool get loadingVoices => _loadingVoices;
  List<TtsEngineInfo> get engines => _engines;
  List<TtsVoiceInfo> get voices => _voices;
  String? get selectedEngineId => _selectedEngineId;
  String? get selectedVoiceId => _selectedVoiceId;

  int get currentParagraphIndex {
    if (_segments.isEmpty) return -1;
    final idx = _segmentIndex.clamp(0, _segments.length - 1);
    return _segments[idx].paragraphIndex;
  }

  int get currentSegmentIndex => _segmentIndex;
  int get totalSegments => _segments.length;

  String get currentPreviewText {
    if (_segments.isEmpty) return '';
    final idx = _segmentIndex.clamp(0, _segments.length - 1);
    return _segments[idx].text;
  }

  String get sleepRemainingLabel {
    if (_sleepRemainingSeconds <= 0) return '';
    final m = _sleepRemainingSeconds ~/ 60;
    final s = _sleepRemainingSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  /// Splits paragraphs into speakable segments (skipping image markers and
  /// breaking long paragraphs along Chinese punctuation so speech starts fast).
  static List<TtsSegment> buildSegments(
    List<String> paragraphs, {
    String? chapterTitle,
  }) {
    final out = <TtsSegment>[];
    final title = (chapterTitle ?? '').trim();
    if (title.isNotEmpty) {
      out.add(TtsSegment(paragraphIndex: -1, text: title));
    }
    const maxChunk = 300;
    final sentenceBreak = RegExp(r'(?<=[。！？!?；;…\n])');

    for (var i = 0; i < paragraphs.length; i++) {
      final raw = paragraphs[i].trim();
      if (raw.isEmpty) continue;
      if (raw.startsWith('<!--image-->') && raw.endsWith('<!--image-->')) {
        continue;
      }
      final cleaned = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (cleaned.isEmpty) continue;
      if (cleaned.length <= maxChunk) {
        out.add(TtsSegment(paragraphIndex: i, text: cleaned));
        continue;
      }
      final sentences = cleaned.split(sentenceBreak);
      final buf = StringBuffer();
      for (final s in sentences) {
        final piece = s.trim();
        if (piece.isEmpty) continue;
        if (buf.length + piece.length > maxChunk && buf.isNotEmpty) {
          out.add(TtsSegment(paragraphIndex: i, text: buf.toString()));
          buf.clear();
        }
        if (piece.length > maxChunk) {
          for (var offset = 0; offset < piece.length; offset += maxChunk) {
            final end = (offset + maxChunk).clamp(0, piece.length);
            out.add(
              TtsSegment(paragraphIndex: i, text: piece.substring(offset, end)),
            );
          }
        } else {
          buf.write(piece);
        }
      }
      if (buf.isNotEmpty) {
        out.add(TtsSegment(paragraphIndex: i, text: buf.toString()));
      }
    }
    return out;
  }

  Future<void> refreshEnginesAndVoices() async {
    _loadingVoices = true;
    notifyListeners();
    try {
      _engines = await _driver.listEngines();
      if (_selectedEngineId == null && _engines.isNotEmpty) {
        _selectedEngineId = _engines.first.id;
      }
      _voices = await _driver.listVoices(engineId: _selectedEngineId);
    } catch (_) {
      // Non-fatal: system default engine will still be attempted on speak().
    } finally {
      _loadingVoices = false;
      notifyListeners();
    }
  }

  Future<void> selectEngine(String engineId) async {
    _selectedEngineId = engineId;
    _selectedVoiceId = null;
    _lastError = null;
    notifyListeners();
    try {
      final resolved = await _driver.setEngine(engineId);
      if (resolved != null && resolved.isNotEmpty) {
        _selectedEngineId = resolved;
      }
      _voices = await _driver.listVoices(engineId: _selectedEngineId);
      notifyListeners();
      if (_isPlaying) {
        await _speakCurrent();
      }
    } catch (e) {
      _lastError = _readableError(e);
      notifyListeners();
    }
  }

  Future<void> selectVoice(String? voiceId) async {
    _selectedVoiceId = voiceId;
    notifyListeners();
    if (voiceId != null) {
      await _driver.setVoice(voiceId);
    }
    if (_isPlaying) {
      await _speakCurrent();
    }
  }

  Future<void> startChapter({
    required List<String> paragraphs,
    String? chapterTitle,
    int startParagraphIndex = 0,
  }) async {
    _lastError = null;
    final built = buildSegments(
      paragraphs,
      chapterTitle: startParagraphIndex <= 0 ? chapterTitle : null,
    );
    if (built.isEmpty) {
      _lastError = '当前章节没有可朗读的正文内容';
      _isPlaying = false;
      _isPaused = false;
      notifyListeners();
      return;
    }

    _segments = built;
    if (startParagraphIndex > 0) {
      final match = built.indexWhere(
        (s) => s.paragraphIndex >= startParagraphIndex,
      );
      _segmentIndex = match >= 0 ? match : 0;
    } else {
      _segmentIndex = 0;
    }

    _isPlaying = true;
    _isPaused = false;
    notifyListeners();
    await _speakCurrent();
  }

  Future<void> pause() async {
    if (!_isPlaying) return;
    _runEpoch++;
    _activeUtteranceId = null;
    _isPlaying = false;
    _isPaused = true;
    await _driver.stop();
    notifyListeners();
  }

  Future<void> resume() async {
    if (_segments.isEmpty) return;
    _lastError = null;
    _isPlaying = true;
    _isPaused = false;
    notifyListeners();
    await _speakCurrent();
  }

  Future<void> stop() async {
    _runEpoch++;
    _activeUtteranceId = null;
    _isPlaying = false;
    _isPaused = false;
    _segments = const [];
    _segmentIndex = 0;
    _cancelSleepTimer();
    await _driver.stop();
    notifyListeners();
  }

  Future<void> setSpeed(double nextSpeed) async {
    final clamped = nextSpeed.clamp(0.8, 2.0);
    if ((_speed - clamped).abs() < 0.01) return;
    _speed = clamped;
    notifyListeners();
    if (_isPlaying) {
      await _speakCurrent();
    }
  }

  void setSleepMinutes(int minutes) {
    _sleepMinutes = minutes;
    _cancelSleepTimer();
    if (minutes > 0) {
      _sleepRemainingSeconds = minutes * 60;
      _sleepTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_isPlaying) return;
        _sleepRemainingSeconds--;
        if (_sleepRemainingSeconds <= 0) {
          _sleepMinutes = 0;
          unawaited(stop());
        } else {
          notifyListeners();
        }
      });
    } else {
      _sleepRemainingSeconds = 0;
    }
    notifyListeners();
  }

  Future<bool> openSystemTtsSettings() => _driver.openSystemSettings();

  Future<void> _speakCurrent() async {
    if (!_isPlaying || _segments.isEmpty) return;
    if (_segmentIndex < 0 || _segmentIndex >= _segments.length) {
      _isPlaying = false;
      notifyListeners();
      onChapterFinished?.call();
      return;
    }

    final epoch = ++_runEpoch;
    final seg = _segments[_segmentIndex];
    final uttId = 'omni_${epoch}_$_segmentIndex';
    _activeUtteranceId = uttId;

    if (seg.paragraphIndex >= 0) {
      onParagraphChanged?.call(seg.paragraphIndex);
    }
    notifyListeners();

    try {
      final ok = await _driver.speak(
        text: seg.text,
        utteranceId: uttId,
        rate: _speed,
        engineId: _selectedEngineId,
        voiceId: _selectedVoiceId,
      );
      if (!ok && epoch == _runEpoch) {
        _isPlaying = false;
        _isPaused = true;
        _lastError = '语音引擎未能开始朗读，请检查手机「文字转语音」设置';
        notifyListeners();
      }
    } catch (e) {
      if (epoch != _runEpoch) return;
      _isPlaying = false;
      _isPaused = true;
      _lastError = _readableError(e);
      notifyListeners();
    }
  }

  void _handleStart(String utteranceId) {
    if (utteranceId != _activeUtteranceId) return;
    _lastError = null;
    notifyListeners();
  }

  void _handleDone(String utteranceId) {
    if (!_isPlaying || utteranceId != _activeUtteranceId) return;
    _activeUtteranceId = null;
    if (_segmentIndex + 1 < _segments.length) {
      _segmentIndex++;
      unawaited(_speakCurrent());
    } else {
      _isPlaying = false;
      _isPaused = false;
      notifyListeners();
      onChapterFinished?.call();
    }
  }

  void _handleError(String utteranceId, String message) {
    if (_activeUtteranceId != null &&
        utteranceId.isNotEmpty &&
        utteranceId != _activeUtteranceId) {
      return;
    }
    _activeUtteranceId = null;
    _isPlaying = false;
    _isPaused = true;
    _lastError = message;
    notifyListeners();
  }

  String _readableError(Object error) {
    if (error is PlatformException) {
      return error.message?.trim().isNotEmpty == true
          ? error.message!.trim()
          : '系统语音引擎不可用（${error.code}）';
    }
    return error
        .toString()
        .replaceFirst('Bad state: ', '')
        .replaceFirst('Exception: ', '');
  }

  void _cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
  }

  @override
  void dispose() {
    _cancelSleepTimer();
    _driver.dispose();
    super.dispose();
  }
}
