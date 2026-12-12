import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/archive_design.dart';
import '../core/theme/archive_motion.dart';

/// Tactile Wenku8_Flutter press-scale feedback surface (`JellyTapSurface`).
/// Eliminates rigid Material ink splash in favor of a subtle 120ms contact
/// dip and 420ms springy `ArchiveMotion.settle` release (cancels cleanly on scroll).
class JellyTapSurface extends StatefulWidget {
  const JellyTapSurface({
    super.key,
    required this.child,
    required this.onTap,
    this.pressedScale = 0.98,
    this.borderRadius = 0,
    this.haptic = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;
  final double borderRadius;
  final bool haptic;

  @override
  State<JellyTapSurface> createState() => _JellyTapSurfaceState();
}

class _JellyTapSurfaceState extends State<JellyTapSurface> {
  bool _pressed = false;
  bool _cancelledPress = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedScale(
      scale: _pressed && !reduceMotion ? widget.pressedScale : 1.0,
      duration: reduceMotion || _cancelledPress
          ? Duration.zero
          : _pressed
          ? ArchiveMotion.contact
          : ArchiveMotion.enter,
      curve: ArchiveMotion.settle,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: widget.borderRadius > 0
              ? BorderRadius.circular(widget.borderRadius)
              : null,
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          onTapCancel: widget.onTap == null
              ? null
              : () => _cancelledPress = true,
          onHighlightChanged: widget.onTap == null
              ? null
              : (pressed) => setState(() {
                  _pressed = pressed;
                  if (pressed) _cancelledPress = false;
                }),
          onTap: widget.onTap == null
              ? null
              : () {
                  if (widget.haptic) HapticFeedback.selectionClick();
                  widget.onTap!();
                },
          child: widget.child,
        ),
      ),
    );
  }
}

/// Authentic Wenku8_Flutter liquid-glass & progressive edge blur UI kit.
///
/// Delivers luminous milky translucent glass panels, borderless soft pills,
/// rounded glass sliders/switches, segmented tabs, and feathered top/bottom
/// progressive edge blur — working identically on Android, iOS, Desktop & Web.
class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 26,
    this.padding = EdgeInsets.zero,
    this.blurSigma = 22,
    this.opacity = 0.72,
    this.blurEnabled = true,
    this.shadow = true,
    this.tintColor,
    this.transparent = false,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final double blurSigma;
  final double opacity;
  final bool blurEnabled;
  final bool shadow;
  final Color? tintColor;
  final bool transparent;

  @override
  Widget build(BuildContext context) {
    if (transparent) {
      return Padding(padding: padding, child: child);
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final baseTint =
        tintColor ?? (dark ? ArchiveDesign.darkSurface : ArchiveDesign.milk);
    final fillTop = baseTint.withValues(
      alpha: dark
          ? (opacity * 0.92).clamp(0.0, 0.94)
          : (opacity + 0.12).clamp(0.0, 0.92),
    );
    final fillBottom = baseTint.withValues(
      alpha: dark
          ? (opacity * 0.80).clamp(0.0, 0.90)
          : opacity.clamp(0.0, 0.86),
    );
    final rimColor = dark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.white.withValues(alpha: 0.92);

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.34 : 0.065),
                  blurRadius: 24,
                  spreadRadius: -2,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.18 : 0.03),
                  blurRadius: 6,
                  offset: const Offset(0, 1.5),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: BackdropFilter(
          filter: blurEnabled
              ? ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma)
              : ImageFilter.blur(sigmaX: 0, sigmaY: 0),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [fillTop, fillBottom],
              ),
              border: Border.all(color: rimColor, width: 0.9),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Wenku8_Flutter circular 46x46 frosted glass icon button with 0.97 jelly press.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
    this.tintColor,
    this.blurEnabled = true,
    this.customChild,
  });

  final IconData? icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final Color? tintColor;
  final bool blurEnabled;
  final Widget? customChild;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg =
        color ?? (onPressed == null ? Theme.of(context).disabledColor : scheme.onSurface);
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      child: Tooltip(
        message: label,
        triggerMode: TooltipTriggerMode.manual,
        excludeFromSemantics: true,
        child: JellyTapSurface(
          pressedScale: 0.94,
          borderRadius: 23,
          onTap: onPressed,
          child: LiquidGlassSurface(
            borderRadius: 23,
            blurSigma: 18,
            opacity: 0.72,
            blurEnabled: blurEnabled,
            tintColor: tintColor,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child:
                    customChild ??
                    Icon(icon ?? CupertinoIcons.circle, size: 20, color: fg),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Floating liquid-glass capsule action button (1:1 Wenku8 DetailPage's
/// `GlassPillButton`: 196×54 milky-glass capsule with tactile jelly press).
class LiquidGlassCapsuleButton extends StatelessWidget {
  const LiquidGlassCapsuleButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
    this.blurEnabled = true,
    this.loading = false,
    this.minWidth = 196,
  });

  final VoidCallback? onPressed;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool blurEnabled;
  final bool loading;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final activeAction = loading ? null : onPressed;
    final enabled = activeAction != null || loading;
    final scheme = Theme.of(context).colorScheme;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: JellyTapSurface(
        pressedScale: 0.965,
        borderRadius: 27,
        onTap: activeAction,
        child: LiquidGlassSurface(
          borderRadius: 27,
          opacity: 0.74,
          blurSigma: 22,
          blurEnabled: blurEnabled,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: minWidth, minHeight: 54),
            child: Padding(
              padding: padding,
              child: Center(
                widthFactor: 1,
                child: loading
                    ? const WenkuShimmerBar(width: 120, height: 14, radius: 7)
                    : DefaultTextStyle(
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.1,
                        ),
                        child: IconTheme(
                          data: IconThemeData(
                            color: scheme.onSurface,
                            size: 17,
                          ),
                          child: child,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Feathered progressive edge blur matching Wenku8_Flutter's `FrostedHeader` &
/// `ReaderEdgeBlur`: scrolling content softens smoothly beneath transparent
/// headers and floating docks without any hard horizontal seam.
class ProgressiveEdgeBlur extends StatelessWidget {
  const ProgressiveEdgeBlur({
    super.key,
    required this.height,
    this.fromBottom = false,
    this.color,
    this.blurEnabled = true,
    this.strength = 1.0,
  });

  final double height;
  final bool fromBottom;
  final Color? color;
  final bool blurEnabled;
  final double strength;

  @override
  Widget build(BuildContext context) {
    final s = strength.clamp(0.0, 1.0);
    if (s <= 0.001) return const SizedBox.shrink();
    final bg = color ?? Theme.of(context).scaffoldBackgroundColor;
    final begin = fromBottom ? Alignment.bottomCenter : Alignment.topCenter;
    final end = fromBottom ? Alignment.topCenter : Alignment.bottomCenter;
    return IgnorePointer(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (blurEnabled)
              ClipRect(
                child: ShaderMask(
                  shaderCallback: (rect) => LinearGradient(
                    begin: begin,
                    end: end,
                    stops: const [0.0, 0.52, 0.84, 1.0],
                    colors: const [
                      Colors.white,
                      Colors.white,
                      Color(0x66FFFFFF),
                      Colors.transparent,
                    ],
                  ).createShader(rect),
                  blendMode: BlendMode.dstIn,
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: 12 * s,
                      sigmaY: 12 * s,
                    ),
                    child: const ColoredBox(color: Colors.transparent),
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: begin,
                  end: end,
                  stops: const [0.0, 0.45, 0.78, 1.0],
                  colors: [
                    bg.withValues(alpha: 0.92 * s),
                    bg.withValues(alpha: 0.72 * s),
                    bg.withValues(alpha: 0.25 * s),
                    bg.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Wenku8_Flutter `ReaderChromeLayer`: slides reader top/bottom controls cleanly
/// in and out using `FractionalTranslation` + `Offstage` + `IgnorePointer` —
/// zero opacity saveLayer flicker over live `BackdropFilter` glass.
class ReaderChromeLayer extends StatelessWidget {
  const ReaderChromeLayer({
    super.key,
    required this.animation,
    required this.child,
    this.slide = Offset.zero,
    this.paintPadding = EdgeInsets.zero,
  });

  final Animation<double> animation;
  final Widget child;
  final Offset slide;
  final EdgeInsets paintPadding;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, child) {
      final v = animation.value;
      return Offstage(
        offstage: v <= 0.001,
        child: IgnorePointer(
          ignoring: v < 0.95,
          child: ExcludeSemantics(
            excluding: v < 0.95,
            child: ClipRect(
              child: FractionalTranslation(
                translation: slide * (1 - Curves.easeOutCubic.transform(v)),
                child: Padding(padding: paintPadding, child: child),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Borderless soft Wenku8 pill button with silky jelly press scale.
class LiquidGlassPill extends StatelessWidget {
  const LiquidGlassPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.leadingDotColor,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    this.fontSize = 13,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? leadingDotColor;
  final EdgeInsetsGeometry padding;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = selected
        ? (dark
              ? ArchiveDesign.darkRaisedHigh
              : Colors.white.withValues(alpha: 0.92))
        : scheme.onSurface.withValues(alpha: dark ? 0.07 : 0.045);

    return JellyTapSurface(
      pressedScale: 0.96,
      borderRadius: 18,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: ArchiveMotion.ease,
        padding: padding,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(18),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.28 : 0.07),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leadingDotColor != null) ...[
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: leadingDotColor,
                  border: Border.all(
                    color: scheme.onSurface.withValues(alpha: 0.16),
                    width: 0.8,
                  ),
                ),
              ),
              const SizedBox(width: 7),
            ],
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected
                    ? scheme.onSurface
                    : scheme.onSurface.withValues(alpha: 0.68),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-pill segmented tab bar matching Wenku8_Flutter's `排版 | 操作 | 书签 | 听书`.
class LiquidGlassSegmentedBar extends StatelessWidget {
  const LiquidGlassSegmentedBar({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: dark ? 0.08 : 0.045),
        borderRadius: BorderRadius.circular(22),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final slotW = constraints.maxWidth / labels.length;
          return Stack(
            children: [
              // Sliding luminous glass indicator pill (Wenku8 silky glide)
              AnimatedPositioned(
                duration: ArchiveMotion.switchMode,
                curve: ArchiveMotion.settle,
                left: slotW * selectedIndex.clamp(0, labels.length - 1),
                top: 0,
                bottom: 0,
                width: slotW,
                child: Container(
                  decoration: BoxDecoration(
                    color: dark
                        ? ArchiveDesign.darkRaisedHigh
                        : Colors.white.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: dark ? 0.25 : 0.06,
                        ),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < labels.length; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          if (i != selectedIndex) {
                            HapticFeedback.selectionClick();
                            onChanged(i);
                          }
                        },
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 200),
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: i == selectedIndex
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: i == selectedIndex
                                  ? scheme.onSurface
                                  : scheme.onSurface.withValues(alpha: 0.62),
                            ),
                            child: Text(
                              labels[i],
                              maxLines: 1,
                              softWrap: false,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Rounded Wenku8 liquid-glass slider with thick soft track, large luminous
/// white thumb, and optional live preview start/end hooks.
class LiquidGlassSlider extends StatelessWidget {
  const LiquidGlassSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
  });

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 7,
        activeTrackColor: scheme.onSurface.withValues(
          alpha: dark ? 0.36 : 0.32,
        ),
        inactiveTrackColor: scheme.onSurface.withValues(
          alpha: dark ? 0.12 : 0.08,
        ),
        thumbColor: dark ? const Color(0xFFF4F4F2) : Colors.white,
        overlayColor: scheme.onSurface.withValues(alpha: 0.08),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 12,
          elevation: 3,
          pressedElevation: 5,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
        trackShape: const RoundedRectSliderTrackShape(),
      ),
      child: Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        onChanged: onChanged,
        onChangeStart: onChangeStart,
        onChangeEnd: onChangeEnd,
      ),
    );
  }
}

/// Soft Wenku8 pill switch with springy settle glide and luminous white thumb.
class LiquidGlassSwitch extends StatelessWidget {
  const LiquidGlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final trackColor = value
        ? scheme.onSurface.withValues(alpha: dark ? 0.55 : 0.42)
        : scheme.onSurface.withValues(alpha: dark ? 0.14 : 0.10);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onChanged(!value);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: ArchiveMotion.ease,
        width: 50,
        height: 28,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: trackColor,
          borderRadius: BorderRadius.circular(14),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 260),
          curve: ArchiveMotion.settle,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 24,
            height: 22,
            decoration: BoxDecoration(
              color: dark ? const Color(0xFFF4F4F2) : Colors.white,
              borderRadius: BorderRadius.circular(11),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.30 : 0.12),
                  blurRadius: 5,
                  offset: const Offset(0, 1.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Wenku8_Flutter `ArchiveHeaderBar`: centers [title] strictly on the full width
/// regardless of asymmetrical [leading] vs [actions] widths.
class ArchiveCenteredHeaderBar extends StatelessWidget {
  const ArchiveCenteredHeaderBar({
    super.key,
    required this.leading,
    required this.title,
    this.actions = const [],
  });

  final Widget leading;
  final Widget title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 48,
    child: CustomMultiChildLayout(
      delegate: _CenteredHeaderDelegate(),
      children: [
        LayoutId(id: 'leading', child: leading),
        LayoutId(id: 'title', child: title),
        LayoutId(
          id: 'actions',
          child: Row(mainAxisSize: MainAxisSize.min, children: actions),
        ),
      ],
    ),
  );
}

class _CenteredHeaderDelegate extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final side = BoxConstraints(
      maxWidth: size.width / 2,
      maxHeight: size.height,
    );
    final leading = layoutChild('leading', side);
    final actions = layoutChild('actions', side);
    positionChild('leading', Offset(0, (size.height - leading.height) / 2));
    positionChild(
      'actions',
      Offset(size.width - actions.width, (size.height - actions.height) / 2),
    );
    final gutter =
        (leading.width > actions.width ? leading.width : actions.width) + 8;
    final titleMax = (size.width - gutter * 2).clamp(0.0, size.width);
    final title = layoutChild(
      'title',
      BoxConstraints(maxWidth: titleMax, maxHeight: size.height),
    );
    positionChild(
      'title',
      Offset((size.width - title.width) / 2, (size.height - title.height) / 2),
    );
  }

  @override
  bool shouldRelayout(covariant _CenteredHeaderDelegate oldDelegate) => false;
}

/// Soft warm-paper pulsing shimmer bar matching Wenku8_Flutter's `LoadingSkeleton`.
class WenkuShimmerBar extends StatefulWidget {
  const WenkuShimmerBar({
    super.key,
    this.width = double.infinity,
    this.height = 14,
    this.radius = 5,
  });

  final double width;
  final double height;
  final double radius;

  @override
  State<WenkuShimmerBar> createState() => _WenkuShimmerBarState();
}

class _WenkuShimmerBarState extends State<WenkuShimmerBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.onSurface;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final alpha = 0.055 + _ctrl.value * 0.045;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: base.withValues(alpha: alpha),
            borderRadius: BorderRadius.circular(widget.radius),
          ),
        );
      },
    );
  }
}

/// Full Wenku8_Flutter book-detail loading skeleton (tags + synopsis + directory).
class WenkuDetailSkeleton extends StatelessWidget {
  const WenkuDetailSkeleton({super.key, this.hint});

  final String? hint;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            WenkuShimmerBar(width: 54, height: 24, radius: 7),
            WenkuShimmerBar(width: 62, height: 24, radius: 7),
            WenkuShimmerBar(width: 50, height: 24, radius: 7),
            WenkuShimmerBar(width: 68, height: 24, radius: 7),
          ],
        ),
        const SizedBox(height: 28),
        const WenkuShimmerBar(width: 90, height: 10, radius: 4),
        const SizedBox(height: 12),
        const WenkuShimmerBar(height: 13),
        const SizedBox(height: 10),
        const WenkuShimmerBar(height: 13),
        const SizedBox(height: 10),
        const WenkuShimmerBar(width: 240, height: 13),
        if (hint != null && hint!.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            hint!,
            style: TextStyle(fontSize: 12, color: muted.withValues(alpha: 0.78)),
          ),
        ],
        const SizedBox(height: 28),
        const WenkuShimmerBar(width: 72, height: 10, radius: 4),
        const SizedBox(height: 14),
        for (var i = 0; i < 4; i++) ...[
          WenkuShimmerBar(width: i.isEven ? 220 : 180, height: 14),
          const SizedBox(height: 20),
        ],
      ],
    );
  }
}

/// Wenku8_Flutter `showJellySheet`: floating liquid-glass sheet hovering 10dp
/// above the safe bottom edge, animated via `ArchivePlaneTransition(kind: sheet)`,
/// drag-to-dismiss with springy restore, and optional live `previewing` mode
/// (turns glass transparent while dragging typography sliders!).
Future<T?> showJellySheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool reduceMotion = false,
  bool blurEnabled = true,
  Color? tintColor,
  double opacity = 0.84,
  double? maxHeightFactor = 0.84,
  ValueListenable<bool>? previewing,
}) {
  final navigator = Navigator.of(context);
  return navigator.push<T>(
    _JellySheetRoute<T>(
      builder: builder,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      reduceMotion: reduceMotion || MediaQuery.disableAnimationsOf(context),
      blurEnabled: blurEnabled,
      tintColor: tintColor,
      opacity: opacity,
      maxHeightFactor: maxHeightFactor,
      previewing: previewing,
    ),
  );
}

class _JellySheetRoute<T> extends PopupRoute<T> {
  _JellySheetRoute({
    required this.builder,
    required this.themes,
    required this.reduceMotion,
    required this.blurEnabled,
    required this.opacity,
    this.tintColor,
    this.maxHeightFactor,
    this.previewing,
  });

  final WidgetBuilder builder;
  final CapturedThemes themes;
  final bool reduceMotion;
  final bool blurEnabled;
  final double opacity;
  final Color? tintColor;
  final double? maxHeightFactor;
  final ValueListenable<bool>? previewing;

  @override
  void install() {
    super.install();
    previewing?.addListener(changedInternalState);
  }

  @override
  void dispose() {
    previewing?.removeListener(changedInternalState);
    super.dispose();
  }

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : ArchiveMotion.enter;

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : ArchiveMotion.exit;

  @override
  bool get barrierDismissible => true;

  @override
  Color get barrierColor => (previewing?.value ?? false)
      ? Colors.transparent
      : Colors.black.withValues(alpha: 0.16);

  @override
  String get barrierLabel => '关闭弹层';

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final sheet = _DraggableJellySheet(
      reduceMotion: reduceMotion,
      blurEnabled: blurEnabled,
      tintColor: tintColor,
      opacity: opacity,
      previewing: previewing,
      child: Builder(builder: builder),
    );
    final animatedSheet = reduceMotion
        ? sheet
        : ArchivePlaneTransition(
            animation: animation,
            kind: ArchivePlaneKind.sheet,
            child: sheet,
          );
    return themes.wrap(
      Material(
        type: MaterialType.transparency,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final media = MediaQuery.of(context);
            final safeLeft = math.max(media.padding.left, media.viewInsets.left);
            final safeRight = math.max(
              media.padding.right,
              media.viewInsets.right,
            );
            final safeTop = math.max(media.padding.top, media.viewInsets.top);
            final safeBottom = math.max(
              media.padding.bottom,
              media.viewInsets.bottom,
            );
            final availW = math.max(0.0, constraints.maxWidth - safeLeft - safeRight);
            final availH = math.max(
              0.0,
              constraints.maxHeight - safeTop - safeBottom - 22,
            );
            final width = math.min(440.0, math.max(0.0, availW - 24));
            final maxH = maxHeightFactor == null
                ? availH
                : math.min(760.0, availH * maxHeightFactor!);
            return Stack(
              children: [
                Positioned(
                  left: safeLeft + (availW - width) / 2,
                  bottom: safeBottom + 10,
                  width: width,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxH),
                    child: animatedSheet,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DraggableJellySheet extends StatefulWidget {
  const _DraggableJellySheet({
    required this.child,
    required this.reduceMotion,
    required this.blurEnabled,
    required this.opacity,
    this.tintColor,
    this.previewing,
  });

  final Widget child;
  final bool reduceMotion;
  final bool blurEnabled;
  final double opacity;
  final Color? tintColor;
  final ValueListenable<bool>? previewing;

  @override
  State<_DraggableJellySheet> createState() => _DraggableJellySheetState();
}

class _DraggableJellySheetState extends State<_DraggableJellySheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drag = AnimationController.unbounded(
    vsync: this,
  );
  final _surfaceKey = GlobalKey();
  bool _cancelled = false;

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  void _restore() {
    if (widget.reduceMotion || MediaQuery.disableAnimationsOf(context)) {
      _drag.value = 0;
    } else {
      _drag.animateTo(
        0,
        duration: ArchiveMotion.enter,
        curve: ArchiveMotion.ease,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final previewListenable =
        widget.previewing ?? const AlwaysStoppedAnimation<bool>(false);
    return Listener(
      onPointerDown: (_) => _cancelled = false,
      onPointerCancel: (_) => _cancelled = true,
      child: GestureDetector(
        onVerticalDragStart: (_) => _drag.stop(),
        onVerticalDragUpdate: (details) =>
            _drag.value = math.max(0.0, _drag.value + details.delta.dy),
        onVerticalDragEnd: (details) {
          if (_cancelled) {
            _restore();
            return;
          }
          final box =
              _surfaceKey.currentContext?.findRenderObject() as RenderBox?;
          final threshold = (box?.size.height ?? 320) * 0.24;
          if ((details.primaryVelocity ?? 0) > 550 || _drag.value > threshold) {
            Navigator.of(context).pop();
          } else {
            _restore();
          }
        },
        onVerticalDragCancel: _restore,
        child: AnimatedBuilder(
          animation: _drag,
          child: ValueListenableBuilder<bool>(
            valueListenable: previewListenable,
            builder: (context, previewing, child) => LiquidGlassSurface(
              key: _surfaceKey,
              borderRadius: 28,
              blurSigma: 24,
              opacity: widget.opacity,
              blurEnabled: widget.blurEnabled,
              tintColor: widget.tintColor,
              transparent: previewing,
              child: child!,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 11),
                ValueListenableBuilder<bool>(
                  valueListenable: previewListenable,
                  builder: (context, previewing, child) =>
                      Opacity(opacity: previewing ? 0 : 1, child: child),
                  child: Container(
                    width: 34,
                    height: 3.5,
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Flexible(child: widget.child),
              ],
            ),
          ),
          builder: (context, child) => Transform.translate(
            offset: Offset(0, _drag.value),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Native silky Cupertino parallax route with swipe-back gesture support and
/// Wenku8_Flutter `NovelMotion.enter` (420ms) / `exit` (320ms) timing.
Route<T> buildWenkuPageRoute<T>(
  Widget page, {
  bool reduceMotion = false,
}) => _WenkuCupertinoRoute<T>(
  page: page,
  reduceMotion: reduceMotion,
);

class _WenkuCupertinoRoute<T> extends CupertinoPageRoute<T> {
  _WenkuCupertinoRoute({
    required Widget page,
    required this.reduceMotion,
  }) : super(builder: (_) => RepaintBoundary(child: page));

  final bool reduceMotion;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : ArchiveMotion.enter;

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : ArchiveMotion.exit;
}
