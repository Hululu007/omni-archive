import '../models/media_mode.dart';
import '../models/source_models.dart';

/// HGhub HPP 1.0 plugin & subscription manifest adapter.
///
/// Fully compatible with `CoderL98/hghub-plugins` manifests (`manifest.json`,
/// `subs/vod.json`, `subs/18.json`) and single-file HPP 1.0 `.js` plugins
/// (`export const meta = {...}; export default function(hg) {...}`).
class HghubHppAdapter {
  static bool looksLikeHppScript(String script) =>
      RegExp(r'export\s+const\s+meta\s*=').hasMatch(script) &&
      RegExp(r'export\s+default\s+function').hasMatch(script);

  static bool looksLikeSubscriptionManifest(Map<String, dynamic> json) =>
      json['plugins'] is List;

  static String? _extractMetaString(String metaBlock, String key) {
    final m = RegExp(
      "$key\\s*:\\s*['\"]([^'\"]+)['\"]",
    ).firstMatch(metaBlock);
    return m?.group(1)?.trim();
  }

  static bool _extractMetaBool(String metaBlock, String key) {
    final m = RegExp('$key\\s*:\\s*(true|false)').firstMatch(metaBlock);
    return m?.group(1) == 'true';
  }

  /// Auto-classify HGhub plugins between Cinema (`video`) and Anime (`anime`) modes.
  static List<MediaMode> inferMediaModes({
    required String id,
    required String name,
    required String description,
    String? script,
  }) {
    final corpus = '$id $name $description'.toLowerCase();
    final isAnimeHint =
        corpus.contains('动漫') ||
        corpus.contains('番剧') ||
        corpus.contains('动画') ||
        corpus.contains('anime') ||
        corpus.contains('anfuns') ||
        corpus.contains('aowu') ||
        corpus.contains('hanime') ||
        (script != null && script.contains("type: 'anime'"));

    final isVideoHint =
        corpus.contains('影视') ||
        corpus.contains('电影') ||
        corpus.contains('剧集') ||
        corpus.contains('韩剧') ||
        corpus.contains('短剧') ||
        corpus.contains('vod') ||
        corpus.contains('4k');

    if (isAnimeHint && isVideoHint) {
      return const [MediaMode.video, MediaMode.anime];
    }
    if (isAnimeHint) return const [MediaMode.anime];
    return const [MediaMode.video];
  }

  /// Parse a single HPP 1.0 `.js` plugin file.
  static SourceDefinition fromJsScript(
    String script, {
    String? originUrl,
    String? subscriptionName,
  }) {
    if (!looksLikeHppScript(script)) {
      throw const FormatException(
        '脚本缺少 `export const meta` 或 `export default function(hg)`，不是有效的 HGhub HPP 1.0 插件',
      );
    }

    final metaMatch = RegExp(
      r'export\s+const\s+meta\s*=\s*\{([\s\S]*?)\};',
    ).firstMatch(script);
    final metaBlock = metaMatch?.group(1) ?? script;

    final id = _extractMetaString(metaBlock, 'id') ?? 'hpp_${script.hashCode.abs()}';
    final name = _extractMetaString(metaBlock, 'name') ?? id;
    final version = _extractMetaString(metaBlock, 'version') ?? '1.0.0';
    final description =
        _extractMetaString(metaBlock, 'description') ?? 'HGhub HPP 1.0 影视/动漫插件';
    final author = _extractMetaString(metaBlock, 'author') ?? 'community';
    final mature = _extractMetaBool(metaBlock, 'mature');

    final modes = inferMediaModes(
      id: id,
      name: name,
      description: description,
      script: script,
    );

    final referer = _extractMetaString(metaBlock, 'Referer');
    final headers = <String, String>{
      if (referer != null && referer.isNotEmpty) 'Referer': referer,
    };

    return SourceDefinition(
      id: 'hpp_$id',
      name: name,
      protocol: SourceProtocol.hghubHpp,
      mediaModes: modes,
      version: version,
      author: author,
      description: description,
      enabled: true,
      mature: mature,
      originUrl: originUrl,
      subscriptionName: subscriptionName,
      defaultHeaders: headers,
      config: {
        'pluginId': id,
        'protocol': 1,
        'script': script,
      },
      importedAt: DateTime.now(),
    );
  }

  /// Parse a HGhub subscription manifest (`manifest.json`, `subs/vod.json`, `subs/18.json`).
  /// Resolves relative `plugins/<id>.js` paths against [manifestUrl] per HPP spec.
  static ({String name, List<SourceDefinition> sources}) fromManifestJson(
    Map<String, dynamic> manifest, {
    required String manifestUrl,
  }) {
    final subName = manifest['name']?.toString().trim() ?? 'HGhub 插件订阅';
    final plugins = manifest['plugins'] as List? ?? const [];
    final baseUri = manifestUrl.isNotEmpty ? Uri.tryParse(manifestUrl) : null;
    final result = <SourceDefinition>[];

    for (final raw in plugins) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final id = map['id']?.toString().trim() ?? '';
      final name = map['name']?.toString().trim() ?? id;
      if (id.isEmpty && name.isEmpty) continue;
      final version = map['version']?.toString().trim() ?? '1.0.0';
      final description = map['description']?.toString().trim() ?? '';
      final rawPluginUrl = map['url']?.toString().trim() ?? '';
      String resolvedUrl = rawPluginUrl;
      if (baseUri != null && rawPluginUrl.isNotEmpty) {
        // hghub-plugins places `subs/vod.json` in `subs/` while entries still use
        // root-relative `plugins/<id>.js`. Resolve against parent dir when inside `/subs/`.
        final effectiveBase =
            (baseUri.path.contains('/subs/') &&
                rawPluginUrl.startsWith('plugins/'))
            ? baseUri.resolve('../')
            : baseUri;
        resolvedUrl = effectiveBase.resolve(rawPluginUrl).toString();
      }
      final mature = map['mature'] as bool? ?? false;

      final modes = inferMediaModes(
        id: id,
        name: name,
        description: description,
      );

      result.add(
        SourceDefinition(
          id: 'hpp_${id.isNotEmpty ? id : name.hashCode.abs()}',
          name: name,
          protocol: SourceProtocol.hghubHpp,
          mediaModes: modes,
          version: version,
          author: map['author']?.toString() ?? 'HGhub 订阅',
          description: description,
          enabled: true,
          mature: mature,
          originUrl: resolvedUrl.isNotEmpty ? resolvedUrl : manifestUrl,
          subscriptionName: subName,
          config: {
            'pluginId': id,
            'protocol': 1,
            'remoteScriptUrl': resolvedUrl,
          },
          importedAt: DateTime.now(),
        ),
      );
    }

    return (name: subName, sources: result);
  }
}
