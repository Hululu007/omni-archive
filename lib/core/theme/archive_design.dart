import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'archive_motion.dart';

/// Authentic Wenku8_Flutter editorial / archival design tokens.
/// Warm off-white paper canvas, thin rules, monospace archive codes,
/// and subtle top registration marks with zero idle ticker cost.
abstract final class ArchiveDesign {
  static const background = Color(0xFFF4F3EF);
  static const surface = Color(0xFFFDFCFA);
  static const milk = Color(0xFFFEFDF8);
  static const spinePaper = Color(0xFFF2F0E9);
  static const ink = Color(0xFF181818);
  static const muted = Color(0xFF646B62);
  static const hairline = Color(0xFFD8DBD5);

  static const darkBackground = Color(0xFF191919);
  static const darkSurface = Color(0xFF242424);
  static const darkRaised = Color(0xFF2D2D2D);
  static const darkRaisedHigh = Color(0xFF3A3A3A);
  static const darkOutline = Color(0xFF3C3C3C);
  static const darkInk = Color(0xFFF2F2F2);
  static const darkMuted = Color(0xFFB7B7B7);
  static const darkMilk = Color(0xFFF6F6F6);

  static const panelRadius = 4.0;
  static const coverRadius = 3.0;

  static Color glassTint(Brightness brightness, {required double opacity}) =>
      brightness == Brightness.dark
      ? Color.lerp(darkMilk, darkSurface, opacity.clamp(0.0, 1.0))!
      : milk;

  static final RegExp _cjkRe = RegExp(r'[\u3000-\u9FFF\uF900-\uFAFF]');

  static bool containsCjk(String text) => _cjkRe.hasMatch(text);

  static TextStyle codeStyle(
    BuildContext context, {
    Color? color,
    bool cjk = false,
  }) => cjk
      ? TextStyle(
          fontSize: 10.5,
          height: 1.3,
          letterSpacing: 0.15,
          fontWeight: FontWeight.w500,
          color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
        )
      : TextStyle(
          fontFamily: 'monospace',
          fontSize: 9,
          height: 1.35,
          letterSpacing: 1.05,
          fontWeight: FontWeight.w500,
          color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
        );

  /// Clean native system sans-serif editorial title matching original Wenku8_Flutter.
  static TextStyle serifTitle(
    BuildContext context, {
    double size = 18,
    FontWeight weight = FontWeight.w700,
    double letterSpacing = -0.3,
    double height = 1.25,
    Color? color,
  }) => TextStyle(
    fontSize: size,
    height: height,
    fontWeight: weight,
    letterSpacing: letterSpacing,
    color: color ?? Theme.of(context).colorScheme.onSurface,
  );
}

class ArchiveCode extends StatelessWidget {
  const ArchiveCode(
    this.text, {
    super.key,
    this.inverse = false,
    this.color,
    this.fontSize,
  });

  final String text;
  final bool inverse;
  final Color? color;
  final double? fontSize;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasCjk = ArchiveDesign.containsCjk(text);
    final baseStyle = ArchiveDesign.codeStyle(
      context,
      color: color ?? (inverse ? scheme.surface : null),
      cjk: hasCjk,
    );
    final label = Text(
      text,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      textScaler: TextScaler.noScaling,
      style: fontSize == null ? baseStyle : baseStyle.copyWith(fontSize: fontSize),
    );
    return ExcludeSemantics(
      child: inverse
          ? ColoredBox(
              color: scheme.onSurface,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: hasCjk ? 2.5 : 3,
                ),
                child: label,
              ),
            )
          : label,
    );
  }
}

class ArchiveSection extends StatelessWidget {
  const ArchiveSection({
    super.key,
    required this.title,
    required this.code,
    this.subtitle = '',
    this.trailing,
  });

  final String title;
  final String code;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.max(0, constraints.maxWidth - 17),
                ),
                child: ArchiveCode(code),
              ),
              const SizedBox(width: 9),
              const Expanded(
                child: ExcludeSemantics(
                  child: Divider(height: 1, thickness: 0.6),
                ),
              ),
              const SizedBox(width: 5),
              ExcludeSemantics(
                child: SizedBox(
                  width: 3,
                  height: 3,
                  child: ColoredBox(color: scheme.onSurface),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 7),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: ArchiveDesign.serifTitle(context, size: 18),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ],
          ],
        ),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class ArchivePanel extends StatefulWidget {
  const ArchivePanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = ArchiveDesign.panelRadius,
    this.backgroundColor,
    this.borderColor,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? backgroundColor;
  final Color? borderColor;
  final VoidCallback? onTap;

  @override
  State<ArchivePanel> createState() => _ArchivePanelState();
}

class _ArchivePanelState extends State<ArchivePanel> {
  bool _pressed = false;
  bool _cancelledPress = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg =
        widget.backgroundColor ??
        (dark ? ArchiveDesign.darkSurface : ArchiveDesign.surface);
    final border =
        widget.borderColor ??
        (dark ? ArchiveDesign.darkOutline : ArchiveDesign.hairline);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(widget.radius),
      side: BorderSide(color: border, width: 0.7),
    );

    final panel = Material(
      color: bg,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: widget.onTap == null
          ? Padding(padding: widget.padding, child: widget.child)
          : InkWell(
              splashFactory: NoSplash.splashFactory,
              splashColor: Colors.transparent,
              highlightColor: Colors.transparent,
              hoverColor: Colors.transparent,
              onTapCancel: () => _cancelledPress = true,
              onHighlightChanged: (pressed) => setState(() {
                _pressed = pressed;
                if (pressed) _cancelledPress = false;
              }),
              onTap: () {
                HapticFeedback.selectionClick();
                widget.onTap!();
              },
              child: Padding(padding: widget.padding, child: widget.child),
            ),
    );

    if (widget.onTap == null) return panel;
    return AnimatedScale(
      scale: _pressed && !reduceMotion ? 0.975 : 1.0,
      duration: reduceMotion || _cancelledPress
          ? Duration.zero
          : _pressed
          ? ArchiveMotion.contact
          : ArchiveMotion.enter,
      curve: ArchiveMotion.settle,
      child: panel,
    );
  }
}

/// Corner registration brackets matching Wenku8 archival frames.
class ArchiveRegistration extends StatelessWidget {
  const ArchiveRegistration({super.key, required this.child, this.inset = 0});

  final Widget child;
  final double inset;

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _RegistrationPainter(
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.45),
      inset: inset,
    ),
    child: child,
  );
}

class _RegistrationPainter extends CustomPainter {
  const _RegistrationPainter({required this.color, required this.inset});

  final Color color;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.7
      ..style = PaintingStyle.stroke;
    final r = (Offset.zero & size).deflate(inset + 0.5);
    final length = math.min(7.0, math.min(r.width, r.height) / 3);
    if (length <= 0) return;
    for (final (corner, dx, dy) in [
      (r.topLeft, 1.0, 1.0),
      (r.topRight, -1.0, 1.0),
      (r.bottomLeft, 1.0, -1.0),
      (r.bottomRight, -1.0, -1.0),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(corner.dx + dx * length, corner.dy)
          ..lineTo(corner.dx, corner.dy)
          ..lineTo(corner.dx, corner.dy + dy * length),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_RegistrationPainter oldDelegate) =>
      color != oldDelegate.color || inset != oldDelegate.inset;
}

/// Subtle grid, angled milk file planes, and '+' header registration marks.
class ArchiveBackdrop extends StatelessWidget {
  const ArchiveBackdrop({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: double.infinity,
          height: MediaQuery.viewPaddingOf(context).top + 250,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _ArchiveBackdropPainter(
                color: Theme.of(context).colorScheme.onSurface,
                top: MediaQuery.viewPaddingOf(context).top,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    ),
  );
}

class _ArchiveBackdropPainter extends CustomPainter {
  const _ArchiveBackdropPainter({required this.color, required this.top});

  final Color color;
  final double top;

  @override
  void paint(Canvas canvas, Size size) {
    final bottom = math.min(size.height, top + 250);
    final dark = color.computeLuminance() > 0.5;
    final film = Paint()
      ..color = ArchiveDesign.milk.withValues(alpha: dark ? 0.018 : 0.44);
    canvas.drawPath(
      Path()
        ..moveTo(size.width * 0.42, top)
        ..lineTo(size.width, top)
        ..lineTo(size.width, bottom * 0.82)
        ..lineTo(size.width * 0.78, bottom * 0.82)
        ..close(),
      film,
    );
    film.color = ArchiveDesign.milk.withValues(alpha: dark ? 0.012 : 0.28);
    canvas.drawPath(
      Path()
        ..moveTo(size.width * 0.60, top + 18)
        ..lineTo(size.width, top + 18)
        ..lineTo(size.width, bottom)
        ..lineTo(size.width * 0.92, bottom)
        ..close(),
      film,
    );
    final paint = Paint()
      ..color = color.withValues(alpha: 0.045)
      ..strokeWidth = 0.5;
    for (var x = 24.0; x < size.width; x += 48) {
      canvas.drawLine(Offset(x, 0), Offset(x, bottom), paint);
    }
    for (var y = top + 4; y < bottom; y += 48) {
      canvas.drawLine(Offset(24, y), Offset(size.width - 24, y), paint);
    }
    paint.color = color.withValues(alpha: 0.16);
    final y = top + 62;
    for (final x in [24.0, size.width - 24]) {
      canvas.drawLine(Offset(x - 3, y), Offset(x + 3, y), paint);
      canvas.drawLine(Offset(x, y - 3), Offset(x, y + 3), paint);
    }
  }

  @override
  bool shouldRepaint(_ArchiveBackdropPainter oldDelegate) =>
      color != oldDelegate.color || top != oldDelegate.top;
}
