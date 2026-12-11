import 'package:flutter/material.dart';

/// Non-web stub; native platforms use `video_player`.
class WebVideoSurface extends StatelessWidget {
  const WebVideoSurface({
    super.key,
    required this.url,
    required this.format,
    required this.playbackRate,
    required this.playing,
    this.skipTrigger = 0,
    this.skipSeconds = 85,
  });

  final String url;
  final String format;
  final double playbackRate;
  final bool playing;
  final int skipTrigger;
  final double skipSeconds;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
