import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Unified motion vocabulary aligned 1:1 with P5UEDGK/Wenku8_Flutter `NovelMotion`.
abstract final class ArchiveMotion {
  static const contact = Duration(milliseconds: 120);
  static const enter = Duration(milliseconds: 420);
  static const exit = Duration(milliseconds: 320);
  static const switchMode = Duration(milliseconds: 360);
  static const ease = Curves.easeOutCubic;
  static const retract = Curves.easeInCubic;
  static const settle = Cubic(0.2, 1.08, 0.34, 1.0);
  static const spring = SpringDescription(
    mass: 0.64,
    stiffness: 270,
    damping: 19,
  );
}

/// App-wide silky bouncing scroll behavior matching Wenku8_Flutter `NovelScrollBehavior`.
/// Removes Android's stretch/glow indicator and enables smooth edge bounce
/// without iOS's extra motion restart dead zone or carried fling acceleration.
class NovelScrollBehavior extends MaterialScrollBehavior {
  const NovelScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      getPlatform(context) == TargetPlatform.android
      ? const NovelAndroidScrollPhysics(
          parent: BouncingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
        )
      : const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}

class NovelAndroidScrollPhysics extends ScrollPhysics {
  const NovelAndroidScrollPhysics({super.parent});

  @override
  NovelAndroidScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      NovelAndroidScrollPhysics(parent: buildParent(ancestor));

  @override
  double? get dragStartDistanceMotionThreshold => null;

  @override
  double carriedMomentum(double existingVelocity) => 0;
}

enum ArchivePlaneKind { incoming, outgoing, sheet }

/// Paint-only diagonal sheet/tab transition ported directly from Wenku8_Flutter
/// `archive_motion.dart`. Opaque text stays crisp and previous tabs remain
/// visible beneath the slanted incoming wipe without any opacity saveLayer.
class ArchivePlaneTransition extends SingleChildRenderObjectWidget {
  const ArchivePlaneTransition({
    super.key,
    required this.animation,
    required super.child,
    this.kind = ArchivePlaneKind.incoming,
    this.direction = 1,
    this.bottomClearance = 24,
  });

  final Animation<double> animation;
  final ArchivePlaneKind kind;
  final double direction;
  final double bottomClearance;

  @override
  ArchivePlaneRender createRenderObject(BuildContext context) =>
      ArchivePlaneRender(animation, kind, direction, bottomClearance);

  @override
  void updateRenderObject(
    BuildContext context,
    ArchivePlaneRender renderObject,
  ) => renderObject.update(animation, kind, direction, bottomClearance);
}

class ArchivePlaneRender extends RenderProxyBox {
  ArchivePlaneRender(
    this._animation,
    this._kind,
    this._direction,
    this._bottomClearance,
  );

  Animation<double> _animation;
  ArchivePlaneKind _kind;
  double _direction;
  double _bottomClearance;
  final _clipLayer = LayerHandle<ClipPathLayer>();
  final _transformLayer = LayerHandle<TransformLayer>();

  void _tick() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _animation.addListener(_tick);
  }

  @override
  void detach() {
    _animation.removeListener(_tick);
    super.detach();
  }

  double get progress =>
      const Cubic(0.18, 0.72, 0.18, 1.0).transform(_animation.value.clamp(0.0, 1.0));

  Offset get displacement => switch (_kind) {
    ArchivePlaneKind.incoming => Offset(
      -24 * _direction * (1 - progress),
      12 * (1 - progress),
    ),
    ArchivePlaneKind.outgoing => Offset(
      10 * _direction * progress,
      -4 * progress,
    ),
    ArchivePlaneKind.sheet => Offset(
      -18 * (1 - progress),
      (size.height + _bottomClearance) * (1 - progress),
    ),
  };

  Path get viewport {
    final slant = math.min(180.0, size.width * 0.46);
    final edge = (size.width + slant) * progress;
    double x(double value) => _direction >= 0 ? value : size.width - value;
    return Path()
      ..moveTo(x(0), 0)
      ..lineTo(x(edge), 0)
      ..lineTo(x(edge - slant), size.height)
      ..lineTo(x(0), size.height)
      ..close();
  }

  Matrix4 get _transform =>
      Matrix4.translationValues(displacement.dx, displacement.dy, 0);

  void update(
    Animation<double> value,
    ArchivePlaneKind kind,
    double direction,
    double bottomClearance,
  ) {
    if (_animation != value) {
      if (attached) _animation.removeListener(_tick);
      _animation = value;
      if (attached) _animation.addListener(_tick);
    }
    _kind = kind;
    _direction = direction;
    _bottomClearance = bottomClearance;
    _tick();
  }

  @override
  Rect get paintBounds => (Offset.zero & size).expandToInclude(
    (Offset.zero & size).shift(displacement),
  );

  void _paintPlane(PaintingContext context, Offset offset) {
    _transformLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      super.paint,
      oldLayer: _transformLayer.layer,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty) return;
    if (_kind != ArchivePlaneKind.outgoing && progress == 0) return;
    if (_kind != ArchivePlaneKind.outgoing && progress == 1) {
      _clipLayer.layer = null;
      _transformLayer.layer = null;
      super.paint(context, offset);
    } else if (_kind == ArchivePlaneKind.incoming) {
      _clipLayer.layer = context.pushClipPath(
        needsCompositing,
        offset,
        Offset.zero & size,
        viewport,
        _paintPlane,
        clipBehavior: Clip.hardEdge,
        oldLayer: _clipLayer.layer,
      );
    } else {
      _clipLayer.layer = null;
      _paintPlane(context, offset);
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.multiply(_transform);

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (_kind == ArchivePlaneKind.incoming &&
        (progress < 0.05 || (progress < 1 && !viewport.contains(position)))) {
      return false;
    }
    if (_kind == ArchivePlaneKind.sheet && progress < 0.05) return false;
    return result.addWithPaintTransform(
      transform: _transform,
      position: position,
      hitTest: (result, position) => super.hitTest(result, position: position),
    );
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (progress >= 0.05 || _kind == ArchivePlaneKind.outgoing) {
      super.visitChildrenForSemantics(visitor);
    }
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    _transformLayer.layer = null;
    super.dispose();
  }
}

/// Performance & motion toggles modeled after Wenku8_Flutter & AzukiReader.
@immutable
class PerformancePreferences {
  const PerformancePreferences({
    this.shelf3d = true,
    this.discSpin = true,
    this.glassBlur = true,
    this.reduceMotion = false,
    this.glassOpacity = 0.82,
  });

  final bool shelf3d;
  final bool discSpin;
  final bool glassBlur;
  final bool reduceMotion;
  final double glassOpacity;

  PerformancePreferences copyWith({
    bool? shelf3d,
    bool? discSpin,
    bool? glassBlur,
    bool? reduceMotion,
    double? glassOpacity,
  }) => PerformancePreferences(
    shelf3d: shelf3d ?? this.shelf3d,
    discSpin: discSpin ?? this.discSpin,
    glassBlur: glassBlur ?? this.glassBlur,
    reduceMotion: reduceMotion ?? this.reduceMotion,
    glassOpacity: glassOpacity ?? this.glassOpacity,
  );
}
