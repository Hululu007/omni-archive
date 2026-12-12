import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../core/models/archive_item.dart';
import '../core/theme/archive_design.dart';
import '../core/theme/archive_motion.dart';
import 'archive_cover_art.dart';
import 'archive_scroll_simulation.dart';
import 'archive_shelf_geometry.dart';
import 'liquid_glass_ui.dart';

/// 3D Oblique Archival Bookshelf Carousel for Novel & Manga modes.
/// Faithfully implements Wenku8_Flutter's white spine queue, oblique cover
/// projection, pull-out & lift wave motion, momentum detent, and flat fallback.
class ArchiveBookCarousel extends StatefulWidget {
  const ArchiveBookCarousel({
    super.key,
    required this.items,
    required this.onOpen,
    this.shelf3d = true,
    this.reduceMotion = false,
  });

  final List<MediaArchiveItem> items;
  final ValueChanged<MediaArchiveItem> onOpen;
  final bool shelf3d;
  final bool reduceMotion;

  @override
  State<ArchiveBookCarousel> createState() => _ArchiveBookCarouselState();
}

class _ArchiveBookCarouselState extends State<ArchiveBookCarousel> {
  ScrollController? _scroll;
  late final _BookWavePose _pose;
  late final ValueNotifier<int> _active;
  int? _targetIndex;
  int _command = 0;
  bool _hapticGesture = false;
  int? _lastDetent;
  int _lastPulse = -1000;

  @override
  void initState() {
    super.initState();
    _pose = _BookWavePose(widget.items.length, 0);
    _active = ValueNotifier(0);
  }

  @override
  void didUpdateWidget(ArchiveBookCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    final item = widget.items[_pose.itemIndex(slot)];
    widget.onOpen(item);
  }

  @override
  void dispose() {
    _scroll?.removeListener(_scrolled);
    _scroll?.dispose();
    _pose.dispose();
    _active.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    if (!widget.shelf3d) {
      return _FlatBookCarousel(items: widget.items, onOpen: widget.onOpen);
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: ArchiveShelfGeometry.maxViewportWidth,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final spine = ArchiveShelfGeometry.spineFor(width);
            final pitch = ArchiveShelfGeometry.pitchFor(width);
            final cover = ArchiveShelfGeometry.coverFor(width);
            final height = ArchiveShelfGeometry.bodyHeight(cover);
            _pose.configure(width, pitch);
            _scroll ??= ScrollController(
              initialScrollOffset: _pose.logicalFocus * pitch,
              keepScrollOffset: false,
            )..addListener(_scrolled);

            final rowHeight = ArchiveShelfGeometry.rowHeight(cover, height);
            final dark = Theme.of(context).brightness == Brightness.dark;

            return Column(
              key: const ValueKey('archive-book-carousel-3d'),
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
                          : _BookSnapPhysics(pose: _pose),
                      viewportBuilder: (context, offset) => _BookShelfScene(
                        offset: offset,
                        pose: _pose,
                        spine: spine,
                        cover: cover,
                        height: height,
                        dark: dark,
                        children: [
                          for (var i = 0; i < _pose.poolCount; i++)
                            _buildBookSlot(
                              context,
                              widget.items[_pose.itemIndex(i)],
                              i,
                              spine,
                              cover,
                              height,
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
                    final idx = lane % widget.items.length;
                    final item = widget.items[idx < 0 ? idx + widget.items.length : idx];
                    final displayIdx =
                        (idx < 0 ? idx + widget.items.length : idx) + 1;
                    return Column(
                      children: [
                        JellyTapSurface(
                          key: const ValueKey('archive-book-open-bar'),
                          pressedScale: 0.985,
                          borderRadius: ArchiveDesign.panelRadius,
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
                                      Text(
                                        item.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ArchiveDesign.serifTitle(
                                          context,
                                          size: 18,
                                        ),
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
                                  CupertinoIcons.arrow_up_right,
                                  size: 19,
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
                                  '${item.archiveCode} · ${item.sourceLabel}',
                                ),
                              ),
                              const SizedBox(width: 6),
                              IconButton(
                                tooltip: '上一份档案',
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
                                tooltip: '下一份档案',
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

  Widget _buildBookSlot(
    BuildContext context,
    MediaArchiveItem item,
    int slot,
    double spine,
    double cover,
    double height,
    bool dark,
  ) {
    final number = _pose.itemIndex(slot) + 1;
    final glyphs = item.title.characters.toList();
    final verticalTitle = [
      ...glyphs.take(7),
      if (glyphs.length > 7) '…',
    ].join('\n');

    return _BookVolumeWidget(
      key: ValueKey('book-slot-$slot'),
      pose: _pose,
      index: slot,
      spine: spine,
      cover: cover,
      height: height,
      dark: dark,
      onTap: () => _tap(slot),
      children: [
        // Child 0: Spine face
        GestureDetector(
          onTap: () => _tap(slot),
          child: Container(
            decoration: BoxDecoration(
              color: dark ? ArchiveDesign.darkRaised : ArchiveDesign.spinePaper,
              border: Border.all(
                color: dark
                    ? ArchiveDesign.darkOutline
                    : const Color(0xFFDAD6CA),
                width: 0.6,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 8),
            child: Column(
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ArchiveCode(number.toString().padLeft(2, '0')),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Center(
                    child: Text(
                      verticalTitle,
                      textAlign: TextAlign.center,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontSize: 8.8,
                        height: 1.08,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Icon(
                  CupertinoIcons.circle,
                  size: 6,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        // Child 1: Front archival cover face
        GestureDetector(
          onTap: () => _tap(slot),
          child: Container(
            decoration: BoxDecoration(
              color: dark ? ArchiveDesign.darkSurface : ArchiveDesign.milk,
              border: Border.all(
                color: dark
                    ? ArchiveDesign.darkOutline
                    : const Color(0xFFD8D4C8),
                width: 0.7,
              ),
            ),
            padding: const EdgeInsets.fromLTRB(9, 8, 9, 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ArchiveCode(
                        'NO.${number.toString().padLeft(3, '0')}',
                      ),
                    ),
                    if (item.badge.isNotEmpty)
                      ArchiveCode(item.badge, fontSize: 7.5),
                  ],
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _active,
                    builder: (context, lane, _) {
                      final isFocusedSlot =
                          _pose.logicalLane(slot) == lane &&
                          widget.items.isNotEmpty;
                      final art = ArchiveCoverArt(item: item);
                      if (!isFocusedSlot) return art;
                      return Hero(
                        tag: 'shelf-cover-${item.id}',
                        child: art,
                      );
                    },
                  ),
                ),
                const SizedBox(height: 4),
                ArchiveCode(item.archiveCode),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _FlatBookCarousel extends StatelessWidget {
  const _FlatBookCarousel({required this.items, required this.onOpen});

  final List<MediaArchiveItem> items;
  final ValueChanged<MediaArchiveItem> onOpen;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const ValueKey('archive-book-carousel-flat'),
      height: 230,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final item = items[index];
          return GestureDetector(
            onTap: () => onOpen(item),
            child: SizedBox(
              width: 130,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: ArchiveCoverArt(item: item, width: 130)),
                  const SizedBox(height: 6),
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ArchiveDesign.serifTitle(context, size: 13),
                  ),
                  ArchiveCode(item.archiveCode),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BookWavePose extends ChangeNotifier {
  _BookWavePose(this.count, this.logicalFocus);

  int count;
  double logicalFocus;
  double viewport = 340;
  double pitch = ArchiveShelfGeometry.pitchFor(340);
  int edgeSlots = 12;

  static const radius = 1.48;

  double get focus => count < 2 ? 0 : edgeSlots + _positiveMod(logicalFocus, count);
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
    final cover = ArchiveShelfGeometry.coverFor(width);
    final spine = ArchiveShelfGeometry.spineFor(width);
    edgeSlots =
        ((width / 2 +
                    ArchiveShelfGeometry.footprint(spine, cover) +
                    ArchiveShelfGeometry.pullDistance(cover) *
                        ArchiveShelfGeometry.depthX) /
                pitch)
            .ceil() +
        2;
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

class _BookSnapPhysics extends ScrollPhysics {
  const _BookSnapPhysics({
    required this.pose,
    super.parent = const ClampingScrollPhysics(),
  });

  final _BookWavePose pose;

  @override
  _BookSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _BookSnapPhysics(pose: pose, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (position.outOfRange) {
      return super.createBallisticSimulation(position, velocity);
    }
    final pitch = ArchiveShelfGeometry.pitchFor(position.viewportDimension);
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

class _BookShelfParentData extends ContainerBoxParentData<RenderBox> {}

class _BookShelfScene extends MultiChildRenderObjectWidget {
  const _BookShelfScene({
    required this.offset,
    required this.pose,
    required this.spine,
    required this.cover,
    required this.height,
    required this.dark,
    required super.children,
  });

  final ViewportOffset offset;
  final _BookWavePose pose;
  final double spine, cover, height;
  final bool dark;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _BookShelfSceneRender(offset, pose, spine, cover, height, dark);

  @override
  void updateRenderObject(
    BuildContext context,
    _BookShelfSceneRender renderObject,
  ) => renderObject.update(offset, pose, spine, cover, height, dark);
}

class _BookShelfSceneRender extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _BookShelfParentData> {
  _BookShelfSceneRender(
    this._scrollOffset,
    this._pose,
    this._spine,
    this._cover,
    this._height,
    this._dark,
  );

  ViewportOffset _scrollOffset;
  _BookWavePose _pose;
  double _spine, _cover, _height;
  bool _dark;
  final _boxes = <RenderBox>[];
  final _x = <double>[];
  final _clipLayer = LayerHandle<ClipRectLayer>();

  Rect get _viewport => Offset.zero & size;
  Offset _offset(int i) => Offset(_x[i] - _pose.focus * _pose.pitch, _pose.railY(i));

  List<int> get _visible => [
    for (var i = 0; i < _boxes.length; i++)
      if (_viewport.overlaps(_boxes[i].paintBounds.shift(_offset(i)))) i,
  ];

  void update(
    ViewportOffset offset,
    _BookWavePose pose,
    double spine,
    double cover,
    double height,
    bool dark,
  ) {
    _scrollOffset = offset;
    if (_pose != pose) {
      if (attached) _pose.removeListener(_changed);
      _pose = pose;
      if (attached) _pose.addListener(_changed);
    }
    _spine = spine;
    _cover = cover;
    _height = height;
    _dark = dark;
    markNeedsLayout();
  }

  void _changed() => markNeedsPaint();

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BookShelfParentData) {
      child.parentData = _BookShelfParentData();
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
        ArchiveShelfGeometry.footprint(_spine, _cover) / 2 +
        ArchiveShelfGeometry.pullDistance(_cover) * ArchiveShelfGeometry.depthX;
    var child = firstChild;
    while (child != null) {
      child.layout(BoxConstraints.tight(Size(_spine + _cover, size.height)));
      _x.add(start + _boxes.length * _pose.pitch);
      _boxes.add(child);
      child = childAfter(child);
    }
  }

  void _paintFloorShadows(Canvas canvas, Offset offset, List<int> visible) {
    final ink = _dark ? ArchiveDesign.milk : const Color(0xFF8A806B);
    final depth = Offset(
      _cover * ArchiveShelfGeometry.depthX,
      _cover * ArchiveShelfGeometry.depthY,
    );
    for (final i in visible) {
      final origin =
          offset +
          _offset(i) +
          Offset(0, ArchiveShelfGeometry.baseY(_cover, _height) + _height);
      final path = Path()
        ..addPolygon([
          origin,
          origin + Offset(_spine, 1.4),
          origin + Offset(_spine, 1.4) + depth,
          origin + depth,
          origin + depth + const Offset(-10, 10),
          origin + const Offset(-10, 10),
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
        hitTest: (result, position) =>
            _boxes[i].hitTest(result, position: position),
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

class _BookVolumeWidget extends MultiChildRenderObjectWidget {
  const _BookVolumeWidget({
    super.key,
    required this.pose,
    required this.index,
    required this.spine,
    required this.cover,
    required this.height,
    required this.dark,
    required this.onTap,
    required super.children,
  });

  final _BookWavePose pose;
  final int index;
  final double spine, cover, height;
  final bool dark;
  final VoidCallback onTap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _BookVolumeRender(pose, index, spine, cover, height, dark, onTap);

  @override
  void updateRenderObject(
    BuildContext context,
    _BookVolumeRender renderObject,
  ) => renderObject.update(pose, index, spine, cover, height, dark, onTap);
}

class _BookVolumeRender extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _BookShelfParentData> {
  _BookVolumeRender(
    this._pose,
    this._index,
    this._spine,
    this._cover,
    this._height,
    this._dark,
    this._onTap,
  );

  _BookWavePose _pose;
  int _index;
  double _spine, _cover, _height;
  bool _dark;
  VoidCallback _onTap;
  final _spineLayer = LayerHandle<TransformLayer>();
  final _coverLayer = LayerHandle<TransformLayer>();

  Offset get _origin =>
      ArchiveShelfGeometry.origin(_cover, _height, _pose.weight(_index));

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
      _cover * ArchiveShelfGeometry.depthX,
      _cover * ArchiveShelfGeometry.depthY,
    );
    return Path()..addPolygon([
      origin,
      origin + front,
      origin + front + depth,
      origin + depth,
    ], true);
  }

  void update(
    _BookWavePose pose,
    int index,
    double spine,
    double cover,
    double height,
    bool dark,
    VoidCallback onTap,
  ) {
    if (_pose != pose) {
      if (attached) _pose.removeListener(_changed);
      _pose = pose;
      if (attached) _pose.addListener(_changed);
    }
    if (_spine != spine || _cover != cover || _height != height) {
      _spine = spine;
      _cover = cover;
      _height = height;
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
    if (child.parentData is! _BookShelfParentData) {
      child.parentData = _BookShelfParentData();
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
    firstChild!.layout(BoxConstraints.tight(Size(_spine, _height)));
    lastChild!.layout(BoxConstraints.tight(Size(_cover, _height)));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _coverLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      _coverTransform,
      (context, offset) => context.paintChild(lastChild!, offset),
      oldLayer: _coverLayer.layer,
    );

    final top = _topPath.shift(offset);
    context.canvas.drawPath(
      top,
      Paint()
        ..shader = LinearGradient(
          colors: _dark
              ? [ArchiveDesign.darkRaisedHigh, ArchiveDesign.darkRaised]
              : [const Color(0xFFE3DFD3), ArchiveDesign.milk],
        ).createShader(top.getBounds()),
    );
    context.canvas.drawPath(
      top,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.45
        ..color = (_dark ? ArchiveDesign.darkMilk : const Color(0xFF9A927F))
            .withValues(alpha: 0.25),
    );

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
      origin.dy + _cover * ArchiveShelfGeometry.depthY - 2,
      origin.dx + ArchiveShelfGeometry.footprint(_spine, _cover) + 2,
      origin.dy + _height + _spine * 0.10 + 2,
    );
  }

  @override
  void dispose() {
    _spineLayer.layer = null;
    _coverLayer.layer = null;
    super.dispose();
  }
}
