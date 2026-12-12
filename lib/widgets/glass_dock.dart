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
    this.enabled = true,
    this.selectableOnDrag = true,
    this.semanticLabel,
  });

  final IconData icon;
  final String label;
  final Object? id;
  final bool enabled;
  final bool selectableOnDrag;
  final String? semanticLabel;
}

/// Floating milky-glass pill dock ported 1:1 from Wenku8_Flutter `glass_dock.dart`:
/// - Immediate pointer-down capsule lift & swell (`_press`)
/// - Velocity-driven liquid meniscus stretch while scrubbing (`_stretch`)
/// - Velocity-projected spring release with real throw momentum (`ArchiveMotion.spring`)
/// - Single unified pointer/gesture surface (zero child-tap arena conflicts)
class GlassDock extends StatefulWidget {
  const GlassDock({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    this.reduceMotion = false,
    this.glassBlur = true,
    this.glassOpacity = 0.82,
    this.tintColor,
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
  final Color? tintColor;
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
  late final AnimationController _stretch = AnimationController.unbounded(
    vsync: this,
  );
  late final Listenable _motion = Listenable.merge([
    _position,
    _press,
    _stretch,
  ]);

  late int _targetIndex = widget.selectedIndex;
  double _segmentWidth = 64;
  double _lastX = 0;
  Duration _lastTime = Duration.zero;
  int? _pointer;
  Timer? _restTimer;
  bool _dragging = false;
  bool _reduceMotion = false;
  bool _pointerCancelled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(GlassDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reduceMotion =
        widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
    if (widget.items.length != oldWidget.items.length) {
      _restTimer?.cancel();
      _pointer = null;
      _dragging = false;
      _targetIndex = widget.selectedIndex.clamp(0, widget.items.length - 1);
      _position.value = _targetIndex.toDouble();
      _press.value = 0;
      _stretch.value = 0;
    } else if (widget.selectedIndex != _targetIndex) {
      _settlePosition(widget.selectedIndex);
    }
    if (_reduceMotion) {
      _press.value = 0;
      _stretch.value = 0;
    }
  }

  double _fingerPosition(double x) =>
      (x / _segmentWidth - 0.5).clamp(0.0, (widget.items.length - 1).toDouble());

  Future<void> _spring(
    AnimationController ctrl,
    double target, {
    double velocity = 0,
  }) async {
    if (_reduceMotion) {
      ctrl.value = target;
      return;
    }
    try {
      await ctrl
          .animateWith(
            SpringSimulation(
              ArchiveMotion.spring,
              ctrl.value,
              target,
              velocity.clamp(-5.0, 5.0),
            ),
          )
          .orCancel;
      if (mounted) ctrl.value = target;
    } on TickerCanceled {
      // Interrupted by a newer touch or spring.
    }
  }

  void _down(PointerDownEvent event) {
    if (_pointer != null) return;
    _pointerCancelled = false;
    _pointer = event.pointer;
    _lastX = event.localPosition.dx;
    _lastTime = event.timeStamp;
    _restTimer?.cancel();
    _position.stop();
    if (!_reduceMotion) {
      unawaited(
        _press.animateTo(
          1,
          duration: ArchiveMotion.contact,
          curve: ArchiveMotion.ease,
        ),
      );
    }
    unawaited(_spring(_position, _fingerPosition(event.localPosition.dx)));
  }

  void _release() {
    _pointer = null;
    _restTimer?.cancel();
    unawaited(_spring(_press, 0));
    unawaited(_spring(_stretch, 0));
  }

  void _dragStart(DragStartDetails details) {
    _dragging = true;
    _position.stop();
    _lastX = details.localPosition.dx;
    _lastTime = details.sourceTimeStamp ?? _lastTime;
    _position.value = _fingerPosition(_lastX);
  }

  void _dragUpdate(DragUpdateDetails details) {
    final time = details.sourceTimeStamp ?? _lastTime;
    final micros = (time - _lastTime).inMicroseconds;
    final speed = micros > 0
        ? (details.localPosition.dx - _lastX) * 1e6 / micros
        : details.delta.dx * 60;
    _lastX = details.localPosition.dx;
    _lastTime = time;
    final finger = _fingerPosition(details.localPosition.dx);
    // Direct spatial follow with light damping; spring takes over on release.
    _position.value = _reduceMotion
        ? finger
        : _position.value + (finger - _position.value) * 0.8;
    if (!_reduceMotion) {
      _stretch.stop();
      final target = (speed * 0.028).clamp(-24.0, 24.0);
      _stretch.value += (target - _stretch.value) * 0.55;
      _restTimer?.cancel();
      _restTimer = Timer(const Duration(milliseconds: 100), () {
        if (mounted) unawaited(_spring(_stretch, 0));
      });
    }
  }

  void _settlePosition(int index, {double velocity = 0}) {
    _targetIndex = index;
    unawaited(_spring(_position, index.toDouble(), velocity: velocity));
  }

  void _commit(int index, {double velocity = 0, bool fromDrag = false}) {
    final clamped = index.clamp(0, widget.items.length - 1);
    final item = widget.items[clamped];
    if (!item.enabled || (fromDrag && !item.selectableOnDrag)) {
      _cancel();
      return;
    }
    _dragging = false;
    _release();
    _settlePosition(clamped, velocity: velocity);
    unawaited(HapticFeedback.selectionClick());
    widget.onSelected(clamped);
  }

  void _dragEnd(DragEndDetails details) {
    if (_pointerCancelled) {
      _cancel();
      return;
    }
    final velocity = (details.primaryVelocity ?? 0) / _segmentWidth;
    final projected =
        _fingerPosition(_lastX) + (velocity * 0.055).clamp(-0.22, 0.22);
    _commit(
      projected.round().clamp(0, widget.items.length - 1),
      velocity: velocity,
      fromDrag: true,
    );
  }

  void _cancel() {
    if (!mounted) return;
    _dragging = false;
    _release();
    _settlePosition(widget.selectedIndex);
  }

  @override
  void dispose() {
    _restTimer?.cancel();
    _position.dispose();
    _press.dispose();
    _stretch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    const itemWidth = 64.0;
    final totalWidth = widget.items.length * itemWidth + 12;

    return AnimatedBuilder(
      animation: _motion,
      builder: (context, _) {
        final pressure = _reduceMotion ? 0.0 : _press.value.clamp(0.0, 1.0);
        final flow = _reduceMotion ? 0.0 : _stretch.value;
        final baseTint =
            widget.tintColor ??
            ArchiveDesign.glassTint(
              Theme.of(context).brightness,
              opacity: widget.glassOpacity,
            );
        final bgTint = baseTint.withValues(
          alpha: dark
              ? 0.68
              : (widget.glassOpacity * 0.78).clamp(0.45, 0.78),
        );

        return SizedBox(
          height: 54,
          width: totalWidth,
          child: Transform.translate(
            offset: Offset(flow * 0.16, -pressure * 0.6),
            child: Transform.scale(
              scaleX: 1 + pressure * 0.022 + flow.abs() * 0.00125,
              scaleY: 1 + pressure * 0.065 - flow.abs() * 0.0006,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(27),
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
                  borderRadius: BorderRadius.circular(27),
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
                            bgTint.withValues(alpha: dark ? 0.78 : 0.84),
                            bgTint.withValues(alpha: dark ? 0.64 : 0.68),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(27),
                        border: Border.all(
                          color: dark
                              ? Colors.white.withValues(alpha: 0.13)
                              : Colors.white.withValues(alpha: 0.92),
                          width: 0.95,
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          _segmentWidth =
                              constraints.maxWidth / widget.items.length;
                          final clampedPos = _position.value.clamp(
                            0.0,
                            (widget.items.length - 1).toDouble(),
                          );
                          return Listener(
                            onPointerDown: _down,
                            onPointerUp: (e) {
                              if (e.pointer == _pointer) _release();
                            },
                            onPointerCancel: (e) {
                              if (e.pointer == _pointer) {
                                _pointerCancelled = true;
                                _cancel();
                              }
                            },
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: (details) {
                                if (!_dragging && !_pointerCancelled) {
                                  _commit(
                                    _fingerPosition(details.localPosition.dx)
                                        .round()
                                        .clamp(0, widget.items.length - 1),
                                  );
                                }
                              },
                              onHorizontalDragStart: _dragStart,
                              onHorizontalDragUpdate: _dragUpdate,
                              onHorizontalDragEnd: _dragEnd,
                              onHorizontalDragCancel: _cancel,
                              child: Stack(
                                children: [
                                  // Continuous silky sliding meniscus lens
                                  Positioned(
                                    left: clampedPos * _segmentWidth,
                                    top: 1,
                                    bottom: 1,
                                    width: _segmentWidth,
                                    child: IgnorePointer(
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: dark
                                              ? Colors.white.withValues(
                                                  alpha: 0.08 + pressure * 0.05,
                                                )
                                              : Colors.white.withValues(
                                                  alpha: 0.56 + pressure * 0.18,
                                                ),
                                          borderRadius: BorderRadius.circular(
                                            22,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Row(
                                    children: [
                                      for (
                                        var i = 0;
                                        i < widget.items.length;
                                        i++
                                      )
                                        _buildSlot(i, widget.items[i], scheme),
                                    ],
                                  ),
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
    final color = !item.enabled && !selected
        ? scheme.onSurfaceVariant.withValues(alpha: 0.36)
        : Color.lerp(
            scheme.onSurfaceVariant.withValues(alpha: 0.72),
            scheme.onSurface,
            proximity,
          );
    return Expanded(
      child: Semantics(
        key: ValueKey('glass-dock-tab-$index'),
        button: item.enabled,
        enabled: item.enabled,
        selected: selected,
        label: item.semanticLabel ?? item.label,
        onTap: item.enabled ? () => _commit(index) : null,
        child: ExcludeSemantics(
          child: SizedBox.expand(
            child: ColoredBox(
              color: Colors.transparent,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(item.icon, size: 19, color: color),
                    const SizedBox(height: 2.5),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        item.label,
                        maxLines: 1,
                        softWrap: false,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          color: color,
                          fontSize: 10.5,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2.5),
                    SizedBox(
                      width: 12,
                      height: 1.5,
                      child: ColoredBox(
                        color: scheme.onSurface.withValues(
                          alpha: proximity * 0.85,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
