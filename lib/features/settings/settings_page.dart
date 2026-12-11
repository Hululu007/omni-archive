import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/sources/source_repository.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';

/// Wenku8 + AzukiReader archival settings page:
/// - Theme mode (System / Light Warm Paper / Dark Ink)
/// - Performance & motion toggles (3D Shelf/Disc, Disc Spin, Glass Blur, Reduce Motion)
/// - Adult/Mature source gate (matching hghub-plugins policy)
/// - Bookmarks & Excerpts Markdown export
/// - Open-Source Clean vs Personal Preload diagnostics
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
          title: '外观与动效',
          code: '04 / APPEARANCE & MOTION',
          subtitle: '沿用 Wenku8_Flutter 的奶白档案纸面与性能降级选项，可独立开关 3D 书架与光盘旋转。',
        ),
        const SizedBox(height: 12),
        ArchivePanel(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ArchiveCode('THEME MODE'),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: ThemeMode.system,
                      label: Text(
                        '跟随系统',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      label: Text(
                        '暖白纸面',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                    ButtonSegment(
                      value: ThemeMode.dark,
                      label: Text(
                        '深夜暗墨',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                  selected: {controller.themeMode},
                  onSelectionChanged: (s) =>
                      unawaited(controller.setThemeMode(s.first)),
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('立体书架 / 立体光盘匣（3D）', style: TextStyle(fontSize: 13.5)),
                subtitle: const Text(
                  '关闭后降级为轻量平铺卡片轮播',
                  style: TextStyle(fontSize: 11.5),
                ),
                value: perf.shelf3d,
                onChanged: (v) => unawaited(
                  controller.updatePerformance(perf.copyWith(shelf3d: v)),
                ),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('影视/动漫光盘抽出自转动画', style: TextStyle(fontSize: 13.5)),
                subtitle: const Text(
                  '居中焦点光盘滑出碟匣后缓慢匀速旋转',
                  style: TextStyle(fontSize: 11.5),
                ),
                value: perf.discSpin,
                onChanged: (v) => unawaited(
                  controller.updatePerformance(perf.copyWith(discSpin: v)),
                ),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('奶白玻璃模糊滤镜', style: TextStyle(fontSize: 13.5)),
                subtitle: const Text(
                  '低性能设备可关闭以减少离屏渲染开销',
                  style: TextStyle(fontSize: 11.5),
                ),
                value: perf.glassBlur,
                onChanged: (v) => unawaited(
                  controller.updatePerformance(perf.copyWith(glassBlur: v)),
                ),
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('减弱动态效果', style: TextStyle(fontSize: 13.5)),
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            children: [
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('显示标记为 mature 的成人源', style: TextStyle(fontSize: 13.5)),
                subtitle: const Text(
                  '默认隐藏 HGhub / Venera 中标有 mature: true 的扩展',
                  style: TextStyle(fontSize: 11.5),
                ),
                value: repo.allowMature,
                onChanged: (v) => unawaited(repo.setAllowMature(v)),
              ),
              const Divider(height: 1),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('构建模式诊断', style: TextStyle(fontSize: 13.5)),
                subtitle: Text(
                  SourceBuildConfig.ossCleanBuild
                      ? '显式开源纯净构建（OSS_CLEAN_BUILD=true）'
                      : (repo.personalBundleDetected
                            ? '已检测到个人预置数据源包（personal_bundle.json）'
                            : '标准开源纯净态：无内置第三方线上源，由用户在源库自由导入'),
                  style: const TextStyle(fontSize: 11.5),
                ),
                trailing: ArchiveCode(
                  repo.personalBundleDetected ? 'PRELOAD' : 'OSS CLEAN',
                  inverse: true,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 22),
        ArchiveSection(
          title: '书签与摘录',
          code: '06 / EXCERPTS',
          trailing: TextButton.icon(
            onPressed: () => unawaited(_exportBookmarks(context)),
            icon: const Icon(CupertinoIcons.share, size: 14),
            label: const Text('导出 Markdown', style: TextStyle(fontSize: 12)),
          ),
        ),
        const SizedBox(height: 10),
        if (controller.bookmarks.isEmpty)
          ArchivePanel(
            child: Text(
              '暂无书签摘录。在小说阅读器点击右上角书签图标即可收藏段落，并一键导出为 Markdown。',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          )
        else
          ArchivePanel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < controller.bookmarks.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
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
