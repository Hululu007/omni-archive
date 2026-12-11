import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Flutter MethodChannel bridge to the embedded Android QuickJS runtime
/// (`AndroidJsRuntime.kt` powered by `quickjs-kt` + OkHttp + Jsoup).
abstract final class AndroidJsBridge {
  static const MethodChannel _channel = MethodChannel(
    'dev.omniarchive/js_runtime',
  );

  /// True only on Android native builds (false on Web and desktop/host unit tests).
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<String> getSystemProxy() async {
    if (!isSupported) return '';
    try {
      final raw = await _channel
          .invokeMethod<String>('getSystemProxy')
          .timeout(const Duration(milliseconds: 300));
      return raw?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  static Future<String?> decodeGbk(List<int> bytes) async {
    if (!isSupported || bytes.isEmpty) return null;
    try {
      final out = await _channel
          .invokeMethod<String>('decodeGbk', {
            'dataBase64': base64Encode(bytes),
          })
          .timeout(const Duration(seconds: 3));
      return (out != null && out.isNotEmpty) ? out : null;
    } catch (_) {
      return null;
    }
  }

  /// Percent-encodes [text] in GB18030/GBK (e.g. `斗破` -> `%B6%B7%C6%C6`)
  /// for legacy Legado/笔书阁 search interfaces using `"charset": "gbk"`.
  static Future<String?> encodeGbkUrl(String text) async {
    if (!isSupported || text.isEmpty) return null;
    try {
      final out = await _channel
          .invokeMethod<String>('encodeGbkUrl', {'text': text})
          .timeout(const Duration(seconds: 3));
      return (out != null && out.isNotEmpty) ? out : null;
    } catch (_) {
      return null;
    }
  }

  /// Decrypts TVBox AES-128-CBC (`2423...`) / ECB hex-wrapped configs natively.
  static Future<String?> decryptTvBoxAes(String rawHex) async {
    if (!isSupported || rawHex.isEmpty) return null;
    try {
      final out = await _channel
          .invokeMethod<String>('decryptTvBoxAes', {'raw': rawHex})
          .timeout(const Duration(seconds: 5));
      return (out != null && out.isNotEmpty) ? out : null;
    } catch (_) {
      return null;
    }
  }

  /// Spins up a headless Android WebView to load [pageUrl] and intercept the
  /// first playable `.m3u8` / `.mp4` / `.flv` / `.mkv` stream request along
  /// with its live `Referer` / `User-Agent` / `Cookie` headers.
  static Future<Map<String, dynamic>?> sniffVideo(
    String pageUrl, {
    Map<String, String> headers = const {},
    int timeoutMs = 14000,
  }) async {
    if (!isSupported || pageUrl.trim().isEmpty) return null;
    try {
      final raw = await _channel
          .invokeMethod<String>('sniffVideo', {
            'url': pageUrl.trim(),
            'headers': headers,
            'timeoutMs': timeoutMs,
          })
          .timeout(Duration(milliseconds: timeoutMs + 2500));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>> runVenera(
    Map<String, dynamic> payload,
  ) => _invokeJsonMap('runVenera', payload);

  static Future<Map<String, dynamic>> runHpp(
    Map<String, dynamic> payload,
  ) => _invokeJsonMap('runHpp', payload);

  static Future<String> evalLegadoJs({
    required String script,
    required String result,
    String baseUrl = '',
    Map<String, dynamic> source = const {},
    String key = '',
    int page = 1,
  }) async {
    try {
      final raw = await _channel.invokeMethod<String>('evalLegadoJs', {
        'payload': jsonEncode({
          'script': script,
          'result': result,
          'baseUrl': baseUrl,
          'source': source,
          'key': key,
          'page': page,
        }),
      });
      return raw ?? result;
    } on PlatformException catch (e) {
      throw FormatException(e.message ?? 'QuickJS 脚本执行失败 (${e.code})');
    }
  }

  static Future<Map<String, dynamic>> _invokeJsonMap(
    String method,
    Map<String, dynamic> payload,
  ) async {
    try {
      final raw = await _channel.invokeMethod<String>(method, {
        'payload': jsonEncode(payload),
      });
      if (raw == null || raw.isEmpty) return const {};
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } on PlatformException catch (e) {
      throw FormatException(e.message ?? 'QuickJS 插件执行失败 (${e.code})');
    } on MissingPluginException {
      throw const FormatException('当前平台未注册原生 QuickJS 运行时通道');
    }
  }
}
