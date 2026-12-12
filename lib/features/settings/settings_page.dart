import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/display/frame_rate_settings.dart';
import '../../core/sources/source_repository.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';
import '../../widgets/liquid_glass_ui.dart';

/// Wenku8_Flutter-aligned archival settings page:
/// - Display Refresh Rate control (自动高刷 / 系统调度 / 60/90/120Hz+)
/// - Theme mode (System / Light Warm Paper / Dark Ink) with silky glass pills
/// - Performance & motion toggles (3D Shelf/Disc, Disc Spin, Glass Blur, Reduce Motion)
/// - Adult/Mature source gate & build diagnostics
/// - Bookmarks & Excerpts Markdown export
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});

  final AppController controller;

  Future<void> _exportBookmarks(BuildContext context) async {
    final md = controller.exportBookmarksMarkdown();
    await Clipboard.setData(ClipboardData(text: md));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已将 ${controller.bookmarks.length} 条书签与摘录导出为 Markdown 并复制'),
      ),
    );
  }

  Widget _toggleRow(
    BuildContext context, {
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (subtitle != null && subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2.5),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 11.5, height: 1.4, color: muted),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          LiquidGlassSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final perf = controller.performance;
    final repo = controller.sourceRepository;
    final scheme = Theme.of(context).colorScheme;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        22,
        MediaQuery.paddingOf(context).top + 70,
        22,
        MediaQuery.paddingOf(context).bottom + 116,
      ),
      children: [
        const ArchiveSection(
          title: '外观与刷新率',
          code: '04 / APPEARANCE & MOTION',
          subtitle: '沿用 Wenku8_Flutter 的高刷新率调度、奶白档案纸面与性能降级选项。',
        ),
        const SizedBox(height: 12),

        // 1:1 Wenku8_Flutter Refresh Rate Card
        const FrameRateOptions(),
        const SizedBox(height: 12),

        ArchivePanel(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ArchiveCode('THEME MODE'),
              const SizedBox(height: 10),
              LiquidGlassSegmentedBar(
                labels: const ['跟随系统', '暖白纸面', '深夜暗墨'],
                selectedIndex: switch (controller.themeMode) {
                  ThemeMode.system => 0,
                  ThemeMode.light => 1,
                  ThemeMode.dark => 2,
                },
                onChanged: (idx) {
                  final next = switch (idx) {
                    1 => ThemeMode.light,
                    2 => ThemeMode.dark,
                    _ => ThemeMode.system,
                  };
                  unawaited(controller.setThemeMode(next));
                },
              ),
              const SizedBox(height: 12),
              _toggleRow(
                context,
                title: '立体书架 / 立体光盘匣（3D）',
                subtitle: '关闭后降级为轻量平铺卡片轮播',
                value: perf.shelf3d,
                onChanged: (v) => unawaited(
                  controller.updatePerformance(perf.copyWith(shelf3d: v)),
                ),
              ),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
              _toggleRow(
                context,
                title: '影视/动漫光盘抽出自转动画',
                subtitle: '居中焦点光盘滑出碟匣后缓慢匀速旋转',
                value: perf.discSpin,
                onChanged: (v) => unawaited(
                  controller.updatePerformance(perf.copyWith(discSpin: v)),
                ),
              ),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
              _toggleRow(
                context,
                title: '奶白液态玻璃模糊滤镜',
                subtitle: '低性能设备可关闭以减少离屏渲染开销',
                value: perf.glassBlur,
                onChanged: (v) => unawaited(
                  controller.updatePerformance(perf.copyWith(glassBlur: v)),
                ),
              ),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
              _toggleRow(
                context,
                title: '减弱动态效果',
                subtitle: '关闭过渡动画与弹性缩放，即时响应',
                value: perf.reduceMotion,
                onChanged: (v) => unawaited(
                  controller.updatePerformance(perf.copyWith(reduceMotion: v)),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 22),
        const ArchiveSection(
          title: '数据源合规与分级',
          code: '05 / SOURCE POLICY',
        ),
        const SizedBox(height: 12),
        ArchivePanel(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            children: [
              _toggleRow(
                context,
                title: '显示标记为 mature 的成人源',
                subtitle: '默认隐藏 HGhub / Venera 中标有 mature: true 的扩展',
                value: repo.allowMature,
                onChanged: (v) => unawaited(repo.setAllowMature(v)),
              ),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '构建模式诊断',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 2.5),
                          Text(
                            SourceBuildConfig.ossCleanBuild
                                ? '显式开源纯净构建（OSS_CLEAN_BUILD=true）'
                                : (repo.personalBundleDetected
                                      ? '已检测到个人预置数据源包（personal_bundle.json）'
                                      : '标准开源纯净态：无内置第三方线上源，由用户在源库自由导入'),
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.4,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    ArchiveCode(
                      repo.personalBundleDetected ? 'PRELOAD' : 'OSS CLEAN',
                      inverse: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 22),
        ArchiveSection(
          title: '书签与摘录',
          code: '06 / EXCERPTS',
          trailing: LiquidGlassPill(
            label: '导出 Markdown',
            selected: false,
            fontSize: 11.5,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
            onTap: () => unawaited(_exportBookmarks(context)),
          ),
        ),
        const SizedBox(height: 10),
        if (controller.bookmarks.isEmpty)
          ArchivePanel(
            child: Text(
              '暂无书签摘录。在小说阅读器点击右上角 AA →「书签」即可收藏当前章节与摘录，并一键导出为 Markdown。',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          )
        else
          ArchivePanel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < controller.bookmarks.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      color: scheme.outlineVariant.withValues(alpha: 0.45),
                    ),
                  ListTile(
                    dense: true,
                    title: Text(
                      '${controller.bookmarks[i].itemTitle} · ${controller.bookmarks[i].entryTitle}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Text(
                      controller.bookmarks[i].excerpt,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    trailing: IconButton(
                      icon: const Icon(CupertinoIcons.xmark, size: 15),
                      onPressed: () => unawaited(
                        controller.removeBookmark(controller.bookmarks[i].id),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
