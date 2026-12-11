import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/media_mode.dart';
import '../../core/models/source_models.dart';
import '../../core/sources/source_health_service.dart';
import '../../core/sources/source_importer.dart';
import '../../core/sources/source_repository.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';
import '../../widgets/liquid_glass_ui.dart';

/// Unified Data Source Hub supporting:
/// - Wenku8 (轻小说文库) dedicated endpoint/native-channel configuration
/// - Legado JSON bookSources import
/// - Venera / Venera-Next JS ComicSource import
/// - HGhub HPP 1.0 JS plugins & subscription manifests (`manifest.json` / `subs/*.json`)
/// - Personal preloaded bundle export (`personal_bundle.json`) & Open-Source clean reset
class SourceHubPage extends StatefulWidget {
  const SourceHubPage({
    super.key,
    required this.controller,
    this.onOpenInDiscovery,
  });

  final AppController controller;
  final void Function(MediaMode mode, SourceDefinition? source)?
  onOpenInDiscovery;

  @override
  State<SourceHubPage> createState() => _SourceHubPageState();
}

class _SourceHubPageState extends State<SourceHubPage> {
  MediaMode? _filterMode;
  bool _busy = false;
  int _visibleLimit = 40;
  final TextEditingController _filterQueryCtrl = TextEditingController();

  @override
  void dispose() {
    _filterQueryCtrl.dispose();
    super.dispose();
  }

  SourceRepository get _repo => widget.controller.sourceRepository;

  void _showSnack(String msg, {SnackBarAction? action}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 82),
        content: Text(msg),
        action: action,
        duration: Duration(seconds: action != null ? 6 : 4),
      ),
    );
  }

  Future<void> _handleImportResult(
    SourceImportResult res, {
    String? prefix,
  }) async {
    if (res.hasAuxiliaryRules) {
      final parts = <String>[];
      if (res.replaceRules.isNotEmpty) {
        final added = await widget.controller.textProcessor.importReplaceRules(
          res.replaceRules,
        );
        parts.add('净化规则 $added 条');
      }
      if (res.txtTocRules.isNotEmpty) {
        final added = await widget.controller.textProcessor.importTxtTocRules(
          res.txtTocRules,
        );
        parts.add('TXT 分章规则 $added 条');
      }
      if (res.httpTtsConfigs.isNotEmpty) {
        final added = await widget.controller.textProcessor
            .importHttpTtsConfigs(res.httpTtsConfigs);
        parts.add('HTTP TTS 源 $added 条');
      }
      _showSnack('已识别「${res.detectedLabel}」并导入：${parts.join('、')}');
      return;
    }

    widget.controller.activateImportedSources(res.sources);

    final hasUnresolvedRelative = res.sources.any((s) {
      final hasInline =
          (s.config['script']?.toString().trim().isNotEmpty ?? false);
      final remote = s.config['remoteScriptUrl']?.toString().trim() ?? '';
      return !hasInline &&
          remote.isNotEmpty &&
          !remote.startsWith('http://') &&
          !remote.startsWith('https://');
    });

    final visibleImported = [
      for (final s in res.sources)
        if (s.enabled &&
            s.protocol != SourceProtocol.local &&
            !AppController.isTemplatePlaceholderSource(s) &&
            (!s.mature || _repo.allowMature))
          s,
    ];

    SourceDefinition? preferred;
    MediaMode? targetMode;
    for (final s in visibleImported) {
      if (s.mediaModes.contains(widget.controller.mode)) {
        preferred = s;
        targetMode = widget.controller.mode;
        break;
      }
    }
    if (preferred == null && visibleImported.isNotEmpty) {
      preferred = visibleImported.first;
      targetMode = preferred.mediaModes.first;
    }

    final modeSummary = {
      for (final s in res.sources)
        for (final m in s.mediaModes) m.label,
    }.join('/');
    final baseMsg =
        prefix ??
        '已识别「${res.detectedLabel}」，导入 ${res.sources.length} 个数据源${modeSummary.isNotEmpty ? '（$modeSummary）' : ''}';
    final msg = hasUnresolvedRelative
        ? '$baseMsg。提示：清单内含相对脚本路径，建议改用「URL 订阅导入」才能拉取对应 .js 插件。'
        : baseMsg;

    _showSnack(
      msg,
      action:
          (preferred != null &&
              targetMode != null &&
              widget.onOpenInDiscovery != null)
          ? SnackBarAction(
              label: '去${targetMode.label}查看',
              onPressed: () =>
                  widget.onOpenInDiscovery!(targetMode!, preferred),
            )
          : null,
    );
  }

  Future<T?> _showGlassDialog<T>(Widget dialog) => showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭',
    barrierColor: Colors.black.withValues(alpha: 0.16),
    transitionDuration: const Duration(milliseconds: 200),
    transitionBuilder: (ctx, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
    pageBuilder: (_, _, _) => dialog,
  );

  Future<void> _showUrlImportDialog() async {
    final url = await _showGlassDialog<String>(const _UrlImportDialog());
    if (url == null || url.isEmpty) return;

    setState(() => _busy = true);
    try {
      final res = await _repo.importFromUrl(url);
      await _handleImportResult(res);
    } catch (e) {
      _showSnack('导入失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showPasteImportDialog() async {
    final raw = await _showGlassDialog<String>(const _PasteImportDialog());
    if (raw == null || raw.trim().isEmpty) return;

    final trimmed = raw.trim();
    // If user pasted an HTTP(S) URL into "粘贴导入", route automatically to URL import!
    final looksLikeSingleUrl =
        !trimmed.contains('\n') &&
        RegExp(r'^https?://', caseSensitive: false).hasMatch(trimmed);
    if (looksLikeSingleUrl) {
      setState(() => _busy = true);
      try {
        final res = await _repo.importFromUrl(trimmed);
        await _handleImportResult(res);
      } catch (e) {
        _showSnack('导入失败：$e');
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }

    setState(() => _busy = true);
    try {
      final res = await _repo.importFromText(raw);
      await _handleImportResult(res);
    } catch (e) {
      _showSnack('解析失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickLocalSourceFile() async {
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: '数据源文件 (.json / .txt / .js / .m3u / .m3u8)',
            extensions: ['json', 'txt', 'js', 'm3u', 'm3u8'],
            mimeTypes: [
              'application/json',
              'text/plain',
              'text/javascript',
              'application/javascript',
              'application/octet-stream',
              '*/*',
            ],
            uniformTypeIdentifiers: [
              'public.json',
              'public.plain-text',
              'public.javascript-source',
              'public.data',
            ],
          ),
        ],
      );
      if (file == null) return;
      setState(() => _busy = true);
      final bytes = await file.readAsBytes();
      final text = utf8.decode(bytes, allowMalformed: true);
      final res = await _repo.importFromText(text);
      await _handleImportResult(
        res,
        prefix: '从 ${file.name} 导入「${res.detectedLabel}」共 ${res.sources.length} 项',
      );
    } catch (e) {
      _showSnack('文件导入失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showWenku8ConfigDialog() async {
    final result = await _showGlassDialog<_Wenku8FormResult>(
      const _Wenku8ConfigDialog(),
    );

    if (result != null) {
      final saved = await _repo.upsertWenku8Source(
        name: result.name,
        transport: result.transport,
        baseUrl: result.baseUrl,
        imageBaseUrl: result.imageBaseUrl,
      );
      widget.controller.activateImportedSources([saved]);
      _showSnack(
        '已保存轻小说文库数据源配置',
        action: widget.onOpenInDiscovery != null
            ? SnackBarAction(
                label: '去小说查看',
                onPressed: () =>
                    widget.onOpenInDiscovery!(MediaMode.novel, saved),
              )
            : null,
      );
    }
  }

  Future<void> _exportPersonalBundle() async {
    final jsonText = _repo.exportPersonalBundleJson(
      includeMature: _repo.allowMature,
    );
    await Clipboard.setData(ClipboardData(text: jsonText));
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('个人预置数据源包已复制'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '已将当前全部数据源导出为标准 JSON 并复制到剪贴板。将其保存至：',
              style: TextStyle(fontSize: 12.5),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              color: Theme.of(context).colorScheme.surfaceContainer,
              child: const SelectableText(
                'assets/sources/personal_bundle.json',
                style: TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '该路径已被 .gitignore 忽略，不会泄露到开源仓库；打包自用版时加上 --dart-define=PRELOAD_PERSONAL_SOURCES=true 即可开箱自带这些数据源。',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final health = widget.controller.sourceHealth;
    return ListenableBuilder(
      listenable: Listenable.merge([_repo, health]),
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final modeFiltered = _repo.visibleSources(mode: _filterMode);
        final query = _filterQueryCtrl.text.trim().toLowerCase();
        final sources = query.isEmpty
            ? modeFiltered
            : [
                for (final s in modeFiltered)
                  if ('${s.name} ${s.description} ${s.protocol.shortTag} ${s.config['baseUrl'] ?? ''} ${s.config['bookSourceUrl'] ?? ''}'
                      .toLowerCase()
                      .contains(query))
                    s,
              ];
        final brokenEnabledIds = [
          for (final s in modeFiltered)
            if (s.enabled &&
                health.recordFor(s.id).status == SourceHealthStatus.broken)
              s.id,
        ];
        final hasAnyHealthFailure = _repo.allSources.any(
          (s) => health.recordFor(s.id).status == SourceHealthStatus.broken,
        );
        final hiddenMatureCount = _repo.allowMature
            ? 0
            : _repo.allSources.where((s) => s.mature).length;

        return ListView(
          padding: EdgeInsets.fromLTRB(
            22,
            MediaQuery.paddingOf(context).top + 70,
            22,
            MediaQuery.paddingOf(context).bottom + 116,
          ),
          children: [
            ArchiveSection(
              title: '数据源与插件中心',
              code: '03 / SOURCE HUB',
              trailing: _busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.8),
                    )
                  : Text(
                      '共 ${_repo.allSources.length} 源',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
            ),
            const SizedBox(height: 14),

            // Clean borderless Wenku8 liquid-glass import pills (zero cluttered Material borders)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                LiquidGlassPill(
                  key: const ValueKey('btn-import-url'),
                  label: 'URL 订阅导入',
                  selected: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 9,
                  ),
                  onTap: () {
                    if (!_busy) unawaited(_showUrlImportDialog());
                  },
                ),
                LiquidGlassPill(
                  key: const ValueKey('btn-import-file'),
                  label: '本地 JSON/JS',
                  selected: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 9,
                  ),
                  onTap: () {
                    if (!_busy) unawaited(_pickLocalSourceFile());
                  },
                ),
                LiquidGlassPill(
                  key: const ValueKey('btn-import-paste'),
                  label: '粘贴导入',
                  selected: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 9,
                  ),
                  onTap: () {
                    if (!_busy) unawaited(_showPasteImportDialog());
                  },
                ),
                LiquidGlassPill(
                  key: const ValueKey('btn-config-wenku8'),
                  label: '轻小说文库',
                  selected: false,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 9,
                  ),
                  onTap: () {
                    if (!_busy) unawaited(_showWenku8ConfigDialog());
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                LiquidGlassPill(
                  key: const ValueKey('btn-probe-sources'),
                  label: health.probingAll
                      ? '验源中 ${health.probedCount}/${health.probeTotal}'
                      : '一键测速验源',
                  selected: false,
                  fontSize: 12,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  onTap: () {
                    if (health.probingAll) return;
                    unawaited(() async {
                      final targets = [
                        for (final s in sources)
                          if (s.enabled &&
                              s.protocol != SourceProtocol.local &&
                              !AppController.isTemplatePlaceholderSource(s))
                            s,
                      ];
                      if (targets.isEmpty) {
                        _showSnack('当前没有可测速的真实线上源');
                        return;
                      }
                      final summary = await health.probeAll(
                        targets,
                        runtime: widget.controller.mediaRuntime,
                      );
                      _showSnack(
                        '测速验源完成：正常 ${summary.healthy} · 空结果 ${summary.degraded} · 不可用 ${summary.broken}',
                      );
                    }());
                  },
                ),
                if (hasAnyHealthFailure)
                  LiquidGlassPill(
                    key: const ValueKey('btn-reset-circuit'),
                    label: '重置熔断',
                    selected: false,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    onTap: () {
                      health.resetAll();
                      _showSnack('已重置全部熔断状态，可重新测速或浏览');
                    },
                  ),
                if (brokenEnabledIds.isNotEmpty)
                  LiquidGlassPill(
                    key: const ValueKey('btn-disable-broken'),
                    label: '禁用失效源 (${brokenEnabledIds.length})',
                    selected: false,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    onTap: () {
                      unawaited(() async {
                        final cnt = await _repo.setSourcesEnabled(
                          brokenEnabledIds,
                          false,
                        );
                        _showSnack('已一键禁用 $cnt 个失效源');
                      }());
                    },
                  ),
                LiquidGlassPill(
                  key: const ValueKey('btn-load-template'),
                  label: '载入离线模板',
                  selected: false,
                  fontSize: 12,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  onTap: () {
                    unawaited(() async {
                      final res = await _repo.importExampleTemplate();
                      _showSnack('已载入 4 协议结构模板（${res.sources.length} 项）');
                    }());
                  },
                ),
                LiquidGlassPill(
                  key: const ValueKey('btn-export-bundle'),
                  label: '导出预置包',
                  selected: false,
                  fontSize: 12,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  onTap: () => unawaited(_exportPersonalBundle()),
                ),
                if (_repo.allSources.isNotEmpty)
                  LiquidGlassPill(
                    key: const ValueKey('btn-reset-oss'),
                    label: '清空全部源',
                    selected: false,
                    fontSize: 12,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    onTap: () {
                      unawaited(() async {
                        await _repo.resetToOpenSourceClean();
                        await widget.controller.feedCache.clear();
                        _showSnack('已清空线上源与发现页缓存，恢复为开源纯净状态');
                      }());
                    },
                  ),
              ],
            ),

            // Subscriptions section
            if (_repo.subscriptions.isNotEmpty) ...[
              const SizedBox(height: 20),
              const ArchiveSection(
                title: '已订阅清单',
                code: 'SUBSCRIPTIONS',
              ),
              const SizedBox(height: 10),
              for (final sub in _repo.subscriptions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ArchivePanel(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  ArchiveCode(sub.protocol.shortTag, inverse: true),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      sub.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                sub.url,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '刷新订阅',
                          onPressed: _busy
                              ? null
                              : () async {
                                  setState(() => _busy = true);
                                  try {
                                    final r = await _repo.refreshSubscription(
                                      sub,
                                    );
                                    _showSnack(
                                      '订阅已刷新，共 ${r.sources.length} 个数据源',
                                    );
                                  } catch (e) {
                                    _showSnack('刷新失败：$e');
                                  } finally {
                                    if (mounted) setState(() => _busy = false);
                                  }
                                },
                          icon: const Icon(CupertinoIcons.refresh, size: 17),
                        ),
                        IconButton(
                          tooltip: '删除订阅',
                          onPressed: () => unawaited(
                            _repo.removeSubscription(sub.id),
                          ),
                          icon: const Icon(CupertinoIcons.xmark, size: 16),
                        ),
                      ],
                    ),
                  ),
                ),
            ],

            // Mode filter chips & quick search (scales smoothly to 400+ imported sources)
            const SizedBox(height: 20),
            ArchiveSection(
              title: '已导入数据源',
              code: 'INSTALLED SOURCES',
              trailing: ArchiveCode('${sources.length} VISIBLE'),
            ),
            if (_repo.allSources.length > 4) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _filterQueryCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索已导入源名称 / 域名 / 协议...',
                  prefixIcon: const Icon(CupertinoIcons.search, size: 15),
                  suffixIcon: _filterQueryCtrl.text.isNotEmpty
                      ? IconButton(
                          onPressed: () {
                            _filterQueryCtrl.clear();
                            setState(() {});
                          },
                          icon: const Icon(CupertinoIcons.xmark_circle, size: 15),
                        )
                      : null,
                ),
              ),
            ],
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: LiquidGlassPill(
                      label: '全部',
                      selected: _filterMode == null,
                      onTap: () => setState(() => _filterMode = null),
                    ),
                  ),
                  for (final m in MediaMode.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: LiquidGlassPill(
                        label: m.label,
                        selected: _filterMode == m,
                        onTap: () => setState(() => _filterMode = m),
                      ),
                    ),
                ],
              ),
            ),

            if (hiddenMatureCount > 0) ...[
              const SizedBox(height: 10),
              Text(
                '已按默认合规策略隐藏 $hiddenMatureCount 个 18+ 源（可在设置页开启）',
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],

            const SizedBox(height: 12),
            if (sources.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 30),
                child: Column(
                  children: [
                    Text(
                      '暂无已导入数据源',
                      style: ArchiveDesign.serifTitle(context, size: 15.5),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '点击上方按钮导入 URL 订阅、本地 JSON/JS 或配置轻小说文库。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              for (final src in sources.take(_visibleLimit))
                _SourceTile(
                  source: src,
                  healthRecord: health.recordFor(src.id),
                  onProbe:
                      (src.enabled &&
                          src.protocol != SourceProtocol.local &&
                          !AppController.isTemplatePlaceholderSource(src))
                      ? () async {
                          final rec = await health.probeSource(
                            src,
                            runtime: widget.controller.mediaRuntime,
                          );
                          _showSnack('${src.name}：${rec.badgeLabel}');
                        }
                      : null,
                  onOpen:
                      (src.enabled &&
                          src.protocol != SourceProtocol.local &&
                          widget.onOpenInDiscovery != null)
                      ? () {
                          final m = src.mediaModes.contains(
                                  widget.controller.mode,
                                )
                              ? widget.controller.mode
                              : src.mediaModes.first;
                          widget.onOpenInDiscovery!(m, src);
                        }
                      : null,
                  onToggle: (v) =>
                      unawaited(_repo.toggleSourceEnabled(src.id, v)),
                  onDelete: () => unawaited(_repo.removeSource(src.id)),
                ),
              if (sources.length > _visibleLimit)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Center(
                    child: LiquidGlassPill(
                      label: '显示更多源（已显示 $_visibleLimit / ${sources.length}）',
                      selected: false,
                      fontSize: 12.5,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 9,
                      ),
                      onTap: () => setState(() => _visibleLimit += 60),
                    ),
                  ),
                ),
            ],
          ],
        );
      },
    );
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.source,
    required this.healthRecord,
    required this.onToggle,
    required this.onDelete,
    this.onProbe,
    this.onOpen,
  });

  final SourceDefinition source;
  final SourceHealthRecord healthRecord;
  final ValueChanged<bool> onToggle;
  final VoidCallback onDelete;
  final VoidCallback? onProbe;
  final VoidCallback? onOpen;

  Widget _softTag(
    BuildContext context,
    String text, {
    Color? color,
    bool inverse = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: inverse
            ? scheme.onSurface
            : (color ?? scheme.onSurface).withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
        child: Text(
          text,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: inverse
                ? scheme.surface
                : (color ?? scheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final healthColor = switch (healthRecord.status) {
      SourceHealthStatus.healthy => const Color(0xFF1F7A52),
      SourceHealthStatus.degraded => const Color(0xFF9C6B1F),
      SourceHealthStatus.broken => scheme.error,
      SourceHealthStatus.untested => scheme.onSurfaceVariant,
    };
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onOpen,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 13),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: Theme.of(context).dividerColor,
              width: 0.6,
            ),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ArchiveCode(source.protocol.shortTag, inverse: true),
                      for (final m in source.mediaModes)
                        _softTag(context, m.label),
                      if (healthRecord.status != SourceHealthStatus.untested)
                        _softTag(
                          context,
                          healthRecord.badgeLabel,
                          color: healthColor,
                        ),
                      if (source.isPersonalPreload) _softTag(context, '预置'),
                      if (source.mature)
                        _softTag(context, '18+', color: scheme.error),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    source.name,
                    style: ArchiveDesign.serifTitle(
                      context,
                      size: 15.5,
                      weight: FontWeight.w600,
                    ),
                  ),
                  if (source.description.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      source.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  if (healthRecord.status == SourceHealthStatus.broken &&
                      (healthRecord.lastError ?? '').trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '原因：${healthRecord.lastError!.trim()}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: scheme.error),
                    ),
                  ],
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'v${source.version} · ${source.author}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.78,
                            ),
                          ),
                        ),
                      ),
                      if (onOpen != null)
                        Text(
                          '浏览 →',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurface,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                LiquidGlassSwitch(value: source.enabled, onChanged: onToggle),
                const SizedBox(height: 6),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (onProbe != null)
                      IconButton(
                        tooltip: '测试该源延迟',
                        onPressed: onProbe,
                        icon: Icon(
                          CupertinoIcons.speedometer,
                          size: 15,
                          color: healthColor,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                    IconButton(
                      tooltip: '删除源',
                      onPressed: onDelete,
                      icon: Icon(
                        CupertinoIcons.trash,
                        size: 15,
                        color: scheme.onSurfaceVariant,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared floating Wenku8 liquid-glass modal wrapper for source import dialogs.
class _GlassModalFrame extends StatelessWidget {
  const _GlassModalFrame({
    required this.title,
    required this.child,
    required this.actions,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: AnimatedPadding(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.fromLTRB(
            18,
            18,
            18,
            viewInsets.bottom + 18,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: LiquidGlassSurface(
                borderRadius: 28,
                blurSigma: 26,
                opacity: 0.84,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.25,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => Navigator.pop(context),
                            child: Container(
                              width: 30,
                              height: 30,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: scheme.onSurface.withValues(alpha: 0.06),
                              ),
                              child: Icon(
                                CupertinoIcons.xmark,
                                size: 14,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      child,
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          for (var i = 0; i < actions.length; i++) ...[
                            if (i > 0) const SizedBox(width: 8),
                            actions[i],
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UrlImportDialog extends StatefulWidget {
  const _UrlImportDialog();

  @override
  State<_UrlImportDialog> createState() => _UrlImportDialogState();
}

class _UrlImportDialogState extends State<_UrlImportDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _GlassModalFrame(
      title: '通过 URL 订阅或导入源',
      actions: [
        LiquidGlassPill(
          label: '取消',
          selected: false,
          onTap: () => Navigator.pop(context),
        ),
        LiquidGlassPill(
          label: '拉取并导入',
          selected: true,
          onTap: () => Navigator.pop(context, _ctrl.text.trim()),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '自动识别 TVBox/影视仓、苹果 CMS、HGhub、Kazumi、M3U、Legado 书源及 Venera 漫画源链接。',
            style: TextStyle(
              fontSize: 13,
              height: 1.55,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey('source-url-input'),
            controller: _ctrl,
            autofocus: true,
            style: const TextStyle(fontSize: 14),
            textInputAction: TextInputAction.done,
            onSubmitted: (v) => Navigator.pop(context, v.trim()),
            decoration: const InputDecoration(
              hintText: '粘贴订阅 URL、苹果 CMS 接口或 GitHub 链接',
            ),
          ),
        ],
      ),
    );
  }
}

class _PasteImportDialog extends StatefulWidget {
  const _PasteImportDialog();

  @override
  State<_PasteImportDialog> createState() => _PasteImportDialogState();
}

class _PasteImportDialogState extends State<_PasteImportDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _GlassModalFrame(
      title: '粘贴 JSON / JS 数据源',
      actions: [
        LiquidGlassPill(
          label: '导入剪贴板',
          selected: false,
          onTap: () async {
            final navigator = Navigator.of(context);
            final data = await Clipboard.getData('text/plain');
            final text = data?.text;
            if (text == null || text.trim().isEmpty || !mounted) return;
            if (text.length > 6000) {
              navigator.pop(text);
              return;
            }
            _ctrl.text = text;
          },
        ),
        LiquidGlassPill(
          label: '取消',
          selected: false,
          onTap: () => Navigator.pop(context),
        ),
        LiquidGlassPill(
          key: const ValueKey('source-paste-confirm'),
          label: '解析导入',
          selected: true,
          onTap: () => Navigator.pop(context, _ctrl.text),
        ),
      ],
      child: TextField(
        key: const ValueKey('source-paste-input'),
        controller: _ctrl,
        maxLines: 8,
        style: const TextStyle(fontSize: 13, height: 1.5),
        decoration: const InputDecoration(
          hintText:
              '粘贴 Legado 书源 JSON、TVBox 配置、HGhub/Venera .js 插件或 OmniArchive 源包...',
        ),
      ),
    );
  }
}

class _Wenku8FormResult {
  const _Wenku8FormResult({
    required this.name,
    required this.transport,
    required this.baseUrl,
    required this.imageBaseUrl,
  });

  final String name;
  final String transport;
  final String baseUrl;
  final String imageBaseUrl;
}

class _Wenku8ConfigDialog extends StatefulWidget {
  const _Wenku8ConfigDialog();

  @override
  State<_Wenku8ConfigDialog> createState() => _Wenku8ConfigDialogState();
}

class _Wenku8ConfigDialogState extends State<_Wenku8ConfigDialog> {
  final TextEditingController _nameCtrl = TextEditingController(text: '轻小说文库');
  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _imgCtrl = TextEditingController();
  int _transportIdx = 0;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _imgCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isHttp = _transportIdx == 0;
    return _GlassModalFrame(
      title: '轻小说文库源配置',
      actions: [
        LiquidGlassPill(
          label: '取消',
          selected: false,
          onTap: () => Navigator.pop(context),
        ),
        LiquidGlassPill(
          key: const ValueKey('wenku8-save-btn'),
          label: '保存配置',
          selected: true,
          onTap: () => Navigator.pop(
            context,
            _Wenku8FormResult(
              name: _nameCtrl.text,
              transport: isHttp ? 'http_relay' : 'native_channel',
              baseUrl: _urlCtrl.text,
              imageBaseUrl: _imgCtrl.text,
            ),
          ),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '开源版本不内置私有接口密钥，可接入自建中继接口或在原生构建中启用通道。',
            style: TextStyle(
              fontSize: 13,
              height: 1.55,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          LiquidGlassSegmentedBar(
            labels: const ['HTTP 中继', '原生通道'],
            selectedIndex: _transportIdx,
            onChanged: (i) => setState(() => _transportIdx = i),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _nameCtrl,
            style: const TextStyle(fontSize: 14),
            decoration: const InputDecoration(labelText: '数据源名称'),
          ),
          if (isHttp) ...[
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('wenku8-url-input'),
              controller: _urlCtrl,
              style: const TextStyle(fontSize: 14),
              decoration: const InputDecoration(
                labelText: 'API / 中继接口地址',
                hintText: 'https://your-relay.example/wenku8',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _imgCtrl,
              style: const TextStyle(fontSize: 14),
              decoration: const InputDecoration(
                labelText: '封面图床前缀（可选）',
                hintText: 'https://your-img-host.example/image',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
