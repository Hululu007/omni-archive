import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;

/// Lightweight registry mapping remote image URLs to source-specific HTTP
/// headers (e.g. `Referer`, `User-Agent`, `Cookie`, `Accept`, `Accept-Language`)
/// returned by Venera `onImageLoad` / `onThumbnailLoad` or source configs on
/// Android/native.
///
/// On Flutter Web (`kIsWeb`), [headersFor] intentionally returns `null` so
/// `Image.network` does not trigger browser CORS preflight; Web routes images
/// through the local `/api/proxy/image` endpoint instead.
class RemoteImageHeaders {
  RemoteImageHeaders._();

  static const int _maxEntries = 2000;
  static const String defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  static final LinkedHashMap<String, Map<String, String>> _registry =
      LinkedHashMap<String, Map<String, String>>();

  static final LinkedHashMap<String, Uint8List> _dataUriCache =
      LinkedHashMap<String, Uint8List>();

  static final LinkedHashMap<String, String> _resolvedVeneraPages =
      LinkedHashMap<String, String>();

  static void register(String url, Map<String, String> headers) {
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty || headers.isEmpty) return;
    _registry.remove(cleanUrl);
    _registry[cleanUrl] = Map<String, String>.unmodifiable(headers);
    while (_registry.length > _maxEntries) {
      _registry.remove(_registry.keys.first);
    }
  }

  static void registerAll(dynamic rawMap) {
    if (rawMap is! Map) return;
    for (final entry in rawMap.entries) {
      final url = entry.key?.toString().trim() ?? '';
      final val = entry.value;
      if (url.isEmpty || val is! Map) continue;
      final parsed = <String, String>{};
      for (final h in val.entries) {
        final k = h.key?.toString().trim() ?? '';
        final v = h.value?.toString().trim() ?? '';
        if (k.isNotEmpty && v.isNotEmpty) {
          parsed[k] = v;
        }
      }
      if (parsed.isNotEmpty) {
        register(url, parsed);
      }
    }
  }

  static String? resolvedVeneraPage(String token) =>
      _resolvedVeneraPages[token];

  static void cacheResolvedVeneraPage(String token, String resolved) {
    if (token.isEmpty || resolved.isEmpty) return;
    _resolvedVeneraPages.remove(token);
    _resolvedVeneraPages[token] = resolved;
    while (_resolvedVeneraPages.length > 240) {
      _resolvedVeneraPages.remove(_resolvedVeneraPages.keys.first);
    }
  }

  /// Returns merged HTTP headers for [url] on native platforms, or `null` on Web.
  static Map<String, String>? headersFor(String url) {
    if (kIsWeb) return null;
    if (!url.startsWith('http://') && !url.startsWith('https://')) return null;

    final out = <String, String>{
      'User-Agent': defaultUserAgent,
      'Accept': 'image/webp,image/png,image/jpeg,image/*,*/*;q=0.8',
      'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
    };
    final custom = _registry[url];
    if (custom != null) {
      for (final entry in custom.entries) {
        final lower = entry.key.toLowerCase();
        // Avoid requesting AVIF on Flutter Skia/Impeller (Android ImageDecoder
        // fallback is unreliable across API levels when WebP/JPEG is offered).
        var val = entry.value;
        if (lower == 'accept' && val.toLowerCase().contains('image/avif')) {
          val = val.replaceAll(
            RegExp(r'image/avif\s*,?\s*', caseSensitive: false),
            '',
          );
        }
        out.removeWhere((k, _) => k.toLowerCase() == lower);
        out[entry.key] = val;
      }
    }
    return out;
  }

  /// Candidate mirror URLs tried sequentially if the primary CDN URL fails
  /// (e.g. Cloudflare-challenged `as.baozimh.com` falling back to direct
  /// nginx mirrors `as-rsa1-usla.baozicdn.com` and `s1.bzcdn.net`).
  static List<String> candidateUrlsFor(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return [url];
    final host = uri.host.toLowerCase();
    if (host == 'as.baozimh.com' ||
        host == 's1.baozicdn.com' ||
        host == 's2.baozicdn.com') {
      final mirrors = [
        url,
        uri.replace(host: 'as-rsa1-usla.baozicdn.com').toString(),
        uri.replace(host: 's1.bzcdn.net').toString(),
      ];
      final primaryHeaders = _registry[url];
      if (primaryHeaders != null) {
        for (final m in mirrors.skip(1)) {
          register(m, primaryHeaders);
        }
      }
      return mirrors;
    }
    return [url];
  }

  /// Decodes a `data:image/...;base64,...` URI (e.g. DRM-decrypted Venera page)
  /// with a small in-memory LRU cache so scrolling never re-decodes base64.
  static Uint8List? decodeDataImageUri(String rawUrl) {
    if (!rawUrl.startsWith('data:image/')) return null;
    final cached = _dataUriCache[rawUrl];
    if (cached != null) return cached;
    final comma = rawUrl.indexOf(',');
    if (comma < 0) return null;
    try {
      final bytes = base64Decode(rawUrl.substring(comma + 1));
      _dataUriCache[rawUrl] = bytes;
      while (_dataUriCache.length > 80) {
        _dataUriCache.remove(_dataUriCache.keys.first);
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }
}
