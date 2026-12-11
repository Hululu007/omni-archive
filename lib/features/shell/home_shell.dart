import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/models/media_mode.dart';
import '../../core/models/source_models.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';
import '../../widgets/glass_dock.dart';
import '../../widgets/liquid_glass_ui.dart';
import '../../widgets/mode_masthead.dart';
import '../discovery/discovery_page.dart';
import '../search/search_page.dart';
import '../settings/settings_page.dart';
import '../shelf/shelf_page.dart';
import '../sources/source_hub_page.dart';

/// Root Wenku8-style application shell:
/// - Full-bleed warm paper canvas + subtle top registration grid (`ArchiveBackdrop`)
/// - Floating translucent progressive-blur header with Top-Left 4-Mode Switcher
///   (小说 / 漫画 / 影视 / 动漫) so scrolled content passes seamlessly underneath
/// - Bottom floating milky-glass pill `GlassDock` over feathered bottom edge blur
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tabIndex = 0;

  void _openSearch() {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SearchPage(controller: widget.controller),
        ),
      ),
    );
  }

  void _openSourceInDiscovery(MediaMode mode, SourceDefinition? source) {
    unawaited(widget.controller.setMode(mode));
    if (source != null) {
      widget.controller.selectDiscoverySource(mode, source.id);
    }
    setState(() => _tabIndex = 0);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final mode = widget.controller.mode;
        final perf = widget.controller.performance;
        final scheme = Theme.of(context).colorScheme;
        final topPad = MediaQuery.paddingOf(context).top;
        final bottomPad = MediaQuery.paddingOf(context).bottom;

        return Scaffold(
          body: Stack(
            children: [
              const ArchiveBackdrop(),

              // Full-bleed tab body scrolling beneath top & bottom progressive blur
              Positioned.fill(
                child: IndexedStack(
                  index: _tabIndex,
                  children: [
                    DiscoveryPage(
                      controller: widget.controller,
                      onOpenSourceHub: () => setState(() => _tabIndex = 2),
                      onOpenSettings: () => setState(() => _tabIndex = 3),
                    ),
                    ShelfPage(controller: widget.controller),
                    SourceHubPage(
                      controller: widget.controller,
                      onOpenInDiscovery: _openSourceInDiscovery,
                    ),
                    SettingsPage(controller: widget.controller),
                  ],
                ),
              ),

              // Feathered progressive top edge blur + floating Wenku8 header
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ProgressiveEdgeBlur(
                  height: topPad + 76,
                  blurEnabled: perf.glassBlur,
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 8, 14, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: ModeArchiveMasthead(
                            mode: mode,
                            glassBlur: perf.glassBlur,
                            sourceCountForMode: (m) => widget
                                .controller
                                .sourceRepository
                                .activeSourcesFor(m)
                                .length,
                            onModeChanged: (next) =>
                                unawaited(widget.controller.setMode(next)),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('header-search-btn'),
                          tooltip: '搜索档案',
                          onPressed: _openSearch,
                          icon: Icon(
                            CupertinoIcons.search,
                            size: 21,
                            color: scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Subtle feathered bottom underlay + Floating Liquid GlassDock
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: ProgressiveEdgeBlur(
                  height: bottomPad + 88,
                  fromBottom: true,
                  blurEnabled: perf.glassBlur,
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Center(
                      child: GlassDock(
                        selectedIndex: _tabIndex,
                        reduceMotion: perf.reduceMotion,
                        glassBlur: perf.glassBlur,
                        glassOpacity: perf.glassOpacity,
                        onSelected: (i) => setState(() => _tabIndex = i),
                        items: [
                          const GlassDockItem(CupertinoIcons.house, '发现'),
                          GlassDockItem(
                            mode.usesOpticalDisc
                                ? Icons.album_outlined
                                : CupertinoIcons.book,
                            mode.usesOpticalDisc ? '碟架' : '书架',
                          ),
                          const GlassDockItem(
                            CupertinoIcons.tray_arrow_down,
                            '源库',
                          ),
                          const GlassDockItem(CupertinoIcons.settings, '设置'),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
