import 'package:flutter/material.dart';

import '../core/models/archive_item.dart';
import '../core/sources/remote_image_headers.dart';
import '../core/theme/archive_design.dart';

/// Renders either the item's remote cover image (when available) or a crisp
/// Wenku8-inspired archival dark-ink / editorial graphic cover.
class ArchiveCoverArt extends StatelessWidget {
  const ArchiveCoverArt({
    super.key,
    required this.item,
    this.width,
    this.height,
    this.compact = false,
  });

  final MediaArchiveItem item;
  final double? width;
  final double? height;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final cover = item.coverUrl;
    final dataBytes = cover != null
        ? RemoteImageHeaders.decodeDataImageUri(cover)
        : null;
    final hasNetworkCover =
        cover != null && (cover.startsWith('http') || cover.startsWith('/'));
    final Widget content;
    if (dataBytes != null) {
      content = Image.memory(
        dataBytes,
        fit: BoxFit.cover,
        width: width,
        height: height,
        errorBuilder: (_, _, _) => _EditorialFallbackArt(
          item: item,
          compact: compact,
        ),
      );
    } else if (hasNetworkCover) {
      content = Image.network(
        cover,
        headers: RemoteImageHeaders.headersFor(cover),
        fit: BoxFit.cover,
        width: width,
        height: height,
        errorBuilder: (_, _, _) => _EditorialFallbackArt(
          item: item,
          compact: compact,
        ),
      );
    } else {
      content = _EditorialFallbackArt(item: item, compact: compact);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(ArchiveDesign.coverRadius),
      child: SizedBox(width: width, height: height, child: content),
    );
  }
}

class _EditorialFallbackArt extends StatelessWidget {
  const _EditorialFallbackArt({required this.item, required this.compact});

  final MediaArchiveItem item;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [item.accentColor, Color.lerp(item.accentColor, item.secondaryColor, 0.45)!],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _ArtGeometryPainter(
              accent: item.secondaryColor,
              isDisc: item.mode.usesOpticalDisc,
            ),
          ),
          Padding(
            padding: EdgeInsets.all(compact ? 6 : 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (item.badge.isNotEmpty && !compact)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: ArchiveDesign.milk.withValues(alpha: 0.45),
                        width: 0.6,
                      ),
                    ),
                    child: Text(
                      item.badge,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 7.5,
                        letterSpacing: 0.9,
                        color: ArchiveDesign.milk.withValues(alpha: 0.9),
                      ),
                    ),
                  ),
                const Spacer(),
                Text(
                  item.title,
                  maxLines: compact ? 2 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: ArchiveDesign.serifTitle(
                    context,
                    size: compact ? 10 : 13,
                    weight: FontWeight.w700,
                    height: 1.25,
                    color: ArchiveDesign.milk,
                  ),
                ),
                if (!compact) ...[
                  const SizedBox(height: 4),
                  Text(
                    item.creator,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9,
                      color: ArchiveDesign.milk.withValues(alpha: 0.72),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtGeometryPainter extends CustomPainter {
  const _ArtGeometryPainter({required this.accent, required this.isDisc});

  final Color accent;
  final bool isDisc;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = ArchiveDesign.milk.withValues(alpha: 0.12)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7;

    if (isDisc) {
      final center = Offset(size.width * 0.78, size.height * 0.28);
      for (final r in [size.width * 0.16, size.width * 0.34, size.width * 0.52]) {
        canvas.drawCircle(center, r, stroke);
      }
    } else {
      canvas.drawLine(
        Offset(size.width * 0.12, size.height * 0.16),
        Offset(size.width * 0.88, size.height * 0.16),
        stroke,
      );
      canvas.drawLine(
        Offset(size.width * 0.12, size.height * 0.84),
        Offset(size.width * 0.88, size.height * 0.84),
        stroke,
      );
      final glow = Paint()
        ..color = accent.withValues(alpha: 0.25)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(
        Offset(size.width * 0.84, size.height * 0.24),
        size.width * 0.22,
        glow,
      );
    }
  }

  @override
  bool shouldRepaint(_ArtGeometryPainter oldDelegate) =>
      accent != oldDelegate.accent || isDisc != oldDelegate.isDisc;
}
