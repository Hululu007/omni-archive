import 'tts_platform_io.dart'
    if (dart.library.js_interop) 'tts_platform_web.dart' as impl;

class TtsEngineInfo {
  const TtsEngineInfo({required this.id, required this.name});

  final String id;
  final String name;
}

class TtsVoiceInfo {
  const TtsVoiceInfo({
    required this.id,
    required this.name,
    this.locale = '',
    this.networkRequired = false,
  });

  final String id;
  final String name;
  final String locale;
  final bool networkRequired;
}

abstract class TtsPlatformDriver {
  void setCallbacks({
    void Function(String utteranceId)? onStart,
    void Function(String utteranceId)? onDone,
    void Function(String utteranceId, String message)? onError,
  });

  Future<List<TtsEngineInfo>> listEngines();

  Future<List<TtsVoiceInfo>> listVoices({String? engineId});

  Future<String?> setEngine(String engineId);

  Future<void> setVoice(String voiceId);

  Future<bool> speak({
    required String text,
    required String utteranceId,
    required double rate,
    String? engineId,
    String? voiceId,
  });

  Future<void> stop();

  Future<bool> openSystemSettings();

  void dispose();
}

TtsPlatformDriver createTtsPlatformDriver() => impl.createPlatformDriver();
