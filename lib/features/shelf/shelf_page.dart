import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/models/archive_item.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';
import '../../widgets/archive_book_carousel.dart';
import '../../widgets/archive_cover_art.dart';
import '../../widgets/archive_disc_carousel.dart';
import '../../widgets/liquid_glass_ui.dart';
import '../detail/media_detail_page.dart';
import '../player/media_player_page.dart';

/// Unified personal Shelf / Disc Rack page modeled after Wenku8_Flutter & AzukiReader:
/// - Top toggleable 3D Bookshelf (Novel/Manga) or 3D Optical Disc Rack (Video/Anime)
/// - Full compact list underneath with reading/watching progress & local file import
class ShelfPage extends StatelessWidget {
  const ShelfPage({super.key, required this.controller});

  final AppController controller;

  void _openItem(
    BuildContext context,
    MediaArchiveItem item, {
    String? heroTag,
  }) {
    final Widget page = item.mode.usesOpticalDisc
        ? MediaPlayerPage(
            controller: controller,
            itemId: item.id,
            initialEpisodeIndex: item.lastEntryIndex,
          )
        : MediaDetailPage(
            controller: controller,
            itemId: item.id,
            heroTag: heroTag,
          );
    unawaited(
      Navigator.of(context).push(buildWenkuPageRoute<void>(page)),
    );
  }

  Future<void> _importLocal(BuildContext context) async {
    try {
      final imported = await controller.importLocalFileForCurrentMode();
      if (!context.mounted || imported == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导入本地${imported.mode.label}：${imported.title}')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('本地导入失败：$e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mode = controller.mode;
    final items = controller.shelfItemsForMode(mode);
    final history = controller.historyForMode(mode);
    final perf = controller.performance;
    final scheme = Theme.of(context).colorScheme;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        22,
        MediaQuery.paddingOf(context).top + 70,
        22,
        MediaQuery.paddingOf(context).bottom + 116,
      ),
      children: [
        ArchiveSection(
          title: mode.shelfTitle,
          code: mode.shelfCode,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: '导入本地${mode.label}文件',
                onPressed: () => unawaited(_importLocal(context)),
                icon: const Icon(CupertinoIcons.add_circled, size: 19),
                visualDensity: VisualDensity.compact,
              ),
              IconButton(
                tooltip: controller.shelfListOnly ? '显示立体架' : '切换为纯列表',
                onPressed: () =>
                    controller.setShelfListOnly(!controller.shelfListOnly),
                icon: Icon(
                  controller.shelfListOnly
                      ? CupertinoIcons.cube
                      : CupertinoIcons.list_bullet,
                  size: 18,
                ),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),

        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 42),
            child: Column(
              children: [
                Icon(
                  mode.usesOpticalDisc
                      ? Icons.album_outlined
                      : CupertinoIcons.book,
                  size: 36,
                  color: scheme.onSurface.withValues(alpha: 0.24),
                ),
                const SizedBox(height: 14),
                Text(
                  '${mode.shelfTitle}还是空的',
                  style: ArchiveDesign.serifTitle(context, size: 16),
                ),
                const SizedBox(height: 6),
                Text(
                  '在发现页点击右上角收藏心形，或导入本地${mode.label}文件，就会出现在这里。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                LiquidGlassPill(
                  label: '导入本地${mode.label}',
                  selected: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 9,
                  ),
                  onTap: () => unawaited(_importLocal(context)),
                ),
              ],
            ),
          )
        else ...[
          if (!controller.shelfListOnly) ...[
            if (mode.usesOpticalDisc)
              ArchiveDiscCarousel(
                key: ValueKey('shelf-disc-${mode.name}'),
                items: items,
                shelf3d: perf.shelf3d,
                discSpin: perf.discSpin,
                reduceMotion: perf.reduceMotion,
                onOpen: (item) => _openItem(context, item),
              )
            else
              ArchiveBookCarousel(
                key: ValueKey('shelf-book-${mode.name}'),
                items: items,
                shelf3d: perf.shelf3d,
                reduceMotion: perf.reduceMotion,
                onOpen: (item) => _openItem(
                  context,
                  item,
                  heroTag: 'shelf-cover-${item.id}',
                ),
              ),
            const SizedBox(height: 18),
          ],

          ArchiveSection(
            title: mode.usesOpticalDisc ? '碟片清单' : '书籍列表',
            code: 'SHELF / CATALOGUE',
            trailing: ArchiveCode('${items.length} ITEMS'),
          ),
          const SizedBox(height: 6),

          for (var i = 0; i < items.length; i++) ...[
            JellyTapSurface(
              pressedScale: 0.985,
              borderRadius: 10,
              onTap: () => _openItem(
                context,
                items[i],
                heroTag: mode.usesOpticalDisc
                    ? null
                    : 'shelf-row-${items[i].id}',
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    if (mode.usesOpticalDisc)
                      SizedBox(
                        width: 56,
                        height: 56,
                        child: SquareJewelCaseFace(
                          item: items[i],
                          number: items[i].numericCode % 100,
                          compact: true,
                          dark: Theme.of(context).brightness == Brightness.dark,
                        ),
                      )
                    else
                      Hero(
                        tag: 'shelf-row-${items[i].id}',
                        child: SizedBox(
                          width: 50,
                          height: 70,
                          child: ArchiveCoverArt(
                            item: items[i],
                            compact: true,
                          ),
                        ),
                      ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ArchiveCode('FILE / ${items[i].archiveCode}'),
                          const SizedBox(height: 3),
                          Text(
                            items[i].title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ArchiveDesign.serifTitle(context, size: 15),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            items[i].subtitleLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: items[i].progress.clamp(0.0, 1.0),
                              minHeight: 2.2,
                              backgroundColor: scheme.onSurface.withValues(
                                alpha: 0.08,
                              ),
                              color: scheme.onSurface.withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    ArchiveCode('${(items[i].progress * 100).round()}%'),
                  ],
                ),
              ),
            ),
            if (i < items.length - 1)
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.45),
              ),
          ],
        ],

        if (history.isNotEmpty) ...[
          const SizedBox(height: 22),
          ArchiveSection(
            title: mode.usesOpticalDisc ? '最近观看记录' : '最近阅读记录',
            code: 'HISTORY / ${mode.badgeCode}',
            trailing: TextButton(
              onPressed: () => unawaited(controller.clearHistory()),
              child: const Text('清空', style: TextStyle(fontSize: 11.5)),
            ),
          ),
          const SizedBox(height: 8),
          for (final rec in history.take(8))
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: ArchivePanel(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                onTap: () {
                  final found = controller.findById(rec.itemId);
                  if (found != null) _openItem(context, found);
                },
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            rec.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ArchiveDesign.serifTitle(context, size: 14),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${rec.entryTitle} · ${rec.sourceLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    ArchiveCode(
                      rec.updatedAt.toLocal().toString().substring(5, 16),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}
