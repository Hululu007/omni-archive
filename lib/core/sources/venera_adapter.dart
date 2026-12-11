import '../models/media_mode.dart';
import '../models/source_models.dart';

/// Venera / Venera-Next single-file JS ComicSource adapter.
///
/// Inspects and imports UTF-8 `.js` files declaring `class X extends ComicSource`
/// (matching `CyrilPeng/Venera-Next`'s `doc/api/comic_source.zh.md` contract) as
/// well as Venera source index JSON lists.
class VeneraSourceAdapter {
  static bool looksLikeComicSourceJs(String script) =>
      RegExp(r'\bextends\s+ComicSource\b').hasMatch(script);

  static String? _extractStringField(String script, String field) {
    final m = RegExp(
      '$field\\s*=\\s*[\'"]([^\'"]+)[\'"]',
    ).firstMatch(script);
    return m?.group(1)?.trim();
  }

  /// Parse a Venera `.js` ComicSource file into a unified SourceDefinition.
  static SourceDefinition fromJsScript(
    String script, {
    String? originUrl,
    String? subscriptionName,
  }) {
    if (!looksLikeComicSourceJs(script)) {
      throw const FormatException('脚本未声明 `extends ComicSource`，不是有效的 Venera 漫画源');
    }

    final name = _extractStringField(script, 'name') ?? 'Venera 漫画源';
    final key =
        _extractStringField(script, 'key') ??
        'venera_${name.hashCode.abs()}';
    final version = _extractStringField(script, 'version') ?? '1.0.0';
    final minAppVersion = _extractStringField(script, 'minAppVersion') ?? '';
    final url = _extractStringField(script, 'url') ?? originUrl;

    final capabilities = <String>[
      if (RegExp(r'\bexplore\s*=').hasMatch(script)) '探索',
      if (RegExp(r'\bcategory\s*=').hasMatch(script)) '分类',
      if (RegExp(r'\bsearch\s*=').hasMatch(script)) '搜索',
      if (RegExp(r'\bcomic\s*=').hasMatch(script)) '详情与章节',
      if (RegExp(r'\baccount\s*=').hasMatch(script)) '账号',
      if (RegExp(r'\bfavorites\s*=').hasMatch(script)) '网络收藏',
    ];

    return SourceDefinition(
      id: 'venera_$key',
      name: name,
      protocol: SourceProtocol.veneraJs,
      mediaModes: const [MediaMode.manga],
      version: version,
      author: 'Venera 扩展',
      description: capabilities.isEmpty
          ? 'Venera ComicSource JS 漫画源'
          : '能力：${capabilities.join(' · ')}',
      enabled: true,
      mature: RegExp(r'nsfw|r18|adult|hentai', caseSensitive: false).hasMatch(
        '$name $key',
      ),
      originUrl: url,
      subscriptionName: subscriptionName,
      config: {
        'key': key,
        'minAppVersion': minAppVersion,
        'capabilities': capabilities,
        'script': script,
      },
      importedAt: DateTime.now(),
    );
  }

  /// Parse a Venera source repository index entry (`{ name, key, version, url | fileName }`).
  static SourceDefinition fromIndexEntry(
    Map<String, dynamic> entry, {
    required String manifestUrl,
    String? subscriptionName,
  }) {
    final name = entry['name']?.toString().trim() ?? 'Venera 漫画源';
    final key = entry['key']?.toString().trim() ?? 'venera_${name.hashCode.abs()}';
    final version = entry['version']?.toString().trim() ?? '1.0.0';
    final rawUrl =
        (entry['url'] ?? entry['fileName'] ?? entry['file'] ?? '')
            .toString()
            .trim();
    final manifestUri = manifestUrl.isNotEmpty
        ? Uri.tryParse(manifestUrl)
        : null;
    final resolvedUrl = rawUrl.isNotEmpty
        ? (manifestUri != null ? manifestUri.resolve(rawUrl).toString() : rawUrl)
        : manifestUrl;

    final explicitMature =
        entry['nsfw'] as bool? ?? entry['mature'] as bool? ?? false;
    final inferredMature = RegExp(
      r'nsfw|r18|adult|hentai|nhentai|ehentai|hitomi|wnacg|picacg|mh18|hcomic|jcomic|hot_manga|18漫画|禁漫|紳士|绅士|热辣|\bjm\b',
      caseSensitive: false,
    ).hasMatch('$name $key $rawUrl');

    return SourceDefinition(
      id: 'venera_$key',
      name: name,
      protocol: SourceProtocol.veneraJs,
      mediaModes: const [MediaMode.manga],
      version: version,
      author: entry['author']?.toString() ?? 'Venera 仓库',
      description: entry['description']?.toString() ?? 'Venera JS 漫画扩展',
      enabled: true,
      mature: explicitMature || inferredMature,
      originUrl: resolvedUrl,
      subscriptionName: subscriptionName,
      config: {
        'key': key,
        'remoteScriptUrl': resolvedUrl,
      },
      importedAt: DateTime.now(),
    );
  }
}
