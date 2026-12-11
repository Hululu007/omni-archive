import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../core/models/archive_item.dart';
import '../core/models/media_mode.dart';
import '../core/sources/remote_image_headers.dart';
import '../core/theme/archive_design.dart';
import '../core/theme/archive_motion.dart';
import 'archive_scroll_simulation.dart';
import 'archive_shelf_geometry.dart';

/// 3D Oblique Square CD / Blu-ray Case Rack for Video & Anime modes.
///
/// Keeps Wenku8_Flutter's iconic parallel-spine oblique shelf arrangement and
/// continuous pull-out/lift extraction wave, with strict 1:1 square crystal
/// CD jewel cases whose optical disc stays seated INSIDE the square shell and
/// spins smoothly in place like a transparent square CD player when focused!
class ArchiveDiscCarousel extends StatefulWidget {
  const ArchiveDiscCarousel({
    super.key,
    required this.items,
    required this.onOpen,
    this.shelf3d = true,
    this.discSpin = true,
    this.reduceMotion = false,
  });

  final List<MediaArchiveItem> items;
  final ValueChanged<MediaArchiveItem> onOpen;
  final bool shelf3d;
  final bool discSpin;
  final bool reduceMotion;

  @override
  State<ArchiveDiscCarousel> createState() => _ArchiveDiscCarouselState();
}

class _ArchiveDiscCarouselState extends State<ArchiveDiscCarousel>
    with SingleTickerProviderStateMixin {
  ScrollController? _scroll;
  late final _DiscWavePose _pose;
  late final ValueNotifier<int> _active;
  late final AnimationController _spinController;
  int? _targetIndex;
  int _command = 0;
  bool _hapticGesture = false;
  int? _lastDetent;
  int _lastPulse = -1000;

  @override
  void initState() {
    super.initState();
    _pose = _DiscWavePose(widget.items.length, 0);
    _active = ValueNotifier(0);
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    );
    _syncSpinTicker();
  }

  void _syncSpinTicker() {
    final shouldSpin = widget.discSpin && !widget.reduceMotion;
    if (shouldSpin && !_spinController.isAnimating) {
      unawaited(_spinController.repeat());
    } else if (!shouldSpin && _spinController.isAnimating) {
      _spinController.stop();
    }
  }

  @override
  void didUpdateWidget(ArchiveDiscCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSpinTicker();
    if (oldWidget.items.length != widget.items.length) {
      _pose.count = widget.items.length;
      _pose.move(0);
      _active.value = 0;
      if (_scroll?.hasClients == true) {
        _scroll!.jumpTo(0);
      }
    }
  }

  void _scrolled() {
    if (_scroll?.hasClients != true) return;
    _pose.move(_scroll!.offset / _pose.pitch);
    final lane = _pose.logicalFocus.round();
    if (_active.value != lane) _active.value = lane;

    final now =
        SchedulerBinding.instance.currentSystemFrameTimeStamp.inMilliseconds;
    if (_hapticGesture &&
        widget.items.length > 1 &&
        (_pose.logicalFocus - lane).abs() < 0.12 &&
        lane != _lastDetent &&
        now - _lastPulse >= 65) {
      _lastDetent = lane;
      _lastPulse = now;
      unawaited(HapticFeedback.selectionClick());
    }
  }

  void _tap(int slot) {
    if ((_pose.focus - slot).abs() < 0.08) {
      _open(slot);
    } else {
      unawaited(_centre(_pose.logicalLane(slot)));
    }
  }

  Future<void> _centre(int logicalIndex) async {
    if (widget.items.length < 2 || _scroll?.hasClients != true) return;
    final command = ++_command;
    _targetIndex = logicalIndex;
    if (!_hapticGesture) _lastDetent = _pose.logicalFocus.round();
    _hapticGesture = true;
    final target = logicalIndex * _pose.pitch;
    final reduced =
        widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
    if (reduced) {
      _scroll!.jumpTo(target);
    } else {
      await _scroll!.animateTo(
        target,
        duration: ArchiveMotion.enter,
        curve: const Cubic(0.2, 1.06, 0.35, 1),
      );
    }
    if (mounted && command == _command) {
      _targetIndex = null;
      _hapticGesture = false;
    }
  }

  void _step(int delta) =>
      unawaited(_centre((_targetIndex ?? _active.value) + delta));

  void _open(int slot) {
    if (widget.items.isEmpty) return;
    widget.onOpen(widget.items[_pose.itemIndex(slot)]);
  }

  @override
  void dispose() {
    _scroll?.removeListener(_scrolled);
    _scroll?.dispose();
    _spinController.dispose();
    _pose.dispose();
    _active.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    if (!widget.shelf3d) {
      return _FlatSquareDiscCarousel(
        items: widget.items,
        onOpen: widget.onOpen,
        spin: _spinController,
        discSpin: widget.discSpin && !widget.reduceMotion,
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: ArchiveShelfGeometry.maxViewportWidth,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final spine = ArchiveShelfGeometry.discSpineFor(width);
            final pitch = ArchiveShelfGeometry.discPitchFor(width);
            final caseSize = ArchiveShelfGeometry.discCaseSizeFor(width);
            _pose.configure(width, pitch);
            _scroll ??= ScrollController(
              initialScrollOffset: _pose.logicalFocus * pitch,
              keepScrollOffset: false,
            )..addListener(_scrolled);

            final rowHeight = ArchiveShelfGeometry.discRowHeight(caseSize);
            final dark = Theme.of(context).brightness == Brightness.dark;

            return Column(
              key: const ValueKey('archive-disc-carousel-3d'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: rowHeight,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n is ScrollStartNotification &&
                          n.dragDetails != null) {
                        _targetIndex = null;
                        _command++;
                        _hapticGesture = true;
                        _lastDetent = _pose.logicalFocus.round();
                      } else if (n is ScrollEndNotification) {
                        _hapticGesture = false;
                      }
                      return false;
                    },
                    child: Scrollable(
                      controller: _scroll,
                      axisDirection: AxisDirection.right,
                      physics: widget.items.length == 1
                          ? const NeverScrollableScrollPhysics()
                          : _DiscSnapPhysics(pose: _pose),
                      viewportBuilder: (context, offset) => _SquareDiscRackScene(
                        offset: offset,
                        pose: _pose,
                        spine: spine,
                        caseSize: caseSize,
                        dark: dark,
                        children: [
                          for (var i = 0; i < _pose.poolCount; i++)
                            _buildSquareCaseSlot(
                              context,
                              widget.items[_pose.itemIndex(i)],
                              i,
                              spine,
                              caseSize,
                              dark,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                ValueListenableBuilder<int>(
                  valueListenable: _active,
                  builder: (context, lane, _) {
                    final rawIdx = lane % widget.items.length;
                    final idx =
                        rawIdx < 0 ? rawIdx + widget.items.length : rawIdx;
                    final item = widget.items[idx];
                    final displayIdx = idx + 1;
                    return Column(
                      children: [
                        InkWell(
                          key: const ValueKey('archive-disc-open-bar'),
                          borderRadius: BorderRadius.circular(
                            ArchiveDesign.panelRadius,
                          ),
                          onTap: () => widget.onOpen(item),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 8,
                              horizontal: 4,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              item.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: ArchiveDesign.serifTitle(
                                                context,
                                                size: 18,
                                              ),
                                            ),
                                          ),
                                          if (item.badge.isNotEmpty) ...[
                                            const SizedBox(width: 7),
                                            ArchiveCode(
                                              item.badge,
                                              inverse: true,
                                              fontSize: 8,
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        item.subtitleLine,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                const Icon(
                                  CupertinoIcons.play_arrow_solid,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (widget.items.length > 1)
                          Row(
                            children: [
                              Expanded(
                                child: ArchiveCode(
                                  'DISC ${item.archiveCode} · ${item.sourceLabel}',
                                ),
                              ),
                              const SizedBox(width: 6),
                              IconButton(
                                tooltip: '上一张光盘',
                                onPressed: () => _step(-1),
                                icon: const Icon(
                                  CupertinoIcons.chevron_left,
                                  size: 13,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                              ArchiveCode(
                                '${displayIdx.toString().padLeft(2, '0')} / ${widget.items.length.toString().padLeft(2, '0')}',
                              ),
                              IconButton(
                                tooltip: '下一张光盘',
                                onPressed: () => _step(1),
                                icon: const Icon(
                                  CupertinoIcons.chevron_right,
                                  size: 13,
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            ],
                          ),
                      ],
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildSquareCaseSlot(
    BuildContext context,
    MediaArchiveItem item,
    int slot,
    double spine,
    double caseSize,
    bool dark,
  ) {
    final number = _pose.itemIndex(slot) + 1;
    final glyphs = item.title.characters.toList();
    final verticalTitle = [
      ...glyphs.take(5),
      if (glyphs.length > 5) '…',
    ].join('\n');

    return _SquareDiscVolumeWidget(
      key: ValueKey('disc-slot-$slot'),
      pose: _pose,
      index: slot,
      spine: spine,
      caseSize: caseSize,
      dark: dark,
      onTap: () => _tap(slot),
      children: [
        // Child 0: Slim crystal jewel-case spine
        GestureDetector(
          onTap: () => _tap(slot),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: dark
                    ? const [
                        Color(0xFF333436),
                        Color(0xFF28292B),
                        Color(0xFF3A3B3E),
                      ]
                    : const [
                        Color(0xFFF6F5F0),
                        Color(0xFFECEAE2),
                        Color(0xFFFDFCFA),
                      ],
              ),
              border: Border.all(
                color: dark
                    ? const Color(0xFF4B4D52)
                    : const Color(0xFFD0CCC0),
                width: 0.65,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 6),
            child: Column(
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ArchiveCode(
                    number.toString().padLeft(2, '0'),
                    fontSize: 8,
                  ),
                ),
                const SizedBox(height: 5),
                Expanded(
                  child: Center(
                    child: Text(
                      verticalTitle,
                      textAlign: TextAlign.center,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontSize: 8.2,
                        height: 1.05,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                // Double-ring CD emblem on spine footer
                Container(
                  width: 7.5,
                  height: 7.5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      width: 0.8,
                    ),
                  ),
                  child: Center(
                    child: Container(
                      width: 2.2,
                      height: 2.2,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        // Child 1: Strict 1:1 Square Crystal Case with live in-case spinning CD!
        GestureDetector(
          onTap: () => _tap(slot),
          child: AnimatedBuilder(
            animation: Listenable.merge([_pose, _spinController]),
            builder: (context, _) {
              final w = _pose.weight(slot);
              final isFocused = w > 0.65;
              final angle =
                  isFocused ? _spinController.value * math.pi * 2 : w * 0.5;
              return SquareJewelCaseFace(
                item: item,
                number: number,
                rotationRadians: angle,
                sheenIntensity: (0.45 + 0.55 * w).clamp(0.0, 1.0),
                dark: dark,
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Strict 1:1 square crystal CD / Blu-ray jewel case face where the optical disc
/// sits cleanly inside the case window and rotates smoothly in place beneath
/// the stationary acrylic glass cover — just like a transparent square CD player!
class SquareJewelCaseFace extends StatelessWidget {
  const SquareJewelCaseFace({
    super.key,
    required this.item,
    required this.number,
    required this.dark,
    this.rotationRadians = 0.0,
    this.sheenIntensity = 1.0,
    this.compact = false,
  });

  final MediaArchiveItem item;
  final int number;
  final bool dark;
  final double rotationRadians;
  final double sheenIntensity;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final isAnime = item.mode == MediaMode.anime;
    final hasCover =
        item.coverUrl != null &&
        (item.coverUrl!.startsWith('http') || item.coverUrl!.startsWith('/'));

    final painter = _SquareJewelCasePainter(
      accentColor: item.accentColor,
      secondaryColor: item.secondaryColor,
      title: item.title,
      indexCode: '${isAnime ? 'BD' : 'CD'}.${number.toString().padLeft(2, '0')}',
      archiveCode: item.archiveCode,
      discFormat: isAnime ? 'BLU-RAY' : 'COMPACT DISC',
      badge: item.badge,
      rotationRadians: rotationRadians,
      sheenIntensity: sheenIntensity,
      compact: compact,
      dark: dark,
      hasExternalCover: hasCover,
    );

    if (!hasCover) {
      return CustomPaint(painter: painter, child: const SizedBox.expand());
    }

    // Layer live rotating poster image cleanly INSIDE the circular CD disc well
    // underneath the stationary crystal cover, hinge, hub rosette & glass sheen!
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final hingeWidth = math.max(5.0, w * 0.082);
        final innerLeft = hingeWidth + w * 0.035;
        final innerTop = h * 0.035;
        final innerW = w - innerLeft - w * 0.035;
        final innerH = h - h * 0.07;
        final radius = math.min(innerW, innerH) * 0.44 * 0.94;
        final centerX = innerLeft + innerW / 2;
        final centerY = innerTop + innerH / 2;

        return Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: painter),
            if (radius > 4)
              Positioned(
                left: centerX - radius,
                top: centerY - radius,
                width: radius * 2,
                height: radius * 2,
                child: ClipPath(
                  clipper: _DonutDiscClipper(),
                  child: Transform.rotate(
                    angle: rotationRadians,
                    child: Image.network(
                      item.coverUrl!,
                      headers: RemoteImageHeaders.headersFor(item.coverUrl!),
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            // Foreground stationary crystal sheen, hub rosette, clasps & corner stamps
            IgnorePointer(
              child: CustomPaint(
                painter: _SquareJewelCaseOverlayPainter(
                  indexCode:
                      '${isAnime ? 'BD' : 'CD'}.${number.toString().padLeft(2, '0')}',
                  archiveCode: item.archiveCode,
                  badge: item.badge,
                  rotationRadians: rotationRadians,
                  sheenIntensity: sheenIntensity,
                  compact: compact,
                  dark: dark,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DonutDiscClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = math.min(size.width, size.height) / 2;
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: center, radius: r))
      ..addOval(Rect.fromCircle(center: center, radius: r * 0.36));
  }

  @override
  bool shouldReclip(_DonutDiscClipper oldClipper) => false;
}

class _SquareJewelCaseOverlayPainter extends CustomPainter {
  const _SquareJewelCaseOverlayPainter({
    required this.indexCode,
    required this.archiveCode,
    required this.badge,
    required this.rotationRadians,
    required this.sheenIntensity,
    required this.compact,
    required this.dark,
  });

  final String indexCode;
  final String archiveCode;
  final String badge;
  final double rotationRadians;
  final double sheenIntensity;
  final bool compact;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hingeWidth = math.max(5.0, size.width * 0.082);
    final innerArea = Rect.fromLTRB(
      hingeWidth + size.width * 0.035,
      size.height * 0.035,
      size.width - size.width * 0.035,
      size.height - size.height * 0.035,
    );
    final wellCenter = innerArea.center;
    final wellRadius = math.min(innerArea.width, innerArea.height) * 0.44;
    final holeRadius = wellRadius * 0.165;
    final hubOuterRadius = wellRadius * 0.34;

    // Holographic rainbow sheen over the spinning poster CD
    final discClip = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: wellCenter, radius: wellRadius))
      ..addOval(Rect.fromCircle(center: wellCenter, radius: holeRadius));
    canvas.save();
    canvas.clipPath(discClip);
    canvas.drawCircle(
      wellCenter,
      wellRadius,
      Paint()
        ..shader = SweepGradient(
          transform: GradientRotation(rotationRadians * 0.45 - 0.65),
          colors: [
            Colors.white.withValues(alpha: 0.04 * sheenIntensity),
            const Color(0xFFACE4FF).withValues(alpha: 0.28 * sheenIntensity),
            const Color(0xFFE9CCFF).withValues(alpha: 0.22 * sheenIntensity),
            Colors.white.withValues(alpha: 0.03 * sheenIntensity),
            const Color(0xFFBDF4E8).withValues(alpha: 0.24 * sheenIntensity),
            Colors.white.withValues(alpha: 0.04 * sheenIntensity),
          ],
        ).createShader(Rect.fromCircle(center: wellCenter, radius: wellRadius))
        ..blendMode = BlendMode.screen,
    );
    // Clamping hub ring
    final hubRing = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: wellCenter, radius: hubOuterRadius))
      ..addOval(Rect.fromCircle(center: wellCenter, radius: holeRadius));
    canvas.drawPath(
      hubRing,
      Paint()
        ..color = (dark ? const Color(0xFFD5D8DF) : const Color(0xFFF6F5F0))
            .withValues(alpha: 0.80),
    );
    canvas.drawCircle(
      wellCenter,
      wellRadius - 0.6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = Colors.white.withValues(alpha: 0.72),
    );
    canvas.restore();

    // Center spindle rosette + spokes
    canvas.drawCircle(
      wellCenter,
      holeRadius * 0.92,
      Paint()
        ..color = dark ? const Color(0xFF34363A) : const Color(0xFFE5E1D6),
    );
    final spokePaint = Paint()
      ..color = (dark ? Colors.white : Colors.black).withValues(alpha: 0.26)
      ..strokeWidth = 0.7;
    for (var k = 0; k < 4; k++) {
      final a = rotationRadians + k * math.pi / 2;
      canvas.drawLine(
        wellCenter + Offset(math.cos(a) * holeRadius * 0.25, math.sin(a) * holeRadius * 0.25),
        wellCenter + Offset(math.cos(a) * holeRadius * 0.85, math.sin(a) * holeRadius * 0.85),
        spokePaint,
      );
    }

    // Stationary diagonal crystal acrylic glass sheen
    canvas.drawPath(
      Path()
        ..moveTo(hingeWidth, 0)
        ..lineTo(size.width * 0.56, 0)
        ..lineTo(hingeWidth + size.width * 0.10, size.height)
        ..lineTo(hingeWidth, size.height)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.08 : 0.34),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(rect),
    );

    if (!compact) {
      final topLeftTp = TextPainter(
        text: TextSpan(
          text: indexCode,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 7.6,
            letterSpacing: 0.9,
            fontWeight: FontWeight.w600,
            color: dark ? ArchiveDesign.darkMuted : ArchiveDesign.muted,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: innerArea.width * 0.55);
      topLeftTp.paint(canvas, Offset(innerArea.left + 2, innerArea.top + 1));

      if (badge.isNotEmpty) {
        final badgeTp = TextPainter(
          text: TextSpan(
            text: badge,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 6.9,
              letterSpacing: 0.7,
              fontWeight: FontWeight.w700,
              color: dark ? ArchiveDesign.darkInk : ArchiveDesign.ink,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: innerArea.width * 0.45);
        badgeTp.paint(
          canvas,
          Offset(innerArea.right - badgeTp.width - 2, innerArea.top + 1),
        );
      }

      final codeTp = TextPainter(
        text: TextSpan(
          text: archiveCode,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 7.2,
            letterSpacing: 0.9,
            fontWeight: FontWeight.w600,
            color: dark ? ArchiveDesign.darkMuted : ArchiveDesign.muted,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: innerArea.width);
      codeTp.paint(
        canvas,
        Offset(innerArea.left + 2, innerArea.bottom - codeTp.height - 1),
      );
    }
  }

  @override
  bool shouldRepaint(_SquareJewelCaseOverlayPainter oldDelegate) =>
      rotationRadians != oldDelegate.rotationRadians ||
      sheenIntensity != oldDelegate.sheenIntensity ||
      dark != oldDelegate.dark;
}

class _SquareJewelCasePainter extends CustomPainter {
  const _SquareJewelCasePainter({
    required this.accentColor,
    required this.secondaryColor,
    required this.title,
    required this.indexCode,
    required this.archiveCode,
    required this.discFormat,
    required this.badge,
    required this.rotationRadians,
    required this.sheenIntensity,
    required this.compact,
    required this.dark,
    this.hasExternalCover = false,
  });

  final Color accentColor;
  final Color secondaryColor;
  final String title;
  final String indexCode;
  final String archiveCode;
  final String discFormat;
  final String badge;
  final double rotationRadians;
  final double sheenIntensity;
  final bool compact;
  final bool dark;
  final bool hasExternalCover;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hingeWidth = math.max(5.0, size.width * 0.082);

    // 1. Frosted crystal square shell background
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF2B2C2E), Color(0xFF202123), Color(0xFF27282B)]
              : const [Color(0xFFFEFDF9), Color(0xFFF3F1EA), Color(0xFFFAF9F4)],
        ).createShader(rect),
    );

    // 2. Classic CD jewel-case ribbed left acrylic hinge strip
    final hingeRect = Rect.fromLTWH(0, 0, hingeWidth, size.height);
    canvas.drawRect(
      hingeRect,
      Paint()
        ..color = dark ? const Color(0xFF1B1C1E) : const Color(0xFFE7E4DA),
    );
    final ribPaint = Paint()
      ..color = (dark ? Colors.white : const Color(0xFF8C877B))
          .withValues(alpha: dark ? 0.12 : 0.24)
      ..strokeWidth = 0.6;
    final step = math.max(3.0, size.height / 24);
    for (var y = step; y < size.height - step * 0.5; y += step) {
      canvas.drawLine(Offset(1.4, y), Offset(hingeWidth - 1.4, y), ribPaint);
    }
    canvas.drawLine(
      Offset(hingeWidth, 0),
      Offset(hingeWidth, size.height),
      Paint()
        ..color = (dark ? Colors.white : Colors.black)
            .withValues(alpha: dark ? 0.14 : 0.12)
        ..strokeWidth = 0.7,
    );

    // 3. Recessed circular CD tray inside the square crystal case
    final innerArea = Rect.fromLTRB(
      hingeWidth + size.width * 0.035,
      size.height * 0.035,
      size.width - size.width * 0.035,
      size.height - size.height * 0.035,
    );
    final wellCenter = innerArea.center;
    final wellRadius = math.min(innerArea.width, innerArea.height) * 0.44;
    final holeRadius = wellRadius * 0.165;
    final hubOuterRadius = wellRadius * 0.34;
    final artOuterRadius = wellRadius * 0.94;

    // Tray depth shadow
    canvas.drawCircle(
      wellCenter,
      wellRadius + 1.8,
      Paint()
        ..color = (dark ? Colors.black : const Color(0xFFC9C4B8))
            .withValues(alpha: dark ? 0.48 : 0.38),
    );

    // 4. LIVE SPINNING CD PLATTER seated inside the square case!
    final discClip = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: wellCenter, radius: wellRadius))
      ..addOval(Rect.fromCircle(center: wellCenter, radius: holeRadius));

    canvas.save();
    canvas.clipPath(discClip);

    // Brushed polycarbonate silver rim base
    canvas.drawCircle(
      wellCenter,
      wellRadius,
      Paint()
        ..shader = const RadialGradient(
          colors: [
            Color(0xFFEDECE6),
            Color(0xFFDADCE0),
            Color(0xFFC5C7CE),
            Color(0xFFF0F1F4),
          ],
          stops: [0.0, 0.38, 0.78, 1.0],
        ).createShader(Rect.fromCircle(center: wellCenter, radius: wellRadius)),
    );

    // ---- Rotating printed CD label surface ----
    canvas.save();
    canvas.translate(wellCenter.dx, wellCenter.dy);
    canvas.rotate(rotationRadians);
    canvas.translate(-wellCenter.dx, -wellCenter.dy);

    final artRing = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: wellCenter, radius: artOuterRadius))
      ..addOval(Rect.fromCircle(center: wellCenter, radius: hubOuterRadius));

    // Asymmetric two-tone collector CD label so rotation is unmistakably smooth & vivid!
    canvas.drawPath(
      artRing,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accentColor,
            Color.lerp(accentColor, secondaryColor, 0.58)!,
            Color.lerp(accentColor, Colors.black, 0.20)!,
          ],
        ).createShader(Rect.fromCircle(center: wellCenter, radius: artOuterRadius)),
    );

    // Warm archival milk-white upper sector printed on the rotating CD label
    canvas.save();
    canvas.clipPath(artRing);
    canvas.drawRect(
      Rect.fromLTWH(
        wellCenter.dx - wellRadius,
        wellCenter.dy - wellRadius,
        wellRadius * 2,
        wellRadius * 0.62,
      ),
      Paint()
        ..color = (dark ? ArchiveDesign.darkSurface : ArchiveDesign.milk)
            .withValues(alpha: 0.94),
    );
    // Crisp dividing rule & index tick printed on the spinning disc
    canvas.drawLine(
      Offset(wellCenter.dx - wellRadius, wellCenter.dy - wellRadius * 0.38),
      Offset(wellCenter.dx + wellRadius, wellCenter.dy - wellRadius * 0.38),
      Paint()
        ..color = (dark ? ArchiveDesign.darkOutline : const Color(0xFFD2CEC2))
        ..strokeWidth = 0.7,
    );
    // Radial alignment bar on the right half so turntable motion reads effortlessly
    canvas.drawLine(
      wellCenter + Offset(hubOuterRadius + 3, 0),
      wellCenter + Offset(artOuterRadius - 3, 0),
      Paint()
        ..color = ArchiveDesign.milk.withValues(alpha: 0.42)
        ..strokeWidth = 0.9,
    );
    canvas.restore();

    // Accent arc band printed on the rotating CD
    canvas.drawArc(
      Rect.fromCircle(center: wellCenter, radius: wellRadius * 0.68),
      0.22,
      math.pi * 0.75,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, wellRadius * 0.075)
        ..color = ArchiveDesign.milk.withValues(alpha: 0.16),
    );

    if (!compact) {
      // Printed micro disc-format code on the top white band of the spinning CD
      final fmtTp = TextPainter(
        text: TextSpan(
          text: discFormat,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: math.max(5.2, wellRadius * 0.11),
            letterSpacing: 0.7,
            fontWeight: FontWeight.w700,
            color: dark ? ArchiveDesign.darkInk : ArchiveDesign.ink,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: wellRadius * 1.35);
      fmtTp.paint(
        canvas,
        Offset(
          wellCenter.dx - fmtTp.width / 2,
          wellCenter.dy - wellRadius * 0.70,
        ),
      );

      // Printed title on the lower artwork half of the spinning CD
      final discTitleTp = TextPainter(
        text: TextSpan(
          text: title,
          style: TextStyle(
            fontFamilyFallback: const [
              'Songti SC',
              'SourceHanSerifCN',
              'Noto Serif CJK SC',
              'serif',
            ],
            fontSize: math.max(7.5, wellRadius * 0.18),
            fontWeight: FontWeight.w700,
            color: ArchiveDesign.milk,
          ),
        ),
        maxLines: 1,
        ellipsis: '…',
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: wellRadius * 1.48);
      discTitleTp.paint(
        canvas,
        Offset(
          wellCenter.dx - discTitleTp.width / 2,
          wellCenter.dy + hubOuterRadius + wellRadius * 0.14,
        ),
      );
    }

    canvas.restore();
    // ---- End rotating CD label ----

    // Iridescent holographic rainbow diffraction sheen rotating subtly with the CD
    canvas.drawCircle(
      wellCenter,
      wellRadius,
      Paint()
        ..shader = SweepGradient(
          transform: GradientRotation(rotationRadians * 0.45 - 0.65),
          colors: [
            Colors.white.withValues(alpha: 0.04 * sheenIntensity),
            const Color(0xFFACE4FF).withValues(alpha: 0.34 * sheenIntensity),
            const Color(0xFFE9CCFF).withValues(alpha: 0.28 * sheenIntensity),
            const Color(0xFFFFF1C0).withValues(alpha: 0.24 * sheenIntensity),
            Colors.white.withValues(alpha: 0.04 * sheenIntensity),
            const Color(0xFFBDF4E8).withValues(alpha: 0.30 * sheenIntensity),
            const Color(0xFFFFD0DC).withValues(alpha: 0.24 * sheenIntensity),
            Colors.white.withValues(alpha: 0.04 * sheenIntensity),
          ],
        ).createShader(Rect.fromCircle(center: wellCenter, radius: wellRadius))
        ..blendMode = BlendMode.screen,
    );

    // Concentric optical grooves
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.45
      ..color = Colors.white.withValues(alpha: 0.15);
    for (final f in [0.46, 0.60, 0.74, 0.86, 0.94]) {
      canvas.drawCircle(wellCenter, wellRadius * f, groove);
    }

    // Translucent clamping hub ring
    final hubRing = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: wellCenter, radius: hubOuterRadius))
      ..addOval(Rect.fromCircle(center: wellCenter, radius: holeRadius));
    canvas.drawPath(
      hubRing,
      Paint()
        ..color = (dark ? const Color(0xFFD5D8DF) : const Color(0xFFF6F5F0))
            .withValues(alpha: 0.78),
    );
    canvas.drawCircle(
      wellCenter,
      wellRadius * 0.24,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = Colors.black.withValues(alpha: 0.20),
    );
    canvas.drawCircle(
      wellCenter,
      wellRadius - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = Colors.white.withValues(alpha: 0.62),
    );
    canvas.restore();

    // 5. Center jewel-case push-button spindle rosette (rotates subtly with hub lock)
    canvas.drawCircle(
      wellCenter,
      holeRadius * 0.92,
      Paint()
        ..color = dark ? const Color(0xFF34363A) : const Color(0xFFE5E1D6),
    );
    canvas.drawCircle(
      wellCenter,
      holeRadius * 0.92,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75
        ..color = (dark ? Colors.white : Colors.black).withValues(alpha: 0.24),
    );
    // Tiny spindle lock spokes
    final spokePaint = Paint()
      ..color = (dark ? Colors.white : Colors.black).withValues(alpha: 0.22)
      ..strokeWidth = 0.65;
    for (var k = 0; k < 4; k++) {
      final a = rotationRadians + k * math.pi / 2;
      canvas.drawLine(
        wellCenter + Offset(math.cos(a) * holeRadius * 0.25, math.sin(a) * holeRadius * 0.25),
        wellCenter + Offset(math.cos(a) * holeRadius * 0.85, math.sin(a) * holeRadius * 0.85),
        spokePaint,
      );
    }

    // 4 stationary acrylic tray clasp notches around the circular well
    final claspPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15
      ..color = (dark ? Colors.white : const Color(0xFF7D786C))
          .withValues(alpha: 0.36);
    for (final angle in [
      math.pi * 0.25,
      math.pi * 0.75,
      math.pi * 1.25,
      math.pi * 1.75,
    ]) {
      canvas.drawArc(
        Rect.fromCircle(center: wellCenter, radius: wellRadius + 2.2),
        angle - 0.12,
        0.24,
        false,
        claspPaint,
      );
    }

    // 6. Stationary frosted crystal acrylic reflection OVER the spinning CD!
    canvas.drawPath(
      Path()
        ..moveTo(hingeWidth, 0)
        ..lineTo(size.width * 0.56, 0)
        ..lineTo(hingeWidth + size.width * 0.10, size.height)
        ..lineTo(hingeWidth, size.height)
        ..close(),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.07 : 0.34),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(rect),
    );

    // 7. Stationary archival corner stamps printed on the outer crystal shell
    if (!compact) {
      final topLeftTp = TextPainter(
        text: TextSpan(
          text: indexCode,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 7.6,
            letterSpacing: 0.9,
            fontWeight: FontWeight.w600,
            color: dark ? ArchiveDesign.darkMuted : ArchiveDesign.muted,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: innerArea.width * 0.55);
      topLeftTp.paint(canvas, Offset(innerArea.left + 2, innerArea.top + 1));

      if (badge.isNotEmpty) {
        final badgeTp = TextPainter(
          text: TextSpan(
            text: badge,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 6.9,
              letterSpacing: 0.7,
              fontWeight: FontWeight.w700,
              color: dark ? ArchiveDesign.darkInk : ArchiveDesign.ink,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: innerArea.width * 0.45);
        badgeTp.paint(
          canvas,
          Offset(innerArea.right - badgeTp.width - 2, innerArea.top + 1),
        );
      }

      final codeTp = TextPainter(
        text: TextSpan(
          text: archiveCode,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 7.2,
            letterSpacing: 0.9,
            fontWeight: FontWeight.w600,
            color: dark ? ArchiveDesign.darkMuted : ArchiveDesign.muted,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: innerArea.width);
      codeTp.paint(
        canvas,
        Offset(innerArea.left + 2, innerArea.bottom - codeTp.height - 1),
      );
    }

    // 8. Outer square acrylic case bezel
    canvas.drawRect(
      rect.deflate(0.4),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..color = dark ? const Color(0xFF4F5156) : const Color(0xFFCEC9BC),
    );
  }

  @override
  bool shouldRepaint(_SquareJewelCasePainter oldDelegate) =>
      rotationRadians != oldDelegate.rotationRadians ||
      sheenIntensity != oldDelegate.sheenIntensity ||
      accentColor != oldDelegate.accentColor ||
      title != oldDelegate.title ||
      dark != oldDelegate.dark;
}

/// Reusable circular optical disc painter (used on the Optical Deck player stage).
class OpticalDiscPainter extends CustomPainter {
  const OpticalDiscPainter({
    required this.accentColor,
    required this.secondaryColor,
    required this.codeLabel,
    required this.discFormat,
    required this.rotationRadians,
    this.sheenIntensity = 1.0,
    this.dark = false,
  });

  final Color accentColor;
  final Color secondaryColor;
  final String codeLabel;
  final String discFormat;
  final double rotationRadians;
  final double sheenIntensity;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) / 2 - 1;
    if (radius <= 2) return;
    final center = Offset(size.width / 2, size.height / 2);
    final holeRadius = radius * 0.165;
    final hubOuterRadius = radius * 0.345;
    final artOuterRadius = radius * 0.94;

    final discClip = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: center, radius: radius))
      ..addOval(Rect.fromCircle(center: center, radius: holeRadius));

    canvas.save();
    canvas.clipPath(discClip);

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = const RadialGradient(
          colors: [
            Color(0xFFEDECE6),
            Color(0xFFDADCE0),
            Color(0xFFC5C7CE),
            Color(0xFFF0F1F4),
          ],
          stops: [0.0, 0.38, 0.78, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(rotationRadians);
    canvas.translate(-center.dx, -center.dy);

    final artRing = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: center, radius: artOuterRadius))
      ..addOval(Rect.fromCircle(center: center, radius: hubOuterRadius));

    canvas.drawPath(
      artRing,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accentColor,
            Color.lerp(accentColor, secondaryColor, 0.55)!,
            Color.lerp(accentColor, Colors.black, 0.18)!,
          ],
        ).createShader(Rect.fromCircle(center: center, radius: artOuterRadius)),
    );

    canvas.save();
    canvas.clipPath(artRing);
    canvas.drawRect(
      Rect.fromLTWH(
        center.dx - radius,
        center.dy - radius,
        radius * 2,
        radius * 0.58,
      ),
      Paint()
        ..color = (dark ? ArchiveDesign.darkSurface : ArchiveDesign.milk)
            .withValues(alpha: 0.92),
    );
    canvas.restore();

    final tp = TextPainter(
      text: TextSpan(
        text: '$discFormat · $codeLabel',
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: math.max(5.5, radius * 0.10),
          letterSpacing: 0.7,
          fontWeight: FontWeight.w600,
          color: ArchiveDesign.milk.withValues(alpha: 0.82),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: radius * 1.2);
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy + hubOuterRadius + radius * 0.15),
    );
    canvas.restore();

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = SweepGradient(
          transform: GradientRotation(rotationRadians * 0.45 - 0.6),
          colors: [
            Colors.white.withValues(alpha: 0.05 * sheenIntensity),
            const Color(0xFFB0E6FF).withValues(alpha: 0.34 * sheenIntensity),
            const Color(0xFFE8CCFF).withValues(alpha: 0.28 * sheenIntensity),
            const Color(0xFFFFF2C2).withValues(alpha: 0.24 * sheenIntensity),
            Colors.white.withValues(alpha: 0.04 * sheenIntensity),
            const Color(0xFFC0F4E8).withValues(alpha: 0.30 * sheenIntensity),
            const Color(0xFFFFD2DE).withValues(alpha: 0.24 * sheenIntensity),
            Colors.white.withValues(alpha: 0.05 * sheenIntensity),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius))
        ..blendMode = BlendMode.screen,
    );

    final hubRing = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: center, radius: hubOuterRadius))
      ..addOval(Rect.fromCircle(center: center, radius: holeRadius));
    canvas.drawPath(
      hubRing,
      Paint()
        ..color = (dark ? const Color(0xFFD5D8DF) : const Color(0xFFF6F5F0))
            .withValues(alpha: 0.76),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(OpticalDiscPainter oldDelegate) =>
      rotationRadians != oldDelegate.rotationRadians ||
      sheenIntensity != oldDelegate.sheenIntensity ||
      accentColor != oldDelegate.accentColor ||
      dark != oldDelegate.dark;
}

class _FlatSquareDiscCarousel extends StatelessWidget {
  const _FlatSquareDiscCarousel({
    required this.items,
    required this.onOpen,
    required this.spin,
    required this.discSpin,
  });

  final List<MediaArchiveItem> items;
  final ValueChanged<MediaArchiveItem> onOpen;
  final Animation<double> spin;
  final bool discSpin;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      key: const ValueKey('archive-disc-carousel-flat'),
      height: 184,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          final item = items[index];
          return GestureDetector(
            onTap: () => onOpen(item),
            child: SizedBox(
              width: 132,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 130,
                    height: 130,
                    child: AnimatedBuilder(
                      animation: spin,
                      builder: (context, _) => SquareJewelCaseFace(
                        item: item,
                        number: index + 1,
                        rotationRadians: discSpin
                            ? spin.value * math.pi * 2
                            : 0.35,
                        dark: dark,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ArchiveDesign.serifTitle(context, size: 13),
                  ),
                  ArchiveCode('DISC · ${item.archiveCode}'),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DiscWavePose extends ChangeNotifier {
  _DiscWavePose(this.count, this.logicalFocus);

  int count;
  double logicalFocus;
  double viewport = 340;
  double pitch = ArchiveShelfGeometry.discPitchFor(340);
  int edgeSlots = 12;

  static const radius = 1.48;

  double get focus =>
      count < 2 ? 0 : edgeSlots + _positiveMod(logicalFocus, count);
  int get poolCount => count < 2 ? count : count + edgeSlots * 2;

  int itemIndex(int slot) =>
      count < 2 ? 0 : _positiveModInt(slot - edgeSlots, count);

  int logicalLane(int slot) =>
      count < 2 ? 0 : (logicalFocus / count).floor() * count + slot - edgeSlots;

  static double _positiveMod(double x, int m) {
    final r = x % m;
    return r < 0 ? r + m : r;
  }

  static int _positiveModInt(int x, int m) {
    final r = x % m;
    return r < 0 ? r + m : r;
  }

  void configure(double width, double nextPitch) {
    viewport = width;
    pitch = nextPitch;
    final caseSize = ArchiveShelfGeometry.discCaseSizeFor(width);
    final spine = ArchiveShelfGeometry.discSpineFor(width);
    edgeSlots =
        ((width / 2 +
                    ArchiveShelfGeometry.footprint(spine, caseSize) +
                    ArchiveShelfGeometry.discPullDistance(caseSize) *
                        ArchiveShelfGeometry.depthX) /
                pitch)
            .ceil() +
        3;
  }

  void move(double next, {bool notify = true}) {
    if (count < 2) next = 0;
    if ((logicalFocus - next).abs() < 0.000001) return;
    logicalFocus = next;
    if (notify) notifyListeners();
  }

  double railY(int slot) => ArchiveShelfGeometry.railY(slot - focus);

  double weight(int slot) {
    final distance = (slot - focus).abs();
    if (distance >= radius) return 0;
    final v = math.cos(distance / radius * math.pi / 2);
    return v * v;
  }
}

class _DiscSnapPhysics extends ScrollPhysics {
  const _DiscSnapPhysics({
    required this.pose,
    super.parent = const ClampingScrollPhysics(),
  });

  final _DiscWavePose pose;

  @override
  _DiscSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _DiscSnapPhysics(pose: pose, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (position.outOfRange) {
      return super.createBallisticSimulation(position, velocity);
    }
    final pitch = ArchiveShelfGeometry.discPitchFor(position.viewportDimension);
    final sim = ArchiveScrollSimulation(
      position: position.pixels,
      velocity: velocity,
      pitch: pitch,
      minimumVelocity: minFlingVelocity,
      tolerance: toleranceFor(position),
    );
    if ((sim.target - position.pixels).abs() < 0.01 && velocity == 0) {
      return null;
    }
    return sim;
  }
}

class _DiscRackParentData extends ContainerBoxParentData<RenderBox> {}

class _SquareDiscRackScene extends MultiChildRenderObjectWidget {
  const _SquareDiscRackScene({
    required this.offset,
    required this.pose,
    required this.spine,
    required this.caseSize,
    required this.dark,
    required super.children,
  });

  final ViewportOffset offset;
  final _DiscWavePose pose;
  final double spine, caseSize;
  final bool dark;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _SquareDiscRackSceneRender(offset, pose, spine, caseSize, dark);

  @override
  void updateRenderObject(
    BuildContext context,
    _SquareDiscRackSceneRender renderObject,
  ) => renderObject.update(offset, pose, spine, caseSize, dark);
}

class _SquareDiscRackSceneRender extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _DiscRackParentData> {
  _SquareDiscRackSceneRender(
    this._scrollOffset,
    this._pose,
    this._spine,
    this._caseSize,
    this._dark,
  );

  ViewportOffset _scrollOffset;
  _DiscWavePose _pose;
  double _spine, _caseSize;
  bool _dark;
  final _boxes = <RenderBox>[];
  final _x = <double>[];
  final _clipLayer = LayerHandle<ClipRectLayer>();

  Rect get _viewport => Offset.zero & size;
  Offset _offset(int i) =>
      Offset(_x[i] - _pose.focus * _pose.pitch, _pose.railY(i));

  List<int> get _visible => [
    for (var i = 0; i < _boxes.length; i++)
      if (_viewport.overlaps(_boxes[i].paintBounds.shift(_offset(i)))) i,
  ];

  void update(
    ViewportOffset offset,
    _DiscWavePose pose,
    double spine,
    double caseSize,
    bool dark,
  ) {
    _scrollOffset = offset;
    if (_pose != pose) {
      if (attached) _pose.removeListener(_changed);
      _pose = pose;
      if (attached) _pose.addListener(_changed);
    }
    _spine = spine;
    _caseSize = caseSize;
    _dark = dark;
    markNeedsLayout();
  }

  void _changed() => markNeedsPaint();

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _DiscRackParentData) {
      child.parentData = _DiscRackParentData();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _pose.addListener(_changed);
  }

  @override
  void detach() {
    _pose.removeListener(_changed);
    super.detach();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    _scrollOffset.applyViewportDimension(size.width);
    for (var attempt = 0; attempt < 3; attempt++) {
      if (_scrollOffset.applyContentDimensions(
        _pose.count < 2 ? 0 : double.negativeInfinity,
        _pose.count < 2 ? 0 : double.infinity,
      )) {
        break;
      }
    }
    _pose.move(_scrollOffset.pixels / _pose.pitch, notify: false);
    _boxes.clear();
    _x.clear();
    final start =
        _pose.viewport / 2 -
        ArchiveShelfGeometry.footprint(_spine, _caseSize) / 2 +
        ArchiveShelfGeometry.discPullDistance(_caseSize) *
            ArchiveShelfGeometry.depthX;
    var child = firstChild;
    while (child != null) {
      child.layout(BoxConstraints.tight(Size(_spine + _caseSize, size.height)));
      _x.add(start + _boxes.length * _pose.pitch);
      _boxes.add(child);
      child = childAfter(child);
    }
  }

  void _paintFloorShadows(Canvas canvas, Offset offset, List<int> visible) {
    final ink = _dark ? ArchiveDesign.milk : const Color(0xFF7D786C);
    final depth = Offset(
      _caseSize * ArchiveShelfGeometry.depthX,
      _caseSize * ArchiveShelfGeometry.depthY,
    );
    for (final i in visible) {
      final origin =
          offset +
          _offset(i) +
          Offset(0, ArchiveShelfGeometry.discBaseY(_caseSize) + _caseSize);
      final path = Path()
        ..addPolygon([
          origin,
          origin + Offset(_spine, 1.3),
          origin + Offset(_spine, 1.3) + depth,
          origin + depth,
          origin + depth + const Offset(-10, 9),
          origin + const Offset(-10, 9),
        ], true);
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: [ink.withValues(alpha: 0.10), ink.withValues(alpha: 0)],
          ).createShader(path.getBounds()),
      );
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final visible = _visible;
    _clipLayer.layer = context.pushClipRect(
      needsCompositing,
      offset,
      _viewport,
      (context, offset) {
        _paintFloorShadows(context.canvas, offset, visible);
        for (final i in visible) {
          context.paintChild(_boxes[i], offset + _offset(i));
        }
      },
      oldLayer: _clipLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final i in _visible.reversed) {
      if (result.addWithPaintOffset(
        offset: _offset(i),
        position: position,
        hitTest: (r, pos) => _boxes[i].hitTest(r, position: pos),
      )) {
        return true;
      }
    }
    return false;
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    super.dispose();
  }
}

class _SquareDiscVolumeWidget extends MultiChildRenderObjectWidget {
  const _SquareDiscVolumeWidget({
    super.key,
    required this.pose,
    required this.index,
    required this.spine,
    required this.caseSize,
    required this.dark,
    required this.onTap,
    required super.children,
  });

  final _DiscWavePose pose;
  final int index;
  final double spine, caseSize;
  final bool dark;
  final VoidCallback onTap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _SquareDiscVolumeRender(pose, index, spine, caseSize, dark, onTap);

  @override
  void updateRenderObject(
    BuildContext context,
    _SquareDiscVolumeRender renderObject,
  ) => renderObject.update(pose, index, spine, caseSize, dark, onTap);
}

class _SquareDiscVolumeRender extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _DiscRackParentData> {
  _SquareDiscVolumeRender(
    this._pose,
    this._index,
    this._spine,
    this._caseSize,
    this._dark,
    this._onTap,
  );

  _DiscWavePose _pose;
  int _index;
  double _spine, _caseSize;
  bool _dark;
  VoidCallback _onTap;

  final _spineLayer = LayerHandle<TransformLayer>();
  final _coverLayer = LayerHandle<TransformLayer>();

  Offset get _origin =>
      ArchiveShelfGeometry.discCaseOrigin(_caseSize, _pose.weight(_index));

  Matrix4 get _spineTransform {
    final origin = _origin;
    return Matrix4.identity()
      ..setEntry(0, 2, ArchiveShelfGeometry.depthX)
      ..setEntry(1, 2, ArchiveShelfGeometry.depthY)
      ..setEntry(1, 0, 0.10)
      ..setEntry(0, 3, origin.dx)
      ..setEntry(1, 3, origin.dy);
  }

  Matrix4 get _coverTransform {
    final origin = _origin;
    return Matrix4.identity()
      ..setEntry(0, 0, ArchiveShelfGeometry.depthX)
      ..setEntry(1, 0, ArchiveShelfGeometry.depthY)
      ..setEntry(0, 3, origin.dx + _spine)
      ..setEntry(1, 3, origin.dy + _spine * 0.10);
  }

  Path get _topPath {
    final origin = _origin;
    final front = Offset(_spine, _spine * 0.10);
    final depth = Offset(
      _caseSize * ArchiveShelfGeometry.depthX,
      _caseSize * ArchiveShelfGeometry.depthY,
    );
    return Path()..addPolygon([
      origin,
      origin + front,
      origin + front + depth,
      origin + depth,
    ], true);
  }

  void update(
    _DiscWavePose pose,
    int index,
    double spine,
    double caseSize,
    bool dark,
    VoidCallback onTap,
  ) {
    if (_pose != pose) {
      if (attached) _pose.removeListener(_changed);
      _pose = pose;
      if (attached) _pose.addListener(_changed);
    }
    if (_spine != spine || _caseSize != caseSize) {
      _spine = spine;
      _caseSize = caseSize;
      markNeedsLayout();
    }
    _index = index;
    _dark = dark;
    _onTap = onTap;
    _changed();
  }

  void _changed() => markNeedsPaint();

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _DiscRackParentData) {
      child.parentData = _DiscRackParentData();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _pose.addListener(_changed);
  }

  @override
  void detach() {
    _pose.removeListener(_changed);
    _spineLayer.layer = null;
    _coverLayer.layer = null;
    super.detach();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    firstChild!.layout(BoxConstraints.tight(Size(_spine, _caseSize)));
    lastChild!.layout(BoxConstraints.tight(Size(_caseSize, _caseSize)));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // 1. Strict 1:1 square crystal CD case face (with in-case spinning CD!)
    _coverLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      _coverTransform,
      (context, offset) => context.paintChild(lastChild!, offset),
      oldLayer: _coverLayer.layer,
    );

    // 2. Frosted acrylic jewel-case top edge
    final top = _topPath.shift(offset);
    context.canvas.drawPath(
      top,
      Paint()
        ..shader = LinearGradient(
          colors: _dark
              ? const [Color(0xFF424448), Color(0xFF2B2D30)]
              : const [Color(0xFFE7E6E0), Color(0xFFFAF9F5)],
        ).createShader(top.getBounds()),
    );
    context.canvas.drawPath(
      top,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..color = (_dark ? ArchiveDesign.darkMilk : const Color(0xFF918C7F))
            .withValues(alpha: 0.32),
    );

    // 3. Slim crystal jewel-case spine
    _spineLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      _spineTransform,
      (context, offset) => context.paintChild(firstChild!, offset),
      oldLayer: _spineLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _spineTransform,
        position: position,
        hitTest: (r, pos) => firstChild!.hitTest(r, position: pos),
      ) ||
      result.addWithPaintTransform(
        transform: _coverTransform,
        position: position,
        hitTest: (r, pos) => lastChild!.hitTest(r, position: pos),
      );

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!paintBounds.contains(position)) return false;
    if (hitTestChildren(result, position: position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    if (_topPath.contains(position)) {
      _onTap();
      return true;
    }
    return false;
  }

  @override
  Rect get paintBounds {
    final origin = _origin;
    return Rect.fromLTRB(
      origin.dx - 2,
      origin.dy + _caseSize * ArchiveShelfGeometry.depthY - 2,
      origin.dx + ArchiveShelfGeometry.footprint(_spine, _caseSize) + 2,
      origin.dy + _caseSize + _spine * 0.10 + 2,
    );
  }

  @override
  void dispose() {
    _spineLayer.layer = null;
    _coverLayer.layer = null;
    super.dispose();
  }
}
