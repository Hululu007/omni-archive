import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models/media_mode.dart';
import '../core/theme/archive_design.dart';
import '../core/theme/archive_motion.dart';

/// Minimal top-left 4-mode switcher showing ONLY: 小说 / 漫画 / 影视 / 动漫.
class ModeArchiveMasthead extends StatelessWidget {
  const ModeArchiveMasthead({
    super.key,
    required this.mode,
    required this.onModeChanged,
    this.sourceCountForMode,
    this.glassBlur = true,
  });

  final MediaMode mode;
  final ValueChanged<MediaMode> onModeChanged;
  final int Function(MediaMode mode)? sourceCountForMode;
  final bool glassBlur;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      key: const ValueKey('top-left-mode-switcher'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) {
        final v = details.primaryVelocity ?? 0;
        if (v.abs() < 180) return;
        HapticFeedback.selectionClick();
        onModeChanged(v < 0 ? mode.next : mode.previous);
      },
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < MediaMode.values.length; i++) ...[
              if (i > 0) const SizedBox(width: 18),
              _ModeTabItem(
                mode: MediaMode.values[i],
                selected: MediaMode.values[i] == mode,
                activeColor: scheme.onSurface,
                inactiveColor: scheme.onSurfaceVariant.withValues(alpha: 0.72),
                onTap: () {
                  final target = MediaMode.values[i];
                  if (target == mode) return;
                  HapticFeedback.selectionClick();
                  onModeChanged(target);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ModeTabItem extends StatelessWidget {
  const _ModeTabItem({
    required this.mode,
    required this.selected,
    required this.activeColor,
    required this.inactiveColor,
    required this.onTap,
  });

  final MediaMode mode;
  final bool selected;
  final Color activeColor;
  final Color inactiveColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: ValueKey('mode-option-${mode.name}'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Semantics(
        button: true,
        selected: selected,
        label: mode.label,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedDefaultTextStyle(
                duration: ArchiveMotion.switchMode,
                curve: ArchiveMotion.ease,
                style: ArchiveDesign.serifTitle(
                  context,
                  size: selected ? 20 : 15.5,
                  weight: selected ? FontWeight.w800 : FontWeight.w500,
                  letterSpacing: selected ? -0.4 : 0,
                  color: selected ? activeColor : inactiveColor,
                  height: 1.2,
                ),
                child: Text(mode.label, maxLines: 1, softWrap: false),
              ),
              const SizedBox(height: 4),
              AnimatedContainer(
                duration: ArchiveMotion.switchMode,
                curve: ArchiveMotion.ease,
                width: selected ? 14 : 0,
                height: 2.2,
                decoration: BoxDecoration(
                  color: activeColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
