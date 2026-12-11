import 'dart:io';

import 'android_js_bridge.dart';

/// Ensures Flutter's `dart:io` [HttpClient] (used by `http.Client`,
/// `SourceImporter.importFromUrl`, and `Image.network`) inherits Android's
/// Wi-Fi / emulator system HTTP proxy just like OkHttp and Chrome do.
Future<void> installAndroidSystemProxy() async {
  if (!AndroidJsBridge.isSupported) return;
  final proxy = await AndroidJsBridge.getSystemProxy();
  if (proxy.isEmpty || !proxy.contains(':')) return;
  HttpOverrides.global = _AndroidSystemProxyOverrides(proxy);
}

class _AndroidSystemProxyOverrides extends HttpOverrides {
  _AndroidSystemProxyOverrides(this._proxyHostPort);

  final String _proxyHostPort;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (uri) {
      final host = uri.host.toLowerCase();
      if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
        return 'DIRECT';
      }
      return 'PROXY $_proxyHostPort; DIRECT';
    };
    return client;
  }
}
