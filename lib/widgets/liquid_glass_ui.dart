import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/archive_design.dart';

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
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final double blurSigma;
  final double opacity;
  final bool blurEnabled;
  final bool shadow;
  final Color? tintColor;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final baseTint =
        tintColor ??
        (dark ? ArchiveDesign.darkSurface : ArchiveDesign.milk);
    final fillTop = baseTint.withValues(alpha: dark ? (opacity * 0.92).clamp(0.0, 0.94) : (opacity + 0.12).clamp(0.0, 0.92));
    final fillBottom = baseTint.withValues(alpha: dark ? (opacity * 0.80).clamp(0.0, 0.90) : opacity.clamp(0.0, 0.86));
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

/// Floating liquid-glass capsule action button (1:1 Wenku8 DetailPage's
/// `GlassPillButton`: 196×54 milky-glass capsule with optional loading shimmer).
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
      child: LiquidGlassSurface(
        borderRadius: 27,
        opacity: 0.74,
        blurSigma: 22,
        blurEnabled: blurEnabled,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(27),
            onTap: activeAction == null
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    activeAction();
                  },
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
                            data: IconThemeData(color: scheme.onSurface, size: 17),
                            child: child,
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
  });

  final double height;
  final bool fromBottom;
  final Color? color;
  final bool blurEnabled;

  @override
  Widget build(BuildContext context) {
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
                    filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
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
                    bg.withValues(alpha: 0.92),
                    bg.withValues(alpha: 0.72),
                    bg.withValues(alpha: 0.25),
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

/// Borderless soft Wenku8 pill button (matches `阅读方式` / `阅读配色` / tags
/// in Wenku8_Flutter: subtle recessed tint when idle, luminous floating white
/// capsule when selected — zero heavy outlines or checkmarks).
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
        ? (dark ? ArchiveDesign.darkRaisedHigh : Colors.white.withValues(alpha: 0.92))
        : scheme.onSurface.withValues(alpha: dark ? 0.07 : 0.045);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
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
      child: Row(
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
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == selectedIndex
                        ? (dark
                              ? ArchiveDesign.darkRaisedHigh
                              : Colors.white.withValues(alpha: 0.94))
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: i == selectedIndex
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: dark ? 0.25 : 0.06,
                              ),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    labels[i],
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: i == selectedIndex
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: i == selectedIndex
                          ? scheme.onSurface
                          : scheme.onSurface.withValues(alpha: 0.62),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Rounded Wenku8 liquid-glass slider with thick soft track and large luminous
/// white thumb (matches `字体大小` / `行距` / `页边距` sliders in Wenku8_Flutter).
class LiquidGlassSlider extends StatelessWidget {
  const LiquidGlassSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 7,
        activeTrackColor: scheme.onSurface.withValues(alpha: dark ? 0.36 : 0.32),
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
      ),
    );
  }
}

/// Soft Wenku8 pill switch with luminous white oval thumb (no heavy Material ring).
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
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        width: 50,
        height: 28,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: trackColor,
          borderRadius: BorderRadius.circular(14),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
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

/// Smooth Wenku8 editorial route transition that pairs naturally with Hero cover flights.
Route<T> buildWenkuPageRoute<T>(Widget page) => PageRouteBuilder<T>(
  transitionDuration: const Duration(milliseconds: 280),
  reverseTransitionDuration: const Duration(milliseconds: 240),
  pageBuilder: (_, _, _) => page,
  transitionsBuilder: (_, animation, _, child) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.04, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  },
);
