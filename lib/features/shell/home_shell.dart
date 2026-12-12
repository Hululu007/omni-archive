import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/media_mode.dart';
import '../../core/models/source_models.dart';
import '../../core/state/app_controller.dart';
import '../../core/theme/archive_design.dart';
import '../../core/theme/archive_motion.dart';
import '../../widgets/glass_dock.dart';
import '../../widgets/liquid_glass_ui.dart';
import '../../widgets/mode_masthead.dart';
import '../discovery/discovery_page.dart';
import '../search/search_page.dart';
import '../settings/settings_page.dart';
import '../shelf/shelf_page.dart';
import '../sources/source_hub_page.dart';

/// Root Wenku8_Flutter-aligned application shell:
/// - Full-bleed warm paper canvas + top archival registration grid
/// - Diagonal `ArchivePlaneTransition` between tabs (no stiff IndexedStack snap)
/// - Floating progressive-blur header with 4-mode masthead + GlassIconButton search
/// - Floating milky-glass spring-physics `GlassDock` over bottom edge blur
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell>
    with SingleTickerProviderStateMixin {
  int _tabIndex = 0;
  int? _outgoingTab;
  double _tabDirection = 1;
  final Set<int> _visitedTabs = {0};

  late final AnimationController _pageTransition = AnimationController(
    vsync: this,
    duration: ArchiveMotion.enter,
    value: 1,
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _outgoingTab = null);
      }
    });

  @override
  void dispose() {
    _pageTransition.dispose();
    super.dispose();
  }

  void _selectTab(int next, {bool haptic = false}) {
    if (next == _tabIndex) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final reduceMotion =
        widget.controller.performance.reduceMotion ||
        MediaQuery.disableAnimationsOf(context);
    if (haptic) unawaited(HapticFeedback.selectionClick());
    setState(() {
      _tabDirection = next > _tabIndex ? 1 : -1;
      _outgoingTab = reduceMotion ? null : _tabIndex;
      _tabIndex = next;
      _visitedTabs.add(next);
      if (reduceMotion) {
        _pageTransition.value = 1;
      } else {
        unawaited(_pageTransition.forward(from: 0));
      }
    });
  }

  void _openSearch() {
    unawaited(
      Navigator.of(context).push(
        buildWenkuPageRoute<void>(
          SearchPage(controller: widget.controller),
          reduceMotion: widget.controller.performance.reduceMotion,
        ),
      ),
    );
  }

  void _openSourceInDiscovery(MediaMode mode, SourceDefinition? source) {
    unawaited(widget.controller.setMode(mode));
    if (source != null) {
      widget.controller.selectDiscoverySource(mode, source.id);
    }
    _selectTab(0);
  }

  Widget _buildTabPage(int index) => switch (index) {
    0 => DiscoveryPage(
      controller: widget.controller,
      onOpenSourceHub: () => _selectTab(2, haptic: true),
      onOpenSettings: () => _selectTab(3, haptic: true),
    ),
    1 => ShelfPage(controller: widget.controller),
    2 => SourceHubPage(
      controller: widget.controller,
      onOpenInDiscovery: _openSourceInDiscovery,
    ),
    _ => SettingsPage(controller: widget.controller),
  };

  Widget _buildTabPlane(int index, {required bool reduceMotion}) {
    if (!_visitedTabs.contains(index)) {
      return SizedBox.shrink(key: ValueKey('home-tab-unvisited-$index'));
    }
    final active = index == _tabIndex;
    final outgoing = index == _outgoingTab;
    final visible = active || outgoing;
    final animation = visible && !reduceMotion
        ? _pageTransition
        : const AlwaysStoppedAnimation<double>(1);

    return Offstage(
      key: ValueKey('home-tab-$index'),
      offstage: !visible,
      child: TickerMode(
        enabled: active,
        child: HeroMode(
          enabled: active,
          child: IgnorePointer(
            ignoring: !active,
            child: ExcludeSemantics(
              excluding: !active,
              child: ArchivePlaneTransition(
                key: ValueKey('home-archive-plane-$index'),
                animation: animation,
                kind: outgoing
                    ? ArchivePlaneKind.outgoing
                    : ArchivePlaneKind.incoming,
                direction: _tabDirection,
                child: RepaintBoundary(
                  child: ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const ArchiveBackdrop(),
                        _buildTabPage(index),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final mode = widget.controller.mode;
        final perf = widget.controller.performance;
        final reduceMotion =
            perf.reduceMotion || MediaQuery.disableAnimationsOf(context);
        final topPad = MediaQuery.paddingOf(context).top;
        final bottomPad = MediaQuery.paddingOf(context).bottom;

        return Scaffold(
          body: Stack(
            children: [
              // Directional ArchivePlaneTransition tab stack (preserves scroll state)
              Positioned.fill(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (var i = 0; i < 4; i++)
                      if (i != _tabIndex && i != _outgoingTab)
                        _buildTabPlane(i, reduceMotion: reduceMotion),
                    if (_outgoingTab case final outgoing?)
                      _buildTabPlane(outgoing, reduceMotion: reduceMotion),
                    _buildTabPlane(_tabIndex, reduceMotion: reduceMotion),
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
                    padding: const EdgeInsets.fromLTRB(22, 8, 16, 8),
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
                        const SizedBox(width: 8),
                        GlassIconButton(
                          key: const ValueKey('header-search-btn'),
                          icon: CupertinoIcons.search,
                          label: '搜索档案',
                          blurEnabled: perf.glassBlur,
                          onPressed: _openSearch,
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
                        onSelected: (i) => _selectTab(i),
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
