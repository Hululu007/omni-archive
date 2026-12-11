import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'tts_platform.dart';

TtsPlatformDriver createPlatformDriver() => _WebTtsPlatformDriver();

class _WebTtsPlatformDriver implements TtsPlatformDriver {
  void Function(String utteranceId)? _onStart;
  void Function(String utteranceId)? _onDone;
  void Function(String utteranceId, String message)? _onError;
  String? _activeId;

  @override
  void setCallbacks({
    void Function(String utteranceId)? onStart,
    void Function(String utteranceId)? onDone,
    void Function(String utteranceId, String message)? onError,
  }) {
    _onStart = onStart;
    _onDone = onDone;
    _onError = onError;
  }

  @override
  Future<List<TtsEngineInfo>> listEngines() async => const [
    TtsEngineInfo(id: 'web_speech', name: '浏览器系统语音'),
  ];

  @override
  Future<List<TtsVoiceInfo>> listVoices({String? engineId}) async {
    try {
      final rawVoices = web.window.speechSynthesis.getVoices().toDart;
      final zh = <TtsVoiceInfo>[];
      for (final v in rawVoices) {
        if (v.lang.toLowerCase().startsWith('zh')) {
          zh.add(
            TtsVoiceInfo(
              id: v.name,
              name: v.name,
              locale: v.lang,
              networkRequired: !v.localService,
            ),
          );
        }
      }
      return zh;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<String?> setEngine(String engineId) async => 'web_speech';

  @override
  Future<void> setVoice(String voiceId) async {}

  @override
  Future<bool> speak({
    required String text,
    required String utteranceId,
    required double rate,
    String? engineId,
    String? voiceId,
  }) async {
    final synth = web.window.speechSynthesis;
    synth.cancel();
    _activeId = utteranceId;

    final utter = web.SpeechSynthesisUtterance(text);
    utter.lang = 'zh-CN';
    utter.rate = rate.clamp(0.5, 2.5);
    if (voiceId != null && voiceId.isNotEmpty) {
      try {
        for (final v in synth.getVoices().toDart) {
          if (v.name == voiceId) {
            utter.voice = v;
            break;
          }
        }
      } catch (_) {}
    }

    utter.onstart = (web.Event _) {
      if (_activeId == utteranceId) {
        _onStart?.call(utteranceId);
      }
    }.toJS;
    utter.onend = (web.Event _) {
      if (_activeId == utteranceId) {
        _activeId = null;
        _onDone?.call(utteranceId);
      }
    }.toJS;
    utter.onerror = (web.Event _) {
      if (_activeId == utteranceId) {
        _activeId = null;
        _onError?.call(utteranceId, '浏览器语音朗读失败或被静音拦截');
      }
    }.toJS;

    synth.speak(utter);
    return true;
  }

  @override
  Future<void> stop() async {
    _activeId = null;
    try {
      web.window.speechSynthesis.cancel();
    } catch (_) {}
  }

  @override
  Future<bool> openSystemSettings() async => false;

  @override
  void dispose() {
    _activeId = null;
    try {
      web.window.speechSynthesis.cancel();
    } catch (_) {}
  }
}
