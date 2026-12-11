import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'tts_platform.dart';

TtsPlatformDriver createPlatformDriver() => _IoTtsPlatformDriver();

class _IoTtsPlatformDriver implements TtsPlatformDriver {
  static const _channel = MethodChannel('dev.omniarchive/tts');

  void Function(String utteranceId)? _onStart;
  void Function(String utteranceId)? _onDone;
  void Function(String utteranceId, String message)? _onError;
  bool _handlerBound = false;
  Process? _macosProcess;

  bool get _isFlutterTest => Platform.environment.containsKey('FLUTTER_TEST');

  void _bindHandler() {
    if (_handlerBound || !Platform.isAndroid) return;
    _handlerBound = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onUtteranceStart':
          _onStart?.call(call.arguments?.toString() ?? '');
          break;
        case 'onUtteranceDone':
          _onDone?.call(call.arguments?.toString() ?? '');
          break;
        case 'onUtteranceError':
          final args = call.arguments;
          if (args is Map) {
            final id = args['utteranceId']?.toString() ?? '';
            final code = args['code']?.toString() ?? '';
            _onError?.call(id, '系统朗读出错（代码 $code），可切换语音引擎或检查中文语音包');
          } else {
            _onError?.call('', '系统朗读出错');
          }
          break;
      }
    });
  }

  @override
  void setCallbacks({
    void Function(String utteranceId)? onStart,
    void Function(String utteranceId)? onDone,
    void Function(String utteranceId, String message)? onError,
  }) {
    _onStart = onStart;
    _onDone = onDone;
    _onError = onError;
    _bindHandler();
  }

  @override
  Future<List<TtsEngineInfo>> listEngines() async {
    if (!Platform.isAndroid || _isFlutterTest) return const [];
    _bindHandler();
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('listEngines');
      if (raw == null) return const [];
      return [
        for (final entry in raw)
          if (entry is Map && (entry['id']?.toString().isNotEmpty ?? false))
            TtsEngineInfo(
              id: entry['id'].toString(),
              name: entry['name']?.toString().isNotEmpty == true
                  ? entry['name'].toString()
                  : entry['id'].toString(),
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<TtsVoiceInfo>> listVoices({String? engineId}) async {
    if (!Platform.isAndroid || _isFlutterTest) return const [];
    _bindHandler();
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>('listVoices', {
        if (engineId != null) 'engine': engineId,
      });
      if (raw == null) return const [];
      return [
        for (final entry in raw)
          if (entry is Map && (entry['id']?.toString().isNotEmpty ?? false))
            TtsVoiceInfo(
              id: entry['id'].toString(),
              name: entry['name']?.toString() ?? entry['id'].toString(),
              locale: entry['locale']?.toString() ?? '',
              networkRequired: entry['networkRequired'] == true,
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<String?> setEngine(String engineId) async {
    if (!Platform.isAndroid || _isFlutterTest) return null;
    _bindHandler();
    return _channel.invokeMethod<String>('setEngine', {'engine': engineId});
  }

  @override
  Future<void> setVoice(String voiceId) async {
    if (!Platform.isAndroid || _isFlutterTest) return;
    _bindHandler();
    try {
      await _channel.invokeMethod<bool>('setVoice', {'voice': voiceId});
    } catch (_) {}
  }

  @override
  Future<bool> speak({
    required String text,
    required String utteranceId,
    required double rate,
    String? engineId,
    String? voiceId,
  }) async {
    if (_isFlutterTest) {
      // Keep widget/unit tests silent and non-blocking.
      _onStart?.call(utteranceId);
      return true;
    }

    if (Platform.isAndroid) {
      _bindHandler();
      final ok = await _channel.invokeMethod<bool>('speak', {
        'text': text,
        'utteranceId': utteranceId,
        'rate': rate,
        if (engineId != null && engineId.isNotEmpty) 'engine': engineId,
        if (voiceId != null && voiceId.isNotEmpty) 'voice': voiceId,
      });
      return ok == true;
    }

    if (Platform.isMacOS) {
      await stop();
      final wpm = (185 * rate).round().clamp(110, 380);
      try {
        final proc = await Process.start('/usr/bin/say', [
          '-r',
          '$wpm',
          text,
        ]);
        _macosProcess = proc;
        _onStart?.call(utteranceId);
        unawaited(
          proc.exitCode.then((code) {
            if (identical(_macosProcess, proc)) {
              _macosProcess = null;
              if (code == 0) {
                _onDone?.call(utteranceId);
              }
            }
          }),
        );
        return true;
      } catch (e) {
        if (kDebugMode) debugPrint('macOS say error: $e');
        throw StateError('系统朗读启动失败：$e');
      }
    }

    throw StateError('当前平台暂未检测到系统文字转语音引擎，请在 Android 手机或浏览器中体验听书');
  }

  @override
  Future<void> stop() async {
    if (_macosProcess != null) {
      final proc = _macosProcess;
      _macosProcess = null;
      try {
        proc?.kill(ProcessSignal.sigterm);
      } catch (_) {}
    }
    if (Platform.isAndroid && !_isFlutterTest) {
      try {
        await _channel.invokeMethod<bool>('stop');
      } catch (_) {}
    }
  }

  @override
  Future<bool> openSystemSettings() async {
    if (!Platform.isAndroid || _isFlutterTest) return false;
    try {
      return (await _channel.invokeMethod<bool>('openSettings')) == true;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    unawaited(stop());
    if (_handlerBound && Platform.isAndroid) {
      _channel.setMethodCallHandler(null);
      _handlerBound = false;
    }
  }
}
