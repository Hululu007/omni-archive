import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:xml/xml.dart';

import '../models/media_mode.dart';

/// Font size presets inspired by 大师兄影视 `DanmakuFontSizePreset`.
enum DanmakuFontSizePreset {
  small('小', 12.0),
  medium('中', 15.0),
  large('大', 18.5);

  const DanmakuFontSizePreset(this.label, this.px);
  final String label;
  final double px;
}

enum DanmakuMotionMode { scroll, top, bottom }

/// A single time-coded danmaku entry inspired by 动漫共和国 `DanmakuContent` / `DanmakuInfo`.
@immutable
class DanmakuComment {
  const DanmakuComment({
    required this.timeSec,
    required this.text,
    this.mode = DanmakuMotionMode.scroll,
    this.color = Colors.white,
    this.isSelf = false,
  });

  final double timeSec;
  final String text;
  final DanmakuMotionMode mode;
  final Color color;
  final bool isSelf;
}

/// Configurable danmaku renderer settings inspired by 动漫共和国 `DanmakuConfig`.
@immutable
class DanmakuConfig {
  const DanmakuConfig({
    this.enabled = true,
    this.fontSizePreset = DanmakuFontSizePreset.medium,
    this.opacity = 0.85,
    this.displayAreaFraction = 0.50,
    this.speedMultiplier = 1.0,
    this.blockedKeywords = const [],
  });

  final bool enabled;
  final DanmakuFontSizePreset fontSizePreset;
  final double opacity;
  final double displayAreaFraction;
  final double speedMultiplier;
  final List<String> blockedKeywords;

  DanmakuConfig copyWith({
    bool? enabled,
    DanmakuFontSizePreset? fontSizePreset,
    double? opacity,
    double? displayAreaFraction,
    double? speedMultiplier,
    List<String>? blockedKeywords,
  }) => DanmakuConfig(
    enabled: enabled ?? this.enabled,
    fontSizePreset: fontSizePreset ?? this.fontSizePreset,
    opacity: opacity ?? this.opacity,
    displayAreaFraction: displayAreaFraction ?? this.displayAreaFraction,
    speedMultiplier: speedMultiplier ?? this.speedMultiplier,
    blockedKeywords: blockedKeywords ?? this.blockedKeywords,
  );
}

/// Parses & sanitizes standard Bilibili XML danmaku (`<d p="time,mode,size,rgb,...">`)
/// inspired by 动漫共和国 `DanmakuSanitizer` & `BilibiliMode7Parser`.
class DanmakuParser {
  static List<DanmakuComment> parseBilibiliXml(String xmlText) {
    final trimmed = xmlText.trim();
    if (trimmed.isEmpty) return const [];
    final out = <DanmakuComment>[];
    try {
      final doc = XmlDocument.parse(trimmed);
      for (final node in doc.findAllElements('d')) {
        final pAttr = node.getAttribute('p') ?? '';
        final parts = pAttr.split(',');
        final timeSec = parts.isNotEmpty
            ? (double.tryParse(parts[0].trim()) ?? 0.0)
            : 0.0;
        final rawMode = parts.length > 1
            ? (int.tryParse(parts[1].trim()) ?? 1)
            : 1;
        final rawRgb = parts.length > 3
            ? (int.tryParse(parts[3].trim()) ?? 0xFFFFFF)
            : 0xFFFFFF;
        final text = sanitizeText(node.innerText);
        if (text.isEmpty) continue;
        final mode = switch (rawMode) {
          4 => DanmakuMotionMode.bottom,
          5 => DanmakuMotionMode.top,
          _ => DanmakuMotionMode.scroll,
        };
        out.add(
          DanmakuComment(
            timeSec: timeSec < 0 ? 0 : timeSec,
            text: text,
            mode: mode,
            color: Color(0xFF000000 | (rawRgb & 0xFFFFFF)),
          ),
        );
      }
    } catch (_) {
      // Fallback: treat newline-separated lines as timed comments spaced 2.5s apart
      final lines = trimmed
          .split('\n')
          .map(sanitizeText)
          .where((l) => l.isNotEmpty)
          .toList();
      for (var i = 0; i < lines.length; i++) {
        out.add(DanmakuComment(timeSec: i * 2.5, text: lines[i]));
      }
    }
    out.sort((a, b) => a.timeSec.compareTo(b.timeSec));
    return out;
  }

  static String sanitizeText(String raw) => raw
      .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();

  /// Generates light archival sample danmaku for offline demo discs.
  static List<DanmakuComment> sampleSeed(MediaMode mode) => mode == MediaMode.anime
      ? const [
          DanmakuComment(timeSec: 1.0, text: '前方高能 · 蓝光光盘画质拉满'),
          DanmakuComment(
            timeSec: 4.0,
            text: '作画太细腻了，光影氛围绝了',
            color: Color(0xFFE7D9B4),
          ),
          DanmakuComment(
            timeSec: 7.5,
            text: 'OP 空降成功 +85s',
            mode: DanmakuMotionMode.top,
            color: Color(0xFFB5E2D3),
          ),
          DanmakuComment(timeSec: 11.0, text: '支持导入 B 站 XML 弹幕或直接发弹幕'),
        ]
      : const [
          DanmakuComment(timeSec: 1.0, text: '这组长镜头调度太稳了'),
          DanmakuComment(
            timeSec: 4.5,
            text: '配乐响起来直接起鸡皮疙瘩',
            color: Color(0xFFE7D9B4),
          ),
          DanmakuComment(timeSec: 8.5, text: '可点击下方「切换播放源」无缝换源'),
        ];
}

/// Lightweight multi-lane collision-aware scrolling danmaku overlay synced to playback time.
class DanmakuOverlay extends StatelessWidget {
  const DanmakuOverlay({
    super.key,
    required this.comments,
    required this.positionSeconds,
    required this.config,
  });

  final List<DanmakuComment> comments;
  final double positionSeconds;
  final DanmakuConfig config;

  @override
  Widget build(BuildContext context) {
    if (!config.enabled || comments.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _DanmakuPainter(
            comments: comments,
            positionSeconds: positionSeconds,
            config: config,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _DanmakuPainter extends CustomPainter {
  _DanmakuPainter({
    required this.comments,
    required this.positionSeconds,
    required this.config,
  });

  final List<DanmakuComment> comments;
  final double positionSeconds;
  final DanmakuConfig config;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final fontSize = config.fontSizePreset.px;
    final laneHeight = fontSize + 8;
    final maxAreaHeight = size.height * config.displayAreaFraction.clamp(0.2, 0.9);
    final laneCount = math.max(1, (maxAreaHeight / laneHeight).floor());
    final scrollDuration = 7.5 / config.speedMultiplier.clamp(0.5, 2.0);
    const fixedDuration = 4.0;
    final blocked = [
      for (final k in config.blockedKeywords)
        if (k.trim().isNotEmpty) k.trim().toLowerCase(),
    ];

    var topLane = 0;
    var bottomLane = 0;

    for (var i = 0; i < comments.length; i++) {
      final c = comments[i];
      final duration = c.mode == DanmakuMotionMode.scroll
          ? scrollDuration
          : fixedDuration;
      final elapsed = positionSeconds - c.timeSec;
      if (elapsed < 0 || elapsed > duration) continue;
      if (blocked.isNotEmpty &&
          blocked.any((kw) => c.text.toLowerCase().contains(kw))) {
        continue;
      }

      final textStyle = TextStyle(
        fontSize: fontSize,
        fontWeight: FontWeight.w600,
        color: c.color.withValues(alpha: config.opacity.clamp(0.15, 1.0)),
        shadows: [
          Shadow(
            color: Colors.black.withValues(alpha: config.opacity * 0.9),
            blurRadius: 2.5,
            offset: const Offset(0.8, 0.8),
          ),
        ],
      );

      final tp = TextPainter(
        text: TextSpan(text: c.text, style: textStyle),
        maxLines: 1,
        textDirection: TextDirection.ltr,
      )..layout();

      double dx;
      double dy;
      if (c.mode == DanmakuMotionMode.scroll) {
        final t = elapsed / duration;
        dx = size.width - t * (size.width + tp.width);
        final lane = i % laneCount;
        dy = 8 + lane * laneHeight;
      } else if (c.mode == DanmakuMotionMode.top) {
        dx = (size.width - tp.width) / 2;
        dy = 8 + (topLane++ % laneCount) * laneHeight;
      } else {
        dx = (size.width - tp.width) / 2;
        dy = size.height - 14 - ((bottomLane++ % laneCount) + 1) * laneHeight;
      }

      if (c.isSelf) {
        final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(dx - 5, dy - 2, tp.width + 10, tp.height + 4),
          const Radius.circular(3),
        );
        canvas.drawRRect(
          rect,
          Paint()
            ..color = Colors.white.withValues(alpha: config.opacity * 0.7)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
      }

      tp.paint(canvas, Offset(dx, dy));
    }
  }

  @override
  bool shouldRepaint(covariant _DanmakuPainter oldDelegate) =>
      oldDelegate.positionSeconds != positionSeconds ||
      oldDelegate.comments.length != comments.length ||
      oldDelegate.config != config;
}
