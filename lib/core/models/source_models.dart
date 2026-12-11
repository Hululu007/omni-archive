import 'package:flutter/foundation.dart';

import 'media_mode.dart';

/// Open plugin / source protocols supported by OmniArchive, plus local files.
enum SourceProtocol {
  wenku8,
  legado,
  veneraJs,
  hghubHpp,
  macCms,
  kazumi,
  m3u,
  local;

  String get label => switch (this) {
    SourceProtocol.wenku8 => '轻小说文库',
    SourceProtocol.legado => 'Legado / 笔书阁书源',
    SourceProtocol.veneraJs => 'Venera 漫画源',
    SourceProtocol.hghubHpp => 'HGhub HPP 1.0',
    SourceProtocol.macCms => '苹果 CMS / TVBox 源',
    SourceProtocol.kazumi => 'Kazumi 动漫规则',
    SourceProtocol.m3u => 'M3U 直播 / 片单',
    SourceProtocol.local => '本地归档',
  };

  String get shortTag => switch (this) {
    SourceProtocol.wenku8 => 'WENKU8',
    SourceProtocol.legado => 'LEGADO',
    SourceProtocol.veneraJs => 'VENERA',
    SourceProtocol.hghubHpp => 'HPP-1.0',
    SourceProtocol.macCms => 'MACCMS',
    SourceProtocol.kazumi => 'KAZUMI',
    SourceProtocol.m3u => 'M3U',
    SourceProtocol.local => 'LOCAL',
  };

  String get description => switch (this) {
    SourceProtocol.wenku8 => '兼容 Wenku8 XML 目录/搜索/正文插图协议（支持自定义接口/中继或运行库）',
    SourceProtocol.legado => '兼容 Legado 2.0/3.0 与笔书阁 JSON 书源/图源（JSONPath / CSS / 正则）',
    SourceProtocol.veneraJs => '兼容 Venera / Venera-Next 单文件 ComicSource JS 与 index.json 漫画仓库',
    SourceProtocol.hghubHpp => '兼容 HGhub HPP 1.0 单文件 JS 影视/动漫插件与订阅列表',
    SourceProtocol.macCms => '兼容苹果 CMS v10 采集接口（api.php/provide/vod）及 TVBox / 影视仓 sites 配置',
    SourceProtocol.kazumi => '兼容 Kazumi 开源动漫番剧规则 JSON（XPath / 搜索与多线路选集）',
    SourceProtocol.m3u => '兼容标准 M3U / M3U8 影视点播与直播频道片单',
    SourceProtocol.local => '本地 TXT / EPUB / CBZ / ZIP / MP4 / M3U8 文件导入',
  };

  static SourceProtocol fromKey(String raw) => SourceProtocol.values.firstWhere(
    (p) => p.name.toLowerCase() == raw.trim().toLowerCase(),
    orElse: () => SourceProtocol.legado,
  );
}

/// Unified persisted descriptor for any user-imported or personally preloaded data source.
@immutable
class SourceDefinition {
  const SourceDefinition({
    required this.id,
    required this.name,
    required this.protocol,
    required this.mediaModes,
    this.version = '1.0.0',
    this.author = 'user',
    this.description = '',
    this.enabled = true,
    this.mature = false,
    this.originUrl,
    this.subscriptionName,
    this.defaultHeaders = const {},
    this.config = const {},
    this.isPersonalPreload = false,
    this.importedAt,
  });

  final String id;
  final String name;
  final SourceProtocol protocol;
  final List<MediaMode> mediaModes;
  final String version;
  final String author;
  final String description;
  final bool enabled;
  final bool mature;
  final String? originUrl;
  final String? subscriptionName;
  final Map<String, String> defaultHeaders;
  final Map<String, dynamic> config;
  final bool isPersonalPreload;
  final DateTime? importedAt;

  bool supportsMode(MediaMode mode) => mediaModes.contains(mode);

  SourceDefinition copyWith({
    String? name,
    List<MediaMode>? mediaModes,
    String? version,
    String? author,
    String? description,
    bool? enabled,
    bool? mature,
    String? originUrl,
    String? subscriptionName,
    Map<String, String>? defaultHeaders,
    Map<String, dynamic>? config,
    bool? isPersonalPreload,
    DateTime? importedAt,
  }) => SourceDefinition(
    id: id,
    name: name ?? this.name,
    protocol: protocol,
    mediaModes: mediaModes ?? this.mediaModes,
    version: version ?? this.version,
    author: author ?? this.author,
    description: description ?? this.description,
    enabled: enabled ?? this.enabled,
    mature: mature ?? this.mature,
    originUrl: originUrl ?? this.originUrl,
    subscriptionName: subscriptionName ?? this.subscriptionName,
    defaultHeaders: defaultHeaders ?? this.defaultHeaders,
    config: config ?? this.config,
    isPersonalPreload: isPersonalPreload ?? this.isPersonalPreload,
    importedAt: importedAt ?? this.importedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'protocol': protocol.name,
    'mediaModes': [for (final m in mediaModes) m.name],
    'version': version,
    'author': author,
    'description': description,
    'enabled': enabled,
    'mature': mature,
    if (originUrl != null) 'originUrl': originUrl,
    if (subscriptionName != null) 'subscriptionName': subscriptionName,
    if (defaultHeaders.isNotEmpty) 'defaultHeaders': defaultHeaders,
    'config': config,
    'isPersonalPreload': isPersonalPreload,
    if (importedAt != null) 'importedAt': importedAt!.toIso8601String(),
  };

  factory SourceDefinition.fromJson(Map<String, dynamic> json) {
    final modesRaw = json['mediaModes'];
    final modes = modesRaw is List && modesRaw.isNotEmpty
        ? [for (final m in modesRaw) MediaMode.fromKey(m.toString())]
        : <MediaMode>[MediaMode.novel];
    final headersRaw = json['defaultHeaders'];
    final headers = <String, String>{};
    if (headersRaw is Map) {
      for (final entry in headersRaw.entries) {
        headers[entry.key.toString()] = entry.value.toString();
      }
    }
    return SourceDefinition(
      id: json['id']?.toString() ?? 'src_${DateTime.now().microsecondsSinceEpoch}',
      name: json['name']?.toString() ?? '未命名数据源',
      protocol: SourceProtocol.fromKey(json['protocol']?.toString() ?? 'legado'),
      mediaModes: modes,
      version: json['version']?.toString() ?? '1.0.0',
      author: json['author']?.toString() ?? 'user',
      description: json['description']?.toString() ?? '',
      enabled: json['enabled'] as bool? ?? true,
      mature: json['mature'] as bool? ?? false,
      originUrl: json['originUrl']?.toString(),
      subscriptionName: json['subscriptionName']?.toString(),
      defaultHeaders: headers,
      config: json['config'] is Map
          ? Map<String, dynamic>.from(json['config'] as Map)
          : const {},
      isPersonalPreload: json['isPersonalPreload'] as bool? ?? false,
      importedAt: DateTime.tryParse(json['importedAt']?.toString() ?? ''),
    );
  }
}

/// Exportable / importable source bundle (used both for user backup and personal preloaded builds).
@immutable
class SourceBundle {
  const SourceBundle({
    required this.name,
    required this.sources,
    this.schema = 'omni-archive-bundle/v1',
    this.description = '',
    this.exportedAt,
  });

  final String schema;
  final String name;
  final String description;
  final DateTime? exportedAt;
  final List<SourceDefinition> sources;

  Map<String, dynamic> toJson() => {
    'schema': schema,
    'name': name,
    'description': description,
    'exportedAt': (exportedAt ?? DateTime.now().toUtc()).toIso8601String(),
    'sources': [for (final s in sources) s.toJson()],
  };

  factory SourceBundle.fromJson(Map<String, dynamic> json) {
    final list = json['sources'] as List? ?? const [];
    return SourceBundle(
      schema: json['schema']?.toString() ?? 'omni-archive-bundle/v1',
      name: json['name']?.toString() ?? '数据源合集包',
      description: json['description']?.toString() ?? '',
      exportedAt: DateTime.tryParse(json['exportedAt']?.toString() ?? ''),
      sources: [
        for (final item in list)
          if (item is Map)
            SourceDefinition.fromJson(Map<String, dynamic>.from(item)),
      ],
    );
  }
}

/// Tracked remote subscription URL (e.g., HGhub subs/vod.json, Legado list, Venera repo).
@immutable
class SourceSubscription {
  const SourceSubscription({
    required this.id,
    required this.name,
    required this.url,
    required this.protocol,
    this.lastUpdatedAt,
    this.sourceCount = 0,
  });

  final String id;
  final String name;
  final String url;
  final SourceProtocol protocol;
  final DateTime? lastUpdatedAt;
  final int sourceCount;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'protocol': protocol.name,
    if (lastUpdatedAt != null) 'lastUpdatedAt': lastUpdatedAt!.toIso8601String(),
    'sourceCount': sourceCount,
  };

  factory SourceSubscription.fromJson(Map<String, dynamic> json) =>
      SourceSubscription(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        url: json['url']?.toString() ?? '',
        protocol: SourceProtocol.fromKey(json['protocol']?.toString() ?? 'hghubHpp'),
        lastUpdatedAt: DateTime.tryParse(json['lastUpdatedAt']?.toString() ?? ''),
        sourceCount: json['sourceCount'] as int? ?? 0,
      );
}
