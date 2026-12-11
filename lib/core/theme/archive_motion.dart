import 'package:flutter/material.dart';

abstract final class ArchiveMotion {
  static const contact = Duration(milliseconds: 110);
  static const enter = Duration(milliseconds: 340);
  static const switchMode = Duration(milliseconds: 280);
  static const ease = Cubic(0.22, 1.0, 0.36, 1.0);
  static const spring = SpringDescription(mass: 1.0, stiffness: 360, damping: 28);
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
