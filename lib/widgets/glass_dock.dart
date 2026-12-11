import 'dart:async';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../core/theme/archive_design.dart';
import '../core/theme/archive_motion.dart';

class GlassDockItem {
  const GlassDockItem(
    this.icon,
    this.label, {
    this.id,
  });

  final IconData icon;
  final String label;
  final Object? id;
}

/// Floating milky-glass pill bottom navigation bar inspired by Wenku8_Flutter.
/// Supports tap, drag-to-scrub, spring press deformation, and frosted milk blur.
class GlassDock extends StatefulWidget {
  const GlassDock({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    this.reduceMotion = false,
    this.glassBlur = true,
    this.glassOpacity = 0.82,
    this.items = const [
      GlassDockItem(CupertinoIcons.house, '发现'),
      GlassDockItem(CupertinoIcons.book, '书架'),
      GlassDockItem(CupertinoIcons.tray_arrow_down, '源库'),
      GlassDockItem(CupertinoIcons.settings, '设置'),
    ],
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool reduceMotion;
  final bool glassBlur;
  final double glassOpacity;
  final List<GlassDockItem> items;

  @override
  State<GlassDock> createState() => _GlassDockState();
}

class _GlassDockState extends State<GlassDock> with TickerProviderStateMixin {
  late final AnimationController _position = AnimationController.unbounded(
    vsync: this,
    value: widget.selectedIndex.toDouble(),
  );
  late final AnimationController _press = AnimationController.unbounded(
    vsync: this,
  );
  late final Listenable _motion = Listenable.merge([_position, _press]);

  double _segmentWidth = 64;
  bool _dragging = false;

  @override
  void didUpdateWidget(GlassDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      _spring(_position, widget.selectedIndex.toDouble());
    }
  }

  Future<void> _spring(AnimationController ctrl, double target) async {
    if (widget.reduceMotion || MediaQuery.disableAnimationsOf(context)) {
      ctrl.value = target;
      return;
    }
    try {
      await ctrl
          .animateWith(
            SpringSimulation(ArchiveMotion.spring, ctrl.value, target, 0),
          )
          .orCancel;
      if (mounted) ctrl.value = target;
    } on TickerCanceled {
      // Interrupted by new interaction.
    }
  }

  double _fingerToIndex(double dx) =>
      (dx / _segmentWidth - 0.5).clamp(0.0, (widget.items.length - 1).toDouble());

  void _commit(int idx) {
    final clamped = idx.clamp(0, widget.items.length - 1);
    unawaited(_spring(_press, 0));
    unawaited(_spring(_position, clamped.toDouble()));
    if (clamped != widget.selectedIndex) {
      unawaited(HapticFeedback.selectionClick());
      widget.onSelected(clamped);
    }
  }

  @override
  void dispose() {
    _position.dispose();
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    const itemWidth = 66.0;
    final totalWidth = widget.items.length * itemWidth + 14;

    return AnimatedBuilder(
      animation: _motion,
      builder: (context, _) {
        final pressure = widget.reduceMotion ? 0.0 : _press.value.clamp(0.0, 1.0);
        final bgTint = ArchiveDesign.glassTint(
          Theme.of(context).brightness,
          opacity: widget.glassOpacity,
        ).withValues(alpha: dark ? 0.68 : (widget.glassOpacity * 0.78).clamp(0.45, 0.78));

        return SizedBox(
          height: 58,
          width: totalWidth,
          child: Transform.translate(
            offset: Offset(0, -pressure * 0.8),
            child: Transform.scale(
              scaleX: 1 + pressure * 0.02,
              scaleY: 1 + pressure * 0.045,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(29),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.34 : 0.065),
                      blurRadius: 24,
                      spreadRadius: -2,
                      offset: const Offset(0, 8),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.16 : 0.025),
                      blurRadius: 6,
                      offset: const Offset(0, 1.5),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(29),
                  child: BackdropFilter(
                    filter: widget.glassBlur
                        ? ImageFilter.blur(sigmaX: 22, sigmaY: 22)
                        : ImageFilter.blur(sigmaX: 0, sigmaY: 0),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            bgTint.withValues(alpha: dark ? 0.76 : 0.80),
                            bgTint.withValues(alpha: dark ? 0.62 : 0.64),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(29),
                        border: Border.all(
                          color: dark
                              ? Colors.white.withValues(alpha: 0.13)
                              : Colors.white.withValues(alpha: 0.92),
                          width: 0.95,
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          _segmentWidth =
                              constraints.maxWidth / widget.items.length;
                          return Listener(
                            onPointerDown: (_) {
                              if (!widget.reduceMotion) {
                                unawaited(
                                  _press.animateTo(
                                    1,
                                    duration: ArchiveMotion.contact,
                                    curve: ArchiveMotion.ease,
                                  ),
                                );
                              }
                            },
                            onPointerUp: (_) => unawaited(_spring(_press, 0)),
                            onPointerCancel: (_) => unawaited(_spring(_press, 0)),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: (details) {
                                if (!_dragging) {
                                  _commit(
                                    _fingerToIndex(details.localPosition.dx)
                                        .round(),
                                  );
                                }
                              },
                              onHorizontalDragStart: (d) {
                                _dragging = true;
                                _position.value =
                                    _fingerToIndex(d.localPosition.dx);
                              },
                              onHorizontalDragUpdate: (d) {
                                _position.value =
                                    _fingerToIndex(d.localPosition.dx);
                              },
                              onHorizontalDragEnd: (_) {
                                _dragging = false;
                                _commit(_position.value.round());
                              },
                              onHorizontalDragCancel: () {
                                _dragging = false;
                                _commit(widget.selectedIndex);
                              },
                              child: Row(
                                children: [
                                  for (var i = 0; i < widget.items.length; i++)
                                    _buildSlot(i, widget.items[i], scheme),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSlot(int index, GlassDockItem item, ColorScheme scheme) {
    final proximity = (1 - (_position.value - index).abs()).clamp(0.0, 1.0);
    final selected = widget.selectedIndex == index;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = Color.lerp(
      scheme.onSurface.withValues(alpha: 0.48),
      scheme.onSurface,
      proximity,
    );
    return Expanded(
      child: GestureDetector(
        key: ValueKey('glass-dock-tab-$index'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _commit(index),
        child: Semantics(
          button: true,
          selected: selected,
          label: item.label,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 1),
            decoration: BoxDecoration(
              color: proximity > 0.45
                  ? (dark
                        ? Colors.white.withValues(alpha: 0.10 * proximity)
                        : Colors.white.withValues(alpha: 0.58 * proximity))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(item.icon, size: 19, color: color),
                const SizedBox(height: 2.5),
                Text(
                  item.label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    color: color,
                    fontSize: 10.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
